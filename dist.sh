#!/bin/bash
# 配布用 zip を作る。
#   ./dist.sh                       … アドホック署名のまま zip 化（受け取り側で quarantine 解除が必要）
#   DEVELOPER_ID="Developer ID Application: 名前 (TEAMID)" NOTARY_PROFILE=プロファイル名 ./dist.sh
#                                   … Developer ID 署名 + 公証（受け取り側はそのまま起動できる）
#   ※ NOTARY_PROFILE は事前に `xcrun notarytool store-credentials <名前>` で登録しておく
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
APP=build/MikaGitLogDiff.app
ZIP=build/MikaGitLogDiff.zip

if [ -n "${DEVELOPER_ID:-}" ]; then
  echo "==> Developer ID 署名"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "==> 公証"
    rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
  fi
fi

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "==> 配布用: $ZIP"
