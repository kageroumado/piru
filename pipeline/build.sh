#!/usr/bin/env bash
#
# How Piru's substance database is built — the ordered, invocable manifest.
#
# Every step below is a real script in this repo; this file only SEQUENCES them
# and documents the order, so "how is the DB built?" has one runnable answer.
#
# Usage:
#   pipeline/build.sh            # fast: rebuild from committed inputs (default)
#   pipeline/build.sh full       # full: re-run the upstream scrape/extract first
#
# "fast" is reproducible offline from what's committed in the repo. "full"
# refreshes the upstream snapshots and needs network + ~/Developer/piru-data.
set -euo pipefail
cd "$(dirname "$0")/.."   # repo root
MODE="${1:-fast}"

step() { printf '\n\033[1;36m▸ %s\033[0m\n' "$*"; }

COLLECTOR_CACHE=""
cleanup() {
  if [ -n "$COLLECTOR_CACHE" ] && [ -d "$COLLECTOR_CACHE" ]; then
    rm -rf "$COLLECTOR_CACHE"
  fi
}
trap cleanup EXIT

if [ "$MODE" = "full" ]; then
  # ── Upstream content sources (network; refresh committed inputs) ──
  step "1/10  Fetch PsychonautWiki → data/sources/psychonautwiki.json"
  python3 pipeline/fetch/psychonautwiki.py

  step "1a/10 Fetch substance.wiki release → data/sources/drug-community*.json"
  python3 pipeline/fetch/brushers/fetch_drug_community.py

  step "1b/10 Fetch dose.wiki (EN + ZH + legality + glossary) → data/sources/dosewiki*.json"
  python3 pipeline/fetch/dosewiki.py

  step "1c/10 Update FreeOD Wiki clone, extract, refresh PW English leads, re-extract"
  PIRU_DATA_DIR="$(python3 -c 'import sys; sys.path.insert(0, "pipeline"); import local_paths; print(local_paths.piru_data_dir())')"
  FREEOD="$PIRU_DATA_DIR/freeodwiki"
  if [ -d "$FREEOD/.git" ]; then
    git -C "$FREEOD" pull -q --ff-only
  else
    git clone -q --depth 1 https://github.com/SalviaSWC/FreeODwiki "$FREEOD"
  fi
  python3 pipeline/fetch/brushers/freeodwiki_extract.py "$FREEOD"
  python3 pipeline/fetch/brushers/freeodwiki_translate.py
  python3 pipeline/fetch/brushers/freeodwiki_extract.py "$FREEOD"

  step "2/10  Merge scraped web sources (Swift collector) → data/intermediate/sourced-substances.json"
  COLLECTOR_CACHE="$(mktemp -d)"
  COLLECTOR_SCRATCH=""
  if [ -d /Volumes/Ugreen/Build ]; then
    COLLECTOR_SCRATCH="--scratch-path /Volumes/Ugreen/Build/piru/collector-build"
  fi
  # shellcheck disable=SC2086
  ( cd pipeline/fetch/collector && swift run $COLLECTOR_SCRATCH SubstanceCollector build --cache-dir "$COLLECTOR_CACHE" )

  step "2b/10 Fetch barcode registries (openFDA NDC + BDPM) → data/sources/product-codes-*.json"
  python3 pipeline/fetch/product_codes.py

  # ── Lookups keyed by the substance list (need a build of the sources above) ──
  step "2c/10 Interim build, then refresh PubChem, Wikipedia, PubMed and MedTAP lookups"
  python3 pipeline/fetch/brushers/extract.py
  python3 pipeline/build/sqlite.py
  python3 pipeline/fetch/brushers/fetch_pubchem_cids.py
  python3 pipeline/build/sqlite.py
  python3 pipeline/fetch/brushers/fetch_pubchem_properties.py
  python3 pipeline/fetch/brushers/reconcile_identifiers_pubchem.py
  python3 pipeline/fetch/brushers/fetch_wikipedia_popularity.py --all
  python3 pipeline/fetch/pubmed_pubtypes.py
  python3 pipeline/fetch/brushers/medtap_pk.py --write
else
  step "1-2/10 skipped (fast mode) — using committed upstream inputs"
fi

# Runs in BOTH modes: extracting the private datasets is offline — it only
# brushes the local piru-data files into external JSON, no network. No-ops
# gracefully when piru-data is absent (a fresh clone / CI).
step "3/10  Extract out-of-repo datasets (Pyrls/MedTAP/NPS) → external extract dir"
python3 pipeline/fetch/brushers/extract.py

# ── Build passes (offline, reproducible from committed inputs) ──
step "4/10  Validate the curated layer (one file per substance)"
python3 pipeline/build/validate_curated.py

step "5/10  Build the bundled SQLite the app ships"
python3 pipeline/build/sqlite.py

step "6/10  Human-readable snapshots → data/snapshots/"
python3 pipeline/build/snapshots.py

step "7/10  Signature coverage snapshot → data/snapshots/signature-coverage.json"
python3 pipeline/audit/signature_coverage.py --write

step "8/10  Full pipeline regression + data invariant tests"
python3 pipeline/run_tests.py --all

step "9/10  Citation link gate (offline — no network)"
python3 pipeline/audit/validate_links.py --gate

step "10/10 Claim-language gate on Piru's mechanism wording"
python3 pipeline/audit/claim_language.py --gate

step "Done. Commit Piru/Data/manifest.json and updated data/ snapshots,"
echo "       then publish Piru/Data/piru-substances.sqlite via pipeline/publish-db.sh."
