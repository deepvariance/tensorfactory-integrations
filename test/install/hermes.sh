#!/bin/sh
# Installer tests for Hermes Agent. Usage: sh test/install/hermes.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { D=$HOME/.hermes; C=$D/config.yaml; E=$D/.env; }
seed() { mkdir -p "$D"; cp "$FIX/hermes/config.yaml" "$FIX/hermes/.env" "$D/"; }
long() { jq '.items |= map(if .kind == "language" then . + {context_length: 262144} else . end)' "$FIX/api/models.json" > "$HOME/api/v1/models"; }
yv() { f=$1; shift; ruby -ryaml -e 'v = YAML.safe_load(File.read(ARGV.shift)); ARGV.each { |k| v = v[k] }; puts v' "$f" "$@"; }
fails() { ! sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; }
says() { grep -q "$1" "$HOME/out"; }

new_home; paths; seed; long
tf hermes
check "valid YAML, user's setting kept" [ "$(yv "$C" agent max_turns)" = 60 ]
check "custom provider" [ "$(yv "$C" model provider)" = custom ]
check "base URL" [ "$(yv "$C" model base_url)" = "$TENSORFACTORY_BASE_URL" ]
check "context" [ "$(yv "$C" model context_length)" = 262144 ]
check "a model is set" [ -n "$(yv "$C" model default)" ]
check "key named, not stored, in config" [ "$(yv "$C" model key_env)" = TENSORFACTORY_API_KEY ]
check "key in Hermes's .env" grep -q "^TENSORFACTORY_API_KEY=$KEY\$" "$E"
check ".env readable only by you" [ -z "$(find "$E" \( -perm -040 -o -perm -004 -o -perm -020 -o -perm -002 \))" ]
check "user's other key kept" grep -q '^OPENROUTER_API_KEY=or-test$' "$E"
check "key never printed" no_key_in_output
tf hermes --uninstall
check "uninstall: config byte-identical" same "$C" "$FIX/hermes/config.yaml"
check "uninstall: .env byte-identical" same "$E" "$FIX/hermes/.env"
check "uninstall: nothing of ours left" nothing_left

new_home; paths; long
tf hermes
tf hermes --uninstall
check "fresh: config removed again" absent "$C"
check "fresh: .env removed again" absent "$E"

new_home; paths
fails hermes
check "short context: refused" says "at least 64,000 tokens"
check "short context: nothing written" absent "$C"

new_home; paths; long; mkdir -p "$D"; printf 'model:\n  default: x\n' > "$C"; cp "$C" "$HOME/c0"
fails hermes
check "own model block: refused" says "already has a model block"
check "own model block: untouched" same "$C" "$HOME/c0"

# their own key line stays; a world-readable .env gets a warning, not a chmod
new_home; paths; long; mkdir -p "$D"; printf 'TENSORFACTORY_API_KEY=theirs\n' > "$E"; chmod 644 "$E"; cp -p "$E" "$HOME/e0"
tf hermes
check "own key line: kept" same "$E" "$HOME/e0"
check "own key line: readable warning" says "others can read it"

done_tests
