# LibreChat

LibreChat calls the API from its server with a key from its environment, so a Docker install can reach
`https://api.tensorfactory.ai` directly.

## Set it up

1. Add `TENSORFACTORY_API_KEY=API_KEY` (your `tf_...` key) to LibreChat's `.env`.
2. Add the endpoint in [`librechat.yaml`](librechat.yaml) under `endpoints.custom` in your `librechat.yaml`.
   Replace `BASE_URL` with `https://api.tensorfactory.ai/v1` and `MODEL` with a chat model id from
   `https://api.tensorfactory.ai/v1/models`, for example `qwen/qwen4-35b-a3b`. List more ids under `default` if you want them.
3. Restart LibreChat and pick TensorFactory in the endpoint selector.

Keep `fetch: false`. `/v1/models` also lists image, video and speech models, and those would show up as chat choices.
`titleConvo: true` makes one extra call per conversation to write its title, and `titleModel` picks the model for it
(left out, LibreChat uses the conversation's model). Set `titleConvo: false` to skip that call.

Add credit to your account before the first call: without it the API answers 402 `insufficient_credit`. Limits: https://tensorfactory.ai/docs/reference/limits/

## Status

Not run yet
Docs: https://www.librechat.ai/docs/configuration/librechat_yaml/object_structure/custom_endpoint (checked 2026-12-07)
TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/
