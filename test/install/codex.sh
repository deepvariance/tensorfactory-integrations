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
check "model and its context" sh -c "grep -q '^model = \"openai/gpt-oss-20b\"\$' '$C' && grep -q '^model_context_window = 32768\$' '$C'"
check "responses API" grep -q '^wire_api = "responses"$' "$C"
check "no harness line (Codex has none)" sh -c "! grep -q '^harness' '$C'"
check "key read by a command" grep -q "^args = \\[\"$CONF/tensorfactory/api_key\"\\]\$" "$C"
check "user's settings kept" grep -q '^approval_policy = "on-request"$' "$C"
check "key not written" sh -c "! grep -q '$KEY' '$C'"
check "key never printed" no_key_in_output
before=$(snapshot "$C")
tf codex
check "second run changes nothing" [ "$before" = "$(snapshot "$C")" ]
tf codex --uninstall
check "uninstall: byte-identical" same "$C" "$FIX/codex/config.toml"
check "uninstall: nothing of ours left" nothing_left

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

new_home; paths
tf codex
check "fresh: parses as TOML" toml_ok "$C"
tf codex --uninstall
check "fresh: file removed again" absent "$C"

done_tests
