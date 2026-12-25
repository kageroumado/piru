# Sourced by sign-apk.sh and package-bundle.sh: Piru's Android release key.
#
# The key lives only in the login keychain, as two generic-password items: the PKCS12 keystore
# in base64 (service piru-android-release-keystore) and its password (service
# piru-android-release-password).

# piru_release_key <folder>: writes the keystore to <folder>/release.p12, readable by this user
# alone, and exports its password as PIRU_KEY_PASSWORD. The caller trashes the folder when it
# is done. The key's alias is `piru`.
piru_release_key() {
  local keystore
  keystore=$(security find-generic-password -a piru -s piru-android-release-keystore -w 2> /dev/null) \
    || { piru_error "no release keystore in the keychain (piru-android-release-keystore)"; return 1; }
  PIRU_KEY_PASSWORD=$(security find-generic-password -a piru -s piru-android-release-password -w 2> /dev/null) \
    || { piru_error "no keystore password in the keychain (piru-android-release-password)"; return 1; }
  export PIRU_KEY_PASSWORD
  chmod 700 "$1"
  (umask 077 && print -r -- "$keystore" | base64 -d > "$1/release.p12")
}
