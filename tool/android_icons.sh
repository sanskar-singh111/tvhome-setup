#!/usr/bin/env bash
# Renders the app icon and scales Android's adaptive icon background into the mipmap folders (108 dp per density).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
ICON_OUT="$OUT" flutter test tool/render_icon_test.dart >/dev/null
for d in mdpi:108 hdpi:162 xhdpi:216 xxhdpi:324 xxxhdpi:432; do
  dir="android/app/src/main/res/mipmap-${d%%:*}"
  mkdir -p "$dir"
  sips -z "${d##*:}" "${d##*:}" "$OUT/icon-android-1024.png" --out "$dir/ic_launcher_background.png" >/dev/null
done
rm -rf "$OUT"
echo "Android icons written"
