# Hermes Agent

Hermes calls TensorFactory's Chat Completions API as a custom endpoint.

## Set it up

Put the `model` block of [config.yaml](config.yaml) in `~/.hermes/config.yaml`, and the line
`TENSORFACTORY_API_KEY=<your key>` in `~/.hermes/.env`, where Hermes's docs keep provider keys (a shell export was
not tried). Or run `hermes model`, choose the custom endpoint and enter the same values.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models` whose `context_length` is 64000 or more.
  Hermes refuses smaller windows at startup, so models with a smaller `context_length` will not work.
- `CONTEXT_TOKENS`: that model's `context_length`, as a plain number

Hermes has no output-limit setting. When a call sends no `max_tokens`, the API writes up to 4,096 tokens.

Replace a placeholder only where it is a whole value. `TENSORFACTORY_API_KEY` contains one and stays as it is.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out

Put your previous `model` block back, or run `hermes model` and pick another provider.

## Status

- Not run yet. This config was assembled from the keys Hermes's docs name and has not been parsed or run by Hermes.
- Official docs: https://hermesagent.com/docs/integrations/providers (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
