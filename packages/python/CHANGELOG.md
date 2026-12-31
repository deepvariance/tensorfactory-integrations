# Changelog

All notable changes to the PyPI package `tensorfactory` (the Python client, and the commands `tensorfactory` and `tf`).

## 0.9.0 (2026-12-31)

- New: `tf sandbox cp sleepy-otter:results` copies a file or folder out of a sandbox to your computer. It never writes over
  something you have. A stopped sandbox is started for the copy and stopped again.
- New: `generate()` tries again for up to a minute when the start of a run fails on the way, always under one key, so it
  never pays twice. Without any answer it gives up after 4 minutes. The error has the key in `idempotency_key`. Give it to
  `generate()` when you call it again for the same image.
- Fixed: two setups at the same time could leave a tool that `tf uninstall` couldn't undo. The second one waits now.
- Fixed: in a paste with more lines after `tf login`, the next line answered its question and replaced your key.
- Changed: on macOS and Linux, `TENSORFACTORY_BASE_URL` takes plain `http` only for this computer, as on Windows.
- Fixed: `tf mcp codex` stopped when Codex has a server of yours with a name like `"tensorfactory.x"`.
- Changed: when you connect Codex a second time, the message says what stays and what is only in the copy.

## 0.8.0 (2026-12-30)

- New: `tf mcp` connects Claude Code, Codex CLI, Cursor or VS Code to the TensorFactory MCP server, so your assistant can
  use our tools. `tf mcp --uninstall` takes it out again.
- Fixed: `tf uninstall codex`, `tf remove` and a second `tf setup codex` also work when Codex has removed the setting or
  table right after one of our blocks, unless your file has a text or list of several lines. The same for Open Interpreter.
- Fixed: `tf uninstall codex` left a Codex that didn't start when your file had a table under ours further down, such as
  `[model_providers.tensorfactory.http_headers]`. It comes out with ours now, and a copy of the file is kept.
- Fixed: on macOS and Linux, Codex didn't start after `tf setup codex` when its config file began with a byte order mark,
  as some Windows editors save it.

## 0.7.2 (2026-12-30)

- Fixed: `tf uninstall codex`, `tf remove` and a second `tf setup codex` stopped with "block isn't intact" once Codex had
  saved something of its own, such as a folder you trust. The same for Open Interpreter. Now our settings come out and
  yours stay, with a copy of the file from before. It still stops when Codex has removed the setting or table right after
  one of our blocks, or saved a text or list of several lines inside one. Nothing is changed then.
- Fixed: `generate()` and `video()` stopped at the first failed answer while they waited, and the finished file was lost
  although it was charged. They now ask again for up to 20 minutes after a lost connection or a 429, and for 2 minutes
  when the API answers only 5xx.
- Fixed: a download that broke off could be saved as if it were complete. It is now fetched again, or raises an error and
  leaves no file.
- New: an error that comes after a run has started has the run's id in `id` and in its message.
- Fixed: on a Windows PC that blocks scripts, as new ones do, every command except `sandbox` stopped with "running scripts
  is disabled on this system".

## 0.7.1 (2026-12-27)

- Fixed: on Windows, "My sandboxes" in the menu could take 20 seconds or more to open.

## 0.7.0 (2026-12-27)

- Security: `tf update` could run a file named `pip.py` or `tensorfactory.py` from the folder you were in. That file ran as
  you, so it could do anything you can, such as read your saved API key. If you ran `tf update` in a folder you don't trust,
  revoke your key at https://tensorfactory.ai/settings/keys. This affects versions 0.4.1 to 0.6.0 from PyPI on macOS and
  Linux, installed with pip, uv or pipx. Copies from npm, the curl installer and Windows are not affected. Your old version
  still runs this update, so start it from your home folder: `cd ~ && tf update`.
- New: the menu that opens with `tf` has your sandboxes. "Start a sandbox" says the price per hour and asks first. "My
  sandboxes" opens, stops or deletes one.
- New: `tf sandbox settings` shows what a new sandbox gets without options, and its price per hour.
- Changed: set up tools with `tf setup <tool>` and undo it with `tf uninstall <tool>`. `tf <tool>` still works.
- Changed: a word that is no command says so and names the closest one. `tf auth` points to `tf login`.
- Changed: sandbox messages put each command on a line of its own, so you can copy it.

## 0.6.0 (2026-12-25)

- New: your own defaults for sandboxes, at https://tensorfactory.ai/settings/sandbox-defaults. You choose what `tf sandbox run`
  opens, the size and idle time of a new sandbox, and whether it is stopped or deleted when you leave it. An option you
  type counts for that one run.
- New: `tf sandbox run --rm` deletes the new sandbox and its files when you leave it. `--keep` stops it. A lost connection
  never deletes a sandbox.

## 0.5.2 (2026-12-25)

- Changed: when you leave OpenCode, or what `--open` opened, `tf sandbox run` and `create` stop the sandbox. Its files
  stay, and it is not charged while stopped. Before, it ran until it was idle. `tf sandbox run --in <name>` opens it again.
- Stopping a sandbox at the end of `tf sandbox run` gives your prompt back in about 3 seconds. The stop itself can
  take a minute.
- Ctrl-Z no longer freezes OpenCode, omp or pi in a sandbox. After `tf sandbox attach`, it leaves them running.

## 0.5.1 (2026-12-25)

- Setup writes each model's size for OpenCode and Kilo Code. Before, OpenCode took every model for 200,000 tokens, so a
  long chat could fail on a smaller model and was shortened far too early on a 1M one. To get it, run `tf opencode` or
  `tf kilo` again.

## 0.5.0 (2026-12-25)

- `tf sandbox run` makes a sandbox and opens OpenCode in your terminal. `--open omp`, `pi` or `shell` opens that instead.
  It shows the sandbox's name, its price and how to stop it first.
- `tf sandbox run job.py` uploads a file from this computer (up to 50 MB) and runs it in a new sandbox. The sandbox is
  deleted when the program ends by itself, also when it fails. After Ctrl-C or a lost connection, or when the program is
  killed, and with `--keep`, it is stopped instead, so its files stay. A `.py` file runs with python3, `.js` with node,
  `.sh` with bash. You get the output and the exit code, and it reads your stdin when that is not a terminal. A program
  works too: `tf sandbox run python3 --version`.
- `tf sandbox run --bg <file or program>` starts it in the background and prints the sandbox's name.
  `tf sandbox attach <name>` goes into it, and Ctrl-B, then D, leaves it running. A program in the background does not
  keep the sandbox awake: it pauses when the sandbox stops and goes on when you attach again.
- `tf sandbox ssh <name>` opens another terminal in a sandbox you have.
- A sandbox gets a random name like `sleepy-otter`, or yours with `--name`. Every command takes the name or the id.
- `tf sandbox create` in a terminal opens OpenCode too. In a script, or with `--open none` or `--json`, it prints the
  sandbox as before.
- Changed: `run` no longer takes an id and a prompt. For a sandbox you have, use `tf sandbox run --in <name> <program>`.
  To give OpenCode a task, use `tf sandbox run --keep opencode run "<task>"`.
- Changed: `tf sandbox list` shows the name first and the id last.
- Setup, its model pickers and `tf models` follow the model list's own order, popular models first. The default model
  is the first one there that calls tools, holds 64,000 tokens and is not a security model.
- On Windows, the commands that open a terminal (`run` without a program, `attach` and `ssh`) need the npm package, for
  example `npx tensorfactory sandbox run`. The other sandbox commands work from Python there.

## 0.4.1 (2026-12-23)

- Set up Claude Code with `tf claude`. Pick any TensorFactory chat model that calls tools with `/model`. `tf claude --uninstall` puts your Claude settings back.
- Setup now adds every chat model that calls tools to each tool with a model list of its own. It asks for a model only for Aider, Cline, Codex CLI and Open Interpreter.
- Run `tf <tool>` again to bring in models added since, or with `--model <id>` to change the model it starts with.
- `tf update`, or "Check for updates" in the menu, looks for a new version and installs it.
- The menu shows the TensorFactory wordmark every time on macOS and Linux, not only before your first setup.
- Sandboxes are open to every account. The README and `tf sandbox --help` say what one can reach: TensorFactory's API and,
  for now, the GitHub, PyPI and npm hosts you allow.

## 0.4.0 (2026-12-20)

- Set up 15 coding tools on Windows with `uvx tensorfactory` in PowerShell. A pip install gives you both `tf.exe` and `tensorfactory.exe`.
- Use `tf.exe doctor` to check or repair your setup. `tf.exe uninstall` restores your previous settings.

## 0.3.0 (2026-12-19)

- `tf` on its own opens a menu: set up, service and model status, speed test, check and repair, take TensorFactory out
  of some tools, remove it completely, or send feedback. Every row is also a command. `tf setup` is the guided setup
  that `tf` used to start.
- `tf remove` asks first, or takes `--yes`. It checks for damaged TensorFactory blocks before removing anything.
  Fix the block it names and retry. It deletes the saved key and setup records. Any original files it reports
  stay in `$XDG_CONFIG_HOME/tensorfactory-backup.*` (by default `~/.config/tensorfactory-backup.*`).
- `tf doctor` restores missing settings files from backup before repair. Uninstall keeps your new default model
  if you switched away from TensorFactory.
- If you cancel setup after approving sign-in in your browser, the CLI tries to revoke the new key.
- `tf models` shows whether the API is up and every model's kind, price, context and, where the API has them, how its
  recent runs went. On a terminal you can type to search and press Enter to see one model. It needs no key.
- `tf speedtest` times 3 streamed replies from a model: how soon the first token comes and the tokens per second,
  and what the test cost. It skips interrupted replies instead of counting them as $0 runs. `--model <id>` skips the list.
- `tf feedback` opens a filled-in GitHub issue or email with your message and the version. You send it.
- You can type to search every model list, in setup too.
- Uninstall also removes the folders setup made. A tool is no longer counted as installed because of an empty folder,
  or a folder with nothing but TensorFactory's own file in it.
- The client's `status()` lists model states and reports `up=False` if the model list is missing or invalid.
  `speedtest(model)` raises `TensorFactoryError` if a reply fails or lacks token counts or a `[DONE]` marker.
  `build_feedback_links(message, kind)` gives a filled-in GitHub issue link and email link.

## 0.2.1 (2026-12-18)

- `tf sandbox create --tools` and `tf.sandboxes.create(tools=[...])` wait for the tools to install: 2 minutes, plus 10
  minutes for each tool. `tf.sandboxes.install_tools` waits the same. Create used to give up after 2 minutes and
  `install_tools` after 10, while the API was still installing.
- When `tf sandbox create` gets no answer in that time, the message says the sandbox may still be starting and to check
  it with `tf sandbox list`.
- A request that gets no answer within the client's timeout raises `TensorFactoryError` with `type` `"timeout"`.

## 0.2.0 (2026-12-16)

- The client calls the rest of the API: `stream` (chat as it is written), `embed`, `generate` (images and music, saved
  to a file once made), `speech`, `transcribe`, `video` (saved to a file once made), `limits`, and
  `tf.sandboxes` (`create`, `list`, `get`, `exec`, `install_tools`, `stop`, `resume`, `delete`). `request` reaches any
  other route.
- Local files go in as a `pathlib.Path` or `bytes`: images for edits, the image a video starts from, audio to
  transcribe.
- `TensorFactoryError` has the API's error `type`, `field` and `retry_after_s`. A failed image or video run raises it
  with the run's error type.
- `pip install tensorfactory` gives the command `tf` as well as `tensorfactory`. `tf --version` prints the version, and
  `tf sandbox` has the npm package's sandbox commands, with the same output and exit codes. They need only Python, so
  they work on Windows.
- Safer requests: the API address must be https (plain http only to this machine), redirects are not followed, so the
  key cannot go to another host, signed file links are fetched without the key, and an error that echoes the key shows
  `[your key]`. A key file that is a link is refused, as `install.sh` does.
- `python -m tensorfactory` runs the command when the scripts folder is not on `PATH`.
- The client waits up to 30 minutes for an answer by default, up from 2. The API holds a call open while a model
  starts, and a call to a model that was not running failed after 2 minutes even when the API answered later.

## 0.1.0 (2026-12-16)

First release on PyPI.

- `uvx tensorfactory` runs `install.sh`, which sets up TensorFactory models in your coding tools.
- `TensorFactory().ask`, `chat` and `models` call the API with no dependencies.
