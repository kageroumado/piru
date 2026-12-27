#!/usr/bin/env bash
#
# Publish a freshly built substance database to the host that serves CLONES AND
# CI. The app reads the copy in its own bundle and fetches nothing at runtime;
# this release exists so a checkout can get a file too large to track.
#
# The database is untracked and manifest.json is committed, so a rebuild is only
# half-published when it is committed: the manifest describes a database nobody
# can fetch yet, and pipeline/fetch-db.sh fails its checksum check until this runs.
# Publish BEFORE pushing the manifest, so the host is never behind the repo.
#
# The database is published only after pipeline/check_data.py passes against it.
#
# USAGE
#   pipeline/publish-db.sh
#
#
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

DB="Piru/Data/piru-substances.sqlite"
MANIFEST="Piru/Data/manifest.json"

[ -f "$DB" ] || {
    echo "error: $DB is missing — run pipeline/build.sh first" >&2
    exit 1
}

sha() {
    python3 -c "
import hashlib, sys
h = hashlib.sha256()
with open(sys.argv[1], 'rb') as f:
    for chunk in iter(lambda: f.read(1 << 20), b''):
        h.update(chunk)
print(h.hexdigest())
" "$1"
}

# The manifest is what every consumer validates against, so a mismatch here
# means the pipeline was not re-run after the DB changed. Publishing anyway
# would put a file on the host that no checkout will accept.
LOCAL_SHA="$(sha "$DB")"
MANIFEST_SHA="$(python3 -c "import json; print(json.load(open('$MANIFEST'))['sqlite_sha256'])")"
if [ "$LOCAL_SHA" != "$MANIFEST_SHA" ]; then
    echo "error: $DB does not match $MANIFEST" >&2
    echo "       db       $LOCAL_SHA" >&2
    echo "       manifest $MANIFEST_SHA" >&2
    echo "       Re-run pipeline/build.sh so the manifest describes this database." >&2
    exit 1
fi

# CI never checks the data, so this is the only place a citation, identity or
# dose rule stands between a rebuild and every clone.
echo "==> Checking the database before it ships"
python3 pipeline/check_data.py || {
    echo "error: a data check failed; nothing was published" >&2
    exit 1
}

echo "==> Uploading to the db release"
gh release upload db "$DB" "$MANIFEST" --clobber

echo "==> Verifying what the release now serves"
release_sha() {
    curl --fail --silent --location "https://github.com/kageroumado/piru/releases/download/db/$(basename "$DB")" | python3 -c "
import hashlib, sys
h = hashlib.sha256()
for chunk in iter(lambda: sys.stdin.buffer.read(1 << 20), b''):
    h.update(chunk)
print(h.hexdigest())
"
}
# The download URL keeps serving the replaced asset for a few seconds after an
# upload, so the check allows the mirror a minute to catch up.
RELEASE_SHA=""
for _ in 1 2 3 4 5 6; do
    RELEASE_SHA="$(release_sha)"
    [ "$RELEASE_SHA" = "$LOCAL_SHA" ] && break
    sleep 10
done
if [ "$RELEASE_SHA" != "$LOCAL_SHA" ]; then
    echo "error: the release mirror is serving $RELEASE_SHA, expected $LOCAL_SHA" >&2
    exit 1
fi
echo "==> Published and verified (sha256 ${LOCAL_SHA:0:16}…)"
echo "    Safe to commit the manifest and push."
