# SPEC: tensorfactory-vscode

The single source of truth for this repo. Every non-obvious fact here was **verified empirically**
against the live API or VS Code's shipped source, not inferred from docs. Where a fact came from an
experiment, the experiment is written down so you can re-run it.

**How this doc is organised.** The middle sections (§2–§9) are stable reference: read them before
changing how the model reaches VS Code; most "obvious" designs are already proven impossible in §5.
The volatile facts (model, versions, dates) live in one place, [§1 Snapshot](#1-snapshot), so there's
a single spot to update. The appendices are **append-only logs**: add to them, don't rewrite them.

## Contents

- [§1 Snapshot](#1-snapshot): volatile facts, update in place
- [§2 What & why](#2-what--why)
- [§3 Architecture](#3-architecture)
- [§4 API contract](#4-api-contract)
- [§5 VS Code platform constraints](#5-vs-code-platform-constraints): why the obvious approaches fail
- [§6 Working in the repo](#6-working-in-the-repo): layout, style, commands, testing
- [§7 Release & publishing](#7-release--publishing)
- [§8 Change recipes](#8-change-recipes): append-only
- [§9 Boundaries & assumptions](#9-boundaries--assumptions)
- [Appendix A: Open items](#appendix-a-open-items): append-only
- [Appendix B: Bug ledger](#appendix-b-bug-ledger): append-only
- [Appendix C: Release & model history](#appendix-c-release--model-history): append-only

---

## 1. Snapshot

**Volatile facts: update this table in place; don't scatter these numbers through the prose.**

| | |
|---|---|
| API | `https://api.tensorfactory.ai/v1` (override: `--base-url`, `TENSORFACTORY_BASE_URL`) |
| Key | the user's own, from the API keys page of the TensorFactory console (`TENSORFACTORY_API_KEY`, or typed in) |
| Models | read from `GET /v1/models` at runtime; nothing is pinned (§4.3) |
| Context window | per model from the list; 32768 when it gives none · max output 8192 · max **4 images/request** (client cap) |
| Published (npm) | `@tensorfactory/vscode`: **0.3.2**. The old `@deepvariance/vscode` is at **0.1.8** |
| Published (npm) | `tensorfactory` (`packages/npm`, also installed as `tf`): **0.8.0** (0.2.0 was never published) |
| Published (PyPI) | `tensorfactory` (`packages/python`, also installed as `tf`, and the Python client): **0.8.0** |
| Extension (vsix) | `tensorfactory.tensorfactory-vscode` **0.5.0** |
| Min VS Code | `1.104` to install; agent-mode utility-model fix needs `1.128+` (§5.5) |
| Facts verified on | VS Code 1.127–1.128 |

---

## 2. What & why

Get a user from *a TensorFactory key* to *a working AI coding assistant in VS Code* with **one command
and no config files**.

```bash
npx @tensorfactory/vscode
```

**User:** someone with VS Code and a TensorFactory API key. Should not have to read a guide or edit a
config file.

**Success criteria:**

- [x] One command; the only question asked is the API key (none with `TENSORFACTORY_API_KEY` set).
- [x] Nothing is installed or written when the key is missing, rejected, or the API is down.
- [x] The key is never printed or logged, and never stays on disk in plaintext.
- [x] No file we touch is destroyed: anything we rewrite is backed up first.
- [x] Re-running is safe and idempotent.
- [x] No model id is pinned: the picker shows what `GET /v1/models` lists.
- [x] The model streams, calls tools, reads images, and shows its thinking, where its entry says it can.

---

## 3. Architecture

Two packages, one shared core. **The CLI and the extension share `src/`, so the API calls and the
model rules have exactly one implementation.** esbuild bundles `src/` into the extension.

```
npx @tensorfactory/vscode
  │
  ├─ 1. key                    TENSORFACTORY_API_KEY, or a hidden prompt; --yes without one → exit 1, touch nothing
  ├─ 2. listModels()           GET /v1/models with the key: checks it, picks the default model
  ├─ 3. installVsix()          bundled .vsix, no marketplace
  ├─ 4. writeHandoff()         ~/.tensorfactory/vscode-handoff.json (0600): key, base URL, model, agents
  └─ 5. enableProposedApi()    ~/.vscode/argv.json → thinking view
        ↓
VS Code launches
  extension activate()
    ├─ ensureByokUtilityDefault()   chat.byokUtilityModelDefault = mainAgent (§5.5)
    ├─ consumeHandoff()             key → SecretStorage, chat.defaultModel = picked model, DELETE the file
    └─ registerLanguageModelChatProvider('deepvariance', provider)
         ↓
    Chat model picker → every chat model in GET /v1/models
```

**Why the handoff file.** The CLI runs in a terminal; the extension runs in VS Code. They can't share
memory. The key is written `0600` to `~/.tensorfactory/vscode-handoff.json`; the extension moves it
into SecretStorage (`tensorfactory.apiKey`) and **deletes the file** on activation, so the plaintext
copy lives for *seconds*.

**The extension must stay installed: it *is* what answers Chat's requests.** Uninstalling it removes
the models from the picker. Only the handoff file is transient.

**Identifiers are TensorFactory's since 0.3.0 / 0.5.0.** npm `@tensorfactory/vscode`, bin
`tensorfactory-vscode`, extension id `tensorfactory.tensorfactory-vscode`, vendor `tensorfactory`,
commands `tensorfactory.*`. A new extension id is a new extension to VS Code, so the CLI moves people
off the old one: after installing the new one it uninstalls `deepvariance.deepvariance-vscode`
when present (and prints the command if that fails), and swaps that id for
the new one in `argv.json`'s `enable-proposed-api`. The old `deepvariance.*` commands still run the new
ones for one release (registered in code only, and skipped when the old extension still owns them).
No setting holds the old id, so settings.json needs no rewrite. The old extension's SecretStorage
can't be read under the new id; nothing is lost, since its old key never worked on TensorFactory
and the CLI hands the key over again.

---

## 4. API contract

TensorFactory is an OpenAI-compatible API at `https://api.tensorfactory.ai/v1`. The base URL ends in
`/v1`; every path below is relative to it.

### 4.1 Endpoints

| Endpoint | Auth | Behaviour |
|---|---|---|
| `GET /models` | Bearer | `{items:[…], data:[…]}`, popular models first (§4.3) |
| `POST /chat/completions` | Bearer | OpenAI-compatible, streaming supported |

There is no health route. `--health` asks for `/models` with no key: any status below 500 (a `401`
included) means it is up; a 5xx or a transport error means it is not.

### 4.2 Authentication

`Authorization: Bearer <key>`. Users get a key from the API keys page of the TensorFactory console.
There is no registration endpoint and no invite: the user brings the key. `401` or `403` on `/models`
means the key was rejected, and setup stops before anything is written.

### 4.3 The model list, and how the default is picked

Read `items` (or `data` when `items` is absent). A chat model has `kind: "language"` (`"chat"` is
read the same way, as the TensorFactory curl installer `install.sh` does). Per entry:

| Field | Read from | When absent |
|---|---|---|
| Tool calling | `capabilities.tools`, else a top-level `tools` | `true` if no entry in the list carries a tools flag, else `false` |
| Context | `context_length`, else `capabilities.context` | `32768` |
| Image input | `capabilities.inputs` includes `"image"` | `false` |

**Default model:** the list comes with the popular models first, so the default follows its order. Among
chat models whose `status` is `available` (or absent), tool-capable once any entry carries a tools flag,
and not `security_restricted`: the first that lists at least 64,000 tokens of context, else the first
such model; otherwise the first chat model. Coming-soon chat models are not listed at all. The rules live
in `src/models.js` and match `install.sh`, so every installer
picks the same default. Never hardcode a model list.

The CLI picks the default and passes it in the handoff; the extension writes it to
`chat.defaultModel` (§5.5). The provider lists **every** chat model, reads the list once per
`refresh()`, and keeps the last list that loaded in `globalState` (`tensorfactory.models`) so a failed
fetch doesn't empty the picker.

### 4.4 Streaming shape: `reasoning` is a separate field

The provider forwards `delta.content` as text and `delta.reasoning` as a thinking part:

```jsonc
data: {"choices":[{"delta":{"reasoning":"Thinking"}}]}      // ← chain of thought, NOT content
data: {"choices":[{"delta":{"content":"Hello"}}]}           // ← the actual answer
data: [DONE]
```

A reasoning model can spend most of its token budget in `reasoning` before any `content`, so a low
`max_tokens` yields an empty answer. Which field name each TensorFactory model streams its thinking in
is **not verified yet** ([Appendix A](#appendix-a-open-items)).

### 4.5 Images per request

A request carries the whole conversation, so images accumulate across turns. The provider keeps the
**4 most recent** images and replaces older ones with a visible note. Degrade, don't die, and never
drop an image silently, or the model answers confidently about something it cannot see. The cap of 4
is a client-side choice, not a TensorFactory limit.

### 4.6 Sandbox commands

`tf sandbox <command>` (the same program as `npx tensorfactory sandbox`) starts and drives sandboxes:
microVMs with their own kernel and OpenCode inside, whose outbound traffic is blocked except
TensorFactory's API and the hosts the user allows. It makes API calls only. The code is
`packages/npm/lib/sandbox.js` (Node built-ins only), the tests `packages/npm/test/sandbox.test.js`. The
Python package has the same commands with the same output and exit codes (`packages/python/src/tensorfactory/sandbox.py`,
standard library only, tests `packages/python/tests/test_cli.py`): a change to one is made in both. Only the wording of
a network failure differs: npm prints `Couldn't reach <base>: <code or "no answer in N s">.`, Python the client's own
`Couldn't reach <origin>: <reason>.` or `No answer from <origin>: <reason>.`, and a refused redirect is npm's network
error but Python's `TensorFactory answered HTTP 302.`. The exit code is 1 in both. `create` waits 120 s plus 600 s for
each tool in `--tools`, well past what the API takes (it answers once each one is installed, up to 120 s each), and when
no answer comes in that time both add
`The sandbox may still be starting. Check it with: tf sandbox list`. The Python client's `sandboxes.create` and
`sandboxes.install_tools` wait the same, and its timeout errors have `type` `"timeout"`.
The curl door has no `sandbox` command.

**API contract.** All routes need `Authorization: Bearer tf_...`. Errors use the API's standard body
`{error: {type, message, field, retry_after_s}}`. While the feature is closed for the caller, every route
is 404 `not_found`.

| Route | Request | Success |
|---|---|---|
| `POST /v1/sandboxes` | `{size?: "s"\|"m"\|"l"\|"xl" (default "m"), model?: string (a chat model id from `GET /v1/models`), name?: string (1-64 printable chars, not starting with `sbx_`; without one the API picks a random two-word name of 10 to 15 characters; one that another sandbox of the account has answers 409), allow_hosts?: string[] (for now only `github.com`, `api.github.com`, `codeload.github.com`, `raw.githubusercontent.com`, `release-assets.githubusercontent.com`, `pypi.org`, `files.pythonhosted.org`, `registry.npmjs.org`), idle_timeout_s?: integer 60-3600 (default 300), tools?: string[] (≤8 catalogue names such as trivy or gitleaks, each installed before the answer, up to 120 s each)}` | 201 sandbox |
| `GET /v1/sandboxes` | | 200 `{sandboxes: [sandbox]}`: the caller's, not deleted, those running or starting first, then the newest, at most 100 |
| `GET /v1/sandboxes/{id}` | | 200 sandbox |
| `POST /v1/sandboxes/{id}/exec` | `{command: string (1-8000 chars), cwd?: string (absolute path, default "/workspace"), timeout_s?: integer 1-600 (default 120)}` | 200 `{exit_code, stdout, stderr, duration_ms, truncated}`, stdout and stderr each cut at 1,048,576 bytes |
| `GET /v1/sandboxes/{id}/attach` | WebSocket upgrade, frames below | 101; before the upgrade the checks and messages of exec (404, 409 with "resume it" for a stopped one), 426 `upgrade_required` without `Upgrade: websocket` |
| `POST /v1/sandboxes/{id}/tools` | `{tools: string[] (1-6 catalogue names, installed one after another, up to 120 s each)}` | 200 `{sandbox: id, results: [{tool, installed, exit_code, stderr}]}`, 502 with the same body when one failed; 409 while another install runs, or when the tools' download hosts could not be opened (try again, or create it with `tools`) |
| `POST /v1/sandboxes/{id}/stop` | | 200 sandbox (`stopped`) |
| `POST /v1/sandboxes/{id}/resume` | | 200 sandbox (`running`) |
| `DELETE /v1/sandboxes/{id}` | | 200 sandbox (`deleted`) |

Sandbox object: `{id: "sbx_" + 32 hex, name, status: "creating"|"running"|"stopped"|"failed"|"deleted",
size, model, allow_hosts, idle_timeout_s, price_per_hour_usd, created_at, started_at, stopped_at,
ready_ms, error}` (`error` null unless failed: `"start_failed"`, `"lost"`, `"no_credit"`).

**Attach frames** (one connection runs one program; every frame is JSON text, `data` is base64). Client: first, within
10 s, `{type: "start", command, args?: [], tty?: false, rows?: 24, cols?: 80, term?, cwd?: "/workspace"}` (no other
field; `command` is an executable, not a shell line), then `{type: "stdin", data}` (at most 8 KiB of bytes),
`{type: "resize", rows, cols}`, `{type: "close_stdin"}`, `{type: "ping"}`. Server: `{type: "ready"}` once the program
runs, `{type: "stdout" | "stderr", data}` (with a tty all output is stdout), `{type: "taken", bytes}`,
`{type: "exit", exit_code}` then close 1000, or `{type: "error", message}` then close 1008 (a bad client frame) or 1011
(the sandbox or the connection failed).

Output needs no answer. The server stops reading from the sandbox while the client does not read, so the client only
has to stop reading while its own output is full: Node pauses the socket from a `write` that returned false until that
stream's `drain`; Python writes and flushes each frame before it reads the next.

Input has a window. `taken` says the program took `bytes` more decoded stdin bytes. The client keeps at most 1 MiB of
stdin bytes sent and not yet taken: piped input, a `run <file>` upload and the keys typed in a live terminal all wait
for room. The server closes with 1008 at 2 MiB untaken, which the client never reaches. It also ends a session that
sends more than 5,000 frames in 10 seconds (1008), so without a tty input under 1 KiB waits up to 10 ms for more and
goes together, in frames of at most 8 KiB (the end of the input sends what waits at once); with a tty every key goes at
once.

Silence: the server ends a connection once nothing was sent or received for the sandbox's idle time, with an `error`
frame, so a frozen client (a laptop gone to sleep) does not hold it open. Without a tty the client sends
`{type: "ping"}` every 30 s from `start` until the exit frame, also while its output is blocked or its input has ended,
so a program that prints nothing keeps running. With a tty it sends none: the typing is the sign. After that `error` in
a live terminal the CLI puts the terminal back, prints the message and the line it prints on leaving (how long the
sandbox runs and how to open it again), and exits 1. The WebSocket pings every 20 s, with their missed-pong check, are
separate and run in both cases.

Errors: 400 `invalid_request` (with `field`; also for `xl`, which comes later), 402 `insufficient_credit`, 404 `not_found` (unknown id,
another owner's id, or deleted), 409 `conflict` (exec on a sandbox that is not `running`, and the message
says to resume it, resume on one not `stopped`, stop on one not `running`), 429 `sandbox_limit` (too many
live sandboxes or CPU cores), 429 `rate_limited` with `retry_after_s` (too many creates in a minute),
503 `sandbox_unavailable` with `retry_after_s` (nothing is charged), 504 `timeout` when exec passes `timeout_s`.

**Commands.** Each but `run`, `attach`, `ssh` and `cp` takes `--json`, which prints the API's answer unchanged. `<name>` is a
sandbox's name or its id. A word that starts with `sbx_` is an id and goes into the path as it is. Any other word is
looked up in `GET /sandboxes`, and only the id found there reaches a path: none is `You have no sandbox named <name>.`,
more than one is `N sandboxes are named <name>. Use an id: <id> or <id>`, both exit 1. One with
status `failed` only counts when no other has the name. Messages
name a sandbox by its name, or by its id when it has none, quoted for a shell.

A message never holds a command inside a sentence. What to run next follows after an empty line, each command on a line of
its own behind a short label (`steps`), so it can be copied:

```
Stopping sandbox sleepy-otter. This can take a minute.

  Open it     tf sandbox run --in sleepy-otter
  Delete it   tf sandbox rm sleepy-otter

It costs nothing while stopped.
Its files stay until it is deleted, which can be 7 days after it was made.
If the stop fails, it stops by itself after 5 minutes idle.
```

An idle time is said in minutes, or in seconds when it is no whole number of them (`idleTime`).

| Command | Request |
|---|---|
| `run [options] [--open opencode\|omp\|pi\|shell]` | Needs a terminal on stdin and stdout, else exit 2. `POST /sandboxes` with exactly the options given (`--size`, `--model`, `--name`, `--allow` → `allow_hosts`, `--idle` → `idle_timeout_s`, `--tools` → `tools`, split at commas), so the API owns every other default. Before it, `GET /sandbox-settings` (5 s, skipped when `--open` and one of `--keep` and `--rm` are given): `open` counts without `--open`, `on_exit: delete` without `--keep`. No answer, or a value this version does not know, means `opencode` and `stop`. Prints the name and the price, then `Opening OpenCode. When you leave it, the sandbox stops. Its files stay until it is deleted.`, and opens the harness with a tty (`opencode`, `omp`, `pi`, or `bash -l` for `shell`; `omp` and `pi` are added to `tools`). When the harness ends, the sandbox is `POST .../stop` (see "The end of a run"). With `--rm` or `on_exit: delete` it is `DELETE`d, but only for the raw exit codes 0 to 128, and the line before says `When you leave it, the sandbox and its files are deleted. To keep them: --keep`. After any other end it says `Not deleting sandbox <name>, because the program ended with code <n>.` and stops it. The end of our own terminal is a SIGHUP, also when the shell ignores that signal: it never deletes. A `DELETE` gets 30 s, then `Sandbox <name> may still be there`. `run opencode`, `run omp` and `run pi` with no more words do the same in a terminal |
| `run [options] <file or program> [args]...` | Creates a sandbox, prints `Created sandbox <name>. It is deleted when the program ends. To keep it: --keep` on stderr, attaches with `tty: false` (the remote stdout and stderr go to ours, our stdin goes on when it is not a terminal, else `close_stdin` at once), then `DELETE`s the sandbox and says so on stderr, but only when the program is known to have ended by itself (an exit code of 0 to 128 as the API sent it) or never started. For any other or no exit code (killed), after a signal, a closed output, a lost connection or any error, and with `--keep`, it is `POST .../stop` instead, so no work is lost, and stderr names the `ssh` and `rm` commands for it. A sandbox that somebody stopped meanwhile counts as stopped, and one that is gone gives `Sandbox <name> was deleted meanwhile.` Exits with the remote exit code. A first word `omp` or `pi` is added to `tools` |
| `run --bg [options] <file or program> [args]...` | Creates a sandbox (`idle_timeout_s` 3600 unless `--idle` is given), starts the program in tmux and leaves both running, see below. When the program never started or has already failed, the sandbox is deleted (`--keep`: stopped). In every other case that does not leave it running, exit code 0 within a second too, it is stopped |
| `run --in <name> ...` | The same three forms in a sandbox the user has, resumed first as ssh does. It takes no option that makes a sandbox, `--keep` nor `--rm` (exit 2), and never deletes one. Without a program it stops a sandbox that it had to resume when the harness ends. Otherwise it stops nothing, and a sandbox it resumed is named at the end |
| `attach <name>` | As ssh, with the program `run --bg` started in place of bash. Needs a terminal |
| `ssh <name> [-- <program> [args]...]` | `GET /sandboxes/{id}` (and `POST .../resume` with the line `Sandbox <name> is stopped. Resuming it.` when it is stopped), then attach with `tty: true`, our terminal's size and `TERM` (`xterm-256color` for one that the image does not know, such as Ghostty's, Kitty's or Alacritty's). `bash -l` by default. Needs a terminal on stdin and stdout, else exit 2 |
| `create [options] [--open opencode\|omp\|pi\|shell\|none]` | In a terminal the same as `run` without a program, but `on_exit` does not count: it always stops. With `none`, `--json` or no terminal it prints the sandbox. A word that is not an option is exit 2 and names `run` |
| `list`, `get <name>` | `GET /sandboxes`, `GET /sandboxes/{id}` |
| `exec <name> [--cwd <path>] [--timeout <s>] -- <command>...` | `POST /sandboxes/{id}/exec`. Prints the remote stdout and stderr to ours and exits with the remote exit code (1 when it is not 0-255). A cut output adds a note on stderr |
| `cp <name>:<path> [<here>]` | Copies one file or folder out of the sandbox, resumed first as ssh does, and prints `Saved <place>`. See below. There is no copy into a sandbox: `run <file>` uploads one |
| `stop <name>`, `resume <name>`, `rm <name>` | `POST .../stop`, `POST .../resume`, `DELETE /sandboxes/{id}` |
| `settings` | `GET /sandbox-settings`: what a new sandbox gets without options, and `price_per_hour_usd` for that size |

`run` reads its own options up to the first word that is not one, or `--`. That word and all after it belong to the
program. An id there (0.4's `run <id> ...`) is exit 2 and names `--in`. The first word, or the second when the first is
`python`, `python3`, `node`, `bash` or `sh`, is a local file when it names a regular file on this computer. It is uploaded to `/workspace/<its name>` (at most 50 MB) through attach with
`sh -c 'cat > "$0"' <path>`, 8 KiB stdin frames each sent once the last has drained, `close_stdin`, and exit code 0
checked (else `Couldn't upload <file> to <path> (exit N).`, exit 1). Then it runs with the interpreter named, or by its
extension (`.py` python3, `.js` `.mjs` `.cjs` node, `.sh` bash), or else as
`sh -c 'chmod +x "$0" && exec "$0" "$@"' <path> [args]`. A first word with a space in it that is not a file is a prompt:
exit 2 with `run takes a file or a program.` and how to give OpenCode a task (`tf sandbox run --keep opencode run '<task>'`),
before any request.

`cp` takes a relative path from `/workspace`. `<here>` is the current folder by default: a folder that exists gets the copy
inside it, any other word is the copy's own name. Before any request it ends with exit 1 when the place is taken, its folder
does not exist or takes no files, or this computer has no `tar` (Linux: the one in `PATH`, macOS: `/usr/bin/tar`, Windows:
`%SystemRoot%\System32\tar.exe`). A stopped sandbox is resumed, and stopped again after the copy, a failed one too.

- **In the sandbox:** attach with `tty: false` and one script (`PACK` in both packages, a test holds them equal). It sends the
  file or folder as `tar -cz`, a link as what it points to, and ends with 66 when there is none and 67 when it is `/` or a link
  to it. Exit 1 of tar means a file changed while it was read: the copy is kept and stderr says so. Its stderr is shown without
  control characters other than line ends.
- **Here:** the archive goes into a new folder `.tf-cp-…` beside the target, `tar -t` counts its names and `tar -x` unpacks it
  there. That folder is deleted at the end, after Ctrl-C and a lost connection too, read-only folders in it as well.
- **What comes is not trusted.** Without `-P` neither GNU tar nor bsdtar writes outside the folder, by a file's name or through a
  link. The copy is refused unless it is one file or folder, no link, with only files, folders and links in it, and as many of
  them as the archive has names (a disk can take `A` and `a` for one). A link inside it stays the link it was, wherever it points.
- **To its place:** a file as a hard link, or as an exclusive copy on a disk without them, since a rename would write over a file
  that came there meanwhile. A folder is renamed after one more look, and that rename fails over a file and over a folder with
  something in it. A read-only folder is opened for the move and gets its rights back.

`--bg` sends one script through `exec` (`BACKGROUND` in both packages, a test holds them equal). It starts the program
in tmux's session `bg`, in `/workspace`, each program in a window of its own that stays when the program ends, so its
last output can still be read. A word that ends in `;` goes as `\;`, since tmux would end its own command there. A
sandbox made before the image had tmux answers 127: `This sandbox was made before programs could run in the background.
Make a new one.`, exit 1. 126 says that tmux did not start the program. `attach` runs `tmux -u attach -t =bg` with a tty. Ctrl-B, then D, leaves the program
running, and so does a lost connection. stdout gets the sandbox's name alone, for a script. stderr says how to go into
the program, how to stop the sandbox and that it costs money until then. A program that ends within a second has its
output and `<program> has already ended, with exit code N.` printed, nothing on stdout, and that code is ours. A background program does
not keep its sandbox awake: at `idle_timeout_s` with nobody connected the sandbox stops, the program pauses, and it goes
on after a resume, which `attach` does.

The end of a run: a stop takes the API 20 to 35 s, and it finishes one whose caller has left, so `run` and `create` wait 3 s
in all for its answer (Python in a thread, as its client's timeout starts again for each address). In time they print the
message above with `Stopped sandbox <name>.` and without its last line. Without one they read the sandbox once, for at most
3 s more. It still runs: the message above. No answer to that either, so the stop may never have arrived: `Sandbox <name> may
still be running: <message>` and how to stop it. A refusal comes well within the 3 s: `Couldn't stop sandbox <name>:
<message>` and how to stop it. A status `failed`: `Sandbox <name> is lost, and its files with it.` These three exit with 1
when the program's code was 0. SIGINT, SIGTERM and SIGHUP do nothing meanwhile, since a second quick Ctrl-C arrives here.

Ctrl-Z would make OpenCode, omp and pi close their screen and pause themselves, and no shell in the sandbox could wake them.
In `ssh`, `run` and `create` the key (`0x1a`, or its Kitty and xterm forms) is taken out of what is typed to a program with one
of these names, beside other keys and mouse reports too, but never out of a bracketed paste.
In tmux's session `bg` it detaches from them, as Ctrl-B, then D, does. Every other program gets it.

After ssh, attach or a harness in a sandbox that ran already: `Sandbox <name> runs until it is idle for N minutes.`, how to stop
it now and how to open it again (`ssh`, or `attach` after attach) on stderr, and the exit code is the program's. An `error`
frame prints its message (in a live terminal followed by the same, which then begins `A sandbox stops when it is idle for N
minutes.`, as the sandbox itself may have ended) and exits 1. A connection that ends without `exit` or `error` prints
`Connection lost. The sandbox may still be running.` and how to go back to it, and exits 1.

SIGINT, SIGTERM and SIGHUP in `run <file or program>` close the connection, which ends the program, and exit with 128
plus the signal's number. In a new sandbox, with `--bg` too, it catches them from before the create call until the stop
is answered: it prints `Stopping the sandbox. This can take a moment.` and stops the sandbox first, also when the terminal
has gone, and a second signal does not end that. A connection that is still opening ends at once. A closed output (`| head`)
does the same and exits 1. Python leaves a signal ignored that it was started with ignored (nohup).

A sandbox that a command created or resumed and leaves running is named on stderr: `Sandbox <name> runs and is
charged until it is idle for N minutes.` and how to stop it now. `run --in` says it at the end, also after a signal,
and every command after a failure, once `GET /sandboxes/{id}` does not say that it is not running (`may still run` when
there is no answer), and when a signal comes while the terminal opens. A signal during the resume says it with `may still
run`. A signal during the create of `create` or `run` without a program prints `The sandbox may still be
starting.` and how to check it. Each exits with 128 plus the signal's number.

The live terminal puts our terminal in raw mode, so every key, Ctrl-C too, goes to the program in the sandbox. It sends
a `resize` on each window change (Node: stdout `resize`; Python: SIGWINCH), and restores the terminal on a normal end,
an error, SIGINT, SIGTERM and SIGHUP (after a signal it exits with 128 plus its number). Unless the program exited by
itself it first writes `ESC[?1049l ESC[?25h ESC[?1000l ESC[?1002l ESC[?1003l ESC[?1006l ESC[?2004l`, which undoes the
alternate screen, a hidden cursor, mouse reports and bracketed paste. Node's raw mode works on Windows. Python on
Windows has no `termios`: ssh, attach and run without a program exit 1 before any request, with one line that names the same command after `npx tensorfactory`,
and create in a terminal prints the sandbox with that line. Everything without a terminal works there.

The WebSocket client is our own in both packages, so neither needs a dependency (Node 18 has no global WebSocket):
`packages/npm/lib/attach.js` (RFC 6455 over node:https, node:http only for loopback) and
`packages/python/src/tensorfactory/attach.py` (socket and ssl). Client frames are masked, fragmented and large
server frames are read, a ping gets its pong, a close is answered. An answer other than 101 (a redirect too, which is
not followed) is shown as any API error. Tests: `packages/npm/test/attach.test.js` and
`packages/python/tests/test_attach.py` against a stand-in that speaks these frames, including one run of ssh through a
real pty in each language.

`tf --version` (or `-V`) prints `tensorfactory <version>` from `packages/npm/package.json` and makes no request. It is
answered in `packages/npm/bin/tensorfactory.js`, before the installer. `tf --help` prints the
installer's usage, then the two lines that name `sandbox --help` and `--version`. The Python package does the same in
`packages/python/src/tensorfactory/cli.py`, its version from `src/tensorfactory/_version.py` (CI checks it equals
`pyproject.toml`'s).

**Native Windows setup.** Both packages ship the same `install.ps1` and
`windows/*.ps1` as the checkout. Invoke the system Windows PowerShell 5.1 executable with
`-NoProfile -ExecutionPolicy Bypass -File` and the original arguments, never an evaluated command string. A new Windows PC
blocks every script file, so without Bypass no command would start there. It counts for that one start, writes no setting,
and a Group Policy setting still wins (one made with `Set-ExecutionPolicy` doesn't). The source script also targets
PowerShell 7, and there local policy must permit scripts. Neither the POSIX `install.sh` path nor the hosted installer changes.
`tf` and `tensorfactory` keep the same commands, including sign-in and reversible setup for the agents in
[GUIDES.md](GUIDES.md). Windows configures existing tools without running vendor installers. Use native user
and application-data paths, respect client overrides and restrict key files and backups to the current user.
The [Windows guide](docs/install.md#windows) lists key sources, prerequisites and recovery.

**Every model, and Claude Code.** A tool with a model
list of its own gets every chat model that is available and calls tools (`list_all`, `Get-AllModels`), the start model
first. Setup asks for a model only when a chosen tool holds one: Aider, Cline, Codex CLI, Open Interpreter (`ONE_MODEL`).
Hermes reads our list itself. The start model is never a security model. The list is the one of the day of setup: running
the same command again brings in models added since and keeps the start model, or takes the one `--model` names. Claude Code is set up through its
user settings: `apiKeyHelper` reads the key file, `modelPicker` holds our models, and it needs version 2.1.242 or later
for that list. Its previous provider comes back on uninstall.

The wordmark (`install.sh` `banner`: `assets/banner.png` in half blocks, its trail in the brand purple) is drawn in two
places only: above `--help`, and at the top of the menu (or `setup` run on its own), every time. It needs a terminal on
stdout at least 61 columns wide, a UTF-8 locale and a `TERM` other than `dumb`. Without them the menu shows the plain
title. No other command draws it. Messages stay short: no line promises what the next question already shows.

An API error prints `error.message` on stderr and exits 1. With `--json` it prints once on stdout instead: the API's
JSON answer (key hidden), or `{"error":{"type":"cli","message":...}}` for the CLI's own errors. A 2xx reply that is
not JSON prints "unexpected reply (not JSON)" with its status and exits 1. A 404 prints "Sandboxes are not available
on this account yet." only when `GET /sandboxes` is 404 too (one extra request tells a closed feature from an
unknown id). A network failure prints one line and exits 1. Wrong usage exits 2. Nothing is retried: a create is
not idempotent.

**Security rules.**

- The key comes from `TENSORFACTORY_API_KEY`, else `${XDG_CONFIG_HOME:-~/.config}/tensorfactory/api_key`
  (refused when it is not a plain file, as `install.sh` does). Neither: `Not signed in. Run: <name> login`, exit 1,
  where `<name>` is the command the user ran (`tf`, `tensorfactory` or `npx tensorfactory`) on every platform.
- The key leaves the process only as the `Authorization` header to `TENSORFACTORY_BASE_URL` (default
  `https://api.tensorfactory.ai/v1`), the attach upgrade included. It is never printed and never put in argv. A key with characters
  outside printable ASCII is refused before `fetch`, because `fetch` quotes an invalid header value in its
  error text. An error body (a proxy may echo the header) is shown with the key replaced by `[your key]`.
  Success bodies and `exec` output are printed unchanged: the API never returns the key and the sandbox never
  holds it.
- The base URL must be https. Plain http is allowed only to `localhost`, `127.0.0.1` or `[::1]`, for local
  testing. Any host other than TensorFactory's gets the same stderr note `install.sh` prints. Redirects
  are refused, so the header cannot follow one to another host.
- A sandbox id goes into the URL path, so it must match `[A-Za-z0-9_-]{1,128}`, one from the API's list too: `..` or `/`
  cannot reach another route. A name never goes into a path.
- `exec` shell-quotes each word after `--` (single quotes, `'` → `'\''`, plain words left bare), so each
  local argument is one argument in the sandbox and a word cannot start a second command. Shell syntax is
  explicit: `-- sh -c '<script>'`. ssh and run send `command` and `args` as separate words, so no shell reads them.
- Text from the API shown in human output (names, models, messages) has control characters removed, so it
  cannot drive the terminal. `exec`, `ssh`, `attach` and `run` output is passed through as it came: it is the user's own program.

Not in this version: copying files out of a sandbox.

### 4.7 The Python client

PyPI `tensorfactory` is also a client for the API: `from tensorfactory import TensorFactory`
(`packages/python/src/tensorfactory/client.py`, standard library only: no runtime dependency). Its calls follow the
[API reference](https://tensorfactory.ai/docs/reference/api/) and send its field names unchanged.

| Call | Request |
|---|---|
| `models()`, `limits()` | `GET /models` (its `data`), `GET /limits` |
| `chat(model, messages, **params)`, `ask(...)` | `POST /chat/completions`; `ask` answers `choices[0].message.content` |
| `stream(model, messages, **params)` | the same with `stream: true`: yields each `data:` chunk until `[DONE]`; a chunk with `error` and no `choices` raises |
| `embed(model, input, **params)` | `POST /embeddings`, the vectors in `index` order |
| `generate(model, path=None, **fields)` | `POST /generations` with a new `Idempotency-Key` (a UUID), then `GET /generations/{id}?wait=10` until `done`, `failed` or `cancelled`; saves the first output to `path` |
| `speech(model, input, path=None, **params)` | `POST /audio/speech`, the audio bytes |
| `transcribe(model, file, **params)` | `POST /audio/transcriptions` as multipart/form-data |
| `video(model, path, **fields)` | `POST /videos` (multipart when `input_reference` or `input_video` is a local file, else JSON), `GET /videos/{id}?wait=60` until `completed` or `failed`, then `GET /videos/{id}/content` to `path` |
| `sandboxes.create/list/get/exec/install_tools/stop/resume/delete` | the routes in §4.6, plus `POST /sandboxes/{id}/tools` |
| `request(method, path, body)` | any route under the base URL |

Local files: a `pathlib.Path` or `bytes` in an image field of `generate` (`image`, `image_2`, `image_3`, `image_4`,
`mask`) becomes a `data:` URL, its type read from its first bytes (JPEG, PNG or WebP, else `ValueError`). A string is
sent unchanged (a link, a `data:` URL or an upload id). No upload flow: an edit's images total at most 7 MiB, which fits
the 10 MiB body as base64.

Errors: every failure raises `TensorFactoryError(status, message, body)` with `type`, `field` and `retry_after_s` from
the API's error body. `status` is 0 when no HTTP error came back: no answer, a broken stream, or a job that ended
`failed` or `cancelled` (then `type` is the job's error type and `body` the job). A request that starts something is never
retried; `generate` mints a new key per call, so calling it again is a new image. Once a run has started, `generate` and
`video` try a poll or a download again after a lost or broken-off answer, a 429 or a 5xx, for up to 20 minutes since the
last good answer, or 2 minutes when every answer is a 5xx. An error after the start has the run's id in `id`.

Timeout: the default is 1800 s per read. A non-streaming chat or speech call to a model that is not running holds the
connection without a byte while the model starts, then while it runs, which can take many minutes, so a shorter read
timeout fails calls the API would answer (0.1.0's 120 s did).

The security rules of §4.6 hold here too: the key comes from the `api_key` argument, `TENSORFACTORY_API_KEY`, or the
key file (refused when not a plain file); it must be printable ASCII; the base URL must be https (http only to
loopback) with no user, query or fragment, and its errors never repeat it; redirects are refused (urllib would forward
`Authorization`); an error body, and a failed job's message and `body`, have the key replaced by `[your key]`
(`_hide`). Signed file links (`result.outputs[].url`) are
fetched without the key, and only over https (or http to loopback). A download goes to a `.part` file beside `path`
first, so a broken one leaves nothing at `path`.

### 4.8 The installer's menu and commands

Tools are named after `setup` and `uninstall` only. A first word that is no command is `<word> is not a command.` with the
closest command (`closest`, one letter off, two in a word of five or more; `auth` is `login`) or `--help`, exit 2. A known
tool as the first word (`tf opencode`) and `--uninstall` still work, as published notes use them, and are shown nowhere.
`uninstall` with no names takes TensorFactory out of every tool, and deletes the key only when setup saved it. `remove`
does the same and always deletes the saved key and our records.

`mcp <assistant>...` (`claude` or `claude-code`, `codex`, `cursor`, `vscode`) connects an assistant to our MCP server,
`https://tensorfactory.ai/mcp`, which gives it our tools and leaves its own model. Without a name it asks, with the ones
it finds ticked. `mcp --uninstall [<assistant>...]` takes it out again, and `status` and `remove` know it. It is not in the menu.

- **Records**: `installs/mcp-<assistant>`, beside the tools' own, so the saved key stays while an assistant needs it.
- **Claude Code**: by its own command, `claude mcp add-json -s user`, because `~/.claude.json` holds much that Claude Code
  changes while it runs. Adding a name twice is an error there, so a server of that name the user made stops the command and
  stays. Only an entry our record names is removed, and only while it has our address and our way to sign in
  (`headersHelper` or `headers`). When Claude Code refuses to remove it, the command fails, and the record and the key
  stay for another try. On macOS and Linux a
  `headersHelper` reads the key file each time it connects, so no variable is needed. On Windows the entry names
  `TENSORFACTORY_API_KEY`, and goes in through standard input: Windows PowerShell drops the quotes of JSON in an argument.
- **Codex CLI**: our own marked block in `config.toml`, with marks that differ from those of `setup codex`, so each comes out
  on its own. A server named `tensorfactory` that is already there, in any form TOML allows, or `mcp_servers = { ... }` on one
  line, stops the command: Codex doesn't start with two definitions (`toml_names`, also for `setup`'s `model_providers`).
  It comes out only while it has our address and our key variable: anything else is the user's and stays.
- **Cursor** (`~/.cursor/mcp.json`) and **VS Code** (`mcp.json` in its user folder): one entry in the file. One of that name
  that is already there stops the command. Ours comes out only while it is as we wrote it, in any order of its keys.
- The key itself is in none of these files. Codex, Cursor and VS Code read `TENSORFACTORY_API_KEY`, and the command prints the
  line that sets it. VS Code 1.151.1 started outside a terminal on macOS reads it from the shell profile (tested with a
  stand-in server, 2026-12-28). Cursor is not tested.
- On Windows all named assistants are connected in one go or none is, as in `setup`. On macOS and Linux each stands alone.

`tf` with no arguments on a terminal opens a menu (`install.sh` `show_main_menu`); each row is also a command, so nothing
needs the menu:

| Row | Command | What it does |
|---|---|---|
| Set up TensorFactory in my tools | `setup` | the guided setup, as `tf` alone did up to npm 0.2.5 and PyPI 0.2.1 |
| Start a sandbox | `sandbox run --size <size>` | says the default size and its price per hour (`sandbox settings --json`), asks, then starts that size, also when the default changed meanwhile. Without a price it starts nothing. Not in the script on its own, which has no sandbox commands. The wrappers set `TF_BIN`, and `TF_NODE` or `TF_PYTHON`, so the menu starts the same copy again, by its path: `python -m` would look in the user's current folder first |
| My sandboxes | `sandbox list`, `run --in`, `stop`, `rm` | a list to pick from, then open, stop or delete it by its id. A delete asks first. Not in the script on its own |
| Service and model status | `models` | times `GET /models` (it needs no key) and lists every model: kind, price, context, recent record |
| Speed test a model | `speedtest [--model <id>]` | three streamed replies of up to 128 tokens, timed |
| Check and repair my setup | `doctor` | checks the key, models, setup records and files; offers to repair each broken setup (`--yes` accepts) |
| Take TensorFactory out of some tools | `uninstall <tool>...` | a ticked list of the tools set up |
| Remove TensorFactory completely | `remove [--yes]` | every tool, the saved key, `~/.config/tensorfactory` |
| Send feedback | `feedback` | a filled-in GitHub issue or email, for the user to send |
| Check for updates | `update` | asks npm or PyPI for the newest version, then updates with what installed it (npm, uv, pipx or pip) after a yes. Not in the script on its own |

- **Search lists** (`show_search_list`): the model pickers (setup, speedtest) and the models list take typed words: a row
  stays when it holds every word, any case, in its id or its note. Up/down, page up/down, Backspace, Enter, Esc.
  Letters are text there, so `j`/`k`/`q` don't move or quit as they do in the other menus. A lone Esc is told from a
  key's escape sequence by a 0.3 s wait (`read_escape_key`, shared with the menus); 0.1 s split the arrow keys of the
  pty tests, whose keys arrive 0.15 s apart. An `Esc [` sequence is read up to its final byte (0x40 to 0x7E), so left,
  right, Home, End, Delete and Ctrl+arrow do nothing and leave no byte unread.
  Without arrow keys (`TF_PLAIN`) it asks for words, then a number.
- **`status` and `doctor`**: `status` works offline. A missing setup record (`info`) points to `doctor` without
  hiding the other tools. Repair restores a missing settings file from its original backup before setting the tool
  up again. If a recorded backup is missing, restore that backup first. A missing manifest alongside `info` or
  `dirs`, or an empty or incomplete manifest, stops setup, repair and removal. `status` names the manifest to restore from the same
  setup. New setups save its checksum in `info` to detect lost rows. Cancelling setup after browser approval
  tries to revoke the new key before discarding the temporary files it needs for the request.
- **`models`**: the shell and Python `status()` accept a JSON `items` or `data` array, including an empty one.
  Every entry must be an object with a nonblank string `id`. The shell shows how long `GET /models` took and
  how many models are available and how many `soon`. A row: id, then kind (`language` shows as chat), price
  (`price_per_million_tokens_usd`, or `price_per_image_usd`), context, and `stats` when the API has them (`p95_s`,
  `success_pct`; some models only). Available first, in the list's order (popular first); `soon` last. On a terminal
  Enter shows a model's page and `t` times it; to a file or a pipe it prints every row.
- **`speedtest`**: each run streams `Count from 1 to 200, separated by spaces.` with `max_tokens` 128 and
  `stream_options.include_usage`. The time to the first token runs from the request's body being sent to the first
  chunk with `content`, `reasoning` or `reasoning_content`; tokens per second is (completion tokens - 1) over the time
  from that chunk to the last such chunk. The shell reads both from `curl --trace-time --trace-ascii -`, piped to awk:
  the trace holds the request headers and the key, so it is never written to a file and awk prints no header. A
  4xx stops the runs. The shell counts only successful transfers with a text or thinking delta, no stream error,
  complete input and output token counts and a final `[DONE]`. It shows the middle timing of completed runs and
  estimates their cost from `usage` and the list prices. If none finish, it fails without quoting a price.
  The Python client's `speedtest()` measures the same with its own clock, from opening the request: its first-token
  time also holds connecting (DNS, TCP and TLS, a new connection each run), so it reads a little higher.
- **Uninstall** keeps a different provider or model selected after setup. When settings changed, the original
  copies it reports are in a private `tensorfactory-backup.*` folder beside the TensorFactory config folder.
  If a marked block is damaged or edited, uninstall fails and keeps that tool's files and records for a retry.
  Move your changes outside the block and restore the original block and markers first. Older manifests with
  `mark` but no block checksum can detect missing or misordered markers, not edits inside an intact pair.
  Codex CLI and Open Interpreter are the exception, because they write into our blocks themselves: a new root key or table
  goes before the comment that ends the last one (a trusted folder, an MCP server, a pick in `/model`; seen in Codex
  0.179.0). They also take a table out with every comment right above it, our markers too (`codex mcp remove`; seen in
  0.180.0). When such a block changed, only the keys and tables we wrote come out (`toml_rest`, `Get-TomlRest`) and the rest
  stays. With a marker missing, or a table of ours outside them (`[mcp_servers.tensorfactory.tools.…]`, where Codex saves a
  tool the user always allows), ours are looked for in the whole file; `model_context_window` and `harness` are ours there
  only while our provider is set. A provider the user switched to stays with its model.
  The file as it was goes to a private `tensorfactory-backup.*` folder first, also before a second setup, and the message
  names it: what a person added to our own table goes with it. Two things still stop it, with nothing changed: lines that
  can be read wrong (`toml_unsure`, `$tomlUnsure`: a text or list of several lines, our model or table spelled another way)
  in the changed block, or anywhere when the whole file is searched, and a rest that still names our provider. The copies
  are written before the file changes.
  Version 0.2.5 could leave just `backup/` after uninstall. This isn't an active setup. The installer leaves
  that copy in place until it reuses or removes that tool's folder, then moves it to `tensorfactory-backup.*`
  and prints the path.
- **`remove`**: asks with Enter meaning no (`ask_no`, a real terminal only) unless `--yes`. It checks every tool
  before changing any of them, so a damaged block stops removal without deleting the backups or key. It takes every tool out,
  then deletes the key file even when the user put it there (a key from a browser sign-in is turned off first, as
  uninstall does), then `~/.config/tensorfactory`. It names a shell profile that still reads the key file, without
  editing it, and with `TF_WRAPPER` (set by the npm and Python wrappers) says how to remove the command itself.
- **`feedback`**: the API has no feedback route (unknown `/v1/*` routes answer 401). The message is
  typed here, then opened as `issues/new?title=&body=` on this repo or a `mailto:` to support@tensorfactory.ai; the
  user sends it. The body adds the version (`TF_VERSION`, set by the wrappers), `uname -sr` and the tools set up,
  never the key or paths.
- **Folders**: setup notes each folder it makes (`$STATE/dirs`, `note_new_folders`) and uninstall removes them once empty
  (`remove_made_folders`), deepest first. A tool counts as found from its folder only when the folder holds a file setup didn't
  write (`holds_tool_files`): an empty folder, or one with only a setup's files, was left over.

Python: `TensorFactory().status()` answers `{"up", "ms", "models"}` (or `{"up": False, "error"}` without raising);
`speedtest(model, runs=3, max_tokens=128)` answers the middle `first_token_s` and `tokens_per_s`, each run, the tokens
used and `cost_usd`. `build_feedback_links(message, kind)` (no key, no request) answers the issue and email links
`tf feedback` opens, the body adding the package version and OS.

New functions in `install.sh` use verb-first names in full words, stay under 40 lines, and carry comments that say
what the code does.

---

## 5. VS Code platform constraints

**This section exists to stop you re-deriving dead ends.** Each claim cites shipped source. Facts
verified on VS Code 1.127–1.128 at `/Applications/Visual Studio Code.app/…`.

### 5.1 Copilot Chat is built in

The `copilot` extension ships **inside** VS Code (`Resources/app/extensions/copilot`), which is why
`code --list-extensions` doesn't list it. BYOK ("bring your own key") **requires no GitHub account and
no Copilot plan.** So the built-in Chat is a legitimate target for testers with nothing installed.

### 5.2 ✗ You cannot automate VS Code's built-in BYOK. Do not try.

Four independent blockers, any one of which is fatal:

1. **The key is a secret-storage reference, not a value.**
   `src/vs/workbench/contrib/chat/common/languageModels.ts`: on write, a schema property marked
   `secret: true` is stored in `ISecretStorageService` under `chat.lm.secret.<hash>`; the file gets
   only an *encoded reference*. On read, `decodeSecretKey(value)` → `secretStorage.get(...)`. A
   plaintext `apiKey` written into `chatLanguageModels.json` is parsed as a *lookup name* and resolves
   to `undefined`. It does not work.
2. **It's only ever collected interactively.** The same file builds a `QuickInput` with
   `inputBox.password = true`. **No command accepts an API key as an argument.**
3. **One extension cannot write another's secrets.** `SecretStorage` is documented in `vscode.d.ts` as
   "secrets stored by **this** extension" and hangs off `ExtensionContext`. There is no API to plant a
   key into Copilot's store. → **A "configure-then-uninstall" helper extension is impossible.**
4. **A keyless group is invisible.** `apiKey` is `required` in the `customendpoint` schema; a group
   without one doesn't appear in the model picker at all. (Observed: a probe with only `requestHeaders`
   never showed up.)

Corollary: the `x-api-key` idea is dead too. VS Code's forbidden `requestHeaders` set (extracted from
the shipped bundle) contains `authorization` and `api-key` but **not** `x-api-key`, so a custom auth
header *would* pass, except TensorFactory takes a Bearer `Authorization` header (§4.2), and blocker 4
means the group wouldn't render anyway.

### 5.3 ✓ The supported path: be the provider

`vscode.lm.registerLanguageModelChatProvider(vendor, provider)` is **stable API** (present in
`vscode.d.ts`, not a proposal). An extension declaring:

```json
"contributes": { "languageModelChatProviders": [{ "vendor": "deepvariance", "displayName": "TensorFactory" }] }
```

serves models straight into the Chat picker and holds the key in **its own** SecretStorage. No BYOK
group, no `chatLanguageModels.json`, nothing to paste.

### 5.4 ⚠ Thinking requires a proposed API

There is **no thinking part in stable VS Code** (zero matches for "thinking" in `vscode.d.ts`). It
exists only as `vscode.proposed.languageModelThinkingPart.d.ts`:

```ts
export class LanguageModelThinkingPart {
  constructor(value: string | string[], id?: string, metadata?: { readonly [key: string]: any });
}
```

Using it needs **both**:

1. `"enabledApiProposals": ["languageModelThinkingPart"]` in the extension manifest, **and**
2. VS Code launched with `--enable-proposed-api tensorfactory.tensorfactory-vscode`.

(2) is made permanent through `~/.vscode/argv.json`. Verified in the shipped `out/main.js`:

```js
let e = ["enable-proposed-api", "log-level", ...];
case "enable-proposed-api":
  Array.isArray(c) && c.forEach(d => process.argv.push("--enable-proposed-api", d))
```

**This requires a full quit-and-reopen of VS Code, not a window reload**: the flag is read at launch.

> **README vs reality.** The README tells users to run *Reload Window*, which is correct 99% of the
> time: the model, chat, tools, and vision all appear after a reload (the extension host respawns).
> Only the *thinking view* needs the argv.json flag, applied at Electron launch: so the first time
> argv.json is written, thinking won't render until one full restart. After that it persists and
> reloads are fine forever. Keep the README on "Reload Window"; don't put a restart step in front of
> every user for a one-time, one-feature quirk.

**Risk:** proposed APIs can change or vanish between releases. The provider guards on
`vscode.LanguageModelThinkingPart` being defined and silently drops thinking if it isn't: it degrades,
never breaks, and never dumps raw reasoning into the answer as plain text.

### 5.5 Gotchas (append-only)

Platform quirks discovered in the field. **Append here; don't rewrite entries.**

**Agent mode needs a BYOK utility model (VS Code 1.128+).** Agent mode invokes a small *utility model*
for background tasks (titles, summaries) separate from the main model. With a BYOK model and no Copilot
plan, its default `copilot-utility-small` is unavailable, so agent mode errors: *"No utility model is
configured for 'copilot-utility-small' while the selected main agent model is BYOK."* Hit real testers
on every release before **0.1.7**. Not our bug (affects all BYOK providers) but it blocks
agent mode out of the box. **Fix, applied for the user:** the extension sets
`chat.byokUtilityModelDefault: "mainAgent"` on activation (`ensureByokUtilityDefault` in
`extension.js`), routing utility calls to the selected BYOK model. Guarded: skips VS Code versions
where the setting doesn't exist (`update()` would throw) and never overrides a user-set value: it only
flips the default `none`.

**Registering a provider does not publish a model: you must fire the change event.** Agent Sessions
offered only "Auto" while the regular Chat picker showed Qwen3.6 fine. Cause: VS Code keeps a
`_modelCache` and only fills it when a vendor is *resolved* (`_resolveAllLanguageModels` →
`provideLanguageModelChatInformation`). Registering a provider does **not** resolve it; the only
triggers are `selectLanguageModels()`: which the regular Chat picker calls, resolving every vendor:
and the provider's own `onDidChange`. The agent-host bridge behind Agent Sessions
(`AgentHostByokLmHandler.listModels`) only *reads* the cache:

```js
for (let i of this._languageModelsService.getLanguageModelIds())   // = Array.from(_modelCache.keys())
  { let n = lookupLanguageModel(i); n?.isBYOK && !n.targetChatSessionType && t.push({...}) }
```

So on a fresh window nothing had ever resolved us, the cache had no entry, and the bridge logged
`[Copilot] Found 1 models: Auto`. **Fix:** `provider.refresh()` unconditionally at the end of
`activate()`: it fires `onDidChange`, VS Code resolves us, the cache fills, the bridge picks us up.
Previously `refresh()` was only reached via `importHandoff`, which returns early on every startup
after the first. Regression test: *"activation resolves our models, so Agent Sessions can see them."*

Two dead ends ruled out along the way, so nobody re-tries them: **`isBYOK: true` in the model info is
a no-op**: the renderer auto-assigns it (`isBYOK: !isCopilotExtension`), so every non-Copilot
provider is already BYOK. And the **`chatProvider` API proposal is not needed**. Neither changes
anything; the gate was always cache population.

**The agent window is experimental and OFF by default on stable: both settings are required.** Even
once resolved (above), a BYOK model reaches the agent host only if *both* of these are true, and
neither is on a stable build:

```js
[Fg] : {type:"boolean", default: !isWeb && quality !== "stable", tags:["experimental","advanced"]}  // chat.agentHost.enabled
[R$t]: {type:"boolean", default: !1,                             tags:["experimental","advanced"]}  // chat.agentHost.byokModels.enabled
… this._configurationService.getValue(R$t) === !0 …   // strict: an unset value is a no
```

`quality !== "stable"` is **false** on stable VS Code, so `chat.agentHost.enabled` is on by default
only in Insiders. This is why the agent window worked on one machine and not another: the settings
had been flipped by hand there.

**Not applied silently: the CLI asks.** Unlike the utility-model fix (a bug fix for a hard error),
this turns on two *experimental* editor features, which is the user's call. `bin/cli.js` asks
`Turn on the <editor> agent window for <model>?` with `initialValue: true`; `--yes` and any non-TTY
take that default rather than hanging. The answer rides the handoff file as `agents`, and
`ensureAgentWindow` in `extension.js` applies it: settings are VS Code's, so only the extension can
write them, and only the CLI can ask. The prompt is skipped on forks (`HAS_AGENT_WINDOW`), where
`chat.agentHost.*` doesn't exist. Guards as ever: skip absent settings, skip anything a user or
policy already chose: an explicit `false` is an answer, not an omission.

**The agent host only starts at window load, so turning it on needs one more reload.** Writing
`chat.agentHost.enabled` during activation is too late for the window we're in: the host spawns at
load, so it never starts, and the agent window is empty even though every setting is correct. On a
clean machine the tester quits, reopens, looks, sees nothing and reports it broken. Measured:
session `…164323` wrote the settings and had **no** `agenthost.log`; the reload right after
(`…164341`) had one.

**Fix:** `ensureAgentWindow` returns which keys it changed, and `importHandoff` offers
`Reload Window` (running `workbench.action.reloadWindow`) only when it changed something: silent
otherwise, so nobody gets nagged for nothing. This is why the CLI's own note says *quit and reopen*
rather than *reload*: `argv.json` is only read when Electron launches, so the thinking view needs a
full restart, while the agent host only needs a window load.

**Verified on a clean slate:** all four settings wiped + extension uninstalled + handoff
cleared, then the real CLI path: settings written from nothing, key into SecretStorage, reload
offered, and Qwen3.6 visible in the agent window. Unit tests passed this the whole time it was
broken; only the wipe-and-rerun caught it. **Do that before claiming an agent-window change works.**

**Being visible isn't being selected: `chat.defaultModel` decides what a new chat opens on.** Once
resolved, our model is merely *available*; a tester still has to find it in the picker. VS Code
matches `chat.defaultModel` against a model **id** or **family**, case-insensitively:

```js
let t = o.find(n => n.metadata.id?.trim().toLowerCase() === e);       // id
if (t) return t;
let i = o.filter(n => n.metadata.family?.trim().toLowerCase() === e); // family (highest version wins)
```

**Applied for the user:** `ensureDefaultModel` in `extension.js` writes the default picked from
`GET /v1/models` (§4.3), an id the provider registers. It runs when a key is imported (handoff or the
Set Up command), not on every activation, because the id comes from the API. VS Code itself only applies it
to an empty session and never over an explicit user pick
(`_applyConfiguredDefaultForEmptySession`), so the blast radius is "which model a fresh chat opens
with". Guarded like `ensureByokUtilityDefault`: skip if the setting is absent, and only fill the empty
default: never overwrite a user value **or an enterprise policy** (`chat.defaultModel` has one:
`ChatDefaultModel`, 1.127+). One exception: a user-level value that is one of the ids older releases wrote
(`qwen-coder`, or the `qwen/qwen3.6-27b` family that releases up to 0.1.8 wrote) is replaced when
`/v1/models` doesn't list it, and the ready message says once which model new chats now start on. The
list is read only when such an id is there; if it can't be read, the value stays.

---

## 6. Working in the repo

### 6.1 Project structure

```
bin/cli.js                  The npx entry point (source). Bundled to dist/cli.js for publishing.
esbuild.mjs                 Bundles + minifies the CLI. Only dist/ and the .vsix reach npm.
src/                        Shared by the CLI *and* the extension (esbuild bundles it in).
  models.js                 Reading GET /v1/models: chat models, tools, context, the default pick
  api.js                    DEFAULT_BASE_URL, keyFromEnv, checkHealth, listModels
  handoff.js                writeHandoff / consumeHandoff: the CLI→extension key bridge
  editor.js                 detectEditors, installVsix, vsixPath
  argv.js                   ~/.vscode/argv.json: enables the proposed thinking API
test/*.test.js              CLI tests (node:test, stubbed fetch, temp dirs)

extension/
  package.json              contributes.languageModelChatProviders + enabledApiProposals
  src/constants.js          VENDOR and the SecretStorage / globalState key names
  src/provider.js           The LM provider: message translation, SSE, tools, thinking, image cap
  src/extension.js          activate(): consume handoff, ensure utility model, register provider,
                            Set Up (key from env or a password box) + sign-out commands
  src/test-entry.js         Re-exports internals so tests run against the BUILT bundle
  esbuild.mjs               ESM sources → one CJS file (VS Code loads extensions via require)
  test/provider.test.js     Provider tests, with a stubbed `vscode` module
  *.vsix                    Committed on purpose: it ships inside the npm package
```

**`extension/*.vsix` is committed and listed in `package.json#files`.** That's what lets `npx` install
the provider with no marketplace account. Rebuild it whenever `extension/` changes (§8).

### 6.2 Code style

Plain ESM JavaScript. **No TypeScript, no framework, no test runner beyond `node:test`.** Node ≥ 18 (for
global `fetch`). The only runtime dependency is `@clack/prompts` (and it's bundled into `dist/cli.js`,
so the published package has zero runtime deps).

Stdlib first, further than people expect: `node:util`'s `parseArgs` replaces commander; global `fetch`
replaces axios; `node:test` replaces jest.

Comments explain **why**, never what: a comment earns its place by recording a constraint the code
can't show:

```js
/**
 * Windows needs a shell to run .cmd shims; quote every arg that has whitespace, not just the binary:
 * the npx vsix path (C:\Users\<user>\...) would otherwise split into two tokens under a shell.
 *
 * stdin is 'ignore', never inherited: a prompt library may have put the shared stdin into raw/flowing
 * mode, and a synchronous child that inherits it blocks forever. The timeout backstops a wedged CLI.
 */
function run(bin, args, timeout = 12_000) { … }
```

Every destructive file write follows the same shape: **read → back up → write.** Never clobber.

### 6.3 Commands

```bash
npm test                      # CLI tests
npm run build:extension       # rebuild + repackage the bundled .vsix  ← after ANY extension/ change
cd extension && npm test      # provider tests, run against the built bundle
cd extension && npm run build # bundle only, no .vsix

node bin/cli.js --help
node bin/cli.js --health      # API check only; exits non-zero when down
TENSORFACTORY_API_KEY=… node bin/cli.js --yes   # fully non-interactive
```

**Sandbox any test run that writes config**, or it installs into your real VS Code:

```bash
SB=$(mktemp -d); HOME="$SB" TENSORFACTORY_API_KEY=… node bin/cli.js --yes
```

`HOME` sandboxing also redirects the `code` CLI's extension dir, so installs land in the sandbox: your
real editor is untouched.

### 6.4 Testing strategy

`node:test` + `node:assert/strict`. No jest, no mock framework, no fixtures.

| Layer | Where | How |
|---|---|---|
| CLI logic | `test/*.test.js` | Stub `fetch`; write into `mkdtemp()` dirs; never touch `$HOME`. Spawn tests run the CLI against a local stub of `/v1/models` with a hard kill, so a hang fails instead of stalling CI; they blank `TENSORFACTORY_*` so a real key never reaches a test. |
| Provider | `extension/test/provider.test.js` | `Module._load` swaps in a **stub `vscode`**, then `require()`s the **built bundle** (`dist/test-entry.cjs`): so tests exercise the code VS Code actually loads, not the sources |
| Live API | manual `curl` with your own key | Anything asserting §4. **Re-run before trusting it.** Never from tests. |
| In-editor | a human | Nothing else can prove VS Code drives the provider correctly |

The provider stub must define the real part classes (`LanguageModelTextPart`, `…ToolCallPart`,
`…ToolResultPart`, `…DataPart`) because `provider.js` dispatches on `instanceof`.

---

## 7. Release & publishing

A release is a version bump in a pull request: the root `package.json` for the VS Code setup,
`packages/npm/package.json` for the npm CLI, `packages/python/pyproject.toml` (and `_version.py`) for PyPI. Once a
maintainer merges it, CI publishes the new version. Contributors never publish.

> The VS Code setup ships on the **root** version. Bumping only `extension/package.json` ships nothing:
> see the recipe in §8.

**What CI checks on a pull request.** The npm package's tests on Linux (Node 18, 20, 22) and Windows (Node 22), the
Python package's tests on Python 3.9 (Linux and Windows), then `scripts/build-packages.sh` builds both on each platform.
`test/install/windows.ps1` checks the source installer in Windows PowerShell 5.1 and PowerShell 7 with disposable
profiles and a loopback API. A separate 5.1 step runs `test/install/windows.ps1 -Packed` to check only the local
npm tarball and wheel, including both aliases and npx. These checks cover configuration and recovery,
not live third-party clients. Both CLI packages ship their source (`bin/`, `lib/`, `install.sh`, `install.ps1`,
`windows/*.ps1`, the Python modules): §7.1 covers the root package only.

**What CI runs is pinned and scanned.** Every action is pinned by its full commit SHA, with the version as a comment.
Dependabot (`.github/dependabot.yml`, weekly) proposes new pins, and updates for npm (the root, `extension/`,
`packages/npm`) and pip (`litellm/`, `packages/python`). `codeql.yml` scans the workflows, the JavaScript and
TypeScript, and the Python on each pull request, each push to `main` and weekly. Keep GitHub's CodeQL default setup
off: while it is on, GitHub refuses `codeql.yml`'s results.

### 7.1 No-source publish policy

**No source code is ever published.** Both artifacts ship minified bundles only:

| Artifact | Contents |
|---|---|
| npm tarball | `package.json`, `README.md`, `LICENSE`, `dist/cli.js` (minified, deps bundled, **zero runtime deps**), and the `.vsix` |
| `.vsix` | manifest, `package.json`, readme, license, `dist/extension.js` (minified) |

No `src/`, no `bin/`, no sourcemaps, in either. **CI enforces this on both**: it greps each artifact
for source paths and sourcemaps, asserts the bundles are actually minified, and opens the *committed*
`.vsix` bytes to confirm they aren't stale vs a fresh build. One careless edit to `.vscodeignore` or
`package.json#files` would otherwise republish the source with nobody noticing.

Sourcemaps are off in both esbuild configs *for this reason*: a `.map` puts the source back,
minification or not. Don't turn them on for a published build.

> Minification is not a security control. It raises the cost of reading the code; it hides nothing from
> someone determined. Never put a secret in the bundle and assume minification protects it.

**One README.** A single committed `README.md` ships to GitHub, npm, and the marketplace `.vsix`. The
banner uses an absolute `raw.githubusercontent` URL so it renders on all three (repo is public). It is the pixel
wordmark in a `<picture>`: `assets/banner-dark.png` (white) for dark mode, `assets/banner.png` (ink) as the `<img>`
that npm and the marketplace show on their white pages. Both are 800 px wide, shown at 400. Keep the `banner.png`
path: READMEs already published to npm point at it, so replacing the file updates those pages without a release. The
extension `package` script and the CI `.vsix` step copy it into `extension/` before packaging; nothing
is swapped. No marketplace account is needed: the `.vsix` rides inside the npm tarball.

### 7.2 Gotchas for contributors

- **Committing a new `.vsix`?** `git rm` the old versioned file in the same commit: a glob `git add`
  won't stage the deletion, and CI fails if two `.vsix` files are present.
- **`astral-sh/setup-uv` has no major tags since v8.** Its version comment is the full version (`# v10.4.2`). `@v10`
  does not exist.
- **The installer's releases** (`v*` tags) carry `install.sh` as it is at that tag and its `SHA256SUMS`
  (`installer.yml`). The latest release, and so `releases/latest/download/install.sh`, is always an installer release.

---

## 8. Change recipes

**Append-only**: each recipe lists the files to touch and how to verify. Add recipes; don't delete
them.

**Change the API base URL**: `src/api.js` → `DEFAULT_BASE_URL`. Existing installs keep their
`globalState` copy (`tensorfactory.baseUrl`) until setup re-runs.
Verify: `node bin/cli.js --health --base-url https://new-host/v1`.

**A model is added or removed**: nothing to change. The picker and the default come from
`GET /v1/models` (§4.3). If the list's shape changes, change `src/models.js` and `install.sh` (once it
has merged) together so the installers keep picking the same default.

**Change the extension (provider, activation, manifest)**:
1. Edit `extension/src/**`.
2. Bump `extension/package.json` version: VS Code won't reinstall the same version.
3. **Also bump the root `package.json` version**: the publish gate keys off root; an extension-only
   bump ships nothing to npm and your work never reaches users.
4. `npm run build:extension` → new `.vsix`; `git rm` the old one, `git add` the new one.
5. `cd extension && npm test`.
Verify for real: `code --install-extension extension/*.vsix --force`, **fully quit and reopen** VS
Code, send a Chat message.

**Change anything that writes a VS Code setting** (`chat.defaultModel`, `chat.agentHost.*`,
`chat.byokUtilityModelDefault`): unit tests **cannot** catch the bugs here. They pass against a
stubbed `inspect()` while the real thing is broken by ordering or by settings that were already on
the machine. Run the clean-slate test, which is a new user's exact path:

```bash
# 1. wipe every setting we manage from ~/Library/Application Support/Code/User/settings.json
#    (back it up first: it's JSONC: comments and trailing commas, so don't JSON.parse it)
# 2. code --uninstall-extension tensorfactory.tensorfactory-vscode
# 3. rm -f ~/.tensorfactory/vscode-handoff.json
npm run build && TENSORFACTORY_API_KEY=… node dist/cli.js --yes
# 4. fully quit and reopen VS Code, click "Reload Window" when offered
# 5. check: handoff gone; all four settings present; agenthost.log exists; model in the agent window
```

Two traps this catches and nothing else does: settings that only *look* set because they were already
on your machine, and settings written too late in startup to take effect (§5.5). Verifying on the
machine you developed on is how the agent window shipped broken twice.

**Add a model capability (embeddings, autocomplete, …)**: `src/models.js` → `toChatInformation()`
returns `capabilities`. **Only claim what the model list says**: a false claim fails at message time,
in the user's face, not at setup.

**Add a new setup target**: `bin/cli.js` add to the flow; add a `src/<target>-config.js` owning only
that target's file (back up before writing); guard with a `wants<Target>` flag; one test per target.

**Publish a release**: bump root `version`, merge to `main`. CI does the rest (§7).

---

## 9. Boundaries & assumptions

### Always

- Check the key against `GET /v1/models` before installing or writing anything.
- Back up any file before overwriting it, and **merge** rather than replace files shared with other
  tools (`argv.json`, `chatLanguageModels.json`).
- Take model ids, context and capabilities from `GET /v1/models`; never pin a model list.
- Verify an API claim with `curl` before encoding it. Every fact in §4 is re-runnable.
- Sandbox `HOME` when testing anything that writes config.
- Bump `extension/package.json` **and** root `package.json` when the extension changes.

### Ask first

- Publishing to npm, or installing/uninstalling extensions in the user's real editor.
- Adding a runtime dependency. There is currently exactly one, and it's bundled away.

### Never

- Print or log the API key, or pass it on a command line (it shows in `ps`). It comes from
  `TENSORFACTORY_API_KEY` or a hidden prompt.
- Call the production API with a real key from a test. Tests stub the API.
- Write VS Code's encrypted secret store directly (Keychain-derived AES over `state.vscdb`). Works
  until the next VS Code update, needs VS Code closed, unsupported: the 3am pager.
- Claim a model capability that the model list doesn't.
- Put the API key anywhere permanent in plaintext. The handoff file is deleted on read; that's the only
  plaintext copy that should ever exist.
- Commit a real API key.

### Assumptions (correct these rather than silently inherit them)

1. ~~Forks are equivalent to VS Code.~~ **Wrong, measured.** Cursor's base is VS Code
   **1.105.1**: `registerLanguageModelChatProvider` exists, but `chat.defaultModel`,
   `chat.byokUtilityModelDefault`, `chat.agentHost.*` and `LanguageModelThinkingPart` are all absent,
   and VS Code's model picker (`chatModelPinned`, `chatModelRecentlyUsed`) is gone; Cursor ships its
   own chat. So the agent window, the default model and the thinking view **cannot** work there; our
   guards skip them rather than erroring. Whether the model reaches Cursor's own chat UI is
   **untested**: it needs a key in Cursor's SecretStorage and a human looking at the picker. See the
   support matrix in the README. Windsurf/VSCodium untested.
1. Users are on VS Code. Forks (Cursor, Windsurf, VSCodium, Insiders) are detected and the VSIX
   installs into them, but the provider is only verified on VS Code proper.
2. TensorFactory stays OpenAI-compatible, and `GET /v1/models` keeps the shape in §4.3.
3. Users have Node ≥ 18 for `npx`.

---

## Appendix A: Open items

**Append-only.** Add items; mark resolved rather than deleting, so the history stays.

2. **(Resolved 0.2.0)** Pinned model id. The provider now reads `GET /v1/models` (§4.3) and keeps the
   last list that loaded for when the API can't be reached.
3. **The CLI doesn't check the VS Code *version*.** `detectEditors` only checks that `code --version`
   exits 0. On too-old VS Code the install fails downstream with vsce's raw "not compatible" error
   rather than a friendly "need ≥ 1.104". `code --version` prints the semver on line 1: a small
   parse-and-compare. Note the two tiers: 1.104 to install, 1.128 for the agent-mode utility fix.
4. **A fully rendered answer end-to-end hasn't been eyeballed by a human** past the thinking block. Low
   risk, not zero.
5. **Proposed-API fragility.** If `languageModelThinkingPart` changes, thinking silently disappears. The
   guard prevents breakage, not disappearance.
7. **(Resolved 0.1.4+)** Published to npm via OIDC trusted publishing with provenance; `npx` works.
8. **(Historical, moot)** Continue's built-in web search returned 401 from *Continue's* own free-trial
   proxy: never touched our API, no config of ours could fix it. Moot since the Continue path was
   removed.
9. **Not yet checked against TensorFactory (0.2.0):** which field each model streams its thinking in
   (`delta.reasoning` is what the provider reads, §4.4); whether 4 images per request is the right cap
   (§4.5); the whole flow in a real VS Code with a real key, including the clean-slate test (§8).
10. **Resolved in 0.2.0: upgraded installs kept a stale `chat.defaultModel`.** Releases up to 0.1.8
    wrote an old model id there. `ensureDefaultModel` now replaces that id, and only that
    id, when TensorFactory doesn't serve it (§5.5).
11. **Feedback goes out through the user's browser or mail app** (§4.8): the API has no feedback route. A
    `POST /v1/feedback` route in the API would let `tf feedback` send it straight away.

---

## Appendix B: Bug ledger

**Append-only. Do not reintroduce these.** Each cost real debugging time and is now covered by a test
or a comment.

| Bug | Root cause | Fix |
|---|---|---|
| CLI hung forever after the health check | `spawnSync` probing `code --version` **inherited a stdin that `@clack/prompts`' spinner put into raw mode**. Only reproduced with *both* present, so isolated tests each passed and lied. | `stdio:['ignore','pipe','pipe']` + timeout in `src/editor.js#run` |
| `--yes` blocked on the editor prompt | With 2+ editors installed it asked which one, even fully flagged → hangs in any non-TTY. | `--yes` takes `editors[0]` |
| `--yes` blocked on the **email** prompt | Only the editor prompt was guarded; `text()` never resolves on a non-TTY. | guard email on `values.yes \|\| !stdin.isTTY` |
| Windows install broke on a spaced username | `run()` quoted the binary but not the args, so the npx vsix path split into two tokens under a shell. | quote every whitespace arg |
| Chat `401` after "pasting" the key | The key was only put on the clipboard; a later run clobbered it, so the paste inserted nothing and VS Code stored an empty key. Copilot's error hid the API's real `missing bearer token`. | Never rely on invisible state. (Moot now: no paste at all.) |
| Model showed no thinking | `delta.reasoning` was dropped; only `delta.content` forwarded. | Emit `LanguageModelThinkingPart` (§5.4) |
| Image in a tool result dumped a byte blob | A `LanguageModelDataPart` hit the `JSON.stringify` fallback. | short `[tool returned an image]` placeholder |
| `register()` threw a raw `TypeError` on a `null` 2xx body | `null.api_key`. | guard the whole body |
| Bad flag dumped a raw Node stack trace | `parseArgs` ran outside `main().catch`. | wrap it; print the help |
| Published extension 404'd every chat | Sent the `qwen-coder` alias after the API stopped serving it. | pin the served id, release; since 0.2.0 the id comes from the model list (§4.3) |
| CI passed a stale/duplicate `.vsix` | `git add *.vsix` staged the new file but not the old one's deletion; the check globbed two files. | assert exactly one `.vsix`; `git rm` the old |
| `npm test` failed on a fresh clone | Root `node --test` recursed into `extension/`, whose tests need `dist/`. | scope the glob: `node --test test/*.test.js` |
| `node --test test/` crashed | Node tried to `require()` the directory. | use `test/*.test.js` |
| Cancelling setup after sign-in left the new key active | Cleanup deleted the temp folder before the revoke request. | Revoke first; point to the API keys page if that fails. |
| `doctor` lost original settings after a file disappeared | Repair deleted the backup and started with an empty file. | Restore the original first, or stop if its backup is missing. |
| Uninstall reset a changed default; `remove` could erase the reported backup and claim success despite broken markers | Undo assumed it still owned every default and deleted state on a partial undo. | Respect switched defaults, prepare edits before applying them, refuse damaged blocks and keep originals outside the removal tree. |
| A bad model list showed as up; an interrupted speed test reported three runs for $0 | Only the list container and first delta were checked. | Validate each id and require completed streams and usage before reporting timing or cost. |
| `tf` offered Kilo Code on a Mac without it | Setup made `~/.config/kilo` for its file; uninstall put the file back but left the folder, and `found` took any existing config folder as the tool. A later `--yes` or guided setup then set up Kilo again. | setup notes the folders it makes and uninstall removes them (`note_new_folders`, `remove_made_folders`); a folder counts only with a file setup didn't write (`holds_tool_files`) |

---

## Appendix C: Release & model history

**Append-only.** One line per notable release, newest last.

| When | What | Why |
|---|---|---|
| 0.1.0 | First npx CLI + provider extension, built-in Chat path | replace the manual 6-step guide |
| 0.1.3 | Repo public, single README, provenance on | drop the two-README split |
| 0.1.4 | First OIDC-published release | kill the standing npm token |
| 0.1.5 | Review follow-ups (Windows quoting, `--yes` hang, null-body, etc.) | bugs found in a full review |
| 0.1.6 | Pinned the served model id; **`qwen-coder` alias removed** | published extension was 404ing every chat |
| 0.1.7 | Auto-set `chat.byokUtilityModelDefault: mainAgent` on activation | agent mode errored out of the box for every BYOK tester |
| 0.1.8 | Fire `onDidChange` on activation; set `chat.defaultModel`; ask before turning on the agent window (extension 0.3.8) | Agent Sessions only offered "Auto": our model was never resolved into VS Code's cache: testers then had to hunt for it in the picker, and the agent window needs two experimental settings nobody had |
| 0.2.0 | Moved to TensorFactory: the user's own key (`TENSORFACTORY_API_KEY` or a prompt) instead of register + invite; models from `GET /v1/models` with the default from `most_run`; `--base-url` replaces `--gateway`, `--email` and `--invite` are gone (extension 0.4.0) | the product moved to TensorFactory |
| 0.3.0 | Renamed to `@tensorfactory/vscode`, extension `tensorfactory.tensorfactory-vscode`, vendor and commands `tensorfactory`; the CLI removes the old extension and migrates `argv.json`; chat models found in a `data`-only list (extension 0.5.0); 0.2.0 was never published | the product is TensorFactory |
| 0.3.2 | API base URL `https://api.tensorfactory.ai/v1`; the default model holds 64K context and is available, with a non-boolean `capabilities.tools` read as tools (rebuilt extension 0.5.0); the README drops the beta labels. 0.3.1 was skipped: `v0.3.1` is the installer release tag | out of beta; the changes since 0.3.0 were unreleased |
