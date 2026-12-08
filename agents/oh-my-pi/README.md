# oh-my-pi (`omp`)

`omp` calls TensorFactory's Chat Completions API (`api: openai-completions`). It is a different tool from Pi, which
has its own folder: [../pi](../pi/README.md).

## Set it up

Add the `tensorfactory` provider from [models.yml](models.yml) under `providers:` in `~/.omp/agent/models.yml`. Then
`export TENSORFACTORY_API_KEY=<your key>` and run:

```sh
omp --model tensorfactory/MODEL
```

- `BASE_URL`: `https://tensorfactory.ai/v1`
- `MODEL`: a chat model id from `GET https://tensorfactory.ai/v1/models`
- `CONTEXT_TOKENS`: that model's `context_length`, as a plain number
- `MAX_OUTPUT_TOKENS`: the answer cap you want, as a plain number. The model list gives no output limit; the API writes
  up to 4,096 tokens when a call sends none.

`apiKey: TENSORFACTORY_API_KEY` names the environment variable. If that variable is unset or empty, `omp` sends the name
itself as the key.

Every TensorFactory model id contains a slash, so the selector has two (`tensorfactory/qwen/...`). omp's docs match
an exact `provider/modelId` and show selectors with a slash in the model id, but this has not been tried with
TensorFactory.

Replace a placeholder only where it is a whole value. `TENSORFACTORY_API_KEY` contains one and stays as it is.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out

Remove the `tensorfactory` provider from `models.yml`.

## Status

- Not run yet. This config has not run with oh-my-pi.
- Official docs: https://github.com/can1357/oh-my-pi/blob/main/docs/providers.md (checked 2026-12-07)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
