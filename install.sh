#!/bin/sh
# Usage: curl -fsSL <url>/install.sh | sh -s -- <tool> [--uninstall] [--model <id>]
# Sets up a TensorFactory endpoint in one coding tool (opencode, cline, kilo, zed, goose), or removes it.
# shellcheck disable=SC2016  # the single-quoted strings are jq filters, expanded by jq
set -eu

BASE_URL=${TENSORFACTORY_BASE_URL:-https://tensorfactory.ai/v1}
CONF_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
TF_DIR=$CONF_HOME/tensorfactory
KEY_FILE=$TF_DIR/api_key
TOOLS="opencode cline kilo zed goose"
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
CONTEXT=''
pick_model() {
  [ -n "$MODEL" ] && return
  have curl || die "curl is needed to read the model list (or pass --model <id>)."
  have jq || die "jq is needed to read the model list (or pass --model <id>)."
  { printf 'Authorization: Bearer '; cat "$KEY_FILE"; printf '\n'; } > "$TMP/auth"
  curl -fsS -H "@$TMP/auth" -A "TensorFactory-installer/1" "$BASE_URL/models" > "$TMP/models.json" \
    || die "couldn't read $BASE_URL/models. Check the key and your connection."
  # Once the list says which models call tools (capabilities.tools, or a flat tools), only those qualify: agents need tools.
  # The context size is context_length, or capabilities.context in older lists.
  MODEL=$(jq -r '
    def tools: (.tools == true) or (try (.capabilities.tools == true) catch false);
    def flagged: has("tools") or ((.capabilities | type) == "object" and (.capabilities | has("tools")));
    [(.items // .data // [])[] | select((.kind // "") == "language" or (.kind // "") == "chat")] as $all
    | (if any($all[]; flagged) then [$all[] | select(tools)] else $all end | map(.id)) as $ok
    | ([(.most_run // [])[] | select(. as $m | $ok | index($m))] + $ok)[0] // empty' "$TMP/models.json")
  [ -n "$MODEL" ] || die "the model list has no chat model I can set up. Pass --model <id>."
  CONTEXT=$(jq -r --arg m "$MODEL" '[(.items // .data // [])[] | select(.id == $m) | (.context_length // (try .capabilities.context catch null))
    | numbers | floor | select(. > 0)][0] // empty' "$TMP/models.json")
}
# Model ids and the URL go into JSON and YAML as text, so only plain characters are allowed.
safe() { case $2 in ''|*[!A-Za-z0-9._:/@%+=~-]*) die "$1 '$2' has characters I won't write into a settings file.";; esac; }

# ---------- files, backups and the manifest ----------
# manifest lines: <path> <tab> absent|<backup file> <tab> <checksum after install> <tab> json|mark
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

# jq_set <file> <filter> [jq args...]: apply a jq filter to a JSON file (missing file = {}); refuse anything jq can't parse
jq_set() {
  f=$1; filter=$2; shift 2
  have jq || die "jq is needed for $TOOL's settings. Install jq and run me again."
  if [ -s "$f" ]; then
    jq . "$f" > /dev/null 2>&1 || die "$f has comments or isn't plain JSON, so I won't touch it. Add TensorFactory by hand: see the README."
    src=$f
  else
    echo '{}' > "$TMP/empty.json"; src=$TMP/empty.json
  fi
  remember "$f" json
  jq --rawfile key "$KEY_FILE" --arg base "$BASE_URL" --arg model "$MODEL" --arg keyfile "$KEY_FILE" "$@" \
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

install_opencode() { jq_set "$(json_of "$CONF_HOME/opencode/opencode")" "$oc_filter"; }
install_kilo()     { jq_set "$(json_of "$CONF_HOME/kilo/kilo")" "$oc_filter"; }

CLINE_DIR=${CLINE_DATA_DIR:-${CLINE_DIR:-$HOME/.cline}/data}
install_cline() {
  jq_set "$CLINE_DIR/settings/providers.json" '
    .version //= 1 | .modes //= {} | .providers //= {}
    | .providers["openai-compatible"] = {settings: {provider: "openai-compatible", apiKey: $key, model: $model, baseUrl: $base},
        updatedAt: (now | todate), tokenSource: "manual"}
    | .lastUsedProvider = "openai-compatible"'
  # The VS Code extension reads its own chosen provider first; switch it only where it already keeps one.
  if [ -s "$CLINE_DIR/globalState.json" ]; then
    jq_set "$CLINE_DIR/globalState.json" '.actModeApiProvider = "openai" | .planModeApiProvider = "openai" | .openAiBaseUrl = $base
      | .actModeOpenAiModelId = $model | .planModeOpenAiModelId = $model'
  fi
  if [ -s "$CLINE_DIR/secrets.json" ]; then jq_set "$CLINE_DIR/secrets.json" '.openAiApiKey = $key'; fi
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
  remember "$f" json
  printf '{\n  "name": "tensorfactory",\n  "engine": "openai",\n  "display_name": "TensorFactory",\n  "api_key_env": "TENSORFACTORY_API_KEY",\n  "base_url": "%s/chat/completions",\n  "models": [{ "name": "%s", "context_limit": %s }],\n  "supports_streaming": true,\n  "requires_auth": true\n}\n' \
    "$BASE_URL" "$MODEL" "${CONTEXT:-32768}" | put "$f"
  c=$GOOSE_DIR/config.yaml
  if [ -e "$c" ] && grep -Eq '^(active_provider|GOOSE_PROVIDER):' "$c"; then
    GOOSE_HINT="Goose already has a default provider; pick TensorFactory with: goose configure"
    return
  fi
  remember "$c" mark
  { [ -e "$c" ] && cat "$c"; printf '# %s\nGOOSE_PROVIDER: tensorfactory\nGOOSE_MODEL: "%s"\n# %s\n' "$BEGIN_MARK" "$MODEL" "$END_MARK"; } > "$TMP/g"
  put "$c" < "$TMP/g"
}

# ---------- uninstall ----------
# Surgical undo when someone changed a file after install: JSON gets our keys back to their old values; marked text loses its block.
undo_json() {  # $1 file, $2 backup or absent
  if [ "$2" = absent ]; then echo '{}' > "$TMP/old.json"; else cp "$2" "$TMP/old.json"; fi
  jq --slurpfile old "$TMP/old.json" '
    def back($p): if ($old[0] | try getpath($p) catch null) != null then setpath($p; $old[0] | getpath($p)) else delpaths([$p]) end;
    back(["provider","tensorfactory"]) | back(["providers","tensorfactory"]) | back(["providers","openai-compatible"])
    | back(["model"]) | back(["lastUsedProvider"]) | back(["actModeApiProvider"]) | back(["planModeApiProvider"])
    | back(["openAiBaseUrl"]) | back(["actModeOpenAiModelId"]) | back(["planModeOpenAiModelId"]) | back(["openAiApiKey"])
    | if .provider == {} then del(.provider) else . end | if .providers == {} and ($old[0].providers == null) then del(.providers) else . end
  ' "$1" > "$TMP/out.json" && put "$1" < "$TMP/out.json"
}
undo_mark() {
  nb=$(grep -cF "$BEGIN_MARK" "$1" || true); ne=$(grep -cF "$END_MARK" "$1" || true)
  lb=$(grep -nF "$BEGIN_MARK" "$1" | cut -d: -f1); le=$(grep -nF "$END_MARK" "$1" | cut -d: -f1)
  [ "$nb" = 1 ] && [ "$ne" = 1 ] && [ "$lb" -lt "$le" ] || { say "The TensorFactory block in $1 isn't intact, so I left that file alone. Remove it by hand."; return 1; }
  awk -v b="$BEGIN_MARK" -v e="$END_MARK" 'index($0, b) { skip = 1; next } skip && index($0, e) { skip = 0; next } !skip' "$1" > "$TMP/out"
  put "$1" < "$TMP/out"
}

uninstall() {
  [ -s "$MANIFEST" ] || { say "TensorFactory isn't set up in $TOOL by this script. Nothing to do."; return; }
  kept=''
  while IFS='	' read -r p b s k; do
    if [ "$(sum_of "$p")" = "$s" ]; then           # untouched since install: put the original bytes back
      if [ "$b" = absent ]; then rm -f "$p"; else cp -p "$b" "$p"; fi
    elif [ -e "$p" ]; then                        # changed since: take out only what we added, keep the backup
      if [ "$k" = json ] && [ "$(basename "$p")" = tensorfactory.json ]; then
        kept="$kept
  $p (you edited it after setup, so it stays; delete it if you don't need it)"
      elif [ "$k" = json ]; then have jq || die "jq is needed to undo $p"; undo_json "$p" "$b"
      else undo_mark "$p" || kept="$kept
  $p (left as it is)"; fi
      [ "$b" = absent ] || kept="$kept
  $p (your copy from before: $b)"
    fi
  done < "$MANIFEST"
  if [ -n "$kept" ]; then
    rm -f "$MANIFEST"; say "Took TensorFactory out of $TOOL. These files changed after setup, so I removed only our lines:$kept"
  else
    rm -rf "$STATE"; say "Took TensorFactory out of $TOOL. Every file is back the way it was."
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
  zed|goose)
    say "$TOOL reads the key from TENSORFACTORY_API_KEY. Add this line to your shell profile, then restart $TOOL:"
    say "  export TENSORFACTORY_API_KEY=\"\$(cat $KEY_FILE)\""
    [ -z "$GOOSE_HINT" ] || say "$GOOSE_HINT" ;;
esac
say "Undo it any time: install.sh $TOOL --uninstall"
