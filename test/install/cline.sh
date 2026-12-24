#!/bin/sh
# Installer tests for Cline (the VS Code extension and the cline CLI share ~/.cline/data). Usage: sh test/install/cline.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

seed() { D=$HOME/.cline/data; mkdir -p "$D/settings"; cp "$FIX/cline/providers.json" "$D/settings/"; cp "$FIX/cline/globalState.json" "$FIX/cline/secrets.json" "$D/"; }

new_home; seed
tf cline
P=$D/settings/providers.json
check "provider is openai-compatible" jq_is "$P" '.providers["openai-compatible"].settings.baseUrl' "file://$HOME/api/v1"
check "model set" jq_is "$P" '.providers["openai-compatible"].settings.model' deepseek/deepseek-v4.1-flash
check "key stored for Cline" jq_is "$P" '.providers["openai-compatible"].settings.apiKey' "$KEY"
check "chosen provider switched" jq_is "$P" .lastUsedProvider openai-compatible
check "user's provider kept" jq_is "$P" .providers.anthropic.settings.apiKey user-own-key
check "extension act mode switched" jq_is "$D/globalState.json" .actModeApiProvider openai
check "extension plan model set" jq_is "$D/globalState.json" .planModeOpenAiModelId deepseek/deepseek-v4.1-flash
check "extension key set" jq_is "$D/secrets.json" .openAiApiKey "$KEY"
check "extension's other state kept" jq_is "$D/globalState.json" .welcomeViewCompleted true
check "key never printed" no_key_in_output
# Cline's file says when it was written, to the second
state() { jq 'del(.providers["openai-compatible"].updatedAt)' "$P"; snapshot "$D/globalState.json" "$D/secrets.json"; }
before=$(state)
sleep 1; tf cline
check "second run changes only the time" [ "$before" = "$(state)" ]
tf cline --uninstall
check "uninstall: providers.json byte-identical" same "$P" "$FIX/cline/providers.json"
check "uninstall: globalState.json byte-identical" same "$D/globalState.json" "$FIX/cline/globalState.json"
check "uninstall: secrets.json byte-identical" same "$D/secrets.json" "$FIX/cline/secrets.json"
check "uninstall: nothing of ours left" nothing_left

# Cline never opened: only providers.json is written, and removed again
new_home
tf cline
check "fresh: extension files not created" absent "$HOME/.cline/data/globalState.json"
tf cline --uninstall
check "fresh: providers.json removed again" absent "$HOME/.cline/data/settings/providers.json"

# Cline rewrote its state after setup: our keys go back to the user's old values, theirs stay
new_home; seed
tf cline
jq '.newKeyFromCline = 1' "$D/globalState.json" > "$HOME/x" && cat "$HOME/x" > "$D/globalState.json"
tf cline --uninstall
check "edited: their new key kept" jq_is "$D/globalState.json" .newKeyFromCline 1
check "edited: old provider back" jq_is "$D/globalState.json" .actModeApiProvider anthropic
check "edited: our model id gone" jq_is "$D/globalState.json" '.actModeOpenAiModelId // "gone"' gone

# Cline's extension state has comments: setup stops there and rolls back providers.json too
new_home; seed
printf '// not JSON\n{}\n' > "$D/globalState.json"; cp "$D/globalState.json" "$HOME/gs"
if sh "$SCRIPT" cline > "$HOME/out" 2>&1; then fail "half-done setup fails" "it ran"; else ok "half-done setup fails"; fi
check "rolled back: providers.json as before" same "$D/settings/providers.json" "$FIX/cline/providers.json"
check "rolled back: globalState untouched" same "$D/globalState.json" "$HOME/gs"
check "rolled back: nothing of ours left" nothing_left

done_tests
