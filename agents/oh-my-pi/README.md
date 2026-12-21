# oh-my-pi (`omp`)

`omp` calls TensorFactory's Chat Completions API (`api: openai-completions`). It is a different tool from Pi, which
has its own folder: [../pi](../pi/README.md).

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 omp`.
Setup uses `%USERPROFILE%\.omp\agent` by default. Check the active profile and `PI_CODING_AGENT_DIR` first.
Set `TENSORFACTORY_API_KEY` before starting `omp` or it can send the variable name instead of the key.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- omp
```

The script asks for your TensorFactory API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model. Add
`--model <id>` to choose one yourself. It needs `curl` and `jq`.

## What it changes

- `~/.omp/agent/models.yml`: adds a `tensorfactory` provider between marker comments. omp reads the key from
  `~/.config/tensorfactory/api_key` each time, so the key is not copied into the file.
- `~/.omp/agent/config.yml`: sets `modelRoles.default` to the TensorFactory model, only when you have no default yet.
  If you do, start omp with `omp --model tensorfactory/<model id>`.

The first time, omp sends a few short test requests to learn how the model's thinking is switched on and off.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- omp --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory lines come
out and your changes stay.

## Set it up by hand

Add the `tensorfactory` provider from [models.yml](models.yml) under `providers:` in `~/.omp/agent/models.yml`. Then
`export TENSORFACTORY_API_KEY=<your key>` and run:

```sh
omp --model tensorfactory/MODEL
```

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models`
- `CONTEXT_TOKENS`: that model's `context_length`, as a plain number
- `MAX_OUTPUT_TOKENS`: the answer cap you want, as a plain number. The model list gives no output limit; the API writes
  up to 4,096 tokens when a call sends none.

`apiKey: TENSORFACTORY_API_KEY` names the environment variable. If that variable is unset or empty, `omp` sends the name
itself as the key.

Every TensorFactory model id contains a slash, so the selector has two (`tensorfactory/qwen/...`). omp's docs match
an exact `provider/modelId` and show selectors with a slash in the model id, but this has not been tried with
TensorFactory.

Replace a placeholder only where it is a whole value. `TENSORFACTORY_API_KEY` contains one and stays as it is.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out by hand

Remove the `tensorfactory` provider from `models.yml`.

## Status

- Not run yet against the live API. The installer's config ran with oh-my-pi 19.4.7 against a local stand-in API on 2026-12-08: it read the key from the key file, sent the chat model with tools, and picked the default model. The installer's file edits are tested in `test/install/omp.sh` (48 cases).
- Official docs: https://github.com/can1357/oh-my-pi/blob/main/docs/providers.md (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
