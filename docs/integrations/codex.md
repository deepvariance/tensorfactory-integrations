# Codex CLI

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- codex
```

## What it changes

- `~/.codex/config.toml` (or `$CODEX_HOME`): adds a TensorFactory provider that uses the Responses API, reads the key from `~/.config/tensorfactory/api_key`, and makes it the default model with its context size. If the file already sets `model`, `model_provider`, `profile` or `model_context_window`, the script stops and changes nothing.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- codex --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
