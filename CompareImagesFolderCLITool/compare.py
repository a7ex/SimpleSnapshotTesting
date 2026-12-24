import json
import math
import mimetypes
import os
import re
import secrets
import shutil
import subprocess
import tempfile
import threading
import webbrowser
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


FORMATS = {".png", ".jpg", ".jpeg", ".webp", ".bmp"}
PAGE = Path(__file__).with_name("index.html")
TOKEN = secrets.token_urlsafe(32)
LOCK = threading.Lock()
FILES = {}
CANDIDATES = {}


def run(args, allowed=(0,), *, input_text=None):
    result = subprocess.run(args, input=input_text, capture_output=True, text=True, errors="replace",
                            env={**os.environ, "LC_ALL": "C"})
    if result.returncode not in allowed:
        raise ValueError(f"{args[0]}: {(result.stderr or result.stdout).strip() or result.returncode}")
    return result


@dataclass(frozen=True)
class Image:
    path: Path
    root: Path
    stamp: tuple

    def check(self):
        if self.path.resolve(strict=True) != self.path or fingerprint(self.path) != self.stamp:
            raise ValueError(f"File changed. Run the comparison again: {self.path}")


def fingerprint(path):
    st = path.stat()
    return st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns


def scan(root, prefix, suffix):
    def fail(error):
        raise error

    images = {}
    prefix, suffix = prefix.casefold(), suffix.casefold()
    for folder, _, names in os.walk(root, onerror=fail):
        for name in sorted(names):
            path = Path(folder, name)
            if path.suffix.lower() not in FORMATS or path.is_symlink() or not path.is_file():
                continue
            stem = path.stem.casefold().removeprefix(prefix).removesuffix(suffix)
            key = stem + path.suffix.lower()
            if key in images:
                raise ValueError(f"Duplicate comparison name '{key}': {images[key].path} and {path}")
            images[key] = Image(path, root, fingerprint(path))
    return images


def dimensions(path):
    value = run(["magick", "identify", "-ping", "-format", "%w %h", f"{path}[0]"]).stdout
    w, h = map(int, value.split())
    return w, h


def score(method, a, b, size):
    if method == "magick":
        result = run(["magick", "compare", "-metric", "RMSE", f"{a}[0]", f"{b}[0]", "null:"], (0, 1))
        match = re.fullmatch(r"\s*\S+\s+\(([\d.eE+-]+)\)\s*", result.stderr)
        if match:
            return float(match[1])
        raise ValueError(f"Unexpected RMSE output: {result.stderr}")
    if method not in ("dssim", "perceptualdiff"):
        raise ValueError("Unknown command-line comparison method.")
    with tempfile.TemporaryDirectory() as tmp:
        inputs = []
        for i, path in enumerate((a, b)):
            if path.suffix.lower() != ".png":
                converted = Path(tmp, f"{i}.png")
                run(["magick", f"{path}[0]", converted])
                path = converted
            inputs.append(path)
        if method == "dssim":
            value = run(["dssim", *inputs]).stdout.partition("\t")[0]
            return float(value)
        result = run(["perceptualdiff", "--verbose", "--threshold", "1", *inputs], (0, 1))
        if result.returncode == 0 and "PASS:" in result.stdout:
            return 0.0
        match = re.search(r"^(\d+) pixels are different", result.stdout, re.M)
        if match:
            return int(match[1]) / (size[0] * size[1])
        raise ValueError(f"perceptualdiff: {result.stderr or result.stdout}")


def swift_results(method, inputs):
    if not inputs:
        return []
    if method == "spatial":
        args = ["xcrun", "swift", "-O", PAGE.with_name("SpatialComparison.swift")]
    else:
        args = ["xcrun", "swift", PAGE.with_name("VisionDistances.swift"), "--scale-fit-only"]
    result = run(args, input_text=json.dumps(inputs))
    results = json.loads(result.stdout)
    if not isinstance(results, list) or len(results) != len(inputs):
        raise ValueError(f"The {method} comparison returned an incomplete set of results.")
    return results


def measure_pairs(method, pairs):
    # Run Swift once per batch, keeping the same order as the input pairs.
    if method in ("vision", "spatial"):
        inputs = [{"left": str(a.path), "right": str(b.path)} for a, b, _ in pairs.values()]
        results = swift_results(method, inputs)
    scores = {}
    for index, (key, (a, b, size)) in enumerate(pairs.items()):
        try:
            if method in ("vision", "spatial"):
                a.check()
                b.check()
                if method == "spatial":
                    metrics = results[index]
                    if not isinstance(metrics["isTolerated"], bool):
                        raise ValueError("Invalid spatial comparison result.")
                    scores[key] = metrics
                    continue
                value = results[index]["scaleFit"]
            else:
                value = score(method, a.path, b.path, size)
            if not math.isfinite(value):
                raise ValueError("The comparison did not return a finite score.")
            scores[key] = value
        except (OSError, ValueError, KeyError, TypeError) as error:
            raise ValueError(f"{key}: {error}") from error
    return scores


def check_tools(method, lower_method):
    errors = []
    if not shutil.which("magick"):
        errors.append("ImageMagick ('magick') was not found on PATH. All methods use it to read image "
                      "dimensions. Install it with 'brew install imagemagick'.")
    if "dssim" in (method, lower_method) and not shutil.which("dssim"):
        errors.append("The required command-line tool 'dssim' was not found on PATH. "
                      "Install it with 'brew install dssim'.")
    if "perceptualdiff" in (method, lower_method) and not shutil.which("perceptualdiff"):
        errors.append("PerceptualDiff was not found on PATH. Homebrew is disabling 'brew install perceptualdiff' "
                      "on January 10, 2027. Add an existing installation to PATH or choose Apple Vision or Spatial.")
    if {method, lower_method} & {"vision", "spatial"} and not shutil.which("xcrun"):
        errors.append("Apple Vision and Spatial require macOS and the Xcode command line tools. "
                      "Install them with 'xcode-select --install'.")
    if errors:
        raise ValueError("\n".join(errors))


def compare(data):
    method = data["method"]
    methods = ("magick", "dssim", "perceptualdiff", "vision", "spatial")
    preview = "lowerMethod" in data
    lower_method = data.get("lowerMethod", method)
    if method not in methods or lower_method not in methods:
        raise ValueError("Unknown comparison method.")
    if preview and (method == "spatial") != (lower_method == "spatial"):
        raise ValueError("Spatial uses fixed rules and cannot be combined with numeric limits.")
    if preview and method != "spatial":
        low, high = float(data["low"]), float(data["high"])
        if (not all(math.isfinite(x) and x >= 0 for x in (low, high))
                or high == 0 or (method == lower_method and low >= high)):
            raise ValueError("Invalid limits for the replacement range.")
    roots = []
    for side in ("left", "right"):
        raw = Path(data[side].strip()).expanduser()
        if not raw.is_absolute() or not raw.is_dir():
            raise ValueError(f"Enter the absolute path to an existing folder: {raw}")
        roots.append(raw.resolve())
    a, b = roots
    if a == b or a in b.parents or b in a.parents:
        raise ValueError("Choose two different folders. Neither folder can be inside the other.")
    check_tools(method, lower_method)
    left, right = [scan(root, data[side + "Prefix"], data[side + "Suffix"])
                   for side, root in zip(("left", "right"), roots)]
    files, rows, candidates, pairs = {}, [], {}, {}
    for key in sorted(left.keys() | right.keys()):
        row = {"name": key, "left": None, "right": None}
        sizes = []
        for side, images in (("left", left), ("right", right)):
            if key in images:
                image = images[key]
                image.check()
                ident = secrets.token_urlsafe(18)
                files[ident] = image
                entry = {"id": ident, "path": str(image.path.relative_to(image.root)),
                         "absolutePath": str(image.path)}
                if key in left and key in right:
                    size = dimensions(image.path)
                    sizes.append(size)
                    entry["size"] = f"{size[0]} × {size[1]}"
                row[side] = entry
        if len(sizes) == 2 and sizes[0] == sizes[1]:
            pairs[key] = (left[key], right[key], sizes[0])
        rows.append(row)

    scores = measure_pairs(method, pairs)
    for row in rows:
        result = scores.get(row["name"])
        if method == "spatial" and result is not None:
            row["spatial"] = result
        else:
            row["score"] = result
    if preview and method == "spatial":
        rows = [row for row in rows if "spatial" in row and row["spatial"]["isTolerated"]
                and row["spatial"]["peak"] > 0]
    elif preview:
        eligible = {key: pair for key, pair in pairs.items() if scores[key] < high}
        lower_scores = scores if method == lower_method else measure_pairs(lower_method, eligible)
        rows = [row for row in rows if row["name"] in eligible and lower_scores[row["name"]] > low]
        for row in rows:
            row["lowerScore"] = lower_scores[row["name"]]
    if preview:
        for row in rows:
            key = row["name"]
            candidates[row["left"]["id"]] = (left[key], right[key])
    with LOCK:
        FILES.clear()
        FILES.update(files)
        CANDIDATES.clear()
        CANDIDATES.update(candidates)
    return rows


def replace_selected(ids):
    with LOCK:
        if (not isinstance(ids, list) or not ids or len(ids) != len(set(ids))
                or any(i not in CANDIDATES for i in ids)):
            raise ValueError("Invalid or outdated selection. Refresh the list of candidates.")
        for i in ids:
            for image in CANDIDATES[i]:
                image.check()
        for count, i in enumerate(ids):
            left, right = CANDIDATES[i]
            trashed = False
            try:
                with tempfile.TemporaryDirectory(dir=left.path.parent) as tmp:
                    staged = Path(tmp, "replacement")
                    shutil.copy2(right.path, staged)
                    right.check()
                    left.check()
                    run(["/usr/bin/trash", left.path])
                    trashed = True
                    # Do not overwrite another file created after the original was trashed.
                    os.link(staged, left.path)
                del CANDIDATES[i]
                del FILES[i]
            except (OSError, ValueError) as error:
                recovery = " The original is in the Trash." if trashed else ""
                raise ValueError(f"Replaced {count} of {len(ids)} images. Stopped at {left.path}: "
                                 f"{error}.{recovery} Run the comparison again.") from error
    return len(ids)


class Handler(BaseHTTPRequestHandler):
    review_only = False
    server_class = ThreadingHTTPServer

    def log_message(self, *_):
        pass

    def local(self):
        return self.headers.get("Host") == f"127.0.0.1:{self.server.server_port}"

    def headers_for(self, kind, length):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(length))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.end_headers()

    def do_GET(self):
        if not self.local():
            return self.send_error(403)
        if self.path == "/":
            body = PAGE.read_bytes().replace(b"__TOKEN__", TOKEN.encode())
            body = body.replace(b"__REVIEW_ONLY__", b"true" if self.review_only else b"false")
            self.headers_for("text/html; charset=utf-8", len(body))
            self.wfile.write(body)
        elif self.path == "/review.js":
            body = PAGE.with_name("review.js").read_bytes()
            self.headers_for("text/javascript; charset=utf-8", len(body))
            self.wfile.write(body)
        elif self.path.startswith("/image/"):
            try:
                with LOCK:
                    img = FILES[self.path[7:]]
                    img.check()
                    stream = img.path.open("rb")
                with stream:
                    self.headers_for(mimetypes.guess_type(img.path)[0] or "application/octet-stream",
                                     os.fstat(stream.fileno()).st_size)
                    shutil.copyfileobj(stream, self.wfile)
            except (KeyError, FileNotFoundError, ValueError):
                self.send_error(404)
        else:
            self.send_error(404)

    def do_POST(self):
        if not self.local() or self.headers.get("X-Session") != TOKEN:
            return self.send_error(403)
        try:
            length = int(self.headers.get("Content-Length", 0))
            if not 0 < length <= 65536:
                raise ValueError("Invalid request size.")
            data = json.loads(self.rfile.read(length))
            if self.review_only and self.path in ("/tab/open", "/tab/close"):
                self.server.update_tab(data["id"], self.path == "/tab/open")
                out = True
            elif self.review_only and self.path == "/quit":
                self.headers_for("application/json", 4)
                try:
                    self.wfile.write(b"true")
                finally:
                    self.server.shutdown()
                return
            elif self.path == "/compare":
                if self.review_only and "lowerMethod" in data:
                    raise ValueError("Replacement previews are not available in review mode.")
                out = compare(data)
            elif self.path == "/folder":
                script = ('try\nreturn POSIX path of (choose folder with prompt "Choose an image folder")'
                          '\non error number -128\nreturn ""\nend try')
                out = run(["osascript", "-e", script]).stdout.rstrip("\n")
            elif self.path == "/replace" and not self.review_only:
                out = replace_selected(data["ids"])
            else:
                return self.send_error(404)
            body = json.dumps(out).encode()
            self.headers_for("application/json", len(body))
        except (ValueError, KeyError, TypeError, OSError) as error:
            body = str(error).encode()
            self.send_response(400)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.end_headers()
        self.wfile.write(body)


def serve(handler=Handler, open_browser=webbrowser.open):
    with handler.server_class(("127.0.0.1", 0), handler) as server:
        url = f"http://127.0.0.1:{server.server_port}/"
        print(f"Image comparison: {url}   (Press Ctrl+C to stop)", flush=True)
        open_browser(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    serve()
