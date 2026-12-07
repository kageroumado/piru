#!/bin/zsh
# Checks the sync interop vectors (PiruTests/Fixtures/sync-interop-vectors.json) on the attached
# emulator with Android's own crypto and Foundation: copies the fixture into a debug install,
# launches it with -piruSyncVectors, and prints each check. The result, with an envelope sealed
# on Android for the fixture's `androidEnvelope`, lands in $PIRU_ANDROID_BUILD/sync-vectors-result.json.
# Exits non-zero when a check fails. Leaves the launch arguments cleared.
set -e
TOOLS="${0:A:h}"
. "$TOOLS/env.sh"
REPO="${TOOLS:h:h}"
PACKAGE=glass.kagerou.piru
FIXTURE="$REPO/PiruTests/Fixtures/sync-interop-vectors.json"
OUT="$PIRU_ANDROID_BUILD/sync-vectors-result.json"
mkdir -p "$PIRU_ANDROID_BUILD"

adb shell am force-stop "$PACKAGE"
adb shell "run-as $PACKAGE sh -c 'mkdir -p files && rm -f files/sync-vectors-result.json && cat > files/sync-interop-vectors.json'" < "$FIXTURE"
"$TOOLS/droid" args -piruSyncVectors sync-interop-vectors.json
adb shell am start -n "$PACKAGE/piru.module.MainActivity" > /dev/null
for _ in {1..60}; do
  adb shell run-as "$PACKAGE" cat files/sync-vectors-result.json > "$OUT" 2> /dev/null && [[ -s "$OUT" ]] && break
  sleep 1
done
"$TOOLS/droid" args
[[ -s "$OUT" ]] || { echo "no result after 60 s; see: android/tools/droid logs"; exit 1; }
python3 - "$OUT" << 'EOF'
import json, sys
result = json.load(open(sys.argv[1]))
for name, verdict in sorted(result["checks"].items()):
    print(f"{verdict:>4}  {name}" if verdict == "ok" else f"{verdict}  ← {name}")
sys.exit(0 if all(v == "ok" for v in result["checks"].values()) else 1)
EOF
