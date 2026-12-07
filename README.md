<p align="center">
  <img src="https://raw.githubusercontent.com/deepvariance/vscode-extension/main/assets/banner.png" alt="Deep Variance" width="360">
</p>

<p align="center">
  <strong>Optimized Inference API for Coding</strong> &nbsp;·&nbsp; VS Code integration
</p>

<p align="center">
  <a href="https://www.npmjs.com/package/@deepvariance/vscode"><img alt="npm" src="https://img.shields.io/npm/v/%40deepvariance%2Fvscode?color=cb3837&logo=npm"></a>
  <a href="https://github.com/deepvariance/vscode-extension/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/deepvariance/vscode-extension/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="beta" src="https://img.shields.io/badge/status-beta-orange">
  <img alt="vscode" src="https://img.shields.io/badge/VS%20Code-1.104+-007ACC?logo=visualstudiocode&logoColor=white">
</p>

## Quickstart

```bash
npx @deepvariance/vscode
```

Enter your email — no API key to copy, no config files to edit. Then quit and reopen VS Code: Qwen3.6
is already selected in Chat.

## Models

| Model | Context |
|---|---|
| **Qwen3.6 27B** | 131k tokens |

## Capabilities

- **Reasoning** — the model shows its thinking before it answers
- **Tool use** — works in Chat's agent mode, so it can read and edit your code
- **Vision** — attach a screenshot, a diagram, or an error dialog (up to 4 images)

## IDEs

| IDE | Min version | What's supported |
|---|---|---|
| VS Code | 1.128 | Everything — what we test on |
| VS Code | 1.104 | Chat only; agent window needs 1.128 |
| Cursor, Windsurf, VSCodium | — | Unverified |

Also needs Node.js 18+ with npm, for `npx`.

## Options

Most people never need these.

```bash
npx @deepvariance/vscode --health   # is the server up?
```

| | |
|---|---|
| `--email <email>` | Skip the email prompt |
| `--gateway <url>` | Use a different server |
| `--invite <token>` | Use a different invite |
| `--yes` | Don't ask anything |
| `--health` | Check the server and exit |

## Other tools

Use TensorFactory in OpenCode, Cline, Kilo Code, Zed, Goose, Aider, Pi, Open Interpreter, Codex CLI, Qwen Code or Crush with one command each: [docs/integrations](docs/integrations/README.md).

## Contributing

Architecture, the gateway contract, and a change recipe per edit live in **[SPEC.md](./SPEC.md)**.
Workflow is in **[CLAUDE.md](./CLAUDE.md)** — every change goes on a branch and lands via reviewed PR.

---

> **Beta.** Deep Variance's inference API is in active development. Availability, models, and behavior
> may change without notice, and the service may be unavailable at times. Not for production use.
