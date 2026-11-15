#!/usr/bin/env bash
# Builds the Android phone app, signed with its own release key (never the launcher's).
#
#   tool/build_android_release.sh
#
# The key is ~/.tvsetup-android-signing/tvsetup-android-release.p12, alias tvsetup-android. Its password is read from
# the login Keychain (service tvsetup-android-release-keystore, account tvsetup) into this build's environment only,
# never printed or written to a file; android/app/build.gradle.kts picks it up. The APK lands in
# build/app/outputs/flutter-apk/app-release.apk, and its certificate's SHA-256 is printed to check against the key's.
set -euo pipefail
cd "$(dirname "$0")/.."
KEY="$HOME/.tvsetup-android-signing/tvsetup-android-release.p12"
[ -f "$KEY" ] || { echo "No release key at $KEY" >&2; exit 1; }
[ -f assets/launcher/launcher.apk ] || { echo "No launcher APK: run tool/fetch_launcher.sh first" >&2; exit 1; }
# JDK 17: the Android build fails under newer JDKs (jlink).
JAVA_HOME="$(brew --prefix openjdk@17 2>/dev/null || echo /opt/homebrew/opt/openjdk@17)"
export JAVA_HOME
export ANDROID_HOME="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
TVSETUP_ANDROID_KEYSTORE_PASS="$(security find-generic-password -s tvsetup-android-release-keystore -a tvsetup -w)"
export TVSETUP_ANDROID_KEYSTORE="$KEY" TVSETUP_ANDROID_KEYSTORE_PASS
flutter build apk --release
unset TVSETUP_ANDROID_KEYSTORE_PASS
BT="$(ls -d "$ANDROID_HOME"/build-tools/*/ | sort -V | tail -1)"
"${BT}apksigner" verify --print-certs build/app/outputs/flutter-apk/app-release.apk | grep 'certificate SHA-256'
shasum -a 256 build/app/outputs/flutter-apk/app-release.apk
