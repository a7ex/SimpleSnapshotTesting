"use strict";

function enableReviewShutdown() {
  const quit = $("quit");
  quit.hidden = false;
  let quitting = false;
  const id = crypto.randomUUID();
  window.addEventListener("pageshow", () => {
    api("/tab/open", {id}, true).catch(() => {
      $("error").textContent = "Automatic shutdown unavailable. Use Quit or press Ctrl+C in the terminal.";
    });
  });
  window.addEventListener("pagehide", () => {
    if (!quitting) api("/tab/close", {id}, true).catch(() => {});
  });
  quit.onclick = async () => {
    if (!confirm("Stop the comparison server for all tabs? Unsaved classifications will be lost.")) return;
    quitting = true;
    quit.disabled = true;
    try {
      await api("/quit", {});
      document.onkeydown = null;
      document.body.replaceChildren(el("p", "Comparison server stopped. You can close this tab."));
      window.close();
    } catch {
      quitting = false;
      quit.disabled = false;
      $("error").textContent = "Could not confirm shutdown. Press Ctrl+C in the terminal if the server is still running.";
    }
  };
}

function startReview(pairs) {
  const categories = ["falsePositive", "change", "unsure"];
  const answers = pairs.map(() => null);
  let index = 0;
  $("form").hidden = true;
  $("review").hidden = false;
  $("category").value = "all";
  $("side").value = "both";
  $("pathList").open = false;

  function updateProgress() {
    $("progress").textContent = `Pair ${index+1} of ${pairs.length} · ${answers.filter(Boolean).length} reviewed`;
    $("finish").disabled = answers.includes(null);
    for (const id of categories) $(id).setAttribute("aria-pressed", String(answers[index] === id));
  }

  function show(i) {
    index = i;
    const row = pairs[i];
    updateProgress();
    $("pairName").textContent = row.name + (row.score === null ? " · different pixel dimensions" : "");
    $("prev").disabled = i === 0;
    $("next").disabled = i === pairs.length-1;

    const left = figure(row, "left", false);
    const right = figure(row, "right", false);
    const alternate = right.cloneNode(true);
    alternate.hidden = true;
    $("pair").replaceChildren(left, alternate, right);
    $("toggle").setAttribute("aria-pressed", "false");
    $("toggle").onclick = () => {
      left.hidden = !left.hidden;
      alternate.hidden = !left.hidden;
      $("toggle").setAttribute("aria-pressed", String(left.hidden));
    };
    const images = [...$("pair").querySelectorAll("img")];
    function ready() {
      if (!left.isConnected) return;
      const loaded = images.every(img => img.complete && img.naturalWidth > 0);
      $("loadError").hidden = !images.some(img => img.complete && !img.naturalWidth);
      for (const id of [...categories, "toggle"]) $(id).disabled = !loaded;
    }
    for (const img of images) img.onload = img.onerror = ready;
    ready();
    window.scrollTo(0, 0);
  }

  for (const id of categories) {
    $(id).onclick = () => {
      answers[index] = id;
      const next = answers.indexOf(null, index+1);
      const open = next < 0 ? answers.indexOf(null) : next;
      if (open >= 0) show(open);
      else {
        updateProgress();
        $("finish").focus();
      }
    };
  }
  $("prev").onclick = () => show(index-1);
  $("next").onclick = () => show(index+1);
  document.onkeydown = event => {
    if ($("pairView").hidden || event.altKey || event.ctrlKey || event.metaKey) return;
    const id = {"1":"falsePositive", "2":"change", "3":"unsure", " ":"toggle",
                ArrowLeft:"prev", ArrowRight:"next"}[event.key];
    if (id) {
      event.preventDefault();
      if (!event.repeat) $(id).click();
    }
  };

  function updatePaths() {
    const category = $("category").value, side = $("side").value;
    const selected = pairs.filter((_, i) => category === "all" || answers[i] === category);
    const sides = side === "both" ? ["left", "right"] : [side];
    const paths = selected.flatMap(pair => sides.map(key => pair[key].absolutePath));
    $("pathCount").textContent = `Pairs: ${selected.length} · Paths: ${paths.length}` +
      (side === "both" ? " · Folder 1 first, then Folder 2 for each pair" : "");
    $("paths").value = paths.join("\n");
    $("copyPaths").disabled = !paths.length;
    $("copyStatus").textContent = "";
  }
  $("category").onchange = $("side").onchange = updatePaths;
  $("copyPaths").onclick = async () => {
    try {
      await navigator.clipboard.writeText($("paths").value);
      $("copyStatus").textContent = "Copied.";
    } catch {
      $("paths").select();
      $("copyStatus").textContent = "Paths selected. Press ⌘C or Ctrl+C to copy.";
    }
  };
  function report(visible) {
    $("pairView").hidden = visible;
    $("report").hidden = !visible;
    for (const id of ["prev", "next", "finish"]) $(id).hidden = visible;
    window.scrollTo(0, 0);
  }
  $("finish").onclick = () => {
    $("counts").textContent = categories.map(id => {
      const label = $("category").querySelector(`[value="${id}"]`).textContent;
      return `${label}: ${answers.filter(answer => answer === id).length}`;
    }).join(" · ");
    updatePaths();
    report(true);
  };
  $("edit").onclick = () => report(false);
  $("settingsBack").onclick = () => {
    if (answers.some(Boolean) && !confirm("Start a new comparison? This will discard your classifications.")) return;
    document.onkeydown = null;
    report(false);
    $("review").hidden = true;
    $("form").hidden = false;
    $("pair").replaceChildren();
    $("paths").value = "";
    clear();
  };
  show(0);
}
