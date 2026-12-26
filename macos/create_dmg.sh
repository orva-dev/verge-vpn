#!/bin/bash
# Creates a polished macOS DMG installer with:
#   - Crisp @1x/@2x Retina gradient background with glowing arrows & Liquid Glass drop pedestals
#   - Custom Verge Liquid Glass volume icon (.VolumeIcon.icns)
#   - Exact Finder window bounds (660x420), hidden toolbar/sidebar, and centered App + Applications icons
#
# Usage:
#   ./macos/create_dmg.sh <path/to/App.app> <output.dmg> [Volume Name] [Badge Text] [en|ru]
set -euo pipefail

if [ "$#" -lt 2 ]; then
    echo "Usage: $0 <path/to/App.app> <output.dmg> [Volume Name] [Badge Text] [en|ru]" >&2
    exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
OUT_DMG="$2"
APP_BASENAME="$(basename "$APP_PATH")"
APP_TITLE="${APP_BASENAME%.app}"
VOL_NAME="${3:-$APP_TITLE}"
BADGE_TEXT="${4:-v1.3}"
DMG_LANG="${5:-en}"

if [ ! -d "$APP_PATH" ]; then
    echo "Error: app bundle not found at $APP_PATH" >&2
    exit 1
fi

mkdir -p "$(dirname "$OUT_DMG")"
OUT_DMG_ABS="$(cd "$(dirname "$OUT_DMG")" && pwd)/$(basename "$OUT_DMG")"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/verge-dmg-XXXXXX")"
STAGE_DIR="$WORK_DIR/stage"
RW_DMG="$WORK_DIR/temp_rw.dmg"
MOUNT_DIR=""

cleanup() {
    if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
        hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || hdiutil detach "$MOUNT_DIR" -force -quiet 2>/dev/null || true
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

echo "==> [1/4] Rendering Retina DMG background (${VOL_NAME} / ${BADGE_TEXT})"
RENDERER="$WORK_DIR/render_dmg_bg"
swiftc -O "$ROOT/macos/scripts/render_dmg_bg.swift" -framework AppKit -framework CoreGraphics -o "$RENDERER"
"$RENDERER" "$WORK_DIR/bg_1x.png" "$WORK_DIR/bg_2x.png" "$BADGE_TEXT" "$APP_TITLE" "$DMG_LANG"

mkdir -p "$STAGE_DIR/.background"
if command -v tiffutil >/dev/null 2>&1; then
    tiffutil -cathidpicheck "$WORK_DIR/bg_1x.png" "$WORK_DIR/bg_2x.png" -out "$STAGE_DIR/.background/background.tiff" >/dev/null
    BG_FILE="background.tiff"
else
    cp "$WORK_DIR/bg_2x.png" "$STAGE_DIR/.background/background.png"
    BG_FILE="background.png"
fi

echo "==> [2/4] Staging ${APP_BASENAME} & Applications symlink"
cp -R "$APP_PATH" "$STAGE_DIR/$APP_BASENAME"
ln -s /Applications "$STAGE_DIR/Applications"

ICON_SRC="$ROOT/macos/Resources/AppIcon.icns"

# Compute comfortable RW image size (app size + 24 MB headroom)
APP_KB="$(du -sk "$STAGE_DIR" | awk '{print $1}')"
SIZE_MB="$(( (APP_KB / 1024) + 28 ))"

echo "==> [3/4] Creating RW image (${SIZE_MB} MB) & configuring Finder window layout"
hdiutil create \
    -srcfolder "$STAGE_DIR" \
    -volname "$VOL_NAME" \
    -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" \
    -format UDRW \
    -size "${SIZE_MB}m" \
    "$RW_DMG" >/dev/null

ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DIR="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')"
if [ -z "$MOUNT_DIR" ] || [ ! -d "$MOUNT_DIR" ]; then
    echo "Error: failed to mount RW DMG" >&2
    exit 1
fi

SETFILE="$(xcrun --find SetFile 2>/dev/null || true)"
if [ -n "$SETFILE" ]; then
    "$SETFILE" -a V "$MOUNT_DIR/.background" || true
fi

# Configure Finder icon view, positions, window bounds (660x420 content), and Retina background.
# Guarded so headless runners without WindowServer still finish cleanly.
APPLESCRIPT_FILE="$WORK_DIR/layout.applescript"
cat > "$APPLESCRIPT_FILE" << EOF
tell application "Finder"
    tell disk "${VOL_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {140, 140, 800, 588}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 112
        set text size of theViewOptions to 13
        set background picture of theViewOptions to file ".background:${BG_FILE}"
        set position of item "${APP_BASENAME}" of container window to {174, 212}
        set position of item "Applications" of container window to {486, 212}
        close
        open
        update without registering applications
        delay 1.5
        close
    end tell
end tell
EOF

if osascript "$APPLESCRIPT_FILE" >/dev/null 2>&1; then
    echo "    Finder layout & Retina background applied cleanly."
else
    echo "    Note: Finder AppleScript skipped (headless/non-GUI session); DMG still contains background & icons."
fi

# Install custom volume icon AFTER Finder finishes updating so macOS preserves .VolumeIcon.icns
if [ -f "$ICON_SRC" ]; then
    cp "$ICON_SRC" "$MOUNT_DIR/.VolumeIcon.icns"
    if [ -n "$SETFILE" ]; then
        "$SETFILE" -a C "$MOUNT_DIR" || true
        "$SETFILE" -a V "$MOUNT_DIR/.VolumeIcon.icns" || true
    fi
fi

chmod -Rf go-w "$MOUNT_DIR" 2>/dev/null || true
sync
hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet
MOUNT_DIR=""

echo "==> [4/4] Compressing final UDZO installer: $OUT_DMG_ABS"
rm -f "$OUT_DMG_ABS"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUT_DMG_ABS" >/dev/null

ls -lh "$OUT_DMG_ABS"
