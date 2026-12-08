#!/bin/sh
# Usage: scripts/build-packages.sh  (builds the npm and Python packages into packages/*/dist; publishes nothing)
set -eu
cd "$(dirname "$0")/.."
cp install.sh packages/python/src/tensorfactory/install.sh
(cd packages/python && rm -rf dist && uv build -q)
(cd packages/npm && mkdir -p dist && npm pack --silent --pack-destination dist > /dev/null)
ls packages/python/dist packages/npm/dist
