# Cline (VS Code extension and CLI)

## One command

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 cline`.
Setup stores the key in `%USERPROFILE%\.cline\data\settings\providers.json` and updates legacy secrets if present.
Keep these files private. Restart the CLI or reload the editor. Check that the extension uses the same data directory.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- cline
```

It writes `~/.cline/data/settings/providers.json` (an OpenAI-compatible provider with your key, the base URL and a
model, made the one Cline uses) and, only if Cline already created them, switches Plan and Act mode in
`globalState.json` and `secrets.json`. Reload VS Code or restart `cline` afterwards. To undo it, run:

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- cline --uninstall
```

Each file goes back as it was, and edits you made since setup stay.
The installer's own tests (`test/install/cline.sh`, 24 cases) cover these file edits.

## By hand

Values: `BASE_URL` is `https://api.tensorfactory.ai/v1`, `API_KEY` is your `tf_...` key, `MODEL` is a chat model id
from https://api.tensorfactory.ai/v1/models (one with a `context_length`).

- **Extension:** open Cline's settings (the gear), set API Provider to "OpenAI Compatible", then fill in Base URL,
  API Key and Model. Under Model Configuration, set Context Window to the model's `context_length` from the list.
- **CLI:** `cline auth -p openai-compatible -k API_KEY -b BASE_URL -m MODEL`. Not run yet. Cline's CLI reference
  documents the flags but not this provider id; `openai-compatible` is the id the installer writes to `providers.json`.

[providers.json](providers.json) shows the file the installer writes, with placeholders. Merge it into yours rather
than replacing it, or you lose your other providers.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with Cline (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through Cline's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The record does not say whether the CLI or the extension ran.
- Official docs: https://docs.cline.bot/provider-config/openai-compatible (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
