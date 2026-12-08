# Continue

Continue calls TensorFactory's Chat Completions API through its `openai` provider with a custom `apiBase`.

## Set it up

Open Continue's `config.yaml` from Continue's settings and add the `models` entry from [config.yaml](config.yaml),
or use the whole file if you have no config yet. Replace the placeholders:

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `API_KEY`: your key (`tf_...`), from API keys in the TensorFactory console
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models`
- `CONTEXT_TOKENS`: that model's `context_length` in the same list
- `MAX_OUTPUT_TOKENS`: the longest reply you want. A request without `max_tokens` gets up to 4,096 tokens.

`capabilities: [tool_use]` turns on Agent mode for a model Continue doesn't know; keep it only for models whose
`capabilities.tools` is true in the list. Add `image_input` for models whose `capabilities.inputs` lists `image`.
Continue's default roles leave out autocomplete; add `autocomplete` to `roles` to try it.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out

Delete the TensorFactory entry from `models` in Continue's `config.yaml`.

## Status

- Not run yet. This config was assembled from the keys Continue's docs name and has not been run by Continue.
- Official docs: https://docs.continue.dev/customize/model-providers/top-level/openai and https://docs.continue.dev/reference (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
