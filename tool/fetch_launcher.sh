#!/usr/bin/env bash
# Copies a launcher APK into assets/launcher/, with launcher.json describing it (app ID, version, minimum Android and
# the main activity's full class name). The APK isn't committed. The release build is the fork built with
# -PlauncherApplicationId=io.github.sanskar_singh111.tvhome and signed with the release key (see README).
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="${1:-../cleanyourtv/launcher/app/build/outputs/apk/release/app-release.apk}"
[ -f "$SRC" ] || { echo "no APK at $SRC; build the launcher first" >&2; exit 1; }
AAPT="$(ls -d /opt/homebrew/share/android-commandlinetools/build-tools/*/ 2>/dev/null | sort -V | tail -1)aapt2"
BADGING="$("$AAPT" dump badging "$SRC")"
PKG=$(printf '%s' "$BADGING" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")
VER=$(printf '%s' "$BADGING" | sed -n "s/.*versionName='\([^']*\)'.*/\1/p")
MIN=$(printf '%s' "$BADGING" | sed -n "s/^sdkVersion:'\([0-9]*\)'.*/\1/p")
ACT=$(printf '%s' "$BADGING" | sed -n "s/^leanback-launchable-activity: name='\([^']*\)'.*/\1/p" | head -1)
mkdir -p assets/launcher
cp "$SRC" assets/launcher/launcher.apk
printf '{\n  "package": "%s",\n  "versionName": "%s",\n  "minSdk": %s,\n  "activity": "%s"\n}\n' "$PKG" "$VER" "$MIN" "$ACT" > assets/launcher/launcher.json
echo "launcher $PKG $VER (minSdk $MIN), $(wc -c < assets/launcher/launcher.apk) bytes"
