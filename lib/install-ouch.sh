#!/usr/bin/env bash
# Install ouch (archive compression and extraction) from GitHub releases.
set -euo pipefail

LOG_TAG=ouch
# shellcheck source=lib/common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

if command -v ouch >/dev/null 2>&1; then
  log "already installed, skipping"
  exit 0
fi

arch="$(uname -m)"
case "$arch" in
  x86_64|aarch64) ;;
  *) die "unsupported architecture: $arch" ;;
esac

asset="ouch-${arch}-unknown-linux-musl"
url="https://github.com/ouch-org/ouch/releases/latest/download/${asset}.tar.gz"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

log "downloading $url"
curl -fsSL "$url" | tar -xz -C "$tmp" "$asset/ouch"
$SUDO install -m 0755 "$tmp/$asset/ouch" /usr/local/bin/ouch
log "installed ouch"
