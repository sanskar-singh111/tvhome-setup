#!/usr/bin/env bash
# Copies the launcher build from the CleanYourTV fork into assets/launcher/, with launcher.json describing it.
# The APK isn't committed: it's built from the fork and will be signed with the release key later.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="${1:-../cleanyourtv/launcher/app/build/outputs/apk/release/app-release.apk}"
[ -f "$SRC" ] || { echo "no APK at $SRC; build the launcher first" >&2; exit 1; }
AAPT="$(ls -d /opt/homebrew/share/android-commandlinetools/build-tools/*/ 2>/dev/null | sort -V | tail -1)aapt2"
BADGING="$("$AAPT" dump badging "$SRC")"
PKG=$(printf '%s' "$BADGING" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")
VER=$(printf '%s' "$BADGING" | sed -n "s/.*versionName='\([^']*\)'.*/\1/p")
MIN=$(printf '%s' "$BADGING" | sed -n "s/^sdkVersion:'\([0-9]*\)'.*/\1/p")
mkdir -p assets/launcher
cp "$SRC" assets/launcher/launcher.apk
printf '{\n  "package": "%s",\n  "versionName": "%s",\n  "minSdk": %s,\n  "activity": ".MainActivity"\n}\n' "$PKG" "$VER" "$MIN" > assets/launcher/launcher.json
echo "launcher $PKG $VER (minSdk $MIN), $(wc -c < assets/launcher/launcher.apk) bytes"
