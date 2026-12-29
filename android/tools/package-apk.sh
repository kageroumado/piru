#!/bin/zsh
# Packages the Android Swift that build-app.sh compiled into an APK (PIRU_CONFIG=release for
# the release APK, debug otherwise) and prints its path. PIRU_INSTALL=1 also installs it on the
# attached emulator or phone; it is off by default because an install stops the running app,
# ending whatever it was doing there. PIRU_UNSIGNED=1 leaves a release APK unsigned, for a
# build host without the release key; sign it with sign-apk.sh where the key is.
set -e
TOOLS="${0:A:h}"
. "$TOOLS/env.sh"
. "$TOOLS/native-libs.sh"
piru_require_java || exit 1
piru_require_command gradle "brew install gradle" || exit 1
mkdir -p "$PIRU_ANDROID_BUILD"
CONFIG="${PIRU_CONFIG:-debug}"
# A measuring build (PIRU_PROFILE, app/build.gradle.kts) is never signed with the release key.
if [[ -n "${PIRU_PROFILE:-}" && $CONFIG == release && -z "${PIRU_UNSIGNED:-}" ]]; then
    piru_error "PIRU_PROFILE builds are for measuring: set PIRU_UNSIGNED=1 and sign with a debug key"
    exit 1
fi
piru_link_native_libs "$CONFIG" || exit 1
cd "$PIRU_ANDROID_STAGE/Android"
LOG="$PIRU_ANDROID_BUILD/gradle.log"
SKIP_BRIDGE_ANDROID_BUILD_DISABLED=1 SKIP_BRIDGE_ROBOLECTRIC_BUILD_DISABLED=1 \
    gradle "assemble${(C)${PIRU_CONFIG:-debug}}" --console=plain > "$LOG" 2>&1 || { grep -E '^e: |What went wrong' -A4 "$LOG" | head -40; exit 1; }
OUT="$PIRU_ANDROID_STAGE/.build/Android/app/outputs/apk/$CONFIG"
BUILT="$OUT/app-$CONFIG.apk"
[[ $CONFIG == release ]] && BUILT="$OUT/app-release-unsigned.apk"
piru_check_native_libs "$BUILT" lib || exit 1
if [[ $CONFIG == release && -n "${PIRU_UNSIGNED:-}" ]]; then
    echo "$OUT/app-release-unsigned.apk"
    exit 0
elif [[ $CONFIG == release ]]; then
    APK="$OUT/app-release.apk"
    "$TOOLS/sign-apk.sh" "$OUT/app-release-unsigned.apk" "$APK"
else
    APK="$OUT/app-$CONFIG.apk"
fi
echo "$APK"
if [[ -n "${PIRU_INSTALL:-}" ]]; then
    adb get-state > /dev/null 2>&1 || { piru_error "PIRU_INSTALL is set and no device is attached"; exit 1; }
    adb install -r "$APK" > /dev/null && echo "installed on $(adb get-serialno)"
fi
