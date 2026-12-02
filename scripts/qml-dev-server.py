"""Serves qml/ for live reload on Android (debug builds, see src/controllers/QmlDevReload).

Run: python scripts/qml-dev-server.py   (it also runs `adb reverse tcp:8000 tcp:8000`)
Then start the debug app; saving a .qml file reloads its window.
GET /rev = newest mtime under qml/. GET <dir>/qmldir is generated: the dir's .qml files, empty for qml/ itself
(the module's own Theme/Effects singletons must not be shadowed by plain types).
"""
import http.server
import os
import subprocess

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "qml")
PORT = 8000


def revision():
    newest = 0.0
    for folder, _, files in os.walk(ROOT):
        for name in files:
            newest = max(newest, os.path.getmtime(os.path.join(folder, name)))
    return str(newest).encode()


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def send_bytes(self, body, kind):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/rev":
            return self.send_bytes(revision(), "text/plain")
        if path.endswith("/qmldir"):
            folder = os.path.normpath(os.path.join(ROOT, path.lstrip("/")[: -len("qmldir")]))
            if not folder.startswith(os.path.normpath(ROOT)) or not os.path.isdir(folder):
                return self.send_error(404)
            lines = []
            if folder != os.path.normpath(ROOT):
                lines = [f"{n[:-4]} 1.0 {n}" for n in sorted(os.listdir(folder)) if n.endswith(".qml")]
            return self.send_bytes(("\n".join(lines) + "\n").encode(), "text/plain")
        return super().do_GET()

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    subprocess.run(["adb", "reverse", f"tcp:{PORT}", f"tcp:{PORT}"], check=False)
    print(f"Serving {os.path.normpath(ROOT)} on 127.0.0.1:{PORT}")
    http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
