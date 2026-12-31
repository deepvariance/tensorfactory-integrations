"""A dependency-free client for the TensorFactory API (https://tensorfactory.ai/docs/).

The key leaves this process only as the Authorization header of a request to the base URL: never in a URL, never in
an error message (an error body that echoes it shows "[your key]"). The base URL must be https (plain http only to
this machine), and redirects are refused, so the header cannot follow one to another host. Signed download links
are fetched without the key. Nothing is retried: a create is not idempotent.
"""

from __future__ import annotations

import base64
import contextlib
import http.client
import json
import mimetypes
import os
import platform
import re
import socket
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from pathlib import Path
from typing import Any, Callable, Iterator

from ._version import __version__

DEFAULT_BASE_URL = "https://api.tensorfactory.ai/v1"
USER_AGENT = f"tensorfactory-python/{__version__}"
KEY_RE = re.compile(r"[\x21-\x7e]+")
# An id goes into the URL path: plain characters only, so `..` or `/` cannot reach another route.
ID_RE = re.compile(r"[A-Za-z0-9_-]{1,128}")
LOOPBACK = {"127.0.0.1", "localhost", "::1"}
IMAGES = ("image/jpeg", "image/png", "image/webp")
VIDEOS = ("video/mp4", "video/quicktime")
KIND_NAMES = {"image/jpeg": "JPEG", "image/png": "PNG", "image/webp": "WebP", "video/mp4": "MP4", "video/quicktime": "MOV"}
# Generation fields that take an image: a link, a data: URL or an upload id, or here also a Path or bytes.
IMAGE_FIELDS = ("image", "image_2", "image_3", "image_4", "mask")
# What speedtest asks for, as the `speedtest` command does: a long, steady reply
SPEED_PROMPT = "Count from 1 to 200, separated by spaces."
# The fields status() keeps of each model on GET /models
STATUS_FIELDS = ("id", "name", "kind", "status", "price_per_million_tokens_usd", "context_length", "stats")
# The clock status(), speedtest() and the retries read, and their pause (tests replace both)
_now = time.monotonic
_sleep = time.sleep
# How long a poll or download of a started run is tried again without one good answer: as long as a run may queue. When
# the API answers and every answer is a 5xx, it is broken, and the shorter time counts.
RETRY_S = 20 * 60
RETRY_5XX_S = 2 * 60
RETRY_START_S = 60   # to start a run: nothing is charged yet, so the caller hears of a dead connection soon
START_S = 240   # for the answer to one start. For some models the API makes the image first, for up to 3 minutes
# Where feedback goes, as `tf feedback` sends it: an issue on the integrations repo, or an email
ISSUES_URL = "https://github.com/deepvariance/tensorfactory-integrations/issues/new"
SUPPORT_EMAIL = "support@tensorfactory.ai"


def build_feedback_links(message: str, kind: str = "Feedback") -> dict[str, str]:
    """Links that open your feedback filled in, as `tf feedback` does: "issue" starts a GitHub issue, "email" a
    message to support@tensorfactory.ai. Nothing is sent from here: open one and send it yourself. The text adds this
    package's version and the OS, never the key."""
    if not message.strip():
        raise ValueError("the message is empty")
    subject = f"{kind}: {message.strip()[:70]}"
    body = f"{message.strip()}\n\n---\ntensorfactory {__version__} (Python) on {platform.system()} {platform.release()}"

    def q(text: str) -> str:
        return urllib.parse.quote(text, safe="")

    return {"issue": f"{ISSUES_URL}?title={q(subject)}&body={q(body)}",
            "email": f"mailto:{SUPPORT_EMAIL}?subject={q(subject)}&body={q(body)}"}


def _middle(values: list[Any]) -> Any:
    """The middle of the values that are set (the lower of the two middle ones for an even count), as the command
    shows; None when none is set."""
    xs = sorted(v for v in values if v is not None)
    return xs[(len(xs) - 1) // 2] if xs else None


class TensorFactoryError(Exception):
    """An API error.

    `status` is the HTTP status, 0 when there was none: no answer, a stream that broke or sent an error, or a job
    that failed. `type`, `field` and `retry_after_s` come from the API's error (`type` is the failed job's error
    type, and "timeout" when no answer came within the client's timeout), `body` is the API's whole answer when it
    sent one. `id` is the run's id when the error came after `generate()` or `video()` had started one.
    `idempotency_key` is the key `generate()` sent when starting the run failed: the run may be on its way all the same,
    and the same call with this key answers it and does not pay twice.
    """

    def __init__(self, status: int, message: str, body: Any = None, *, type: str | None = None,
                 field: str | None = None, retry_after_s: int | None = None):
        super().__init__(f"{status}: {message}" if status else message)
        self.status, self.message, self.body = status, message, body
        self.type, self.field, self.retry_after_s = type, field, retry_after_s
        self.id: str | None = None
        self.idempotency_key: str | None = None
        self._lost = False  # no whole answer came: the connection failed, broke off or timed out
        self._text: str | None = None  # the answer as it came, key hidden: the CLI's --json prints it


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """urllib would follow a redirect with the Authorization header: answer the 3xx as it is instead."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


_opener = urllib.request.build_opener(_NoRedirect)


def saved_key() -> str | None:
    """The key the setup saved, in $XDG_CONFIG_HOME/tensorfactory/api_key (default ~/.config). Refused when that is
    not a plain file (a link could point the client at someone else's file), as install.sh does."""
    file = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "tensorfactory" / "api_key"
    if os.path.lexists(file) and not (file.is_file() and not file.is_symlink()):
        raise TensorFactoryError(0, f"{file} isn't a plain file, so it is not used")
    try:
        return file.read_text().strip() or None
    except OSError:
        return None


def _encrypted(u: urllib.parse.SplitResult) -> bool:
    """https, or plain http to this machine only (for local testing)."""
    return u.scheme == "https" or (u.scheme == "http" and u.hostname in LOOPBACK)


def check_base_url(raw: str) -> str:
    """The base URL without its trailing slash, or TensorFactoryError when the key would travel unencrypted or with
    extras (user, query, fragment). The message never repeats the address: it may hold a password."""
    u = urllib.parse.urlsplit(raw)
    if not _encrypted(u):
        raise TensorFactoryError(0, "the API address must be https (http only for localhost)")
    if not u.hostname or u.username or u.password or u.query or u.fragment:
        raise TensorFactoryError(0, "the API address must be a plain address, with no user, query or fragment")
    return raw.rstrip("/")


def shell_quote(word: str) -> str:
    """One word for a sandbox's sh: plain words stay as they are, anything else goes in single quotes."""
    if re.fullmatch(r"[A-Za-z0-9_@%+=:,./-]+", word):
        return word
    return "'" + word.replace("'", "'\\''") + "'"


def _seg(value: str, what: str) -> str:
    if not isinstance(value, str) or not ID_RE.fullmatch(value):
        raise ValueError(f"{value!r} is not a {what} id")
    return value


def _sniff(data: bytes) -> str | None:
    """The type of an image or video file from its first bytes."""
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data[4:8] == b"ftyp":
        return "video/quicktime" if data[8:12] == b"qt  " else "video/mp4"
    return None


def _local(value: Any, field: str, kinds: tuple[str, ...]) -> tuple[str, bytes, str] | None:
    """A local file (a Path, or bytes) as (file name, bytes, type), checked against `kinds`; None for anything else."""
    if isinstance(value, os.PathLike):
        path = Path(value)
        name, data = path.name, path.read_bytes()
    elif isinstance(value, (bytes, bytearray)):
        name, data = field, bytes(value)
    else:
        return None
    mime = _sniff(data)
    if mime not in kinds:
        raise ValueError(f"{field} must be a {', '.join(KIND_NAMES[k] for k in kinds)} file")
    return name, data, mime


def _data_url(value: Any, field: str) -> Any:
    """A local image as a data: URL; a link, a data: URL or an upload id as it is."""
    file = _local(value, field, IMAGES)
    if file is None:
        return value
    return f"data:{file[2]};base64,{base64.b64encode(file[1]).decode()}"


def _form(fields: dict[str, Any], files: dict[str, tuple[str, bytes, str]]) -> tuple[bytes, str]:
    """A multipart/form-data body and its Content-Type."""
    boundary = uuid.uuid4().hex

    def q(s: str) -> str:
        return s.replace('"', "%22").replace("\r", " ").replace("\n", " ")

    def text(v: Any) -> str:
        return ("true" if v else "false") if isinstance(v, bool) else str(v)

    parts = [
        f'--{boundary}\r\nContent-Disposition: form-data; name="{q(k)}"\r\n\r\n{text(v)}\r\n'.encode()
        for k, v in fields.items() if v is not None
    ]
    for k, (name, data, mime) in files.items():
        head = f'--{boundary}\r\nContent-Disposition: form-data; name="{q(k)}"; filename="{q(name)}"\r\n'
        parts.append(f"{head}Content-Type: {mime}\r\n\r\n".encode() + data + b"\r\n")
    parts.append(f"--{boundary}--\r\n".encode())
    return b"".join(parts), f"multipart/form-data; boundary={boundary}"


def _origin(url: str) -> str:
    u = urllib.parse.urlsplit(url)
    return f"{u.scheme}://{u.netloc}"


def _timeout(reason: Any) -> str | None:
    """The error type of a request that got no answer in time: "timeout" (socket.timeout is TimeoutError from 3.10)."""
    return "timeout" if isinstance(reason, socket.timeout) else None


def _no_answer(message: str, reason: Any) -> TensorFactoryError:
    e = TensorFactoryError(0, message, type=_timeout(reason))
    e._lost = True
    return e


def _read(r: http.client.HTTPResponse, size: int | None = None) -> bytes:
    """`size` bytes of an answer, or all of it. One that breaks off raises, also where http.client just stops: reading a
    part, it reports an early end only of a chunked answer."""
    try:
        data = r.read(size)
        if data or not r.length:
            return data
        why: Any = f"{r.length} bytes are missing"
    except (OSError, ValueError, http.client.HTTPException) as e:
        why = e
    raise _no_answer(f"the answer from {_origin(r.geturl())} broke off: {why}", why)


@contextlib.contextmanager
def _of_run(run: str) -> Iterator[None]:
    """Puts a started run's id on every error raised inside: the run is paid for, so the caller must be able to find it."""
    try:
        yield
    except TensorFactoryError as e:
        e.id, e.message = run, f"{e.message} (run {run})"
        e.args = (f"{e.status}: {e.message}" if e.status else e.message,)
        raise


@contextlib.contextmanager
def _of_start(key: str) -> Iterator[None]:
    """Puts the Idempotency-Key on every error raised inside, and in words when the run may have started all the same."""
    try:
        yield
    except TensorFactoryError as e:
        e.idempotency_key = key
        if e._lost or e.status >= 500:
            e.message = f"{e.message} (it may have started: ask again with idempotency_key={key!r})"
            e.args = (f"{e.status}: {e.message}" if e.status else e.message,)
        raise


def _tools_wait(tools: Any) -> int:
    """Seconds to wait for a create or tool install, well past what the API takes: it answers once it has installed each
    tool (up to 120 s each, one after another), on top of the up to 60 s a sandbox takes to start."""
    return 120 + 600 * (len(tools) if isinstance(tools, (list, tuple)) else 0)


def _json(status: int, raw: bytes) -> Any:
    if not raw.strip():
        return None
    try:
        return json.loads(raw)
    except ValueError:
        raise TensorFactoryError(status, f"unexpected reply (not JSON) with HTTP {status}") from None


class TensorFactory:
    """Client for the API.

    api_key: defaults to TENSORFACTORY_API_KEY, then the key the setup (`tensorfactory login`) saved.
    base_url: defaults to TENSORFACTORY_BASE_URL, then https://api.tensorfactory.ai/v1.
    timeout: seconds to wait for each answer to start or continue. While a model starts, the API can hold a call
        open without a byte for many minutes, so the default waits up to 30 minutes. Lower it to fail fast.
    """

    def __init__(self, api_key: str | None = None, base_url: str | None = None, timeout: float = 1800):
        key = (api_key or os.environ.get("TENSORFACTORY_API_KEY") or saved_key() or "").strip()
        if not key:
            raise TensorFactoryError(0, "no API key: set TENSORFACTORY_API_KEY or run `tensorfactory login`")
        if not KEY_RE.fullmatch(key):
            raise TensorFactoryError(0, "the API key has characters a key cannot have")
        self.api_key = key
        self.base_url = check_base_url(base_url or os.environ.get("TENSORFACTORY_BASE_URL") or DEFAULT_BASE_URL)
        self.timeout = timeout
        self.sandboxes = Sandboxes(self)

    # ---- HTTP ----

    def _open(self, method: str, target: str, body: Any = None, *, headers: dict[str, str] | None = None,
              timeout: float | None = None):
        """Sends one request and answers the open response when it is a 2xx; raises TensorFactoryError otherwise.

        `target` is a path under the base URL, sent with the key, or a signed link (https, or http to this machine),
        sent without it.
        """
        h = {"User-Agent": USER_AGENT}
        if target.startswith("/"):
            url = self.base_url + target
            h["Authorization"] = f"Bearer {self.api_key}"
        else:
            u = urllib.parse.urlsplit(target)
            if not _encrypted(u) or u.username or u.password:
                raise TensorFactoryError(0, f"refused a link that is not https: {_origin(target)}")
            url = target
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
            h["Content-Type"] = "application/json"
        h.update(headers or {})
        req = urllib.request.Request(url, data=body, method=method, headers=h)
        try:
            return _opener.open(req, timeout=timeout or self.timeout)
        except urllib.error.HTTPError as e:
            try:
                raw = e.read()
            except OSError:
                raw = b""
            e.close()
            raise self._error(e.code, raw) from None
        except urllib.error.URLError as e:
            raise _no_answer(f"couldn't reach {_origin(url)}: {e.reason}", e.reason) from None
        except (OSError, ValueError, http.client.HTTPException) as e:  # timeouts, dropped connections
            raise _no_answer(f"no answer from {_origin(url)}: {e}", e) from None

    def _call(self, method: str, target: str, body: Any = None, *, headers: dict[str, str] | None = None,
              timeout: float | None = None) -> tuple[int, bytes]:
        """One request, read whole: (status, body) for a 2xx answer."""
        with self._open(method, target, body, headers=headers, timeout=timeout) as r:
            return r.status, _read(r)

    def _again(self, send: Callable[[], Any], most: float = RETRY_S) -> Any:
        """`send()`, tried again after a lost connection, a 429 or a 5xx, for `most` seconds: only for reading a started
        run, which goes on and is charged whether or not one read fails, or for starting one under the same
        Idempotency-Key, which answers the first run. Waits `retry_after_s`, else 1, 2, then 4 s each time."""
        start, limit, wait = _now(), min(RETRY_5XX_S, most), 1
        while True:
            try:
                return send()
            except TensorFactoryError as e:
                if e._lost or e.status == 429:
                    limit = most
                elif e.status < 500:
                    raise
                pause = e.retry_after_s or wait
                if _now() + pause > start + limit:
                    raise
            _sleep(pause)
            wait = min(wait * 2, 4)

    def _poll(self, target: str, wait: int) -> dict[str, Any]:
        """A run's state. The API answers within `wait` seconds, so a longer silence is a dead connection."""
        return self._again(lambda: self.request("GET", f"{target}?wait={wait}", timeout=wait + 30))

    def _save(self, target: str, path: str | os.PathLike) -> Path:
        """Downloads to `path` through a file beside it, so a download cut short leaves no half file at `path`."""
        dest = Path(path)
        part = dest.with_name(f".{dest.name}.{uuid.uuid4().hex[:8]}.part")
        try:
            with open(part, "xb") as f:
                with self._open("GET", target) as r:
                    while data := _read(r, 1 << 16):
                        f.write(data)
            os.replace(part, dest)
        except BaseException as e:
            part.unlink(missing_ok=True)
            if isinstance(e, (OSError, ValueError)):
                raise TensorFactoryError(0, f"couldn't save {dest}: {e}") from None
            raise
        return dest

    def _hide(self, value: Any) -> Any:
        """`value` with the key replaced by "[your key]" in every string, so no error shows it."""
        if isinstance(value, str):
            return value.replace(self.api_key, "[your key]")
        if isinstance(value, dict):
            return {k: self._hide(v) for k, v in value.items()}
        if isinstance(value, list):
            return [self._hide(v) for v in value]
        return value

    def _job_error(self, what: str, job: dict[str, Any], kind: str | None, why: Any) -> TensorFactoryError:
        """A failed or cancelled job (or one with nothing to download), its text and its job with the key hidden."""
        return TensorFactoryError(0, self._hide(f"the {what}: {why or 'no reason given'}"), self._hide(job), type=kind)

    def _error(self, status: int, raw: bytes) -> TensorFactoryError:
        # A proxy that rejects a request may echo its Authorization header: an error never shows the key.
        text = self._hide(raw.decode(errors="replace"))
        try:
            body: Any = json.loads(text)
        except ValueError:
            body = text or None
        err = body.get("error") if isinstance(body, dict) else None
        info = err if isinstance(err, dict) else {}
        msg = info.get("message") or (err if isinstance(err, str) else None)
        if not msg and 300 <= status < 400:
            msg = "the answer was a redirect, which is not followed so your key stays with the API"
        elif not msg:
            try:
                msg = http.HTTPStatus(status).phrase
            except ValueError:
                msg = "no reason given"
        e = TensorFactoryError(status, str(msg), body, type=info.get("type"), field=info.get("field"),
                               retry_after_s=info.get("retry_after_s"))
        e._text = text
        return e

    def request(self, method: str, path: str, body: Any = None, *, headers: dict[str, str] | None = None,
                timeout: float | None = None) -> Any:
        """Any route, as a path under the base URL (`/limits`, `/generations/<id>/cancel`): answers the JSON reply,
        None when it is empty. A dict or list `body` is sent as JSON, bytes as they are."""
        if not path.startswith("/"):
            raise ValueError("path must start with /, under the base URL")
        return _json(*self._call(method, path, body, headers=headers, timeout=timeout))

    def download(self, url: str, path: str | os.PathLike) -> Path:
        """Saves a signed link from a result (a generation's `result.outputs[i].url`) to `path`. The link works
        once: the file is deleted after its first download."""
        return self._save(url, path)

    # ---- Models and chat ----

    def models(self) -> list[dict[str, Any]]:
        """The models you can call, as GET /models lists them in OpenAI's shape."""
        return self.request("GET", "/models")["data"]

    def chat(self, model: str, messages: list[dict[str, Any]], **params: Any) -> dict[str, Any]:
        """POST /chat/completions; extra keyword arguments (max_tokens, temperature, tools...) go into the body."""
        return self.request("POST", "/chat/completions", {"model": model, "messages": messages, **params})

    def ask(self, model: str, prompt: str, **params: Any) -> str:
        """One user message in, the reply's text out."""
        return self.chat(model, [{"role": "user", "content": prompt}], **params)["choices"][0]["message"]["content"]

    def stream(self, model: str, messages: list[dict[str, Any]], **params: Any) -> Iterator[dict[str, Any]]:
        """POST /chat/completions with `stream: true`: yields each chunk as it arrives. The text is in
        `chunk["choices"][0]["delta"].get("content")`; a thinking model's thoughts are in `delta.reasoning`.
        An error sent in the stream raises TensorFactoryError."""
        yield from self._stream({"model": model, "messages": messages, **params, "stream": True})

    def _stream(self, body: dict[str, Any], *, require_done: bool = False) -> Iterator[dict[str, Any]]:
        r = self._open("POST", "/chat/completions", body)
        with r:
            try:
                for line in r:
                    line = line.strip()
                    if not line.startswith(b"data:"):
                        continue
                    data = line[5:].strip()
                    if data == b"[DONE]":
                        return
                    chunk = json.loads(data)
                    if isinstance(chunk, dict) and "error" in chunk and "choices" not in chunk:
                        raise self._error(0, data)
                    if require_done:
                        if not isinstance(chunk, dict):
                            raise TensorFactoryError(0, "invalid speed test stream")
                        if chunk.get("error") is not None:
                            raise self._error(0, data)
                    yield chunk
            except (OSError, ValueError, http.client.IncompleteRead) as e:
                raise TensorFactoryError(0, f"the stream broke off: {e}") from None
        if require_done:
            raise TensorFactoryError(0, "the stream ended before [DONE]")

    # ---- The service and speed ----

    def status(self) -> dict[str, Any]:
        """Whether the API answers, and every model's state, as the `models` command shows them.

        Answers {"up": True, "ms": <how long GET /models took>, "models": [...]}, each model with id, name, kind, status
        ("available", or "soon" for one coming soon), price_per_million_tokens_usd, context_length and stats (its
        recent p95 time in s and success_pct, when the API has them). A missing or invalid catalog is
        {"up": False, "ms": ..., "error": "...", "models": []}, not an exception.
        """
        start = _now()
        try:
            r = self.request("GET", "/models", timeout=60)
        except TensorFactoryError as e:
            return {"up": False, "ms": round((_now() - start) * 1000), "error": str(e), "models": []}
        ms = round((_now() - start) * 1000)
        listed = r.get("items") if isinstance(r, dict) else None
        if isinstance(r, dict) and (not isinstance(listed, list) or not listed) and "data" in r:
            listed = r["data"]
        if not isinstance(listed, list) or any(
            not isinstance(m, dict) or not isinstance(m.get("id"), str) or not m["id"].strip() for m in listed
        ):
            return {"up": False, "ms": ms, "error": "Expected a list of models with IDs in /models items or data.",
                    "models": []}
        models = [{**{k: m.get(k) for k in STATUS_FIELDS}, "status": m.get("status") or "available"}
                  for m in listed]
        return {"up": True, "ms": ms, "models": models}

    def speedtest(self, model: str, runs: int = 3, max_tokens: int = 128) -> dict[str, Any]:
        """Times `runs` streamed replies of up to `max_tokens` tokens from `model`, as the `speedtest` command does.

        Each run's first_token_s is the time from opening the request to the first text or thinking. It includes
        connecting (DNS, TCP and TLS, as each run opens a new connection), so it reads a little higher than the
        command's, which starts its clock once the request is sent. tokens_per_s is the output tokens after the first
        over the time they took (None when they all came in one piece). Answers the
        middle first_token_s and tokens_per_s of the runs, each run, the tokens used and cost_usd from the model's list
        prices (None when the list has no price for it). A failed run or a stream missing usage or [DONE] raises
        TensorFactoryError.
        """
        if runs < 1:
            raise ValueError("runs must be 1 or more")
        listed = self.request("GET", "/models", timeout=60)
        items = (listed.get("items") or []) if isinstance(listed, dict) else []
        prices = next((m.get("price_per_million_tokens_usd") for m in items
                       if isinstance(m, dict) and m.get("id") == model), None) or {}
        body = {"model": model, "messages": [{"role": "user", "content": SPEED_PROMPT}], "stream": True,
                "max_tokens": max_tokens, "stream_options": {"include_usage": True}}
        done: list[dict[str, Any]] = []
        for _ in range(runs):
            first = last = None
            usage = None
            start = _now()
            for chunk in self._stream(body, require_done=True):
                now = _now()
                choices = chunk.get("choices", [])
                if not isinstance(choices, list):
                    raise TensorFactoryError(0, "invalid speed test choices")
                for choice in choices:
                    if not isinstance(choice, dict) or choice.get("finish_reason") == "error":
                        raise TensorFactoryError(0, f"{model} returned a failed speed test reply")
                    delta = choice.get("delta") or {}
                    if isinstance(delta, dict) and any(isinstance(delta.get(k), str) and delta[k]
                                                       for k in ("content", "reasoning", "reasoning_content")):
                        first = now if first is None else first
                        last = now
                if chunk.get("usage") is not None:
                    usage = chunk["usage"]
            if first is None or last is None:
                raise TensorFactoryError(0, f"{model} sent no text back")
            prompt = usage.get("prompt_tokens") if isinstance(usage, dict) else None
            out = usage.get("completion_tokens") if isinstance(usage, dict) else None
            if type(prompt) is not int or prompt < 1 or type(out) is not int or out < 1:
                raise TensorFactoryError(0, f"{model} sent incomplete or invalid token usage")
            took = last - first
            done.append({"first_token_s": round(first - start, 3),
                         "tokens_per_s": round((out - 1) / took, 1) if took > 0 and out > 1 else None,
                         "input_tokens": prompt, "output_tokens": out})
        used_in = sum(r["input_tokens"] for r in done)
        used_out = sum(r["output_tokens"] for r in done)
        cost = None
        if isinstance(prices.get("input"), (int, float)) and isinstance(prices.get("output"), (int, float)):
            cost = round((used_in * prices["input"] + used_out * prices["output"]) / 1_000_000, 6)
        return {"model": model, "first_token_s": _middle([r["first_token_s"] for r in done]),
                "tokens_per_s": _middle([r["tokens_per_s"] for r in done]), "runs": done,
                "input_tokens": used_in, "output_tokens": used_out, "cost_usd": cost}

    # ---- Embeddings, images, audio, video ----

    def embed(self, model: str, input: str | list[str], **params: Any) -> list[Any]:
        """POST /embeddings: one vector per input string, in input order (a single string gives a list of one)."""
        r = self.request("POST", "/embeddings", {"model": model, "input": input, **params})
        return [d["embedding"] for d in sorted(r["data"], key=lambda d: d["index"])]

    def generate(self, model: str, *, path: str | os.PathLike | None = None, idempotency_key: str | None = None,
                 **fields: Any) -> dict[str, Any]:
        """Makes an image (or a music track) and waits for it: POST /generations, then GET /generations/{id} until
        the run is over. Answers the finished generation; with `path`, also saves its first file there.

        Fields are the API's (prompt, aspect_ratio, resolution, seed, mode, output_format, ...). The image fields
        (`image`, `image_2`, `image_3`, `image_4`, `mask`) take a link, a data: URL or an upload id, or a local
        file as a `pathlib.Path` or bytes. A failed or cancelled run raises TensorFactoryError, with the run's
        error type in `type` and the generation in `body`. A lost connection, a 429 or a 5xx while it waits is tried
        again for up to 20 minutes, or 2 when every answer is a 5xx; the error then has the run's id in `id`. Download
        the files within 10 minutes; each link works once.

        Starting the run is tried again too, for up to a minute, and never pays twice: every try has the same key. One
        with no answer for 4 minutes raises (type "timeout"). The error has the key in `idempotency_key`. To call
        generate() again yourself for the same image, after such an error or in a queue that retries, give it the same
        `idempotency_key` each time (kept 24 hours).
        """
        body = {"model": model, **{k: _data_url(v, k) if k in IMAGE_FIELDS else v for k, v in fields.items()}}
        # The same key answers the first run: right for a retry, and a new call is a new image, so a new key.
        key = idempotency_key or str(uuid.uuid4())
        with _of_start(key):
            gen = self._again(lambda: self.request("POST", "/generations", body, headers={"Idempotency-Key": key},
                                                   timeout=min(self.timeout, START_S)), RETRY_START_S)
        run = _seg(gen["id"], "generation")
        with _of_run(run):
            while gen["status"] in ("queued", "running"):
                gen = self._poll(f"/generations/{run}", 10)
            if gen["status"] != "done":
                err = gen.get("error") or {}
                raise self._job_error(f"generation {gen['status']}", gen, err.get("type"),
                                      err.get("message") or err.get("type"))
            if path is not None:
                result = gen.get("result") or {}
                outputs = result.get("outputs") or []
                url = (outputs[0].get("url") if outputs else None) or result.get("image_url")
                if not url:
                    raise self._job_error("generation has no file left to download", gen, None, "it may have expired")
                self._again(lambda: self._save(url, path))
        return gen

    def speech(self, model: str, input: str, *, path: str | os.PathLike | None = None, **params: Any) -> bytes:
        """POST /audio/speech: the spoken text as audio bytes (mp3 or wav, the model's format); with `path`, also
        saved there. `voice` and `response_format` come from the model's entry in GET /models."""
        audio = self._call("POST", "/audio/speech", {"model": model, "input": input, **params})[1]
        if path is not None:
            Path(path).write_bytes(audio)
        return audio

    def transcribe(self, model: str, file: str | os.PathLike | bytes, **params: Any) -> dict[str, Any]:
        """POST /audio/transcriptions: `file` is a path to an audio file, or its bytes. Answers `{"text": ...}`
        (with `segments` and more for response_format="verbose_json")."""
        if isinstance(file, (bytes, bytearray)):
            name, data = "audio", bytes(file)
        else:
            name, data = Path(file).name, Path(file).read_bytes()
        mime = mimetypes.guess_type(name)[0] or "application/octet-stream"
        body, ctype = _form({"model": model, **params}, {"file": (name, data, mime)})
        return self.request("POST", "/audio/transcriptions", body, headers={"Content-Type": ctype})

    def video(self, model: str, path: str | os.PathLike, **fields: Any) -> dict[str, Any]:
        """Makes a video clip, waits for it and saves it to `path` (an mp4): POST /videos, GET /videos/{id} until
        it is over, then GET /videos/{id}/content once. Answers the finished job.

        Fields are the API's (prompt, size, seconds, seed). `input_reference` (the image to animate) and
        `input_video` (partner upscalers) take a data: URL, or a local file as a `pathlib.Path` or bytes. A failed
        job raises TensorFactoryError with its error code in `type`. Lost answers are tried again as in generate().
        """
        files = {}
        for k in ("input_reference", "input_video"):
            file = _local(fields.get(k), k, VIDEOS if k == "input_video" else IMAGES)
            if file is not None:
                files[k] = file
                del fields[k]
        if files:  # a file goes in a form, as the API asks
            body, ctype = _form({"model": model, **fields}, files)
            job = self.request("POST", "/videos", body, headers={"Content-Type": ctype})
        else:
            job = self.request("POST", "/videos", {"model": model, **fields})
        vid = _seg(job["id"], "video")
        with _of_run(vid):
            while job["status"] in ("queued", "in_progress"):
                job = self._poll(f"/videos/{vid}", 60)
            if job["status"] != "completed":
                err = job.get("error") or {}
                raise self._job_error(f"video {job['status']}", job, err.get("code"),
                                      err.get("message") or err.get("code"))
            self._again(lambda: self._save(f"/videos/{vid}/content", path))
        return job

    def limits(self) -> dict[str, Any]:
        """GET /limits: your tier, its limits, your use of them and what the next tier needs."""
        return self.request("GET", "/limits")


class Sandboxes:
    """Sandboxes: microVMs with OpenCode inside, reachable as `TensorFactory().sandboxes`."""

    def __init__(self, client: TensorFactory):
        self._c = client

    def create(self, **fields: Any) -> dict[str, Any]:
        """POST /sandboxes, answered once it runs (normally a second or two) and has installed its `tools` (up to
        2 minutes each). Fields are the API's: size (s, m, l, and later xl), model, name, allow_hosts,
        idle_timeout_s, tools."""
        return self._c.request("POST", "/sandboxes", fields, timeout=_tools_wait(fields.get("tools")))

    def list(self) -> list[dict[str, Any]]:
        """Your sandboxes, running ones first."""
        return self._c.request("GET", "/sandboxes")["sandboxes"]

    def get(self, id: str) -> dict[str, Any]:
        return self._c.request("GET", f"/sandboxes/{_seg(id, 'sandbox')}")

    def exec(self, id: str, command: str | list[str], *, cwd: str | None = None,
             timeout_s: int | None = None) -> dict[str, Any]:
        """Runs a command: answers {exit_code, stdout, stderr, duration_ms, truncated}. A string is a shell command
        line. A list is quoted word by word, so each item reaches the sandbox as one argument."""
        line = command if isinstance(command, str) else " ".join(shell_quote(w) for w in command)
        body: dict[str, Any] = {"command": line}
        if cwd is not None:
            body["cwd"] = cwd
        if timeout_s is not None:
            body["timeout_s"] = timeout_s
        # The API stops the command at timeout_s (default 120): wait a minute past that for the answer.
        return self._c.request("POST", f"/sandboxes/{_seg(id, 'sandbox')}/exec", body,
                               timeout=(timeout_s or 120) + 60)

    def install_tools(self, id: str, tools: list[str]) -> dict[str, Any]:
        """POST /sandboxes/{id}/tools: installs catalogue tools (trivy, gitleaks, ...) on a running sandbox. An older
        sandbox answers 409: pass `tools` to create instead."""
        return self._c.request("POST", f"/sandboxes/{_seg(id, 'sandbox')}/tools", {"tools": tools},
                               timeout=_tools_wait(tools))

    def stop(self, id: str) -> dict[str, Any]:
        """Stops it. A stopped sandbox is not charged."""
        return self._c.request("POST", f"/sandboxes/{_seg(id, 'sandbox')}/stop", timeout=120)

    def resume(self, id: str) -> dict[str, Any]:
        return self._c.request("POST", f"/sandboxes/{_seg(id, 'sandbox')}/resume", timeout=120)

    def delete(self, id: str) -> dict[str, Any]:
        return self._c.request("DELETE", f"/sandboxes/{_seg(id, 'sandbox')}", timeout=120)
