# OpenClaw

OpenClaw calls TensorFactory's Chat Completions API (`api: "openai-completions"`).

## Set it up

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

## Take it out

Remove `models.providers.tensorfactory` and point `agents.defaults.model.primary` back at your previous model.

## Status

- Not run yet. This config was assembled from OpenClaw's docs examples and has not been parsed or run by OpenClaw.
- Official docs: https://docs.openclaw.ai/concepts/model-providers/custom-providers (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
