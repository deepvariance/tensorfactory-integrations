# Crush

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- crush
```

## What it changes

- `~/.config/crush/crushrc`: adds a TensorFactory provider and makes its model the large and small model. Crush reads the key from `~/.config/tensorfactory/api_key` each time it starts.
- If you still use the older `~/.config/crush/crush.json` and have no `crushrc`, the same settings go into `crush.json` instead.

If you once picked a model inside Crush, it may still start with that one. Pick TensorFactory in Crush's model list.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- crush --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
