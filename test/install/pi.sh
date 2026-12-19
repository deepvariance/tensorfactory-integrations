#!/bin/sh
# Installer tests for Pi. Usage: sh test/install/pi.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { D=$HOME/.pi/agent; M=$D/models.json; S=$D/settings.json; }
seed() { mkdir -p "$D"; cp "$FIX/pi/models.json" "$FIX/pi/settings.json" "$D/"; }

new_home; paths; seed
tf pi
check "provider speaks chat completions" jq_is "$M" .providers.tensorfactory.api openai-completions
check "key read by a command, not stored" jq_is "$M" .providers.tensorfactory.apiKey "!cat '$CONF/tensorfactory/api_key'"
check "the command gives the key" [ "$(sh -c "$(jq -r '.providers.tensorfactory.apiKey | ltrimstr("!")' "$M")")" = "$KEY" ]
check "model and context" jq_is "$M" '.providers.tensorfactory.models[0] | "\(.id) \(.contextWindow)"' "deepseek/deepseek-v4.1-flash 32768"
check "user's provider kept" jq_is "$M" .providers.ollama.apiKey ollama
check "default provider" jq_is "$S" .defaultProvider tensorfactory
check "default model" jq_is "$S" .defaultModel deepseek/deepseek-v4.1-flash
check "user's theme kept" jq_is "$S" .theme dark
check "key never printed" no_key_in_output
before=$(snapshot "$M" "$S")
tf pi
check "second run changes nothing" [ "$before" = "$(snapshot "$M" "$S")" ]
tf pi --uninstall
check "uninstall: models.json byte-identical" same "$M" "$FIX/pi/models.json"
check "uninstall: settings.json byte-identical" same "$S" "$FIX/pi/settings.json"
check "uninstall: nothing of ours left" nothing_left

# Switching providers changes both parts of the default, including when they selected the same model elsewhere.
new_home; paths; seed
tf pi
jq '.defaultProvider = "ollama" | .defaultModel = "llama3"' "$S" > "$HOME/x" && cat "$HOME/x" > "$S"
tf pi --uninstall
check "switched: keep the new provider" jq_is "$S" .defaultProvider ollama
check "switched: keep the new model" jq_is "$S" .defaultModel llama3

# Pi saved a different setting after setup: our provider goes, the user's old default comes back, their edit stays
new_home; paths; seed
tf pi
jq '.quietStartup = true' "$S" > "$HOME/x" && cat "$HOME/x" > "$S"
tf pi --uninstall
check "edited: old default back" jq_is "$S" .defaultModel claude-sonnet-5
check "edited: their setting kept" jq_is "$S" .quietStartup true

new_home; paths
tf pi
tf pi --uninstall
check "fresh: models.json removed again" absent "$M"
check "fresh: settings.json removed again" absent "$S"

done_tests
