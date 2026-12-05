#!/usr/bin/env bash
# Scan the full Git history for high-confidence credential material.
# Gitleaks is downloaded at a pinned version and verified by SHA-256 so the
# check does not depend on a mutable action tag or an unverified binary.
set -euo pipefail

version=${GITLEAKS_VERSION:-8.30.1}
sha256=${GITLEAKS_SHA256:-551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb}

if [[ -n ${GITLEAKS_BIN:-} ]]; then
  gitleaks=$GITLEAKS_BIN
else
  tmp=$(mktemp -d)
  cleanup() { rm -rf "$tmp"; }
  trap cleanup EXIT
  archive=$tmp/gitleaks_${version}_linux_x64.tar.gz
  url=https://github.com/gitleaks/gitleaks/releases/download/v${version}/gitleaks_${version}_linux_x64.tar.gz
  curl -fsSL -o "$archive" "$url"
  printf '%s  %s\n' "$sha256" "$archive" | sha256sum -c -
  tar -xzf "$archive" -C "$tmp" gitleaks
  gitleaks=$tmp/gitleaks
fi

# --redact prevents a finding from printing the matched value. --log-opts=--all
# covers every reachable ref; the CI checkout uses fetch-depth: 0.
"$gitleaks" git --config .gitleaks.toml --redact --no-banner --exit-code 1 \
  --log-opts=--all .
