#!/bin/sh
# Installer tests for OpenCode. Usage: sh test/install/opencode.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

# an existing config: set up, run twice, take out, byte-identical
new_home; F=$CONF/opencode/opencode.json
mkdir -p "$CONF/opencode"; cp "$FIX/opencode/opencode.json" "$CONF/opencode/"
tf opencode
check "default model is the first popular chat model" jq_is "$F" .model tensorfactory/deepseek/deepseek-v4.1-flash
check "provider points at the endpoint" jq_is "$F" .provider.tensorfactory.options.baseURL "file://$HOME/api/v1"
check "key is a file reference, not the key" jq_is "$F" .provider.tensorfactory.options.apiKey "{file:$CONF/tensorfactory/api_key}"
check "user's own provider kept" jq_is "$F" .provider.ollama.options.baseURL http://localhost:11434/v1
check "key file is private" [ -n "$(find "$CONF/tensorfactory/api_key" -perm 600)" ]
check "key never printed" no_key_in_output
before=$(snapshot "$F" "$CONF/tensorfactory/installs/opencode/manifest")
tf opencode
check "second run changes nothing" [ "$before" = "$(snapshot "$F" "$CONF/tensorfactory/installs/opencode/manifest")" ]
tf opencode --uninstall
check "uninstall: byte-identical" same "$F" "$FIX/opencode/opencode.json"
check "uninstall: nothing of ours left" nothing_left

# the same command again: a model added since comes in, the model it had and the user's edit stay, undo still works
new_home; F=$CONF/opencode/opencode.json
mkdir -p "$CONF/opencode"; cp "$FIX/opencode/opencode.json" "$CONF/opencode/"
tf opencode --model qwen/qwen4-35b-a3b
jq '.theme = "nord"' "$F" > "$HOME/x" && cat "$HOME/x" > "$F"
jq '.items += [{id: "acme/new-1", kind: "language"}]' "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "again: the new model is in" jq_is "$F" '.provider.tensorfactory.models | has("acme/new-1")' true
check "again: keeps the model it had" jq_is "$F" .model tensorfactory/qwen/qwen4-35b-a3b
check "again: their edit kept" jq_is "$F" .theme nord
tf opencode --model acme/new-1
check "again with --model: starts with it" jq_is "$F" .model tensorfactory/acme/new-1
tf opencode --uninstall
check "again: undo gives the old file and their edit" [ "$(jq -cS 'del(.theme)' "$F")" = "$(jq -cS 'del(.theme)' "$FIX/opencode/opencode.json")" ]
check "again: nothing of ours left" nothing_left

# no config at all: the file goes away again
new_home; F=$CONF/opencode/opencode.json
tf opencode --model qwen/qwen4-35b-a3b
check "--model wins" jq_is "$CONF/opencode/opencode.json" .model tensorfactory/qwen/qwen4-35b-a3b
tf opencode --uninstall
check "fresh: file removed again" absent "$CONF/opencode/opencode.json"
check "fresh: nothing of ours left" nothing_left

# the user edits the file after setup: only our keys go, their edit stays
new_home; F=$CONF/opencode/opencode.json
mkdir -p "$CONF/opencode"; cp "$FIX/opencode/opencode.json" "$CONF/opencode/"
tf opencode
jq '.theme = "nord"' "$F" > "$HOME/x" && cat "$HOME/x" > "$F"
tf opencode --uninstall
check "edited: their change kept" jq_is "$F" .theme nord
check "edited: our provider gone" jq_is "$F" '.provider.tensorfactory // "gone"' gone
check "edited: old model back" jq_is "$F" .model anthropic/claude-sonnet-4-5

# a JSONC file with comments is refused untouched
new_home; F=$CONF/opencode/opencode.json
mkdir -p "$CONF/opencode"; printf '{\n  // mine\n  "theme": "x"\n}\n' > "$CONF/opencode/opencode.jsonc"
cp "$CONF/opencode/opencode.jsonc" "$HOME/orig"
if sh "$SCRIPT" opencode > "$HOME/out" 2>&1; then fail "jsonc refused" "it ran"; else ok "jsonc refused"; fi
check "jsonc left untouched" same "$CONF/opencode/opencode.jsonc" "$HOME/orig"

# the list marks which models call tools: a popular model without tools is passed over
new_home; F=$CONF/opencode/opencode.json
jq '.items |= map(if .id == "deepseek/deepseek-v4.1-flash" then .capabilities = {tools: false} elif .id == "qwen/qwen4-35b-a3b" then .capabilities = {tools: true} else . end)' \
  "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "tool-capable model preferred" jq_is "$F" .model tensorfactory/qwen/qwen4-35b-a3b

# once contexts are listed, the default holds at least 64,000 tokens: a popular model with 32,768 is passed over
new_home; F=$CONF/opencode/opencode.json
jq '.items |= map(if .id == "deepseek/deepseek-v4.1-flash" then .context_length = 32768 elif .id == "qwen/qwen4-35b-a3b" then .context_length = 262144 else . end)' \
  "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "roomy context preferred" jq_is "$F" .model tensorfactory/qwen/qwen4-35b-a3b

# each model's size, and none for a model the list gives no size for. The same in the config shape with "providers"
new_home; F=$CONF/opencode/opencode.json
mkdir -p "$CONF/opencode"; printf '{"providers":{}}\n' > "$F"
jq '.items += [{id: "acme/small", kind: "language", context_length: 32768}, {id: "acme/mid", kind: "language", context_length: 131072},
    {id: "acme/long", kind: "language", context_length: 1048576}]' "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "sizes: context and answer" jq_is "$F" \
  '.providers.tensorfactory.models | [."acme/small", ."acme/mid", ."acme/long"] | map(.limit | "\(.context) \(.output)") | join(", ")' \
  '32768 8192, 131072 19660, 1048576 32000'
check "sizes: name kept" jq_is "$F" '.providers.tensorfactory.models."acme/mid".name' acme/mid
check "sizes: the list gives none, so no limit" jq_is "$F" '.providers.tensorfactory.models."qwen/qwen4-35b-a3b" | tojson' '{"name":"qwen/qwen4-35b-a3b"}'

# the list can't be read: --model still sets up that one model, with no guessed size
new_home; F=$CONF/opencode/opencode.json
rm "$HOME/api/v1/models"
tf opencode --model acme/long
check "no list: that one model, no size" jq_is "$F" '.provider.tensorfactory.models | tojson' '{"acme/long":{"name":"acme/long"}}'

# with only small contexts listed, the first popular one is still the default
new_home; F=$CONF/opencode/opencode.json
jq '.items |= map(if .kind == "language" then .context_length = 32768 else . end)' "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "small contexts only: the first popular one" jq_is "$F" .model tensorfactory/deepseek/deepseek-v4.1-flash

# a chat model that is coming soon is never the default
new_home; F=$CONF/opencode/opencode.json
jq '.items |= map(if .id == "deepseek/deepseek-v4.1-flash" then .status = "soon" else . end)' "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "coming soon passed over" jq_is "$F" .model tensorfactory/qwen/qwen4-35b-a3b

# capabilities.tools decides when both flags are there, as in the VS Code CLI
new_home; F=$CONF/opencode/opencode.json
jq '.items |= map(if .id == "deepseek/deepseek-v4.1-flash" then .capabilities = {tools: false} | .tools = true elif .id == "qwen/qwen4-35b-a3b" then .capabilities = {tools: true} else . end)' \
  "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "capabilities.tools wins" jq_is "$F" .model tensorfactory/qwen/qwen4-35b-a3b

# an OpenAI-shaped list ({data: [...]}) works too: with no tools flag, the first chat model on it
new_home; F=$CONF/opencode/opencode.json
jq '{data: [.items[] | select(.kind == "language")]}' "$FIX/api/models.json" > "$HOME/api/v1/models"
tf opencode
check "OpenAI-shaped list" jq_is "$F" .model tensorfactory/deepseek/deepseek-v4.1-flash

# a list with no chat model is refused, nothing written
new_home; F=$CONF/opencode/opencode.json
echo '{"items":[{"id":"x","kind":"image"}]}' > "$HOME/api/v1/models"
if sh "$SCRIPT" opencode > "$HOME/out" 2>&1; then fail "no chat model refused" "it ran"; else ok "no chat model refused"; fi
check "no chat model: nothing written" absent "$F"
check "no chat model: key not kept" nothing_left

# a key file the user made stays after uninstall, and gets tightened to 600
new_home; F=$CONF/opencode/opencode.json
mkdir -p "$CONF/tensorfactory"; printf 'own-key' > "$CONF/tensorfactory/api_key"; chmod 644 "$CONF/tensorfactory/api_key"
unset TENSORFACTORY_API_KEY
tf opencode --model qwen/qwen4-35b-a3b
check "user's key tightened" [ -n "$(find "$CONF/tensorfactory/api_key" -perm 600)" ]
tf opencode --uninstall
check "user's key kept" grep -q own-key "$CONF/tensorfactory/api_key"
export TENSORFACTORY_API_KEY=$KEY

# a model id that would break the JSON is refused before anything is written
new_home; F=$CONF/opencode/opencode.json
if sh "$SCRIPT" opencode --model 'x"],"evil":true' > "$HOME/out" 2>&1; then fail "odd model id refused" "it ran"; else ok "odd model id refused"; fi
check "odd model id: nothing written" absent "$F"
check "odd model id: nothing left" nothing_left

# a config symlinked from a dotfiles folder: written through the link, link kept, restored after
new_home; F=$CONF/opencode/opencode.json
mkdir -p "$HOME/dotfiles" "$CONF/opencode"; cp "$FIX/opencode/opencode.json" "$HOME/dotfiles/"; ln -s "$HOME/dotfiles/opencode.json" "$F"
tf opencode
check "symlink kept" [ -L "$F" ]
check "written through the link" jq_is "$HOME/dotfiles/opencode.json" .provider.tensorfactory.name TensorFactory
tf opencode --uninstall
check "symlink still there" [ -L "$F" ]
check "dotfile byte-identical" same "$HOME/dotfiles/opencode.json" "$FIX/opencode/opencode.json"

done_tests
