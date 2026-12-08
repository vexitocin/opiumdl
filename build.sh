#!/bin/bash
# Builds Opium.app with clang (Objective-C, AppKit). No Swift runtime, so it can target old OS X.
# Needs Xcode or the Command Line Tools (xcode-select --install).
#
#   MIN_X86 = oldest macOS for the Intel slice   (default 10.9)
#   SKIP_ARM=1 to build Intel only
set -euo pipefail
cd "$(dirname "$0")"

MIN_X86="${MIN_X86:-10.9}"
APP="build/Opium.app"
FLAGS=(-fobjc-arc -O2 -Wno-deprecated-declarations -Wno-unguarded-availability-new -framework Cocoa)

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling Intel slice (macOS $MIN_X86+)…"
clang "${FLAGS[@]}" -arch x86_64 -mmacosx-version-min="$MIN_X86" Sources/*.m -o build/Opium-x86_64

if [ -z "${SKIP_ARM:-}" ] && clang "${FLAGS[@]}" -arch arm64 -mmacosx-version-min=11.0 Sources/*.m -o build/Opium-arm64 2>/dev/null; then
  echo "Compiling Apple Silicon slice (macOS 11+)…"
  lipo -create build/Opium-x86_64 build/Opium-arm64 -output "$APP/Contents/MacOS/Opium"
else
  echo "Intel-only build."
  cp build/Opium-x86_64 "$APP/Contents/MacOS/Opium"
fi
rm -f build/Opium-x86_64 build/Opium-arm64

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/* "$APP/Contents/Resources/"
codesign --force --sign - "$APP" 2>/dev/null || true

echo "Built $APP"
echo "Run it with:  open $APP"
