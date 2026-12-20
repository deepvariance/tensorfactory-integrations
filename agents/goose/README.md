# Goose

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 goose`.
Setup puts `custom_providers\tensorfactory.json` under `%APPDATA%\Block\goose\config`.
Start Goose with `TENSORFACTORY_API_KEY` set. If you already chose a default, select TensorFactory in `goose configure`.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- goose
```

It asks for your API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. `--model <id>` picks one yourself.

## What it changes

- `~/.config/goose/custom_providers/tensorfactory.json`: a new file describing the TensorFactory provider.
- `~/.config/goose/config.yaml`: makes TensorFactory the default provider, but only if you haven't chosen one. Otherwise run `goose configure` and pick TensorFactory.

Goose reads the key from the `TENSORFACTORY_API_KEY` environment variable. Add `export TENSORFACTORY_API_KEY="$(cat ~/.config/tensorfactory/api_key)"` to your shell profile.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- goose --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Set it up by hand

Not run yet as a hand-made file. [tensorfactory.json](tensorfactory.json) has the same fields install.sh writes, in the custom provider format of Goose's docs.

1. Copy it to `~/.config/goose/custom_providers/tensorfactory.json` and replace the placeholders.
2. Export your key: `export TENSORFACTORY_API_KEY=API_KEY`.
3. Pick it in `goose configure`, or set `GOOSE_PROVIDER: tensorfactory` and `GOOSE_MODEL: "MODEL"` in `~/.config/goose/config.yaml`.

- `BASE_URL`: `https://api.tensorfactory.ai/v1` (the file adds `/chat/completions`: the example in Goose's docs gives the full URL)
- `API_KEY`: your TensorFactory API key (`tf_...`)
- `MODEL`: a chat model `id` from https://api.tensorfactory.ai/v1/models
- `CONTEXT_TOKENS`: that model's `context_length` in the same list

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with Goose (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through Goose's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The installer's file edits are tested in `test/install/goose.sh` (16 cases).
- Official docs: https://goose-docs.ai/docs/getting-started/providers (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
