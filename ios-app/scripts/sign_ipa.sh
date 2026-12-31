#!/bin/bash
# Sign a Verge IPA using the Mac keychain and matching profiles for every component.
set -euo pipefail
if [ "$#" -lt 4 ]; then
    echo 'Usage: sign_ipa.sh input.ipa output.ipa "identity" app.mobileprovision [tunnel.mobileprovision] [widgets.mobileprovision]' >&2
    exit 1
fi
ROOT="$(cd "$(dirname "$0")" && pwd)"
INPUT="$1"
OUTPUT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
IDENTITY="$3"
shift 3
if [ -e "$OUTPUT" ]; then
    echo 'Choose a new output file.' >&2
    exit 1
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ditto -x -k "$INPUT" "$WORK"
APP="$WORK/Payload/Verge.app"
test -d "$APP/PlugIns/VergePacketTunnel.appex"
PROFILE="$1"
shift
/usr/bin/python3 "$ROOT/sign_bundle.py" "$APP" "$PROFILE" "$IDENTITY" "$@"
(cd "$WORK" && zip -qr -9 "$OUTPUT" Payload/Verge.app)
echo 'Signed IPA ready.'
