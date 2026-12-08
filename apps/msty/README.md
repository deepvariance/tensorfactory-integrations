# Msty Studio (desktop)

Msty is set up in its settings, so there is no config file here. These steps follow the 3.x desktop docs. The API sends
no CORS headers, so a browser version of Msty cannot call it, and whether the desktop app calls from its native side has
not been tested. Msty's docs say some provider types and options require Aurum, and the app marks those choices.

## Set it up

1. Open Settings > Model Providers and choose Add Provider.
2. Pick the OpenAI-compatible provider type. Msty's docs do not give its exact label in the list.
3. Enter the endpoint and key. Msty's docs do not name these fields, so the labels below describe them:

   | Field | Value |
   |---|---|
   | Endpoint (base URL) | `BASE_URL` (`https://api.tensorfactory.ai/v1`) |
   | API key | `API_KEY` (your `tf_...` key) |

4. Choose Add Custom Model and type `MODEL`, a chat model id from `https://api.tensorfactory.ai/v1/models` (for example
   `qwen/qwen4-35b-a3b`). If you use Fetch Models instead, select only chat models: the API's list also holds image, video
   and speech models.
5. Name the connection `TensorFactory`, choose Save, then pick the model in a conversation.

Add credit to your account before the first call: without it the API answers 402 `insufficient_credit`. Limits: https://tensorfactory.ai/docs/reference/limits/

## Status

Not run yet
Docs: https://docs.msty.ai/studio/v3/managing-models/online-providers (checked 2026-12-07)
TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/
