# Goose

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- goose
```

## What it changes

- `~/.config/goose/custom_providers/tensorfactory.json`: a new file describing the TensorFactory provider.
- `~/.config/goose/config.yaml`: makes TensorFactory the default provider, but only if you haven't chosen one. Otherwise run `goose configure` and pick TensorFactory.

Goose reads the key from the `TENSORFACTORY_API_KEY` environment variable. Add `export TENSORFACTORY_API_KEY="$(cat ~/.config/tensorfactory/api_key)"` to your shell profile.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- goose --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
