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
| nothing | asks which tools to set up (needs a terminal) |
| `opencode cline ...` | sets up these tools: `opencode`, `cline`, `kilo`, `zed`, `goose`, `aider`, `pi`, `interpreter`, `codex`, `qwen`, `crush`, `omp`, `hermes`, `openclaw`, `droid` |
| `--yes` | sets up every tool it finds, without asking (for scripts and CI) |
| `--model <id>` | starts with this model instead of the default |
| `<tool> --uninstall` | puts that tool's files back the way they were |
| `uninstall` | does that for every tool |
| `status` | shows where TensorFactory is set up |
| `doctor` | checks every setup, makes one 1-token test call and offers to repair it |
| `login` | signs in with your browser and saves a new key |

If a tool you tick isn't installed, it offers that tool's own installer and runs it only if you answer `y`
([the commands and their sources](installers.md)).

The key comes from `TENSORFACTORY_API_KEY`, a browser sign-in, or a key you paste, and is kept in
`~/.config/tensorfactory/api_key`. It needs `curl`, plus `jq` for the model list and JSON settings (macOS 15 and later
have both; on Linux, `apt install jq` or your package manager's equivalent).

[Back to the README](../README.md)
