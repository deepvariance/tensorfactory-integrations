# Aider

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 aider`.
Setup uses `%USERPROFILE%\.aider.conf.yml` and `.aider.model.metadata.json`. It stores a private key copy in
`%USERPROFILE%\.config\tensorfactory\aider.env` by default. Existing model or key settings can block setup.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- aider
```

It asks for your API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. `--model <id>` picks one yourself.

## What it changes

- `~/.aider.conf.yml`: sets the model (`openai/<model>`), the TensorFactory URL and an `env-file`. If the file already sets a model, URL, key or env-file, the script stops and changes nothing.
- `~/.config/tensorfactory/aider.env`: a new file, readable only by you, that holds the key for Aider. Aider loads it after your other `.env` files, so your own `OPENAI_API_KEY` elsewhere stays as it is.
- `~/.aider.model.metadata.json`: adds the model's context size and price, so Aider shows token use and cost correctly.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- aider --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Set it up by hand

Not run yet: these files follow Aider's docs but have not been run with Aider.

1. Give Aider the endpoint and key, as Aider's docs show:

   ```sh
   export OPENAI_API_BASE=BASE_URL
   export OPENAI_API_KEY=API_KEY
   ```

2. Copy [aider.conf.yml](aider.conf.yml) to `~/.aider.conf.yml`, or run `aider --model openai/MODEL`. Aider's docs ask for the `openai/` prefix.
3. Optional: copy [aider.model.metadata.json](aider.model.metadata.json) to `~/.aider.model.metadata.json` so Aider knows the model's context size.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `API_KEY`: your TensorFactory API key (`tf_...`)
- `MODEL`: a chat model `id` from https://api.tensorfactory.ai/v1/models
- `CONTEXT_TOKENS`: that model's `context_length` in the same list
- `MAX_OUTPUT_TOKENS`: the longest reply you want. A request without `max_tokens` gets up to 4,096 tokens.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with Aider (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through Aider's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The installer's file edits are tested in `test/install/aider.sh` (31 cases).
- Official docs: https://aider.chat/docs/llms/openai-compat.html (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
