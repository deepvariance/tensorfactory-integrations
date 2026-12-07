# Pi

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- pi
```

## What it changes

- `~/.pi/agent/models.json`: adds a TensorFactory provider. Pi reads the key from `~/.config/tensorfactory/api_key` each time it sends a request, so the key is not copied into the file.
- `~/.pi/agent/settings.json`: makes TensorFactory the default provider and model for new sessions.

If you set `PI_CODING_AGENT_DIR`, the script uses that folder.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- pi --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
