# Open WebUI

Open WebUI sends chat requests from its own server, so a Docker install can reach `https://api.tensorfactory.ai` directly.
`/v1/models` also lists image, video and speech models, so add only the chat model you want to the Model IDs allowlist.

## Set it up in the admin panel

1. Open Settings > Connections (admin section) and click Add Connection under the OpenAI API connections.
2. URL: `BASE_URL` (`https://api.tensorfactory.ai/v1`). API Key: `API_KEY` (`tf_...`).
3. Under Model IDs, type `MODEL` (a chat model id from `https://api.tensorfactory.ai/v1/models`, for example
   `qwen/qwen4-35b-a3b`) and click +.
4. Click Verify Connection, then Save. Saving alone does not test the connection.
5. Pick the model in the chat's model selector.

## Or set it with environment variables

Put the lines from [`open-webui.env`](open-webui.env) in the container's environment (`docker run --env-file`, or your
compose file). These are ConfigVar variables: Open WebUI stores them on first launch and ignores later edits to them, so
change the connection in the admin panel after that.

Add credit to your account before the first call: without it the API answers 402 `insufficient_credit`. Limits: https://tensorfactory.ai/docs/reference/limits/

## Status

Not run yet
Docs: https://docs.openwebui.com/getting-started/quick-start/connect-a-provider/starting-with-openai-compatible (checked 2026-12-07)
TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/
