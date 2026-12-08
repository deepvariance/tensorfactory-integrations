# Chatbox (desktop)

Chatbox is set up in its settings, so there is no config file here. Use the desktop app. The API sends no CORS headers,
so the Chatbox web version cannot call it from your browser. Whether the desktop app calls from its native side has not
been tested.

## Set it up

1. Open Settings > Model Provider and click Add at the bottom.
2. Name it `TensorFactory` and pick "OpenAI API compatible".
3. Fill in the fields:

   | Field | Value |
   |---|---|
   | API Key | `API_KEY` (your `tf_...` key) |
   | API Host | `https://api.tensorfactory.ai` (`BASE_URL` without the `/v1`) |
   | API Path | leave empty (Chatbox defaults to `/v1/chat/completions`) |

   Chatbox's docs say the path defaults to `/v1/chat/completions`, which means the host goes in without `/v1`. This
   has not been run. If Check fails with a 404, look at whether the request URL has `/v1` twice.
4. Add a model: type `MODEL`, a chat model id from `https://api.tensorfactory.ai/v1/models` (for example `qwen/qwen4-35b-a3b`).
   That list also holds image, video and speech models, so do not add those. Models with no capabilities set are treated
   as text only.
5. Save, click Check, then start a new conversation.

Add credit to your account before the first call: without it the API answers 402 `insufficient_credit`. Limits: https://tensorfactory.ai/docs/reference/limits/

## Status

Not run yet
Docs: https://docs.chatboxai.app/en/guides/providers (checked 2026-12-07)
TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/
