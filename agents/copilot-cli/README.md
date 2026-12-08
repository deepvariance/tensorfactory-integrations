# GitHub Copilot CLI

Copilot CLI calls TensorFactory's Chat Completions API (`openai` provider type, the default wire API).

## Set it up

Add the provider and model from [providers.json](providers.json) to `~/.copilot/providers.json` (or the file
`COPILOT_PROVIDERS_CONFIG` names). If the file already has providers and models, add to its lists. Restart the CLI,
then run:

```sh
copilot --model tensorfactory/MODEL
```

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `API_KEY`: your TensorFactory key. Copilot reads `$VARS` in this file as literal text, so the key is stored in plain
  text: keep the file private and out of any repository.
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models`
- `CONTEXT_TOKENS`: that model's `context_length` minus `MAX_OUTPUT_TOKENS`, as a plain number (Copilot calls it
  `maxPromptTokens`). Subtracting is the safe choice: TensorFactory's docs do not say whether the window counts the
  answer. Without it Copilot can assume 128,000.
- `MAX_OUTPUT_TOKENS`: the answer cap you want, as a plain number. The model list gives no output limit; the API writes
  up to 4,096 tokens when a call sends none.

Copilot CLI needs tool calling and streaming. Check that the model's `capabilities.tools` is
`true` in the list (it was for every chat model on 2026-12-07).

Every TensorFactory model id contains a slash, so the name you start with has two (`tensorfactory/qwen/...`). That
has not been tried. If Copilot does not find the model, give the entry an `id` without a slash and put the real id
in `wireModel`. GitHub's page documents `wireModel` for an `id` you chose that is not the provider's model name.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out

Remove the `tensorfactory` entries from `providers` and `models`, then restart the CLI.

## Status

- Not run yet. This config has not run with Copilot CLI.
- Official docs: https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-llm-models (checked 2026-12-07; the old `use-byok-models` address redirects there)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
