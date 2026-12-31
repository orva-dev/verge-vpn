#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
IOS_DIR="$ROOT/ios-app"
CORE_SRC="$ROOT/core/src"
HEV_DIR="$IOS_DIR/third_party/hev-socks5-tunnel"
OUT_FW="$IOS_DIR/Frameworks"
BUILD_TMP="$IOS_DIR/build/xcfw_tmp"

rm -rf "$BUILD_TMP" "$OUT_FW/KestrelCore.xcframework"
mkdir -p "$BUILD_TMP" "$OUT_FW"

echo "==> [1/3] Building KestrelCore (arm64-apple-ios & arm64-apple-ios-simulator)"

build_kestrel_slice() {
    local SDK="$1"
    local TARGET="$2"
    local OUT_DIR="$BUILD_TMP/kestrel-$SDK"
    mkdir -p "$OUT_DIR"

    local CC
    CC="$(xcrun --sdk "$SDK" --find clang)"
    local SYSROOT
    SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"

    local SRCS=(
        "$CORE_SRC/sable_crypto.c"
        "$CORE_SRC/sable_proto.c"
        "$CORE_SRC/sable_cfg.c"
        "$CORE_SRC/sable_tun.c"
        "$CORE_SRC/kestrel_proxy.c"
    )
    local OBJS=()
    for src in "${SRCS[@]}"; do
        local base
        base="$(basename "$src" .c)"
        local obj="$OUT_DIR/${base}.o"
        "$CC" \
            -isysroot "$SYSROOT" \
            -target "$TARGET" \
            -std=c99 -Wall -Wextra -Werror -O3 -fvisibility=default \
            -DKESTREL_IOS_EMBEDDED \
            -I"$CORE_SRC" \
            -c "$src" -o "$obj"
        OBJS+=("$obj")
    done

    libtool -static -o "$OUT_DIR/libkestrel_ios.a" "${OBJS[@]}"
    echo "    Built $OUT_DIR/libkestrel_ios.a ($(du -h "$OUT_DIR/libkestrel_ios.a" | awk '{print $1}'))"
}

build_kestrel_slice "iphoneos"        "arm64-apple-ios17.0"
build_kestrel_slice "iphonesimulator" "arm64-apple-ios17.0-simulator"

KESTREL_HDR="$BUILD_TMP/kestrel_headers"
mkdir -p "$KESTREL_HDR"
cp "$CORE_SRC/kestrel_ios.h" "$KESTREL_HDR/kestrel_ios.h"
cat > "$KESTREL_HDR/module.modulemap" << 'EOF'
module KestrelCore {
    header "kestrel_ios.h"
    export *
}
EOF

xcodebuild -create-xcframework \
    -library "$BUILD_TMP/kestrel-iphoneos/libkestrel_ios.a" -headers "$KESTREL_HDR" \
    -library "$BUILD_TMP/kestrel-iphonesimulator/libkestrel_ios.a" -headers "$KESTREL_HDR" \
    -output "$OUT_FW/KestrelCore.xcframework"

if [ "${1:-}" = "--core-only" ] && [ -f "$OUT_FW/HevTunnel.xcframework/ios-arm64/libhev-socks5-tunnel.a" ]; then
    rm -rf "$BUILD_TMP"
    exit 0
fi
rm -rf "$OUT_FW/HevTunnel.xcframework"
echo "==> [2/3] Building HevTunnel / libhev-socks5-tunnel.a (arm64-apple-ios & arm64-apple-ios-simulator)"

build_hev_slice() {
    local SDK="$1"
    local MIN_FLAG="$2"
    local OUT_DIR="$BUILD_TMP/hev-$SDK"
    mkdir -p "$OUT_DIR"

    local CC
    CC="$(xcrun --sdk "$SDK" --find clang)"
    local AR
    AR="$(xcrun --sdk "$SDK" --find ar)"
    local SYSROOT
    SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"

    pushd "$HEV_DIR" >/dev/null
    make clean >/dev/null 2>&1 || true
    make -j"$(sysctl -n hw.ncpu)" \
        PP="$CC -isysroot $SYSROOT" \
        CC="$CC -isysroot $SYSROOT" \
        AR="$AR" \
        CFLAGS="-arch arm64 $MIN_FLAG -O3" \
        LFLAGS="-arch arm64 $MIN_FLAG" \
        static >/dev/null

    libtool -static -o "$OUT_DIR/libhev-socks5-tunnel.a" \
        bin/libhev-socks5-tunnel.a \
        third-part/lwip/bin/liblwip.a \
        third-part/yaml/bin/libyaml.a \
        third-part/hev-task-system/bin/libhev-task-system.a
    make clean >/dev/null 2>&1 || true
    popd >/dev/null

    echo "    Built $OUT_DIR/libhev-socks5-tunnel.a ($(du -h "$OUT_DIR/libhev-socks5-tunnel.a" | awk '{print $1}'))"
}

build_hev_slice "iphoneos"        "-miphoneos-version-min=17.0"
build_hev_slice "iphonesimulator" "-miphonesimulator-version-min=17.0"

HEV_HDR="$BUILD_TMP/hev_headers"
mkdir -p "$HEV_HDR"
cp "$HEV_DIR/src/hev-main.h" "$HEV_HDR/hev-main.h"
cat > "$HEV_HDR/module.modulemap" << 'EOF'
module HevTunnel {
    header "hev-main.h"
    export *
}
EOF

xcodebuild -create-xcframework \
    -library "$BUILD_TMP/hev-iphoneos/libhev-socks5-tunnel.a" -headers "$HEV_HDR" \
    -library "$BUILD_TMP/hev-iphonesimulator/libhev-socks5-tunnel.a" -headers "$HEV_HDR" \
    -output "$OUT_FW/HevTunnel.xcframework"

echo "==> [3/3] Verifying exported symbols (arm64-apple-ios)"
nm -gU "$OUT_FW/KestrelCore.xcframework/ios-arm64/libkestrel_ios.a" | grep -E "T _kestrel_ios_"
nm -gU "$OUT_FW/HevTunnel.xcframework/ios-arm64/libhev-socks5-tunnel.a" | grep -E "T _hev_socks5_tunnel_(main_from_str|quit|stats)"

rm -rf "$BUILD_TMP"
echo "SUCCESS: Built KestrelCore.xcframework and HevTunnel.xcframework in $OUT_FW"
