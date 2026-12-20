# Crush

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 crush`.
Setup uses `%USERPROFILE%\.config\crush\crushrc`, or `crush.json` if that is all you have.
Set `TENSORFACTORY_API_KEY` before running Crush. Its local app data is not the user config folder.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- crush
```

It asks for your API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. `--model <id>` picks one yourself.

## What it changes

- `~/.config/crush/crushrc`: adds a TensorFactory provider and makes its model the large and small model. Crush reads the key from `~/.config/tensorfactory/api_key` each time it starts.
- If you still use the older `~/.config/crush/crush.json` and have no `crushrc`, the same settings go into `crush.json` instead.

If you once picked a model inside Crush, it may still start with that one. Pick TensorFactory in Crush's model list.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- crush --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Set it up by hand

Not run yet as a hand-made file. [crushrc](crushrc) uses the commands from Crush's docs, the same ones install.sh writes. Add its lines to `~/.config/crush/crushrc`, replace the placeholders, and export your key as `TENSORFACTORY_API_KEY`.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model `id` from https://api.tensorfactory.ai/v1/models
- `CONTEXT_TOKENS`: that model's `context_length` in the same list
- `MAX_OUTPUT_TOKENS`: the longest reply you want. A request without `max_tokens` gets up to 4,096 tokens.

The type is `completions`, which Crush's docs give for OpenAI-compatible providers that are not OpenAI.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with Crush (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through Crush's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The installer's file edits are tested in `test/install/crush.sh` (17 cases).
- Official docs: https://crush.charm.land/providers/custom (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
