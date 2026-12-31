"""`tf sandbox <command>`: TensorFactory sandboxes over the API, with the same commands, output and exit codes as the
npm package's lib/sandbox.js (SPEC.md §4.6), except the wording of network failures. Standard library only, so it runs
on Windows too.

The key comes from TENSORFACTORY_API_KEY or the setup's key file and leaves this process only as the Authorization
header of a request to the base URL (client.py). Nothing is retried: a create is not idempotent. run, attach, ssh and cp
talk to one program in the sandbox over a WebSocket (attach.py).
"""

from __future__ import annotations

import codecs
import errno
import json
import math
import os
import posixpath
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import urllib.parse
from pathlib import Path
from types import SimpleNamespace
from typing import Any, Callable, NoReturn

from . import attach
from .client import (DEFAULT_BASE_URL, ID_RE, KEY_RE, USER_AGENT, TensorFactory, TensorFactoryError, _origin,
                     _tools_wait, saved_key, shell_quote)

SETTINGS_URL = "https://tensorfactory.ai/settings/sandbox-configuration"
CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]")
# What a command takes as an id. Any other word is a sandbox's name (find): the API refuses names that start with sbx_.
SANDBOX_ID = re.compile(r"sbx_[A-Za-z0-9_-]{1,124}")
# What run and create open in a terminal (--open). omp and pi are tools the create call installs first.
HARNESSES: dict[str, list[str] | None] = {"opencode": ["opencode"], "omp": ["omp"], "pi": ["pi"],
                                          "shell": ["bash", "-l"], "none": None}
NAMES = {"opencode": "OpenCode", "omp": "omp", "pi": "pi", "shell": "a shell"}
# run <one of these> in a terminal opens it, as --open does.
AGENTS = ("opencode", "omp", "pi")
# A first word that names one of these takes the local file as its second word.
INTERPRETERS = ("python", "python3", "node", "bash", "sh")
RUNNERS = {".py": "python3", ".js": "node", ".mjs": "node", ".cjs": "node", ".sh": "bash"}
MAX_UPLOAD = 50 * 1024 * 1024
# The terminals a sandbox knows. Another one (Ghostty, Kitty, Alacritty) goes as xterm-256color, which they all follow:
# tmux, less and others refuse a name they do not know.
TERMS = re.compile(r"(xterm|screen|tmux)(-256color)?|xterm-color|linux|vt100|vt220|dumb")
# The options that make a sandbox, for run and create.
MAKE: dict[str, type] = {"size": str, "model": str, "name": str, "allow": list, "idle": str, "tools": str, "open": str}
# The longest idle time the API takes: a program in the background does not keep its sandbox awake.
BACKGROUND_IDLE_S = 3600
# A stop takes the API 20 to 35 s, and it finishes one whose caller has left. A refusal comes well within this time.
STOP_S = 3
# Starts "$@" in tmux's session bg, each program in a window of its own that stays when the program ends, so attach shows
# its last output. One that ends within a second is reported: `ended <exit code>`, then what it printed. env, because
# tmux gives a single word to a shell. 127: a sandbox made before the image had tmux. 126: tmux did not start it.
# Ctrl-Z leaves a coding agent running, as Ctrl-B, then D, does: it would pause itself, and no shell could wake it.
BACKGROUND = r"""command -v tmux >/dev/null || exit 127
set -- env "$@"
if tmux has-session -t =bg 2>/dev/null; then tmux new-window -t =bg: -c /workspace "$@"
else tmux start-server \; set -g remain-on-exit on \; set -g status off \; set -g mouse on \; set -g window-size latest \; bind -n C-z if -F '#{m/r:^env ([^ ]*/)?(opencode|omp|pi)( |$),#{pane_start_command}}' detach-client 'send-keys C-z' \; new-session -d -s bg -x 120 -y 32 -c /workspace "$@"
fi || exit 126
sleep 1
[ "$(tmux display -p -t =bg: '#{pane_dead}')" = 1 ] || exit 0
tmux display -p -t =bg: 'ended #{pane_dead_status}'
tmux capture-pane -p -S - -t =bg: | sed '/^$/d;/^Pane is dead/d' | tail -n 20"""
NO_TMUX = "This sandbox was made before programs could run in the background. Make a new one."
# -u: the image sets no UTF-8 locale, and tmux would draw underscores for a program's lines and symbols.
ATTACH = ["sh", "-c", f"command -v tmux >/dev/null || {{ echo '{NO_TMUX}'; exit 1; }}; tmux has-session -t =bg || "
          "{ echo 'Nothing was started in the background here.'; exit 1; }; exec tmux -u attach -t =bg"]
# cp: packs one file or folder, under its own name, a link as what it points to. 66: there is none. 67: a link to /.
PACK = ('[ -e "$0" ] || exit 66; p=$(realpath -- "$0") || exit 2; [ "$p" != / ] || exit 67; '
        'cd -- "$(dirname -- "$p")" && exec tar -czf - -- "$(basename -- "$p")"')


class Exit(Exception):
    """A stop with an exit code and a message. `body` is the API's JSON answer, when there was one (shown with --json).
    `unstarted`: the program it is about is known not to have started. `gone`: the API knows no such sandbox. `late`: no
    answer came in time."""

    def __init__(self, code: int, message: str, body: str | None = None, unstarted: bool = False, gone: bool = False,
                 late: bool = False):
        super().__init__(message)
        self.code, self.message, self.body, self.unstarted, self.gone, self.late = code, message, body, unstarted, gone, late


def me() -> str:
    """How hints name this command: the name it was started by (cli.py sets TF_CMD)."""
    return os.environ.get("TF_CMD") or "tensorfactory"


def usage_error(message: str) -> Exit:
    return Exit(2, f"{message}\nSee: {me()} sandbox --help")


def steps(*pairs: tuple[str, str]) -> str:
    """What to run next, under a message: each (what, command) on a line of its own, so a command can be copied whole."""
    width = max(len(what) for what, _ in pairs)
    return "\n\n" + "\n".join(f"  {what:<{width}}   {command}" for what, command in pairs)


def sign_in() -> str:
    """Name the login command that saves a key for future sandbox requests."""
    return steps(("Sign in", f"{me()} login"))


def idle_time(s: dict[str, Any]) -> str:
    """A sandbox's idle time as people say it: 5 minutes, or 90 seconds."""
    n = s.get("idle_timeout_s")
    if not isinstance(n, int) or n % 60:
        return f"{clean(n)} seconds"
    return "1 minute" if n == 60 else f"{n // 60} minutes"


def help_text() -> str:
    n = me()
    return f"""Usage: {n} sandbox <command> [options]

A microVM with OpenCode inside. By default it reaches only TensorFactory's API and the hosts you allow.
For now --allow takes GitHub, PyPI and npm hosts, listed at https://tensorfactory.ai/docs/guides/sandboxes/

  {n} sandbox run                 A new sandbox, with OpenCode open in your terminal. Leaving it stops the sandbox.
                                 Choose your own defaults at {SETTINGS_URL}
  {n} sandbox run job.py          Run a file or a program in a new sandbox, then delete it
  {n} sandbox run --bg opencode   Start a program in the background and leave it running
  {n} sandbox attach sleepy-otter Go into that program. Ctrl-B, then D, leaves it running
  {n} sandbox ssh sleepy-otter    A terminal in a sandbox you have

Commands:
  run [options] [<file or program> [args]...]
                         A local file is uploaded to /workspace first. Output, exit code and piped input are yours.
                         Without one it opens OpenCode. Leaving it stops the sandbox, which also ends ssh and attach
                         in other terminals
      --open omp|pi|shell    Open this in place of OpenCode
      --bg                   Start the program in the background. attach shows it
      --in <name>            Use a sandbox you have. One that runs already is left running
      --keep                 At the end, stop the new sandbox in place of deleting it
      --rm                   When you leave it, delete the new sandbox in place of stopping it. The files of ssh and
                             attach in other terminals go too
      --name <name>          Your own name. Without it a new sandbox gets a random one
      --size s|m|l           0.5, 1 or 2 cores (your own default, else m). xl comes later
      --allow <host>         A host it may reach. Repeat it for more
      --idle <seconds>       It stops after this long with nothing going on (your own default, else 300.
                             With --bg 3600)
      --tools <a,b>          Security tools to install (trivy, gitleaks, ...)
      --model <id>           The model OpenCode starts on
  attach <name>          Go into the program run --bg started. Ctrl-B, then D, leaves it running
  ssh <name> [-- <program> [args]...]
                         A new terminal, bash unless you name a program
  exec <name> [--cwd <path>] [--timeout <s>] -- <command>...
                         Run one command, for scripts. For pipes or redirects: -- sh -c '<script>'
  cp <name>:<path> [<here>]
                         Copy a file or folder out of a sandbox to this computer, into the current folder unless you
                         name a place. A path without a / at the start is in /workspace. A stopped sandbox is resumed
                         for the copy and stopped again. This needs tar here: macOS, Linux and Windows have it
  create [options]       Make a sandbox and open it, as run does. In a script, or with --open none or --json,
                         it only prints it
  list, get <name>       Your sandboxes, or one of them
  stop, resume <name>    A stopped sandbox is not charged. Its files stay until it is deleted, which can be 7 days
                         after it was made. A program in the background goes on after a resume. attach, ssh, cp
                         and run --in resume it first
  rm <name>              Delete it
  settings               What a new sandbox gets without options, and its price

<name> is a sandbox's name or its id. Every command but run, attach, ssh and cp takes --json to print the API's answer unchanged.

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
        raise Exit(1, f"Not signed in.{sign_in()}")
    if not KEY_RE.fullmatch(key):
        raise Exit(1, f"The API key has characters a key cannot have.{sign_in()}")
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
            late = e.type == "timeout"
            hint = f" {on_timeout}" if on_timeout and late else ""
            raise Exit(1, f"{e.message[:1].upper()}{e.message[1:]}.{hint}", late=late) from None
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
        raise Exit(1, f"{clean(e.message)}{later}", answer, gone=e.status == 404) from None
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
        pairs.insert(0, ("name", clean(s["name"])))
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
    head = ["NAME", "STATUS", "SIZE", "MODEL", "CREATED", "ID"]
    body = [[clean(s.get(k)) for k in ("name", "status", "size", "model", "created_at", "id")] for s in items]
    w = [max([len(h)] + [len(r[i]) for r in body]) for i, h in enumerate(head)]
    lines = ["  ".join(c if i == len(r) - 1 else c.ljust(w[i]) for i, c in enumerate(r)) for r in [head, *body]]
    return "\n".join(lines) + "\n"


def whole_number(flag: str, value: str) -> int:
    if not re.fullmatch(r"[0-9]{1,9}", value):
        raise usage_error(f"{flag} must be a whole number of seconds.")
    return int(value)


def one_name(positionals: list[str], command: str) -> str:
    if len(positionals) != 1 or not positionals[0]:
        raise usage_error(f"{command} needs exactly one sandbox name.")
    return positionals[0]


def label(s: dict[str, Any]) -> str:
    """How messages name a sandbox: its name when it has one, else its id, ready to paste into a shell."""
    return shell_quote(clean(s.get("name") or s.get("id")))


def checked(s: Any) -> dict[str, Any]:
    """A sandbox from the API, its id fit for a URL path."""
    if not isinstance(s, dict) or not ID_RE.fullmatch(str(s.get("id"))):
        raise Exit(1, "TensorFactory sent a sandbox id this command cannot use.")
    return s


def find(ctx: dict[str, Any], word: str) -> dict[str, Any]:
    """The sandbox a command names: {id} for an id, else the one of the account's list with that name."""
    if SANDBOX_ID.fullmatch(word):
        return {"id": word}
    _, data = call(ctx, "GET", "/sandboxes")
    items = data.get("sandboxes") if isinstance(data, dict) else None
    named = [s for s in (items if isinstance(items, list) else []) if isinstance(s, dict) and s.get("name") == word]
    # one that failed to start keeps its name in the list, and only counts when no other has it
    hits = [s for s in named if s.get("status") != "failed"] or named
    if len(hits) > 1:
        ids = " or ".join(clean(s.get("id")) for s in hits)
        raise Exit(1, f"{len(hits)} sandboxes are named {clean(word)}. Use an id: {ids}")
    if not hits:
        raise Exit(1, f"You have no sandbox named {clean(word)}.{steps(('See them', f'{me()} sandbox list'))}")
    return checked(hits[0])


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
        if name in ("json", "help") or options.get(name) is bool:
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


def by_itself(code: int) -> bool:
    """Whether a program ended by itself: past 128 a signal killed it, and -1 stands for no exit code at all."""
    return 0 <= code <= 128


def is_terminal() -> bool:
    """Both ends are a terminal: what ssh and run's OpenCode need, and what makes create open a harness."""
    return sys.stdin.isatty() and sys.stdout.isatty()


def npm_line(command: str) -> str:
    return f"A live terminal from Windows needs the npm package.{steps(('Run', f'npx tensorfactory sandbox {command}'))}"


def plan(words: list[str]) -> dict[str, Any] | None:
    """What run runs: {command, args, file, remote}; `file` is the local file to upload first, or None. None for
    anything that is neither a local file nor a program name (a prompt)."""
    first, rest = words[0], words[1:]
    at = 1 if first in INTERPRETERS and rest else 0
    local = Path(words[at])
    if words[at] and local.is_file():
        if local.stat().st_size > MAX_UPLOAD:
            raise Exit(1, f"{clean(words[at])} is larger than 50 MB, the most run uploads.")
        if not os.access(local, os.R_OK):
            raise Exit(1, f"Couldn't read {clean(words[at])}.")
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


def outcome(s: dict[str, Any], result: tuple[str, Any] | None) -> int:
    """The exit code of a finished session as the API sent it (-1: none), or the Exit for an error from the API or a
    lost connection."""
    if result is None or result[0] == "closed":
        raise Exit(1, "Connection lost. The sandbox may still be running."
                      f"{steps(('Go back to it', f'{me()} sandbox ssh {label(s)}'))}")
    if result[0] == "error":
        raise Exit(1, clean(result[1]))
    return result[1] if isinstance(result[1], int) and not isinstance(result[1], bool) else -1


def running(ctx: dict[str, Any], word: str) -> dict[str, Any]:
    """The sandbox `word` names, resumed first when it is stopped, with one line saying so."""
    s = find(ctx, word)
    if "status" not in s:
        s = checked(call(ctx, "GET", f"/sandboxes/{s['id']}")[1])
    if s.get("status") != "stopped":
        return s
    sys.stderr.write(f"Sandbox {label(s)} is stopped. Resuming it.\n")
    ctx["started"] = checked(or_say(charged(s, "may still run"),
                                    lambda: call(ctx, "POST", f"/sandboxes/{s['id']}/resume", None, 120))[1])
    return ctx["started"]


def within(seconds: float, work: Callable[[], Any]) -> Any:
    """What `work` answers, or an Exit that is `late` after `seconds` in all: the client's own timeout starts again for
    each address of the API's name."""
    done: list[tuple[Any, BaseException | None]] = []

    def run() -> None:
        try:
            done.append((work(), None))
        except BaseException as e:  # raised again below
            done.append((None, e))
    t = threading.Thread(target=run, daemon=True)
    t.start()
    t.join(seconds)
    if not done:
        raise Exit(1, f"No answer in {seconds} s.", late=True)
    answer, error = done[0]
    if error:
        raise error
    return answer


def stop_soon(ctx: dict[str, Any], s: dict[str, Any], again: str) -> bool:
    """Stops a sandbox and says how that went, without waiting more than STOP_S for the answer. `again` is the command
    that opens it again. Answers False when it may still run, or when it and its files are lost."""
    it = label(s)
    stop_it = steps(("Stop it", f"{me()} sandbox stop {it}"))
    stopping = False
    try:
        now = within(STOP_S, lambda: call(ctx, "POST", f"/sandboxes/{s['id']}/stop", None, STOP_S)[1])
    except Exit as e:
        try:
            now = {"status": "deleted"} if e.gone else within(STOP_S, lambda: look(ctx, s, STOP_S))
        except Exit:
            now = None
        # without an answer to this either, the stop may never have reached the API
        if e.late and not now:
            say(f"Sandbox {it} may still be running: {e.message}{stop_it}\n")
            return False
        status = (now or {}).get("status")
        stopping = e.late and status == "running"
        # somebody may have stopped it already, which also ends the connection
        if not stopping and status not in ("stopped", "failed", "deleted"):
            say(f"Couldn't stop sandbox {it}: {e.message}{stop_it}\n")
            return False
    status = now.get("status") if isinstance(now, dict) else None
    if status == "deleted":
        say(f"Sandbox {it} was deleted meanwhile.\n")
        return True
    if status == "failed":
        say(f"Sandbox {it} is lost, and its files with it.\n")
        return False
    say((f"Stopping sandbox {it}. This can take a minute." if stopping else f"Stopped sandbox {it}.")
        + steps(("Open it", again), ("Delete it", f"{me()} sandbox rm {it}"))
        + "\n\nIt costs nothing while stopped.\n"
          "Its files stay until it is deleted, which can be 7 days after it was made.\n"
        + (f"If the stop fails, it stops by itself after {idle_time(s)} idle.\n" if stopping else ""))
    return True


def charged(s: dict[str, Any], runs: str) -> str:
    """For a sandbox this command started: that it `runs` and is charged, when it stops by itself and how to stop it."""
    return (f"Sandbox {label(s)} {runs} and is charged until it is idle for {idle_time(s)}."
            f"{steps(('Stop it now', f'{me()} sandbox stop {label(s)}'))}\n")


def look(ctx: dict[str, Any], s: dict[str, Any], timeout: float = 10) -> dict[str, Any] | None:
    """The sandbox as the API sees it now, None without an answer."""
    try:
        _, now = call(ctx, "GET", f"/sandboxes/{s['id']}", None, timeout)
    except Exit as e:
        return {"status": "deleted"} if e.gone else None
    return now if isinstance(now, dict) else None


def left_running(ctx: dict[str, Any]) -> str:
    """After a failure: `charged` for the sandbox this command started (ctx["started"]), "" when the API says it does not
    run."""
    now = look(ctx, ctx["started"])
    if now and now.get("status") != "running":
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


def upload(ctx: dict[str, Any], s: dict[str, Any], file: Path, remote: str) -> None:
    """Uploads a local file to `remote` through attach: sh -c 'cat > "$0"', 8 KiB stdin frames, then close_stdin."""
    ws = connect_attach(ctx, s["id"])
    frame = {"type": "start", "command": "sh", "args": ["-c", 'cat > "$0"', remote], "tty": False}
    with open(file, "rb") as f:
        code = outcome(s, attach.run(ws, frame, f.read, sys.stdout, sys.stderr))
    if code != 0:
        raise Exit(1, f"Couldn't upload {clean(str(file))} to {remote} (exit {code}).")


def taken(target: Path) -> Exit:
    return Exit(1, f"{clean(str(target))} is there already. Name another place, or move it away.")


def unwritten(target: Path, why: Any) -> Exit:
    if isinstance(why, OSError):
        why = errno.errorcode.get(why.errno or 0, str(why))
    return Exit(1, f"Couldn't write {clean(str(target))}: {clean(why)}")


def run_tar(*args: str) -> tuple[int | None, int, str]:
    """Runs this computer's own tar. Answers its exit code (None: there is none here), how many lines it printed and the
    first it said on stderr."""
    if sys.platform == "win32":  # which would take a tar.exe in the current folder first
        tar = [str(Path(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "tar.exe"))]
    elif sys.platform == "darwin":  # Apple's takes ._x for a part of x without this option, which GNU tar doesn't know
        tar = ["/usr/bin/tar", "--options=!mac-ext"]
    else:
        tar = ["tar"]
    try:
        r = subprocess.run([*tar, *args], stdin=subprocess.DEVNULL, capture_output=True, check=False,
                           env={**os.environ, "TAR_OPTIONS": ""})  # it could switch GNU tar's care off
    except OSError:
        return None, 0, ""
    said = r.stderr.decode("utf-8", "replace").strip().split("\n")[0]
    return r.returncode, r.stdout.count(b"\n"), said or "tar was ended"


def open_up(top: Path) -> tuple[int, Path | None, Callable[[], None]]:
    """Goes through what cp unpacked, never through a link, with every folder open to its owner: one of a sandbox can be
    read-only or closed. Answers how many files, folders and links there are, the first that is something else (a pipe),
    and `close`, which gives the folders their rights back."""
    todo, opened, count = [str(top)], [], 0
    odd = None
    while todo:
        file = todo.pop()
        mode = os.lstat(file).st_mode
        count += 1
        if stat.S_ISDIR(mode):
            if mode & 0o700 != 0o700:
                os.chmod(file, mode & 0o777 | 0o700)
                opened.append((file, mode & 0o777))
            todo += [os.path.join(file, name) for name in os.listdir(file)]
        elif not (stat.S_ISREG(mode) or stat.S_ISLNK(mode)):
            odd = odd or Path(file)

    def close() -> None:
        for file, mode in reversed(opened):
            os.chmod(file, mode)

    return count, odd, close


def place(source: Path, target: Path) -> None:
    """Moves a file or folder to `target`, but never over what came there since cp looked: a rename would replace a
    file."""
    mode = os.lstat(source).st_mode
    if stat.S_ISDIR(mode):
        if os.path.lexists(target):
            raise taken(target)
        source.chmod(0o700)  # a read-only folder can't be moved
        source.rename(target)
        target.chmod(mode & 0o777)
        return
    try:
        try:
            os.link(source, target)
        except FileExistsError:
            raise
        except OSError:  # a disk without hard links, such as a USB stick
            new = open(target, "xb")
            try:
                with new, open(source, "rb") as f:
                    shutil.copyfileobj(f, new)
                shutil.copymode(source, target)
            except BaseException:
                target.unlink()
                raise
    except FileExistsError:
        raise taken(target) from None


def can_copy(target: Path) -> None:
    """What can stop a copy on this computer, asked before a stopped sandbox is started for it."""
    try:
        os.rmdir(tempfile.mkdtemp(prefix=".tf-cp-", dir=target.parent))
    except OSError as e:
        raise unwritten(target, e) from None
    if run_tar("--version")[0] is None:
        raise Exit(1, "cp needs the program tar on this computer.")


class PlainStderr:
    """Our stderr for a sandbox's words: only text and line ends, so they can't work the terminal, its clipboard for
    one."""

    def __init__(self) -> None:
        self.utf8 = codecs.getincrementaldecoder("utf-8")("replace")
        self.buffer = self  # attach.py writes a stream's bytes to this

    def write(self, data: bytes) -> None:
        sys.stderr.write(re.sub(r"[\x00-\x09\x0b-\x1f\x7f-\x9f]", "", self.utf8.decode(data)))

    def flush(self) -> None:
        sys.stderr.flush()


def download(ctx: dict[str, Any], s: dict[str, Any], remote: str, target: Path) -> int:
    """Copies `remote` out of the sandbox to `target`, which does not exist yet. The sandbox packs it, and this computer's
    tar unpacks it in a new folder beside the target, so nothing you have is touched and a copy cut off leaves nothing.
    What comes is not trusted: tar writes nothing outside that folder, and only one file or folder is taken, of files,
    folders and links, and only when each name in the archive is there: a disk can take A and a for one."""
    tmp = None
    try:
        ctx["open"] = True
        if ctx["halted"]:
            return ctx["halted"]
        tmp = Path(tempfile.mkdtemp(prefix=".tf-cp-", dir=os.path.abspath(target.parent)))
        archive, files = tmp / "archive", tmp / "files"
        frame = {"type": "start", "command": "sh", "args": ["-c", PACK, remote], "tty": False}
        with open(archive, "wb") as f:
            result = attach.run(connect_attach(ctx, s["id"]), frame, None, SimpleNamespace(buffer=f), PlainStderr())
        if result is not None and result[0] == "closed":
            raise unwritten(target, result[1])
        code = outcome(s, result)
        if code == 66:
            raise Exit(1, f"There is no {clean(remote)} in sandbox {label(s)}.")
        if code == 67:
            raise Exit(1, f"{clean(remote)} is a link to the whole sandbox. cp needs a file or a folder.")
        if code not in (0, 1):  # 1: a file changed while tar read it
            raise Exit(1, f"Couldn't copy {clean(remote)} (exit {code}).")
        files.mkdir()
        own = ["--no-same-owner", "--no-same-permissions"] if hasattr(os, "getuid") and os.getuid() == 0 else []
        here, names, said = run_tar("-tzf", str(archive))
        if here == 0:
            here, _, said = run_tar("-xzf", str(archive), *own, "-C", str(files))
        if here != 0:
            raise unwritten(target, said)
        got = list(files.iterdir())
        if len(got) != 1 or got[0].is_symlink():
            raise Exit(1, f"The sandbox sent something else than {clean(remote)}. Nothing was saved.")
        count, odd, close = open_up(got[0])
        if odd:
            raise Exit(1, f"{clean(str(odd.relative_to(files)))} is no file, folder or link. Nothing was saved.")
        if count != names:
            raise Exit(1, f"{clean(remote)} has names that this computer's disk can't tell apart, such as A and a. "
                          "Nothing was saved.\nPack it in the sandbox and copy the archive.")
        close()
        place(got[0], target)
        if code == 1:
            sys.stderr.write("Some files changed while they were copied. Copy again when nothing writes to them.\n")
        return 0
    except KeyboardInterrupt:
        return ctx["halted"]
    except OSError as e:
        raise unwritten(target, e) from None
    finally:
        ctx["open"] = False
        if tmp is not None:
            try:
                open_up(tmp)
                shutil.rmtree(tmp)
            except (OSError, RecursionError):
                sys.stderr.write(f"Couldn't delete {clean(str(tmp))}, a copy that is not whole.\n")


def run_program(ctx: dict[str, Any], s: dict[str, Any], p: dict[str, Any]) -> int:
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
            upload(ctx, s, p["file"], p["remote"])
        result = attach.run(connect_attach(ctx, s["id"]), frame, source, sys.stdout, sys.stderr, more)
        if result is not None and result[0] == "closed":
            ctx["halt"](1)
        return outcome(s, result)
    except KeyboardInterrupt:
        return ctx["halted"]
    finally:
        ctx["open"] = False


def background(ctx: dict[str, Any], s: dict[str, Any], p: dict[str, Any]) -> int | None:
    """run --bg: starts the program and answers None, with the sandbox's name on stdout alone, for a script, and what to
    do next on stderr. A program that ends at once shows its output, and its exit code is the answer."""
    try:
        ctx["open"] = True
        if ctx["halted"]:
            return ctx["halted"]
        if p["file"]:
            upload(ctx, s, p["file"], p["remote"])
        what = clean(p["file"].name if p["file"] else p["command"].rsplit("/", 1)[-1])
        # a word that ends in ; would end tmux's own command there
        words = [f"{w[:-1]}\\;" if w.endswith(";") else w for w in [p["command"], *p["args"]]]
        command = " ".join(shell_quote(w) for w in ["sh", "-c", BACKGROUND, "sh", *words])
        _, out = call(ctx, "POST", f"/sandboxes/{s['id']}/exec", {"command": command, "timeout_s": 30}, 90)
    except KeyboardInterrupt:
        return ctx["halted"]
    finally:
        ctx["open"] = False
    out = out if isinstance(out, dict) else {}
    if out.get("exit_code") == 127:
        raise Exit(1, NO_TMUX, unstarted=True)
    if out.get("exit_code") == 126:
        raise Exit(1, f"Couldn't start {what} in the background: {clean(out.get('stderr'))}", unstarted=True)
    if out.get("exit_code") != 0:
        raise Exit(1, f"The start of {what} was cut off. It may run in the background.")
    ended = re.fullmatch(r"ended (\d*)\n(.*)", str(out.get("stdout")), re.DOTALL)
    if ended:
        code = int(ended[1] or -1)  # tmux has none for a program that a signal killed
        say(f"{ended[2]}{what} {f'has already ended, with exit code {code}' if by_itself(code) else 'was killed'}.\n")
        return code
    n, it = me(), label(s)
    sys.stdout.write(f"{clean(s.get('name') or s['id'])}\n")
    todo = steps(("Go into it", f"{n} sandbox attach {it}"), ("Stop the sandbox", f"{n} sandbox stop {it}"))
    say(f"""{what} runs in the background in sandbox {it}.{todo}

In it, Ctrl-B, then D, leaves the program running.
It costs {price(s.get('price_per_hour_usd'))} until it stops: when you stop it, or after {idle_time(s)} with nobody connected.
The program pauses then, and goes on when you attach again.
""")
    return None


def open_terminal(ctx: dict[str, Any], s: dict[str, Any], words: list[str], again: str = "ssh",
                  leave: Callable[[int], bool] | None = None) -> int:
    """Opens `words` with a tty in our terminal. When it ends, says how long the sandbox stays up and how to come
    back, also after the API ended it (as it does when nothing is typed or printed for the sandbox's idle time). `leave`
    stops or deletes the sandbox instead: it gets the program's raw exit code and answers whether that worked. The
    terminal is already back to normal when anything is printed. Ctrl-Z does not go to a coding agent: it would pause
    itself, and no shell is there to wake it."""
    ws = or_say(charged(s, "runs") if ctx["started"] else "", lambda: connect_attach(ctx, s["id"]))
    env_term = os.environ.get("TERM", "")
    term = env_term if TERMS.fullmatch(env_term) else "xterm-256color"
    frame = {"type": "start", "command": words[0], "args": words[1:], "tty": True, "term": term}
    result = attach.terminal(ws, frame, os.path.basename(words[0]) in AGENTS)
    n = me()
    following = steps(("Stop it now", f"{n} sandbox stop {label(s)}"), ("Open it again", f"{n} sandbox {again} {label(s)}"))
    back = f"Sandbox {label(s)} runs until it is idle for {idle_time(s)}.{following}"
    if result is not None and result[0] == "error":
        ctx["started"] = None  # said here
        # it may be the sandbox that ended, so this does not say that it runs
        raise Exit(1, f"{clean(result[1])}\nA sandbox stops when it is idle for {idle_time(s)}.{following}")
    raw = outcome(s, result)
    code = exit_code(raw)
    if not leave:
        sys.stderr.write(back + "\n")
    # the second of two quick Ctrl-C comes here, after the first ended the program
    elif not catching(lambda code: None, lambda: leave(raw)):
        return code or 1
    return code


def remove(ctx: dict[str, Any], s: dict[str, Any]) -> bool:
    """Deletes a sandbox and says how that went. Answers False when it may still be there."""
    try:
        call(ctx, "DELETE", f"/sandboxes/{s['id']}", None, 30)
    except Exit as e:
        if e.gone:
            say(f"Sandbox {label(s)} was deleted meanwhile.\n")
            return True
        what = f"Sandbox {label(s)} may still be there" if e.late else f"Couldn't delete sandbox {label(s)}"
        say(f"{what}: {e.message}\nIt may still run, and is charged until it is idle for {idle_time(s)}."
            f"{steps(('Delete it', f'{me()} sandbox rm {label(s)}'))}\n")
        return False
    say(f"Deleted sandbox {label(s)} and its files.\n")
    return True


def run_in_new(ctx: dict[str, Any], s: dict[str, Any], p: dict[str, Any], bg: bool, keep: bool) -> int:
    """run in a new sandbox: runs the program, then deletes the sandbox, but only when the program is known to have ended
    by itself or never started. After a signal, an error or a lost connection, and with --keep, it stops it: that costs
    nothing and loses no work. A program that --bg started and that runs on keeps its sandbox running."""
    if not bg:
        say(f"Created sandbox {label(s)}.{'' if keep else ' It is deleted when the program ends. To keep it: --keep'}\n")
    over = False
    try:
        raw = (background if bg else run_program)(ctx, s, p)
        if raw is None:
            return 0
        code = exit_code(raw)
        # one that ended well at once in the background may have left a server running
        over = by_itself(raw) and not (bg and raw == 0)
    except KeyboardInterrupt:  # as the program ended
        code = ctx["halted"]
    except Exit as e:
        say(f"{e.message}\n")
        code, over = e.code, e.unstarted
    stop = keep or ctx["halted"] or not over
    done = stop_soon(ctx, s, f"{me()} sandbox ssh {label(s)}") if stop else remove(ctx, s)
    return code if done else code or 1


def defaults(ctx: dict[str, Any]) -> tuple[str, bool]:
    """The account's settings that this command follows: what a new sandbox opens, and whether leaving it deletes it.
    Without an answer they are ours: a stop loses nothing, and the create after this says what is wrong."""
    try:
        mine = call(ctx, "GET", "/sandbox-settings", None, 5)[1]
    except Exit:
        mine = None
    if not isinstance(mine, dict):
        return "opencode", False
    harness = mine.get("open")
    return harness if isinstance(harness, str) and harness in NAMES else "opencode", mine.get("on_exit") == "delete"


def made_of(values: dict[str, Any]) -> dict[str, Any]:
    """The create call's body from the options given, so the API owns every other default."""
    body: dict[str, Any] = {k: values[k] for k in ("size", "model", "name") if k in values}
    if "allow" in values:
        body["allow_hosts"] = values["allow"]
    if "idle" in values:
        body["idle_timeout_s"] = whole_number("--idle", values["idle"])
    if "tools" in values:
        body["tools"] = [t.strip() for t in values["tools"].split(",") if t.strip()]
    return body


def with_tool(body: dict[str, Any], harness: str | None) -> dict[str, Any]:
    """`body` with the tool that `harness`, what opens or runs in the sandbox, needs."""
    if harness in ("omp", "pi") and harness not in body.get("tools", []):
        body["tools"] = [*body.get("tools", []), harness]
    return body


def starting() -> str:
    return f"The sandbox may still be starting.{steps(('Check it', f'{me()} sandbox list'))}"


def make(ctx: dict[str, Any], body: dict[str, Any]) -> tuple[str, Any]:
    return call(ctx, "POST", "/sandboxes", body, _tools_wait(body.get("tools")), starting())


def opened(ctx: dict[str, Any], s: dict[str, Any], harness: str, rm: bool = False) -> int:
    """Opens `harness` in the sandbox just made, after its name and price."""
    ctx["started"] = s
    sys.stdout.write(rows([("name" if s.get("name") else "id", clean(s.get("name") or s["id"])),
                           ("price", price(s.get("price_per_hour_usd")))]))
    sys.stdout.flush()
    return open_stopped(ctx, s, harness, rm)


def open_stopped(ctx: dict[str, Any], s: dict[str, Any], harness: str, rm: bool = False) -> int:
    """Opens `harness` in a sandbox that this command started, and stops the sandbox when the user leaves it. With `rm` it
    deletes it, but only when the program is known to have ended by itself."""
    then = ("the sandbox and its files are deleted. To keep them: --keep" if rm
            else "the sandbox stops. Its files stay until it is deleted.")
    sys.stderr.write(f"Opening {NAMES[harness]}. When you leave it, {then}\n")
    again = f"{me()} sandbox run --in {label(s)}{'' if harness == 'opencode' else f' --open {harness}'}"

    def leave(raw: int) -> bool:
        if rm and by_itself(raw):
            say(f"Deleting sandbox {label(s)}.\n")
            return remove(ctx, s)
        if rm:
            how = "without an exit code" if raw < 0 else f"with code {raw}"
            say(f"Not deleting sandbox {label(s)}, because the program ended {how}.\n")
        return stop_soon(ctx, s, again)

    return open_terminal(ctx, s, HARNESSES[harness] or [], leave=leave)


def own_end(args: list[str], options: dict[str, type]) -> int:
    """Where run's own options end: at '--' or at the first word, both the program's."""
    i = 0
    while i < len(args) and args[i] != "--" and args[i].startswith("-"):
        i += 2 if options.get(args[i][2:]) in (str, list) else 1
    return min(i, len(args))


def cmd_run(ctx: dict[str, Any], args: list[str]) -> int | str:
    """Everything from the program's name on belongs to it, so its own options (python3 -c ...) are not read here."""
    options = {**MAKE, "in": str, "bg": bool, "keep": bool, "rm": bool}
    cut = own_end(args, options)
    values, _ = parse(args[:cut], options)
    if values.get("help"):
        return help_text()
    if values.get("json"):
        raise usage_error("run takes no --json.")
    words = args[cut + 1:] if args[cut:cut + 1] == ["--"] else args[cut:]
    if words and SANDBOX_ID.fullmatch(words[0]):
        raise usage_error(f"{words[0]} is a sandbox, not a program."
                          f"{steps(('Run in it', f'{me()} sandbox run --in {words[0]} <file or program>'))}\n")
    harness = values.get("open")
    if len(words) == 1 and words[0] in AGENTS and not values.get("bg") and harness is None and is_terminal():
        harness, words = words[0], []
    if harness is not None and harness not in NAMES:
        raise usage_error(f"--open takes opencode, omp, pi or shell (got '{clean(harness)}').")
    if words and harness is not None:
        raise usage_error("run takes --open or a program, not both.")
    if "keep" in values and "rm" in values:
        raise usage_error("run takes --keep or --rm, not both.")
    if "bg" in values and "rm" in values:
        raise usage_error("--bg leaves the program running, so it takes no --rm.")
    if not words and values.get("bg"):
        raise usage_error("--bg needs a file or a program to start.")
    if not words and not is_terminal():
        raise usage_error("Without a terminal, run needs a file or a program."
                          f"{steps(('For example', f'{me()} sandbox run job.py'))}\n")
    extra = next((k for k in (*MAKE, "keep", "rm") if k != "open" and k in values), None) if "in" in values else None
    if extra:
        raise usage_error(f"--in uses a sandbox you have, so it takes no --{extra}.")
    p = plan(words) if words else None
    if words and not p:
        task = f"{me()} sandbox run --keep opencode run '<task>'"
        raise Exit(2, f"run takes a file or a program.{steps(('Give OpenCode a task', task))}")
    if not p and not attach.LIVE:
        raise Exit(1, npm_line(f"run --open {harness}" if harness not in (None, "opencode") else "run"))
    body = made_of(values)
    ctx["client"] = connect()
    if "in" in values:
        harness = harness or "opencode"
        s = running(ctx, values["in"])
        if not p:
            return open_stopped(ctx, s, harness) if ctx["started"] else open_terminal(ctx, s, HARNESSES[harness] or [])

        def work() -> int:
            code = (background if values.get("bg") else run_program)(ctx, s, p)
            if code is None:
                return 0
            if ctx["started"]:
                say(charged(ctx["started"], "runs"))
            return exit_code(code)

        return guarded(ctx, "", work)
    if values.get("bg"):
        body.setdefault("idle_timeout_s", BACKGROUND_IDLE_S)
    if p:
        with_tool(body, p["command"])
        return guarded(ctx, "Stopping the sandbox. This can take a moment.\n",
                       lambda: run_in_new(ctx, checked(make(ctx, body)[1]), p, "bg" in values, "keep" in values))
    said = harness is not None and ("keep" in values or "rm" in values)
    ours, rm = ("opencode", False) if said else defaults(ctx)
    harness = harness or ours
    with_tool(body, harness)
    return opened(ctx, checked(or_say(f"{starting()}\n", lambda: make(ctx, body))[1]), harness,
                  "rm" in values or (rm and "keep" not in values))


def cmd_create(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, MAKE)
    if values.get("help"):
        return help_text()
    if positionals:
        raise usage_error(f"create takes options only (got '{clean(positionals[0])}')."
                          f"{steps(('Run something', f'{me()} sandbox run <file or program>'))}\n")
    harness = values.get("open")
    if harness is not None and harness not in HARNESSES:
        raise usage_error(f"--open takes opencode, omp, pi, shell or none (got '{clean(harness)}').")
    body = made_of(values)
    ctx["client"] = connect()
    wants_live = not ctx["json"] and harness != "none" and is_terminal()
    if wants_live and attach.LIVE and harness is None:
        harness = defaults(ctx)[0]
    harness = harness or "opencode"
    with_tool(body, harness)
    text, s = or_say(f"{starting()}\n", lambda: make(ctx, body))
    if wants_live and attach.LIVE:
        return opened(ctx, checked(s), harness)
    emit(ctx, text, s, describe)
    if wants_live:
        sys.stderr.write(npm_line(f"ssh {label(checked(s))}") + "\n")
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
    name = one_name(positionals, "get")
    ctx["client"] = connect()
    emit(ctx, *call(ctx, "GET", f"/sandboxes/{find(ctx, name)['id']}"), describe)
    return 0


def cmd_exec(ctx: dict[str, Any], args: list[str]) -> int | str:
    options = {"cwd": str, "timeout": str}
    if "--" not in args:
        if parse(args, options)[0].get("help"):
            return help_text()
        raise usage_error("exec needs the command after '--'."
                          f"{steps(('For example', f'{me()} sandbox exec <name> -- uname -a'))}\n")
    cut = args.index("--")
    values, positionals = parse(args[:cut], options)
    if values.get("help"):
        return help_text()
    name = one_name(positionals, "exec")
    words = args[cut + 1:]
    if not words:
        raise usage_error("exec needs a command after '--'.")
    timeout = whole_number("--timeout", values["timeout"]) if "timeout" in values else None
    ctx["client"] = connect()
    return run_exec(ctx, find(ctx, name)["id"], " ".join(shell_quote(w) for w in words), values.get("cwd"), timeout)


def cmd_attach(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, {})
    if values.get("help"):
        return help_text()
    name = one_name(positionals, "attach")
    if values.get("json"):
        raise usage_error("attach takes no --json.")
    if not is_terminal():
        raise usage_error("attach needs a terminal.")
    if not attach.LIVE:
        raise Exit(1, npm_line(f"attach {shell_quote(clean(name))}"))
    ctx["client"] = connect()
    return open_terminal(ctx, running(ctx, name), ATTACH, "attach")


def cmd_ssh(ctx: dict[str, Any], args: list[str]) -> int | str:
    cut = args.index("--") if "--" in args else len(args)
    values, positionals = parse(args[:cut], {})
    if values.get("help"):
        return help_text()
    name = one_name(positionals, "ssh")
    if values.get("json"):
        raise usage_error("ssh takes no --json.")
    words = args[cut + 1:] if cut < len(args) else ["bash", "-l"]
    if not words:
        raise usage_error("ssh needs a program after '--'.")
    if not is_terminal():
        there = f"{me()} sandbox run --in {shell_quote(clean(name))} <file or program>"
        raise usage_error(f"ssh needs a terminal.{steps(('Without one', there))}\n")
    if not attach.LIVE:
        raise Exit(1, npm_line(f"ssh {shell_quote(clean(name))}"))
    ctx["client"] = connect()
    return open_terminal(ctx, running(ctx, name), words)


def cmd_cp(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, {})
    if values.get("help"):
        return help_text()
    if values.get("json"):
        raise usage_error("cp takes no --json.")
    name, _, there = (positionals[0] if positionals else "").partition(":")
    if len(positionals) > 2 or not name or not there:
        raise usage_error("cp copies out of a sandbox to this computer."
                          f"{steps(('For example', f'{me()} sandbox cp <name>:results'))}\n")
    remote = "/" + posixpath.normpath(posixpath.join("/workspace", there)).lstrip("/")
    if remote == "/":
        raise usage_error("cp needs a file or a folder, not the whole sandbox.")
    to = (positionals[1] if len(positionals) > 1 else "") or "."
    target = Path(os.path.normpath(os.path.join(to, posixpath.basename(remote))) if os.path.isdir(to)
                  else os.path.abspath(to))
    if os.path.lexists(target):
        raise taken(target)
    if not os.path.isdir(target.parent):
        raise Exit(1, f"There is no folder {clean(str(target.parent))}.")
    ctx["client"] = connect()
    can_copy(target)
    s = running(ctx, name)

    def work() -> int:
        try:
            code = download(ctx, s, remote, target)
            if code == 0:
                sys.stdout.write(f"Saved {clean(str(target))}\n")
            return code
        finally:
            if ctx["started"]:
                stop_soon(ctx, s, f"{me()} sandbox ssh {label(s)}")
            ctx["started"] = None  # said there

    return guarded(ctx, "", work)


def change(command: str, method: str, suffix: str) -> Callable[[dict[str, Any], list[str]], int | str]:
    def run(ctx: dict[str, Any], args: list[str]) -> int | str:
        values, positionals = parse(args, {})
        if values.get("help"):
            return help_text()
        name = one_name(positionals, command)
        ctx["client"] = connect()
        text, data = call(ctx, method, f"/sandboxes/{find(ctx, name)['id']}{suffix}", None, 120)
        s = data if isinstance(data, dict) else {}
        emit(ctx, text, data, lambda _: f"{clean(s.get('name') or s.get('id'))}  {clean(s.get('status'))}\n")
        return 0

    return run


def cmd_settings(ctx: dict[str, Any], args: list[str]) -> int | str:
    values, positionals = parse(args, {})
    if values.get("help"):
        return help_text()
    if positionals:
        raise usage_error(f"settings takes no arguments. Change them at {SETTINGS_URL}")
    ctx["client"] = connect()

    def human(j: Any) -> str:
        s = j if isinstance(j, dict) else {}
        return rows([("opens", NAMES.get(s.get("open"), clean(s.get("open")))),
                     ("when you leave", "deleted" if s.get("on_exit") == "delete" else "stopped"),
                     ("size", clean(s.get("size"))),
                     ("price", price(s.get("price_per_hour_usd"))),
                     ("idle stop", idle_time(s))]) + f"\nChange them at {SETTINGS_URL}\n"

    emit(ctx, *call(ctx, "GET", "/sandbox-settings"), human)
    return 0


COMMANDS = {
    "run": cmd_run,
    "attach": cmd_attach,
    "create": cmd_create,
    "list": cmd_list,
    "get": cmd_get,
    "exec": cmd_exec,
    "ssh": cmd_ssh,
    "cp": cmd_cp,
    "stop": change("stop", "POST", "/stop"),
    "resume": change("resume", "POST", "/resume"),
    "rm": change("rm", "DELETE", ""),
    "settings": cmd_settings,
}


def main(argv: list[str]) -> int:
    """Entry point: argv after `sandbox`. Answers the exit code. An error is printed once: with --json as JSON on
    stdout (the API's own answer when it sent one), else on stderr."""
    for stream in (sys.stdout, sys.stderr):  # a Windows console or pipe may not encode every character
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(errors="replace")
    command, args = (argv[0], argv[1:]) if argv else (None, [])
    cut = args.index("--") if "--" in args else len(args)
    # run takes no --json, and one after the program's name is the program's.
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
