#!/bin/sh
# Usage: scripts/release-notes.sh CHANGELOG VERSION. Prints the body of VERSION's section in CHANGELOG: the lines under
# its "## " heading ("## 0.2.1", "## [0.2.1] - 2026-12-15" or "## v0.2.1") up to the next "## " heading, without
# link definitions and leading or trailing blank lines. Exits 1 with no output when there is no such section or it is
# empty. CI uses it for the notes of the cli-v<version> GitHub release.
set -eu
[ $# -eq 2 ] || { echo "usage: scripts/release-notes.sh CHANGELOG VERSION" >&2; exit 2; }
awk -v ver="$2" '
  /^## / {
    if (on) exit
    h = $2; sub(/^\[/, "", h); sub(/\]$/, "", h); sub(/^v/, "", h)
    if (h == ver) on = 1
    next
  }
  on && !/^\[[^]]+\]: / {
    lines[++n] = $0
    if ($0 ~ /[^[:space:]]/) { if (!first) first = n; last = n }
  }
  END {
    if (!first) exit 1
    for (i = first; i <= last; i++) print lines[i]
  }
' "$1"
