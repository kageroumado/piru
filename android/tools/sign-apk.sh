#!/bin/zsh
# Signs a release APK with Piru's Android release key: sign-apk.sh <unsigned.apk> <signed.apk>.
# Without the key this fails: an APK signed with any other key could never update an installed
# copy.
set -e
TOOLS="${0:A:h}"
. "$TOOLS/env.sh"
. "$TOOLS/release-key.sh"
piru_require_java || exit 1
piru_require_sdk || exit 1
UNSIGNED="$1"
SIGNED="$2"
BUILD_TOOLS=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)

WORK=$(mktemp -d "${TMPDIR:-/tmp}/piru-sign.XXXXXX")
trap 'trash "$WORK"' EXIT
piru_release_key "$WORK" || exit 1

"$BUILD_TOOLS/zipalign" -P 16 -f 4 "$UNSIGNED" "$WORK/aligned.apk"
"$BUILD_TOOLS/apksigner" sign \
    --ks "$WORK/release.p12" --ks-type PKCS12 --ks-key-alias piru \
    --ks-pass env:PIRU_KEY_PASSWORD --key-pass env:PIRU_KEY_PASSWORD \
    --v1-signing-enabled false --v2-signing-enabled true --v3-signing-enabled true \
    --out "$SIGNED" "$WORK/aligned.apk"
"$BUILD_TOOLS/apksigner" verify --verbose --print-certs "$SIGNED" \
    | grep -E "Verified using v[23]|Signer #1 certificate (DN|SHA-256)" >&2
