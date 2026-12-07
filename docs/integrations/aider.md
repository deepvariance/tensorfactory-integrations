# Aider

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- aider
```

## What it changes

- `~/.aider.conf.yml`: sets the model (`openai/<model>`), the TensorFactory URL and an `env-file`. If the file already sets a model, URL, key or env-file, the script stops and changes nothing.
- `~/.config/tensorfactory/aider.env`: a new file, readable only by you, that holds the key for Aider. Aider loads it after your other `.env` files, so your own `OPENAI_API_KEY` elsewhere stays as it is.
- `~/.aider.model.metadata.json`: adds the model's context size and price, so Aider shows token use and cost correctly.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- aider --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
