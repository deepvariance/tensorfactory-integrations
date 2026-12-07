# Kilo Code (VS Code extension and CLI)

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- kilo
```

## What it changes

- `~/.config/kilo/kilo.json`: adds a `tensorfactory` provider and sets it as the default `model`. The VS Code extension and the `kilo` CLI both read this file. The key is read from `~/.config/tensorfactory/api_key`.

If your settings file has comments (JSONC), the script leaves it alone and says so.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- kilo --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
