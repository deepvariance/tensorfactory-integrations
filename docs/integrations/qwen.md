# Qwen Code

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- qwen
```

## What it changes

- `~/.qwen/settings.json`: adds the model as an OpenAI-compatible model, selects it, and switches the sign-in type to OpenAI. Your other models stay in the list.

Qwen Code reads the key from the `TENSORFACTORY_API_KEY` environment variable. Add `export TENSORFACTORY_API_KEY="$(cat ~/.config/tensorfactory/api_key)"` to your shell profile.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- qwen --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
