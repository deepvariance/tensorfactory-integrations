"""A stand-in for the TensorFactory API on 127.0.0.1, for tests: no real API is ever called."""

import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))


class Api:
    """`routes` maps (method, path without query) to a function of the request that answers (status, headers, body);
    a dict or list body goes out as JSON. `seen` records every request as {method, path, headers, body}."""

    def __init__(self):
        api = self
        self.routes = {}
        self.seen = []

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def answer(self):
                n = int(self.headers.get("Content-Length") or 0)
                req = {"method": self.command, "path": self.path, "headers": self.headers, "body": self.rfile.read(n)}
                api.seen.append(req)
                fn = api.routes.get((self.command, self.path.split("?")[0]))
                if fn:
                    status, headers, body = fn(req)
                else:
                    status, headers, body = 404, {}, {"error": {"type": "not_found", "message": "No such route."}}
                if isinstance(body, (dict, list)):
                    body = json.dumps(body).encode()
                    headers = {"Content-Type": "application/json", **headers}
                self.send_response(status)
                for k, v in headers.items():
                    self.send_header(k, v)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            do_GET = do_POST = do_PUT = do_DELETE = answer

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.origin = f"http://127.0.0.1:{self.server.server_port}"
        self.url = self.origin + "/v1"

    def close(self):
        self.server.shutdown()
        self.server.server_close()


def ok(body, status=200, headers=None):
    return lambda req: (status, headers or {}, body)


def steps(*answers):
    """A route that gives each answer in turn, then the last one again."""
    left = list(answers)
    return lambda req: left.pop(0) if len(left) > 1 else left[0]


def body_json(req):
    return json.loads(req["body"])


PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 16
