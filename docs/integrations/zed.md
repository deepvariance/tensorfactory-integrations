# Zed

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- zed
```

## What it changes

- `~/.config/zed/settings.json`: adds a marked block with a `tensorfactory` OpenAI-compatible provider, and makes it the Agent panel's default model if you haven't picked one. The rest of the file, comments included, is untouched.

Zed reads the key from the `TENSORFACTORY_API_KEY` environment variable. Add `export TENSORFACTORY_API_KEY="$(cat ~/.config/tensorfactory/api_key)"` to your shell profile, then restart Zed. You can also paste the key into the Agent panel's settings. If you already have a `language_models` section, the script leaves the file alone and says so.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- zed --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
