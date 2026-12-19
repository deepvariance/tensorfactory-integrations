#!/bin/sh
# Installer tests for Zed (settings.json is JSONC: the block goes in as marked text). Usage: sh test/install/zed.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

# JSON with the comments stripped, to check what Zed would read
read_jsonc() { sed 's#^[[:space:]]*//.*##' "$1" | tr -d '\n' | sed 's/,[[:space:]]*}/}/g; s/,[[:space:]]*]/]/g'; }

new_home; F=$CONF/zed/settings.json
mkdir -p "$CONF/zed"; cp "$FIX/zed/settings.json" "$CONF/zed/"
tf zed
read_jsonc "$F" > "$HOME/z.json"
check "result still parses" jq -e . "$HOME/z.json" > /dev/null
check "provider url" jq_is "$HOME/z.json" .language_models.openai_compatible.tensorfactory.api_url "file://$HOME/api/v1"
check "model listed" jq_is "$HOME/z.json" '.language_models.openai_compatible.tensorfactory.available_models[0].name' deepseek/deepseek-v4.1-flash
check "agent default model" jq_is "$HOME/z.json" .agent.default_model.provider tensorfactory
check "user's settings kept" jq_is "$HOME/z.json" .ui_font_size 16
check "key not written to settings" sh -c "! grep -q '$KEY' '$F'"
check "key never printed" no_key_in_output
before=$(snapshot "$F")
tf zed
check "second run changes nothing" [ "$before" = "$(snapshot "$F")" ]
tf zed --uninstall
check "uninstall: byte-identical" same "$F" "$FIX/zed/settings.json"
check "uninstall: nothing of ours left" nothing_left

# an existing language_models section is refused untouched
new_home; F=$CONF/zed/settings.json
mkdir -p "$CONF/zed"; printf '{\n  "language_models": {}\n}\n' > "$CONF/zed/settings.json"
cp "$CONF/zed/settings.json" "$HOME/orig"
if sh "$SCRIPT" zed > "$HOME/out" 2>&1; then fail "language_models refused" "it ran"; else ok "language_models refused"; fi
check "left untouched" same "$CONF/zed/settings.json" "$HOME/orig"

# no settings file yet
new_home; F=$CONF/zed/settings.json
tf zed
read_jsonc "$CONF/zed/settings.json" > "$HOME/z.json"
check "fresh: new file parses" jq -e .language_models "$HOME/z.json" > /dev/null
tf zed --uninstall
check "fresh: file removed again" absent "$CONF/zed/settings.json"

# the user edits elsewhere in the file after setup: our block goes, their edit stays
new_home; F=$CONF/zed/settings.json
mkdir -p "$CONF/zed"; cp "$FIX/zed/settings.json" "$CONF/zed/"
tf zed
sed 's/"ui_font_size": 16/"ui_font_size": 18/' "$F" > "$HOME/x" && cat "$HOME/x" > "$F"
tf zed --uninstall
check "edited: our block gone" sh -c "! grep -q tensorfactory '$F'"
check "edited: their change kept" grep -q '"ui_font_size": 18' "$F"

# the end marker was deleted by hand: uninstall leaves the file alone instead of cutting to the end
new_home; F=$CONF/zed/settings.json
mkdir -p "$CONF/zed"; cp "$FIX/zed/settings.json" "$CONF/zed/"
tf zed
grep -v '<<< tensorfactory' "$F" > "$HOME/x"; cat "$HOME/x" > "$F"; cp "$F" "$HOME/broken"
if sh "$SCRIPT" zed --uninstall > "$HOME/out" 2>&1; then fail "broken block refused" "it ran"; else ok "broken block refused"; fi
check "broken block: file left as it is" same "$F" "$HOME/broken"
check "broken block: user told" grep -q "isn't intact" "$HOME/out"

# the end marker moved above the begin marker: still left alone
new_home; F=$CONF/zed/settings.json
mkdir -p "$CONF/zed"; cp "$FIX/zed/settings.json" "$CONF/zed/"
tf zed
{ grep -F '<<< tensorfactory' "$F"; grep -vF '<<< tensorfactory' "$F"; } > "$HOME/x"; cat "$HOME/x" > "$F"; cp "$F" "$HOME/broken"
if sh "$SCRIPT" zed --uninstall > "$HOME/out" 2>&1; then fail "misordered markers refused" "it ran"; else ok "misordered markers refused"; fi
check "markers out of order: file left as it is" same "$F" "$HOME/broken"
check "markers out of order: user told" grep -q "isn't intact" "$HOME/out"

# the model list gives the context size: Zed uses it
new_home; F=$CONF/zed/settings.json
jq '.items |= map(if .id == "deepseek/deepseek-v4.1-flash" then .capabilities = {tools: true, context: 131072} else . end)' \
  "$FIX/api/models.json" > "$HOME/api/v1/models"
tf zed
read_jsonc "$F" > "$HOME/z.json"
check "context from the model list" jq_is "$HOME/z.json" '.language_models.openai_compatible.tensorfactory.available_models[0].max_tokens' 131072

# the final /v1/models shape: context_length on the entry, capabilities.tools; a model without tools is passed over
new_home; F=$CONF/zed/settings.json
cp "$FIX/api/models-final.json" "$HOME/api/v1/models"
tf zed
read_jsonc "$F" > "$HOME/z.json"
check "final shape: tool-capable model picked" jq_is "$HOME/z.json" '.language_models.openai_compatible.tensorfactory.available_models[0].name' qwen/qwen4-35b-a3b
check "final shape: context_length used" jq_is "$HOME/z.json" '.language_models.openai_compatible.tensorfactory.available_models[0].max_tokens' 40960

done_tests
