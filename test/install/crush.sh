#!/bin/sh
# Installer tests for Crush. Usage: sh test/install/crush.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { R=$CONF/crush/crushrc; J=$CONF/crush/crush.json; }

# run the crushrc with stand-in commands and print what Crush would be told
run_rc() { bash -c 'provider() { printf "provider %s\n" "$*"; }; model() { printf "model %s\n" "$*"; }; option() { :; }; . "$1"' _ "$1"; }

new_home; paths
mkdir -p "$CONF/crush"; cp "$FIX/crush/crushrc" "$R"
tf crush
run_rc "$R" > "$HOME/rc.out"
check "crushrc runs in bash" bash -n "$R"
check "provider added with the key from the file" grep -q -- "--api-key $KEY\$" "$HOME/rc.out"
check "chat completions provider" grep -q -- '--type completions' "$HOME/rc.out"
check "large model set" grep -q '^model large tensorfactory/deepseek/deepseek-v4.1-flash$' "$HOME/rc.out"
check "user's lines kept" grep -q '^option set auto-update false$' "$R"
check "key not written" sh -c "! grep -q '$KEY' '$R'"
check "key never printed" no_key_in_output
before=$(snapshot "$R")
tf crush
check "second run changes nothing" [ "$before" = "$(snapshot "$R")" ]
tf crush --uninstall
check "uninstall: byte-identical" same "$R" "$FIX/crush/crushrc"
check "uninstall: nothing of ours left" nothing_left

# still on the old crush.json: JSON instead of a new crushrc
new_home; paths
mkdir -p "$CONF/crush"; cp "$FIX/crush/crush.json" "$J"
tf crush
check "legacy: no crushrc created" absent "$R"
check "legacy: provider in JSON" jq_is "$J" .providers.tensorfactory.type openai-compat
check "legacy: key by command" jq_is "$J" .providers.tensorfactory.api_key "\$(cat '$CONF/tensorfactory/api_key')"
check "legacy: large model" jq_is "$J" .models.large.model deepseek/deepseek-v4.1-flash
check "legacy: user's options kept" jq_is "$J" .options.debug false
tf crush --uninstall
check "legacy: byte-identical" same "$J" "$FIX/crush/crush.json"

new_home; paths
tf crush
tf crush --uninstall
check "fresh: crushrc removed again" absent "$R"

done_tests
