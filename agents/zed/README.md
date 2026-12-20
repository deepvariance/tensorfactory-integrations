# Zed

## One command

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 zed`.
Setup edits `%APPDATA%\Zed\settings.json`. Start Zed with `TENSORFACTORY_API_KEY` in its environment.
If Zed already has a default, choose TensorFactory in the Agent panel.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- zed
```

It adds a marked block to `~/.config/zed/settings.json`: a `tensorfactory` OpenAI-compatible provider, and the
Agent panel's default model if you haven't picked one. Comments and the rest of the file stay. If the file already
has a `language_models` section, the script leaves it alone and says so. Zed reads the key from
`TENSORFACTORY_API_KEY`: add `export TENSORFACTORY_API_KEY="$(cat ~/.config/tensorfactory/api_key)"` to your shell
profile, then restart Zed. To undo it, run:

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- zed --uninstall
```

Each file goes back as it was, and edits you made since setup stay.

## By hand

Values: `BASE_URL` is `https://api.tensorfactory.ai/v1`, `MODEL` is a chat model id from
https://api.tensorfactory.ai/v1/models, `CONTEXT_TOKENS` is its `context_length`. The list gives no output limit; pick
`MAX_OUTPUT_TOKENS` yourself (a call that sends none may write up to 4,096 tokens). The file sets
`max_tokens_parameter` so Zed sends the limit as `max_tokens`, the field TensorFactory's chat reference documents (by
default Zed sends `max_completion_tokens`). This comes from both docs and is not tested.

1. Merge [settings.json](settings.json) into Zed's `settings.json`. Or run `agent: open settings`, choose Add
   Provider under LLM Providers, and fill in the name, API URL, model id and context window.
2. Give Zed the key: set `TENSORFACTORY_API_KEY` (Zed names the variable after the provider id), or paste it in the
   provider's settings. Keys never go in `settings.json`.
3. Restart Zed and pick the model in the Agent panel.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Not run yet. Zed was not run in the C9 production run (2026-12-07); only the installer's file edits are tested (`test/install/zed.sh`, 22 cases).
- Official docs: https://zed.dev/docs/ai/use-api-access (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
