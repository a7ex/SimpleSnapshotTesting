import sys
import threading
import webbrowser
from http.server import ThreadingHTTPServer

from compare import Handler, serve


class ReviewServer(ThreadingHTTPServer):
    close_delay = 3

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.tabs = set()
        self.tab_lock = threading.Lock()
        self.stop_timer = None

    def update_tab(self, tab_id, opened):
        if not isinstance(tab_id, str) or not tab_id:
            raise ValueError("Invalid tab ID.")
        with self.tab_lock:
            if opened:
                self.tabs.add(tab_id)
                if self.stop_timer:
                    self.stop_timer.cancel()
                    self.stop_timer = None
            elif tab_id in self.tabs:
                self.tabs.remove(tab_id)
                if not self.tabs:
                    # Refreshing also closes the old page. Give the new one time to register.
                    self.stop_timer = threading.Timer(self.close_delay, self.stop_if_empty)
                    self.stop_timer.daemon = True
                    self.stop_timer.start()

    def stop_if_empty(self):
        with self.tab_lock:
            if not self.tabs and self.stop_timer is threading.current_thread():
                self.shutdown()


class ReviewHandler(Handler):
    review_only = True
    server_class = ReviewServer


if __name__ == "__main__":
    browser = webbrowser.get("safari") if sys.platform == "darwin" else webbrowser.get()
    serve(ReviewHandler, browser.open)
