# Anthropic SDK

The Anthropic SDK speaks the Messages API (`/v1/messages`). It is not in the TensorFactory API reference on
2026-12-07, so this guide uses the AntSeed path only. For the direct API, use an
[OpenAI SDK](../openai-python/README.md) instead.

Start the AntSeed buyer as in [Use TensorFactory through AntSeed](../../quickstart/antseed.md). Set `BASE_URL` to the
`ANTHROPIC_BASE_URL` the buyer prints (`http://localhost:<port>`, with no `/v1`), `API_KEY` to any dummy value, and
`MODEL` to an AntSeed model id. The buyer listens on localhost only, so this runs on the same machine.

```sh
pip install anthropic
```

```python
from anthropic import Anthropic

client = Anthropic(base_url="BASE_URL", api_key="API_KEY")
msg = client.messages.create(
    model="MODEL",
    max_tokens=256,
    messages=[{"role": "user", "content": "Say OK."}],
)
print(msg.content[0].text)
```

You can set `ANTHROPIC_BASE_URL` instead of passing `base_url`. New SDK majors (Python `anthropic` 2.0.0 and later)
send the key as `Authorization: Bearer` instead of `X-Api-Key`
([migration guide](https://platform.claude.com/docs/en/api/migration-2026-10-21), checked 2026-12-07).

## Status

Not run yet
Docs: https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python (checked 2026-12-07)
Full guide: https://tensorfactory.ai/docs/guides/serverless/
