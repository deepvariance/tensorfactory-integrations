#!/bin/sh
# Usage: scripts/build-packages.sh [npm|python]. Builds both packages, or the one named, into packages/*/dist (each dist
# emptied first, so it holds one build). Publishes nothing. The Python build copies install.sh in first.
set -eu
cd "$(dirname "$0")/.."
which=${1:-both}
case $which in
  both | npm | python) ;;
  *) echo "usage: scripts/build-packages.sh [npm|python]" >&2; exit 2 ;;
esac
if [ "$which" != npm ]; then
  cp install.sh packages/python/src/tensorfactory/install.sh
  (cd packages/python && rm -rf dist && uv build -q)
  ls packages/python/dist
fi
if [ "$which" != python ]; then
  (cd packages/npm && rm -rf dist && mkdir dist && npm pack --silent --pack-destination dist > /dev/null)
  ls packages/npm/dist
fi
