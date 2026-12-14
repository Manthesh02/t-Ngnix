import json
import os
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

SERVICE = os.environ.get("SERVICE_NAME", "service-x")
PORT = int(os.environ.get("PORT", "8000"))
BIND = os.environ.get("BIND_HOST", "0.0.0.0")
STATIC_FALLBACK = os.environ.get("STATIC_FALLBACK", "0") == "1"

class Handler(SimpleHTTPRequestHandler):
    server_version = "demo"
    sys_version = ""

    def _json(self, code, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _route(self):
        path = self.path.split("?", 1)[0]
        if path in ("/", "/health"):
            self._json(200, {"service": SERVICE, "status": "ok"})
            return True
        return False

    def do_GET(self):
        if self._route():
            return
        if STATIC_FALLBACK:
            return super().do_GET()
        self._json(404, {"service": SERVICE, "error": "not found"})

    def do_HEAD(self):
        if self._route():
            return
        if STATIC_FALLBACK:
            return super().do_HEAD()
        self._json(404, {"service": SERVICE, "error": "not found"})

    def log_message(self, fmt, *args):
        print(f"[{SERVICE}] {self.address_string()} {fmt % args}", flush=True)

if __name__ == "__main__":
    print(f"{SERVICE} listening on {BIND}:{PORT} static_fallback={STATIC_FALLBACK}", flush=True)
    ThreadingHTTPServer((BIND, PORT), Handler).serve_forever()
