# LlamaIndex

Use `OpenAILike` with `is_chat_model=True`. Its default is False, which calls the completion endpoint instead
of chat. Set `BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY` from an env var on your server, set `MODEL` to
a chat model id from `GET /v1/models`, and `CONTEXT_TOKENS` to that model's `context_length` (see
[the quickstart](../../quickstart/README.md)). The API sends no CORS headers, so run this server side.

```sh
pip install llama-index-llms-openai-like
```

```python
from llama_index.llms.openai_like import OpenAILike

llm = OpenAILike(
    model="MODEL",
    api_base="BASE_URL",
    api_key="API_KEY",
    is_chat_model=True,
    is_function_calling_model=True,
    context_window=CONTEXT_TOKENS,
)
print(llm.complete("Say OK."))
```

`is_function_calling_model` also defaults to False (no tools), and `context_window` defaults to 3,900 tokens.

## Status

Not run yet
Docs: https://developers.llamaindex.ai/python/framework-api-reference/llms/openai_like/ (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
