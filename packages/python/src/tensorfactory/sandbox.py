"""`tf sandbox <command>`: TensorFactory sandboxes over the API, with the same commands, output and exit codes as the
npm package's lib/sandbox.js (SPEC.md §4.6), except the wording of network failures. Standard library only, so it runs
on Windows too.

The key comes from TENSORFACTORY_API_KEY or the setup's key file and leaves this process only as the Authorization
header of a request to the base URL (client.py). Nothing is retried: a create is not idempotent.
"""

from __future__ import annotations

import json
import math
import os
import re
import sys
import urllib.parse
from typing import Any, Callable

from .client import (DEFAULT_BASE_URL, ID_RE, KEY_RE, TensorFactory, TensorFactoryError, _tools_wait, saved_key,
                     shell_quote)

KEYS_URL = "https://tensorfactory.ai/settings/keys"
CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]")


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
    """How to sign in. Login runs the installer, which needs a POSIX shell, so on Windows the key goes in the variable."""
    if os.name == "nt":
        return f"Set TENSORFACTORY_API_KEY to a key from the API keys page: {KEYS_URL}"
    return f"Run: {me()} login"


def help_text() -> str:
    n = me()
    if os.name == "nt":
        sign_in_line = f"Sign in: set TENSORFACTORY_API_KEY to a key from the API keys page ({KEYS_URL})"
    else:
        sign_in_line = f"Sign in with: {n} login (or set TENSORFACTORY_API_KEY)"
    return f"""Usage: {n} sandbox <command> [options]

An isolated microVM with OpenCode inside. It can reach TensorFactory's API and the hosts you allow, nothing else.

Commands:
  create [--size s|m|l|xl] [--model <id>] [--name <name>] [--allow <host>]... [--idle <seconds>] [--tools <a,b>]
                                   Start a sandbox. By default size m, stopped after 300 s idle.
                                   --tools installs security tools at create (trivy, gitleaks, ...)
  list                             Your sandboxes, newest first
  get <id>                         One sandbox
  exec <id> [--cwd <path>] [--timeout <s>] -- <command>...
                                   Run a command and exit with its exit code. Each word reaches the
                                   sandbox as one argument. For pipes or redirects: -- sh -c '<script>'
  run <id> <prompt>                Ask OpenCode in the sandbox (opencode run, up to 600 s)
  stop <id>                        Stop it. A stopped sandbox is not charged
  resume <id>                      Start a stopped sandbox again
  rm <id>                          Delete it

Every command takes --json to print the API's answer unchanged.

{sign_in_line}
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
        answer = e._text if isinstance(e.body, (dict, list)) else None
        if e.status == 404 and (route == "/sandboxes" or closed(ctx)):
            raise Exit(1, "Sandboxes are not available on this account yet.", answer) from None
        err = e.body.get("error") if isinstance(e.body, dict) else None
        if isinstance(err, dict) and isinstance(err.get("message"), str):
            wait = e.retry_after_s
            later = f" Try again in {wait} s." if isinstance(wait, int) and not isinstance(wait, bool) else ""
            raise Exit(1, f"{clean(e.message)}{later}", answer) from None
        raise Exit(1, f"TensorFactory answered HTTP {e.status}.", answer) from None
    text = raw.decode("utf-8", "replace")
    try:
        data = json.loads(text)
    except ValueError:
        data = None
    if not isinstance(data, (dict, list)) and not data:  # as npm: {} and [] are answers, null, 0, false and "" are not
        raise Exit(1, f"TensorFactory sent an unexpected reply (not JSON) with HTTP {status}.")
    return text, data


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
        ("price", f"${usd} an hour" if finite(usd) else "-"),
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
    code = out.get("exit_code")
    return code if isinstance(code, int) and not isinstance(code, bool) and 0 <= code <= 255 else 1


def cmd_create(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, {"size": str, "model": str, "name": str, "allow": list, "idle": str, "tools": str})
    if values.get("help"):
        return help_text()
    if positionals:
        raise usage_error(f"create takes no arguments, only options (got '{clean(positionals[0])}').")
    # Exactly the flags given, so the API owns every default.
    body: dict[str, Any] = {k: values[k] for k in ("size", "model", "name") if k in values}
    if "allow" in values:
        body["allow_hosts"] = values["allow"]
    if "idle" in values:
        body["idle_timeout_s"] = whole_number("--idle", values["idle"])
    if "tools" in values:
        body["tools"] = [t.strip() for t in values["tools"].split(",") if t.strip()]
    ctx["client"] = connect()
    # The API answers once the sandbox has started (up to 60 s) and has installed each tool (up to 600 s each):
    # wait 120 s plus 600 s a tool.
    hint = f"The sandbox may still be starting. Check it with: {me()} sandbox list"
    emit(ctx, *call(ctx, "POST", "/sandboxes", body, _tools_wait(body.get("tools")), hint), describe)
    return 0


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


def cmd_run(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, {})
    if values.get("help"):
        return help_text()
    if len(positionals) < 2:
        raise usage_error("run needs a sandbox id and a prompt.")
    sid = one_id(positionals[:1], "run")
    prompt = " ".join(positionals[1:])
    ctx["client"] = connect()
    # Always single-quoted (not shell_quote's bare form) so the prompt is one literal argument to opencode.
    return run_exec(ctx, sid, "opencode run '" + prompt.replace("'", "'\\''") + "'", "/workspace", 600)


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
    ctx: dict[str, Any] = {"json": "--json" in args[:cut], "client": None}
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
            sys.stderr.write(f"{e.message}\n")
        return e.code
