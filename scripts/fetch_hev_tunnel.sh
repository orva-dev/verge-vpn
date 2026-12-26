#!/bin/bash
# Builds hev-socks5-tunnel from official upstream source for macOS All-Apps L3 TUN mode.
# Output: macos/Resources/hev-socks5-tunnel (gitignored binary)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_BIN="$ROOT/macos/Resources/hev-socks5-tunnel"
HEV_REPO="${HEV_REPO:-https://github.com/heiher/hev-socks5-tunnel.git}"
HEV_TAG="${HEV_TAG:-2.9.2}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/verge-hev-XXXXXX")"

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "==> Cloning hev-socks5-tunnel (${HEV_TAG})..."
git clone --depth 1 --branch "$HEV_TAG" --recursive "$HEV_REPO" "$TMP_DIR/hev-socks5-tunnel"

echo "==> Building hev-socks5-tunnel..."
NCPU="$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)"
make -C "$TMP_DIR/hev-socks5-tunnel" -j"$NCPU"

mkdir -p "$(dirname "$OUT_BIN")"
cp "$TMP_DIR/hev-socks5-tunnel/bin/hev-socks5-tunnel" "$OUT_BIN"
chmod +x "$OUT_BIN"

echo "==> Installed: $OUT_BIN"
ls -lh "$OUT_BIN"
