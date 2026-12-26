#!/bin/bash
# Local Mac IPA re-signer using your bought Apple certificate (.p12 or Keychain identity) + .mobileprovision
# Usage:
#   ./sign_ipa.sh <input.ipa> <output-signed.ipa> "<Signing Identity Name>" <app.mobileprovision> [tunnel.mobileprovision] [widgets.mobileprovision]
set -euo pipefail

if [ "$#" -lt 4 ]; then
    echo "Usage: $0 <input.ipa> <output.ipa> <identity> <app.mobileprovision> [tunnel.mobileprovision] [widgets.mobileprovision]" >&2
    echo "Available identities:" >&2
    security find-identity -v -p codesigning >&2 || true
    exit 1
fi

IN_IPA="$1"
OUT_IPA="$2"
IDENTITY="$3"
APP_PROV="$4"
TUN_PROV="${5:-$APP_PROV}"
WDG_PROV="${6:-$APP_PROV}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

unzip -q "$IN_IPA" -d "$WORK"
APP="$WORK/Payload/Verge.app"

extract_entitlements() {
    local PROV="$1"
    local OUT_ENT="$2"
    security cms -D -i "$PROV" > "$WORK/prov.plist"
    /usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$WORK/prov.plist" > "$OUT_ENT"
}

if [ -d "$APP/PlugIns/VergePacketTunnel.appex" ]; then
    cp "$TUN_PROV" "$APP/PlugIns/VergePacketTunnel.appex/embedded.mobileprovision"
    extract_entitlements "$TUN_PROV" "$WORK/tun.ent"
    codesign --force --sign "$IDENTITY" --entitlements "$WORK/tun.ent" "$APP/PlugIns/VergePacketTunnel.appex"
fi

if [ -d "$APP/PlugIns/VergeWidgets.appex" ]; then
    cp "$WDG_PROV" "$APP/PlugIns/VergeWidgets.appex/embedded.mobileprovision"
    extract_entitlements "$WDG_PROV" "$WORK/wdg.ent"
    codesign --force --sign "$IDENTITY" --entitlements "$WORK/wdg.ent" "$APP/PlugIns/VergeWidgets.appex"
fi

cp "$APP_PROV" "$APP/embedded.mobileprovision"
extract_entitlements "$APP_PROV" "$WORK/app.ent"
codesign --force --sign "$IDENTITY" --entitlements "$WORK/app.ent" "$APP"

rm -f "$OUT_IPA"
(cd "$WORK" && zip -qr -9 "$(cd "$(dirname "$OUT_IPA")" && pwd)/$(basename "$OUT_IPA")" Payload)
echo "Signed IPA written to: $OUT_IPA"
