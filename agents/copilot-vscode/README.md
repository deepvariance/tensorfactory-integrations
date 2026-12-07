- Not run yet.
- Official docs: https://code.visualstudio.com/docs/agent-customization/model-providers (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/assistants/vscode/

# Copilot in VS Code (Custom Endpoint)

This adds TensorFactory models to VS Code's chat through its Custom Endpoint provider, by hand. For a one-command
setup, the TensorFactory extension in this repo does it for you: see the [repo README](../../README.md).

Values: `BASE_URL` is `https://tensorfactory.ai/v1`, `MODEL` is a chat model id from
https://tensorfactory.ai/v1/models, `CONTEXT_TOKENS` is its `context_length`. The list gives no output limit; pick
`MAX_OUTPUT_TOKENS` yourself (a call that sends none may write up to 4,096 tokens).

1. Run **Chat: Manage Language Models**, select **Add Models**, then **Custom Endpoint**.
2. Enter a group name (`TensorFactory`), a display name and your `tf_...` API key. Choose the API type
   **Chat Completions**.
3. VS Code opens `chatLanguageModels.json`. Make the TensorFactory entry match
   [chatLanguageModels.json](chatLanguageModels.json) and save. `url` is the full path, `BASE_URL/chat/completions`.
4. Pick the model in the chat model picker. Restart VS Code if it doesn't show.

Agents need models that support tool calling, so keep `toolCalling: true`; every chat model in the list reports
`tools: true`.
`contextWindow` lets VS Code work out the input limit as `contextWindow - maxOutputTokens`. Keep the key in the
`${input:...}` variable rather than in the file. Copilot Business and Enterprise users need their admin to allow the
"Bring Your Own Language Model Key in VS Code" policy. With the Copilot harness, also turn on
`chat.agentHost.byokModels.enabled`. Inline suggestions keep using Copilot's own models.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

[All tools](../../README.md)
