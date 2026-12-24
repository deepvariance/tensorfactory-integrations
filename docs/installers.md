# Installing the tools themselves

**Windows:** Install your coding tools separately using their vendors' Windows instructions. The PowerShell
installer configures them, but does not run the commands below. Some tools have their own requirements: Qwen Code
needs Node 22 or later, and the Hermes terminal tool needs Git Bash. See [Windows setup](install.md#windows).

**macOS and Linux:**

When you tick a tool that isn't on your computer, `install.sh` shows that tool's own install command and runs it only if
you answer `y` at your terminal (answers from a file or a pipe count as no), and runs it without
`TENSORFACTORY_API_KEY` in its environment. `--yes` never installs anything. Each command is copied from the tool's official docs:

| Tool | Command | Source |
|---|---|---|
| OpenCode | `curl -fsSL https://opencode.ai/v2/install \| bash` | [README](https://github.com/anomalyco/opencode#installation) |
| Cline (CLI) | `npm i -g cline` (needs npm) | [README](https://github.com/cline/cline) |
| Kilo Code (CLI) | `curl -fsSL https://kilo.ai/cli/install \| bash` | [README](https://github.com/Kilo-Org/kilocode) |
| Zed | `curl -f https://zed.dev/install.sh \| sh` | [docs](https://github.com/zed-industries/zed/blob/main/docs/src/linux.md) |
| Goose | `curl -fsSL https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh \| bash` | [README](https://github.com/block/goose) |
| Aider | `curl -LsSf https://aider.chat/install.sh \| sh` | [install docs](https://github.com/Aider-AI/aider/blob/main/aider/website/docs/install.md) |
| Pi | `curl -fsSL https://pi.dev/install.sh \| sh` | [README](https://github.com/badlogic/pi-mono) |
| Open Interpreter | `curl -fsSL https://www.openinterpreter.com/install \| sh` | [README](https://github.com/openinterpreter/openinterpreter) |
| Codex CLI | `curl -fsSL https://chatgpt.com/codex/install.sh \| sh` | [README](https://github.com/openai/codex) |
| Qwen Code | `npm install -g @qwen-code/qwen-code@latest`, or without npm its standalone script | [README](https://github.com/QwenLM/qwen-code) |
| Crush | `brew install charmbracelet/tap/crush`, or without Homebrew `npm install -g @charmland/crush` | [README](https://github.com/charmbracelet/crush) |
| oh-my-pi | `curl -fsSL https://omp.sh/install \| sh` | [README](https://github.com/can1357/oh-my-pi#installation) |
| Hermes Agent | `curl -fsSL https://hermes-agent.nousresearch.com/install.sh \| bash` | [README](https://github.com/NousResearch/hermes-agent) |
| OpenClaw | `curl -fsSL https://openclaw.ai/install.sh \| bash` | [README](https://github.com/openclaw/openclaw) |
| Factory Droid | `curl -fsSL https://app.factory.ai/cli \| sh` | [quickstart](https://docs.factory.ai/cli/getting-started/quickstart) |
| Claude Code | `curl -fsSL https://claude.ai/install.sh \| bash` | [setup](https://code.claude.com/docs/en/setup) |

The VS Code extensions (Cline, Kilo Code) install from VS Code's Extensions view.
