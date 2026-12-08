#!/bin/sh
# Usage: scripts/check.sh [repo-root]. Level 1 (static): every config under agents/, sdks/ and apps/ parses
# (.json, .jsonc, .toml, .yaml, .yml; CONTEXT_TOKENS and MAX_OUTPUT_TOKENS read as 1), and every tool README has a
# "## Status" section whose first line starts with "Verified on " or "Not run yet" (a leading "- " is allowed). No tracked
# text file names the old API host (tensorfactory.ai/v1, now api.tensorfactory.ai/v1) or a retired model. Needs Python
# 3.11+ (tomllib), and PyYAML or Ruby for YAML.

set -u
ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
fails=0
checked=0

fail() { printf 'FAIL %s: %s\n' "$1" "$2"; fails=$((fails + 1)); }

PY=
for p in python3 python3.14 python3.13 python3.12 python3.11; do
  if command -v "$p" >/dev/null 2>&1 && "$p" -c 'import tomllib' 2>/dev/null; then PY=$p; break; fi
done

YAML=
if [ -n "$PY" ] && "$PY" -I -c 'import yaml' 2>/dev/null; then YAML=python
elif command -v ruby >/dev/null 2>&1 && ruby -ryaml -e '' 2>/dev/null; then YAML=ruby
fi

# Parses one file. $1 is json, jsonc, toml or yaml; $2 is the path.
parse_py() {
  "$PY" -I -c '
import json, re, sys

def jsonc(t):
    out, i, n, s = [], 0, len(t), False
    while i < n:
        c = t[i]
        if s:
            out.append(c)
            if c == "\\" and i + 1 < n: out.append(t[i + 1]); i += 1
            elif c == "\"": s = False
        elif c == "\"": s = True; out.append(c)
        elif t.startswith("//", i):
            while i < n and t[i] != "\n": i += 1
            continue
        elif t.startswith("/*", i):
            j = t.find("*/", i + 2)
            if j < 0: raise ValueError("unclosed /* comment")
            i = j + 2; continue
        else: out.append(c)
        i += 1
    t = "".join(out)
    out, i, n, s = [], 0, len(t), False
    while i < n:
        c = t[i]
        if s:
            out.append(c)
            if c == "\\" and i + 1 < n: out.append(t[i + 1]); i += 1
            elif c == "\"": s = False
        elif c == "\"": s = True; out.append(c)
        elif not (c == "," and re.match(r"\s*[}\]]", t[i + 1:])): out.append(c)
        i += 1
    return "".join(out)

kind, path = sys.argv[1], sys.argv[2]
t = re.sub(r"\b(CONTEXT_TOKENS|MAX_OUTPUT_TOKENS)\b", "1", open(path, encoding="utf-8").read())
try:
    if kind == "json": json.loads(t)
    elif kind == "jsonc": json.loads(jsonc(t))
    elif kind == "toml":
        import tomllib; tomllib.loads(t)
    else:
        import yaml; list(yaml.safe_load_all(t))
except Exception as e:
    sys.exit(" ".join(f"{type(e).__name__}: {e}".split()))
' "$1" "$2"
}

parse_ruby_yaml() {
  ruby -ryaml -e 'begin; YAML.load_stream(File.read(ARGV[0]).gsub(/\b(CONTEXT_TOKENS|MAX_OUTPUT_TOKENS)\b/, "1"))
    rescue StandardError, Psych::SyntaxError => e; warn e.message; exit 1; end' "$1"
}

list=$(mktemp "${TMPDIR:-/tmp}/tf-check.XXXXXX") || exit 2
trap 'rm -f "$list"' EXIT
for top in agents sdks apps; do
  [ -d "$ROOT/$top" ] || continue
  find "$ROOT/$top" -name node_modules -prune -o -type f \
    \( -name '*.json' -o -name '*.jsonc' -o -name '*.toml' -o -name '*.yaml' -o -name '*.yml' \) -print >>"$list"
done

while IFS= read -r f; do
  rel=${f#"$ROOT"/}
  case "$f" in
    *.jsonc) kind=jsonc ;;
    *.json) kind=json ;;
    *.toml) kind=toml ;;
    *) kind=yaml ;;
  esac
  checked=$((checked + 1))
  if [ -z "$PY" ]; then fail "$rel" "no Python 3.11+ with tomllib, cannot parse"; continue; fi
  rc=0
  if [ "$kind" != yaml ]; then err=$(parse_py "$kind" "$f" 2>&1) || rc=$?
  elif [ "$YAML" = python ]; then err=$(parse_py yaml "$f" 2>&1) || rc=$?
  elif [ "$YAML" = ruby ]; then err=$(parse_ruby_yaml "$f" 2>&1) || rc=$?
  else fail "$rel" "no YAML parser (install PyYAML or Ruby)"; continue
  fi
  if [ "$rc" -eq 0 ]; then printf 'ok   %s\n' "$rel"; else fail "$rel" "$(printf '%s' "$err" | tail -n 1)"; fi
done <"$list"

for d in "$ROOT"/agents/*/ "$ROOT"/sdks/*/ "$ROOT"/apps/*/; do
  [ -d "$d" ] || continue
  rel=${d#"$ROOT"/}
  readme=${d}README.md
  checked=$((checked + 1))
  if [ ! -f "$readme" ]; then fail "$rel" "no README.md"; continue; fi
  line=$(awk '/^## Status[[:space:]]*$/ { s = 1; next } s && NF { print; exit }' "$readme" | tr -d '\r')
  line=${line#- }
  case $line in
    "Verified on "* | "Not run yet" | "Not run yet"[.:,\ ]*) printf 'ok   %sREADME.md\n' "$rel" ;;
    *) fail "${rel}README.md" "no \"## Status\" section starting with \"Verified on\" or \"Not run yet\"" ;;
  esac
done

# old API host and retired models, in tracked text files (git grep -I skips binaries such as the .vsix)
if command -v git >/dev/null 2>&1 && git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  checked=$((checked + 1))
  old=$(git -C "$ROOT" grep -InE '(^|[^.a-z])tensorfactory\.ai/v1|openai/gpt-oss-20b|qwen/qwen3-8b|meta-llama/llama-3\.3-70b' \
    -- . ':!scripts/check.sh' || :)
  if [ -n "$old" ]; then printf '%s\n' "$old" | sed 's/^/     /'; fail "repo" "the old API host or a retired model is named (above)"
  else printf 'ok   no old API host or retired model\n'; fi
fi

printf '%s checked, %s failed\n' "$checked" "$fails"
[ "$fails" -eq 0 ]
