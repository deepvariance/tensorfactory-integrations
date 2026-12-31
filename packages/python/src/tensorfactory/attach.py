"""A live connection to one program in a sandbox: GET /v1/sandboxes/{id}/attach (SPEC.md "Sandbox commands"), as the
npm package's lib/attach.js. A small WebSocket client (RFC 6455) on the standard library's socket and ssl. Every frame
is JSON text, `data` is base64.

The caller passes the Authorization header. A redirect is not followed: any answer other than 101 raises Refused.
Uploads and piped input go out in 8 KiB frames, each sent whole before the next is read, so a large file is never held
in memory, and at most INPUT_WINDOW bytes are out that the server has not yet said it took. Output needs no answer: each
frame is written and flushed before the next is read, so while our output is blocked the server waits for us.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import signal
import socket
import ssl
import struct
import sys
import threading
import time
import urllib.parse
from typing import Any, BinaryIO, Callable

try:
    import select
    import termios
    import tty
except ImportError:  # Windows: no live terminal from Python
    termios = None  # type: ignore[assignment]

GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
CHUNK = 8 * 1024
# Input bytes sent that the server has not yet confirmed with a `taken` frame, at most. The server closes at twice this.
INPUT_WINDOW = 1024 * 1024
# Without a tty, input under JOIN_BYTES waits up to JOIN_S for more, so a program that writes line by line does not
# cost a frame a line: the server ends a session with too many small frames.
JOIN_BYTES = 1024
JOIN_S = 0.01
PING_S = 20.0
# Without a tty, a {"type":"ping"} frame this often tells the server we are still here, so a quiet program keeps running.
HERE_S = 30.0
MAX_MISSED = 3
LIVE = termios is not None
SIGNALS = [getattr(signal, s) for s in ("SIGINT", "SIGTERM", "SIGHUP") if hasattr(signal, s)]
# Undoes what a full-screen program set and could not undo when it was cut off: the alternate screen, a hidden cursor,
# mouse reports and bracketed paste.
RESET = b"\x1b[?1049l\x1b[?25h\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l"
# Ctrl-Z as a terminal sends it: the plain byte, or the two longer forms a program can ask for (Kitty's and xterm's).
# With Alt the byte has an Escape before it, which alone would interrupt a coding agent.
CTRL_Z = re.compile(rb"\x1b?\x1a|\x1b\[122(:\d*)*;(5|69|133|197)(:\d)?u|\x1b\[27;5;122~")
PASTE_START, PASTE_END = b"\x1b[200~", b"\x1b[201~"


def without_ctrl_z() -> Callable[[bytes], bytes]:
    """Takes Ctrl-Z out of what is typed, read by read, and leaves a paste as it is. A paste and its marks may span
    reads."""
    pasting, tail = False, b""  # tail: the end of the last read, which may be the start of a mark

    def typed(rest: bytes) -> bytes:
        nonlocal pasting, tail
        out = b""
        while rest:
            both = tail + rest
            at = both.find(PASTE_END if pasting else PASTE_START)
            up_to = len(rest) if at < 0 else at + len(PASTE_END) - len(tail)
            part = rest[:up_to]
            out += part if pasting else CTRL_Z.sub(b"", part)
            rest = rest[up_to:]
            tail = both[1 - len(PASTE_END):] if at < 0 else b""
            if at >= 0:
                pasting = not pasting
        return out
    return typed


class Refused(Exception):
    """The API answered the upgrade with HTTP `status` and `body` instead of switching to a WebSocket."""

    def __init__(self, status: int, body: bytes):
        super().__init__(f"HTTP {status}")
        self.status, self.body = status, body


def _body(f: BinaryIO, headers: dict[str, str]) -> bytes:
    if "chunked" in headers.get("transfer-encoding", "").lower():
        out = b""
        while True:
            n = int(f.readline(1024).split(b";")[0].strip() or b"0", 16)
            if not n:
                return out
            out += f.read(n)
            f.readline(1024)
    if headers.get("content-length", "").isdigit():
        return f.read(int(headers["content-length"]))
    return f.read()


def open_socket(url: str, headers: dict[str, str], timeout: float = 60) -> Socket:
    """Asks for the WebSocket: the Socket on 101, Refused for any other answer, OSError when the API cannot be
    reached or does not answer in `timeout` seconds."""
    u = urllib.parse.urlsplit(url)
    raw = socket.create_connection((u.hostname, u.port or (443 if u.scheme == "https" else 80)), timeout=timeout)
    sock: socket.socket = raw
    try:
        if u.scheme == "https":
            tls = ssl.create_default_context()
            tls.minimum_version = ssl.TLSVersion.TLSv1_2  # Python 3.9 still allows 1.0 and 1.1
            sock = tls.wrap_socket(raw, server_hostname=u.hostname)
        key = base64.b64encode(os.urandom(16)).decode()
        lines = [f"GET {u.path} HTTP/1.1", f"Host: {u.netloc}", "Connection: Upgrade", "Upgrade: websocket",
                 "Sec-WebSocket-Version: 13", f"Sec-WebSocket-Key: {key}", *(f"{k}: {v}" for k, v in headers.items())]
        sock.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())
        f = sock.makefile("rb")
        status_line = f.readline(65536).split(None, 2)
        if len(status_line) < 2 or not status_line[1].isdigit():
            raise OSError("not an HTTP answer")
        status = int(status_line[1])
        answer: dict[str, str] = {}
        while True:
            line = f.readline(65536)
            if line in (b"\r\n", b"\n", b""):
                break
            name, _, value = line.decode("latin-1").partition(":")
            answer[name.strip().lower()] = value.strip()
        if status != 101:
            raise Refused(status, _body(f, answer))
        want = base64.b64encode(hashlib.sha1(key.encode() + GUID).digest()).decode()
        if answer.get("sec-websocket-accept") != want:
            raise OSError("not a WebSocket answer")
        sock.settimeout(None)
        return Socket(sock, f)
    except BaseException:
        sock.close()
        raise


class Socket:
    """One WebSocket. `receive` reads (one thread at a time), `send` and `close` write (from any thread)."""

    def __init__(self, sock: socket.socket, f: BinaryIO):
        self._sock, self._f = sock, f
        self._lock = threading.Lock()
        self.closing = False
        self.missed = 0  # pings since the server last sent a frame
        self._room = threading.Condition()
        self._untaken = 0
        self._gone = False

    def _write(self, op: int, data: bytes) -> None:
        n = len(data)
        if n < 126:
            head = bytes([0x80 | op, 0x80 | n])
        elif n < 65536:
            head = bytes([0x80 | op, 0x80 | 126]) + struct.pack(">H", n)
        else:
            head = bytes([0x80 | op, 0x80 | 127]) + struct.pack(">Q", n)
        mask = os.urandom(4)
        key = (mask * (n // 4 + 1))[:n]
        body = (int.from_bytes(data, "big") ^ int.from_bytes(key, "big")).to_bytes(n, "big") if n else b""
        with self._lock:
            if self.closing and op != 0x8:
                return
            self._sock.sendall(head + mask + body)

    def send(self, obj: dict[str, Any]) -> None:
        """Sends one JSON frame. Raises OSError when the connection is gone."""
        self._write(0x1, json.dumps(obj, separators=(",", ":")).encode())

    def stdin(self, data: bytes) -> None:
        """Sends input as one stdin frame, once the server has taken enough that it fits in INPUT_WINDOW. Nothing is
        sent once the connection is ending."""
        with self._room:
            while self._untaken + len(data) > INPUT_WINDOW and not (self._gone or self.closing):
                self._room.wait(0.5)
            if self._gone or self.closing:
                return
            self._untaken += len(data)
        self.send({"type": "stdin", "data": base64.b64encode(data).decode()})

    def taken(self, n: int) -> None:
        """The server took `n` input bytes: input waiting for room goes on."""
        with self._room:
            self._untaken = max(0, self._untaken - n)
            self._room.notify_all()

    def close(self, code: int = 1000) -> None:
        """Sends a close frame once. The socket itself is closed by `shutdown`."""
        if self.closing:
            return
        try:
            self._write(0x8, struct.pack(">H", 1000 if code == 1005 else code))
        except OSError:
            pass
        self.closing = True

    def ping(self) -> None:
        self.missed += 1
        self._write(0x9, b"")

    def shutdown(self) -> None:
        """Ends the socket, also under a thread that waits in `receive`."""
        with self._room:
            self._gone = True
            self._room.notify_all()
        try:
            self._sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self._sock.close()

    def _read(self, n: int) -> bytes:
        data = self._f.read(n) if n else b""
        if len(data) < n:
            raise EOFError
        return data

    def receive(self) -> dict[str, Any] | None:
        """The next JSON object from the server; None once the connection has ended, cleanly or not."""
        parts: list[bytes] | None = None
        try:
            while True:
                b0, b1 = self._read(2)
                self.missed = 0
                if b1 & 0x80:  # a server never masks its frames (RFC 6455 5.1)
                    return None
                n = b1 & 0x7F
                if n == 126:
                    n = struct.unpack(">H", self._read(2))[0]
                elif n == 127:
                    n = struct.unpack(">Q", self._read(8))[0]
                payload = self._read(n)
                op = b0 & 0x0F
                if op == 0x8:
                    self.close(struct.unpack(">H", payload[:2])[0] if len(payload) >= 2 else 1000)
                    return None
                if op == 0x9:
                    self._write(0xA, payload)
                    continue
                if op == 0xA:
                    continue
                if op in (0x1, 0x2):
                    parts = [payload]
                elif op == 0x0 and parts is not None:
                    parts.append(payload)
                else:
                    return None
                if b0 & 0x80:
                    try:
                        msg = json.loads(b"".join(parts).decode("utf-8"))
                    except ValueError:
                        msg = None
                    parts = None
                    if isinstance(msg, dict):
                        return msg
        except (EOFError, OSError, ValueError):
            return None


def _writer(stream: Any) -> Callable[[bytes], None]:
    """Writes bytes to a text stream's binary buffer (or as text when it has none), flushed at once."""
    buf = getattr(stream, "buffer", None)

    def write(data: bytes) -> None:
        if buf is not None:
            buf.write(data)
            buf.flush()
        else:
            stream.write(data.decode("utf-8", "replace"))
            stream.flush()

    return write


def arriving(fd: int) -> Callable[[float], bool] | None:
    """Whether more input comes on `fd` within a number of seconds, or None where select cannot watch a pipe (Windows):
    there small input is not joined."""
    if not LIVE:
        return None
    return lambda seconds: bool(select.select([fd], [], [], seconds)[0])


def pump(ws: Socket, read: Callable[[int], bytes], more: Callable[[float], bool] | None = None) -> None:
    """Sends what `read` gives as stdin frames of at most 8 KiB, within the input window, then close_stdin. With
    `more`, a read under JOIN_BYTES waits up to JOIN_S for more, and what came goes together; the end of the input
    sends what is waiting at once. A read or write that fails ends the connection, so the program is not left waiting
    for the rest."""
    try:
        ended = False
        while not ended:
            data = read(CHUNK)
            if not data:
                break
            if more is not None and len(data) < JOIN_BYTES:
                until = time.monotonic() + JOIN_S
                while len(data) < CHUNK:
                    left = until - time.monotonic()
                    if left <= 0 or not more(left):
                        break
                    extra = read(CHUNK - len(data))
                    if not extra:
                        ended = True
                        break
                    data += extra
            for i in range(0, len(data), CHUNK):
                ws.stdin(data[i:i + CHUNK])
        ws.send({"type": "close_stdin"})
    except (OSError, ValueError):
        ws.close()


class Session:
    """Reads one program's frames on a thread: output to `stdout` and `stderr`, `ready` and `done` events, and
    `result`: ("exit", code), ("error", message), ("closed", why) when our output is closed (| head), or None when the
    connection ended without any (lost)."""

    def __init__(self, ws: Socket, stdout: Any, stderr: Any, wake: Callable[[], None] = lambda: None):
        self.ws, self.wake = ws, wake
        self.out, self.err = _writer(stdout), _writer(stderr)
        self.ready, self.done = threading.Event(), threading.Event()
        self.result: tuple[str, Any] | None = None
        self._writing = False

    def _keep_alive(self) -> None:
        """Pings the server every PING_S: a program that prints nothing for minutes is not cut off by an idle limit on
        the way, and after MAX_MISSED pings without a frame back the connection ends, so a terminal never hangs on a
        dead network."""
        while not self.done.wait(PING_S):
            if self._writing:  # our own output is full: nothing is read, so nothing can answer
                self.ws.missed = 0
            elif self.ws.missed >= MAX_MISSED:
                self.ws.shutdown()
                return
            else:
                try:
                    self.ws.ping()
                except OSError:
                    return  # the reader reports it

    def _say_here(self) -> None:
        """Without a tty, a ping frame every HERE_S until the end, on its own thread so it also runs while our output
        is blocked or our input has ended: the server ends a connection that stays silent, and a frozen client should
        not hold one open."""
        while not self.done.wait(HERE_S):
            try:
                self.ws.send({"type": "ping"})
            except OSError:
                return  # the reader reports it

    def start(self, frame: dict[str, Any]) -> None:
        threading.Thread(target=self._read, daemon=True).start()
        threading.Thread(target=self._keep_alive, daemon=True).start()
        if not frame.get("tty"):
            threading.Thread(target=self._say_here, daemon=True).start()
        try:
            self.ws.send(frame)
        except OSError:
            self.ws.shutdown()

    def _read(self) -> None:
        try:
            while True:
                m = self.ws.receive()
                if m is None:
                    return
                kind, data = m.get("type"), m.get("data")
                if kind == "ready":
                    self.ready.set()
                    self.wake()
                elif kind in ("stdout", "stderr") and isinstance(data, str):
                    raw = base64.b64decode(data)
                    self._writing = True
                    try:
                        (self.out if kind == "stdout" else self.err)(raw)
                    except (OSError, ValueError) as e:
                        self.result = ("closed", e)
                        return
                    self._writing = False
                elif kind == "taken" and isinstance(m.get("bytes"), int) and m["bytes"] > 0:
                    self.ws.taken(m["bytes"])
                elif kind == "exit":
                    self.result = ("exit", m.get("exit_code"))
                    return
                elif kind == "error":
                    self.result = ("error", str(m.get("message")))
                    return
        except (OSError, ValueError):
            return
        finally:
            self.ws.close()
            self.ws.shutdown()
            self.ready.set()
            self.done.set()
            self.wake()

    def wait(self) -> None:
        """Waits for the end in short steps, so Ctrl-C (KeyboardInterrupt) still reaches the caller on every
        platform."""
        while not self.done.wait(0.2):
            pass


def run(ws: Socket, frame: dict[str, Any], source: Callable[[int], bytes] | None, stdout: Any,
        stderr: Any, more: Callable[[float], bool] | None = None) -> tuple[str, Any] | None:
    """Runs one program without a tty: what `source(n)` reads is sent as its stdin (None: stdin is closed at once),
    small reads joined when `more` says more is coming (pump). Answers the session's result. Ctrl-C raises
    KeyboardInterrupt after closing the connection."""
    s = Session(ws, stdout, stderr)
    try:
        s.start(frame)
        while not s.ready.wait(0.2):
            pass
        if not s.done.is_set():
            if source is None:
                try:
                    ws.send({"type": "close_stdin"})
                except OSError:
                    pass
            else:
                threading.Thread(target=pump, args=(ws, source, more), daemon=True).start()
        s.wait()
    except KeyboardInterrupt:
        ws.close()
        ws.shutdown()
        raise
    return s.result


def size() -> tuple[int, int]:
    """The terminal's rows and columns, whole numbers from 1 to 1000."""
    try:
        cols, rows = os.get_terminal_size(sys.stdout.fileno())
    except (OSError, ValueError):
        cols, rows = 80, 24
    return (min(rows, 1000) if rows > 0 else 24), (min(cols, 1000) if cols > 0 else 80)


class _Signal(Exception):
    def __init__(self, signum: int):
        super().__init__(signum)
        self.signum = signum


def terminal(ws: Socket, frame: dict[str, Any], drop_ctrl_z: bool = False) -> tuple[str, Any] | None:
    """Runs `frame` with a tty, our terminal in raw mode: every key, Ctrl-C too, goes to the program in the sandbox,
    and a resize of our window is sent on (SIGWINCH). The terminal is put back on a normal end, an error, SIGINT,
    SIGTERM and SIGHUP, with RESET first unless the program exited by itself; after a signal this exits with 128 plus
    its number. POSIX only (LIVE)."""
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    wake_r, wake_w = os.pipe()
    resized = [False]

    def wake() -> None:
        try:
            os.write(wake_w, b".")
        except OSError:
            pass

    def on_winch(signum: int, frame_: Any) -> None:
        resized[0] = True
        wake()

    def on_signal(signum: int, frame_: Any) -> None:
        raise _Signal(signum)

    handlers = {s: signal.signal(s, on_signal) for s in SIGNALS}
    handlers[signal.SIGWINCH] = signal.signal(signal.SIGWINCH, on_winch)
    s = Session(ws, sys.stdout, sys.stderr, wake)
    try:
        tty.setraw(fd)
        rows, cols = size()
        s.start({**frame, "rows": rows, "cols": cols})
        typed = without_ctrl_z() if drop_ctrl_z else None
        while not s.done.is_set():
            ready = s.ready.is_set()
            r, _, _ = select.select([fd, wake_r] if ready else [wake_r], [], [])
            if wake_r in r:
                os.read(wake_r, 512)
                if resized[0]:
                    resized[0] = False
                    rows, cols = size()
                    ws.send({"type": "resize", "rows": rows, "cols": cols})
            if fd in r and not s.done.is_set():
                try:
                    data = os.read(fd, CHUNK)
                except OSError:
                    data = b""
                # raw mode has no end of input: the terminal is gone, also when the shell ignores SIGHUP
                if not data:
                    raise _Signal(signal.SIGHUP)
                if typed:
                    data = typed(data)
                if data:
                    ws.stdin(data)
    except OSError:
        s.done.wait(1)  # the connection broke while sending: the session's reader reports it
    except _Signal as e:
        ws.close()
        ws.shutdown()
        raise SystemExit(128 + e.signum) from None
    finally:
        if s.result is None or s.result[0] != "exit":
            try:
                os.write(sys.stdout.fileno(), RESET)
            except OSError:
                pass
        # what was typed or reported by the mouse for the program is dropped, not left for the shell
        termios.tcsetattr(fd, termios.TCSAFLUSH, saved)
        for sig, old in handlers.items():
            signal.signal(sig, old)
        os.close(wake_r)
        os.close(wake_w)
    s.wait()
    return s.result
