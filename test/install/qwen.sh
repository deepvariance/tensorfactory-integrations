#!/bin/sh
# Installer tests for Qwen Code. Usage: sh test/install/qwen.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { S=$HOME/.qwen/settings.json; }
seed() { mkdir -p "$HOME/.qwen"; cp "$FIX/qwen/settings.json" "$S"; }

new_home; paths; seed
tf qwen
check "our model first" jq_is "$S" '.modelProviders.openai[0].id' deepseek/deepseek-v4.1-flash
check "key named, not stored" jq_is "$S" '.modelProviders.openai[0].envKey' TENSORFACTORY_API_KEY
check "base URL" jq_is "$S" '.modelProviders.openai[0].baseUrl' "file://$HOME/api/v1"
check "our other model next, then the user's" jq_is "$S" '.modelProviders.openai | map(.id) | join(",")' deepseek/deepseek-v4.1-flash,qwen/qwen4-35b-a3b,gpt-5
check "auth type openai" jq_is "$S" .security.auth.selectedType openai
check "default model" jq_is "$S" .model.name deepseek/deepseek-v4.1-flash
check "user's theme kept" jq_is "$S" .ui.theme GitHub
check "key not written" sh -c "! grep -q '$KEY' '$S'"
check "key never printed" no_key_in_output
before=$(snapshot "$S")
tf qwen
check "second run changes nothing" [ "$before" = "$(snapshot "$S")" ]
tf qwen --uninstall
check "uninstall: byte-identical" same "$S" "$FIX/qwen/settings.json"
check "uninstall: nothing of ours left" nothing_left

# Qwen writes its own $version back on start: uninstall still takes out only ours
new_home; paths; seed
tf qwen
jq '. + {"$version": 4}' "$S" > "$HOME/x" && cat "$HOME/x" > "$S"
tf qwen --uninstall
# shellcheck disable=SC2016  # a jq key named $version, not a shell variable
check "edited: Qwen's version kept" jq_is "$S" '.["$version"]' 4
check "edited: user's models back" jq_is "$S" '.modelProviders.openai | map(.id) | join(",")' gpt-5
check "edited: no auth or model left" jq_is "$S" '(.security // "none") + "/" + ((.model // {}).name // "none")' none/none

new_home; paths
tf qwen
tf qwen --uninstall
check "fresh: file removed again" absent "$S"

# the user picked another of our models in Qwen Code: uninstall still takes everything of ours out
new_home; paths; seed
tf qwen
jq '.model.name = "qwen/qwen4-35b-a3b"' "$S" > "$HOME/x" && cat "$HOME/x" > "$S"
tf qwen --uninstall
check "switched to another of ours: none left" jq_is "$S" '[(.modelProviders.openai | map(.id) | join(",")), (.model // {}).name // "none", .security // "none"] | join(" ")' "gpt-5 none none"

# the user adds a model to the same list after setup: uninstall keeps it
new_home; paths; seed
tf qwen
jq '.modelProviders.openai += [{"id": "mine", "envKey": "X"}]' "$S" > "$HOME/x" && cat "$HOME/x" > "$S"
tf qwen --uninstall
check "added model kept" jq_is "$S" '.modelProviders.openai | map(.id) | join(",")' "gpt-5,mine"

# a key that was null before setup comes back as null
new_home; paths
mkdir -p "$HOME/.qwen"; printf '{"model": {"name": null}}\n' > "$S"
tf qwen
jq '.ui = {}' "$S" > "$HOME/x" && cat "$HOME/x" > "$S"
tf qwen --uninstall
check "null restored" jq_is "$S" '.model | has("name") and .name == null' true

done_tests
