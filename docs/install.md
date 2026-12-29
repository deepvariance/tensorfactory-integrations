# Set up your coding tools

## Windows

Use PowerShell from the root of a checkout that includes [install.ps1](../install.ps1) and its
[windows folder](../windows/). Review both before you run them. You can use Windows PowerShell 5.1 or PowerShell 7
for the source script. Your Windows settings must allow local scripts. Some machines default to `Restricted`.
If your policy blocks scripts, use the npm or Python command below: from the next release it works with that default too.
Only a Group Policy setting still blocks it.

Install the Windows versions of the tools you want to configure first. Close them before setup, then reopen
them afterwards. For example, to set up OpenCode and check it:

```powershell
.\install.ps1 setup opencode
.\install.ps1 status
.\install.ps1 doctor
```

The npm and Python commands use Windows PowerShell 5.1 and require **TensorFactory 0.4.0 or later** for setup.
Choose one route:

| Run once | Install the command | Check your setups |
|---|---|---|
| `npx.cmd tensorfactory setup opencode` | `npm.cmd install -g tensorfactory` | `tf.cmd status` or `tensorfactory.cmd status` |
| `uvx tensorfactory setup opencode` | `py -m pip install tensorfactory` | `tf.exe status` or `tensorfactory.exe status` |

Use the long name if another tool owns `tf`. Only the packages include `sandbox`. The curl command below is
for macOS and Linux, not Windows.

### Where the key goes

Run `.\install.ps1 login` to sign in, or supply `TENSORFACTORY_API_KEY` through your secret manager.
Setup keeps the key and backups under `%USERPROFILE%\.config\tensorfactory` by default. If you set
`XDG_CONFIG_HOME`, it replaces `%USERPROFILE%\.config`. Don't share this directory, paste keys into commands
or commit a tool's settings. Cline, Aider and Hermes can also store a key in private files.

OpenCode, Kilo and Claude Code read the saved key file. For Zed, Goose, Pi, Open Interpreter, Codex, Qwen Code, Crush,
oh-my-pi, OpenClaw and Droid, make the variable available to the process that runs the tool. To use the
saved key for this PowerShell session without displaying it:

```powershell
$config = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $env:USERPROFILE '.config' }
$env:TENSORFACTORY_API_KEY = (Get-Content -Raw -LiteralPath (Join-Path $config 'tensorfactory\api_key')).Trim()
```

Start the tool from that same window. Apps already open and services such as OpenClaw Gateway won't inherit
a new variable. When you're done, close the window or use `Remove-Item Env:TENSORFACTORY_API_KEY`.

### Windows settings and undo

Zed uses `%APPDATA%\Zed\settings.json`. Goose uses `%APPDATA%\Block\goose\config`. Hermes uses
`%LOCALAPPDATA%\hermes` by default and needs Git Bash for its own terminal tool. If you use custom paths
or profiles, select the same ones you use when starting the client. See [each tool's guide](../GUIDES.md).

Run `.\install.ps1 uninstall opencode` for one tool, `.\install.ps1 uninstall` for all tools, or
`.\install.ps1 remove` to delete the saved key and setup records too. Without a terminal, removal requires
`--yes`. If the installer reports a damaged record, keep `installs\<tool>\backup` and restore `manifest.json`,
`manifest.sha256` and the backups from the same setup. Don't delete your backups to clear the error.

## macOS and Linux

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- [command] [options]
```

`tensorfactory.ai/install.sh` serves the copy at the commit TensorFactory pins, so it can lag behind `main`. Each
[GitHub release](https://github.com/deepvariance/tensorfactory-integrations/releases) attaches `install.sh` and
`SHA256SUMS`, so you can check a pinned copy before you run it ([the steps](../README.md)). The newest, not yet
released, is `https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh`.

## Commands on both platforms

| Run it with | It does |
|---|---|
| nothing | opens a menu of everything below (needs a terminal). In the npm and Python commands it has your sandboxes too |
| `setup` | asks which tools to set up |
| `setup opencode cline ...` | sets up these tools: `opencode`, `cline`, `kilo`, `zed`, `goose`, `aider`, `pi`, `interpreter`, `codex`, `qwen`, `crush`, `omp`, `hermes`, `openclaw`, `droid`, `claude` |
| the same command again | brings in models we added since. Add `--model <id>` to change the model a tool starts with |
| `setup --yes` | sets up every tool it finds, without asking (for scripts and CI) |
| `--model <id>` | starts with this model instead of the default. Every tool with a model list still gets all the others |
| `uninstall opencode ...` | takes TensorFactory out of these tools |
| `uninstall` | does that for every tool |
| `mcp claude-code ...` | connects these assistants to the TensorFactory MCP server: `claude-code`, `codex`, `cursor`, `vscode`. Add `--uninstall` to undo it |
| `remove` | takes TensorFactory out of every tool and deletes the saved key and its records. It asks first, or add `--yes` |
| `status` | shows where TensorFactory is set up |
| `models` | shows whether the API is up and every model's price, context and recent record. On a terminal, type to search |
| `speedtest` | times 3 short replies from a model: its first token and tokens per second, and what they cost. Add `--model <id>` to skip the list |
| `doctor` | checks every setup, makes one 1-token test call and offers to repair it |
| `login` | signs in with your browser and saves a new key |
| `feedback` | prepares a draft for you to send. On Windows, copy the text from the terminal |
| `update` | looks for a new version and installs it after a yes |

In every model list you can type part of a name to narrow it down. `speedtest` leaves interrupted replies out of the
results. If none finish, it exits with an error.

If you cancel setup after approving sign-in in your browser, the installer tries to revoke the new key.

On macOS and Linux, if a tool you tick isn't installed, setup offers that tool's own installer and runs it only if you answer `y`
([the commands and their sources](installers.md)).

The key comes from `TENSORFACTORY_API_KEY`, a browser sign-in, or a key you paste, and is kept in
`~/.config/tensorfactory/api_key`. On macOS and Linux, setup needs `curl`, plus `jq` for the model list and JSON settings (macOS 15 and later
have both; on Linux, `apt install jq` or your package manager's equivalent).

## Repair or undo setup on macOS and Linux

If a settings file is missing, `doctor` restores the original from its backup before it runs setup again.
If you switched your default model away from TensorFactory, uninstall keeps your new choice.

If `status` reports a missing or incomplete manifest, keep the tool's `backup` folder. Restore the `manifest`
file at the path shown from a backup of the same setup, then retry. Without it, the installer can't tell which
settings to restore, so it stops before setup, repair or removal.

`remove` checks the marked TensorFactory blocks before changing any files. If it stops, move your edits outside the
block, restore its original lines and markers, then retry. Any original files it tells you it saved stay in
`$XDG_CONFIG_HOME/tensorfactory-backup.*` (by default `~/.config/tensorfactory-backup.*`), outside the folder it deletes.

If an older uninstall left only a `backup` folder, you don't need a manifest. Setting up that tool again or
removing its records moves the backup to the location above and prints the new path.

[Back to the README](../README.md)
