# TypingMind

TypingMind runs in your browser, and the API sends no CORS headers, so a direct browser call fails. Turn on TypingMind's
Cloud routing (step 4). It sends your key and your chats through TypingMind's servers. TypingMind is set up in its
model form, so there is no config file here.

## Set it up

1. Click Models in the left sidebar, then Add custom model, and keep the Create Manually tab.
2. Fill in the model details:

   | Field | Value |
   |---|---|
   | Name | `TensorFactory MODEL`, or any name you will recognize |
   | Model ID | `MODEL`, a chat model id from `https://api.tensorfactory.ai/v1/models` (for example `qwen/qwen4-35b-a3b`) |
   | Context Length | `CONTEXT_TOKENS`, the model's `context_length` in that list |

3. On the Authentication tab:

   | Field | Value |
   |---|---|
   | API Type | OpenAI Chat Completions API |
   | Endpoint URL | `BASE_URL/chat/completions` (`https://api.tensorfactory.ai/v1/chat/completions`) |
   | Authentication Type | API Key via HTTP Header |
   | Header Key | `Authorization` |
   | Header Value | `Bearer API_KEY` (the word Bearer, a space, your `tf_...` key) |

4. On the Request Options tab, turn on Route requests via TypingMind Cloud and keep the expiry at Never expires. With a
   custom duration, routing stops when it ends and the model stops working.
5. Click Test & Save, then pick the model above the chat input.

Add credit to your account before the first call: without it the API answers 402 `insufficient_credit`. Limits: https://tensorfactory.ai/docs/reference/limits/

## Status

Not run yet
Docs: not linked (TypingMind's custom model page for local AI is out of date: it says custom models take no API key. The fields below follow TypingMind's current form, checked 2026-12-07)
TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/
