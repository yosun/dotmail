from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import inbox, mail_auth
from settings import cfg


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        inbox.handle(self, cfg, True)

    def do_GET(self):
        if self.path.startswith("/mail-result/"):
            return mail_auth.show_result(self, cfg)
        if self.path.startswith("/?"):
            return mail_auth.callback(self, cfg)
        if self.path == cfg["path"] + "inbox":
            return inbox.handle(self, cfg, False)
        if (
            self.headers.get("Host") != "127.0.0.1:" + str(cfg["port"])
            or self.path != cfg["path"]
        ):
            self.send_error(404)
            return
        try:
            data = Path(__file__).with_name("index.html").read_bytes()
        except OSError:
            self.send_error(503)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; connect-src 'self'",
        )
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    print("Open this private URL in your own browser (do not share):")
    print("http://127.0.0.1:" + str(cfg["port"]) + cfg["path"])
    ThreadingHTTPServer(("127.0.0.1", cfg["port"]), Handler).serve_forever()
