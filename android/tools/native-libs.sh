# Sourced by package-apk.sh and package-bundle.sh (zsh): the native libraries Gradle packages.

# piru_link_native_libs <debug|release>: puts the libraries build-app.sh compiled where Gradle
# looks. The app depends on the included skipstone build's Piru project, which packages <its
# build dir>/jni-libs; build-app.sh compiled into the root build's copy. A release packages a
# stripped copy: the symbols triple the download and help no one on a device.
piru_link_native_libs() {
  local included="$PIRU_STAGE_OUTPUTS/Piru/destination/skipstone/Piru/build"
  local jni="$PIRU_ANDROID_STAGE/.build/Android/Piru/jni-libs"
  mkdir -p "$included"
  if [[ $1 != release ]]; then
    ln -sfn "$jni" "$included/jni-libs"
    return
  fi
  piru_require_ndk || return 1
  local stripped="$PIRU_ANDROID_STAGE/.build/Android/Piru/jni-libs-stripped"
  local strip
  strip=$(print -r -- "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/bin/llvm-strip(N[1]))
  [[ -x "$strip" ]] || { piru_error "no llvm-strip in $ANDROID_NDK_HOME"; return 1; }
  rsync -a --delete "$jni/" "$stripped/" || return 1
  find "$stripped" -name '*.so' -exec "$strip" --strip-unneeded {} + || return 1
  ln -sfn "$stripped" "$included/jni-libs"
}

# piru_check_native_libs <archive> <folder>: fails unless <folder> in the archive (`lib` in an
# APK, `base/lib` in a bundle) holds arm64-v8a alone, with libPiru.so in it. An ABI directory
# without libPiru.so would let a device of that ABI install an app that cannot load.
piru_check_native_libs() {
  local libs other
  libs=$(unzip -Z1 "$1" "$2/*" 2> /dev/null || true)
  other=$(print -r -- "$libs" | sed -n "s|^$2/\([^/]*\)/.*|\1|p" | sort -u | grep -vx 'arm64-v8a' || true)
  if [[ -n "$other" ]]; then
    piru_error "$1 holds native libraries for ABIs other than arm64-v8a: ${other//$'\n'/ }"
    return 1
  fi
  if ! print -r -- "$libs" | grep -qx "$2/arm64-v8a/libPiru.so"; then
    piru_error "$1 lacks $2/arm64-v8a/libPiru.so"
    return 1
  fi
}
