# Cline (VS Code extension and CLI)

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- cline
```

## What it changes

- `~/.cline/data/settings/providers.json`: adds an OpenAI-compatible provider with your key, `https://tensorfactory.ai/v1` and the model, and makes it the one Cline uses.
- `~/.cline/data/globalState.json` and `secrets.json`, only if Cline has already created them: switches Plan and Act mode to that provider.

Reload VS Code (or restart the `cline` CLI) afterwards. Cline keeps keys in its own files, readable only by you.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- cline --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
