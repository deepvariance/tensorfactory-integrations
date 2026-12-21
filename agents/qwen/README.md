# Qwen Code

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 qwen`.
The Qwen Code npm package needs Node 22 or later. Setup edits `%USERPROFILE%\.qwen\settings.json`
(or the file in `QWEN_HOME`). Set `TENSORFACTORY_API_KEY` before starting Qwen Code.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- qwen
```

It asks for your API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. `--model <id>` picks one yourself.

## What it changes

- `~/.qwen/settings.json`: adds the model as an OpenAI-compatible model, selects it, and switches the sign-in type to OpenAI. Your other models stay in the list.

Qwen Code reads the key from the `TENSORFACTORY_API_KEY` environment variable. Add `export TENSORFACTORY_API_KEY="$(cat ~/.config/tensorfactory/api_key)"` to your shell profile.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- qwen --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Set it up by hand

Not run yet as a hand-made file. [settings.json](settings.json) has the same fields install.sh writes, in the `modelProviders` format of Qwen Code's docs. Merge it into `~/.qwen/settings.json` (add the entry to `modelProviders.openai` if you already have one), replace the placeholders, and export your key as `TENSORFACTORY_API_KEY`. Keys never go in `modelProviders`: Qwen Code reads the key from the variable that `envKey` names.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model `id` from https://api.tensorfactory.ai/v1/models
- `CONTEXT_TOKENS`: that model's `context_length` in the same list

With no `wireApi`, Qwen Code uses Chat Completions, which TensorFactory serves at `/v1/chat/completions`.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with Qwen Code (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through Qwen Code's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The installer's file edits are tested in `test/install/qwen.sh` (18 cases).
- Official docs: https://qwenlm.github.io/qwen-code-docs/en/users/configuration/model-providers/ (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
