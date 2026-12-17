#!/bin/bash
# MikaGitLogDiff.app をビルドする
set -euo pipefail
cd "$(dirname "$0")"
APP=build/MikaGitLogDiff.app
mkdir -p build
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

FLAGS=(-O -swift-version 5 -wmo)
echo "==> コンパイル (arm64)"
swiftc "${FLAGS[@]}" -target arm64-apple-macos13.0 Sources/*.swift -o build/MikaGitLogDiff-arm64
echo "==> コンパイル (x86_64)"
swiftc "${FLAGS[@]}" -target x86_64-apple-macos13.0 Sources/*.swift -o build/MikaGitLogDiff-x86_64
lipo -create build/MikaGitLogDiff-arm64 build/MikaGitLogDiff-x86_64 -output "$APP/Contents/MacOS/MikaGitLogDiff"
rm -f build/MikaGitLogDiff-arm64 build/MikaGitLogDiff-x86_64

cp Resources/Info.plist "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
  echo "==> アイコン生成"
  TMP=$(mktemp -d)
  swift scripts/make_icon.swift "$TMP/icon.png"
  mkdir -p "$TMP/AppIcon.iconset"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    d=$((s*2))
    sips -z $d $d "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$TMP/AppIcon.iconset" -o build/AppIcon.icns
  rm -rf "$TMP"
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "==> 完了: $APP"
