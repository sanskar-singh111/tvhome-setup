#!/usr/bin/env bash
# Puts assets/launcher/launcher.apk into the Mac or Windows app that CI built, for a release whose launcher isn't
# published, so CI couldn't fetch it: tool/put_launcher_in.sh <TV Setup.app | folder with the Windows app>
# launcher.json is committed, so the app already describes this launcher; the script checks that the two match. The Mac
# app is signed again ad hoc, as CI signs it, with the entitlements it had.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; APP="$1"; NEW="$HERE/assets/launcher"
OLD="$(find "$APP" -type d -path '*flutter_assets/assets/launcher' | head -1)"
[ -n "$OLD" ] || { echo "no launcher folder in $APP" >&2; exit 1; }
cmp "$OLD/launcher.json" "$NEW/launcher.json" || { echo "launcher.json differs: built from another commit" >&2; exit 1; }
cp "$NEW/launcher.apk" "$OLD/launcher.apk"
case "$APP" in *.app)
  # The assets sit in App.framework, so that is signed first, then the app around it.
  codesign --force --sign - "$APP/Contents/Frameworks/App.framework"
  codesign --force --sign - --preserve-metadata=entitlements,flags,runtime "$APP"
  codesign --verify --deep --strict "$APP" ;;
esac
cmp "$OLD/launcher.apk" "$NEW/launcher.apk" && echo "launcher in place: $(shasum -a 256 "$OLD/launcher.apk" | cut -d' ' -f1)"
