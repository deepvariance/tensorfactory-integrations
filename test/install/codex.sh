#!/bin/sh
# Installer tests for Codex CLI. Usage: sh test/install/codex.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { C=$HOME/.codex/config.toml; }
seed() { mkdir -p "$HOME/.codex"; cp "$FIX/codex/config.toml" "$C"; }

new_home; paths; seed
tf codex
check "parses as TOML" toml_ok "$C"
check "root keys before the first table" sh -c "awk '/^\\[/ { exit } /^model_provider = \"tensorfactory\"\$/ { f = 1 } END { exit !f }' '$C'"
check "model and its context" sh -c "grep -q '^model = \"deepseek/deepseek-v4.1-flash\"\$' '$C' && grep -q '^model_context_window = 32768\$' '$C'"
check "responses API" grep -q '^wire_api = "responses"$' "$C"
check "no harness line (Codex has none)" sh -c "! grep -q '^harness' '$C'"
check "key read by a command" grep -q "^args = \\[\"$CONF/tensorfactory/api_key\"\\]\$" "$C"
check "the auth command's file holds the key" sh -c "f=\$(sed -n 's/^args = \\[\"\\(.*\\)\"\\]\$/\\1/p' '$C'); [ \"\$(cat \"\$f\")\" = '$KEY' ]"
check "user's settings kept" grep -q '^approval_policy = "on-request"$' "$C"
check "key not written" sh -c "! grep -q '$KEY' '$C'"
check "key never printed" no_key_in_output
before=$(snapshot "$C")
tf codex
check "second run changes nothing" [ "$before" = "$(snapshot "$C")" ]
tf codex --uninstall
check "uninstall: byte-identical" same "$C" "$FIX/codex/config.toml"
check "uninstall: nothing of ours left" nothing_left

# the user adds a table after setup: both our blocks go, their table stays
new_home; paths; seed
tf codex
printf '\n[history]\npersistence = "none"\n' >> "$C"
tf codex --uninstall
check "edited: our blocks gone" sh -c "! grep -q tensorfactory '$C'"
check "edited: their table kept" grep -q '^persistence = "none"$' "$C"
check "edited: their first settings kept" grep -q '^approval_policy = "on-request"$' "$C"
check "edited: still TOML" toml_ok "$C"

# A changed default inside our markers is no longer ours to delete.
new_home; paths; seed
tf codex
sed -e 's/^model_provider = .*/model_provider = "ollama"/' -e 's/^model = .*/model = "theirs"/' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
tf remove --yes
check "switched provider: stays, with its model" [ "$(head -2 "$C" | tr '\n' ' ')" = 'model_provider = "ollama" model = "theirs" ' ]
check "switched provider: their settings stay" [ "$(sed 1,2d "$C")" = "$(cat "$FIX/codex/config.toml")" ]

# their choice stays in any order, and so does a model once our provider is gone. A block they emptied leaves nothing
for theirs in 'model = "theirs"\nmodel_provider = "ollama"\n' 'model_provider = "ollama" # was "tensorfactory"\nmodel = "theirs"\n' \
  'model = "theirs"\n' ''; do
  new_home; paths; seed
  tf codex
  awk -v t="$theirs" '/^model = / { printf "%s", t; next } !/^(model_provider|model_context_window) = /' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
  tf uninstall codex
  { printf '%b' "$theirs"; cat "$FIX/codex/config.toml"; } > "$HOME/want"
  check "their choice stays: ${theirs:-none}" same "$C" "$HOME/want"
done

# our provider in a form that isn't a table, or all providers on one line: a second definition stops Codex from starting
for form in '[model_providers]\ntensorfactory = { name = "x" }' 'model_providers = { x = { name = "x" } }'; do
  new_home; paths; mkdir -p "$HOME/.codex"
  # shellcheck disable=SC2059  # the forms hold line breaks
  printf "$form\n" > "$C"; cp "$C" "$HOME/orig"
  if sh "$SCRIPT" setup codex > "$HOME/out" 2>&1; then fail "refused: $form" "it ran"; else ok "refused: $form"; fi
  check "untouched: $form" same "$C" "$HOME/orig"
done

# CODEX_HOME moves the config
new_home; C=$HOME/elsewhere/config.toml
(CODEX_HOME=$HOME/elsewhere; export CODEX_HOME; tf codex)
check "CODEX_HOME: written there" grep -q '^model_provider = "tensorfactory"$' "$C"
check "CODEX_HOME: default left alone" absent "$HOME/.codex/config.toml"
(CODEX_HOME=$HOME/elsewhere; export CODEX_HOME; tf codex --uninstall)
check "CODEX_HOME: removed again" absent "$C"

# a root key we would write is already there: refused untouched (a second one is invalid TOML)
for k in 'model = "gpt-6.1-sol"' 'model_context_window = 128000'; do
  new_home; paths
  mkdir -p "$HOME/.codex"; printf '%s\n' "$k" > "$C"; cp "$C" "$HOME/orig"
  if sh "$SCRIPT" codex > "$HOME/out" 2>&1; then fail "refused: $k" "it ran"; else ok "refused: $k"; fi
  check "untouched: $k" same "$C" "$HOME/orig"
done

# the same key inside a table is not a root key: allowed
new_home; paths
mkdir -p "$HOME/.codex"; printf '[profiles.fast]\nmodel = "gpt-6.1-sol"\n' > "$C"
tf codex
check "table key: installed" grep -q '^model_provider = "tensorfactory"$' "$C"
check "table key: parses as TOML" toml_ok "$C"
tf codex --uninstall
check "table key: put back" grep -q '^model = "gpt-6.1-sol"$' "$C"

# --model still reads the list for that model's context
new_home; paths; cp "$FIX/api/models-final.json" "$HOME/api/v1/models"
tf codex --model qwen/qwen4-35b-a3b
check "--model: its listed context" sh -c "grep -q '^model = \"qwen/qwen4-35b-a3b\"\$' '$C' && grep -q '^model_context_window = 40960\$' '$C'"

# --model with no list, or a broken one: installs with the default context
for list in none broken trailing; do
  new_home; paths
  case $list in
    none) rm "$HOME/api/v1/models" ;;
    broken) echo 'not json' > "$HOME/api/v1/models" ;;
    trailing) { cat "$FIX/api/models-final.json"; echo 'not json'; } > "$HOME/api/v1/models" ;;
  esac
  if tf codex --model qwen/qwen4-35b-a3b; then ok "--model, $list list: installs"; else fail "--model, $list list: installs" "it stopped"; fi
  check "--model, $list list: default context" grep -q '^model_context_window = 32768$' "$C"
done

# a plain `data` list (no `items`, no kind): the chat model that calls tools, skipping the image model
new_home; paths; cp "$FIX/api/models-data-only.json" "$HOME/api/v1/models"
tf codex
check "data-only list: tool model picked" sh -c "grep -q '^model = \"chat/coder\"\$' '$C' && grep -q '^model_context_window = 131072\$' '$C'"

# Codex wrote its own settings into our blocks, as it does in normal use: ours come out, the rest stays
new_home; paths
mkdir -p "$HOME/.codex"; printf 'approval_policy = "on-request"\n' > "$C"
tf setup codex; codex_writes "$C"
check "used: Codex's settings are in our blocks" [ "$(grep -n 'trust_level\|^# <<<' "$C" | tail -2 | head -1 | cut -d: -f2)" = 'trust_level = "trusted"' ]
tf setup codex
check "used: a second setup works" grep -q '^model_provider = "tensorfactory"$' "$C"
check "used: still TOML" toml_ok "$C"
tf uninstall codex
printf 'model_reasoning_effort = "high"\napproval_policy = "on-request"\n\n[projects."/tmp/x"]\ntrust_level = "trusted"\n' > "$HOME/want"
check "used: only ours is gone" same "$C" "$HOME/want"

# a comment of theirs in our block, above a table of theirs
new_home; paths
tf setup codex
printf '# mine\n[projects."/tmp/x"]\ntrust_level = "trusted"\n' > "$HOME/want"
awk -v w="$HOME/want" '{ print } /^args = / { while ((getline line < w) > 0) print line }' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
tf uninstall codex
check "their comment in our block stays" same "$C" "$HOME/want"

# in doubt the file stays as it is: a text or list of several lines in our block, or a line of ours spelled another way
# (<how our line starts>><what stands there instead>)
P='model_provider = "tensorfactory"' M='model = ' T='[model_providers.tensorfactory]' W='wire_api = '
for pair in "$P>$P"'\nnotes = """\nmodel = mine\n\n[not a table]\n"""' "$P>$P\nnotes = '''\nharness = x\n'''" "$P>  $P" \
  "$P>"'"model_provider" = "tensorfactory"' "$P>"'notify = [\n  ["a"],\n]\n'"$P" "$M>"'x = [\n  ["a"],\n]\nmodel = "m"' \
  "$M>"'x = [["a"],\n  ["b"]]\nmodel = "m"' "$M>"'"model" = "m"' "$M>"'  model = "m"' "$T>"'[model_providers."tensorfactory"]' \
  "$T>"'[ model_providers.tensorfactory ]' "$T>"'["model_providers".tensorfactory]' "$W>"'x = [ # mine\n  ["a"],\n]\nwire_api = "responses"'; do
  new=${pair#*>}
  new_home; paths
  tf setup codex
  awk -v p="${pair%%>*}" -v t="$new" 'index($0, p) == 1 { print t; next } { print }' "$C" > "$HOME/x"
  if cmp -s "$C" "$HOME/x"; then fail "in doubt: $new" "nothing changed"; fi
  cat "$HOME/x" > "$C"; cp "$C" "$HOME/before"
  for c in 'uninstall codex' 'setup codex' 'remove --yes'; do
    # shellcheck disable=SC2086
    if sh "$SCRIPT" $c > "$HOME/out" 2>&1; then fail "in doubt, $c: refused: $new" "it ran"; else ok "in doubt, $c: refused: $new"; fi
    check "in doubt, $c: says so" grep -q "isn't intact" "$HOME/out"
    check "in doubt, $c: untouched" same "$C" "$HOME/before"
  done
done
# such text outside our blocks is no reason to stop, but with a mark missing the whole file is searched, and then it is
new_home; paths; mkdir -p "$HOME/.codex"; printf 'notes = """\n\n[not a table]\n"""\n' > "$C"; cp "$C" "$HOME/before"
tf setup codex; codex_writes "$C"; cp "$C" "$HOME/used"; tf uninstall codex
check "text of several lines outside our block stays" sh -c "tail -n +2 '$C' | head -4 | cmp -s - '$HOME/before'"
cp "$HOME/before" "$C"; tf setup codex; sed '/^# <<</d' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
if sh "$SCRIPT" uninstall codex > "$HOME/out" 2>&1; then fail "such text and a mark missing: refused" "it ran"; else ok "such text and a mark missing: refused"; fi
check "such text and a mark missing: untouched" same "$C" "$HOME/x"

# both marks of one block gone: the same, whichever block it was
for gone in 1 3; do
  new_home; paths; seed
  tf setup codex
  awk -v g="$gone" '/^# (>>>|<<<)/ { n++; if (n == g || n == g + 1) next } { print }' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
  tf uninstall codex
  check "both marks gone ($gone): ours comes out" [ "$(grep -ciE 'tensorfactory|^model' "$C")" = 0 ]
  new_home; paths; seed
  tf setup codex
  awk -v g="$gone" 'BEGIN { print "notes = \"\"\"\nmodel = mine\n\"\"\"" }
    /^# (>>>|<<<)/ { n++; if (n == g || n == g + 1) next } { print }' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
  if sh "$SCRIPT" uninstall codex > "$HOME/out" 2>&1; then fail "such text and both marks gone ($gone): refused" "it ran"; else ok "such text and both marks gone ($gone): refused"; fi
  check "such text and both marks gone ($gone): untouched" same "$C" "$HOME/x"
done

# a table under ours outside our marks goes with ours: alone, Codex doesn't start with it
for name in '[model_providers.tensorfactory.http_headers]' '[model_providers."tensorfactory".http_headers]'; do
  new_home; paths; seed; cp "$C" "$HOME/before"
  tf setup codex; printf '\n%s\nmine = "1"\n' "$name" >> "$C"; cp "$C" "$HOME/x"
  case $name in
    *'"tensorfactory"'*)
      if sh "$SCRIPT" uninstall codex > "$HOME/out" 2>&1; then fail "outside our marks: refused: $name" "it ran"; else ok "outside our marks: refused: $name"; fi
      check "outside our marks: untouched: $name" same "$C" "$HOME/x" ;;
    *) tf uninstall codex
      check "outside our marks: comes out" [ "$(grep -v '^$' "$C")" = "$(grep -v '^$' "$HOME/before")" ]
      check "outside our marks: a copy is kept" same "$(sed -n 's/.*as it was just now: \(.*\))$/\1/p' "$HOME/out")" "$HOME/x" ;;
  esac
done
# the top block deleted by hand: another provider's model and context size are the user's
new_home; paths; tf setup codex
awk '/^# (>>>|<<<)/ { n++; if (n <= 2) next } n < 2 { next } { print }' "$C" > "$HOME/x"
printf 'model = "mine"\nmodel_context_window = 400000\n' | cat - "$HOME/x" > "$C"
tf uninstall codex
check "top block deleted: their model and context size stay" [ "$(grep -v '^$' "$C")" = "$(printf 'model = "mine"\nmodel_context_window = 400000')" ]

# a byte order mark: our block goes in front of it, and in the middle of the file it is an error
BOM=$(printf '\357\273\277')
new_home; paths; mkdir -p "$HOME/.codex"; printf '%sapproval_policy = "on-request"' "$BOM" > "$C"; cp "$C" "$HOME/before"
tf setup codex
check "byte order mark: none in the middle" [ "$(LC_ALL=C grep -c "$BOM" "$C")" = 0 ]
check "byte order mark: their setting stays" grep -qx 'approval_policy = "on-request"' "$C"
tf uninstall codex
check "byte order mark: byte for byte back" same "$C" "$HOME/before"
for first in 'model = "mine"' '[model_providers.tensorfactory]'; do
  printf '%s%s\n' "$BOM" "$first" > "$C"; cp "$C" "$HOME/before"
  if sh "$SCRIPT" setup codex > "$HOME/out" 2>&1; then fail "byte order mark, then $first: refused" "it ran"; else ok "byte order mark, then $first: refused"; fi
  check "byte order mark, then $first: untouched" same "$C" "$HOME/before"
done

# what a person added to our own table or beside our model goes with our lines, so a copy of the file is kept and named
for c in 'uninstall codex' 'setup codex' 'remove --yes'; do
  new_home; paths; seed
  tf setup codex
  awk '/^model = / { $0 = $0 " # my note" } { print } /^wire_api = / { print "http_headers = { mine = \"1\" }" }' "$C" > "$HOME/x"
  cat "$HOME/x" > "$C"; cp "$C" "$HOME/before"
  # shellcheck disable=SC2086
  tf $c
  copy=$(sed -n 's/.*as it was just now: \(.*\))$/\1/p' "$HOME/out")
  check "added to our table, $c: the copy is named and is the file" same "$copy" "$HOME/before"
  check "added to our table, $c: ours comes out" [ "$(grep -c 'http_headers' "$C")" = 0 ]
  check "added to our table, $c: the folder is private" [ -n "$(find "$(dirname "$copy")" -prune -perm 700)" ]
done
check "remove: says that the copies stay" grep -q 'copies named above stay' "$HOME/out"
# a second setup that is refused: nothing was put in again, so it doesn't say so and leaves no copy
new_home; paths; seed
tf setup codex; codex_writes "$C"; { echo 'profile = "mine"'; cat "$C"; } > "$HOME/x"; cat "$HOME/x" > "$C"
if sh "$SCRIPT" setup codex > "$HOME/out" 2>&1; then fail "second setup with a profile set: refused" "it ran"; else ok "second setup with a profile set: refused"; fi
check "second setup refused: untouched" same "$C" "$HOME/x"
check "second setup refused: no word of a copy" [ "$(grep -c 'as it was just now' "$HOME/out")" = 0 ]
check "second setup refused: no copy" [ -z "$(ls -d "$CONF"/tensorfactory-backup.* 2>/dev/null)" ]
# nobody changed our blocks: no copy
new_home; paths; seed
tf setup codex; echo '# mine' >> "$C"; tf setup codex
check "only outside our blocks: no copy" [ -z "$(ls -d "$CONF"/tensorfactory-backup.* 2>/dev/null)" ]

# the file began with a table, and Codex took it out since: the mark that ends our first block went with it
new_home; paths; mkdir -p "$HOME/.codex"
printf '[mcp_servers.old]\ncommand = "echo"\n\n[mcp_servers.keep]\ncommand = "echo"\n' > "$C"
tf setup codex; codex_drops "$C" '[mcp_servers.old]'
tf setup codex
check "first table gone: a second setup works" [ "$(grep -c '^model_provider = "tensorfactory"$' "$C")" = 1 ]
tf uninstall codex
printf '[mcp_servers.keep]\ncommand = "echo"\n' > "$HOME/want"
check "first table gone: only ours comes out" same "$C" "$HOME/want"

# only /model was used in a file that setup made: nothing is left to keep
new_home; paths
tf setup codex; sed 's/^model = .*/model = "gpt-6-sol"/' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
tf uninstall codex
check "fresh, then /model: file removed again" absent "$C"

new_home; paths
tf codex
check "fresh: parses as TOML" toml_ok "$C"
tf codex --uninstall
check "fresh: file removed again" absent "$C"

done_tests
