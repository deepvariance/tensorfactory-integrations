# Jan (desktop)

Jan is set up in its settings, so there is no config file here. The API sends no CORS headers, and whether Jan sends
custom-provider requests from its native side or its web view has not been tested.

## Set it up

1. Open Settings > Model Providers and click Add Provider.
2. Pick OpenAI-compatible as the API format.
3. Fill in the fields:

   | Field | Value |
   |---|---|
   | Provider name | `TensorFactory` |
   | Base URL | `BASE_URL` (`https://api.tensorfactory.ai/v1`, with the `/v1`) |
   | API key | `API_KEY` (your `tf_...` key) |

4. Click Create. Jan fetches `/models` when you save, and that list also holds image, video and speech models, so use
   only a chat model from it. To add one by hand, click + in the provider's Models section and type `MODEL`, a chat
   model id from `https://api.tensorfactory.ai/v1/models` (for example `qwen/qwen4-35b-a3b`).
5. Jan does not detect a custom model's capabilities. To let the model call tools, click the pencil next to it and turn
   on Tools under Capabilities.

Add credit to your account before the first call: without it the API answers 402 `insufficient_credit`. Limits: https://tensorfactory.ai/docs/reference/limits/

## Status

Not run yet
Docs: https://docs.jan.ai/desktop/remote-models/custom-endpoint (checked 2026-12-07)
TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/
