# LiteLLM

Put `openai/` in front of the model id so LiteLLM calls `/chat/completions`, and give an `api_base` that ends in
`/v1`. Set `BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY` from an env var on your server, and set `MODEL`
to a chat model id from `GET /v1/models` (see [the quickstart](../../quickstart/README.md)). The API sends no CORS
headers, so run this server side.

```sh
pip install litellm
```

```python
from litellm import completion

r = completion(
    model="openai/MODEL",
    api_base="BASE_URL",
    api_key="API_KEY",
    messages=[{"role": "user", "content": "Say OK."}],
)
print(r.choices[0].message.content)
```

For the LiteLLM proxy, the same three values go in `config.yaml`:

```yaml
model_list:
  - model_name: MODEL
    litellm_params:
      model: openai/MODEL
      api_base: BASE_URL
      api_key: API_KEY
```

## Status

Not run yet
Docs: https://docs.litellm.ai/docs/providers/openai_compatible (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
