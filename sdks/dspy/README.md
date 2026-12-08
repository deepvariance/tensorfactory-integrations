# DSPy

Put `openai/` in front of the model id and give an `api_base` that ends in `/v1`. Set `BASE_URL` to
`https://api.tensorfactory.ai/v1`, read `API_KEY` from an env var on your server, and set `MODEL` to a chat model id from
`GET /v1/models` (see [the quickstart](../../quickstart/README.md)). The API sends no CORS headers, so run this server
side.

```sh
pip install dspy
```

```python
import dspy

lm = dspy.LM("openai/MODEL", api_base="BASE_URL", api_key="API_KEY")
dspy.configure(lm=lm)
print(lm("Say OK."))
```

## Status

Not run yet
Docs: https://dspy.ai/current/getting-started/installation/ (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
