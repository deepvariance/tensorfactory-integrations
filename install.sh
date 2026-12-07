#!/bin/sh
# Usage: curl -fsSL <url>/install.sh | sh -s -- <tool> [--uninstall] [--model <id>]
# Sets up a TensorFactory endpoint in one coding tool, or removes it. Tools: see TOOLS below.
# shellcheck disable=SC2016  # the single-quoted strings are jq filters, expanded by jq
set -eu

BASE_URL=${TENSORFACTORY_BASE_URL:-https://tensorfactory.ai/v1}
CONF_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
TF_DIR=$CONF_HOME/tensorfactory
KEY_FILE=$TF_DIR/api_key
TOOLS="opencode cline kilo zed goose aider pi interpreter codex qwen crush"
BEGIN_MARK='>>> tensorfactory (added by install.sh; remove with: install.sh TOOL --uninstall)'
END_MARK='<<< tensorfactory'

say() { printf '%s\n' "$*"; }
die() { printf 'tensorfactory: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
sum_of() { if [ -e "$1" ]; then cksum < "$1" | tr -d ' \t'; else echo absent; fi; }

usage() {
  cat <<EOF
Set up TensorFactory in a coding tool, or take it out again.

  install.sh <tool> [--model <id>]   set it up
  install.sh <tool> --uninstall      put every file back the way it was

Tools: $TOOLS
The API key comes from TENSORFACTORY_API_KEY, or the script asks for it once and keeps it in $KEY_FILE (only you can read it).
EOF
}

# ---------- arguments ----------
TOOL='' MODE=install MODEL=''
while [ $# -gt 0 ]; do
  case $1 in
    --uninstall) MODE=uninstall ;;
    --model) [ $# -ge 2 ] || die "--model needs a model id"; MODEL=$2; shift ;;
    --model=*) MODEL=${1#--model=} ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option $1 (try --help)" ;;
    *) [ -z "$TOOL" ] || die "one tool at a time, please"; TOOL=$1 ;;
  esac
  shift
done
[ -n "$TOOL" ] || { usage; exit 1; }
case " $TOOLS " in *" $TOOL "*) ;; *) die "I don't know '$TOOL' yet. Pick one of: $TOOLS" ;; esac

STATE=$TF_DIR/installs/$TOOL
MANIFEST=$STATE/manifest
TMP=$(mktemp -d "${TMPDIR:-/tmp}/tensorfactory.XXXXXX")
# On any exit: drop temp files, and a key this run saved if no tool ended up set up with it.
# A setup that stops halfway is rolled back, so a failed run leaves every file as it found it.
INSTALLING=''
cleanup() {
  if [ -n "$INSTALLING" ]; then INSTALLING=''; seal; uninstall > /dev/null 2>&1 || true; fi
  rm -rf "$TMP"
  if [ -n "$KEY_CREATED" ] && [ ! -d "$TF_DIR/installs" ]; then drop_key; fi
  rmdir "$TF_DIR" 2>/dev/null || true
}
# The key file is ours only if this script made it (KEY_OWNED marks that); a key the user put there stays.
KEY_CREATED=''
KEY_OWNED=$TF_DIR/.key-made-by-installer
drop_key() { if [ -e "$KEY_OWNED" ]; then rm -f "$KEY_FILE" "$KEY_OWNED"; fi; }
trap cleanup EXIT
trap 'exit 1' INT TERM
umask 077

# ---------- the key ----------
own_key() {  # call before save_key (which runs in a pipe's subshell): note whether this run makes the key file
  mkdir -p "$TF_DIR"
  [ -e "$KEY_FILE" ] || { KEY_CREATED=1; : > "$KEY_OWNED"; }
}
save_key() { [ ! -e "$KEY_FILE" ] || chmod 600 "$KEY_FILE"; cat > "$KEY_FILE"; chmod 600 "$KEY_FILE"; }  # stdin: the key, readable only by you
get_key() {
  if [ -L "$KEY_FILE" ] || { [ -e "$KEY_FILE" ] && [ ! -f "$KEY_FILE" ]; }; then die "$KEY_FILE isn't a plain file, so I won't use it."; fi
  if [ -n "${TENSORFACTORY_API_KEY:-}" ]; then own_key; printf '%s' "$TENSORFACTORY_API_KEY" | save_key; return; fi
  if [ -s "$KEY_FILE" ]; then chmod 600 "$KEY_FILE"; return; fi
  [ -r /dev/tty ] || die "no API key. Set TENSORFACTORY_API_KEY and run me again."
  printf 'Paste your TensorFactory API key (it stays hidden): ' > /dev/tty
  stty -echo < /dev/tty 2>/dev/null || true
  IFS= read -r k < /dev/tty || k=''
  stty echo < /dev/tty 2>/dev/null || true
  printf '\n' > /dev/tty
  [ -n "$k" ] || die "no key given, nothing changed."
  own_key; printf '%s' "$k" | save_key; k=''
}

# The default model: the most-run chat model from /v1/models, else the first chat model listed. Never a fixed list.
# With --model the list is still read, for that model's context and prices; if it can't be, the defaults stand.
CONTEXT='' PRICE_IN='' PRICE_OUT=''
read_models() {
  have curl && have jq || return 1
  { printf 'Authorization: Bearer '; cat "$KEY_FILE"; printf '\n'; } > "$TMP/auth"
  curl -fsS -H "@$TMP/auth" -A "TensorFactory-installer/1" "$BASE_URL/models" > "$TMP/models.json" 2>/dev/null \
    && jq -e 'type == "object"' "$TMP/models.json" > /dev/null 2>&1
}
pick_model() {
  if [ -n "$MODEL" ]; then read_models || return 0
  else
    have curl || die "curl is needed to read the model list (or pass --model <id>)."
    have jq || die "jq is needed to read the model list (or pass --model <id>)."
    read_models || die "couldn't read $BASE_URL/models. Check the key and your connection."
    # Once the list says which models call tools (capabilities.tools, or a flat tools), only those qualify: agents need tools.
    # The context size is context_length, or capabilities.context in older lists.
    # Chat models: kind language or chat in `items`; a plain `data` list has no kind, so a context size marks one.
    MODEL=$(jq -r '
      def tools: (.tools == true) or (try (.capabilities.tools == true) catch false);
      def flagged: has("tools") or ((.capabilities | type) == "object" and (.capabilities | has("tools")));
      def chat: if has("kind") then .kind == "language" or .kind == "chat"
        else .context_length != null or (try (.capabilities.context != null) catch false) end;
      [(.items // .data // [])[] | objects | select(chat)] as $all
      | (if any($all[]; flagged) then [$all[] | select(tools)] else $all end | map(.id)) as $ok
      | ([(.most_run // [])[] | select(. as $m | $ok | index($m))] + $ok)[0] // empty' "$TMP/models.json")
    [ -n "$MODEL" ] || die "the model list has no chat model I can set up. Pass --model <id>."
  fi
  PRICE_IN=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | .price_per_million_tokens_usd.input
    | numbers][0] // empty' "$TMP/models.json" 2>/dev/null) || :
  PRICE_OUT=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | .price_per_million_tokens_usd.output
    | numbers][0] // empty' "$TMP/models.json" 2>/dev/null) || :
  CONTEXT=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | (.context_length // (try .capabilities.context catch null))
    | numbers | floor | select(. > 0)][0] // empty' "$TMP/models.json" 2>/dev/null) || :
}
# Model ids and the URL go into JSON and YAML as text, so only plain characters are allowed.
safe() { case $2 in ''|*[!A-Za-z0-9._:/@%+=~-]*) die "$1 '$2' has characters I won't write into a settings file.";; esac; }
# The key file's path goes into TOML, YAML, bash and shell-command strings: no quotes, backslashes, $, backticks, # or control characters.
safe_path() { case $1 in *[\'\"\\\$\`#]*|*[![:print:]]*) die "the path $1 has characters I won't write into a settings file.";; esac; }

# ---------- files, backups and the manifest ----------
# manifest lines: <path> <tab> absent|<backup file> <tab> <checksum after install> <tab> kind
# kind: "json <paths>" (the JSON key paths install set), "mark" (marked text blocks) or "own" (a file wholly ours).
# A path entry {"in": <path>, "id": <id>} means one element of the array at <path>: the element whose .id is <id>.
remember() {  # $1 path, $2 kind: back the file up before the first change
  case $1 in *"	"*|*"
"*) die "$1: I can't track a path with a tab or line break in it." ;; esac
  awk -F '\t' -v p="$1" '$1 == p { f = 1 } END { exit !f }' "$MANIFEST" 2>/dev/null && return
  mkdir -p "$STATE/backup"
  if [ -e "$1" ]; then
    n=$(($(wc -l < "$MANIFEST" 2>/dev/null || echo 0) + 1))
    cp -p "$1" "$STATE/backup/$n"; printf '%s\t%s\t-\t%s\n' "$1" "$STATE/backup/$n" "$2" >> "$MANIFEST"
  else
    printf '%s\tabsent\t-\t%s\n' "$1" "$2" >> "$MANIFEST"
  fi
}
seal() {  # record each file's checksum once every change is in
  : > "$TMP/m"
  while IFS='	' read -r p b _ k; do printf '%s\t%s\t%s\t%s\n' "$p" "$b" "$(sum_of "$p")" "$k" >> "$TMP/m"; done < "$MANIFEST"
  cp "$TMP/m" "$MANIFEST"
}
# put <file>: write stdin to the file in one step (a temp file beside it, then a rename), keeping its mode.
# A symlinked file (a dotfiles repo) is written through the link instead, so the link stays.
put() {
  d=$(dirname "$1"); mkdir -p "$d"
  if [ -L "$1" ]; then cat > "$1"; return; fi
  t=$(mktemp "$d/.tensorfactory.XXXXXX")
  if [ -e "$1" ]; then cp -p "$1" "$t"; fi
  if cat > "$t" && mv -f "$t" "$1"; then return; fi
  rm -f "$t"; die "couldn't write $1"
}

# jq_set <file> <paths> <filter> [jq args...]: apply a jq filter to a JSON file (missing file = {}); refuse anything jq
# can't parse. <paths> is a JSON list of the key paths the filter sets: a later undo puts exactly those back.
jq_set() {
  f=$1; paths=$2; filter=$3; shift 3
  have jq || die "jq is needed for $TOOL's settings. Install jq and run me again."
  if [ -s "$f" ]; then
    jq . "$f" > /dev/null 2>&1 || die "$f has comments or isn't plain JSON, so I won't touch it. Add TensorFactory by hand: see the README."
    src=$f
  else
    echo '{}' > "$TMP/empty.json"; src=$TMP/empty.json
  fi
  remember "$f" "json $paths"
  jq --rawfile key "$KEY_FILE" --arg base "$BASE_URL" --arg model "$MODEL" --arg keyfile "$KEY_FILE" \
     --argjson context "${CONTEXT:-32768}" "$@" \
     '($key | rtrimstr("\n")) as $key | '"$filter" "$src" > "$TMP/out.json"
  put "$f" < "$TMP/out.json"
}

# mark_insert <file> <block file> <after-pattern>: put a marked block after the first line matching the pattern
mark_insert() {
  remember "$1" mark
  awk -v pat="$3" -v blk="$2" -v b="$4" -v e="$5" '
    !done && $0 ~ pat { print; print b; while ((getline l < blk) > 0) print l; print e; done = 1; next } { print }
    END { if (!done) exit 3 }' "$1" > "$TMP/out" || die "couldn't find where to add TensorFactory in $1. Add it by hand: see the README."
  put "$1" < "$TMP/out"
}

# ---------- one function per tool ----------
oc_filter='
  if has("providers") then
    .providers.tensorfactory = {name: "TensorFactory", package: "@opencode/ai/providers/openai-compatible",
      settings: {baseURL: $base, apiKey: ("{file:" + $keyfile + "}")}, models: {($model): {name: $model}}}
  else
    .provider.tensorfactory = {npm: "@ai-sdk/openai-compatible", name: "TensorFactory",
      options: {baseURL: $base, apiKey: ("{file:" + $keyfile + "}")}, models: {($model): {name: $model}}}
  end
  | .model = ("tensorfactory/" + $model)'

json_of() {  # the tool's JSON(C) config: an existing .jsonc wins, else .json
  if [ -e "$1.jsonc" ] && [ ! -e "$1.json" ]; then echo "$1.jsonc"; else echo "$1.json"; fi
}

OC_PATHS='[["provider","tensorfactory"],["providers","tensorfactory"],["model"]]'
install_opencode() { jq_set "$(json_of "$CONF_HOME/opencode/opencode")" "$OC_PATHS" "$oc_filter"; }
install_kilo()     { jq_set "$(json_of "$CONF_HOME/kilo/kilo")" "$OC_PATHS" "$oc_filter"; }

CLINE_DIR=${CLINE_DATA_DIR:-${CLINE_DIR:-$HOME/.cline}/data}
install_cline() {
  jq_set "$CLINE_DIR/settings/providers.json" '[["providers","openai-compatible"],["lastUsedProvider"]]' '
    .version //= 1 | .modes //= {} | .providers //= {}
    | .providers["openai-compatible"] = {settings: {provider: "openai-compatible", apiKey: $key, model: $model, baseUrl: $base},
        updatedAt: (now | todate), tokenSource: "manual"}
    | .lastUsedProvider = "openai-compatible"'
  # The VS Code extension reads its own chosen provider first; switch it only where it already keeps one.
  if [ -s "$CLINE_DIR/globalState.json" ]; then
    jq_set "$CLINE_DIR/globalState.json" \
      '[["actModeApiProvider"],["planModeApiProvider"],["openAiBaseUrl"],["actModeOpenAiModelId"],["planModeOpenAiModelId"]]' \
      '.actModeApiProvider = "openai" | .planModeApiProvider = "openai" | .openAiBaseUrl = $base
      | .actModeOpenAiModelId = $model | .planModeOpenAiModelId = $model'
  fi
  if [ -s "$CLINE_DIR/secrets.json" ]; then jq_set "$CLINE_DIR/secrets.json" '[["openAiApiKey"]]' '.openAiApiKey = $key'; fi
}

ZED_FILE=$CONF_HOME/zed/settings.json
install_zed() {
  if [ -e "$ZED_FILE" ] && grep -q '"language_models"' "$ZED_FILE"; then
    die "$ZED_FILE already has a language_models section, so I won't touch it. Add TensorFactory by hand: see the README."
  fi
  {
    printf '  "language_models": { "openai_compatible": { "tensorfactory": {\n'
    printf '    "api_url": "%s",\n' "$BASE_URL"
    printf '    "available_models": [ { "name": "%s", "display_name": "%s (TensorFactory)", "max_tokens": %s,\n' "$MODEL" "$MODEL" "${CONTEXT:-32768}"
    printf '      "capabilities": { "tools": true, "images": false, "parallel_tool_calls": false, "prompt_cache_key": false } } ] } } },\n'
    if ! { [ -e "$ZED_FILE" ] && grep -q '"agent"' "$ZED_FILE"; }; then
      printf '  "agent": { "default_model": { "provider": "tensorfactory", "model": "%s" } },\n' "$MODEL"
    fi
  } > "$TMP/zed"
  if [ ! -s "$ZED_FILE" ]; then
    remember "$ZED_FILE" mark
    { echo '{'; echo "  // $BEGIN_MARK"; cat "$TMP/zed"; echo "  // $END_MARK"; echo '}'; } | put "$ZED_FILE"
  else
    mark_insert "$ZED_FILE" "$TMP/zed" '^[[:space:]]*[{][[:space:]]*$' "  // $BEGIN_MARK" "  // $END_MARK"
  fi
}

GOOSE_DIR=$CONF_HOME/goose
install_goose() {
  f=$GOOSE_DIR/custom_providers/tensorfactory.json
  remember "$f" own
  printf '{\n  "name": "tensorfactory",\n  "engine": "openai",\n  "display_name": "TensorFactory",\n  "api_key_env": "TENSORFACTORY_API_KEY",\n  "base_url": "%s/chat/completions",\n  "models": [{ "name": "%s", "context_limit": %s }],\n  "supports_streaming": true,\n  "requires_auth": true\n}\n' \
    "$BASE_URL" "$MODEL" "${CONTEXT:-32768}" | put "$f"
  c=$GOOSE_DIR/config.yaml
  if [ -e "$c" ] && grep -Eq '^(active_provider|GOOSE_PROVIDER):' "$c"; then
    GOOSE_HINT="Goose already has a default provider; pick TensorFactory with: goose configure"
    return
  fi
  remember "$c" mark
  { cat_nl "$c"; printf '# %s\nGOOSE_PROVIDER: tensorfactory\nGOOSE_MODEL: "%s"\n# %s\n' "$BEGIN_MARK" "$MODEL" "$END_MARK"; } > "$TMP/g"
  put "$c" < "$TMP/g"
}

# cat_nl <file>: print the file (if any), ending it with a line break when its last line has none
cat_nl() { if [ -s "$1" ]; then cat "$1"; [ -z "$(tail -c 1 "$1")" ] || echo; fi; }
# append_block <file>: add stdin to the end of the file as a marked block (comment prefix "#")
append_block() {
  remember "$1" mark
  { cat_nl "$1"; echo "# $BEGIN_MARK"; cat; echo "# $END_MARK"; } > "$TMP/blk"
  put "$1" < "$TMP/blk"
}
# has_key <file> <regex>: the file exists and a line matches
has_key() { [ -e "$1" ] && grep -Eq "$2" "$1"; }

# Aider: config keys in ~/.aider.conf.yml, the key in our own env file (Aider loads a config-named env-file last, so the
# user's OPENAI_API_KEY elsewhere is untouched), the context size in ~/.aider.model.metadata.json.
install_aider() {
  c=$HOME/.aider.conf.yml
  if has_key "$c" '^(model|openai-api-base|openai-api-key|env-file|api-key):'; then
    die "$c already sets a model, base URL, key or env-file, so I won't touch it. Add TensorFactory by hand: see the README."
  fi
  safe_path "$TF_DIR"
  e=$TF_DIR/aider.env
  remember "$e" own
  { printf 'OPENAI_API_KEY='; cat "$KEY_FILE"; printf '\n'; } | put "$e"; chmod 600 "$e"
  printf 'model: openai/%s\nopenai-api-base: %s\nenv-file: %s\n' "$MODEL" "$BASE_URL" "$e" | append_block "$c"
  jq_set "$HOME/.aider.model.metadata.json" "[[\"openai/$MODEL\"]]" '
    .["openai/" + $model] = ({max_input_tokens: $context, max_tokens: 8192, max_output_tokens: 8192,
      litellm_provider: "openai", mode: "chat"}
      + (if $pin != "" then {input_cost_per_token: (($pin | tonumber) / 1e6), output_cost_per_token: (($pout | tonumber) / 1e6)} else {} end))' \
    --arg pin "$PRICE_IN" --arg pout "${PRICE_OUT:-0}"
}

# Pi: a provider in <agent-dir>/models.json that runs "cat" on the key file, and the default in settings.json.
PI_DIR=${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}
install_pi() {
  safe_path "$KEY_FILE"
  jq_set "$PI_DIR/models.json" '[["providers","tensorfactory"]]' '
    .providers.tensorfactory = {baseUrl: $base, api: "openai-completions", apiKey: ("!cat \u0027" + $keyfile + "\u0027"),
      models: [{id: $model, contextWindow: $context}]}'
  jq_set "$PI_DIR/settings.json" '[["defaultProvider"],["defaultModel"]]' '.defaultProvider = "tensorfactory" | .defaultModel = $model'
}

# Codex-style config.toml (Codex CLI and its fork Open Interpreter): root keys must come before the first table,
# so they go in a block at the top, and the provider tables in a block at the end. The key is read by a command.
# toml_install <file> <root keys we write, as an awk alternation> <wire_api> <extra root lines>
toml_install() {
  c=$1
  if [ -e "$c" ] && awk -v k="^[[:space:]]*($2)[[:space:]]*=" '/^[[:space:]]*\[/ { exit } $0 ~ k { f = 1 } END { exit !f }' "$c"; then
    die "$c already sets one of $(echo "$2" | tr '|' ' '), so I won't touch it. Add TensorFactory by hand: see the README."
  fi
  if has_key "$c" '^[[:space:]]*\[model_providers\.tensorfactory'; then die "$c already has a tensorfactory provider."; fi
  safe_path "$KEY_FILE"
  remember "$c" mark
  {
    echo "# $BEGIN_MARK"; printf 'model_provider = "tensorfactory"\nmodel = "%s"\n%s\n' "$MODEL" "$4"; echo "# $END_MARK"
    cat_nl "$c"
    echo "# $BEGIN_MARK"
    printf '[model_providers.tensorfactory]\nname = "TensorFactory"\nbase_url = "%s"\nwire_api = "%s"\n\n' "$BASE_URL" "$3"
    printf '[model_providers.tensorfactory.auth]\ncommand = "cat"\nargs = ["%s"]\n' "$KEY_FILE"
    echo "# $END_MARK"
  } > "$TMP/toml"
  put "$c" < "$TMP/toml"
}

# Open Interpreter speaks Chat Completions to us. harness = "" keeps its own harness: it guesses one from the
# model id (DeepSeek gets claude-code-bare), and those fail on chat.
install_interpreter() {
  toml_install "${INTERPRETER_HOME:-$HOME/.openinterpreter}/config.toml" 'model|model_provider|profile|harness' chat 'harness = ""'
}

# Codex CLI speaks the Responses API; model_context_window tells it the size of a model it has no metadata for.
install_codex() {
  toml_install "${CODEX_HOME:-$HOME/.codex}/config.toml" 'model|model_provider|profile|model_context_window' responses \
    "model_context_window = ${CONTEXT:-32768}"
}

# Qwen Code: an OpenAI-compatible model in ~/.qwen/settings.json, its key read from TENSORFACTORY_API_KEY.
install_qwen() {
  jq_set "${QWEN_HOME:-$HOME/.qwen}/settings.json" \
    "[{\"in\":[\"modelProviders\",\"openai\"],\"id\":\"$MODEL\"},[\"security\",\"auth\",\"selectedType\"],[\"model\",\"name\"]]" '
    .modelProviders.openai = ([{id: $model, name: ($model + " (TensorFactory)"), envKey: "TENSORFACTORY_API_KEY", baseUrl: $base,
        generationConfig: {contextWindowSize: $context}}] + ((.modelProviders.openai // []) | map(select(.id != $model))))
    | .security.auth.selectedType = "openai" | .model.name = $model'
}

# Crush: the bash config crushrc (the key read with cat each run); a user still on the old crush.json gets JSON instead.
CRUSH_DIR=${CRUSH_GLOBAL_CONFIG:-$CONF_HOME/crush}
install_crush() {
  safe_path "$KEY_FILE"
  if [ -e "$CRUSH_DIR/crush.json" ] && [ ! -e "$CRUSH_DIR/crushrc" ]; then
    jq_set "$CRUSH_DIR/crush.json" '[["providers","tensorfactory"],["models","large"],["models","small"]]' '
      .providers.tensorfactory = {name: "TensorFactory", type: "openai-compat", base_url: $base,
        api_key: ("$(cat \u0027" + $keyfile + "\u0027)"),
        models: [{id: $model, name: $model, context_window: $context, default_max_tokens: 8192}]}
      | .models.large = {provider: "tensorfactory", model: $model} | .models.small = {provider: "tensorfactory", model: $model}'
    return
  fi
  if has_key "$CRUSH_DIR/crushrc" 'provider add tensorfactory'; then die "$CRUSH_DIR/crushrc already adds a tensorfactory provider."; fi
  {
    printf 'provider add tensorfactory --type completions --base-url "%s" --api-key "$(cat %s)"\n' "$BASE_URL" "'$KEY_FILE'"
    printf 'model add tensorfactory/%s --name "%s" --context-window %s --default-max-tokens 8192\n' "$MODEL" "$MODEL" "${CONTEXT:-32768}"
    printf 'model large tensorfactory/%s\nmodel small tensorfactory/%s\n' "$MODEL" "$MODEL"
  } | append_block "$CRUSH_DIR/crushrc"
}

# ---------- uninstall ----------
# Surgical undo when someone changed a file after install: JSON gets our keys back to their old values; marked text loses its block.
undo_json() {  # $1 file, $2 backup or absent, $3 the JSON list of key paths install set
  if [ "$2" = absent ]; then echo '{}' > "$TMP/old.json"; else cp "$2" "$TMP/old.json"; fi
  jq --slurpfile old "$TMP/old.json" --argjson paths "$3" '
    def had($p): $old[0] | any(paths; . == $p);
    def back($p): if had($p) then setpath($p; $old[0] | getpath($p)) else delpaths([$p]) end;
    def prune($p): reduce range(($p | length) - 1; 0; -1) as $i (.;
      if (try getpath($p[:$i]) catch null) == {} and (had($p[:$i]) | not) then delpaths([$p[:$i]]) else . end);
    def drop($p; $id):   # take our element out of the array, put back the one it replaced, keep what the user added
      ([$old[0] | try getpath($p)[] catch empty | select(type == "object" and .id == $id)]) as $was
      | ([try getpath($p)[] catch empty | select((type == "object" and .id == $id) | not)]) as $rest
      | if had($p) or ($rest | length) > 0 then setpath($p; $was + $rest) else delpaths([$p]) end;
    reduce $paths[] as $e (.; if ($e | type) == "object" then drop($e.in; $e.id) | prune($e.in) else back($e) | prune($e) end)
  ' "$1" > "$TMP/out.json" && put "$1" < "$TMP/out.json"
}
undo_mark() {  # remove every marked block; refuse when a begin and end don't pair up
  if awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
      index($0, b) { if (open) bad = 1; open = 1; n++; next }
      index($0, e) { if (!open) bad = 1; open = 0; next }
      !open { print }
      END { if (open || bad || !n) exit 3 }' "$1" > "$TMP/out"; then
    put "$1" < "$TMP/out"
  else
    say "The TensorFactory block in $1 isn't intact, so I left that file alone. Remove it by hand."; return 1
  fi
}

undo_files() {  # put back every file in the manifest; sets $kept to the files that changed since setup
  kept=''
  while IFS='	' read -r p b s k; do
    if [ "$(sum_of "$p")" = "$s" ]; then           # untouched since install: put the original bytes back
      if [ "$b" = absent ]; then rm -f "$p"; else cp -p "$b" "$p"; fi
    elif [ -e "$p" ]; then                        # changed since: take out only what we added, keep the backup
      case $k in
        own) kept="$kept
  $p (you edited it after setup, so it stays; delete it if you don't need it)" ;;
        json*) have jq || die "jq is needed to undo $p"; undo_json "$p" "$b" "${k#json }" ;;
        *) undo_mark "$p" || kept="$kept
  $p (left as it is)" ;;
      esac
      [ "$b" = absent ] || kept="$kept
  $p (your copy from before: $b)"
    fi
  done < "$MANIFEST"
}

uninstall() {
  if [ ! -s "$MANIFEST" ]; then
    say "TensorFactory isn't set up in $TOOL by this script. Nothing to do."; rm -rf "$STATE"
  else
    undo_files
    if [ -n "$kept" ]; then
      rm -f "$MANIFEST"; say "Took TensorFactory out of $TOOL. These files changed after setup, so I removed only our lines:$kept"
    else
      rm -rf "$STATE"; say "Took TensorFactory out of $TOOL. Every file is back the way it was."
    fi
  fi
  rmdir "$TF_DIR/installs" 2>/dev/null || true
  if [ ! -d "$TF_DIR/installs" ]; then drop_key; rmdir "$TF_DIR" 2>/dev/null || true; fi
}

# ---------- main ----------
if [ "$MODE" = uninstall ]; then uninstall; exit 0; fi

if [ -s "$MANIFEST" ]; then
  say "TensorFactory is already set up in $TOOL. To change it, run with --uninstall first."
  exit 0
fi
safe "the URL" "$BASE_URL"
[ -z "$MODEL" ] || safe "the model id" "$MODEL"
get_key
pick_model
safe "the model id" "$MODEL"
mkdir -p "$STATE"; : > "$MANIFEST"
GOOSE_HINT=''
INSTALLING=1
"install_$TOOL"
seal
INSTALLING=''

say "TensorFactory is set up in $TOOL with $MODEL."
case $TOOL in
  opencode|kilo) say "Your key is read from $KEY_FILE." ;;
  cline) say "Reload VS Code (or restart the Cline CLI) to use it." ;;
  pi|interpreter|codex|crush) say "Your key is read from $KEY_FILE each time." ;;
  aider) say "Aider reads the key from $TF_DIR/aider.env, so your own OPENAI_API_KEY stays as it is elsewhere." ;;
  zed|goose|qwen)
    say "$TOOL reads the key from TENSORFACTORY_API_KEY. Add this line to your shell profile, then restart $TOOL:"
    say "  export TENSORFACTORY_API_KEY=\"\$(cat $KEY_FILE)\""
    [ -z "$GOOSE_HINT" ] || say "$GOOSE_HINT" ;;
esac
[ "$TOOL" != crush ] || say "If you once picked a model inside Crush, it may still start with that one: pick TensorFactory in Crush's model list."
say "Undo it any time: install.sh $TOOL --uninstall"
