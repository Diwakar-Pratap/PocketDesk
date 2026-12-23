"""Shows the built-in apps in a normal browser, with a stand-in for the phone side, and checks input.js there.

Run: python dev/preview.py   then open http://localhost:8799
"""
import http.server
import pathlib

DEV = pathlib.Path(__file__).resolve().parent
ROOT = DEV.parent / "Resources"
MOCK = (DEV / "mock.js").read_text(encoding="utf-8")
APPS = ["notes", "photos", "contacts", "calendar", "files", "editor", "calculator", "settings"]


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=str(ROOT), **k)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/":
            links = [(a, f"/apps/{a}/index.html") for a in APPS] + [("Checks for input.js", "/dev/input-test.html")]
            return self.html("".join(f'<p><a href="{u}">{t}</a></p>' for t, u in links))
        if path.startswith("/dev/"):
            # Only for the page that checks input.js.
            name = path[5:]
            if name not in ("input-test.html", "input-frame.html", "native.js"):
                return self.send_error(404)
            return self.html((DEV / name).read_text(encoding="utf-8"), "text/javascript" if name.endswith(".js") else "text/html")
        target = (ROOT / path.lstrip("/")).resolve()
        if target.suffix == ".html" and target.is_file() and ROOT in target.parents:
            return self.html(target.read_text(encoding="utf-8").replace("<style>", f"<script>{MOCK}</script><style>", 1))
        super().do_GET()

    def html(self, text, kind="text/html"):
        data = text.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", f"{kind}; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


http.server.ThreadingHTTPServer(("127.0.0.1", 8799), Handler).serve_forever()
