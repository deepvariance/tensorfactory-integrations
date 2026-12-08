# Mastra

Use an AI SDK OpenAI provider with a custom `baseURL`, and call `provider.chat(...)` so it uses Chat Completions. Set
`BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY` from an env var on your server, and set `MODEL` to a chat
model id from `GET /v1/models` (see [the quickstart](../../quickstart/README.md)). The API sends no CORS headers, so
run this server side.

```sh
npm install @mastra/core @ai-sdk/openai
```

```ts
import { createOpenAI } from "@ai-sdk/openai";
import { Agent } from "@mastra/core/agent";

const tensorfactory = createOpenAI({ baseURL: "BASE_URL", apiKey: "API_KEY" });

const agent = new Agent({
  id: "my-agent",
  name: "My Agent",
  instructions: "You are a helpful assistant",
  model: tensorfactory.chat("MODEL"),
});
```

Always pass `apiKey`: if it is undefined, `createOpenAI()` falls back to `OPENAI_API_KEY` and sends that key to
`BASE_URL`.

## Status

Not run yet
Docs: https://mastra.ai/models (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
