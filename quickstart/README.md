Not run yet
Docs: https://tensorfactory.ai/docs/ (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/

# Quickstart: the TensorFactory API

You need three values. Every config in this repo uses them as placeholders.

| Placeholder | Value |
|---|---|
| `BASE_URL` | `https://api.tensorfactory.ai/v1` |
| `API_KEY` | your key (`tf_...`), from API keys in the console |
| `MODEL` | a chat model id from `GET /v1/models` |

Send the key as `Authorization: Bearer $TENSORFACTORY_API_KEY`. The API sends no CORS headers, so call it from
your server or a local tool, and keep the key out of browser code.

## Pick a model

```sh
curl https://api.tensorfactory.ai/v1/models
```

The list needs no key and has OpenAI's `data` array. Chat models are the entries with `context_length` and
`capabilities` (tools, json_schema, context, inputs). Type the `id` into your tool, and use its `context_length` as
`CONTEXT_TOKENS` where a tool asks for one. On 2026-12-07 it listed 22 models, 12 of them chat models, all with
tools, and contexts from 32,768 to 1,048,576 tokens. Prices are on https://tensorfactory.ai/docs/account/pricing/.

## Test it

```sh
export TENSORFACTORY_API_KEY=API_KEY

# Chat Completions (OpenAI format, streaming supported)
curl https://api.tensorfactory.ai/v1/chat/completions \
  -H "Authorization: Bearer $TENSORFACTORY_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "MODEL", "messages": [{"role": "user", "content": "Hello"}]}'

# Responses (OpenAI format, for clients that speak only it, such as Codex CLI)
curl https://api.tensorfactory.ai/v1/responses \
  -H "Authorization: Bearer $TENSORFACTORY_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "MODEL", "input": "Hello"}'
```

OpenAI's SDKs work with `base_url="https://api.tensorfactory.ai/v1"`.

## What to know

- **Credit:** TensorFactory is prepaid. New accounts start at $0, so add credit before your first call. With no
  credit a call gets `402 insufficient_credit`. Failed or cancelled calls cost nothing.
  (https://tensorfactory.ai/docs/account/billing/)
- **Responses:** billed like chat. Function tools only. Hosted tools such as `web_search` and `file_search`,
  `previous_response_id`, `conversation`, `background` and `item_reference` items get 400. Nothing is stored, so
  send the whole conversation each time. In Codex CLI, set `web_search = "disabled"` in `config.toml`.
  (https://tensorfactory.ai/docs/reference/api/operations/createresponse/)
- **Anthropic Messages:** no `/v1/messages` operation is in the API reference on 2026-12-07
  (https://tensorfactory.ai/docs/reference/api/).
- **Limits:** without `max_tokens` (or `max_output_tokens` on Responses) a call may write up to 4,096 tokens. `n` is
  1. A chat body is up to 1 MiB. A call waits up to 15 minutes for its model to start, then answers
  `503 model_starting`, uncharged. To avoid holding the connection, send a non-streaming chat with
  `Prefer: respond-async` and fetch the answer with `GET /v1/chat/completions/{id}`.
  (https://tensorfactory.ai/docs/reference/limits/, https://tensorfactory.ai/docs/guides/serverless/)

Using AntSeed instead? See [antseed.md](antseed.md).
