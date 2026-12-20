# install.sh

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- [command or tools] [options]
```

`tensorfactory.ai/install.sh` serves the copy at the commit TensorFactory pins, so it can lag behind `main`. Each
[GitHub release](https://github.com/deepvariance/tensorfactory-integrations/releases) attaches `install.sh` and
`SHA256SUMS`, so you can check a pinned copy before you run it ([the steps](../README.md)). The newest, not yet
released, is `https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh`.

| Run it with | It does |
|---|---|
| nothing | opens a menu of everything below (needs a terminal) |
| `setup` | asks which tools to set up |
| `opencode cline ...` | sets up these tools: `opencode`, `cline`, `kilo`, `zed`, `goose`, `aider`, `pi`, `interpreter`, `codex`, `qwen`, `crush`, `omp`, `hermes`, `openclaw`, `droid` |
| `--yes` | sets up every tool it finds, without asking (for scripts and CI) |
| `--model <id>` | starts with this model instead of the default |
| `<tool> --uninstall` | takes TensorFactory out of that tool |
| `uninstall` | does that for every tool |
| `remove` | takes TensorFactory out of every tool and deletes the saved key and its records. It asks first, or add `--yes` |
| `status` | shows where TensorFactory is set up |
| `models` | shows whether the API is up and every model's price, context and recent record. On a terminal, type to search |
| `speedtest` | times 3 short replies from a model: its first token and tokens per second, and what they cost. Add `--model <id>` to skip the list |
| `doctor` | checks every setup, makes one 1-token test call and offers to repair it |
| `login` | signs in with your browser and saves a new key |
| `feedback` | opens a filled-in GitHub issue or email with your message. You send it |

In every model list you can type part of a name to narrow it down. `speedtest` leaves interrupted replies out of the
results. If none finish, it exits with an error.

If you cancel setup after approving sign-in in your browser, the installer tries to revoke the new key.

If a tool you tick isn't installed, it offers that tool's own installer and runs it only if you answer `y`
([the commands and their sources](installers.md)).

The key comes from `TENSORFACTORY_API_KEY`, a browser sign-in, or a key you paste, and is kept in
`~/.config/tensorfactory/api_key`. It needs `curl`, plus `jq` for the model list and JSON settings (macOS 15 and later
have both; on Linux, `apt install jq` or your package manager's equivalent).

## Repair or undo setup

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
