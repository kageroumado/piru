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

if [ "$MODE" = "full" ]; then
  # ── Upstream content sources (network; refresh committed inputs) ──
  step "1/8  Fetch PsychonautWiki  → data/sources/psychonautwiki.json"
  python3 pipeline/fetch/psychonautwiki.py
  step "1a/8 Fetch substance.wiki release → data/sources/drug-community*.json"
  python3 pipeline/fetch/brushers/fetch_drug_community.py
  step "1b/8 Fetch dose.wiki articles, drafts included → data/sources/dosewiki.json"
  python3 pipeline/fetch/dosewiki.py
  step "1c/8 Fetch TripSit drugs.json → data/sources/tripsit.json"
  python3 pipeline/fetch/brushers/fetch_tripsit.py
  step "1d/8 Update the FreeOD Wiki clone and extract → data/sources/freeodwiki.json"
  # The clone lives beside the repo with the other out-of-repo data.
  FREEOD="${PIRU_DATASOURCES:-../piru-data}/freeodwiki"
  if [ -d "$FREEOD/.git" ]; then git -C "$FREEOD" pull -q --ff-only
  else git clone -q --depth 1 https://github.com/SalviaSWC/FreeODwiki "$FREEOD"; fi
  python3 pipeline/fetch/brushers/freeodwiki_translate.py
  python3 pipeline/fetch/brushers/freeodwiki_extract.py "$FREEOD"
  # SubFxOnEx (data/sources/subfxonex.json) is not refreshed: its upstream
  # repository no longer exists, so the committed snapshot is the only copy.
  # pipeline/fetch/subfxonex.py fetches a release URL if one is published again.

  step "2/8  Merge scraped web sources (Swift collector) → data/intermediate/sourced-substances.json"
  # TripSit + Wikidata + PubChem + Erowid + DEA. The collector also reads the
  # curated dir, but sqlite.py ingests curated directly (step 6), so its
  # piru-curated rows in sourced-substances.json are ignored downstream.
  # `build` is explicit on purpose: a bare `swift run SubstanceCollector`
  # prints usage and exits 0, so this step silently did nothing while the
  # build reported success (sourced-substances.json went stale from May 31).
  # The CLI now also declares a defaultSubcommand, so both spellings work.
  # A fresh cache directory per run: the collector's cache has no expiry, so
  # reusing it would replay old responses instead of refreshing.
  COLLECTOR_CACHE="$(mktemp -d)"
  ( cd pipeline/fetch/collector && swift run SubstanceCollector build --cache-dir "$COLLECTOR_CACHE" )

  step "2b/8 Fetch barcode registries (openFDA NDC + BDPM) → data/sources/product-codes-*.json"
  python3 pipeline/fetch/product_codes.py

  # ── Lookups keyed by the substance list (need a build of the sources above) ──
  step "2c/8 Interim build, then refresh PubChem, Wikipedia, PubMed and MedTAP lookups"
  python3 pipeline/fetch/brushers/extract.py
  python3 pipeline/build/sqlite.py
  python3 pipeline/fetch/brushers/fetch_pubchem_cids.py
  # Properties are fetched for the CIDs in the DB, so the CIDs just resolved
  # must be built in first.
  python3 pipeline/build/sqlite.py
  python3 pipeline/fetch/brushers/fetch_pubchem_properties.py
  python3 pipeline/fetch/brushers/reconcile_identifiers_pubchem.py
  python3 pipeline/fetch/brushers/fetch_wikipedia_popularity.py --all
  python3 pipeline/fetch/pubmed_pubtypes.py
  python3 pipeline/fetch/brushers/medtap_pk.py --write

  step "4/8  (manual) Enrichment swarm → data/enrichment/raw/*.json  — see pipeline/enrichment/"
else
  step "1-2,4/8  skipped (fast mode) — using committed upstream inputs"
fi

# Runs in BOTH modes: extracting the private datasets is **offline** — it only
# brushes the local ../piru-data files into external JSON, no network — so
# gating it behind `full` was the bug that left a `fast` build reading an empty
# extract dir and shipping a silently-thin DB (~400 substances short). No-ops
# gracefully when ../piru-data is absent (a fresh clone / CI): every reader
# skips its missing file and sqlite.py warns loudly about the gap.
step "3/8  Extract out-of-repo datasets (Pyrls/MedTAP/NPS/benzos) → external extract dir"
python3 pipeline/fetch/brushers/extract.py

# ── Build passes (offline, reproducible from committed inputs) ──
step "5/8  Validate the curated layer (one file per substance)"
python3 pipeline/build/validate_curated.py

step "6/8  Build the bundled SQLite the app ships"
# Ingest order (see sqlite.py:main): curated dir FIRST (so its identifiers win),
# then sourced web records, PsychonautWiki, drug.community, enrichment, external
# extracts; then tag-promotion, dedup, chemnoise purge, display classification.
python3 pipeline/build/sqlite.py

step "7/10  Human-readable snapshots → data/snapshots/"
python3 pipeline/build/snapshots.py

step "8/10  Signature coverage snapshot → data/snapshots/signature-coverage.json"
python3 pipeline/audit/signature_coverage.py --write

step "9/10  Regression + invariant tests"
python3 pipeline/build/tests/test_sqlite.py
python3 pipeline/build/tests/test_drug_community_timelines.py
python3 pipeline/build/tests/test_drug_community_dose_references.py
python3 pipeline/build/tests/test_nervewing.py
python3 pipeline/build/tests/test_overlay_integrity.py
python3 pipeline/build/tests/test_identity.py
python3 pipeline/build/tests/test_psid.py
python3 pipeline/build/tests/test_product_codes.py
python3 pipeline/fetch/brushers/test_freeodwiki_extract.py
python3 pipeline/build/tests/test_dosewiki.py
python3 pipeline/build/tests/test_dose_gates.py
python3 pipeline/build/tests/test_exception_sourcing.py
python3 pipeline/build/tests/test_curated_override_provenance.py
python3 pipeline/build/tests/test_drugbank_adjudications.py
python3 pipeline/audit/tests/test_claim_language.py

step "10/10  Citation link gate (offline — no network)"
python3 pipeline/audit/validate_links.py --gate

step "10b/10 Claim-language gate on Piru's mechanism wording"
python3 pipeline/audit/claim_language.py --gate

step "Done. Commit: Piru/Data/piru-substances.sqlite, Piru/Data/manifest.json,"
echo  "       data/snapshots/build-report.md (+ data/ inputs only if they changed)."
