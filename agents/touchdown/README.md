# Touchdown

[Touchdown](https://github.com/deepvariance/touchdown) is an open source coding agent for the terminal, made by the same
team as TensorFactory. It runs your project's tests and keeps fixing until they pass. TensorFactory is built in, so there
is nothing to configure.

## Set it up

**macOS, Linux and WSL:**

```sh
npm install -g @deepvariance/touchdown
touchdown login tensorfactory
```

It asks for your API key once and checks it. `touchdown login --browser` signs in without a key. Then open your project
and run `touchdown`.

If `~/.config/tensorfactory/api_key` is there already, or `TENSORFACTORY_API_KEY` is set, you can skip the login.

`auto`, `fast`, `balanced` and `best` pick a model for you. To name one yourself: `touchdown -m MODEL`, with a chat model
`id` from https://api.tensorfactory.ai/v1/models.

Touchdown does not run on Windows without WSL.

## Take it out

```sh
touchdown logout tensorfactory
npm uninstall -g @deepvariance/touchdown
```

The logout removes only the key that Touchdown saved. The one in `~/.config/tensorfactory/api_key` stays for your other
tools.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Status

- Verified on TensorFactory: Touchdown 0.4.1 changed files and ran tests with its own tools in 60 tasks made from real fixes. [The record](https://github.com/deepvariance/touchdown/blob/main/docs/benchmark.md).
- Official docs: https://github.com/deepvariance/touchdown/blob/main/docs/models.md
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
