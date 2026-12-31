<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner-dark.png">
    <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner.png" alt="TensorFactory" width="400">
  </picture>
</p>

<p align="center"><strong>TensorFactory in your terminal.</strong><br>
Set up open models in your coding tools with one command. Run them in a sandbox with another.</p>

<p align="center">
  <a href="https://www.npmjs.com/package/tensorfactory"><img alt="npm" src="https://img.shields.io/npm/v/tensorfactory"></a>
  <a href="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-blue">
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/demo.gif" alt="The setup command finds the coding tools on a computer, signs in, sets each one up, then shows their status" width="820">
</p>

```sh
npx tensorfactory
```

It finds the coding tools on your computer, signs you in with your browser, and sets each one up with a
[TensorFactory](https://tensorfactory.ai) model. Every file it changes is backed up first.

## Install

| How | Command |
|---|---|
| Run it once | `npx tensorfactory` |
| Keep it | `npm install -g tensorfactory` gives you `tensorfactory` and the short name `tf` |

Check it with `tf --version` after a global install, or with `npx tensorfactory --version` without one.

### Windows

Windows setup requires version 0.4.0 or later. In PowerShell, choose either the one-time command or the global install:

```powershell
npx.cmd tensorfactory setup opencode

npm.cmd install -g tensorfactory
tf.cmd status
tensorfactory.cmd uninstall opencode
```

Setup uses Windows PowerShell 5.1. It works on a PC that blocks scripts, unless a Group Policy setting does. Install the
coding tools separately. See [Windows setup](https://github.com/deepvariance/tensorfactory-integrations/blob/main/docs/install.md#windows)
for the source command, key access and tool-specific steps.

### macOS and Linux

Without Node, the same setup runs from a shell script:

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh
```

That script sets up your coding tools only. It does not install `tf` or the sandbox commands.

The examples below use `tf`. Without a global install, use `npx tensorfactory` in its place.

## Set up your coding tools

```sh
tf                      # opens the menu: set up, sandboxes, model status, speed test, check, take out, remove, feedback, updates
tf setup                # asks which tools to set up
tf setup opencode aider # sets up the tools you name
tf status               # shows where TensorFactory is set up
tf doctor               # checks every setup, makes one test call and offers to repair it
tf uninstall opencode   # takes TensorFactory out of that tool, or out of every tool when you name none
tf remove               # also deletes the saved key and setup records
```

In every model list you can type part of a name to narrow it down.

## Give your assistant our tools

```sh
npx tensorfactory mcp              # asks which assistants to connect
npx tensorfactory mcp claude-code  # connects the one you name: claude-code, codex, cursor or vscode
npx tensorfactory mcp --uninstall  # takes them out again
```

This connects Claude Code, Codex CLI, Cursor or VS Code to the TensorFactory MCP server. Your assistant keeps its own model.
It can run code in a sandbox, and ask our models for an answer, an image or a photo edit.

## Check the service and time a model

```sh
tf models               # is the API up, and each model's price, context and recent record
tf speedtest            # times 3 short replies: first token and tokens per second, and what they cost
tf feedback             # prepares a draft for you to send
tf update               # looks for a new version and installs it
```

`tf models` needs no key. `tf speedtest --model <id>` skips the list, so it works in scripts.

Works with OpenCode, Cline, Kilo Code, Zed, Goose, Aider, Pi, Open Interpreter, Codex CLI, Qwen Code, Crush, oh-my-pi,
Hermes Agent, OpenClaw, Factory Droid and Claude Code. Ten of them have a recorded test run, listed in the
[guides](https://github.com/deepvariance/tensorfactory-integrations/blob/main/GUIDES.md). Add `--model <id>` to start
with a model you choose. `tf setup --yes` sets up every tool it finds without asking.

## Sandboxes

A sandbox is a microVM with its own kernel and OpenCode inside, kept apart from other customers' sandboxes and set up to
use the chat models in TensorFactory's API. By default it reaches only that API and the hosts you allow: for now GitHub,
PyPI and npm. We never put your API key in it. You pay for the time it runs, and a stopped sandbox is not charged.

Sandboxes are for professional use only. Before your first one, accept
[section 9 of the Terms](https://tensorfactory.ai/terms#abliterated-models) in the console.

```sh
tf sandbox run                       # a new sandbox with OpenCode open in it. Leaving it stops the sandbox
tf sandbox run job.py --fast         # uploads job.py, runs it in a new sandbox, then deletes it
tf sandbox run --bg opencode         # starts OpenCode in the background and prints the sandbox's name
tf sandbox attach sleepy-otter       # goes into it. Ctrl-B, then D, leaves it running
tf sandbox ssh sleepy-otter          # another terminal in the same sandbox
tf sandbox cp sleepy-otter:results   # copies that file or folder from /workspace to where you are
tf sandbox stop sleepy-otter         # attach, ssh or resume starts it again
tf sandbox rm sleepy-otter
```

`tf sandbox cp` needs the program `tar` on your computer. macOS, Linux and Windows 10 or newer have it. It starts a stopped
sandbox for the copy, which costs what the sandbox costs, and stops it again.

A sandbox gets a random name like `sleepy-otter` unless you give one with `--name`. Every command takes the name or the id.

| Command | What it does |
|---|---|
| `run [options]` | Makes a sandbox and opens OpenCode in your terminal, or what `--open` names: `omp`, `pi` or `shell`. When you leave it, the sandbox stops. `--rm` deletes it instead. Your own defaults are at https://tensorfactory.ai/settings/sandbox-configuration |
| `run [options] <file or program> [args]...` | Runs a program in a new sandbox, or a local file it uploads to `/workspace` first (up to 50 MB). The sandbox is deleted when the program ends by itself, also when it fails. After Ctrl-C or a lost connection, or when the program is killed, and with `--keep`, it is stopped instead. You get the program's output and exit code, and it reads your stdin when that is not a terminal |
| `run --bg [options] <file or program> [args]...` | Starts the program in the background, prints the sandbox's name and leaves it running |
| `run --in <name> ...` | The same in a sandbox you have. Without a program it opens OpenCode there again. A sandbox that was running already is left running |
| `attach <name>` | Goes into the program `run --bg` started. Ctrl-B, then D, leaves it running, and so does Ctrl-Z in a coding agent |
| `ssh <name> [-- <program> [args]...]` | Opens a new terminal in the sandbox, `bash -l` unless you name a program |
| `exec <name> [--cwd <path>] [--timeout <s>] -- <command>` | Runs one command and exits with its exit code |
| `create [options]` | Makes a sandbox and opens it, as `run` does. In a script, or with `--open none` or `--json`, it only prints it |
| `list`, `get <name>` | Your sandboxes, running ones first, or one of them |
| `stop <name>`, `resume <name>`, `rm <name>` | Stops it, starts it again, deletes it. A stopped sandbox keeps its files until it is deleted, which can be 7 days after it was made |
| `settings` | What a new sandbox gets without options, and its price per hour |

The options for a new sandbox are `--name <name>`, `--size s`, `m` or `l`, `--allow <host>` (repeat it for more),
`--idle <seconds>`, `--tools trivy,gitleaks` for security tools and `--model <id>` for OpenCode's first model. They go
before the program: what comes after its name is the program's own.

A local file runs with `python3` (`.py`), `node` (`.js`, `.mjs`, `.cjs`) or `bash` (`.sh`), or is made executable and
run. Name the interpreter yourself to choose another: `tf sandbox run python job.py`. To give OpenCode one task and keep
what it makes: `tf sandbox run --keep opencode run "<task>"`.

A sandbox stops by itself when nothing goes on in it for `--idle` seconds: 300, or 3600 with `--bg`. A program in the
background does not keep it awake. It pauses when the sandbox stops and goes on when you attach again.

Every command but `run`, `attach` and `ssh` takes `--json` and prints the API's own answer. Sizes, prices and limits are in the
[sandbox guide](https://tensorfactory.ai/docs/guides/sandboxes/).

## Your API key

`tf login` opens your browser, shows a code, and saves a new key once you approve it in the console. The key is kept in
`~/.config/tensorfactory/api_key`, readable only by you, and listed on the
[API keys page](https://tensorfactory.ai/settings/keys), where you can revoke it. The CLI never prints it. The
[sign-in guide](https://tensorfactory.ai/docs/guides/cli-login/) walks through it.

In scripts and CI, set `TENSORFACTORY_API_KEY` instead and add `--yes` to setup commands.

## Good to know

- Needs Node 18.3 or later. On macOS and Linux, setup also needs a POSIX shell, `curl` and `jq`.
- The sandbox commands and `--version` need only Node. They are tested on Windows in CI.
- `tf` is also a common alias for Terraform. If yours is taken, `tensorfactory` is the same command.
- It sends no usage data. It talks to TensorFactory's API and, when you say yes, a tool's own installer.

## Links

[Sandbox guide](https://tensorfactory.ai/docs/guides/sandboxes/) ·
[Sign-in guide](https://tensorfactory.ai/docs/guides/cli-login/) ·
[Changelog](https://github.com/deepvariance/tensorfactory-integrations/blob/main/packages/npm/CHANGELOG.md) ·
[Source](https://github.com/deepvariance/tensorfactory-integrations) ·
[Report a bug](https://github.com/deepvariance/tensorfactory-integrations/issues) ·
[Report a security issue](https://github.com/deepvariance/tensorfactory-integrations/blob/main/SECURITY.md) · MIT
