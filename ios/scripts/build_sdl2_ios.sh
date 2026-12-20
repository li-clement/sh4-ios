#!/bin/sh
# Builds SDL2 static library + headers for iOS arm64 into ios/frameworks/SDL2.xcframework
# Usage: sh ios/scripts/build_sdl2_ios.sh /path/to/SDL2-2.32.10
set -e
SDL_DIR="$1"
if [ -z "$SDL_DIR" ] || [ ! -d "$SDL_DIR/Xcode/SDL/SDL.xcodeproj" ]; then
  echo "Usage: sh ios/scripts/build_sdl2_ios.sh /path/to/SDL2-source-dir"
  exit 1
fi

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "ERROR: xcodebuild not active. Run:"
  echo "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  echo "  sudo xcodebuild -license accept"
  exit 1
fi

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
IOS="$ROOT/ios"
WORK="$ROOT/build/sdl2-ios-build"
OUT="$IOS/frameworks"

mkdir -p "$WORK" "$OUT/include/SDL2"
echo "Building libSDL2.a for iOS arm64 (iphoneos)..."
xcodebuild \
  -project "$SDL_DIR/Xcode/SDL/SDL.xcodeproj" \
  -target "Static Library-iOS" \
  -configuration Release \
  -sdk iphoneos \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=NO \
  IPHONEOS_DEPLOYMENT_TARGET=17.0 \
  SYMROOT="$WORK" \
  clean build

LIB_IOS="$WORK/Release-iphoneos/libSDL2.a"
cp -R "$SDL_DIR/include/"*.h "$OUT/include/SDL2/"
rm -rf "$OUT/SDL2.xcframework"
xcodebuild -create-xcframework \
  -library "$LIB_IOS" \
  -headers "$OUT/include" \
  -output "$OUT/SDL2.xcframework"

echo "Done -> $OUT/SDL2.xcframework"
