#!/bin/zsh
# Packages the release Swift that `PIRU_CONFIG=release build-app.sh` compiled into the app
# bundle Google Play takes, signed with Piru's release key as the upload key. Prints its path.
# PIRU_UNSIGNED=1 leaves it unsigned, for a build host without the key.
set -e
TOOLS="${0:A:h}"
. "$TOOLS/env.sh"
. "$TOOLS/native-libs.sh"
. "$TOOLS/release-key.sh"
piru_require_java || exit 1
piru_require_command gradle "brew install gradle" || exit 1
if [[ -n "${PIRU_PROFILE:-}" ]]; then
    piru_error "PIRU_PROFILE builds are for measuring and never go to Google Play"
    exit 1
fi
mkdir -p "$PIRU_ANDROID_BUILD"
piru_link_native_libs release || exit 1
cd "$PIRU_ANDROID_STAGE/Android"
LOG="$PIRU_ANDROID_BUILD/gradle-bundle.log"
PIRU_DISTRIBUTION=play SKIP_BRIDGE_ANDROID_BUILD_DISABLED=1 SKIP_BRIDGE_ROBOLECTRIC_BUILD_DISABLED=1 \
    gradle bundleRelease --console=plain > "$LOG" 2>&1 || { grep -E '^e: |What went wrong' -A4 "$LOG" | head -40; exit 1; }
OUT="$PIRU_ANDROID_STAGE/.build/Android/app/outputs/bundle/release"
BUILT="$OUT/app-release.aab"
piru_check_native_libs "$BUILT" base/lib || exit 1
if [[ -n "${PIRU_UNSIGNED:-}" ]]; then
    echo "$BUILT"
    exit 0
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/piru-sign.XXXXXX")
trap 'trash "$WORK"' EXIT
piru_release_key "$WORK" || exit 1
SIGNED="$OUT/app-release-signed.aab"
"$JAVA_HOME/bin/jarsigner" -keystore "$WORK/release.p12" -storetype PKCS12 \
    -storepass:env PIRU_KEY_PASSWORD -keypass:env PIRU_KEY_PASSWORD \
    -sigalg SHA256withRSA -digestalg SHA-256 -signedjar "$SIGNED" "$BUILT" piru > "$WORK/sign.log" 2>&1 \
    || { cat "$WORK/sign.log" >&2; exit 1; }
"$JAVA_HOME/bin/jarsigner" -verify "$SIGNED" | grep -q '^jar verified' \
    || { piru_error "$SIGNED does not verify"; exit 1; }
echo "$SIGNED"
