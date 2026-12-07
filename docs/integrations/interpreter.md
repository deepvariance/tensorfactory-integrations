# Open Interpreter

## Set it up

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- interpreter
```

## What it changes

- `~/.openinterpreter/config.toml` (or `$INTERPRETER_HOME`): adds a TensorFactory provider that uses Chat Completions, reads the key from `~/.config/tensorfactory/api_key`, and makes it the default model with Open Interpreter's own harness, so every TensorFactory model works. If the file already picks a model, provider or harness, the script stops and changes nothing.

## Take it out

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- interpreter --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory settings come out and your changes stay.

[All tools](README.md)
