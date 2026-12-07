# OpenCode

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- opencode
```

## What it changes

- `~/.config/opencode/opencode.json`: adds a `tensorfactory` provider pointing at `https://tensorfactory.ai/v1`, and sets it as the default `model`. The provider reads your key from `~/.config/tensorfactory/api_key`, so the key itself is never written into this file.

If your settings file has comments (JSONC), the script leaves it alone and says so. Then add the provider by hand: OpenCode's docs call it an OpenAI-compatible provider, with base URL `https://tensorfactory.ai/v1`.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- opencode --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
