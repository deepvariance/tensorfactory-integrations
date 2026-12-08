# Factory Droid

Droid calls TensorFactory's Chat Completions API through its `generic-chat-completion-api` provider.

## Set it up

Add the entry in [settings.json](settings.json) to the `customModels` array in `~/.factory/settings.json`. Then
`export TENSORFACTORY_API_KEY=<your key>`; Droid reads `${TENSORFACTORY_API_KEY}` from the environment. Pick the model
under Custom Models in `/model`.

- `BASE_URL`: `https://api.tensorfactory.ai/v1`
- `MODEL`: a chat model id from `GET https://api.tensorfactory.ai/v1/models`
- `MAX_OUTPUT_TOKENS`: the answer cap you want, as a plain number. The model list gives no output limit; the API writes
  up to 4,096 tokens when a call sends none.
- `CONTEXT_TOKENS`: that model's `context_length` minus `MAX_OUTPUT_TOKENS`, as a plain number. Factory says to subtract
  the output when the provider's window counts it. TensorFactory's docs do not say whether it does, so subtracting is
  the safe choice.

Droid starts compacting at its compaction token limit, 250,000 by default, and Factory says to keep that limit below
`maxContextLimit`. For a model with a smaller window, lower it in `/settings` (Default compaction token limit) or with
`compactionTokenLimit` in `settings.json`.

Edit `settings.json`, not the legacy `config.json`: Droid copies `config.json` models once and then ignores edits there.
Custom models show in the Droid CLI and desktop app only.

Replace a placeholder only where it is a whole value. `TENSORFACTORY_API_KEY` contains one and stays as it is.

Chat is paid per call: add credit in the console first (https://tensorfactory.ai/docs/account/billing/).

## Take it out

Remove the entry from `customModels`.

## Status

- Not run yet. This config was assembled from Factory's field list and has not been parsed or run by Droid.
- Official docs: https://docs.factory.com/cli/byok/overview (checked 2026-12-07; it now redirects to https://docs.factory.com/model-independence/byok)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
