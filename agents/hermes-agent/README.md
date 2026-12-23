# Hermes Agent

Hermes calls TensorFactory's Chat Completions API as a custom endpoint.

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 hermes`.
Setup uses `%LOCALAPPDATA%\hermes` by default. Select the right `HERMES_HOME` and keep its `.env` private.
Choose a model with at least 64,000 tokens of context. Hermes needs Git Bash for its terminal tool.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- hermes
```

The script asks for your TensorFactory API key once (or reads `TENSORFACTORY_API_KEY`). Hermes starts with one chat model
(`--model <id>` chooses it) and switches to any other with `/model custom:<id>`. It needs `curl` and `jq`.

## What it changes

- `~/.hermes/config.yaml`: adds a `model` block (custom provider, the model and its context) between marker comments.
  The script stops if you already have a `model` block: then use `hermes model`.
- `~/.hermes/.env`: adds `TENSORFACTORY_API_KEY`, the file Hermes reads provider keys from, readable only by you.

Hermes needs a model with at least 64,000 tokens of context, so the script refuses smaller ones.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- hermes --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory lines come
out and your changes stay.

## Set it up by hand

Put the `model` block of [config.yaml](config.yaml) in `~/.hermes/config.yaml`, and the line
`TENSORFACTORY_API_KEY=<your key>` in `~/.hermes/.env`, where Hermes's docs keep provider keys (a shell export was
not tried). Or run `hermes model`, choose the custom endpoint and enter the same values.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models` whose `context_length` is 64000 or more.
  Hermes refuses smaller windows at startup, so models with a smaller `context_length` will not work.
- `CONTEXT_TOKENS`: that model's `context_length`, as a plain number

Hermes has no output-limit setting. When a call sends no `max_tokens`, the API writes up to 4,096 tokens.

Replace a placeholder only where it is a whole value. `TENSORFACTORY_API_KEY` contains one and stays as it is.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out by hand

Put your previous `model` block back, or run `hermes model` and pick another provider.

## Status

- Not run yet. The installer's file edits are tested with stand-in files only (`test/install/hermes.sh`); Hermes itself has not loaded them.
- Official docs: https://hermesagent.com/docs/integrations/providers
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
