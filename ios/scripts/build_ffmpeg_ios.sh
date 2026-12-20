#!/usr/bin/env bash
# Build minimal iOS arm64 FFmpeg static XCFrameworks for Silent Hill 4 FMV playback
# (MPEG-PS demuxer + MPEG-1/2 video + MP1/MP2/MP3/PCM audio + swscale + swresample).
#
# Usage:
#   sh ios/scripts/build_ffmpeg_ios.sh /path/to/ffmpeg-source-dir [--enable]
#
# With --enable, also updates ios/project.yml (removes SH4_NO_MOVIES=1 and links
# the 5 FFmpeg XCFrameworks) and regenerates ios/sh4-ios.xcodeproj via xcodegen.

set -euo pipefail

if [ $# -lt 1 ]; then
    echo "Usage: $0 /path/to/ffmpeg-source-dir [--enable]" >&2
    exit 1
fi

FFMPEG_SRC="$(cd "$1" && pwd)"
ENABLE_PROJECT=0
if [ "${2:-}" = "--enable" ]; then
    ENABLE_PROJECT=1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_FW="$IOS_DIR/frameworks"
STAGE="/tmp/sh4-ffmpeg-ios-arm64"
BUILD_DIR="/tmp/sh4-ffmpeg-ios-build"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="$(xcrun --sdk iphoneos -f clang)"
AR="$(xcrun --sdk iphoneos -f ar)"
RANLIB="$(xcrun --sdk iphoneos -f ranlib)"
STRIP="$(xcrun --sdk iphoneos -f strip)"
MIN_IOS="17.0"
CFLAGS="-arch arm64 -isysroot $SDK -miphoneos-version-min=$MIN_IOS -O2"
LDFLAGS="-arch arm64 -isysroot $SDK -miphoneos-version-min=$MIN_IOS"

echo "==> Configuring minimal FFmpeg (iOS arm64) from $FFMPEG_SRC"
rm -rf "$STAGE" "$BUILD_DIR"
mkdir -p "$STAGE" "$BUILD_DIR" "$OUT_FW/include" "$OUT_FW/lib"

cd "$BUILD_DIR"
"$FFMPEG_SRC/configure" \
    --prefix="$STAGE" \
    --enable-cross-compile \
    --target-os=darwin \
    --arch=arm64 \
    --cc="$CC" \
    --ar="$AR" \
    --ranlib="$RANLIB" \
    --strip="$STRIP" \
    --sysroot="$SDK" \
    --extra-cflags="$CFLAGS" \
    --extra-ldflags="$LDFLAGS" \
    --enable-static \
    --disable-shared \
    --disable-programs \
    --disable-doc \
    --disable-debug \
    --disable-autodetect \
    --disable-iconv \
    --disable-zlib \
    --disable-bzlib \
    --disable-lzma \
    --disable-network \
    --disable-avdevice \
    --disable-avfilter \
    --disable-everything \
    --enable-protocol=file \
    --enable-demuxer=mpegps,mpegvideo,mp3 \
    --enable-parser=mpegvideo,mpegaudio \
    --enable-decoder=mpeg1video,mpeg2video,mp1,mp2,mp3,pcm_s16le \
    --enable-swscale \
    --enable-swresample

echo "==> Building & installing FFmpeg static libraries..."
make -j"$(sysctl -n hw.ncpu)"
make install

echo "==> Copying headers and packaging XCFrameworks into $OUT_FW ..."
cp -R "$STAGE/include/"* "$OUT_FW/include/"
cp "$STAGE/lib/"*.a "$OUT_FW/lib/"

LIBS=(libavformat libavcodec libswscale libswresample libavutil)
for lib in "${LIBS[@]}"; do
    rm -rf "$OUT_FW/${lib}.xcframework"
    xcodebuild -create-xcframework \
        -library "$STAGE/lib/${lib}.a" \
        -headers "$STAGE/include" \
        -output "$OUT_FW/${lib}.xcframework"
done

echo "==> Built 5 FFmpeg XCFrameworks in $OUT_FW"
for lib in "${LIBS[@]}"; do
    lipo -info "$OUT_FW/${lib}.xcframework/ios-arm64/${lib}.a"
done

if [ "$ENABLE_PROJECT" -eq 1 ]; then
    echo "==> Enabling FFmpeg FMVs in ios/project.yml and regenerating Xcode project..."
    python3 - "$IOS_DIR/project.yml" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
txt = txt.replace('          - "SH4_NO_MOVIES=1"\n', '')
for lib in ["libavformat", "libavcodec", "libswscale", "libswresample", "libavutil"]:
    txt = txt.replace(f"      # - framework: frameworks/{lib}.xcframework\n      #   embed: false",
                      f"      - framework: frameworks/{lib}.xcframework\n        embed: false")
p.write_text(txt)
PY
    (cd "$IOS_DIR" && xcodegen generate)
    echo "==> Done! ios/sh4-ios.xcodeproj is ready with FFmpeg FMV playback enabled."
fi
