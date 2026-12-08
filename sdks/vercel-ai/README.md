# Vercel AI SDK

Use the OpenAI Compatible provider. Set `BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY` from an env var on
your server, and set `MODEL` to a chat model id from `GET /v1/models` (see [the quickstart](../../quickstart/README.md)).
The API sends no CORS headers, so call it from server code (a route handler or server action), not the browser.

```sh
npm install ai @ai-sdk/openai-compatible
```

```ts
import { createOpenAICompatible } from "@ai-sdk/openai-compatible";
import { generateText } from "ai";

const tensorfactory = createOpenAICompatible({
  name: "tensorfactory",
  baseURL: "BASE_URL",
  apiKey: "API_KEY",
  includeUsage: true,
});

const { text } = await generateText({ model: tensorfactory("MODEL"), prompt: "Say OK." });
console.log(text);
```

`includeUsage: true` adds token counts to streamed answers.

## Status

Not run yet
Docs: https://ai-sdk.dev/providers/openai-compatible-providers (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
