<p align="center">
  <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner.png" alt="TensorFactory" width="380">
</p>

<p align="center">
  <strong>TensorFactory</strong> &nbsp;·&nbsp; VS Code integration
</p>

<p align="center">
  <a href="https://www.npmjs.com/package/@tensorfactory/vscode"><img alt="npm" src="https://img.shields.io/npm/v/%40tensorfactory%2Fvscode?color=cb3837&logo=npm"></a>
  <a href="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="beta" src="https://img.shields.io/badge/status-beta-orange">
  <img alt="vscode" src="https://img.shields.io/badge/VS%20Code-1.104+-007ACC?logo=visualstudiocode&logoColor=white">
</p>

> This repository started as our VS Code extension, and it keeps that extension. It now holds every
> TensorFactory integration: VS Code below, and one-command setup for other coding tools.

## Quickstart

Get an API key from the API keys page of the TensorFactory console, then:

```bash
npx @tensorfactory/vscode
```

Paste the key when asked (it stays hidden), or set `TENSORFACTORY_API_KEY` first. Then quit and reopen
VS Code: a TensorFactory model is already selected in Chat.

## Models

Every chat model TensorFactory lists shows up in Chat's model picker. A new chat starts on the most-run
model that can call tools. The list comes from the API, so new models appear without an update.

## Capabilities

Each model's entry in the list decides what VS Code is told:

- **Tool use**, for models that list it: works in Chat's agent mode, so it can read and edit your code
- **Vision**, for models that take images: attach a screenshot, a diagram, or an error dialog (up to 4 images)
- **Reasoning**: when a model streams its thinking, Chat shows it before the answer

## IDEs

| IDE | Min version | What's supported |
|---|---|---|
| VS Code | 1.128 | Everything; what we test on |
| VS Code | 1.104 | Chat only; agent window needs 1.128 |
| Cursor, Windsurf, VSCodium | | Unverified |

Also needs Node.js 18+ with npm, for `npx`.

## Options

Most people never need these.

```bash
npx @tensorfactory/vscode --health   # is TensorFactory up?
```

| | |
|---|---|
| `--base-url <url>` | Use a different API base (default `https://tensorfactory.ai/v1`), or set `TENSORFACTORY_BASE_URL` |
| `--yes` | Don't ask anything (needs `TENSORFACTORY_API_KEY`) |
| `--health` | Check the API and exit |

Installed the extension without the CLI? Run **TensorFactory: Set Up** from the Command Palette.
**TensorFactory: Remove API Key** takes the key out again.

## Other tools

Use TensorFactory in OpenCode, Cline, Kilo Code, Zed, Goose, Aider, Pi, Open Interpreter, Codex CLI, Qwen Code or Crush with one command each: [docs/integrations](docs/integrations/README.md).

## Contributing

Architecture, the API contract, and a change recipe per edit live in **[SPEC.md](./SPEC.md)**.
Workflow is in **[CLAUDE.md](./CLAUDE.md)**: every change goes on a branch and lands via reviewed PR.

---

> **Beta.** TensorFactory is in active development. Availability, models, and behavior may change
> without notice, and the service may be unavailable at times. Not for production use.
