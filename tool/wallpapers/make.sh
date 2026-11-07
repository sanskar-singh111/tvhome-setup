#!/usr/bin/env bash
# Redraws assets/themes/dusk-peaks/wallpaper.jpg: shapes and colours from dusk_peaks.py, drawn by Flutter at 1920x1080,
# saved as JPEG at quality 86 with macOS's sips.
set -euo pipefail
cd "$(dirname "$0")/../.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
python3 -I tool/wallpapers/dusk_peaks.py "$TMP/dusk-peaks.json"
WALLPAPER_JSON="$TMP/dusk-peaks.json" WALLPAPER_PNG="$TMP/dusk-peaks.png" \
  flutter test tool/wallpapers/render_wallpaper_test.dart >/dev/null
sips -s format jpeg -s formatOptions 86 "$TMP/dusk-peaks.png" --out assets/themes/dusk-peaks/wallpaper.jpg >/dev/null
echo "assets/themes/dusk-peaks/wallpaper.jpg: $(wc -c < assets/themes/dusk-peaks/wallpaper.jpg) bytes"
