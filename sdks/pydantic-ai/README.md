# Pydantic AI

Use `OpenAIChatModel` with `OpenAICompatibleProvider`. Set `BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY`
from an env var on your server, and set `MODEL` to a chat model id from `GET /v1/models` (see
[the quickstart](../../quickstart/README.md)). The API sends no CORS headers, so run this server side.

```sh
pip install "pydantic-ai-slim[openai]"
```

```python
from pydantic_ai import Agent
from pydantic_ai.models.openai import OpenAIChatModel
from pydantic_ai.providers.openai_compatible import OpenAICompatibleProvider

model = OpenAIChatModel(
    "MODEL",
    provider=OpenAICompatibleProvider("tensorfactory", base_url="BASE_URL", api_key="API_KEY"),
)
agent = Agent(model)
print(agent.run_sync("Say OK.").output)
```

Keep the provider name `tensorfactory` fixed: Pydantic AI records it in each response and uses it to decide which
data from earlier responses goes back to the service.

## Status

Not run yet
Docs: https://pydantic.dev/docs/ai/models/compatible-apis/ (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
