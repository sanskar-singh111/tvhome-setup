#!/usr/bin/env bash
# Builds the launcher from the CleanYourTV fork with this app's launcher ID and signs it with the release key.
#
#   tool/build_launcher.sh [path to the fork]        (default ../cleanyourtv)
#
# The key is ~/.tvhome-signing/tvhome-release.p12; its password is read from the login Keychain (service
# tvhome-release-keystore) straight into apksigner's environment, never printed or written anywhere. The fork's own
# release build is left as it was. The signed APK lands in work/launcher-build/ (ignored by git); tool/fetch_launcher.sh
# then copies it into assets/launcher/.
set -euo pipefail
cd "$(dirname "$0")/.."
FORK="$(cd "${1:-../cleanyourtv}" && pwd)"
OUT="$PWD/work/launcher-build"
ID=io.github.sanskar_singh111.tvhome
KEY="$HOME/.tvhome-signing/tvhome-release.p12"
# Always JDK 17: the Android build fails under newer JDKs (jlink), whatever JAVA_HOME the shell has.
JAVA_HOME="$(brew --prefix openjdk@17 2>/dev/null || echo /opt/homebrew/opt/openjdk@17)"
if [ ! -x "$JAVA_HOME/bin/java" ] || ! "$JAVA_HOME/bin/java" -version 2>&1 | grep -q 'version "17'; then
  echo "JDK 17 not found at $JAVA_HOME. Install it with: brew install openjdk@17" >&2
  exit 1
fi
export JAVA_HOME
export ANDROID_HOME="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
export PATH="$JAVA_HOME/bin:$PATH"
BT="$(ls -d "$ANDROID_HOME"/build-tools/*/ | sort -V | tail -1)"
mkdir -p "$OUT"
BUILT="$FORK/launcher/app/build/outputs/apk/release/app-release.apk"
[ -f "$BUILT" ] && cp "$BUILT" "$OUT/previous-fork-build.apk"
(cd "$FORK/launcher" && ./gradlew assembleRelease -q --console=plain -PlauncherApplicationId=$ID)
cp "$BUILT" "$OUT/tvhome-unsigned.apk"
[ -f "$OUT/previous-fork-build.apk" ] && cp "$OUT/previous-fork-build.apk" "$BUILT"   # the fork's build as it was
TVHOME_KS_PASS="$(security find-generic-password -s tvhome-release-keystore -a tvhome -w)"
export TVHOME_KS_PASS
"${BT}apksigner" sign --ks "$KEY" --ks-type PKCS12 --ks-key-alias tvhome \
  --ks-pass env:TVHOME_KS_PASS --key-pass env:TVHOME_KS_PASS \
  --out "$OUT/tvhome-release.apk" "$OUT/tvhome-unsigned.apk"
unset TVHOME_KS_PASS
"${BT}apksigner" verify --print-certs "$OUT/tvhome-release.apk" | grep 'certificate SHA-256'
shasum -a 256 "$OUT/tvhome-release.apk"
