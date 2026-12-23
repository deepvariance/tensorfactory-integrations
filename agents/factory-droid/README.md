# Factory Droid

Droid calls TensorFactory's Chat Completions API through its `generic-chat-completion-api` provider.

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 droid`.
Setup edits `%USERPROFILE%\.factory\settings.json`. Set `TENSORFACTORY_API_KEY` before starting Droid, then
choose TensorFactory under Custom Models in `/model`. Managed policy can limit custom models.
Add `--uninstall` to undo this setup.

**macOS and Linux:**
```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- droid
```

The script asks for your TensorFactory API key once (or reads `TENSORFACTORY_API_KEY`) and adds every chat model that calls
tools and has more than 16,384 tokens of context. Pick one in Droid. It needs `curl` and `jq`.

## What it changes

- `~/.factory/settings.json`: adds one entry to `customModels`. Its window is the model's context minus 8,192 tokens
  for the answer. When that is under Droid's 250,000-token compaction default and you have set no limit, the script
  sets `compactionTokenLimit` to 80% of the window.

Droid reads the key from `TENSORFACTORY_API_KEY`: the script prints the line to add to your shell profile. Pick the
model under Custom Models in `/model`.

## Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- droid --uninstall
```

This puts each file back exactly as it was. If you changed one of them since setup, only the TensorFactory lines come
out and your changes stay.

## Set it up by hand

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

## Take it out by hand

Remove the entry from `customModels`.

## Status

- Not run yet. The installer's file edits are tested with stand-in files only (`test/install/droid.sh`); Droid itself has not loaded them.
- Official docs: https://docs.factory.com/cli/byok/overview (it now redirects to https://docs.factory.com/model-independence/byok)
- TensorFactory guide: https://tensorfactory.ai/docs/guides/serverless/

[All tools](../../README.md)
