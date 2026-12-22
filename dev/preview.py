"""Shows the built-in apps in a normal browser, with a stand-in for the phone side. For development without a Mac.

Run: python dev/preview.py   then open http://localhost:8799
"""
import http.server
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent / "Resources"
MOCK = (pathlib.Path(__file__).resolve().parent / "mock.js").read_text(encoding="utf-8")
APPS = ["notes", "files", "editor", "calculator", "settings"]


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=str(ROOT), **k)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/":
            return self.html("".join(f'<p><a href="/apps/{a}/index.html">{a}</a></p>' for a in APPS))
        if path == "/input-test":
            return self.html((pathlib.Path(__file__).resolve().parent / "input-test.html").read_text(encoding="utf-8"))
        target = (ROOT / path.lstrip("/")).resolve()
        if target.suffix == ".html" and target.is_file() and ROOT in target.parents:
            return self.html(target.read_text(encoding="utf-8").replace("<style>", f"<script>{MOCK}</script><style>", 1))
        super().do_GET()

    def html(self, text):
        data = text.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)


http.server.ThreadingHTTPServer(("127.0.0.1", 8799), Handler).serve_forever()
