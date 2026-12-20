# Open Interpreter

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 interpreter`.
Setup uses `%USERPROFILE%\.openinterpreter\config.toml` or the directory in `INTERPRETER_HOME`.
Set `TENSORFACTORY_API_KEY` before starting the TOML-based client. Existing model or harness settings can block setup.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- interpreter
```

It asks for your API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. `--model <id>` picks one yourself.

## What it changes

- `~/.openinterpreter/config.toml` (or `$INTERPRETER_HOME`): adds a TensorFactory provider that uses Chat Completions, reads the key from `~/.config/tensorfactory/api_key`, and makes it the default model with Open Interpreter's own harness, so the model id does not pick a harness that fails over Chat Completions. If the file already picks a model, provider, profile or harness, the script stops and changes nothing.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- interpreter --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Set it up by hand

Not run yet as a hand-made file. [config.toml](config.toml) is the config install.sh writes, with placeholders. Save your key in a file only you can read, then add the file's lines to `~/.openinterpreter/config.toml`: the first three at the very top, before any `[table]`, and the two tables at the end.

```sh
mkdir -p ~/.config/tensorfactory && (umask 077 && printf '%s' 'API_KEY' > ~/.config/tensorfactory/api_key)
```

- `MODEL`: a chat model `id` from https://api.tensorfactory.ai/v1/models
- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `KEY_FILE`: the full path of that key file, such as `/Users/you/.config/tensorfactory/api_key`
- `API_KEY`: your TensorFactory API key (`tf_...`)

`harness = ""` keeps Open Interpreter's own harness. Without it, Open Interpreter guesses a harness from the model id, and the production check on 2026-12-07 found those guesses fail over Chat Completions (a DeepSeek id gets `claude-code-bare`).

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on 2026-12-07 with Open Interpreter 0.0.71, path: direct. Record: the C9 production run, where the installer's config made a file through Open Interpreter's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The installer's file edits are tested in `test/install/interpreter.sh` (22 cases).
- Official docs: https://www.openinterpreter.com/docs/terminal/providers and https://www.openinterpreter.com/docs/terminal/config (checked 2026-12-08)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
