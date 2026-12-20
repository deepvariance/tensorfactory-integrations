# OpenClaw

OpenClaw calls TensorFactory's Chat Completions API (`api: "openai-completions"`).

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 openclaw`.
Setup edits `%USERPROFILE%\.openclaw\openclaw.json` by default. Make `TENSORFACTORY_API_KEY` available to the
Gateway process. Changing a local profile does not configure a remote Gateway.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- openclaw
```

The script asks for your TensorFactory API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. Add
`--model <id>` to choose one yourself. It needs `curl` and `jq`.

## What it changes

- `~/.openclaw/openclaw.json`: adds the `tensorfactory` provider and makes it the default model. The script edits
  plain JSON only; a file with comments or other JSON5 is left alone.

OpenClaw reads the key from `TENSORFACTORY_API_KEY`: the script prints the line to add to your shell profile.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- openclaw --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory lines come
out and your changes stay.

## Set it up by hand

Merge [openclaw.json5](openclaw.json5) into `~/.openclaw/openclaw.json` (JSON5; `openclaw config file` prints the
active path). Merge the keys into your existing objects; do not replace the file. Then
`export TENSORFACTORY_API_KEY=<your key>`.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models`, written as is
- `CONTEXT_TOKENS`: that model's `context_length`, as a plain number
- `MAX_OUTPUT_TOKENS`: the answer cap you want, as a plain number. The model list gives no output limit. Without it
  OpenClaw uses 32768, or half the window when `contextWindow` is below 65,536.

The default model is `tensorfactory/MODEL`, the provider name and the model id joined by a slash.

Replace a placeholder only where it is a whole value. `TENSORFACTORY_API_KEY` contains one and stays as it is.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out by hand

Remove `models.providers.tensorfactory` and point `agents.defaults.model.primary` back at your previous model.

## Status

- Not run yet. The installer's file edits are tested with stand-in files only (`test/install/openclaw.sh`, 14 cases); OpenClaw itself has not loaded them.
- Official docs: https://docs.openclaw.ai/concepts/model-providers/custom-providers (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
