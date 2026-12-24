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
npx.cmd tensorfactory opencode

npm.cmd install -g tensorfactory
tf.cmd status
tensorfactory.cmd opencode --uninstall
```

Setup uses Windows PowerShell 5.1. Your Windows settings must allow local scripts. If your policy blocks them,
ask your administrator. Install the coding tools separately. See [Windows setup](https://github.com/deepvariance/tensorfactory-integrations/blob/main/docs/install.md#windows)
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
tf                      # opens the menu: set up, model status, speed test, check, take out, remove, feedback, updates
tf setup                # asks which tools to set up
tf opencode aider       # sets up the tools you name
tf status               # shows where TensorFactory is set up
tf doctor               # checks every setup, makes one test call and offers to repair it
tf uninstall            # takes TensorFactory out of your tools
tf remove               # also deletes the saved key and setup records
```

In every model list you can type part of a name to narrow it down.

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
with a model you choose, or `--yes` to set up every tool it finds without asking.

## Sandboxes

A sandbox is a microVM with its own kernel and OpenCode inside, kept apart from other customers' sandboxes and set up to
use the chat models in TensorFactory's API. By default it reaches only that API and the hosts you allow: for now GitHub,
PyPI and npm. We never put your API key in it. You pay for the time it runs, and a stopped sandbox is not charged.

Sandboxes are for professional use only. Before your first one, accept
[section 9 of the Terms](https://tensorfactory.ai/terms#abliterated-models) in the console.

```sh
tf sandbox create --size m --allow pypi.org        # in a terminal: opens OpenCode in it
tf sandbox create -- job.py                         # runs job.py in a new sandbox, then stops it
tf sandbox ssh sbx_...                              # a live terminal in it, bash -l by default
tf sandbox run sbx_... job.py --fast                # uploads job.py, runs it with python3
tf sandbox exec sbx_... -- uname -a                 # exits with the command's exit code
tf sandbox stop sbx_...                             # start it again with: tf sandbox resume sbx_...
tf sandbox rm sbx_...
```

| Command | What it does |
|---|---|
| `create [--size <size>] [--model <id>] [--name <name>] [--allow <host>]... [--idle <seconds>] [--tools <a,b>] [--open <what>] [-- <file or program> [args]...]` | Starts a sandbox. Sizes are `s`, `m` and `l`, and later `xl`. `--tools trivy,gitleaks` installs security tools as it starts. In a terminal it then opens OpenCode, or what `--open` names: `omp`, `pi`, `shell` or `none`. With a file or program after `--` it runs that, then stops the sandbox. Without a terminal it prints the sandbox |
| `list`, `get <id>` | Your sandboxes, running ones first, or one of them |
| `ssh <id> [-- <program> [args]...]` | Opens a live terminal in the sandbox, `bash -l` unless you name a program. Resumes a stopped sandbox first |
| `run <id> <file or program> [args]...` | Runs a program in the sandbox, or a local file it uploads to `/workspace` first (up to 50 MB). You get its output and exit code, and it reads your stdin when that is not a terminal |
| `exec <id> [--cwd <path>] [--timeout <s>] -- <command>` | Runs a command and exits with its exit code |
| `stop <id>`, `resume <id>`, `rm <id>` | Stops it, starts it again, deletes it |

A local file runs with `python3` (`.py`), `node` (`.js`, `.mjs`, `.cjs`) or `bash` (`.sh`), or is made executable and
run. Name the interpreter yourself to choose another: `tf sandbox run sbx_... python job.py`. To talk to OpenCode:
`tf sandbox ssh sbx_... -- opencode`.

Every command but `ssh` and `run` takes `--json` and prints the API's own answer. Sizes, prices and limits are in the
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
