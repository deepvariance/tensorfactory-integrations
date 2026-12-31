# Guides

Every guide gives the setup first and its test record at the bottom. Configs use three placeholders, explained in the
[quickstart](quickstart/README.md). Every SDK and chat app below is untested so far.

## What Verified means

A recorded run used the config `install.sh` writes and had the tool make a file through its own file tool. That shows
the tool reaches TensorFactory and that one tool call works. It does not yet cover streaming, long contexts or
multi-step tasks. **Untested** means no run is on record.

**AntSeed only** means the guide reaches TensorFactory through [AntSeed](quickstart/antseed.md), a network you join by
running its buyer on your machine, instead of with a TensorFactory API key. Those tools speak only Anthropic's API, and
TensorFactory did not serve that API when these guides were written.

## Coding agents

[Windows setup](docs/install.md#windows) uses PowerShell. On macOS and Linux, use `install.sh`. Both installers
configure the tools marked **one command**. Install the Windows apps themselves separately. Tools with a model list of
their own get every TensorFactory chat model that calls tools. Setup asks for a model only for Aider, Cline, Codex CLI and
Open Interpreter, which hold one.

Verified: each of these has a recorded run.

| Tool | Setup |
|---|---|
| [Aider](agents/aider/) | one command |
| [Claude Code](agents/claude-code/) | one command |
| [Cline (VS Code and CLI)](agents/cline/) | one command |
| [Crush](agents/crush/) | one command |
| [Goose](agents/goose/) | one command |
| [Kilo Code (VS Code and CLI)](agents/kilo/) | one command |
| [Open Interpreter](agents/interpreter/) | one command |
| [OpenCode](agents/opencode/) | one command |
| [Pi](agents/pi/) | one command |
| [Qwen Code](agents/qwen/) | one command |
| [Touchdown](agents/touchdown/) | built in |

<details>
<summary>Untested coding agents</summary>

| Tool | Setup |
|---|---|
| [Codex CLI](agents/codex/) | one command |
| [Continue](agents/continue/) | by hand |
| [Copilot in VS Code (by hand)](agents/copilot-vscode/) | by hand |
| [GitHub Copilot CLI](agents/copilot-cli/) | by hand |
| [Cursor](agents/cursor/) | by hand |
| [Factory Droid](agents/factory-droid/) | one command |
| [Hermes Agent](agents/hermes-agent/) | one command |
| [JetBrains AI Assistant](agents/jetbrains-ai-assistant/) | by hand |
| [oh-my-pi (`omp`)](agents/oh-my-pi/) | one command |
| [OpenClaw](agents/openclaw/) | one command |
| [Zed](agents/zed/) | one command |

</details>

## SDKs

| SDK | Status |
|---|---|
| [Anthropic SDK (AntSeed only)](sdks/anthropic/) | Untested |
| [DSPy](sdks/dspy/) | Untested |
| [LangChain](sdks/langchain/) | Untested |
| [LiteLLM](sdks/litellm/) | Untested |
| [LlamaIndex](sdks/llamaindex/) | Untested |
| [Mastra](sdks/mastra/) | Untested |
| [OpenAI JavaScript / TypeScript SDK](sdks/openai-js/) | Untested |
| [OpenAI Python SDK](sdks/openai-python/) | Untested |
| [Pydantic AI](sdks/pydantic-ai/) | Untested |
| [Vercel AI SDK](sdks/vercel-ai/) | Untested |

## Chat apps

| App | Status |
|---|---|
| [Chatbox](apps/chatbox/) | Untested |
| [Jan](apps/jan/) | Untested |
| [LibreChat](apps/librechat/) | Untested |
| [Msty Studio](apps/msty/) | Untested |
| [Open WebUI](apps/open-webui/) | Untested |
| [TypingMind](apps/typingmind/) | Untested |

## Shared

- [Quickstart](quickstart/README.md): the API, a curl test, limits and billing
- [AntSeed](quickstart/antseed.md): reach TensorFactory through the AntSeed network
- [Models](models/README.md): chat model ids, context sizes, and a Codex model catalog

Check every config locally with `sh scripts/check.sh`.

[Back to the README](README.md)
