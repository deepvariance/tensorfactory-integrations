#!/bin/sh
# Usage: scripts/build-packages.sh [npm|python]. Builds both packages, or the one named, into packages/*/dist (each dist
# emptied first, so it holds one build). Publishes nothing. Both packages include the native installers.
set -eu
cd "$(dirname "$0")/.."
which=${1:-both}
case $which in
  both | npm | python) ;;
  *) echo "usage: scripts/build-packages.sh [npm|python]" >&2; exit 2 ;;
esac
if [ "$which" != npm ]; then
  package=packages/python/src/tensorfactory
  cp install.sh install.ps1 "$package/"
  rm -rf "$package/windows"
  mkdir "$package/windows"
  cp windows/*.ps1 "$package/windows/"
  for helper in state json tools service; do
    test -f "$package/windows/$helper.ps1" || { echo "missing windows/$helper.ps1" >&2; exit 1; }
  done
  (cd packages/python && rm -rf dist && uv build -q)
  ls packages/python/dist
fi
if [ "$which" != python ]; then
  (cd packages/npm && rm -rf dist && mkdir dist && npm pack --silent --pack-destination dist > /dev/null)
  ls packages/npm/dist
fi
