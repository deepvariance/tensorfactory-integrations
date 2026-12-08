# Claude Code

Claude Code speaks only Anthropic's Messages API. No `/v1/messages` operation is in TensorFactory's
[API reference](https://tensorfactory.ai/docs/reference/api/) on 2026-12-07, so this guide covers the AntSeed path
only: Claude Code talks to the AntSeed buyer on your machine. Set the buyer up first with
[../../quickstart/antseed.md](../../quickstart/antseed.md).

Anthropic does not support routing Claude Code to non-Claude models through any gateway
(https://code.claude.com/docs/en/llm-gateway). It may work, but Anthropic will not help when it does not.

## Set it up

Merge the `env` block of [settings.json](settings.json) into `~/.claude/settings.json`, then start `claude`.

- `BASE_URL`: the address the AntSeed buyer prints, with no `/v1` (Claude Code adds the path itself)
- `API_KEY`: any non-empty value. Without one, Claude Code refuses to start or asks you to log in
- `MODEL`: the model id from the AntSeed quickstart. Type it; do not pick from `/model`
- `CONTEXT_TOKENS`: that model's context window, in digits (it stays a string in this file)

Every model slot (main, opus, sonnet, haiku, fable, subagents, auto mode) points at `MODEL`, so the aliases and defaults
resolve to `MODEL`. A model named in a subagent definition, or one Claude passes when it starts a subagent, still wins over
`CLAUDE_CODE_SUBAGENT_MODEL`. `CLAUDE_CODE_MAX_CONTEXT_TOKENS` tells Claude Code the real window; without it,
Claude Code compacts at the window it assumes for an id it does not know.

`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` turns off nonessential network traffic, including auto-updates, telemetry,
error reporting and `/feedback`. Remove the line if you want those.

Claude Code prints an unrecognized-model notice once per run. That is expected for a non-Claude id.

Replace a placeholder only where it is a whole value. Variable names that contain one, such as `ANTHROPIC_BASE_URL`
or `CLAUDE_CODE_MAX_CONTEXT_TOKENS`, stay as they are.

## Take it out

Remove those keys from the `env` block.

## Note

A Claude Code 2.1.337 agent run through AntSeed, with every slot pinned, passed in TensorFactory's own research on
2026-12-07. It was not a run of this file, so it is not a verification.

## Status

- Not run yet. This config has not run with Claude Code.
- Official docs: https://code.claude.com/docs/en/llm-gateway-connect (checked 2026-12-07)
- TensorFactory guide: none for this path. https://tensorfactory.ai/docs/guides/assistants/claude-code/ adds
  TensorFactory's MCP tools to Claude Code, not a model.

[All tools](../../README.md)
