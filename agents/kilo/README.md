# Kilo Code (VS Code extension and CLI)

## One command

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 kilo`.
Setup uses `%USERPROFILE%\.config\kilo\kilo.json` or the existing `.jsonc` file and references the saved key file.
If you use `KILO_CONFIG`, point it at the active file. Reload the extension or restart the CLI.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- kilo
```

It adds a `tensorfactory` provider to `~/.config/kilo/kilo.json` and makes it the default `model`. The extension
and the `kilo` CLI both read that file. The key is read from `~/.config/tensorfactory/api_key`. A settings file with
comments (JSONC) is left alone, and the script says so. To undo it, run:

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- kilo --uninstall
```

Each file goes back as it was, and edits you made since setup stay.
The installer's own tests (`test/install/kilo.sh`, 9 cases) cover these file edits.

## By hand

Values: `BASE_URL` is `https://api.tensorfactory.ai/v1`, `API_KEY` is your `tf_...` key, `MODEL` is a chat model id
from https://api.tensorfactory.ai/v1/models, `CONTEXT_TOKENS` is its `context_length`. The list gives no output limit;
pick `MAX_OUTPUT_TOKENS` yourself (a call that sends none may write up to 4,096 tokens).

- **Extension:** Settings, Providers tab, Custom provider. Provider ID `tensorfactory`, Provider API "OpenAI
  Compatible", Base URL, API key, then pick a chat model from the list Kilo fetches. Submit.
- **Config file:** merge [kilo.json](kilo.json) into `~/.config/kilo/kilo.json` and set `TENSORFACTORY_API_KEY`
  in your environment. Kilo resolves `{env:...}` only in trusted config (your global config, `KILO_CONFIG`, or a
  managed config), not in a project's `kilo.json`. This file follows Kilo's custom models docs
  (https://kilo.ai/docs/code-with-ai/agents/custom-models) and is not run yet. The config C9 ran is the installer's,
  which reads the key with `{file:...}` and sets no `tool_call` or `limit`.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with Kilo Code (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through Kilo Code's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The record does not say whether the CLI or the extension ran.
- Official docs: https://kilo.ai/docs/ai-providers/openai-compatible (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
