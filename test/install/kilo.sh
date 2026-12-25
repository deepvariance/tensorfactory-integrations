#!/bin/sh
# Installer tests for Kilo Code (the VS Code extension and the kilo CLI share ~/.config/kilo). Usage: sh test/install/kilo.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

new_home
mkdir -p "$CONF/kilo"; cp "$FIX/kilo/kilo.json" "$CONF/kilo/"
F=$CONF/kilo/kilo.json
tf kilo
check "model set" jq_is "$F" .model tensorfactory/deepseek/deepseek-v4.1-flash
check "provider uses the openai-compatible package" jq_is "$F" .provider.tensorfactory.npm @ai-sdk/openai-compatible
check "key is a file reference" jq_is "$F" .provider.tensorfactory.options.apiKey "{file:$CONF/tensorfactory/api_key}"
check "no size on the list: no limit" jq_is "$F" '[.provider.tensorfactory.models[] | has("limit")] | tostring' '[false,false]'
check "user's setting kept" jq_is "$F" .autoupdate true
check "key never printed" no_key_in_output
before=$(snapshot "$F")
tf kilo
check "second run changes nothing" [ "$before" = "$(snapshot "$F")" ]
tf kilo --uninstall
check "uninstall: byte-identical" same "$F" "$FIX/kilo/kilo.json"
check "uninstall: nothing of ours left" nothing_left

new_home
jq '.items |= map(if .kind == "language" then .context_length = 32768 else . end)' "$FIX/api/models.json" > "$HOME/api/v1/models"
tf kilo
check "each model's size" jq_is "$CONF/kilo/kilo.json" '[.provider.tensorfactory.models[].limit | "\(.context) \(.output)"] | unique | join(", ")' "32768 8192"
tf kilo --uninstall
check "fresh: file removed again" absent "$CONF/kilo/kilo.json"

done_tests
