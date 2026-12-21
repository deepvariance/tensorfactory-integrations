# OpenCode

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 opencode`.
Setup updates `%USERPROFILE%\.config\opencode\opencode.json` or the existing `.jsonc` file.
The provider reads the saved key file. Set `OPENCODE_CONFIG_DIR` if you use a separate config directory.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- opencode
```

It asks for your API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. `--model <id>` picks one yourself.

## What it changes

- `~/.config/opencode/opencode.json` (or `opencode.jsonc` if that is the one you have): adds a `tensorfactory` provider pointing at `https://api.tensorfactory.ai/v1`, and sets it as the default `model`. The provider reads your key from `~/.config/tensorfactory/api_key`, so the key itself is never written into this file.

If your settings file has comments (JSONC), the script leaves it alone and says so. Then use the manual config below.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- opencode --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Set it up by hand

[opencode.jsonc](opencode.jsonc) uses the same shape as the installer (`provider`, `npm`, `options`), which OpenCode 1.19.6 loads; a chat through this hand-made file has not run yet. OpenCode's docs now show a `providers` / `package` / `settings` shape, but OpenCode 1.19.6 (the latest on npm, 2026-12-07) fails with that one ("Unexpected server error"). Merge it into `~/.config/opencode/opencode.json`, replace the placeholders, and export your key as `TENSORFACTORY_API_KEY`.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model `id` from https://api.tensorfactory.ai/v1/models
- `CONTEXT_TOKENS`: that model's `context_length` in the same list
- `MAX_OUTPUT_TOKENS`: the longest reply you want. A request without `max_tokens` gets up to 4,096 tokens.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with OpenCode (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through OpenCode's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The installer's file edits are tested in `test/install/opencode.sh` (31 cases).
- Official docs: https://opencode.ai/docs/providers/ (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
