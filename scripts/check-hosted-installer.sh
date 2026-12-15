#!/bin/sh
# Usage: scripts/check-hosted-installer.sh. Compares the hosted installer (https://tensorfactory.ai/install.sh) with the
# install.sh asset of the newest v* release of deepvariance/tensorfactory-integrations, and warns when they differ.
# Never fails the build: drift and fetch errors are warnings (GitHub annotations under Actions), and it exits 0. Needs
# curl and an authenticated gh (GH_TOKEN in CI).
set -eu
REPO=deepvariance/tensorfactory-integrations
HOSTED=https://tensorfactory.ai/install.sh

warn() {
  if [ "${GITHUB_ACTIONS:-}" = true ]; then printf '::warning title=Hosted installer::%s\n' "$1"
  else printf 'warning: %s\n' "$1"; fi
}

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/tf-hosted.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

tag=$(gh api "repos/$REPO/releases?per_page=100" \
  --jq '[.[] | select(.draft | not) | select(.tag_name | test("^v[0-9]"))][0].tag_name // empty') || tag=
if [ -z "$tag" ]; then warn "Could not find a v* release of $REPO. Nothing compared."; exit 0; fi

asset=https://github.com/$REPO/releases/download/$tag/install.sh
if ! curl -fsSL --retry 3 -o "$tmp/release.sh" "$asset"; then
  warn "Could not download $asset. Nothing compared."; exit 0
fi
if ! curl -fsSL --retry 3 -o "$tmp/hosted.sh" "$HOSTED"; then
  warn "Could not download $HOSTED. Nothing compared."; exit 0
fi

hosted_sha=$(sha256 "$tmp/hosted.sh")
release_sha=$(sha256 "$tmp/release.sh")
if [ "$hosted_sha" = "$release_sha" ]; then
  echo "ok: $HOSTED matches install.sh from release $tag (sha256 $hosted_sha)"
  exit 0
fi

commit=$(gh api "repos/$REPO/commits/$tag" --jq .sha 2>/dev/null) || commit="the commit of $tag"
warn "$HOSTED (sha256 $hosted_sha) differs from install.sh in release $tag (sha256 $release_sha). To fix it, set INSTALL_SH_REF in deepvariance/tensorfactory's wrangler.jsonc to $commit and deploy."
