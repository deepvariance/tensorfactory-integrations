"""`tf sandbox <command>`: TensorFactory sandboxes over the API, with the same commands, output and exit codes as the
npm package's lib/sandbox.js (SPEC.md §4.6), except the wording of network failures. Standard library only, so it runs
on Windows too.

The key comes from TENSORFACTORY_API_KEY or the setup's key file and leaves this process only as the Authorization
header of a request to the base URL (client.py). Nothing is retried: a create is not idempotent. ssh, run and create's
command form talk to one program in the sandbox over a WebSocket (attach.py).
"""

from __future__ import annotations

import json
import math
import os
import re
import signal
import sys
import urllib.parse
from pathlib import Path
from typing import Any, Callable, NoReturn

from . import attach
from .client import (DEFAULT_BASE_URL, ID_RE, KEY_RE, USER_AGENT, TensorFactory, TensorFactoryError, _origin,
                     _tools_wait, saved_key, shell_quote)

CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]")
# What create opens in a terminal (--open). omp and pi are tools the create call installs first.
HARNESSES: dict[str, list[str] | None] = {"opencode": ["opencode"], "omp": ["omp"], "pi": ["pi"],
                                          "shell": ["bash", "-l"], "none": None}
NAMES = {"opencode": "OpenCode", "omp": "omp", "pi": "pi", "shell": "a shell"}
# A first word that names one of these takes the local file as its second word.
INTERPRETERS = ("python", "python3", "node", "bash", "sh")
RUNNERS = {".py": "python3", ".js": "node", ".mjs": "node", ".cjs": "node", ".sh": "bash"}
MAX_UPLOAD = 50 * 1024 * 1024
TERM_RE = re.compile(r"[A-Za-z0-9._+-]{1,64}")


class Exit(Exception):
    """A stop with an exit code and a message. `body` is the API's JSON answer, when there was one (shown with --json)."""

    def __init__(self, code: int, message: str, body: str | None = None):
        super().__init__(message)
        self.code, self.message, self.body = code, message, body


def me() -> str:
    """How hints name this command: the name it was started by (cli.py sets TF_CMD)."""
    return os.environ.get("TF_CMD") or "tensorfactory"


def usage_error(message: str) -> Exit:
    return Exit(2, f"{message}\nSee: {me()} sandbox --help")


def sign_in() -> str:
    """Name the login command that saves a key for future sandbox requests."""
    return f"Run: {me()} login"


def help_text() -> str:
    n = me()
    return f"""Usage: {n} sandbox <command> [options]

A microVM with OpenCode inside. By default it reaches only TensorFactory's API and the hosts you allow.
For now --allow takes GitHub, PyPI and npm hosts, listed at https://tensorfactory.ai/docs/guides/sandboxes/

Commands:
  create [--size s|m|l|xl] [--model <id>] [--name <name>] [--allow <host>]... [--idle <seconds>] [--tools <a,b>]
         [--open opencode|omp|pi|shell|none] [-- <file or program> [args]...]
                                   Start a sandbox. By default size m, stopped after 300 s idle.
                                   Size xl comes later.
                                   --tools installs security tools at create (trivy, gitleaks, ...)
                                   In a terminal it then opens OpenCode in it, or what --open names.
                                   With a file or program after '--' it runs that, then stops the sandbox.
                                   Otherwise it prints the sandbox
  list                             Your sandboxes, running ones first
  get <id>                         One sandbox
  ssh <id> [-- <program> [args]...]
                                   A live terminal in the sandbox, bash -l unless you name a program.
                                   A stopped sandbox is resumed first
  run <id> <file or program> [args]...
                                   Run a program in the sandbox, or a local file uploaded to /workspace.
                                   Its output and exit code are yours, and so is your stdin when it is
                                   not a terminal. A stopped sandbox is resumed first
  exec <id> [--cwd <path>] [--timeout <s>] -- <command>...
                                   Run a command and exit with its exit code. Each word reaches the
                                   sandbox as one argument. For pipes or redirects: -- sh -c '<script>'
  stop <id>                        Stop it. A stopped sandbox is not charged
  resume <id>                      Start a stopped sandbox again
  rm <id>                          Delete it

Every command but ssh and run takes --json to print the API's answer unchanged.

Sign in with: {n} login (or set TENSORFACTORY_API_KEY)
API address: TENSORFACTORY_BASE_URL (default {DEFAULT_BASE_URL})
"""


def clean(value: Any) -> str:
    """Text from the API shown in a terminal: control characters dropped so a name cannot move the cursor or recolour."""
    if value is None or value == "":
        return "-"
    return CONTROL.sub("", str(value))


def connect() -> TensorFactory:
    """The client, made only once a command is known to need it, so --help works signed out."""
    key = os.environ.get("TENSORFACTORY_API_KEY") or ""
    if not key:
        try:
            key = saved_key() or ""
        except TensorFactoryError as e:
            raise Exit(1, f"{e.message}.") from None
    key = key.strip()
    if not key:
        raise Exit(1, f"Not signed in. {sign_in()}")
    if not KEY_RE.fullmatch(key):
        raise Exit(1, f"The API key has characters a key cannot have. {sign_in()}")
    try:
        client = TensorFactory(api_key=key, base_url=os.environ.get("TENSORFACTORY_BASE_URL") or DEFAULT_BASE_URL)
    except TensorFactoryError as e:
        raise Exit(1, f"TENSORFACTORY_BASE_URL: {e.message}.") from None
    if urllib.parse.urlsplit(client.base_url).hostname not in ("api.tensorfactory.ai", "tensorfactory.ai"):
        note = f"TENSORFACTORY_BASE_URL is {client.base_url}, so your API key is sent there."
        sys.stderr.write(f"tensorfactory: note: {note}\n")
    return client


def call(ctx: dict[str, Any], method: str, route: str, body: Any = None, timeout: float = 60,
         on_timeout: str = "") -> tuple[str, Any]:
    """One API call: (the answer as it came, its JSON) for a 2xx JSON answer; Exit for anything else. `on_timeout`
    is added to the message when no answer came in `timeout` seconds."""
    try:
        status, raw = ctx["client"]._call(method, route, body, timeout=timeout)
    except TensorFactoryError as e:
        if not e.status:
            hint = f" {on_timeout}" if on_timeout and e.type == "timeout" else ""
            raise Exit(1, f"{e.message[:1].upper()}{e.message[1:]}.{hint}") from None
        fail(ctx, route, e)
    text = raw.decode("utf-8", "replace")
    try:
        data = json.loads(text)
    except ValueError:
        data = None
    if not isinstance(data, (dict, list)) and not data:  # as npm: {} and [] are answers, null, 0, false and "" are not
        raise Exit(1, f"TensorFactory sent an unexpected reply (not JSON) with HTTP {status}.")
    return text, data


def fail(ctx: dict[str, Any], route: str, e: TensorFactoryError) -> NoReturn:
    """Raises the Exit for an HTTP error answer: the API's message when it sent one."""
    answer = e._text if isinstance(e.body, (dict, list)) else None
    if e.status == 404 and (route == "/sandboxes" or closed(ctx)):
        raise Exit(1, "Sandboxes are not available on this account yet.", answer) from None
    err = e.body.get("error") if isinstance(e.body, dict) else None
    if isinstance(err, dict) and isinstance(err.get("message"), str):
        wait = e.retry_after_s
        later = f" Try again in {wait} s." if isinstance(wait, int) and not isinstance(wait, bool) else ""
        raise Exit(1, f"{clean(e.message)}{later}", answer) from None
    raise Exit(1, f"TensorFactory answered HTTP {e.status}.", answer) from None


def closed(ctx: dict[str, Any]) -> bool:
    """A 404 on one sandbox means either "no such id" or "the feature is closed for you": the list route tells which."""
    try:
        ctx["client"]._call("GET", "/sandboxes", timeout=30)
    except TensorFactoryError as e:
        return e.status == 404
    return False


def with_newline(text: str) -> str:
    return text if text.endswith("\n") else text + "\n"


def finite(x: Any) -> bool:
    return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)


def price(usd: Any) -> str:
    return f"${usd} an hour" if finite(usd) else "-"


def rows(pairs: list[tuple[str, str]]) -> str:
    w = max(len(k) for k, _ in pairs)
    return "\n".join(f"{k.ljust(w)}  {v}" for k, v in pairs) + "\n"


def describe(s: Any) -> str:
    s = s if isinstance(s, dict) else {}
    usd, ms = s.get("price_per_hour_usd"), s.get("ready_ms")
    pairs = [
        ("id", clean(s.get("id"))),
        ("status", clean(s.get("status"))),
        ("size", clean(s.get("size"))),
        ("model", clean(s.get("model"))),
        ("price", price(usd)),
        ("ready in", f"{ms / 1000:.2f} s" if finite(ms) else "-"),
    ]
    if s.get("name"):
        pairs.insert(1, ("name", clean(s["name"])))
    hosts = s.get("allow_hosts")
    if isinstance(hosts, list) and hosts:
        pairs.append(("allows", ", ".join(clean(h) for h in hosts)))
    if finite(s.get("idle_timeout_s")):
        pairs.append(("idle stop", f"{s['idle_timeout_s']} s"))
    pairs.append(("created", clean(s.get("created_at"))))
    if s.get("error"):
        pairs.append(("error", clean(s["error"])))
    return rows(pairs)


def table(items: list[Any]) -> str:
    items = [s for s in items if isinstance(s, dict)]
    if not items:
        return "No sandboxes.\n"
    head = ["ID", "STATUS", "SIZE", "MODEL", "NAME", "CREATED"]
    body = [[clean(s.get(k)) for k in ("id", "status", "size", "model", "name", "created_at")] for s in items]
    w = [max([len(h)] + [len(r[i]) for r in body]) for i, h in enumerate(head)]
    lines = ["  ".join(c if i == len(r) - 1 else c.ljust(w[i]) for i, c in enumerate(r)) for r in [head, *body]]
    return "\n".join(lines) + "\n"


def whole_number(flag: str, value: str) -> int:
    if not re.fullmatch(r"[0-9]{1,9}", value):
        raise usage_error(f"{flag} must be a whole number of seconds.")
    return int(value)


def one_id(positionals: list[str], command: str) -> str:
    if len(positionals) != 1:
        raise usage_error(f"{command} needs exactly one sandbox id.")
    sid = positionals[0]
    if not ID_RE.fullmatch(sid):
        raise usage_error(f"'{clean(sid)}' is not a sandbox id.")
    return sid


def parse(args: list[str], options: dict[str, type]) -> tuple[dict[str, Any], list[str]]:
    """Options as `--name value` or `--name=value` (a `list` option may repeat), plus --json and --help (-h).
    Everything after `--` is positional. Anything else starting with `-` is a usage error."""
    values: dict[str, Any] = {}
    positionals: list[str] = []
    i = 0
    while i < len(args):
        a = args[i]
        i += 1
        if a == "--":
            positionals += args[i:]
            break
        if a == "-h":
            a = "--help"
        if not a.startswith("-") or a == "-":
            positionals.append(a)
            continue
        name, eq, value = a[2:].partition("=") if a.startswith("--") else (a, "", "")
        if name in ("json", "help"):
            if eq:
                raise usage_error(f"Option '--{name}' does not take an argument.")
            values[name] = True
        elif name in options:
            if not eq:
                if i >= len(args) or args[i].startswith("-"):
                    raise usage_error(f"Option '--{name}' needs a value (one that starts with - goes as --{name}=<value>).")
                value = args[i]
                i += 1
            if options[name] is list:
                values.setdefault(name, []).append(value)
            else:
                values[name] = value
        else:
            raise usage_error(f"Unknown option '{a if a.startswith('--') else name}'.")
    return values, positionals


def emit(ctx: dict[str, Any], text: str, data: Any, human: Callable[[Any], str]) -> None:
    sys.stdout.write(with_newline(text) if ctx["json"] else human(data))


def run_exec(ctx: dict[str, Any], sid: str, command: str, cwd: str | None, timeout_s: int | None) -> int:
    """Runs a shell command line in the sandbox, writes its output to ours, answers its exit code."""
    body: dict[str, Any] = {"command": command}
    if cwd is not None:
        body["cwd"] = cwd
    if timeout_s is not None:
        body["timeout_s"] = timeout_s
    # The API stops the command at timeout_s (default 120) and answers 504: wait a minute past that for the answer.
    text, out = call(ctx, "POST", f"/sandboxes/{sid}/exec", body, (120 if timeout_s is None else timeout_s) + 60)
    out = out if isinstance(out, dict) else {}
    if ctx["json"]:
        sys.stdout.write(with_newline(text))
    else:
        if isinstance(out.get("stdout"), str):
            sys.stdout.write(out["stdout"])
        if isinstance(out.get("stderr"), str):
            sys.stderr.write(out["stderr"])
        if out.get("truncated"):
            sys.stderr.write("tensorfactory: the output was cut at 1 MiB per stream.\n")
    return exit_code(out.get("exit_code"))


def exit_code(code: Any) -> int:
    return code if isinstance(code, int) and not isinstance(code, bool) and 0 <= code <= 255 else 1


def is_terminal() -> bool:
    """Both ends are a terminal: what ssh needs, and what makes create open a harness."""
    return sys.stdin.isatty() and sys.stdout.isatty()


def npm_line(sid: str) -> str:
    return f"A live terminal from Windows needs the npm package: npx tensorfactory sandbox ssh {sid}"


def plan(words: list[str]) -> dict[str, Any] | None:
    """What run (and create's command) runs: {command, args, file, remote}; `file` is the local file to upload first,
    or None. None for anything that is neither a local file nor a program name (the old prompt form)."""
    first, rest = words[0], words[1:]
    at = 1 if first in INTERPRETERS and rest else 0
    local = Path(words[at])
    if words[at] and local.is_file():
        if local.stat().st_size > MAX_UPLOAD:
            raise Exit(1, f"{clean(words[at])} is larger than 50 MB, the most run uploads.")
        remote = f"/workspace/{local.name}"
        after = words[at + 1:]
        if at == 1:
            return {"file": local, "remote": remote, "command": first, "args": [remote, *after]}
        runner = RUNNERS.get(local.suffix.lower())
        if runner:
            return {"file": local, "remote": remote, "command": runner, "args": [remote, *after]}
        return {"file": local, "remote": remote, "command": "sh",
                "args": ["-c", 'chmod +x "$0" && exec "$0" "$@"', remote, *after]}
    if not first or re.search(r"\s", first):
        return None
    return {"file": None, "command": first, "args": rest}


def connect_attach(ctx: dict[str, Any], sid: str) -> attach.Socket:
    """Opens GET /sandboxes/{id}/attach. An answer other than 101 is shown as any other API error."""
    client = ctx["client"]
    route = f"/sandboxes/{sid}/attach"
    try:
        return attach.open_socket(client.base_url + route,
                                  {"Authorization": f"Bearer {client.api_key}", "User-Agent": USER_AGENT})
    except attach.Refused as r:
        fail(ctx, route, client._error(r.status, r.body))
    except OSError as e:
        raise Exit(1, f"Couldn't reach {_origin(client.base_url)}: {e}.") from None


def outcome(sid: str, result: tuple[str, Any] | None) -> int:
    """The exit code of a finished session, or the Exit for an error from the API or a lost connection."""
    if result is None or result[0] == "closed":
        raise Exit(1, f"Connection lost. The sandbox may still be running: {me()} sandbox ssh {sid}")
    if result[0] == "error":
        raise Exit(1, clean(result[1]))
    return exit_code(result[1])


def running(ctx: dict[str, Any], sid: str) -> dict[str, Any]:
    """The sandbox, resumed first when it is stopped, with one line saying so."""
    _, s = call(ctx, "GET", f"/sandboxes/{sid}")
    s = s if isinstance(s, dict) else {}
    if s.get("status") != "stopped":
        return s
    sys.stderr.write(f"Sandbox {sid} is stopped. Resuming it.\n")
    _, s = or_say(charged(s, "may still run"), lambda: call(ctx, "POST", f"/sandboxes/{sid}/resume", None, 120))
    ctx["started"] = s if isinstance(s, dict) else {}
    return ctx["started"]


def charged(s: dict[str, Any], runs: str) -> str:
    """For a sandbox this command started: that it `runs` and is charged, when it stops by itself and how to stop it."""
    sid = clean(s.get("id"))
    return (f"Sandbox {sid} {runs} and is charged until it is idle for {clean(s.get('idle_timeout_s'))} s. "
            f"Stop it now: {me()} sandbox stop {sid}\n")


def left_running(ctx: dict[str, Any]) -> str:
    """After a failure: `charged` for the sandbox this command started (ctx["started"]), "" when the API says it does not
    run."""
    now = None
    try:
        _, now = call(ctx, "GET", f"/sandboxes/{clean(ctx['started'].get('id'))}", None, 10)
    except Exit:
        pass
    if isinstance(now, dict) and now.get("status") != "running":
        return ""
    return charged(ctx["started"], "runs" if now else "may still run")


def say(text: str) -> None:
    """To stderr. A terminal that has gone must not keep the sandbox from being stopped."""
    try:
        sys.stderr.write(text)
        sys.stderr.flush()
    except OSError:
        pass


def say_now(text: str) -> None:
    """To stderr from a signal handler: not through sys.stderr, the signal may have come inside one of its writes."""
    try:
        os.write(2, text.encode())
    except OSError:
        pass


def catching(on: Callable[[int], None], work: Callable[[], Any]) -> Any:
    """Runs `work` with SIGINT, SIGTERM and SIGHUP caught: `on` gets the exit code each stands for, 128 plus its number.
    A signal we were started to ignore (nohup) stays ignored."""
    old = {s: signal.signal(s, lambda signum, _: on(128 + signum)) for s in attach.SIGNALS
           if signal.getsignal(s) != signal.SIG_IGN}
    try:
        return work()
    finally:
        for s, handler in old.items():
            signal.signal(s, handler)


def or_say(text: str, work: Callable[[], Any]) -> Any:
    """Runs `work`. A signal meanwhile prints `text` and ends this command."""
    def on(code: int) -> None:
        say_now(text)
        raise SystemExit(code)

    return catching(on, work)


def guarded(ctx: dict[str, Any], note: str, work: Callable[[], int]) -> int:
    """Runs `work` with the signals and a closed output caught. The first of them prints `note` and sets ctx["halted"] to
    our exit code, and a signal while a program runs (ctx["open"]) raises KeyboardInterrupt there. More of them change
    nothing, so `work` can still stop its sandbox."""
    def halt(code: int) -> None:
        if ctx["halted"]:
            return
        ctx["halted"] = code
        say_now(note)
        if ctx["open"]:
            raise KeyboardInterrupt

    ctx["halt"] = halt
    try:
        return catching(halt, work)
    finally:
        for stream in (sys.stdout, sys.stderr):
            try:
                stream.flush()
            except (OSError, ValueError):
                # it has gone: the interpreter's own last flush must not fail and change our exit code
                os.dup2(os.open(os.devnull, os.O_WRONLY), stream.fileno())


def upload(ctx: dict[str, Any], sid: str, file: Path, remote: str) -> None:
    """Uploads a local file to `remote` through attach: sh -c 'cat > "$0"', 8 KiB stdin frames, then close_stdin."""
    ws = connect_attach(ctx, sid)
    frame = {"type": "start", "command": "sh", "args": ["-c", 'cat > "$0"', remote], "tty": False}
    with open(file, "rb") as f:
        code = outcome(sid, attach.run(ws, frame, f.read, sys.stdout, sys.stderr))
    if code != 0:
        raise Exit(1, f"Couldn't upload {clean(str(file))} to {remote} (exit {code}).")


def run_program(ctx: dict[str, Any], sid: str, p: dict[str, Any]) -> int:
    """Runs one program without a tty: its stdout and stderr go to ours, our stdin goes to it when it is not a
    terminal. Answers its exit code, or ctx["halted"] when a signal ended it (guarded)."""
    frame = {"type": "start", "command": p["command"], "args": p["args"], "tty": False}
    # os.read on the descriptor, not sys.stdin's buffer: a thread still waiting in a buffered read when the program
    # has ended would stop the interpreter from shutting down.
    fd = sys.stdin.fileno() if sys.stdin is not None and not sys.stdin.isatty() else None
    source = None if fd is None else (lambda n: os.read(fd, n))
    more = None if fd is None else attach.arriving(fd)
    try:
        ctx["open"] = True
        if ctx["halted"]:
            return ctx["halted"]
        if p["file"]:
            upload(ctx, sid, p["file"], p["remote"])
        result = attach.run(connect_attach(ctx, sid), frame, source, sys.stdout, sys.stderr, more)
        if result is not None and result[0] == "closed":
            ctx["halt"](1)
        return outcome(sid, result)
    except KeyboardInterrupt:
        return ctx["halted"]
    finally:
        ctx["open"] = False


def open_terminal(ctx: dict[str, Any], s: dict[str, Any], words: list[str]) -> int:
    """Opens `words` with a tty in our terminal. When it ends, says how long the sandbox stays up and how to come
    back, also after the API ended it (as it does when nothing is typed or printed for the sandbox's idle time). The
    terminal is already back to normal when anything is printed."""
    sid = s["id"]
    ws = or_say(charged(s, "runs") if ctx["started"] else "", lambda: connect_attach(ctx, sid))
    env_term = os.environ.get("TERM", "")
    term = env_term if TERM_RE.fullmatch(env_term) else "xterm-256color"
    frame = {"type": "start", "command": words[0], "args": words[1:], "tty": True, "term": term}
    result = attach.terminal(ws, frame)
    n = me()
    idle = f"idle for {clean(s.get('idle_timeout_s'))} s. "
    following = f"Stop it now: {n} sandbox stop {sid}. Open it again: {n} sandbox ssh {sid}"
    back = f"The sandbox runs until it is {idle}{following}"
    if result is not None and result[0] == "error":
        ctx["started"] = None  # said here
        # it may be the sandbox that ended, so this does not say that it runs
        raise Exit(1, f"{clean(result[1])}\nA sandbox stops when it is {idle}{following}")
    code = outcome(sid, result)
    sys.stderr.write(back + "\n")
    return code


def run_then_stop(ctx: dict[str, Any], sid: str, p: dict[str, Any]) -> int:
    """create's command form: runs the program, then stops the sandbox whatever happened, and says how to come
    back."""
    say(f"Created sandbox {sid}.\n")
    try:
        code = run_program(ctx, sid, p)
    except KeyboardInterrupt:  # as the program ended
        code = ctx["halted"]
    except Exit as e:
        say(f"{e.message}\n")
        code = e.code
    n = me()
    try:
        call(ctx, "POST", f"/sandboxes/{sid}/stop", None, 120)
    except Exit as e:
        say(f"Couldn't stop sandbox {sid}: {e.message} Stop it: {n} sandbox stop {sid}\n")
        return code or 1
    say(f"Stopped sandbox {sid}. It is not charged while stopped, and its files stay. "
        f"Open it: {n} sandbox ssh {sid}. Delete it: {n} sandbox rm {sid}\n")
    return code


def cmd_create(ctx: dict[str, Any], args: list[str]) -> int | str:
    cut = args.index("--") if "--" in args else len(args)
    values, positionals = parse(args[:cut], {"size": str, "model": str, "name": str, "allow": list, "idle": str,
                                             "tools": str, "open": str})
    if values.get("help"):
        return help_text()
    if positionals:
        raise usage_error(f"create takes options, and a file or program after '--' (got '{clean(positionals[0])}').")
    harness = values.get("open", "opencode")
    if harness not in HARNESSES:
        raise usage_error(f"--open takes opencode, omp, pi, shell or none (got '{clean(harness)}').")
    words = args[cut + 1:] if cut < len(args) else None
    if words is not None and values.get("json"):
        raise usage_error("create takes --json or a command after '--', not both.")
    p = plan(words) if words else None
    if words is not None and not p:
        raise usage_error("create takes a file or a program after '--'.")
    # Exactly the flags given, so the API owns every default.
    body: dict[str, Any] = {k: values[k] for k in ("size", "model", "name") if k in values}
    if "allow" in values:
        body["allow_hosts"] = values["allow"]
    if "idle" in values:
        body["idle_timeout_s"] = whole_number("--idle", values["idle"])
    if "tools" in values:
        body["tools"] = [t.strip() for t in values["tools"].split(",") if t.strip()]
    if harness in ("omp", "pi") and harness not in body.get("tools", []):
        body["tools"] = [*body.get("tools", []), harness]
    ctx["client"] = connect()
    hint = f"The sandbox may still be starting. Check it with: {me()} sandbox list"

    def make() -> tuple[str, dict[str, Any]]:
        text, s = call(ctx, "POST", "/sandboxes", body, _tools_wait(body.get("tools")), hint)
        return text, s if isinstance(s, dict) else {}

    def checked(sid: Any) -> str:
        if not ID_RE.fullmatch(str(sid)):
            raise Exit(1, "TensorFactory sent a sandbox id this command cannot use.")
        return str(sid)

    if p:
        return guarded(ctx, "Stopping the sandbox. This can take a moment.\n",
                       lambda: run_then_stop(ctx, checked(make()[1].get("id")), p))
    text, s = or_say(f"{hint}\n", make)
    wants_live = not ctx["json"] and harness != "none" and is_terminal()
    if not (wants_live and attach.LIVE):
        emit(ctx, text, s, describe)
        if wants_live and ID_RE.fullmatch(str(s.get("id"))):
            sys.stderr.write(npm_line(s["id"]) + "\n")
        return 0
    checked(s.get("id"))
    ctx["started"] = s
    sys.stdout.write(rows([("id", s["id"]), ("price", price(s.get("price_per_hour_usd")))]))
    sys.stderr.write(f"Opening {NAMES[harness]}.\n")
    return open_terminal(ctx, s, HARNESSES[harness] or [])


def cmd_list(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, {})
    if values.get("help"):
        return help_text()
    if positionals:
        raise usage_error("list takes no arguments.")
    ctx["client"] = connect()

    def human(j: Any) -> str:
        found = j.get("sandboxes") if isinstance(j, dict) else None
        return table(found if isinstance(found, list) else [])

    emit(ctx, *call(ctx, "GET", "/sandboxes"), human)
    return 0


def cmd_get(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, {})
    if values.get("help"):
        return help_text()
    sid = one_id(positionals, "get")
    ctx["client"] = connect()
    emit(ctx, *call(ctx, "GET", f"/sandboxes/{sid}"), describe)
    return 0


def cmd_exec(ctx: dict[str, Any], args: list[str]) -> int | str:
    options = {"cwd": str, "timeout": str}
    if "--" not in args:
        if parse(args, options)[0].get("help"):
            return help_text()
        raise usage_error("exec needs the command after '--', for example: exec <id> -- uname -a")
    cut = args.index("--")
    values, positionals = parse(args[:cut], options)
    if values.get("help"):
        return help_text()
    sid = one_id(positionals, "exec")
    words = args[cut + 1:]
    if not words:
        raise usage_error("exec needs a command after '--'.")
    timeout = whole_number("--timeout", values["timeout"]) if "timeout" in values else None
    ctx["client"] = connect()
    return run_exec(ctx, sid, " ".join(shell_quote(w) for w in words), values.get("cwd"), timeout)


def cmd_ssh(ctx: dict[str, Any], args: list[str]) -> int | str:
    cut = args.index("--") if "--" in args else len(args)
    values, positionals = parse(args[:cut], {})
    if values.get("help"):
        return help_text()
    sid = one_id(positionals, "ssh")
    if values.get("json"):
        raise usage_error("ssh takes no --json.")
    words = args[cut + 1:] if cut < len(args) else ["bash", "-l"]
    if not words:
        raise usage_error("ssh needs a program after '--'.")
    if not is_terminal():
        raise usage_error(f"ssh needs a terminal. Without one: {me()} sandbox run {sid} <file or program>")
    if not attach.LIVE:
        raise Exit(1, npm_line(sid))
    ctx["client"] = connect()
    return open_terminal(ctx, running(ctx, sid), words)


def cmd_run(ctx: dict[str, Any], args: list[str]) -> int | str:
    """Everything after the id belongs to the program, so its own options (python3 -c ...) are not read here."""
    if args[:1] in (["--help"], ["-h"]):
        return help_text()
    if not args:
        raise usage_error("run needs a sandbox id and a file or program.")
    sid, rest = args[0], args[1:]
    if not ID_RE.fullmatch(sid):
        raise usage_error(f"'{clean(sid)}' is not a sandbox id.")
    words = rest[1:] if rest[:1] == ["--"] else rest
    if not words:
        raise usage_error("run needs a file or a program after the sandbox id.")
    p = plan(words)
    if not p:
        raise Exit(2, f"run takes a file or a program. To talk to OpenCode: {me()} sandbox ssh {sid} -- opencode")
    ctx["client"] = connect()
    running(ctx, sid)

    def work() -> int:
        code = run_program(ctx, sid, p)
        if ctx["started"]:
            say(charged(ctx["started"], "runs"))
        return code

    return guarded(ctx, "", work)


def change(command: str, method: str, suffix: str) -> Callable[[dict[str, Any], list[str]], int | str]:
    def run(ctx: dict[str, Any], args: list[str]) -> int | str:
        values, positionals = parse(args, {})
        if values.get("help"):
            return help_text()
        sid = one_id(positionals, command)
        ctx["client"] = connect()
        text, data = call(ctx, method, f"/sandboxes/{sid}{suffix}", None, 120)
        s = data if isinstance(data, dict) else {}
        emit(ctx, text, data, lambda _: f"{clean(s.get('id'))}  {clean(s.get('status'))}\n")
        return 0

    return run


COMMANDS = {
    "create": cmd_create,
    "list": cmd_list,
    "get": cmd_get,
    "exec": cmd_exec,
    "ssh": cmd_ssh,
    "run": cmd_run,
    "stop": change("stop", "POST", "/stop"),
    "resume": change("resume", "POST", "/resume"),
    "rm": change("rm", "DELETE", ""),
}


def main(argv: list[str]) -> int:
    """Entry point: argv after `sandbox`. Answers the exit code. An error is printed once: with --json as JSON on
    stdout (the API's own answer when it sent one), else on stderr."""
    for stream in (sys.stdout, sys.stderr):  # a Windows console or pipe may not encode every character
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(errors="replace")
    command, args = (argv[0], argv[1:]) if argv else (None, [])
    cut = args.index("--") if "--" in args else len(args)
    # run hands every word after its id to the program, so a --json there is the program's.
    # started: the sandbox this command started and leaves running. halted, open: guarded.
    ctx: dict[str, Any] = {"json": command != "run" and "--json" in args[:cut], "client": None, "started": None,
                           "halted": 0, "open": False}
    try:
        if command in (None, "--help", "-h", "help"):
            sys.stdout.write(help_text())
            return 0
        fn = COMMANDS.get(command)
        if fn is None:
            raise usage_error(f"I don't know the sandbox command '{clean(command)}'.")
        result = fn(ctx, args)
        if isinstance(result, str):
            sys.stdout.write(result)
            return 0
        return result
    except Exit as e:
        if ctx["json"]:
            mine = json.dumps({"error": {"type": "cli", "message": e.message}}, ensure_ascii=False, separators=(",", ":"))
            sys.stdout.write(with_newline(e.body if e.body is not None else mine))
        else:
            sys.stderr.write(f"{e.message}\n{left_running(ctx) if ctx['started'] else ''}")
        return e.code
    except KeyboardInterrupt:
        return 130
