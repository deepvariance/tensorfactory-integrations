#!/bin/sh
# Installer tests for Claude Code. Usage: sh test/install/claude.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { D=$HOME/.claude; S=$D/settings.json; }
seed() { mkdir -p "$D"; cp "$FIX/claude/settings.json" "$S"; }
edit() { jq "$1" "$S" > "$HOME/x" && cat "$HOME/x" > "$S"; }
fails() { ! sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; }
# windows: the two chat models with real windows (1M and 262,144 tokens), and one too small for Claude Code
windows() {
  jq '.items |= map(if .id == "deepseek/deepseek-v4.1-flash" then .context_length = 1048576 elif .id == "qwen/qwen4-35b-a3b" then .context_length = 262144 else . end)
    | .items += [{id: "acme/small-1", kind: "language", context_length: 32768}]' "$FIX/api/models.json" > "$HOME/api/v1/models"
}

new_home; paths; seed; windows
tf claude
check "calls go to us, without /v1" jq_is "$S" .env.ANTHROPIC_BASE_URL "file://$HOME/api"
check "key read by a command, not stored" sh -c "! grep -q '$KEY' '$S'"
check "the command gives the key" [ "$(sh -c "$(jq -r .apiKeyHelper "$S")")" = "$KEY" ]
check "a key the shell exports is not used" jq_is "$S" '.env | [.ANTHROPIC_API_KEY, .ANTHROPIC_AUTH_TOKEN] | tojson' '["",""]'
check "starts with the most-run model, 1M window marked" jq_is "$S" .model 'deepseek/deepseek-v4.1-flash[1m]'
check "/model lists ours only, the too small one left out" jq_is "$S" '.modelPicker | [.replaceBuiltInOptions, (.options | map(.model) | join(","))] | map(tostring) | join(" ")' \
  'true deepseek/deepseek-v4.1-flash[1m],qwen/qwen4-35b-a3b'
check "Claude's own names run on the start model" jq_is "$S" \
  '.env | [.ANTHROPIC_DEFAULT_OPUS_MODEL, .ANTHROPIC_DEFAULT_SONNET_MODEL, .ANTHROPIC_DEFAULT_HAIKU_MODEL, .ANTHROPIC_DEFAULT_FABLE_MODEL, .CLAUDE_CODE_AUTO_MODE_MODEL] | unique | join(",")' 'deepseek/deepseek-v4.1-flash[1m]'
check "window of the models under 1M" jq_is "$S" .env.CLAUDE_CODE_MAX_CONTEXT_TOKENS 262144
check "user's settings kept" jq_is "$S" '[.env.FOO, .permissions.allow[0]] | join(" ")' '1 Bash(ls:*)'
check "says how many models it got" grep -q 'set up in claude with 2 models' "$HOME/out"
check "says it replaces the Claude plan" grep -q 'not your Claude plan' "$HOME/out"
check "key never printed" no_key_in_output
before=$(snapshot "$S")
tf claude
check "second run changes nothing" [ "$before" = "$(snapshot "$S")" ]
tf claude --uninstall
check "uninstall: byte-identical" same "$S" "$FIX/claude/settings.json"
check "uninstall: nothing of ours left" nothing_left

# Claude Code saves the model picked with /model, and other settings: ours still go, the old model comes back
new_home; paths; seed; windows
tf claude
edit '.model = "qwen/qwen4-35b-a3b" | .theme = "dark"'
tf claude --uninstall
check "edited: old model back" jq_is "$S" .model opus
check "edited: their setting kept" jq_is "$S" .theme dark
check "edited: nothing of ours left in it" jq_is "$S" '[has("apiKeyHelper"), has("modelPicker"), (.env | tojson)] | map(tostring) | join(" ")' 'false false {"FOO":"1"}'

# the user moved on to another gateway: all of theirs stays
new_home; paths; seed; windows
tf claude
edit '.apiKeyHelper = "their-helper" | .env.ANTHROPIC_BASE_URL = "https://gateway.example" | .model = "theirs"'
tf claude --uninstall
check "switched: their gateway stays" jq_is "$S" '[.apiKeyHelper, .env.ANTHROPIC_BASE_URL, .model] | join(" ")' 'their-helper https://gateway.example theirs'

# already on another provider: switched to us, and theirs comes back, also after a later edit
new_home; paths; seed; windows
edit '.apiKeyHelper = "their-helper" | .env += {ANTHROPIC_BASE_URL: "https://gateway.example", CLAUDE_CODE_USE_BEDROCK: "1",
  ANTHROPIC_CUSTOM_HEADERS: "X-Gateway-Key: theirs", ANTHROPIC_MODEL: "claude-theirs", CLAUDE_CODE_USE_MANTLE: "1"}'
cp "$S" "$HOME/before"
tf claude
check "other provider: switched to us" jq_is "$S" .env.ANTHROPIC_BASE_URL "file://$HOME/api"
check "other provider: its key header, model and switches are off" jq_is "$S" '.env | [.ANTHROPIC_CUSTOM_HEADERS, .ANTHROPIC_MODEL,
  .CLAUDE_CODE_USE_BEDROCK, .CLAUDE_CODE_USE_VERTEX, .CLAUDE_CODE_USE_FOUNDRY, .CLAUDE_CODE_USE_ANTHROPIC_AWS,
  .CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD, .CLAUDE_CODE_USE_MANTLE] | unique | tojson' '[""]'
edit '.theme = "dark"'
tf claude --uninstall
check "other provider: theirs comes back" [ "$(jq -cS 'del(.theme)' "$S")" = "$(jq -cS . "$HOME/before")" ]

new_home; paths; windows
tf claude
tf claude --uninstall
check "fresh: file removed again" absent "$S"
check "fresh: folder removed again" absent "$D"

# its own settings folder
new_home; paths; windows
CLAUDE_CONFIG_DIR=$HOME/elsewhere tf claude
check "CLAUDE_CONFIG_DIR: written there" [ -s "$HOME/elsewhere/settings.json" ]
check "CLAUDE_CONFIG_DIR: not in the home folder" absent "$S"

# a second run after an edit: the /model pick and the edit stay, and no copy of the old file (their token) is left behind
new_home; paths; seed; windows
edit '.env.ANTHROPIC_AUTH_TOKEN = "their-secret"'
tf claude
edit '.model = "qwen/qwen4-35b-a3b" | .theme = "dark"'
tf claude
check "second run: the model picked with /model stays" jq_is "$S" '[.model, .theme] | join(" ")' 'qwen/qwen4-35b-a3b dark'
check "second run: no copy of their old file left" sh -c "! ls -d '$CONF'/tensorfactory-backup.* 2>/dev/null"
tf claude --uninstall
check "second run: undo gives their token back" jq_is "$S" '[.env.ANTHROPIC_AUTH_TOKEN, .model, .theme] | join(" ")' 'their-secret opus dark'

# a second run that fails leaves the setup from before exactly as it was
new_home; paths; seed; windows
tf claude
edit '.theme = "dark"'
(cd "$HOME" && find .claude .config -type f -exec cksum {} + | sort) > "$HOME/was"
check "failed second run: a mistyped model is refused" fails claude --model qwen/qwen4-35b-a3
check "failed second run: it says so" grep -q "I don't know the model" "$HOME/out"
check "failed second run: a model too small is refused" fails claude --model acme/small-1
check "failed second run: says the setup stays" grep -q 'Your setup from before is unchanged' "$HOME/out"
(cd "$HOME" && find .claude .config -type f -exec cksum {} + | sort) > "$HOME/now"
check "failed second run: every file and record as it was" same "$HOME/was" "$HOME/now"
tf claude --uninstall
check "failed second run: undo still works" jq_is "$S" '[.model, .theme] | join(" ")' 'opus dark'

# a settings file with nothing but a line break in it
new_home; paths; windows
mkdir -p "$D"; printf ' \n' > "$S"; cp "$S" "$HOME/before"
tf claude
check "blank file: set up" jq_is "$S" .model 'deepseek/deepseek-v4.1-flash[1m]'
tf claude --uninstall
check "blank file: byte-identical after undo" same "$S" "$HOME/before"
# a model too small for Claude Code's own instructions
new_home; paths; windows
check "small model: refused" fails claude --model acme/small-1
check "small model: nothing written" absent "$S"

done_tests
