- Verified on 2026-12-07 with Pi (version not recorded), path: direct. Record: the C9 production run, where the installer's config made a file through Pi's file tool on `deepseek/deepseek-v4.1-flash` and `qwen/qwen4-35b-a3b`. The installer's file edits are tested in `test/install/pi.sh` (17 cases).
- Official docs: https://github.com/badlogic/pi-mono/blob/main/packages/coding-agent/docs/models.md (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

# Pi

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- pi
```

The script asks for your TensorFactory API key once (or reads `TENSORFACTORY_API_KEY`) and picks a chat model from your account's model list. Add `--model <id>` to choose one yourself. It needs `curl` and `jq`.

## What it changes

- `~/.pi/agent/models.json`: adds a TensorFactory provider. Pi reads the key from `~/.config/tensorfactory/api_key` each time it sends a request, so the key is not copied into the file.
- `~/.pi/agent/settings.json`: makes TensorFactory the default provider and model for new sessions.

If you set `PI_CODING_AGENT_DIR`, the script uses that folder.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- pi --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

## Set it up by hand

Not run yet as hand-made files. They hold the same fields install.sh writes, except that the key comes from `TENSORFACTORY_API_KEY` instead of a file.

1. Merge [models.json](models.json) into `~/.pi/agent/models.json` and [settings.json](settings.json) into `~/.pi/agent/settings.json`.
2. Replace the placeholders and export your key as `TENSORFACTORY_API_KEY`.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model `id` from https://api.tensorfactory.ai/v1/models
- `CONTEXT_TOKENS`: that model's `context_length` in the same list

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

[All tools](../../README.md)
