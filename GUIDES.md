# Guides

Every guide gives the setup first and its test record at the bottom. **Verified** means a recorded run on
2026-12-07 made a file through the tool with the config `install.sh` writes; **Untested** means no run is on record yet.
Configs use three placeholders, explained in the [quickstart](quickstart/README.md).

## Coding agents

| Tool | Setup | Status |
|---|---|---|
| [Aider](agents/aider/) | one command | Verified |
| [Claude Code (AntSeed only)](agents/claude-code/) | by hand | Untested |
| [Cline (VS Code and CLI)](agents/cline/) | one command | Verified |
| [Codex CLI](agents/codex/) | one command | Untested |
| [Continue](agents/continue/) | by hand | Untested |
| [Copilot in VS Code (by hand)](agents/copilot-vscode/) | by hand | Untested |
| [GitHub Copilot CLI](agents/copilot-cli/) | by hand | Untested |
| [Crush](agents/crush/) | one command | Verified |
| [Cursor](agents/cursor/) | by hand | Untested |
| [Factory Droid](agents/factory-droid/) | one command | Untested |
| [Goose](agents/goose/) | one command | Verified |
| [Hermes Agent](agents/hermes-agent/) | one command | Untested |
| [JetBrains AI Assistant](agents/jetbrains-ai-assistant/) | by hand | Untested |
| [Kilo Code (VS Code and CLI)](agents/kilo/) | one command | Verified |
| [oh-my-pi (`omp`)](agents/oh-my-pi/) | one command | Untested |
| [Open Interpreter](agents/interpreter/) | one command | Verified |
| [OpenClaw](agents/openclaw/) | one command | Untested |
| [OpenCode](agents/opencode/) | one command | Verified |
| [Pi](agents/pi/) | one command | Verified |
| [Qwen Code](agents/qwen/) | one command | Verified |
| [Zed](agents/zed/) | one command | Untested |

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
