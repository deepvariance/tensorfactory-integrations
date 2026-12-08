#!/bin/sh
# Installer tests for OpenClaw. Usage: sh test/install/openclaw.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { D=$HOME/.openclaw; F=$D/openclaw.json; }
fails() { ! sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; }
says() { grep -q "$1" "$HOME/out"; }

new_home; paths; mkdir -p "$D"; cp "$FIX/openclaw/openclaw.json" "$F"
tf openclaw
M=$(jq -r '.models.providers.tensorfactory.models[0].id' "$F")
check "a model is set" [ -n "$M" ] && [ "$M" != null ]
check "chat completions" jq_is "$F" .models.providers.tensorfactory.api openai-completions
check "base URL" jq_is "$F" .models.providers.tensorfactory.baseUrl "$TENSORFACTORY_BASE_URL"
# shellcheck disable=SC2016
check "key from the environment" jq_is "$F" .models.providers.tensorfactory.apiKey '${TENSORFACTORY_API_KEY}'
check "default model" jq_is "$F" .agents.defaults.model.primary "tensorfactory/$M"
check "user's provider kept" jq_is "$F" .models.providers.ollama.api openai-completions
check "user's workspace kept" jq_is "$F" .agents.defaults.workspace /w
check "says to export the key" says 'export TENSORFACTORY_API_KEY'
check "key never printed" no_key_in_output
tf openclaw --uninstall
check "uninstall: byte-identical" same "$F" "$FIX/openclaw/openclaw.json"
check "uninstall: nothing of ours left" nothing_left

new_home; paths
tf openclaw
tf openclaw --uninstall
check "fresh: removed again" absent "$F"

new_home; paths; mkdir -p "$D"; printf '// mine\n{ agents: {} }\n' > "$F"; cp "$F" "$HOME/f0"
fails openclaw
check "JSON5 file: refused" says "isn't plain JSON"
check "JSON5 file: untouched" same "$F" "$HOME/f0"

done_tests
