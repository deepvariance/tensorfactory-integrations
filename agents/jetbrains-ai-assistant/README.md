# JetBrains AI Assistant

There is no config file: AI Assistant takes these values in its settings.

1. Open **Settings | Tools | AI Assistant | Providers & API keys**. Under Third-party AI providers, select the
   OpenAI-compatible provider.
2. URL: `https://api.tensorfactory.ai/v1`. API key: your `tf_...` key.
3. Turn on **Tool calling** (every chat model in https://api.tensorfactory.ai/v1/models reports `tools: true`).
4. Click **Test Connection**, then **Apply**.
5. Open AI Chat and pick a model: the provider's models show in their own section of the model selector.

Models from an OpenAI-compatible provider stay chat-only until you assign them under **Models Assignment** (Core
features, Instant helpers). The Context window setting there is for local models only. Inline code completion uses
separate settings and does not use these models. Some features may be unavailable with third-party models; JetBrains
suggests a JetBrains AI subscription alongside them to keep every feature. If your organization manages AI centrally,
an admin may limit or turn off your own providers.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Not run yet.
- Official docs: https://www.jetbrains.com/help/ai-assistant/use-custom-models.html (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
