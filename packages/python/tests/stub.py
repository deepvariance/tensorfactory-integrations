"""A stand-in for the TensorFactory API on 127.0.0.1, for tests: no real API is ever called."""

import base64
import hashlib
import json
import struct
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))


class Conn:
    """One accepted WebSocket. `frames` holds every client message, `pongs` every pong's payload; `masked` stays
    True while every client frame was masked. `on(fn)` calls fn(message) for each message from then on."""

    def __init__(self, rfile, wfile, sock):
        self.rfile, self.wfile, self.sock = rfile, wfile, sock
        self.frames, self.pongs, self.handlers = [], [], []
        self.pings, self.deaf = 0, False
        self.masked, self.closed = True, None
        self.lock = threading.Lock()

    def on(self, fn):
        self.handlers.append(fn)

    def frame(self, op, data, fin=True):
        n = len(data)
        b0 = (0x80 if fin else 0) | op
        if n < 126:
            head = bytes([b0, n])
        elif n < 65536:
            head = bytes([b0, 126]) + struct.pack(">H", n)
        else:
            head = bytes([b0, 127]) + struct.pack(">Q", n)
        with self.lock:
            try:
                self.wfile.write(head + data)
                self.wfile.flush()
            except OSError:
                pass

    def send(self, obj, parts=1):
        """A JSON message, in `parts` fragments with a ping between the first two when parts > 1."""
        data = json.dumps(obj).encode()
        if parts == 1:
            return self.frame(0x1, data)
        step = -(-len(data) // parts)
        for i in range(parts):
            self.frame(0x1 if i == 0 else 0x0, data[i * step:(i + 1) * step], i == parts - 1)
            if i == 0:
                self.frame(0x9, b"are you there")

    def out(self, data, stream="stdout", parts=1):
        data = data.encode() if isinstance(data, str) else data
        self.send({"type": stream, "data": base64.b64encode(data).decode()}, parts)

    def exit(self, code):
        self.send({"type": "exit", "exit_code": code})
        self.frame(0x8, struct.pack(">H", 1000))

    def drop(self):
        """Ends the connection with no close frame, as a lost network would."""
        import socket
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass

    def serve(self, program):
        """Reads client frames until the connection ends; the first `start` message goes to program(conn, start)."""
        started = False
        while True:
            head = self.rfile.read(2)
            if len(head) < 2:
                return
            n = head[1] & 0x7F
            if n == 126:
                n = struct.unpack(">H", self.rfile.read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self.rfile.read(8))[0]
            mask = self.rfile.read(4) if head[1] & 0x80 else b"\0\0\0\0"
            if not head[1] & 0x80:
                self.masked = False
            payload = bytes(b ^ mask[i & 3] for i, b in enumerate(self.rfile.read(n)))
            op = head[0] & 0x0F
            if op == 0xA:
                self.pongs.append(payload.decode())
            elif op == 0x9:
                self.pings += 1
                if not self.deaf:
                    self.frame(0xA, payload)
            elif op == 0x8:
                self.closed = struct.unpack(">H", payload[:2])[0] if len(payload) >= 2 else 1005
                return
            elif op == 0x1:
                msg = json.loads(payload)
                self.frames.append(msg)
                if not started and msg.get("type") == "start":
                    started = True
                    program(self, msg)
                    continue
                for fn in list(self.handlers):
                    fn(msg)


def read_stdin(conn, done):
    """Collects stdin frames until close_stdin, then calls done(bytes). Each frame is taken at once, as a quick program
    would."""
    parts = []

    def on(m):
        if m["type"] == "stdin":
            parts.append(base64.b64decode(m["data"]))
            conn.send({"type": "taken", "bytes": len(parts[-1])})
        if m["type"] == "close_stdin":
            done(b"".join(parts))

    conn.on(on)


class Api:
    """`routes` maps (method, path without query) to a function of the request that answers (status, headers, body);
    a dict or list body goes out as JSON. `seen` records every request as {method, path, headers, body}.
    An answer that names its own Content-Length or Transfer-Encoding goes out as it is, so it can break off.

    A request with `Upgrade: websocket` to a path in `sockets` becomes a WebSocket served by `sockets[path]`, a
    program(conn, start); its Conn is added to `conns`. Any other upgrade is answered by `routes` as usual."""

    def __init__(self):
        api = self
        self.routes = {}
        self.seen = []
        self.sockets = {}
        self.conns = []

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def answer(self):
                n = int(self.headers.get("Content-Length") or 0)
                req = {"method": self.command, "path": self.path, "headers": self.headers, "body": self.rfile.read(n)}
                api.seen.append(req)
                program = api.sockets.get(self.path)
                if program and (self.headers.get("Upgrade") or "").lower() == "websocket":
                    key = self.headers["Sec-WebSocket-Key"].encode()
                    accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
                    self.send_response(101)
                    self.send_header("Upgrade", "websocket")
                    self.send_header("Connection", "Upgrade")
                    self.send_header("Sec-WebSocket-Accept", accept.decode())
                    self.end_headers()
                    self.wfile.flush()
                    self.close_connection = True
                    conn = Conn(self.rfile, self.wfile, self.connection)
                    api.conns.append(conn)
                    conn.serve(program)
                    return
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
                if not {"Content-Length", "Transfer-Encoding"} & headers.keys():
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
