# OpenAI JavaScript / TypeScript SDK

Set `BASE_URL` to `https://api.tensorfactory.ai/v1`, read `API_KEY` from an env var on your server, and set `MODEL` to a
chat model id from `GET /v1/models` (see [the quickstart](../../quickstart/README.md)). The API sends no CORS headers,
so run this on a server, never in the browser.

```sh
npm install openai
```

```ts
import OpenAI from "openai";

const client = new OpenAI({ baseURL: "BASE_URL", apiKey: "API_KEY" });

const chat = await client.chat.completions.create({
  model: "MODEL",
  messages: [{ role: "user", content: "Say OK." }],
});
console.log(chat.choices[0].message.content);

const resp = await client.responses.create({ model: "MODEL", input: "Say OK." });
console.log(resp.output_text);
```

The TensorFactory docs document both routes. `/v1/responses` takes function tools only, stores nothing (send the
whole conversation each time), and answers 400 to hosted tools such as `web_search`, and to `previous_response_id`,
`conversation`, `background` and `item_reference`
([reference](https://tensorfactory.ai/docs/reference/api/operations/createresponse/)). Without `max_tokens` (or
`max_output_tokens`) a call may write up to 4,096 tokens.

## Status

Not run yet
Docs: https://github.com/openai/openai-node (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
