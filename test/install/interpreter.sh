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

# what they put in our block themselves stays: another harness and a context size
new_home; paths
tf interpreter
awk '/^harness = / { print "harness = \"mine\"\nmodel_context_window = 65536"; next } { print }' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"
tf interpreter --uninstall
printf 'harness = "mine"\nmodel_context_window = 65536\n' > "$HOME/want"
check "their harness and context size in our block stay" same "$C" "$HOME/want"

# the first begin marker was deleted by hand (a stray end marker): uninstall leaves the file alone
new_home; paths; seed
tf interpreter
awk 'index($0, ">>> tensorfactory") && !d { d = 1; next } { print }' "$C" > "$HOME/x"; cat "$HOME/x" > "$C"; cp "$C" "$HOME/broken"
if sh "$SCRIPT" interpreter --uninstall > "$HOME/out" 2>&1; then fail "stray end marker refused" "it ran"; else ok "stray end marker refused"; fi
check "stray end marker: file left as it is" same "$C" "$HOME/broken"
check "stray end marker: user told" grep -q "isn't intact" "$HOME/out"

done_tests
