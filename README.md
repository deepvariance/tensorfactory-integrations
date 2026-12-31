<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner-dark.png">
    <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner.png" alt="TensorFactory" width="400">
  </picture>
</p>

<p align="center"><strong>Use TensorFactory models in your coding tools. One command sets them up.</strong></p>

<p align="center">TensorFactory serves open models such as DeepSeek, Qwen, Kimi and GLM behind an OpenAI-compatible
endpoint. This repo connects that endpoint to the tools you already use.</p>

<p align="center">
  <a href="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/demo.gif" alt="The setup command finds the coding tools on a computer, signs in, sets each one up, then shows their status" width="820">
</p>

**Windows:** In a checkout that includes [install.ps1](install.ps1), open PowerShell at the repo root and run
`.\install.ps1`. Keep the `windows` folder beside it. See [Windows setup](docs/install.md#windows) for package
commands, script permissions and where your key goes.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh
```

With Node: `npx tensorfactory`.

It finds your coding tools, signs you in, and sets each one up with a TensorFactory model. Every file it changes is
backed up first. [All options](docs/install.md)

It edits your tools' config files and saves a key file, so read it before you run it:

```sh
curl -fsSLo install.sh https://tensorfactory.ai/install.sh
less install.sh
sh install.sh
```

The npm package runs the same script. npm shows the commit and the build
[each version came from](https://www.npmjs.com/package/tensorfactory#provenance), and in a project that has the package,
`npm audit signatures` checks both.

## Works with

<table>
  <tr>
    <td align="center" width="120"><a href="agents/opencode/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/opencode.png" alt="" height="36"><br>OpenCode</a></td>
    <td align="center" width="120"><a href="agents/cline/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/cline.png" alt="" height="36"><br>Cline</a></td>
    <td align="center" width="120"><a href="agents/kilo/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/kilo.png" alt="" height="36"><br>Kilo Code</a></td>
    <td align="center" width="120"><a href="agents/goose/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/goose.png" alt="" height="36"><br>Goose</a></td>
    <td align="center" width="120"><a href="agents/aider/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/aider.png" alt="" height="36"><br>Aider</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="agents/pi/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/pi.png" alt="" height="36"><br>Pi</a></td>
    <td align="center" width="120"><a href="agents/qwen/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/qwen.png" alt="" height="36"><br>Qwen Code</a></td>
    <td align="center" width="120"><a href="agents/crush/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/crush.png" alt="" height="36"><br>Crush</a></td>
    <td align="center" width="120"><a href="agents/interpreter/">Open Interpreter</a></td>
    <td align="center" width="120"><a href="docs/vscode.md"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/vscode.png" alt="" height="36"><br>VS Code</a></td>
  </tr>
</table>

Each coding agent above has a recorded test run ([what that covers](GUIDES.md#what-verified-means)); for Cline and
Kilo Code the record does not say whether the extension or the CLI ran. VS Code has its own setup:
`npx @tensorfactory/vscode`. Guides for more coding agents (Zed and Codex CLI among them, which `install.sh` can set
up), SDKs and chat apps are in [GUIDES.md](GUIDES.md).

## Your API key

Sign in with your browser during setup, or make a key on the [API keys page](https://tensorfactory.ai/settings/keys)
and paste it. Setup saves it in `~/.config/tensorfactory/api_key` (`%USERPROFILE%\.config\tensorfactory\api_key`
on Windows) unless you set `XDG_CONFIG_HOME`. Keep that file and your setup backups private.

## Check or undo

On Windows, run `.\install.ps1 status` to see your setups, `.\install.ps1 doctor` to check them or
`.\install.ps1 uninstall opencode` to undo one. `.\install.ps1 remove` asks before undoing all setups and
deleting the saved key and records.

On macOS and Linux, run the curl command with `sh -s -- doctor` at the end to check every setup and repair it, or `sh -s -- uninstall` to
undo setup in each tool. `sh -s -- remove` also deletes the saved key and setup records. Run it with
nothing at the end for a menu that also shows each model's status, times a model and takes your feedback
([every command](docs/install.md)).

## Sandboxes

A sandbox is a microVM with its own kernel and OpenCode inside, kept apart from other customers' sandboxes and set up to
use the chat models in TensorFactory's API. By default it reaches only that API and the hosts you allow: for now GitHub,
PyPI and npm. We never put your API key in it. You pay for the time it runs, and a stopped sandbox is not charged.

Sandboxes are for professional use only. Before your first one, accept
[section 9 of the Terms](https://tensorfactory.ai/terms#abliterated-models) in the console.

The commands come with the npm package (`npm install -g tensorfactory`), under the short name `tf`:

```sh
tf sandbox run                       # a new sandbox with OpenCode open in it (--open omp, pi or shell). Leaving it stops the sandbox
tf sandbox run job.py --fast         # uploads job.py, runs it in a new sandbox, then deletes it (--keep stops it)
tf sandbox run --bg opencode         # starts OpenCode in the background and prints the sandbox's name
tf sandbox attach sleepy-otter       # goes into it. Ctrl-B, then D, leaves it running
tf sandbox ssh sleepy-otter          # another terminal in the same sandbox
tf sandbox cp sleepy-otter:results   # copies that file or folder from /workspace to where you are
tf sandbox stop sleepy-otter         # attach, ssh or resume starts it again
tf sandbox rm sleepy-otter
```

`tf sandbox cp` needs the program `tar` on your computer. macOS, Linux and Windows 10 or newer have it. It starts a stopped
sandbox for the copy, which costs what the sandbox costs, and stops it again.

A sandbox gets a random name like `sleepy-otter` unless you give one with `--name`. When you leave OpenCode, the sandbox
stops. `tf sandbox run --in sleepy-otter` opens it again. `tf sandbox run --rm` deletes it instead. A stopped sandbox
keeps its files until it is deleted, which can be 7 days after it was made. Choose your own defaults at
https://tensorfactory.ai/settings/sandbox-configuration, and see them with `tf sandbox settings`. With `run job.py` the
sandbox is deleted when the program ends by itself, also when it fails. After Ctrl-C or a lost connection, or when the
program is killed, and with `--keep`, it is stopped instead.

`tf` is also a common alias for Terraform. If yours is taken, `tensorfactory sandbox` is the same command.
`tf sandbox --help` lists every option. The sandbox commands need only Node and are tested on Windows in CI. The
[sandbox guide](https://tensorfactory.ai/docs/guides/sandboxes/) has sizes, prices and limits.

## Help

[Report a bug or ask a question](https://github.com/deepvariance/tensorfactory-integrations/issues),
[report a security issue privately](SECURITY.md), read the [TensorFactory docs](https://tensorfactory.ai/docs), or
[contribute](CONTRIBUTING.md). MIT licensed.
