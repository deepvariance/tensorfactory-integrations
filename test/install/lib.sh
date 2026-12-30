# shellcheck shell=sh
# Shared helpers for the installer tests: a temp HOME per case, a mocked /v1/models (file:// URL), checks.
# Sourced by test/install/<tool>.sh. Usage: . "$(dirname "$0")/lib.sh"
set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
FIX=$ROOT/test/install/fixtures
SCRIPT=$ROOT/install.sh
KEY='tf_test_0123456789abcdefSECRET'
FAILS=0
CASES=0
HOMES=$(mktemp -d "${TMPDIR:-/tmp}/tf-test.XXXXXX")
trap 'rm -rf "$HOMES"' EXIT

# new_home: a fresh HOME with no config; sets HOME, XDG_CONFIG_HOME, CONF and the mock API
new_home() {
  HOME=$(mktemp -d "$HOMES/home.XXXXXX")
  XDG_CONFIG_HOME=$HOME/.config
  CONF=$XDG_CONFIG_HOME
  mkdir -p "$HOME/api/v1"
  cp "$FIX/api/models.json" "$HOME/api/v1/models"
  TENSORFACTORY_BASE_URL="file://$HOME/api/v1"
  TENSORFACTORY_API_KEY=$KEY
  export HOME XDG_CONFIG_HOME TENSORFACTORY_BASE_URL TENSORFACTORY_API_KEY
  unset CLINE_DIR CLINE_DATA_DIR CLAUDE_CONFIG_DIR 2>/dev/null || true
}

# tf <args>: run the installer, keep its output in $HOME/out; fails the case on a non-zero exit
tf() { sh "$SCRIPT" "$@" > "$HOME/out" 2>&1 || { cat "$HOME/out"; return 1; }; }

ok() { CASES=$((CASES + 1)); printf 'ok   %s\n' "$1"; }
# A failed case also shows what the last command said: a case that fails once in hundreds of runs has only that to go by.
fail() {
  CASES=$((CASES + 1)); FAILS=$((FAILS + 1)); printf 'FAIL %s: %s\n' "$1" "$2"
  if [ -s "$HOME/out" ]; then sed 's/^/     | /' "$HOME/out"; fi
}

# check <name> <command...>: one case passes when the command succeeds
check() { name=$1; shift; if "$@"; then ok "$name"; else fail "$name" "$*"; fi; }

same() { cmp -s "$1" "$2"; }
absent() { [ ! -e "$1" ]; }
jq_is() { [ "$(jq -r "$2" "$1")" = "$3" ]; }
no_key_in_output() { ! grep -q "$KEY" "$HOME/out"; }
nothing_left() { [ ! -e "$CONF/tensorfactory" ]; }

# snapshot <file...>: checksums of the files, to prove a second install changes nothing
snapshot() { for f in "$@"; do if [ -e "$f" ]; then cksum < "$f"; else echo absent; fi; done; }

# codex_writes <config.toml>: what Codex 0.179.0 does to its file when the user picks a model in /model and trusts a
# folder. It puts new keys and tables before the comment that ends the last ones, so inside our blocks.
codex_writes() {
  awk 'FNR == NR { if (/^# <<</) last = FNR; next }
    /^model = / { print "model = \"gpt-6-sol\""; root = 1; next }
    /^# <<</ && root { root = 0; print "model_reasoning_effort = \"high\"" }
    FNR == last { print "\n[projects.\"/tmp/x\"]\ntrust_level = \"trusted\"" }
    { print }' "$1" "$1" > "$HOME/x"
  cat "$HOME/x" > "$1"
}

# codex_drops <config.toml> <[table]>: Codex 0.180.0 takes a table out with every comment right above it, ours too
codex_drops() {
  awk -v t="$2" '{ l[NR] = $0; if ($0 == t) h = NR }
    END { a = h; while (a > 1 && l[a - 1] ~ /^(#.*)?$/) a--; z = h; while (z < NR && l[z + 1] !~ /^(\[.*|#.*)?$/) z++
      for (i = 1; i <= NR; i++) if (i < a || i > z) print l[i] }' "$1" > "$HOME/x"
  cat "$HOME/x" > "$1"
}

done_tests() {
  printf '%s: %d cases, %d failed\n' "$(basename "$0" .sh)" "$CASES" "$FAILS"
  [ "$FAILS" -eq 0 ]
}

# toml_ok <file>: the file parses as TOML (Python 3.11+ tomllib); prints "skip" and passes where Python is older
toml_ok() {
  if python3 -c 'import tomllib' 2>/dev/null; then
    python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$1"
  else echo "skip (no tomllib): TOML parse of $(basename "$1")"; fi
}
