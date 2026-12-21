# Codex CLI

Codex speaks only the Responses API. TensorFactory serves it at `POST /v1/responses`, billed like chat
([reference](https://tensorfactory.ai/docs/reference/api/operations/createresponse/)). It takes function tools only and
stores nothing, so a client must send the whole conversation each time.

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 codex`.
Setup uses `%USERPROFILE%\.codex\config.toml` or `CODEX_HOME`. Set `TENSORFACTORY_API_KEY` before starting Codex.
Use `web_search = "disabled"` above the first TOML table as described below.
Add `--uninstall` to undo this setup.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- codex
```

Then add `web_search = "disabled"` near the top of `~/.codex/config.toml`, above the first `[table]` (see Open item).

### What it changes

- `~/.codex/config.toml` (or `$CODEX_HOME`): adds a TensorFactory provider that uses the Responses API, reads the key from `~/.config/tensorfactory/api_key`, and makes it the default model with its context size. If the file already sets `model`, `model_provider`, `profile` or `model_context_window`, the script stops and changes nothing.

### Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- codex --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Or set it up by hand

Copy the top-level keys of [config.toml](config.toml) above the first table in `~/.codex/config.toml`, and its
`[model_providers.tensorfactory]` table anywhere below. Then `export TENSORFACTORY_API_KEY=<your key>`.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models`
- `CONTEXT_TOKENS`: that model's `context_length` from the same list, as a plain number

Replace a placeholder only where it is a whole value. `TENSORFACTORY_API_KEY` contains one and stays as it is.

This file reads the key from an environment variable (`env_key`). The installer reads it from a file with an `auth`
command instead. Codex's docs say not to use both on one provider.

Codex has no output-limit setting in its config reference. When a call sends no `max_output_tokens`, the API writes up
to 4,096 tokens ([limits](https://tensorfactory.ai/docs/reference/limits/)).

Model metadata for Codex: [../../models/codex-model-catalog.json](../../models/codex-model-catalog.json). Codex loads a
catalog from the path in `model_catalog_json`; the line is commented out in `config.toml` until you set it.

## Open item

TensorFactory refuses hosted tools such as `web_search` with a 400 and tells Codex users to set
`web_search = "disabled"`. Codex's default is `"cached"`. `install.sh codex` does not write that line yet, so add it by
hand after setup. `--uninstall` leaves a line you added by hand in place.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Checked so far

- `test/install/codex.sh`: 36 cases pass (run locally 2026-12-07, TOML parse checks included). They check the file edits only, not a chat.
- The production run of 2026-12-07 passed with a hand-made Codex config, not this one.

## Status

- Not run yet. No chat has gone through the config that `install.sh codex` writes, or through `config.toml` here.
- Official docs: https://learn.chatgpt.com/docs/config-file/config-reference (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/reference/api/operations/createresponse/ (the site's Codex page,
  https://tensorfactory.ai/docs/guides/assistants/codex/, adds TensorFactory's MCP tools to Codex, not a model)

[All tools](../../README.md)
