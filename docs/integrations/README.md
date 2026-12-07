# Use TensorFactory in your coding tool

One command sets up a TensorFactory endpoint in your tool. One more takes it out again and puts every file back the way it was.

| Tool | Guide |
|---|---|
| OpenCode | [opencode.md](opencode.md) |
| Cline (VS Code and CLI) | [cline.md](cline.md) |
| Kilo Code (VS Code and CLI) | [kilo.md](kilo.md) |
| Zed | [zed.md](zed.md) |
| Goose | [goose.md](goose.md) |
| Aider | [aider.md](aider.md) |
| Pi | [pi.md](pi.md) |
| Open Interpreter | [interpreter.md](interpreter.md) |
| Codex CLI | [codex.md](codex.md) |
| Qwen Code | [qwen.md](qwen.md) |
| Crush | [crush.md](crush.md) |

## How it works

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- <tool>
```

- **Your key:** the script asks for your TensorFactory API key once, or reads `TENSORFACTORY_API_KEY`. It keeps the key in `~/.config/tensorfactory/api_key`, where only you can read it, and never prints it.
- **Your model:** it picks a chat model from your account's model list. To choose one yourself, add `--model <id>`.
- **Backups:** it saves a copy of every file before changing it. Running it a second time changes nothing.
- **Undo:** `sh -s -- <tool> --uninstall` restores each file byte for byte. If you edited a file since setup, it removes only the TensorFactory lines and keeps your edits.
- **Requirements:** `curl`, plus `jq` for the tools that keep JSON settings. macOS includes both; on Linux, `apt install jq`.
