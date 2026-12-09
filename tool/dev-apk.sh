#!/usr/bin/env bash
# Builds an installable APK on this machine, no release needed: tool/dev-apk.sh [--skip-pocketd]
# Signed with the release keystore (~/pocket-herdr-release.jks, password in ~/pocket-herdr-release.txt,
# both outside the repo) so it installs over the released app as an update.
# Needs the JDK and Android SDK from ~/Android (docs/DEVELOPMENT.md); override with JAVA_HOME/ANDROID_HOME.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
export JAVA_HOME="${JAVA_HOME:-$HOME/Android/jdk17}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/sdk}"
export PATH="$JAVA_HOME/bin:$HOME/.cargo/bin:$HOME/development/flutter/bin:$ANDROID_HOME/platform-tools:$PATH"
jks="${POCKET_KEYSTORE:-$HOME/pocket-herdr-release.jks}"
pw="$(sed -n 's/^password: //p' "${POCKET_KEYSTORE_INFO:-$HOME/pocket-herdr-release.txt}")"
[ -f "$jks" ] && [ -n "$pw" ] || { echo "release keystore or password file missing" >&2; exit 1; }
[ "${1:-}" = "--skip-pocketd" ] || "$root/tool/build-pocketd.sh" >/dev/null
export ANDROID_KEYSTORE_B64="$(base64 -w0 "$jks")" ANDROID_KEYSTORE_PASSWORD="$pw" \
  ANDROID_KEY_PASSWORD="$pw" ANDROID_KEY_ALIAS=pocket-herdr
cd "$root/app"
flutter build apk --release --target-platform android-arm,android-arm64
out="$root/app/build/app/outputs/flutter-apk/app-release.apk"
cp "$out" "$HOME/pocket-herdr-dev.apk"
echo "APK: $HOME/pocket-herdr-dev.apk"
