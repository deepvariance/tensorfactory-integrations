# VS Code

## Quickstart

Get an API key from the API keys page of the TensorFactory console, then:

```bash
npx @tensorfactory/vscode
```

Paste the key when asked (it stays hidden), or set `TENSORFACTORY_API_KEY` first. Then quit and reopen
VS Code: a TensorFactory model is already selected in Chat.

## Models

Every chat model TensorFactory lists shows up in Chat's model picker. A new chat starts on a popular chat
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
| `--base-url <url>` | Use another API address (default `https://api.tensorfactory.ai/v1`), or set `TENSORFACTORY_BASE_URL` |
| `--yes` | Don't ask anything (needs `TENSORFACTORY_API_KEY`) |
| `--health` | Check the API and exit |

Installed the extension without the CLI? Run **TensorFactory: Set Up** from the Command Palette.
**TensorFactory: Remove API Key** takes the key out again.

[Back to the README](../README.md)
