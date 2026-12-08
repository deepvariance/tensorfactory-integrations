# Cursor

There is no config file: Cursor takes keys in its settings UI. Its current docs (the product now
shows as "Grok Build") document your own keys for OpenAI, Anthropic, Google, Azure and AWS Bedrock, and say
nothing about a custom base URL. Treat the steps below as unconfirmed.

1. Open Cursor's settings, **Models**.
2. In the OpenAI section, paste your `tf_...` key, and if your version shows an OpenAI base URL override, set it to
   `https://api.tensorfactory.ai/v1`.
3. Add the model id you want from https://api.tensorfactory.ai/v1/models and pick it in the chat model picker.

Cursor sends every request from its own servers ("all requests are routed through Grok Build's servers for final
prompt building", per the docs), so the base URL has to be reachable from the internet, which
`https://api.tensorfactory.ai/v1` is. Your key goes to those servers with each request. Own keys work only for chat
models; Tab completion keeps Cursor's built-in models.

Docs page for own keys: https://docs.grok.com/build/agents-window/help/models-and-usage/api-keys (checked 2026-12-07).

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Not run yet.
- Official docs: https://cursor.com/docs, which redirects to https://docs.grok.com/build (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/assistants/cursor/

[All tools](../../README.md)
