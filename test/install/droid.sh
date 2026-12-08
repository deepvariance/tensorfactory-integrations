#!/bin/sh
# Installer tests for Factory Droid. Usage: sh test/install/droid.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { D=$HOME/.factory; F=$D/settings.json; }
ours() { jq -c '[.customModels[] | select(.provider == "generic-chat-completion-api" and (.baseUrl | startswith("file:")))]' "$F"; }

new_home; paths; mkdir -p "$D"; cp "$FIX/droid/settings.json" "$F"
tf droid
check "one entry of ours" [ "$(ours | jq length)" = 1 ]
check "chat completions" [ "$(ours | jq -r '.[0].provider')" = generic-chat-completion-api ]
# shellcheck disable=SC2016
check "key from the environment" [ "$(ours | jq -r '.[0].apiKey')" = '${TENSORFACTORY_API_KEY}' ]
check "window leaves room for the answer" [ "$(ours | jq -r '.[0] | "\(.maxContextLimit) \(.maxOutputTokens)"')" = "24576 8192" ]
check "compaction below the window" jq_is "$F" .compactionTokenLimit 19660
check "user's model kept" jq_is "$F" '.customModels[0].model' llama3
check "user's default kept" jq_is "$F" .model claude-sonnet-5
check "says where to pick it" grep -q 'Custom Models' "$HOME/out"
check "key never printed" no_key_in_output
before=$(snapshot "$F")
tf droid
check "second run changes nothing" [ "$before" = "$(snapshot "$F")" ]
tf droid --uninstall
check "uninstall: byte-identical" same "$F" "$FIX/droid/settings.json"
check "uninstall: nothing of ours left" nothing_left

# the user adds a model after setup: ours goes, theirs stays
new_home; paths; mkdir -p "$D"; cp "$FIX/droid/settings.json" "$F"
tf droid
jq '.customModels += [{model: "later", provider: "anthropic"}]' "$F" > "$HOME/x" && cat "$HOME/x" > "$F"
tf droid --uninstall
check "edited: ours gone" [ "$(ours | jq length)" = 0 ]
check "edited: theirs kept" jq_is "$F" '[.customModels[].model] | join(",")' llama3,later
check "edited: compaction limit back to unset" jq_is "$F" 'has("compactionTokenLimit")' false

# a compaction limit of their own is left alone
new_home; paths; mkdir -p "$D"; printf '{"compactionTokenLimit": 12000}\n' > "$F"
tf droid
check "own compaction limit kept" jq_is "$F" .compactionTokenLimit 12000

new_home; paths
tf droid
tf droid --uninstall
check "fresh: removed again" absent "$F"

# a small window is refused before anything is written
new_home; paths
jq '.items |= map(if .kind == "language" then . + {context_length: 8192} else . end)' "$FIX/api/models.json" > "$HOME/api/v1/models"
if sh "$SCRIPT" droid > "$HOME/out" 2>&1; then fail "small window: refused" "it ran"; else ok "small window: refused"; fi
check "small window: nothing written" absent "$F"

done_tests
