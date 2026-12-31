#!/bin/sh
# Installer tests for Open Interpreter. Usage: sh test/install/interpreter.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { C=$HOME/.openinterpreter/config.toml; }
seed() { mkdir -p "$HOME/.openinterpreter"; cp "$FIX/interpreter/config.toml" "$C"; }

new_home; paths; seed
tf interpreter
check "parses as TOML" toml_ok "$C"
check "root keys before the first table" sh -c "awk '/^\\[/ { exit } /^model_provider = \"tensorfactory\"\$/ { f = 1 } END { exit !f }' '$C'"
check "own harness, whatever the model" grep -q '^harness = ""$' "$C"
check "chat completions, not responses" grep -q '^wire_api = "chat"$' "$C"
check "key read by a command" grep -q "^args = \\[\"$CONF/tensorfactory/api_key\"\\]\$" "$C"
check "user's settings kept" grep -q '^approval_policy = "on-request"$' "$C"
check "key not written" sh -c "! grep -q '$KEY' '$C'"
check "key never printed" no_key_in_output
before=$(snapshot "$C")
tf interpreter
check "second run changes nothing" [ "$before" = "$(snapshot "$C")" ]
tf interpreter --uninstall
check "uninstall: byte-identical" same "$C" "$FIX/interpreter/config.toml"
check "uninstall: nothing of ours left" nothing_left

# a model already chosen at the top level: refused untouched
new_home; paths
mkdir -p "$HOME/.openinterpreter"; printf 'model = "kimi-k3"\n' > "$C"; cp "$C" "$HOME/orig"
if sh "$SCRIPT" interpreter > "$HOME/out" 2>&1; then fail "existing model refused" "it ran"; else ok "existing model refused"; fi
check "existing model: untouched" same "$C" "$HOME/orig"

# a harness already chosen at the top level: refused untouched (a second harness key is invalid TOML)
new_home; paths
mkdir -p "$HOME/.openinterpreter"; printf 'harness = "kimi-code"\n' > "$C"; cp "$C" "$HOME/orig"
if sh "$SCRIPT" interpreter > "$HOME/out" 2>&1; then fail "existing harness refused" "it ran"; else ok "existing harness refused"; fi
check "existing harness: untouched" same "$C" "$HOME/orig"

# the user adds a setting after setup: both our blocks go, their line stays
new_home; paths; seed
tf interpreter
printf '\n[history]\npersistence = "none"\n' >> "$C"
tf interpreter --uninstall
check "edited: our blocks gone" sh -c "! grep -q tensorfactory '$C'"
check "edited: their table kept" grep -q '^persistence = "none"$' "$C"
check "edited: still TOML" toml_ok "$C"

new_home; paths
tf interpreter
check "fresh: parses as TOML" toml_ok "$C"
tf interpreter --uninstall
check "fresh: file removed again" absent "$C"

# Open Interpreter wrote its own settings into our blocks, as Codex does
new_home; paths
tf interpreter; codex_writes "$C"; tf interpreter --uninstall
printf 'model_reasoning_effort = "high"\n\n[projects."/tmp/x"]\ntrust_level = "trusted"\n' > "$HOME/want"
check "used: only ours is gone" same "$C" "$HOME/want"

# any one of our four marks is gone, or all of them: ours still comes out, and only that. The context size is theirs:
# setup writes none for Open Interpreter
for gone in 1 2 3 4 all; do
  new_home; paths; seed; { echo 'model_context_window = 65536'; cat "$C"; } > "$HOME/orig"; cat "$HOME/orig" > "$C"
  tf interpreter
  awk -v g="$gone" '/^# (>>>|<<<) tensorfactory/ { m++; if (g == "all" || g == m) next } { print }' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
  tf interpreter --uninstall
  check "mark $gone gone: the file is back" same "$C" "$HOME/orig"
done

# what they put in our block themselves stays: another harness and a context size
new_home; paths
tf interpreter
awk '/^harness = / { print "harness = \"mine\"\nmodel_context_window = 65536"; next } { print }' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
tf interpreter --uninstall
printf 'harness = "mine"\nmodel_context_window = 65536\n' > "$HOME/want"
check "their harness and context size in our block stay" same "$C" "$HOME/want"

done_tests
