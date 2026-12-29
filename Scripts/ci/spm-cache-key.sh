#!/bin/bash
# Prints the key of the Tart runner's local Swift package cache for the
# checkout at $1 (default: here): a hash of every Package.swift under
# Packages/ (the AetherEngine `exact:` pin and its traits) and project.yml's
# top-level `packages:` block, the inputs setup-ios-project's actions/cache key
# is made of. setup-ios-project compares it with the cache's stored key, and
# Scripts/ci-runner/refresh-package-cache.sh writes it beside a new cache, so
# the two can't disagree. The Xcode version isn't in it: the cache holds
# package sources, which don't depend on it.
set -eo pipefail
cd "${1:-.}"
block=$(awk '/^packages:/ { f = 1; print; next } f && /^[^ #]/ { exit } f' project.yml)
if [ -z "$block" ]; then
  echo "spm-cache-key.sh: no top-level 'packages:' block in project.yml" >&2
  exit 1
fi
{
  printf '%s\n' "$block"
  find Packages -name Package.swift -type f 2>/dev/null | LC_ALL=C sort | while read -r f; do
    printf '== %s\n' "$f"; cat "$f"
  done
} | shasum -a 256 | cut -c1-16
