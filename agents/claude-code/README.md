# Claude Code

Claude Code calls TensorFactory's Messages API (`POST /v1/messages`), billed like chat
([reference](https://tensorfactory.ai/docs/guides/claude-code-models/)). Setup needs Claude Code 2.1.242 or later for the
model list.

Anthropic does not support running Claude Code on other models
(https://code.claude.com/docs/en/llm-gateway). It works, but Anthropic will not help with it.

## Set it up

**[Windows PowerShell](../../docs/install.md#windows)** from the repo root: `.\install.ps1 claude`.
Setup edits `%USERPROFILE%\.claude\settings.json`. Add `--uninstall` to undo it.

**macOS and Linux:**

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- claude
```

Then start `claude` and pick a model with `/model`. The list has every TensorFactory chat model that calls tools and holds
at least 64,000 tokens. Add `--model <id>` to choose the one it starts with.

### What it changes

- `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR`): sends Claude Code to TensorFactory, puts our models in `/model`
  in place of Claude's, and reads the key from `~/.config/tensorfactory/api_key`, so the key is not copied.
- While it is set up, Claude Code uses your TensorFactory credit, not your Claude plan or an Anthropic key, and features
  that need a Claude account, such as Remote Control, are off.
- Claude Code's own names (`opus`, `sonnet`, `haiku`) and its background calls run on the model it starts with.
- Models with a 1M window are marked `[1m]`. Claude Code takes one window for all the others, so it treats them as the
  smallest of them.

### Take it out

```sh
curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- claude --uninstall
```

This puts the file back exactly as it was, also when Claude Code was on another gateway before. If you changed the file
since setup, only the TensorFactory settings come out and your changes stay.

## Through AntSeed

[AntSeed](../../quickstart/antseed.md) runs a buyer on your machine instead of using a TensorFactory key. Set it up first,
then merge the `env` block of [settings.json](settings.json) into `~/.claude/settings.json`:

- `BASE_URL`: the address the AntSeed buyer prints, with no `/v1` (Claude Code adds the path itself)
- `API_KEY`: any non-empty value. Without one, Claude Code refuses to start or asks you to log in
- `MODEL`: the model id from the AntSeed quickstart. Type it; do not pick from `/model`
- `CONTEXT_TOKENS`: that model's context window, in digits (it stays a string in this file)

Replace a placeholder only where it is a whole value. Variable names that contain one, such as `ANTHROPIC_BASE_URL`
or `CLAUDE_CODE_MAX_CONTEXT_TOKENS`, stay as they are. To take it out, remove those keys from the `env` block.

## Status

- Verified on TensorFactory with Claude Code 2.1.340, on the file `install.sh claude` writes: it made a file with its
  own tool, ran its Explore subagent, and answered. A wrong Anthropic key in the shell was not used.
- The installer's file edits are tested in `test/install/claude.sh`.
- Official docs: https://code.claude.com/docs/en/llm-gateway-connect and
  https://code.claude.com/docs/en/settings-reference#modelpicker

[All tools](../../README.md)
