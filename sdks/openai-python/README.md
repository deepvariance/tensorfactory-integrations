# OpenAI Python SDK

Set `BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY` from an env var on your server, and set `MODEL` to a
chat model id from `GET /v1/models` (see [the quickstart](../../quickstart/README.md)). The API sends no CORS headers,
so run this server side.

```sh
pip install openai
```

```python
from openai import OpenAI

client = OpenAI(base_url="BASE_URL", api_key="API_KEY")

chat = client.chat.completions.create(
    model="MODEL",
    messages=[{"role": "user", "content": "Say OK."}],
)
print(chat.choices[0].message.content)

resp = client.responses.create(model="MODEL", input="Say OK.")
print(resp.output_text)
```

The TensorFactory docs document both routes. `/v1/responses` takes function tools only, stores nothing (send the
whole conversation each time), and answers 400 to hosted tools such as `web_search`, and to `previous_response_id`,
`conversation`, `background` and `item_reference`
([reference](https://tensorfactory.ai/docs/reference/api/operations/createresponse/)). Without `max_tokens` (or
`max_output_tokens`) a call may write up to 4,096 tokens. With `stream=True` on chat, add
`stream_options={"include_usage": True}` to get token counts in the last chunk.

## Status

Not run yet
Docs: https://github.com/openai/openai-python (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
