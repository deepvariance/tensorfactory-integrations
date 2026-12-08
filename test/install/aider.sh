#!/bin/sh
# Installer tests for Aider. Usage: sh test/install/aider.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { C=$HOME/.aider.conf.yml; M=$HOME/.aider.model.metadata.json; E=$CONF/tensorfactory/aider.env; }
seed() { cp "$FIX/aider/aider.conf.yml" "$C"; cp "$FIX/aider/model.metadata.json" "$M"; }

new_home; paths; seed
tf aider
check "model with the openai/ prefix" grep -q '^model: openai/deepseek/deepseek-v4.1-flash$' "$C"
check "base URL set" grep -q "^openai-api-base: file://$HOME/api/v1\$" "$C"
check "env-file points at our key file" grep -q "^env-file: $E\$" "$C"
check "user's settings kept" grep -q '^dark-mode: true$' "$C"
check "env file holds the key" grep -q "^OPENAI_API_KEY=$KEY\$" "$E"
check "env file is private" [ -n "$(find "$E" -perm 600)" ]
check "context in the metadata" jq_is "$M" '.["openai/deepseek/deepseek-v4.1-flash"].max_input_tokens' 32768
check "user's metadata kept" jq_is "$M" '.["openai/other"].max_input_tokens' 1000
check "key not in the config" sh -c "! grep -q '$KEY' '$C'"
check "key never printed" no_key_in_output
before=$(snapshot "$C" "$M" "$E")
tf aider
check "second run changes nothing" [ "$before" = "$(snapshot "$C" "$M" "$E")" ]
tf aider --uninstall
check "uninstall: config byte-identical" same "$C" "$FIX/aider/aider.conf.yml"
check "uninstall: metadata byte-identical" same "$M" "$FIX/aider/model.metadata.json"
check "uninstall: env file gone" absent "$E"
check "uninstall: nothing of ours left" nothing_left

# prices from the model list go into the metadata
new_home; paths
jq '.items |= map(if .id == "deepseek/deepseek-v4.1-flash" then .price_per_million_tokens_usd = {input: 0.05, output: 0.25} else . end)' \
  "$FIX/api/models.json" > "$HOME/api/v1/models"
tf aider
check "price per token from the list" jq_is "$M" '.["openai/deepseek/deepseek-v4.1-flash"].output_cost_per_token == 2.5e-07' true
tf aider --uninstall
check "fresh: config removed again" absent "$C"
check "fresh: metadata removed again" absent "$M"

# the user already points aider somewhere: refused untouched
new_home; paths
printf 'model: gpt-5\n' > "$C"; cp "$C" "$HOME/orig"
if sh "$SCRIPT" aider > "$HOME/out" 2>&1; then fail "existing model refused" "it ran"; else ok "existing model refused"; fi
check "existing model: left untouched" same "$C" "$HOME/orig"
check "existing model: nothing left" nothing_left

# the user edits the metadata after setup: our entry goes, theirs stays
new_home; paths; seed
tf aider
jq '.["openai/mine"] = {mode: "chat"}' "$M" > "$HOME/x" && cat "$HOME/x" > "$M"
tf aider --uninstall
check "edited: their entry kept" jq_is "$M" '.["openai/mine"].mode' chat
check "edited: our entry gone" jq_is "$M" '.["openai/deepseek/deepseek-v4.1-flash"] // "gone"' gone
check "edited: config restored" same "$C" "$FIX/aider/aider.conf.yml"

# a key path with a # in it is refused: YAML would read it as a comment
new_home; paths
if XDG_CONFIG_HOME="$HOME/a#b" sh "$SCRIPT" aider > "$HOME/out" 2>&1; then fail "path with # refused" "it ran"; else ok "path with # refused"; fi
check "path with #: nothing written" absent "$C"

# the user rotates the key in our env file: uninstall keeps that file and says so
new_home; paths; seed
tf aider
echo 'OPENAI_API_KEY=rotated' > "$E"
tf aider --uninstall
check "edited env file kept" grep -q rotated "$E"
check "edited env file: user told" grep -q "you edited it after setup" "$HOME/out"

# a config without a final line break: our block still starts on its own line
new_home; paths
printf 'dark-mode: true' > "$C"; cp "$C" "$HOME/orig"
tf aider
check "no final newline: user's line intact" grep -q '^dark-mode: true$' "$C"
check "no final newline: our model on its own line" grep -q '^model: openai/' "$C"
tf aider --uninstall
check "no final newline: byte-identical" same "$C" "$HOME/orig"

done_tests
