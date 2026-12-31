#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MACOS_DIR="$ROOT/macos"
CORE_DIR="$ROOT/core"
BUILD_DIR="${VERGE_BUILD_DIR:-$ROOT/build}"

PROMO_ONLY=0
LIVE_ONLY=0
OPEN_LIVE=0
for arg in "$@"; do
    case "$arg" in
        --promo-only) PROMO_ONLY=1 ;;
        --live-only)  LIVE_ONLY=1 ;;
        --open-live)  OPEN_LIVE=1 ;;
        -h|--help)
            echo "Usage: $0 [--promo-only | --live-only | --open-live]"
            echo "  --open-live : Builds public Verge.app with kestrel-proxy & TUN helper (zero bundled secrets; users paste verge:// link)"
            echo "Env: VERGE_KEYS_FILE=/path/to/verge_live_keys.env (or VERGE_PSK/VERGE_SRV_PUB/VERGE_CLI_PRIV/VERGE_SERVER_IP)"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

ARCH="$(uname -m)"
if [ "$ARCH" = "arm64" ]; then
    SWIFT_TARGET="${SWIFT_TARGET:-arm64-apple-macosx14.0}"
else
    SWIFT_TARGET="${SWIFT_TARGET:-x86_64-apple-macosx14.0}"
fi

# Load live secrets from external file (VERGE_KEYS_FILE or local gitignored secrets/verge_live_keys.env)
KEYS_FILE="${VERGE_KEYS_FILE:-$ROOT/secrets/verge_live_keys.env}"
if [ "$PROMO_ONLY" != "1" ] && [ "$OPEN_LIVE" != "1" ] && [ -f "$KEYS_FILE" ]; then
    # shellcheck disable=SC1090
    source "$KEYS_FILE"
fi

EFF_PSK="${VERGE_PSK:-${PSK:-}}"
EFF_SRV_PUB="${VERGE_SRV_PUB:-${SRV_PUB:-}}"
EFF_CLI_PRIV="${VERGE_CLI_PRIV:-${CLI_PRIV:-}}"
EFF_SERVER_IP="${VERGE_SERVER_IP:-${US_HOST:-${SERVER_IP:-}}}"
EFF_SERVER_PORT="${VERGE_SERVER_PORT:-${US_PORT:-${SERVER_PORT:-443}}}"
EFF_SNI="${VERGE_SNI:-${US_SNI:-${SNI:-dl.google.com}}}"
EFF_ACCESS_KEY_SHA256="${VERGE_ACCESS_KEY_SHA256:-${ACCESS_KEY_SHA256:-}}"

HAS_LIVE_KEYS=0
if [ -n "$EFF_PSK" ] && [ -n "$EFF_SRV_PUB" ] && [ -n "$EFF_CLI_PRIV" ] && [ -n "$EFF_SERVER_IP" ]; then
    HAS_LIVE_KEYS=1
fi

if [ "$LIVE_ONLY" = "1" ] && [ "$HAS_LIVE_KEYS" != "1" ]; then
    echo "Error: --live-only requested, but keys are missing." >&2
    echo "Provide VERGE_KEYS_FILE (see secrets/verge_live_keys.env.example) or VERGE_* env vars." >&2
    exit 1
fi

mkdir -p "$BUILD_DIR"

# Compile native C99 Kestrel v6 core binary, TUN daemon & optional macOS hev-socks5-tunnel when building Live or Open-Live app
if [ "$PROMO_ONLY" != "1" ] && { [ "$HAS_LIVE_KEYS" = "1" ] || [ "$OPEN_LIVE" = "1" ]; }; then
    echo "==> Building core/kestrel-proxy & core/verge-tun-daemon (C99, -O3)"
    make -C "$CORE_DIR" -B kestrel-proxy verge-tun-daemon

    if [ ! -f "$MACOS_DIR/Resources/hev-socks5-tunnel" ] && [ -f "$ROOT/ios-app/third_party/hev-socks5-tunnel/Makefile" ]; then
        echo "==> Building macOS hev-socks5-tunnel from bundled third_party sources"
        HEV_TMP="$(mktemp -d "${TMPDIR:-/tmp}/verge-hev-mac-XXXXXX")"
        cp -R "$ROOT/ios-app/third_party/hev-socks5-tunnel/." "$HEV_TMP/"
        NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
        if make -C "$HEV_TMP" -j"$NCPU" >/dev/null 2>&1 && [ -f "$HEV_TMP/bin/hev-socks5-tunnel" ]; then
            cp "$HEV_TMP/bin/hev-socks5-tunnel" "$MACOS_DIR/Resources/hev-socks5-tunnel"
            chmod +x "$MACOS_DIR/Resources/hev-socks5-tunnel"
        fi
        rm -rf "$HEV_TMP"
    fi
fi

build_variant() {
    local APP_NAME="$1"
    local BUNDLE_ID="$2"
    local EXTRA_SWIFT_FLAGS="$3"
    local INCLUDE_LIVE="$4"

    local APP_DIR="$BUILD_DIR/${APP_NAME}.app"
    local CONTENTS="$APP_DIR/Contents"
    rm -rf "$APP_DIR"
    mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

    # Info.plist
    sed -e "s|<string>Verge</string>|<string>${APP_NAME}</string>|g" \
        -e "s|<string>io.verge.kestrel.mac</string>|<string>${BUNDLE_ID}</string>|g" \
        "$MACOS_DIR/Info.plist" > "$CONTENTS/Info.plist"

    # Earth & Liquid Glass themed icon assets
    for f in earth_geo.png earth_asia.png AppIcon.icns AppIcon_emerald.png AppIcon_cobalt.png AppIcon_amber.png; do
        if [ -f "$MACOS_DIR/Resources/$f" ]; then
            cp "$MACOS_DIR/Resources/$f" "$CONTENTS/Resources/$f"
        fi
    done

    # Live bundle includes kestrel-proxy + verge-tun-daemon + hev-socks5-tunnel + verge_tun_helper.sh + adblock.list + live_config.json
    if [ "$INCLUDE_LIVE" = "1" ]; then
        cp "$CORE_DIR/kestrel-proxy" "$CONTENTS/Resources/kestrel-proxy"
        chmod +x "$CONTENTS/Resources/kestrel-proxy"

        if [ -f "$CORE_DIR/verge-tun-daemon" ]; then
            cp "$CORE_DIR/verge-tun-daemon" "$CONTENTS/Resources/verge-tun-daemon"
            chmod +x "$CONTENTS/Resources/verge-tun-daemon"
        fi

        if [ -f "$MACOS_DIR/Resources/hev-socks5-tunnel" ]; then
            cp "$MACOS_DIR/Resources/hev-socks5-tunnel" "$CONTENTS/Resources/hev-socks5-tunnel"
            chmod +x "$CONTENTS/Resources/hev-socks5-tunnel"
        else
            echo "Note: macos/Resources/hev-socks5-tunnel not found; L3 TUN mode will require running scripts/fetch_hev_tunnel.sh"
        fi

        if [ -f "$MACOS_DIR/Resources/verge_tun_helper.sh" ]; then
            cp "$MACOS_DIR/Resources/verge_tun_helper.sh" "$CONTENTS/Resources/verge_tun_helper.sh"
            chmod +x "$CONTENTS/Resources/verge_tun_helper.sh"
        fi

        if [ -f "$MACOS_DIR/Resources/adblock.list" ]; then
            cp "$MACOS_DIR/Resources/adblock.list" "$CONTENTS/Resources/adblock.list"
        fi

        if [ "$HAS_LIVE_KEYS" = "1" ] && [ "$OPEN_LIVE" != "1" ]; then
            cat << JSON > "$CONTENTS/Resources/live_config.json"
{
  "psk": "${EFF_PSK}",
  "srv_pub": "${EFF_SRV_PUB}",
  "cli_priv": "${EFF_CLI_PRIV}",
  "server_ip": "${EFF_SERVER_IP}",
  "server_port": ${EFF_SERVER_PORT},
  "sni": "${EFF_SNI}",
  "access_key_sha256": "${EFF_ACCESS_KEY_SHA256}"
}
JSON
            chmod 600 "$CONTENTS/Resources/live_config.json"
        fi
    fi

    echo "==> Compiling ${APP_NAME}.app (${SWIFT_TARGET})"
    # shellcheck disable=SC2086
    swiftc \
        -O \
        -parse-as-library \
        -target "$SWIFT_TARGET" \
        $EXTRA_SWIFT_FLAGS \
        -framework SwiftUI \
        -framework AppKit \
        -framework Foundation \
        -framework Combine \
        "$MACOS_DIR/Sources/VergeApp.swift" \
        "$MACOS_DIR/Sources/MenuBarView.swift" \
        "$MACOS_DIR/Sources/LocalizationAndTheme.swift" \
        "$MACOS_DIR/Sources/FlagViews.swift" \
        "$MACOS_DIR/Sources/EngineUpdates.swift" \
        "$MACOS_DIR/Sources/TunnelHealth.swift" \
        "$MACOS_DIR/Sources/KestrelEngine.swift" \
        "$MACOS_DIR/Sources/MotionViews.swift" \
        "$MACOS_DIR/Sources/ContentView.swift" \
        -o "$CONTENTS/MacOS/${APP_NAME}"

    echo "Built: $APP_DIR"
}

if [ "$PROMO_ONLY" != "1" ] && { [ "$HAS_LIVE_KEYS" = "1" ] || [ "$OPEN_LIVE" = "1" ]; }; then
    build_variant "Verge" "io.verge.kestrel.live" "" "1"
elif [ "$PROMO_ONLY" != "1" ]; then
    echo "Skipping Live Verge.app (no secrets provided; use --open-live or set VERGE_KEYS_FILE)."
fi

if [ "$LIVE_ONLY" != "1" ] && [ "$OPEN_LIVE" != "1" ]; then
    build_variant "Verge Promo" "io.verge.kestrel.promo" "-DVERGE_PROMO" "0"
fi
