#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
IOS_DIR="$ROOT/ios-app"
BUILD_DIR="$IOS_DIR/build"
STAGE_DIR="$(mktemp -d /tmp/verge_ipa_stage.XXXXXX)"
SIMPLE_STAGE="$(mktemp -d /tmp/verge_ipa_simple.XXXXXX)"
trap 'rm -rf "$STAGE_DIR" "$SIMPLE_STAGE" "$IOS_DIR/build/LaunchAssets.xcassets"' EXIT
SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
SWIFTC="$(xcrun --sdk iphoneos --find swiftc)"

# --open creates redistributable archives without provisioning data.
case "${1:-}" in
    --open) OPEN_IPA=1 ;;
    "") OPEN_IPA=0 ;;
    *) echo "Usage: $0 [--open]" >&2; exit 2 ;;
esac
if [ "$OPEN_IPA" = 0 ]; then
# Load live Verge crypto keys (override with VERGE_KEYS_FILE env var if desired)
KEYS_FILE="${VERGE_KEYS_FILE:-$ROOT/secrets/verge_live_keys.env}"
if [ -f "$KEYS_FILE" ]; then
    # shellcheck disable=SC1090
    source "$KEYS_FILE"
else
    echo "ERROR: Keys file not found at $KEYS_FILE (copy secrets/verge_live_keys.env.example or set VERGE_KEYS_FILE)" >&2
    exit 1
fi

EFF_PSK="${VERGE_PSK:-${PSK:-}}"
EFF_SRV_PUB="${VERGE_SRV_PUB:-${SRV_PUB:-}}"
EFF_CLI_PRIV="${VERGE_CLI_PRIV:-${CLI_PRIV:-}}"
EFF_SERVER_IP="${VERGE_SERVER_IP:-${US_HOST:-${SERVER_IP:-}}}"
EFF_SERVER_PORT="${VERGE_SERVER_PORT:-${US_PORT:-${SERVER_PORT:-443}}}"
EFF_SNI="${VERGE_SNI:-${US_SNI:-${SNI:-dl.google.com}}}"
EFF_ACCESS_KEY_SHA256="${VERGE_ACCESS_KEY_SHA256:-${ACCESS_KEY_SHA256:-}}"

if [ -z "$EFF_PSK" ] || [ -z "$EFF_SRV_PUB" ] || [ -z "$EFF_CLI_PRIV" ] || [ -z "$EFF_SERVER_IP" ] || [ -z "$EFF_ACCESS_KEY_SHA256" ]; then
    echo "ERROR: Missing required keys/server_ip/access_key_sha256 in $KEYS_FILE (need PSK, SRV_PUB, CLI_PRIV, SERVER_IP, ACCESS_KEY_SHA256)" >&2
    exit 1
fi

fi

# Never silently ship a cached Kestrel built from older C sources.
"$IOS_DIR/scripts/build_xcframework.sh" --core-only

# Sync 3 Liquid Glass .icon bundles into ios-app/Resources/Icons if not already copied
ICON_SRC="$ROOT/assets/icon-composer-kit"
ICON_DST="$IOS_DIR/Resources/Icons"
mkdir -p "$ICON_DST"
if [ ! -d "$ICON_DST/AppIcon.icon" ] && [ -d "$ICON_SRC/verge-emerald.icon" ]; then
    cp -R "$ICON_SRC/verge-emerald.icon" "$ICON_DST/AppIcon.icon"
    cp -R "$ICON_SRC/verge-cobalt.icon"  "$ICON_DST/AppIconCobalt.icon"
    cp -R "$ICON_SRC/verge-amber.icon"   "$ICON_DST/AppIconAmber.icon"
fi

# Create minimal LaunchBackground color set matching VergePalette.canvas (#060708)
LAUNCH_ASSETS="$BUILD_DIR/LaunchAssets.xcassets"
rm -rf "$LAUNCH_ASSETS"
mkdir -p "$LAUNCH_ASSETS/LaunchBackground.colorset"
cat > "$LAUNCH_ASSETS/Contents.json" << 'EOF'
{ "info": { "author": "xcode", "version": 1 } }
EOF
cat > "$LAUNCH_ASSETS/LaunchBackground.colorset/Contents.json" << 'EOF'
{
  "colors": [
    {
      "color": {
        "color-space": "srgb",
        "components": { "alpha": "1.000", "blue": "0.032", "green": "0.027", "red": "0.024" }
      },
      "idiom": "universal"
    }
  ],
  "info": { "author": "xcode", "version": 1 }
}
EOF

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/Payload/Verge.app/PlugIns/VergePacketTunnel.appex" \
         "$STAGE_DIR/Payload/Verge.app/PlugIns/VergeWidgets.appex" \
         "$STAGE_DIR/actool_out"

APP_BUNDLE="$STAGE_DIR/Payload/Verge.app"
TUN_BUNDLE="$APP_BUNDLE/PlugIns/VergePacketTunnel.appex"
WDG_BUNDLE="$APP_BUNDLE/PlugIns/VergeWidgets.appex"

echo "==> [1/5] Compiling Liquid Glass iOS App Icons + Launch Assets (actool)"
xcrun actool \
    "$LAUNCH_ASSETS" \
    "$ICON_DST/AppIcon.icon" \
    "$ICON_DST/AppIconCobalt.icon" \
    "$ICON_DST/AppIconAmber.icon" \
    --compile "$APP_BUNDLE" \
    --output-format human-readable-text \
    --warnings --errors \
    --output-partial-info-plist "$STAGE_DIR/actool_out/icons_partial.plist" \
    --app-icon AppIcon \
    --include-all-app-icons \
    --enable-on-demand-resources NO \
    --optimization space \
    --development-region ru \
    --target-device iphone \
    --minimum-deployment-target 17.0 \
    --platform iphoneos >/dev/null

# Merge actool CFBundleIcons into Verge.app/Info.plist
cp "$IOS_DIR/Config/App-Info.plist" "$APP_BUNDLE/Info.plist"
python3 - "$APP_BUNDLE/Info.plist" "$STAGE_DIR/actool_out/icons_partial.plist" << 'PY'
import plistlib, sys
app_path, partial_path = sys.argv[1], sys.argv[2]
with open(app_path, "rb") as f:
    app = plistlib.load(f)
with open(partial_path, "rb") as f:
    partial = plistlib.load(f)
for k, v in partial.items():
    app[k] = v
with open(app_path, "wb") as f:
    plistlib.dump(app, f, fmt=plistlib.FMT_BINARY)
PY

printf "APPL????" > "$APP_BUNDLE/PkgInfo"

# Copy runtime resources into Verge.app (earth_geo + earth_asia + clean Liquid Glass PNG previews)
for f in earth_geo.png earth_asia.png AppIcon_emerald.png AppIcon_cobalt.png AppIcon_amber.png; do
    cp "$IOS_DIR/Resources/$f" "$APP_BUNDLE/$f"
done

if [ "$OPEN_IPA" = 0 ]; then
cat > "$APP_BUNDLE/live_config.json" << JSON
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
fi

echo "==> [2/5] Compiling VergePacketTunnel.appex (arm64-apple-ios17.0 + KestrelCore + HevTunnel)"
"$SWIFTC" \
    -O \
    -target arm64-apple-ios17.0 \
    -sdk "$SDK_PATH" \
    -application-extension \
    -module-name VergePacketTunnel \
    -I "$IOS_DIR/Frameworks/KestrelCore.xcframework/ios-arm64/Headers" \
    -I "$IOS_DIR/Frameworks/HevTunnel.xcframework/ios-arm64/Headers" \
    -L "$IOS_DIR/Frameworks/KestrelCore.xcframework/ios-arm64" \
    -L "$IOS_DIR/Frameworks/HevTunnel.xcframework/ios-arm64" \
    -lkestrel_ios \
    -lhev-socks5-tunnel \
    -framework Foundation \
    -framework NetworkExtension \
    -framework Network \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$IOS_DIR/Sources/Shared/VergeSharedConfig.swift" \
    "$IOS_DIR/Sources/PacketTunnel/PacketTunnelProvider.swift" \
    -o "$TUN_BUNDLE/VergePacketTunnel"

cp "$IOS_DIR/Config/PacketTunnel-Info.plist" "$TUN_BUNDLE/Info.plist"
plutil -convert binary1 "$TUN_BUNDLE/Info.plist"
cp "$IOS_DIR/Resources/adblock.list" "$TUN_BUNDLE/adblock.list"

echo "==> [3/5] Compiling VergeWidgets.appex (Dynamic Island Live Activity + Widgets + Control Center)"
"$SWIFTC" \
    -O \
    -parse-as-library \
    -target arm64-apple-ios17.0 \
    -sdk "$SDK_PATH" \
    -application-extension \
    -module-name VergeWidgets \
    -framework SwiftUI \
    -framework UIKit \
    -framework Foundation \
    -framework WidgetKit \
    -framework ActivityKit \
    -framework AppIntents \
    -framework NetworkExtension \
    "$IOS_DIR/Sources/Shared/VergeSharedConfig.swift" \
    "$IOS_DIR/Sources/Shared/VergeActivityAttributes.swift" \
    "$IOS_DIR/Sources/Shared/LocalizationAndTheme_iOS.swift" \
    "$IOS_DIR/Sources/Shared/FlagViews.swift" \
    "$IOS_DIR/Sources/Widgets/VergeWidgets.swift" \
    -o "$WDG_BUNDLE/VergeWidgets"

cp "$IOS_DIR/Config/Widgets-Info.plist" "$WDG_BUNDLE/Info.plist"
plutil -convert binary1 "$WDG_BUNDLE/Info.plist"

echo "==> [4/5] Compiling Main App: Verge (SwiftUI arm64-apple-ios17.0)"
"$SWIFTC" \
    -O \
    -parse-as-library \
    -target arm64-apple-ios17.0 \
    -sdk "$SDK_PATH" \
    -module-name Verge \
    -framework SwiftUI \
    -framework UIKit \
    -framework Foundation \
    -framework Combine \
    -framework NetworkExtension \
    -framework Network \
    -framework CryptoKit \
    -framework ActivityKit \
    -framework WidgetKit \
    -framework AppIntents \
    -framework AVFoundation \
    "$IOS_DIR/Sources/Shared/VergeSharedConfig.swift" \
    "$IOS_DIR/Sources/Shared/VergeActivityAttributes.swift" \
    "$IOS_DIR/Sources/Shared/LocalizationAndTheme_iOS.swift" \
    "$IOS_DIR/Sources/Shared/FlagViews.swift" \
    "$IOS_DIR/Sources/Shared/MotionViews_iOS.swift" \
    "$IOS_DIR/Sources/App/VergeIOSEngine.swift" \
    "$IOS_DIR/Sources/App/QRScannerView_iOS.swift" \
    "$IOS_DIR/Sources/App/SpeedTestView_iOS.swift" \
    "$IOS_DIR/Sources/App/ProxyAndLocationSheets_iOS.swift" \
    "$IOS_DIR/Sources/App/ContentView_iOS.swift" \
    "$IOS_DIR/Sources/App/VergeIOSApp.swift" \
    -o "$APP_BUNDLE/Verge"

echo "==> [5/5] Embedding clean capability entitlements & packaging IPAs"
# Strip macOS FinderInfo/provenance xattrs so codesign succeeds cleanly
xattr -cr "$STAGE_DIR"
# Ad-hoc sign with clean capability entitlements (no fake TeamID) so ESign/Feather/Sideloadly/zsign
# read exact NetworkExtension + AppGroup entitlements and replace cleanly with the buyer's cert.
codesign --force --sign - --entitlements "$IOS_DIR/Config/VergePacketTunnel.entitlements" "$TUN_BUNDLE"
codesign --force --sign - --entitlements "$IOS_DIR/Config/VergeWidgets.entitlements" "$WDG_BUNDLE"
codesign --force --sign - --entitlements "$IOS_DIR/Config/Verge.entitlements" "$APP_BUNDLE"

# Package 1: Full IPA (VPN + Dynamic Island Live Activity + Widgets + Control Center)
if [ "$OPEN_IPA" = 1 ]; then
    test ! -e "$APP_BUNDLE/live_config.json"
    BUILD_DIR="$BUILD_DIR/open"
    mkdir -p "$BUILD_DIR"
fi
APP_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$IOS_DIR/Config/App-Info.plist")"
rm -f "$BUILD_DIR/Verge-iOS.ipa" "$BUILD_DIR/Verge-iOS-${APP_VER}.ipa"
(cd "$STAGE_DIR" && zip -qr -9 "$BUILD_DIR/Verge-iOS.ipa" Payload)
cp "$BUILD_DIR/Verge-iOS.ipa" "$BUILD_DIR/Verge-iOS-${APP_VER}.ipa"

# Package 2: Single-Extension Simple IPA (VPN-only: Verge.app + VergePacketTunnel.appex)
# Maximum compatibility for signers / certificates that only support 1 plugin extension.
rm -rf "$SIMPLE_STAGE/Payload"
mkdir -p "$SIMPLE_STAGE/Payload"
ditto --norsrc "$APP_BUNDLE" "$SIMPLE_STAGE/Payload/Verge.app"
rm -rf "$SIMPLE_STAGE/Payload/Verge.app/PlugIns/VergeWidgets.appex" \
       "$SIMPLE_STAGE/Payload/Verge.app/_CodeSignature" \
       "$SIMPLE_STAGE/Payload/Verge.app/PlugIns/VergePacketTunnel.appex/_CodeSignature"
xattr -cr "$SIMPLE_STAGE" 2>/dev/null || true
codesign --force --sign - --entitlements "$IOS_DIR/Config/VergePacketTunnel.entitlements" "$SIMPLE_STAGE/Payload/Verge.app/PlugIns/VergePacketTunnel.appex"
codesign --force --sign - --entitlements "$IOS_DIR/Config/Verge.entitlements" "$SIMPLE_STAGE/Payload/Verge.app"

rm -f "$BUILD_DIR/Verge-iOS-Simple.ipa" "$BUILD_DIR/Verge-iOS-Simple-${APP_VER}.ipa"
(cd "$SIMPLE_STAGE" && zip -qr -9 "$BUILD_DIR/Verge-iOS-Simple.ipa" Payload)
cp "$BUILD_DIR/Verge-iOS-Simple.ipa" "$BUILD_DIR/Verge-iOS-Simple-${APP_VER}.ipa"

echo ""
echo "=========================================================="
echo "BUILT READY-TO-SIGN iOS IPAs (v${APP_VER}):"
ls -lh "$BUILD_DIR/Verge-iOS.ipa" "$BUILD_DIR/Verge-iOS-Simple.ipa"
echo "=========================================================="
