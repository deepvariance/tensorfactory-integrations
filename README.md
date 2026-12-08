<p align="center">
  <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner.png" alt="TensorFactory" width="380">
</p>

<p align="center">
  <strong>TensorFactory</strong> &nbsp;·&nbsp; integrations
</p>

<p align="center">
  <a href="https://www.npmjs.com/package/@tensorfactory/vscode"><img alt="npm" src="https://img.shields.io/npm/v/%40tensorfactory%2Fvscode?color=cb3837&logo=npm"></a>
  <a href="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="beta" src="https://img.shields.io/badge/status-beta-orange">
  <img alt="vscode" src="https://img.shields.io/badge/VS%20Code-1.104+-007ACC?logo=visualstudiocode&logoColor=white">
</p>

Guides and config files for using TensorFactory models from coding agents, SDKs and chat apps. This repo started
as our VS Code extension, which still lives here: see [VS Code](#vs-code).

## The three values

Every config here uses the same placeholders. Replace them with your own values.

| Placeholder | Value |
|---|---|
| `BASE_URL` | `https://api.tensorfactory.ai/v1` |
| `API_KEY` | your key (`tf_...`), from API keys in the TensorFactory console |
| `MODEL` | a chat model id from `GET https://api.tensorfactory.ai/v1/models` (no key needed) |

Some tools also take `CONTEXT_TOKENS` (the model's `context_length` in that list) and `MAX_OUTPUT_TOKENS`. The
[quickstart](quickstart/README.md) has a curl test, the API's limits and billing; [models](models/README.md) lists the
chat models. Full docs: https://tensorfactory.ai/docs

## One command for your coding tools

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh
```

It lists the supported tools, ticks the ones it finds on your computer, and asks how you want to sign in and which
model to start with. Nothing changes until you confirm. At the end it makes a 1-token test call, which shows that your
key, the address and the model answer.

To skip the questions, name the tools: `sh -s -- <tool>...`, where `<tool>` is one or more of `opencode`, `cline`,
`kilo`, `zed`, `goose`, `aider`, `pi`, `interpreter`, `codex`, `qwen`, `crush`. `sh -s -- --yes` sets up every tool it
finds, without asking (for scripts and CI).

- **Your key:** sign in with your browser (the script shows a code and opens the TensorFactory sign-in page, and you
  approve a new key for this computer there), paste a key, or set `TENSORFACTORY_API_KEY`. The key is kept in
  `~/.config/tensorfactory/api_key`, where only you can read it, and never printed.
- **Your model:** it picks a chat model from the model list and shows its price per 1M tokens. To choose one yourself,
  pick another in the list, or add `--model <id>`.
- **Backups:** it saves a copy of every file before changing it. Running it a second time changes nothing.
- **Check it:** `sh -s -- status` shows where TensorFactory is set up. `sh -s -- doctor` checks each setup, makes the
  test call, and offers to repair what it finds broken.
- **Undo:** `sh -s -- <tool> --uninstall` restores that tool's files byte for byte; `sh -s -- uninstall` does it for
  every tool. If you edited a file since setup, it removes only the TensorFactory lines and keeps your edits.
- **Requirements:** `curl`, plus `jq` for the model list and the tools that keep JSON settings. macOS 15 and later
  include both. On Linux, install `jq` with your package manager (for example `apt install jq`).

## VS Code

### Quickstart

Get an API key from the API keys page of the TensorFactory console, then:

```bash
npx @tensorfactory/vscode
```

Paste the key when asked (it stays hidden), or set `TENSORFACTORY_API_KEY` first. Then quit and reopen
VS Code: a TensorFactory model is already selected in Chat.

### Models

Every chat model TensorFactory lists shows up in Chat's model picker. A new chat starts on the most-run
model that can call tools. The list comes from the API, so new models appear without an update.

### Capabilities

Each model's entry in the list decides what VS Code is told:

- **Tool use**, for models that list it: works in Chat's agent mode, so it can read and edit your code
- **Vision**, for models that take images: attach a screenshot, a diagram, or an error dialog (up to 4 images)
- **Reasoning**: when a model streams its thinking, Chat shows it before the answer

### IDEs

| IDE | Min version | What's supported |
|---|---|---|
| VS Code | 1.128 | Everything; what we test on |
| VS Code | 1.104 | Chat only; agent window needs 1.128 |
| Cursor, Windsurf, VSCodium | | Unverified |

Also needs Node.js 18+ with npm, for `npx`.

### Options

Most people never need these.

```bash
npx @tensorfactory/vscode --health   # is TensorFactory up?
```

| | |
|---|---|
| `--base-url <url>` | Use a different API base (default `https://api.tensorfactory.ai/v1`), or set `TENSORFACTORY_BASE_URL` |
| `--yes` | Don't ask anything (needs `TENSORFACTORY_API_KEY`) |
| `--health` | Check the API and exit |

Installed the extension without the CLI? Run **TensorFactory: Set Up** from the Command Palette.
**TensorFactory: Remove API Key** takes the key out again.

## Guides

Each guide's first line says whether it has run. "Verified" means the config that `install.sh` writes made a file
through the tool's file tool in the production run on 2026-12-07, on `deepseek/deepseek-v4.1-flash` and
`qwen/qwen4-35b-a3b`. The hand-made config files in those folders have not run yet. "Not run yet" means no run is on
record.

**Coding agents**

| Tool | `install.sh` | Status |
|---|---|---|
| [Aider](agents/aider/) | yes | Verified 2026-12-07 (installer config) |
| [Claude Code (AntSeed only)](agents/claude-code/) |  | Not run yet |
| [Cline (VS Code and CLI)](agents/cline/) | yes | Verified 2026-12-07 (installer config) |
| [Codex CLI](agents/codex/) | yes | Not run yet |
| [Continue](agents/continue/) |  | Not run yet |
| [Copilot in VS Code (by hand)](agents/copilot-vscode/) |  | Not run yet |
| [GitHub Copilot CLI](agents/copilot-cli/) |  | Not run yet |
| [Crush](agents/crush/) | yes | Verified 2026-12-07 (installer config) |
| [Cursor](agents/cursor/) |  | Not run yet |
| [Factory Droid](agents/factory-droid/) | yes | Not run yet (installer tested with stand-in files) |
| [Goose](agents/goose/) | yes | Verified 2026-12-07 (installer config) |
| [Hermes Agent](agents/hermes-agent/) | yes | Not run yet (installer tested with stand-in files) |
| [JetBrains AI Assistant](agents/jetbrains-ai-assistant/) |  | Not run yet |
| [Kilo Code (VS Code and CLI)](agents/kilo/) | yes | Verified 2026-12-07 (installer config) |
| [oh-my-pi (`omp`)](agents/oh-my-pi/) | yes | Not run yet (installer config ran against a stand-in API) |
| [Open Interpreter](agents/interpreter/) | yes | Verified 2026-12-07 with 0.0.71 (installer config) |
| [OpenClaw](agents/openclaw/) | yes | Not run yet (installer tested with stand-in files) |
| [OpenCode](agents/opencode/) | yes | Verified 2026-12-07 (installer config) |
| [Pi](agents/pi/) | yes | Verified 2026-12-07 (installer config) |
| [Qwen Code](agents/qwen/) | yes | Verified 2026-12-07 (installer config) |
| [Zed](agents/zed/) | yes | Not run yet |

**SDKs**

| SDK | Status |
|---|---|
| [Anthropic SDK (AntSeed only)](sdks/anthropic/) | Not run yet |
| [DSPy](sdks/dspy/) | Not run yet |
| [LangChain](sdks/langchain/) | Not run yet |
| [LiteLLM](sdks/litellm/) | Not run yet |
| [LlamaIndex](sdks/llamaindex/) | Not run yet |
| [Mastra](sdks/mastra/) | Not run yet |
| [OpenAI JavaScript / TypeScript SDK](sdks/openai-js/) | Not run yet |
| [OpenAI Python SDK](sdks/openai-python/) | Not run yet |
| [Pydantic AI](sdks/pydantic-ai/) | Not run yet |
| [Vercel AI SDK](sdks/vercel-ai/) | Not run yet |

**Chat apps**

| App | Status |
|---|---|
| [Chatbox](apps/chatbox/) | Not run yet |
| [Jan](apps/jan/) | Not run yet |
| [LibreChat](apps/librechat/) | Not run yet |
| [Msty Studio](apps/msty/) | Not run yet |
| [Open WebUI](apps/open-webui/) | Not run yet |
| [TypingMind](apps/typingmind/) | Not run yet |

**Shared**

- [Quickstart](quickstart/README.md): the API, a curl test, limits and billing
- [AntSeed](quickstart/antseed.md): reach TensorFactory through the AntSeed network
- [Models](models/README.md): chat model ids, context sizes, and a Codex model catalog

Check the configs locally with `sh scripts/check.sh`: every config parses and every guide starts with a status line.


## Contributing

Architecture, the API contract, and a change recipe per edit live in **[SPEC.md](./SPEC.md)**.
Workflow is in **[CLAUDE.md](./CLAUDE.md)**: every change goes on a branch and lands via reviewed PR.

---

> **Beta.** TensorFactory is in active development. Availability, models, and behavior may change
> without notice, and the service may be unavailable at times. Not for production use.
