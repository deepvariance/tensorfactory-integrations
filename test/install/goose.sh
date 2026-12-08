#!/bin/sh
# Installer tests for Goose. Usage: sh test/install/goose.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { P=$CONF/goose/custom_providers/tensorfactory.json; C=$CONF/goose/config.yaml; }

new_home; paths
mkdir -p "$CONF/goose"; cp "$FIX/goose/config.yaml" "$CONF/goose/"
tf goose
check "provider file points at chat completions" jq_is "$P" .base_url "file://$HOME/api/v1/chat/completions"
check "provider reads the key from the env" jq_is "$P" .api_key_env TENSORFACTORY_API_KEY
check "model listed" jq_is "$P" '.models[0].name' deepseek/deepseek-v4.1-flash
check "context defaults to 32768 when the list has none" jq_is "$P" '.models[0].context_limit' 32768
check "default provider set" grep -q '^GOOSE_PROVIDER: tensorfactory$' "$C"
check "model quoted as a string" grep -q '^GOOSE_MODEL: "deepseek/deepseek-v4.1-flash"$' "$C"
check "user's extensions kept" grep -q 'name: developer' "$C"
check "key not written anywhere" sh -c "! grep -rq '$KEY' '$CONF/goose'"
check "key never printed" no_key_in_output
before=$(snapshot "$P" "$C")
tf goose
check "second run changes nothing" [ "$before" = "$(snapshot "$P" "$C")" ]
tf goose --uninstall
check "uninstall: config byte-identical" same "$C" "$FIX/goose/config.yaml"
check "uninstall: provider file removed" absent "$P"
check "uninstall: nothing of ours left" nothing_left

# a default provider already chosen: left alone, the user is told how to switch
new_home; paths
mkdir -p "$CONF/goose"; printf 'GOOSE_PROVIDER: openai\nGOOSE_MODEL: gpt-5\n' > "$C"; cp "$C" "$HOME/orig"
tf goose
check "existing default left alone" same "$C" "$HOME/orig"
check "told how to switch" grep -q 'goose configure' "$HOME/out"
tf goose --uninstall
check "provider file removed again" absent "$P"

done_tests
