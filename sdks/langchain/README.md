# LangChain

Use `ChatOpenAI` from `langchain-openai`. Set `BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY` from an env
var on your server, and set `MODEL` to a chat model id from `GET /v1/models` (see
[the quickstart](../../quickstart/README.md)). The API sends no CORS headers, so run this server side.

```sh
pip install -U langchain-openai
```

```python
from langchain_openai import ChatOpenAI

llm = ChatOpenAI(model="MODEL", base_url="BASE_URL", api_key="API_KEY")
print(llm.invoke("Say OK.").content)
```

`ChatOpenAI` keeps only fields from OpenAI's own spec, so non-standard fields such as `reasoning_content` are dropped.
To get token counts when streaming, pass `stream_usage=True`. LangChain leaves it off by default when `OPENAI_BASE_URL`
is set.

## Status

Not run yet
Docs: https://docs.langchain.com/oss/python/integrations/chat/openai (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
