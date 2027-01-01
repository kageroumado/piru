#!/usr/bin/env python3
"""Build Piru/Data/piru-substances.sqlite from every JSON source we ship.

Inputs (all already in the repo):
  data/intermediate/sourced-substances.json — SubstanceCollector per-record output
                                               (already contains the piru-curated
                                               overlay baked in via Swift)
  data/intermediate/substances-bundled.json — SubstanceCollector merge output
                                               (fallback when sourced is absent)
  data/sources/drug-community.json          — drug.community snapshot
  data/sources/psychonautwiki.json          — PsychonautWiki GraphQL dump
  data/enrichment/raw/*.json                — deep-pharma enrichment swarm output

Outputs:
  Piru/Data/piru-substances.sqlite          — bundled read-only database (what the app ships)
  Piru/Data/manifest.json                   — version + sha256 + release notes
  data/snapshots/build-report.md            — build statistics

Run from the repo root:
    python3 pipeline/build/sqlite.py
"""

from __future__ import annotations

import functools
import hashlib
import itertools
import json
import math
import os
import re
import sqlite3
import sys
import unicodedata
from collections import Counter, defaultdict
from datetime import UTC, datetime
from pathlib import Path

# Sibling module import that works both as a script (`python3 pipeline/build/
# sqlite.py`, where the script dir is already on sys.path) and when the test
# suite loads this file via importlib spec (where it is not).
sys.path.insert(0, str(Path(__file__).resolve().parent))
from drug_community_dose_references import reference_row as dose_reference_row
from drug_community_timelines import reference_timelines, snapshot_binding
from routes import _ROUTE_ALIASES, normalise_route  # noqa: F401

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))  # pipeline/ — shared modules

import collision_registry
import dose_gates
import local_paths
import nervewing as nervewing_ingest
import open_pharma_v7
import product_codes as product_code_keys
import psid
import row_citations
from dedupe import dedupe_database
from drug_community_effects import (
    reported_effects as dc_reported_effects,
)
from drug_community_effects import (
    spectrum_levels as dc_spectrum_levels,
)
from effect_vocab import (
    EFFECT_VOCAB,
    dc_alias_for,
    is_non_effect,
    vocab_id_for,
    vocab_labels,
    zh_vocab_id_for,
)
from molecule_shapes import generate_molecule_shapes
from prose import (
    BANNED_PHRASE,
    americanize,
    clean_label_prose,
    clean_wiki_prose,
    enforce_voice,
    normalize_class_quotes,
    strip_curator_notes,
)
from pw_effect_categories import PW_EFFECT_CATEGORY, normalize_effect
from target_names import normalize_target

#: Where to write the rejected-input log, or empty to keep it off. Every strict
#: parser refuses inputs; a bare count cannot tell a genuinely bad row from one
#: whose only fault is a character the rule did not expect.
REJECT_LOG_PATH = os.environ.get("PIRU_REJECTS", "")

REPO = Path(__file__).resolve().parents[2]
OUT_SQLITE = REPO / "Piru/Data/piru-substances.sqlite"
OUT_MANIFEST = REPO / "Piru/Data/manifest.json"


def next_content_version(today: str, previous: str | None = None) -> str:
    """`YYYY-MM-DD.N`, with N one past the last build on the same day.

    The app keeps an opt-in downloaded copy over the bundle only while the copy is
    at least as new, comparing this string — so two same-day builds must not share
    it, or an older downloaded copy shadows the bundle and every table added in
    between reads as empty.
    """
    if previous is None:
        try:
            previous = json.loads(OUT_MANIFEST.read_text()).get("content_version")
        except OSError, ValueError:
            previous = None
    if previous and previous.startswith(today + "."):
        try:
            return f"{today}.{int(previous.rsplit('.', 1)[1]) + 1}"
        except ValueError:
            pass
    return f"{today}.0"


OUT_REPORT = REPO / "data/snapshots/build-report.md"
#: Every upstream dose/duration value the build refused or read only in part.
UPSTREAM_DROPS = REPO / "data/snapshots/unparsed-upstream.json"
PAPERS_INDEX = Path.home() / "Developer/papers/index.json"

# Committed PSID FAMILY registry (derive-once, pin-forever). Maps canonical_name
# → FAMILY so an InChIKey correction, a rename, or a re-fold never moves an
# existing substance's identity. assign_substance_uids() reads it first and only
# mints for genuinely-new substances, appending them back.
SUBSTANCE_IDS = REPO / "data/curated/substance-ids.json"

# Adjudicated removals: compounds that are NOT physiologically active substances
# a person doses, or that carry no pharmacology at all — a row whose only content
# is that it has no content. One entry per removal with its verdict and the
# evidence behind it, so the deletion is reviewable rather than a bare name list.
# Applied by drop_removed_substances(), which OUTRANKS a curated file (see there).
REMOVED_SUBSTANCES = REPO / "data/curated/removed-substances.json"

SOURCED = REPO / "data/intermediate/sourced-substances.json"
# Curated substances, one JSON file per compound (authoritative hand-curated
# layer). Ingested directly as the `piru-curated` source — sqlite.py is the
# single consumer, so there is no overlay→sourced bake step to drift out of sync.
CURATED_DIR = REPO / "data/curated/substances"
# Curated per-substance mechanism-of-action prose + receptor bindings, relocated
# out of the iOS MechanismOfActionDatabase Swift file so the prose is
# data-localizable and the bindings are surfaced (union-merged with measured
# rows). One JSON array, ingested as `piru-curated` AFTER all substances exist.
MECHANISMS = REPO / "data/curated/mechanisms.json"
CLASS_MECHANISMS = REPO / "data/curated/class-mechanisms.json"
# Piru's own one-sentence mechanism line for each Pyrls medication no curated
# mechanism covers, keyed by Pyrls record name. Pyrls prose is read as evidence
# and never shipped: its terms forbid copying.
# pipeline/audit/claim_language.py gates the wording.
MECHANISM_LINES = REPO / "data/curated/mechanism-lines.json"
# The Pharmacology card's per-category floor prose + the targets a category
# itself names, relocated from the iOS MechanismOfActionDatabase `categoryData`
# literal. Keyed by SubstanceCategory raw value, prose in en/zh-Hans/zh-Hant/es.
CATEGORY_MECHANISMS = REPO / "data/curated/category-mechanisms.json"
# The mechanistic effect engine's per-substance override layer + PD-inheritance
# relation, relocated from the iOS SubstanceModelDatabase `overrides`/`aliases`
# literals. Model constants (no citation); keyed by the engine's own fold names.
MODEL_OVERRIDES = REPO / "data/curated/model-overrides.json"
#: MedTAP records whose label mechanism prose Piru ships nothing in place of.
#: Ten already carry a Piru line under another name, so a medtap row would be a
#: second `piru-curated` summary for one substance; the rest state no molecular
#: mechanism, and `D-glucose` and `sodium` carry another drug's prose entirely
#: (heparin's and iron gluconate's), which is a name-matching defect upstream.
MEDTAP_MECHANISM_DROPS = frozenset(
    {
        "Asenapine",
        "D-glucose",
        "Felbamate",
        "Lumefantrine",
        "Meloxicam",
        "Naratriptan",
        "Nifedipine",
        "Nitrofurantoin",
        "Olanzapine",
        "Pantoprazole",
        "Peginterferon alfa-2b",
        "Phenytoin",
        "Zolmitriptan",
        "Zolpidem",
        "sodium",
    }
)
# Flagship pharmacology seed: graded, citation-verified Vd / Kᵢ / EC₅₀ for the
# pharmacology-axis flagship substances (transcribed from the private evidence
# run; the raw graded records stay out of the repo). Ingested AFTER all
# substances exist so it can attach to existing rows.
FLAGSHIP_PHARMA = REPO / "data/curated/pharmacology-flagship.json"
BUNDLED = REPO / "data/intermediate/substances-bundled.json"
# Barcode registries (pipeline/fetch/product_codes.py): openFDA NDC directory
# (US) and ANSM BDPM (FR), pre-filtered to single-ingredient products whose
# active folds onto a known name. In priority order — a code listed by two
# registries keeps the first.
PRODUCT_CODE_SNAPSHOTS = (
    ("openfda-ndc", "US", REPO / "data/sources/product-codes-openfda.json"),
    ("bdpm", "FR", REPO / "data/sources/product-codes-bdpm.json"),
)
BDPM_META_PATH = REPO / "data/sources/product-codes-bdpm.meta.json"


def _bdpm_extract_date() -> str:
    """ISO date (YYYY-MM-DD) of the bundled ANSM BDPM snapshot metadata."""
    if BDPM_META_PATH.exists():
        try:
            fetched_at = json.loads(BDPM_META_PATH.read_text()).get("fetched_at", "")
            if isinstance(fetched_at, str) and len(fetched_at) >= 10:
                return fetched_at[:10]
        except OSError, ValueError:
            pass
    return "2026-12-22"


BDPM_EXTRACT_DATE = _bdpm_extract_date()
DRUG_COMMUNITY = REPO / "data/sources/drug-community.json"
# drug.community experiential companion datasets: the
# intensity spectra + reported effects that power the "Effects & Intensity"
# screen. Keyed on the canonical dc slug, so ingested AFTER the roster stamps it.
DRUG_COMMUNITY_SPECTRA = REPO / "data/sources/drug-community-spectra.json"
DRUG_COMMUNITY_EFFECTS = REPO / "data/sources/drug-community-effects.json"
# Declarative "skip this source's doses for these substances/routes" list — a
# correction override that lets the next-priority source backfill, instead of
# duplicating fixed dose data in the curated layer.
DOSE_SOURCE_EXCEPTIONS = REPO / "data/curated/dose-source-exceptions.json"
#: Published numeric dosage/duration figures and verified identity mappings from
#: Alexander & Ann Shulgin's monographs PiHKAL (1991) and TiHKAL (1997).
SHULGIN_MONOGRAPHS = REPO / "data/curated/shulgin-monograph-data.json"


class ExceptionMap(dict):
    """One source's exceptions of one kind: {name: route set, or None for every
    route}. Looking a name up returns an `ExceptionHit`, which records in
    ``used`` the (name, route) pairs it actually suppressed something on.
    ``Build.unmatched_dose_exceptions`` reads ``used`` to fail the build on an
    entry that suppresses nothing — a name being looked up proves only that the
    record exists, not that the defect the entry names is still there."""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.used: set[tuple[str, str]] = set()

    def get(self, key, default=None):
        if key in self:
            return ExceptionHit(self, key, self[key])
        return default


class ExceptionHit:
    """One exception entry, found for a record. A plain class rather than a
    dataclass: the tests load this file through `importlib` without registering
    it in `sys.modules`, where `dataclass` cannot resolve string annotations."""

    __slots__ = ("mapping", "key", "routes")

    def __init__(self, mapping: ExceptionMap, key: str, routes: set[str] | None):
        self.mapping, self.key, self.routes = mapping, key, routes

    def applies(self, route: str) -> bool:
        return self.routes is None or normalise_route(route or "") in self.routes

    def covers(self, route: str, *, effective: bool = True) -> bool:
        """Whether the entry suppresses `route`. `effective` says whether the
        source had anything there to suppress; only then does it count as use."""
        if not self.applies(route):
            return False
        if effective:
            self.mapping.used.add((self.key, normalise_route(route or "")))
        return True


# Adjudicated same-molecule pairs from pipeline/audit/structural_dupes.py — two rows
# with one structure that no name-keyed merge could see. Only pairs a human verified
# are listed; the detector deliberately does not merge, because a structural collision
# is equally likely to be a wrong SMILES as a duplicate.
STRUCTURAL_DUPLICATES = REPO / "data/curated/structural-duplicates.json"
FREEODWIKI = REPO / "data/sources/freeodwiki.json"
# dose.wiki's published articles — see pipeline/fetch/dosewiki.py. The join
# beside it is hand-reviewed: dose.wiki slug -> the Piru substance the article
# is about, or an explicit null.
DOSEWIKI = REPO / "data/sources/dosewiki.json"
DOSEWIKI_ZH = REPO / "data/sources/dosewiki-zh.json"
NERVEWING = REPO / "data/sources/nervewing.json"
DOSEWIKI_IDS = REPO / "data/curated/dosewiki-ids.json"
DOSEWIKI_REFERENCE_CORRECTIONS = REPO / "data/curated/dosewiki-reference-corrections.json"
CATALOG_TAXONOMY = REPO / "data/curated/catalog-taxonomy.json"
#: Sources whose page URL is built from their own name for a substance, and the
#: `substances` column that keeps that name.
_SOURCE_PAGE_COLUMNS = {"psychonautwiki": "psychonautwiki_page"}
MEDTAP_PK = REPO / "data/sources/medtap-pk.json"
# Citation link-health cache produced by pipeline/audit/validate_links.py.
# The build drops citations this proved dead (HTTP 404/410) so no broken link ships.
LINK_CACHE = REPO / "data/sources/link-cache.json"
PSYCHONAUTWIKI = REPO / "data/sources/psychonautwiki.json"
# TripSit's drugs.json, verbatim. Read only for its `pretty_name` casing; its
# records reach the build through the collector's sourced-substances.json.
TRIPSIT_SNAPSHOT = REPO / "data/sources/tripsit.json"
# SubFxOnEx ontology release, verbatim — see pipeline/fetch/subfxonex.py.
SUBFXONEX = REPO / "data/sources/subfxonex.json"
EFFECT_GLOSSARY_OVERRIDES = REPO / "data/curated/effect-glossary-overrides.json"
PUBMED_PUBTYPES = REPO / "data/sources/pubmed-pubtypes.json"
ENRICHMENT_DIR = REPO / "data/enrichment/raw"

#: Which dosing regime a source's dose ladders describe. Several substances have
#: both a clinical and a recreational regime and they are different quantities —
#: quetiapine 150-750 mg (schizophrenia label) vs 50-150 mg (recreational). Left
#: unlabeled, the two read as sources contradicting each other.
#:
#: The split is by source because it is a property of what each source publishes:
#: the curated layer and the drug databases transcribe labels; the community wikis
#: document what people take. `drug.community` is genuinely mixed — its rows quote
#: label dosing for medications and recreational figures for everything else — so
#: it defaults to recreational, and the notes pass in ``assign_dose_contexts``
#: relabels a row whose notes quote label dosing as therapeutic.
#: `piru-curated` is deliberately absent: it is the one source that authors BOTH
#: regimes (most of its ladders are recreational), so a flat default is wrong for
#: it whichever way it points. It is resolved per-substance in
#: ``assign_dose_contexts``.
DOSE_CONTEXT_BY_SOURCE: dict[str, str] = {
    "dailymed": "therapeutic",
    "pyrls": "therapeutic",
    "medtap": "therapeutic",
    "dea-orange-book": "therapeutic",
    "psychonautwiki": "recreational",
    "freeodwiki": "recreational",
    "dosewiki": "recreational",
    "drug.community": "recreational",
    "nps-datahub": "recreational",
}

#: Prose that betrays a label/clinical regime regardless of which source carried
#: the row — drug.community's mirtazapine notes say "Label dosing for depression
#: is typically 15-45 mg nightly", which is a therapeutic ladder no matter who
#: published it.
_THERAPEUTIC_NOTE_MARKERS = (
    "label dosing",
    "prescriber",
    "maximum daily dose",
    "therapeutic ranges based on labeling",
    "therapeutic starting doses",
    "medical dosing",
    # Never "titrate" or "do not exceed": both are ordinary community phrasing
    # ("start low and titrate up") and would tag recreational ladders (1P-LSD,
    # 2C-T-7, 3-MeO-PCP) as clinical. Never bare "product labeling" either: a
    # note can cite a product's label as evidence about an unregulated
    # preparation's strength (mitragynine, 7-hydroxymitragynine) without the
    # ladder being clinical. A `therapeutic` tag ranks a ladder last, so a wrong
    # one hides the substance's own ladder behind another source's.
)


# External datasource extractions (Substance-shaped JSON with x_* extension
# fields). Produced out-of-repo by pipeline/fetch/brushers/extract.py from the
# raw files in ~/Developer/piru-data. Kept out of the repo by design —
# the built SQLite is the committed artifact, the raw extractions are not.
# Override with PIRU_EXTERNAL_DIR if regenerated elsewhere.
EXTERNAL_DIR = local_paths.extract_dir()
PYRLS_EXT = EXTERNAL_DIR / "pyrls.substances.json"
MEDTAP_EXT = EXTERNAL_DIR / "medtap.substances.json"
NPS_EXT = EXTERNAL_DIR / "nps_datahub.substances.json"

# What each external extract contributes, for the missing-source preflight below.
# Their ingesters (ingest_pyrls/medtap/nps) skip a missing file
# *silently*, so without a preflight a contributor lacking them would build a
# quietly-partial DB and never know. These come from private datasources that are
# intentionally not in this open-source repo (see extract.py).
EXTERNAL_SOURCES = [
    (
        PYRLS_EXT,
        "pyrls",
        "Rx clinical reference: regulatory status, drug classes, tags",
    ),
    (MEDTAP_EXT, "medtap", "FDA structured product labels: regulatory status, MOA"),
    (
        NPS_EXT,
        "nps-datahub",
        "chemical-identifier + forensic physicochemical backfill (CAS/InChIKey/SMILES, logP/pKa/LD50…)",
    ),
]


def check_external_sources() -> None:
    """Loudly report any missing external datasource extract before building.

    Warns rather than fails so the offline build from committed inputs still
    works for a public contributor — it just produces a DB that is *knowingly*
    partial. Set ``PIRU_REQUIRE_EXTERNAL=1`` to hard-fail instead (use this in
    the maintainer's own builds so a partial DB never ships by accident).
    """
    missing = [(slug, desc) for (path, slug, desc) in EXTERNAL_SOURCES if not path.exists()]
    if not missing:
        print(
            f"✓ All {len(EXTERNAL_SOURCES)} external datasource extracts present in {EXTERNAL_DIR}",
            file=sys.stderr,
        )
        return
    print("", file=sys.stderr)
    print("⚠️  MISSING EXTERNAL DATASOURCES — the DB will build but be PARTIAL:", file=sys.stderr)
    for slug, desc in missing:
        print(f"     • {slug}: {desc}", file=sys.stderr)
    print(f"   Expected in: {EXTERNAL_DIR}  (override dir with PIRU_EXTERNAL_DIR)", file=sys.stderr)
    print(
        "   Regenerate from the private datasources: python3 pipeline/fetch/brushers/extract.py",
        file=sys.stderr,
    )
    print("", file=sys.stderr)
    if os.environ.get("PIRU_REQUIRE_EXTERNAL") == "1":
        print("PIRU_REQUIRE_EXTERNAL=1 set → refusing to build a partial DB.", file=sys.stderr)
        sys.exit(2)


# Default source priority. Lower number = higher priority. User can override.
SOURCES = [
    (
        "piru-curated",
        "Piru editors",
        "Written by Piru's editors in the app's open-source repository. GPL-3.0.",
    ),
    (
        "peer-review-primary",
        "Published literature",
        "Research notes written from the literature. A row links its source when it cites one.",
    ),
    # dose.wiki leads the community sources. Only its expert-reviewed articles
    # contribute doses, durations, half-lives and bindings, and a defect reported
    # there is corrected upstream within days, so ranking it first means a fix
    # lands for every reader instead of being papered over here.
    #
    # Any change to the order of this list needs `currentSourceOrderMigration`
    # in SubstanceStore.swift bumped, or existing installs keep the old order.
    ("dosewiki", "dose.wiki", "Community encyclopedia at dose.wiki. CC0 1.0."),
    # drug.community (shown as substance.wiki) ranks above the volunteer wikis
    # so its dose ladders win where dose.wiki has no reviewed article;
    # PsychonautWiki backfills any gaps. Genuine dose bugs are
    # corrected in the piru-curated layer (which outranks everything).
    ("drug.community", "substance.wiki", "Community database."),
    ("psychonautwiki", "PsychonautWiki", "Community wiki at psychonautwiki.org. CC BY-SA 4.0."),
    (
        "dailymed",
        "DailyMed",
        "U.S. product labels from DailyMed, the National Library of Medicine's label database.",
    ),
    (
        "pdsp",
        "PDSP Ki database",
        "Receptor affinity measurements from the NIMH Psychoactive Drug Screening Program.",
    ),
    ("pubchem", "PubChem", "The National Library of Medicine's open chemistry database."),
    ("wikidata", "Wikidata", "Open knowledge base at wikidata.org. CC0 1.0."),
    (
        "dea-orange-book",
        "DEA Orange Book",
        "U.S. Drug Enforcement Administration controlled-substance schedules. "
        "U.S. government work, public domain.",
    ),
    # Appended at lowest priority so they only FILL GAPS (existing recreational
    # sources win on conflict). pyrls/medtap supply regulatory status,
    # indications, contraindications, and per-compound mechanism for the
    # medication side; nps-datahub supplies chemical identifiers
    # (identifier-only, never new substances).
    (
        "pyrls",
        "Pyrls clinical reference",
        "Prescription-drug clinical reference: regulatory status and drug classes.",
    ),
    (
        "medtap",
        "MedTAP",
        "U.S. FDA structured product labels, as compiled by MedTAP.",
    ),
    (
        "nps-datahub",
        "NPS Data Hub",
        "Forensic chemistry catalog at nps-datahub.com, used for identifiers only.",
    ),
    # Lowest priority: a Chinese-language source whose text only WINS when the
    # app runs in Chinese (the resolver floats matching-language text above
    # source priority). In English it fills gaps via machine translation.
    (
        "freeodwiki",
        "FreeOD Wiki",
        "Chinese-language community wiki at freeodwiki.org. CC BY-SA 4.0.",
    ),
    # Commercial-safe open pharmaceutical & regulatory registries (Schema v7, 2026-12 pass).
    # Appended at the end so existing recreational/literature source priority ranks stay unchanged.
    (
        "fda-gsrs",
        "FDA GSRS",
        "FDA Global Substance Registration System (openFDA other/substance). US Public Domain / CC0 1.0.",
    ),
    (
        "openfda-ndc",
        "openFDA NDC",
        "U.S. FDA National Drug Code Directory (openFDA drug/ndc). US Public Domain / CC0 1.0.",
    ),
    (
        "openfda-moa",
        "openFDA Labels",
        "Structured pharmacologic classes from openFDA drug labeling. US Public Domain / CC0 1.0.",
    ),
    (
        "fda-ddi-table",
        "FDA Clinical DDI Table",
        "FDA Drug Development and Drug Interactions table (ICH M12). US Public Domain.",
    ),
    ("cpic", "CPIC", "Clinical Pharmacogenetics Implementation Consortium (cpic-data). CC0 1.0."),
    (
        "juriscription",
        "Juriscription",
        "Cross-jurisdiction US/UK/EU drug registry (cleaned). CC0 1.0.",
    ),
    (
        "ansm-bdpm",
        "ANSM BDPM",
        f"Base de Données Publique des Médicaments (ANSM, fetched {BDPM_EXTRACT_DATE}). Etalab Licence Ouverte v2.0.",
    ),
    (
        "health-canada-dpd",
        "Health Canada DPD",
        "Health Canada Drug Product Database. Open Government Licence — Canada.",
    ),
    (
        "aemps-cima",
        "AEMPS CIMA",
        "Spanish Agency of Medicines Nomenclator (2026-12-21). Spanish PSI Ley 37/2007.",
    ),
    (
        "anvisa",
        "ANVISA",
        "Brazilian Health Regulatory Agency open medicines catalog. Brazilian Open Data.",
    ),
    ("tfda", "TFDA", "Taiwan Food and Drug Administration active drug licenses. OGDL-1.0."),
    (
        "mhlw-nhi",
        "MHLW NHI",
        "Japan Ministry of Health, Labor and Welfare NHI Drug Price Standard. PDL 1.0.",
    ),
    (
        "kiesel-2018",
        "Kiesel et al. 2018",
        "German Anticholinergic Burden Score (BMC Geriatrics 2018;18:239). CC BY 4.0.",
    ),
    (
        "nervewing",
        "Nervewing",
        "First-hand psychoactive bioassays and summaries by Nervewing (nervewing.blogspot.com), bundled with author permission.",
    ),
]

#: A source whose material for ONE field is better than its overall rank says.
#:
#: `after` names the last source that still outranks it there; the stored
#: priority is that source's position in the list above plus one, so the
#: override slots in directly beneath it and a tie falls back to the ordinary
#: source order. The number is a fixed rank in the same space the user's source
#: order uses, so reordering sources moves the others around it.
#:
#: Three fields consult it — ``descriptions``, ``doses`` and ``durations`` —
#: each through its own resolver in ``SubstanceReadModel``, so a row here moves
#: exactly the field it names. Every other field resolves on source priority
#: with nothing in front of it. The Python mirrors (``snapshots.py``,
#: ``audit/dump_substance_library.py``) read the same table.
SOURCE_FIELD_PRIORITY: tuple[tuple[str, str, str, str], ...] = (
    (
        "descriptions",
        "dosewiki",
        "piru-curated",
        "A dose.wiki summary is written specifically for its article (in both "
        "English and Simplified Chinese), beating copied wiki leads and "
        "community-translated prose for the overview field.",
    ),
    (
        "descriptions",
        "nervewing",
        "psychonautwiki",
        "Nervewing's original English bioassay summaries fill missing overviews "
        "for rare compounds and beat machine-translated FreeOD Wiki English, "
        "while staying below curated Piru, dose.wiki, and PsychonautWiki.",
    ),
    (
        "durations",
        "drug.community",
        SOURCES[-1][0],
        "substance.wiki records a timeline as single absolute boundaries "
        "(onset ends at 0.5 min, peak runs 30–60 min), so every phase length "
        "Piru derives from it is a point with no interval. Its timeline sits at "
        "the very end, beneath every source that states an interval, so it "
        "draws the curve only for the routes nobody else describes.",
    ),
)

# --- FreeOD Wiki ingest helpers ---------------------------------------------

_CJK_RE = re.compile(r"[㐀-䶿一-鿿]")

# FreeOD 精神活性分类 (psychoactive class) -> SubstanceCategory rawValue. Mapped
# to English here so add_category's normalize_category resolves cleanly and the
# iOS SubstanceCategory(rawValue:) decode succeeds. Unmapped classes are simply
# skipped (the substance falls back to "Other" / a higher-priority source).
FREEOD_CATEGORY_MAP = {
    "兴奋剂": "Stimulant",
    "兴奋剂（弱）": "Stimulant",
    "抑制剂": "Depressant",
    "镇静剂": "Depressant",
    "迷幻剂": "Psychedelic",
    "致幻剂": "Psychedelic",
    "共情剂": "Empathogen",
    "解离剂": "Dissociative",
    "阿片类药物": "Opioid",
    "阿片类药物 (受体拮抗剂)": "Opioid",
    "阿片类": "Opioid",
    "谵妄剂": "Deliriant",
    "大麻类": "Cannabinoid",
    "大麻素": "Cannabinoid",
    "益智药": "Nootropic",
    "促醒剂": "Eugeroic",
    "觉醒剂": "Eugeroic",
    "苯二氮卓类物质": "Benzodiazepine",
    "苯二氮卓类": "Benzodiazepine",
    "加巴喷丁类": "GABAergic",
    "抗抑郁药": "Antidepressant",
    "抗精神病药": "Antipsychotic",
    "镇痛药": "Analgesic",
    "止痛药": "Analgesic",
    "抗组胺药": "Antihistamine",
    "抗惊厥药": "Anticonvulsant",
    "抗癫痫药": "Anticonvulsant",
    "补充剂": "Supplement",
    "膳食补充剂": "Supplement",
    "肽": "Peptide",
    "多肽": "Peptide",
}


# Titles a page carried before upstream renamed it. Journals logged under the old
# name resolve by alias.
FREEOD_FORMER_TITLES: dict[str, list[str]] = {
    "IHCH-7113": ["IHCH-711"],
}

# Effect links the FreeOD extractor reads from a page's prose that are not the
# page's own effects. The extractor takes every link into 药效/ on the page, so
# a page that mentions an effect it counteracts or an etymology claims it.
FREEOD_EFFECT_EXCLUSIONS: dict[str, dict[str, str]] = {
    "8-氯茶碱": {"困倦": "the drowsiness of diphenhydramine it counteracts"},
    "颠茄": {"扩大": "etymology: the eye drops once used to dilate pupils"},
}


# Curated zh→English canonical map for FreeOD pages written with a fully
# Chinese intro (no English name anywhere on the page) where the auto-miner
# can't recover one. Targets are verified to exist in the bundled DB by an
# ingest-time check; an unrecognized target is still a valid English canonical
# (the page becomes an English-named new substance). Uncertain botanicals/RCs are
# intentionally omitted: they stay FreeOD-only entries under their Chinese title.
FREEOD_NAME_OVERRIDE = {
    # The page URL is 多拉西敏; its article is about 多西拉敏, doxylamine.
    "多拉西敏": "Doxylamine",
    # The page lists no name Piru already carries, so without this it would
    # mint a substance titled in Chinese.
    "二氟莫达非尼": "Flmodafinil",
    # The α-PHP page also lists the short name "alpha-PHP", which an earlier
    # source carries as its own row until the InChIKey merge folds it in.
    "α-PHP": "alpha-Pyrrolidinohexiophenone",
    # The α-PiHP page lists α-PHP's systematic name among its own.
    "α-PiHP": "alpha-PiHP",
    # Each of these pages lists a short name another substance owns ("Drone"
    # belongs to mephedrone and pentedrone alike, "Hexen" folds onto hexedrone,
    # "8-CTP" would rename the existing row).
    "NMP": "Pentedrone",
    "NEH": "N-Ethylhexedrone",
    "8-氯茶碱": "1,3-Dimethyl-8-Chloroxanthine",
    # Chinese-titled pages whose only other name is Chinese: N-cyclopropylpemoline
    # and 3,4,5-trimethoxyphenethylamine.
    "环唑酮": "Cyclazodone",
    "麦斯卡林": "Mescaline",
    "乙酰芬太尼": "Acetylfentanyl",
    "二氢可待因": "Dihydrocodeine",
    "肌酸": "Creatine",
    "胞磷胆碱": "Citicoline",
    "颠茄": "Belladonna",
    "曼陀罗属": "Datura",
    "毒蝇伞": "Amanita Muscaria",
    "豹斑鹅膏": "Amanita Pantherina",
    "吡溴唑仑": "Pyrazolam",
    "氟溴唑仑": "Flubromazolam",
    "氟溴西泮": "Flubromazepam",
    "氟阿普唑仑": "Flualprazolam",
    "氟氯替唑仑": "Fluclotizolam",
    "去氯依替唑仑": "Deschloroetizolam",
    "环己丙甲胺": "Propylhexedrine",
    "夏威夷小木玫瑰": "Hawaiian Baby Woodrose",
    "墨西哥鼠尾草": "Salvia Divinorum",
    "骆驼蓬": "Syrian Rue",
    "细花含羞草": "Mimosa Hostilis",
    "绿九节": "Psychotria Viridis",
    "墨西哥裸盖菇": "Psilocybe Mexicana",
    "蓝柄裸盖菇": "Psilocybe Cyanescens",
    "普罗斯卡林": "Proscaline",
    "异丙基麦司卡林": "Isoproscaline",
    "硝基甲喹酮": "Nitromethaqualone",
    "烟草": "Tobacco",
    "1,3-丁二醇": "1,3-Butanediol",
    "美洛加巴林": "Mirogabalin",
    "win-1161-3": "Methiodone",
    "乙卡西酮": "Ethylcathinone",
    # FreeOD's PCA is 1-phenylcyclohexan-1-amine (CAS 2201-24-3, NMDA dissociative),
    # NOT Piru's PCA alias for 4-Chloroamphetamine (CAS 64-12-0).
    "PCA": "1-Phenylcyclohexylamine",
    "三色牵牛": "Ipomoea Tricolor",
    "牵牛花": "Morning Glory",
    "死藤": "Banisteriopsis Caapi",
    "秘鲁火炬仙人掌": "Peruvian Torch",
    "乌羽玉": "Lophophora Williamsii",
    "水虉草": "Phalaris",
    "亚硝酸酯": "Poppers",
    # Chinese-titled pages whose English/street name mined to a junk fragment
    # (a single letter or a number split out of a systematic name), which then
    # became a bogus canonical.
    "甲基己胺": "DMAA",
    "艾斯卡林": "Escaline",
    "可可": "Cocoa",
    # FreeOD-only pages with no Latin name among their own names. Each English
    # name is the one the page itself gives: its IUPAC name (oxymorphazone,
    # 6-hydrazono-17-methyl-4,5-epoxymorphinan-3,14-diol), the binomial its
    # text states (Lophophora fricii, Amanita mappa = A. citrina, Anadenanthera
    # peregrina = yopo), or its stated composition (dextromethorphan 10-15 mg +
    # guaifenesin 100 mg).
    "羟吗啡酮腙": "Oxymorphazone",
    "复方甘草片": "Compound Licorice Tablets",
    "愈美片": "Dextromethorphan-Guaifenesin",
    "橙黄鹅膏": "Amanita Citrina",
    "翠冠玉": "Lophophora Diffusa",
    "银冠玉": "Lophophora Fricii",
    "鹅花树": "Tabernanthe Iboga",
    "大果柯拉豆": "Yopo",
    # Titled 鼠尾草素乙 (salvinorin B), but the article and its IUPAC name are
    # salvinorin B methoxymethyl ether (2-MMSB).
    "鼠尾草素乙": "2-Methoxymethyl-salvinorin B",
}

# FreeOD index/category/genus pages that aren't individual substances — skipped
# so they don't pollute the substances table.
FREEOD_SKIP_PAGES = {
    "吸入剂",  # Inhalants — category page
    "致幻仙人掌",  # Hallucinogenic cacti — category page
    "裸盖菇属",  # Psilocybe — genus index
    "精神活性相思树属植物",  # Psychoactive Acacia spp — category page
}


_LATIN_RE = re.compile(r"[A-Za-z]")


def localized_zh_titles() -> dict[str, str]:
    """zh-Hans/zh-Hant title -> canonical name, from data/curated/localized-names.json."""
    path = CURATED_DIR.parent / "localized-names.json"
    if not path.exists():
        return {}
    out: dict[str, str] = {}
    for entry in json.loads(path.read_text()).get("names", []):
        for lang in ("zh-Hans", "zh-Hant"):
            if entry.get(lang):
                out.setdefault(entry[lang], entry["substance"])
    return out


def _freeod_canonical_name(title: str, names: list[str]) -> str | None:
    """Pick a Latin canonical name for a FreeOD page so it matches an existing
    English substance; fall back to the zh title for FreeOD-only compounds.

    Candidates that are clearly fragments — a lone letter or a number split out
    of a systematic name like "3,4-dimethoxy…" by comma-splitting — are rejected
    so they can never become a bogus canonical (a substance named "1" or "H", or
    a duplicate of an existing one)."""

    def is_fragment(c: str) -> bool:
        # No alpha at all ("1", "3-"), or a single bare letter ("H", "E").
        alpha = [ch for ch in c if ch.isalpha()]
        return not alpha or (len(alpha) < 2 and len(c) <= 2)

    cands = [
        c.strip() for c in ([title] + list(names)) if c and c.strip() and not _CJK_RE.search(c)
    ]
    for c in cands:
        if len(c) >= 3 and any(ch.isalpha() for ch in c) and not is_fragment(c):
            return c
    for c in cands:
        if not is_fragment(c):
            return c
    # Every Latin candidate was a fragment — keep the zh title rather than junk.
    return (title or "").strip() or None


def _freeod_range(r) -> dict | None:
    """Convert the extractor's dose value into add_dose's {lower,upper}. A
    {min,max} range maps directly; a bare scalar (a single-value tier) becomes a
    degenerate range so it still classifies."""
    if r is None:
        return None
    if isinstance(r, dict):
        return {"lower": r.get("min"), "upper": r.get("max")}
    return {"lower": r, "upper": r}


# --- dose.wiki ingest helpers -----------------------------------------------

#: dose.wiki's inline reference markers, which it leaves inside field values —
#: `NMDA[cite:doi-10-1007-164-2018-124]` as a *target*, `[citation-needed]`
#: mid-sentence. A target keyed on the raw string mints a phantom receptor, so
#: every value read from a dose.wiki record is stripped through this first.
_DOSEWIKI_CITE_MARKER = re.compile(r"\[cite:[^\]]*\]|\[citation[- ]needed\]", re.IGNORECASE)

#: dose.wiki's dose bands, in Piru's names. Only `moderate` differs.
DOSEWIKI_TIERS = {
    "threshold": "threshold",
    "light": "light",
    "moderate": "common",
    "strong": "strong",
    "heavy": "heavy",
}

#: dose.wiki's duration stages, in Piru's phase names. `come_up` and
#: `after_effects` are Piru's `comeup` and `afterglow` under other spellings.
DOSEWIKI_STAGES = {
    "onset": "onset",
    "come_up": "comeup",
    "peak": "peak",
    "offset": "offset",
    "after_effects": "afterglow",
    "total_duration": "total",
}

#: Duration units as dose.wiki writes them, including the two it misspells.
_DOSEWIKI_TIME_MINUTES = {
    "seconds": 1 / 60,
    "minutes": 1.0,
    "hours": 60.0,
    "houres": 60.0,
    "hours hours": 60.0,
    "days": 1440.0,
}

#: A half-life stated as a value or a range with a time word: "7-10 hours",
#: "~39 minutes", "3 days". Anything else — "variable", "several hours", a
#: parenthetical naming a metabolite — yields nothing.
_DOSEWIKI_HALF_LIFE = re.compile(
    r"^[~≈\s]*(\d+(?:\.\d+)?)\s*(?:[-–—]\s*(\d+(?:\.\d+)?)\s*)?(second|minute|hour|day|week)s?\b",
    re.IGNORECASE,
)
_DOSEWIKI_HALF_LIFE_UNITS = {
    "second": 1 / 60,
    "minute": 1.0,
    "hour": 60.0,
    "day": 1440.0,
    "week": 10080.0,
}

#: An affinity dose.wiki states as a value with a unit, at the start of the
#: field: `EC50 74.3 nM (racemate)`, `Ki 345 ± 118 nM in a recombinant assay`.
#: The measure word is required, so `nanomolar`, `Lower affinity` and a bare
#: number all fall through; so does a `pKi`, which is a log value this does not
#: convert.
_DOSEWIKI_AFFINITY = re.compile(
    r"^\s*(Ki|EC50|IC50)\s*[:=]?\s*(\d+(?:\.\d+)?)\s*(?:±\s*\d+(?:\.\d+)?\s*)?"
    r"(nM|pM|µM|μM|uM|mM|nmol/L|µmol/L|μmol/L)\b",
    re.IGNORECASE,
)
#: A second value+unit anywhere after the first. Its presence means the field
#: holds more than one measurement — `40 nM (DXM), 484 nM (DXO)` states two
#: compounds' affinities in one cell, and picking either would be a guess.
_DOSEWIKI_SECOND_VALUE = re.compile(
    r"\d+(?:\.\d+)?\s*(?:nM|pM|µM|μM|uM|mM|nmol/L|µmol/L|μmol/L)\b", re.IGNORECASE
)
_DOSEWIKI_TO_NM = {
    "pm": 0.001,
    "nm": 1.0,
    "µm": 1000.0,
    "μm": 1000.0,
    "um": 1000.0,
    "mm": 1_000_000.0,
    "nmol/l": 1.0,
    "µmol/l": 1000.0,
    "μmol/l": 1000.0,
}

#: How a dose.wiki `tag` or `efficacy` phrase names one of Piru's actions.
#: Ordered: the first pattern that matches wins, so the specific readings
#: ("partial agonist", "reuptake inhibitor") are tried before the general ones.
#: A phrase matching none of them leaves the row without an action, and a row
#: without an action is dropped — `modulator` is Piru's fallback for an
#: un-decodable action and using it here would un-classify the substance.
_DOSEWIKI_ACTIONS: tuple[tuple[re.Pattern, str], ...] = tuple(
    (re.compile(pattern, re.IGNORECASE), action)
    for pattern, action in (
        (r"\bpositive allosteric modulator\b|\bPAM\b", "positiveAllostericModulator"),
        (r"\bnegative allosteric modulator\b|\bNAM\b", "negativeAllostericModulator"),
        (r"\binverse agonist\b", "inverseAgonist"),
        (r"\bpartial agonist\b|\bagonist \(partial\)", "partialAgonist"),
        (r"\breleasing agent\b|\breleaser\b", "releasingAgent"),
        (r"\breuptake inhibitor\b|\buptake inhibitor\b", "reuptakeInhibitor"),
        (r"\bchannel blocker\b", "channelBlocker"),
        (
            r"\b(?:monoamine oxidase|enzyme|acetylcholinesterase|cholinesterase|"
            r"carbonic anhydrase|aromatase) inhibitor\b",
            "enzymeInhibitor",
        ),
        (r"\bantagonist\b", "antagonist"),
        (r"\bfull agonist\b|\bagonist \(full\)|\bagonist\b", "agonist"),
    )
)


def dosewiki_clean(value: str | None) -> str:
    """`value` with dose.wiki's inline reference markers removed."""
    return _DOSEWIKI_CITE_MARKER.sub("", value or "").strip()


def display_receptor_target(raw: str) -> str:
    """One receptor name in Piru's display form.

    Mirrors `ReceptorTargetKey.display` in Piru/Data/Pharmacology so a target
    written here folds the same way the app folds it: a non-leading
    parenthetical qualifier and everything after it goes, as do a leading
    enantiomer prefix and a trailing "receptor(s)". A parenthetical that OPENS
    the string is the whole name and is kept.
    """
    text = (raw or "").strip()
    open_paren = text.find("(")
    if open_paren > 0:
        text = text[:open_paren].strip()
    for prefix in ("(+)-", "(−)-", "(-)-", "(±)-"):
        text = text.replace(prefix, "")
    for suffix in (" receptors", " receptor"):
        if text.endswith(suffix):
            text = text[: -len(suffix)]
            break
    return text.strip()


def fold_receptor_target(raw: str) -> str:
    """Case- and whitespace-insensitive `display_receptor_target`, for lookup."""
    return " ".join(display_receptor_target(raw).lower().split())


def cas_check_digit_holds(cas: str) -> bool:
    """Whether a CAS registry number's final digit is the one its body implies.

    The check digit is the sum of each preceding digit times its position from
    the right, modulo 10 — so a transposition or a typo fails arithmetic rather
    than having to be recognized.
    """
    match = re.fullmatch(r"(\d{2,7})-(\d{2})-(\d)", (cas or "").strip())
    if not match:
        return False
    body = match.group(1) + match.group(2)
    total = sum(int(digit) * weight for weight, digit in enumerate(reversed(body), start=1))
    return total % 10 == int(match.group(3))


def inchikey_from_smiles(smiles: str) -> str | None:
    """The InChIKey RDKit computes for `smiles`, or None if it will not parse."""
    try:
        from rdkit import Chem, RDLogger
        from rdkit.Chem.inchi import MolToInchiKey
    except ImportError:
        return None
    RDLogger.DisableLog("rdApp.*")
    mol = Chem.MolFromSmiles(smiles)
    if mol is None:
        return None
    return MolToInchiKey(mol) or None


def largest_fragment_smiles(smiles: str) -> str | None:
    """The heaviest disconnected fragment of `smiles` — the parent of a salt."""
    try:
        from rdkit import Chem, RDLogger
    except ImportError:
        return None
    RDLogger.DisableLog("rdApp.*")
    mol = Chem.MolFromSmiles(smiles)
    if mol is None:
        return None
    fragments = Chem.GetMolFrags(mol, asMols=True)
    if len(fragments) < 2:
        return smiles
    return Chem.MolToSmiles(max(fragments, key=lambda m: m.GetNumHeavyAtoms()))


_STEREO_UNSPECIFIED = "UHFFFAOYSA"


def dosewiki_identity_corrections(
    stored: dict[str, str | None], claimed: dict[str, str | None]
) -> list[tuple[str, str, str | None]]:
    """What dose.wiki's chemistry settles about a Piru row that is wrong about
    itself. Returns ``(column, new_value, rule)`` triples; an empty list means
    the stored identity stands.

    `stored` and `claimed` each carry ``smiles``, ``inchikey`` (as stated) and
    ``cas``. Only a row that contradicts *itself* is corrected, and only where
    dose.wiki's record is internally consistent and names the same skeleton —
    the correction then restores the row's own claim rather than importing a
    foreign one. Where the two sides both state a stereo layer and disagree,
    nothing here can say which is right, so nothing is written; that is a
    question for a person and it is listed in the build report.

    Rules, each named in the triple it emits:

    * ``key_from_own_smiles`` — Piru's InChIKey does not recompute from Piru's
      SMILES, and dose.wiki's key equals that recomputation. The structure was
      right and the key was the fabrication.
    * ``smiles_from_own_key`` — Piru's SMILES draws a different skeleton from
      the one its own key names (2C-B drawn as the 2,4-dimethoxy-5-bromo
      regioisomer under the right key), and dose.wiki's SMILES recomputes to
      exactly that key. The key was right; the drawing is replaced.
    * ``smiles_regains_stereo`` — Piru's SMILES is stereo-flat while its key
      carries a stereo layer, and dose.wiki's SMILES recomputes to exactly that
      key. The key already asserted the stereo; the SMILES now draws it.
    * ``freebase_replaces_salt`` — Piru stores a multi-fragment (salt) SMILES
      whose parent skeleton is dose.wiki's freebase. Piru's own convention is
      the freebase parent, so the SMILES and key are replaced by dose.wiki's
      and the formula and mass are nulled for ``reconcile_formula_from_structure``
      to rederive.
    * ``cas_check_digit`` — Piru's CAS fails its own check digit and
      dose.wiki's passes, on the same skeleton.
    """
    out: list[tuple[str, str, str | None]] = []
    claimed_smiles = (claimed.get("smiles") or "").strip()
    claimed_key = inchikey_from_smiles(claimed_smiles) if claimed_smiles else None
    stated = (claimed.get("inchikey") or "").strip()
    if not claimed_key or (stated and stated != claimed_key):
        return out  # dose.wiki is silent or disagrees with itself: no arbiter
    stored_smiles = (stored.get("smiles") or "").strip()
    stored_key = (stored.get("inchikey") or "").strip()
    recomputed = inchikey_from_smiles(stored_smiles) if stored_smiles else None

    if stored_smiles and "." in stored_smiles:
        parent = largest_fragment_smiles(stored_smiles)
        parent_key = inchikey_from_smiles(parent) if parent else None
        if parent_key and parent_key[:14] == claimed_key[:14]:
            out.append(("smiles", claimed_smiles, "freebase_replaces_salt"))
            out.append(("inchikey", claimed_key, "freebase_replaces_salt"))
            out.append(("formula", "", "freebase_replaces_salt"))
    elif stored_key and recomputed and recomputed != stored_key:
        if stored_key[:14] != claimed_key[:14]:
            pass  # a different skeleton is a join question, not a correction
        elif claimed_key == recomputed:
            out.append(("inchikey", claimed_key, "key_from_own_smiles"))
        elif claimed_key == stored_key and recomputed[:14] != stored_key[:14]:
            out.append(("smiles", claimed_smiles, "smiles_from_own_key"))
        elif claimed_key == stored_key and recomputed[15:25] == _STEREO_UNSPECIFIED:
            out.append(("smiles", claimed_smiles, "smiles_regains_stereo"))

    stored_cas = (stored.get("cas") or "").strip()
    claimed_cas = (claimed.get("cas") or "").strip()
    same_skeleton = bool(stored_key) and stored_key[:14] == claimed_key[:14]
    if (
        stored_cas
        and claimed_cas
        and same_skeleton
        and not cas_check_digit_holds(stored_cas)
        and cas_check_digit_holds(claimed_cas)
    ):
        out.append(("cas", claimed_cas, "cas_check_digit"))
    return out


def dosewiki_duration_profile(stages: dict | None) -> dict:
    """dose.wiki's stages as `add_duration_profile`'s {phase: {min, max}}, in
    minutes. A stage missing either bound is left out — a half-open phase says
    nothing a curve can draw."""
    profile: dict[str, dict[str, float]] = {}
    for raw_phase, value in (stages or {}).items():
        phase = DOSEWIKI_STAGES.get(raw_phase)
        if not phase or not isinstance(value, dict):
            continue
        factor = _DOSEWIKI_TIME_MINUTES.get((value.get("unit") or "").strip().lower())
        low, high = to_float(value.get("min")), to_float(value.get("max"))
        if factor is None or low is None or high is None:
            continue
        profile[phase] = {"min": low * factor, "max": high * factor}
    return profile


def dosewiki_half_life_range(text: str | None) -> tuple[float, float | None] | None:
    """``(low_minutes, high_minutes)`` for a dose.wiki half-life string.

    A range yields ``(low, high)`` (with ``high > low``); a single value or
    equal endpoints yields ``(value, None)``.
    """
    match = _DOSEWIKI_HALF_LIFE.match(dosewiki_clean(text))
    if not match:
        return None
    factor = _DOSEWIKI_HALF_LIFE_UNITS[match.group(3).lower()]
    low = float(match.group(1)) * factor
    high = float(match.group(2)) * factor if match.group(2) else low
    if high < low or low <= 0:
        return None
    if high > low:
        return (low, high)
    return (low, None)


def dosewiki_half_life_minutes(text: str | None) -> float | None:
    """The midpoint, in minutes, of a half-life dose.wiki states as free text.

    A range yields its midpoint and a single value yields itself. The raw text
    is what the row's note carries, so the reader still sees the interval and
    the approximation sign this drops.
    """
    parsed = dosewiki_half_life_range(text)
    if not parsed:
        return None
    low, high = parsed
    return (low + high) / 2 if high is not None else low


def dosewiki_affinity(text: str | None) -> tuple[str, float] | None:
    """`(column, nanomolar value)` for an affinity dose.wiki states outright.

    Three kinds of cell are refused. A threshold (`Ki <10 μM`) is a screening
    result rather than an affinity and must never enter a ranking. A cell
    carrying a second value states more than one measurement. And a cell whose
    number arrives with no measure word or no unit cannot be read at all.
    """
    raw = dosewiki_clean(text)
    if not raw or "<" in raw or ">" in raw:
        return None
    match = _DOSEWIKI_AFFINITY.match(raw)
    if not match:
        return None
    if _DOSEWIKI_SECOND_VALUE.search(raw[match.end() :]):
        return None
    column = {"ki": "ki_nm", "ec50": "ec50_nm", "ic50": "ic50_nm"}[match.group(1).lower()]
    return column, float(match.group(2)) * _DOSEWIKI_TO_NM[match.group(3).lower()]


def _dosewiki_action_of(phrase: str | None) -> str | None:
    text = dosewiki_clean(phrase)
    if not text:
        return None
    # A phrase naming two efficacies at once ("full agonist in some sources and
    # partial agonist in others") is a disagreement the source did not settle.
    if re.search(r"\bpartial agonist\b", text, re.IGNORECASE) and re.search(
        r"\bfull agonist\b", text, re.IGNORECASE
    ):
        return None
    for pattern, action in _DOSEWIKI_ACTIONS:
        if pattern.search(text):
            return action
    return None


def dosewiki_action(tag: str | None, efficacy: str | None) -> str | None:
    """The Piru action a binding row names, or None if it names none.

    `tag` leads because it is the row's headline claim and `efficacy` is often a
    second, narrower observation about the same interaction. When both name an
    action and the two disagree, the row contradicts itself — hydroxyzine's α1
    row is tagged agonist and its efficacy reads Antagonist — and nothing here
    can say which half is right, so the row is dropped.
    """
    from_tag = _dosewiki_action_of(tag)
    from_efficacy = _dosewiki_action_of(efficacy)
    if from_tag and from_efficacy and from_tag != from_efficacy:
        return None
    return from_tag or from_efficacy


#: The reference marker dose.wiki leaves inside a binding row's own text. There
#: is no `reference_ids` field on a binding row, so this is the only attribution
#: any of them carries.
_DOSEWIKI_ROW_CITE = re.compile(r"\[cite:([^\]]+)\]")

#: Transporter targets where the measure a number is reported as decides which
#: experiment it came from: a releaser is characterized by an EC50 for release
#: and a blocker by a Ki or IC50 for uptake. Piru keeps the two in separate
#: columns and a build gate asserts they never cross.
_DOSEWIKI_TRANSPORTERS = frozenset({"sert", "dat", "net", "5-htt"})
_DOSEWIKI_MEASURE_FOR_ACTION = {
    "releasingAgent": {"ec50_nm"},
    "reuptakeInhibitor": {"ki_nm", "ic50_nm"},
}


def dosewiki_row_reference(row: dict, references: dict[str, dict]) -> str | None:
    """`doi:…` or `pmid:…` for the work a binding row's own text names.

    dose.wiki's binding rows have no reference field: a tenth of them carry an
    inline `[cite:<id>]` marker pointing into the article's reference list, and
    the rest assert a number with no attribution at all. A `bindings` row with a
    value and no `citation_id` is what `test_no_uncited_numeric_values` exists
    to stop, so the marker is what makes a dose.wiki binding shippable.
    """
    blob = " ".join(str(row.get(key) or "") for key in ("target", "tag", "efficacy", "affinity"))
    for marker in _DOSEWIKI_ROW_CITE.findall(blob):
        reference = references.get(marker)
        if not reference:
            continue
        if reference.get("doi"):
            return f"doi:{reference['doi']}"
        if reference.get("pmid"):
            return f"pmid:{reference['pmid']}"
    return None


def dosewiki_measure_fits_action(target: str, action: str, column: str) -> bool:
    """Whether a transporter row's measure matches the action it claims.

    dose.wiki writes `Ki` over EC50 and IC50 values freely, and on a monoamine
    transporter the label is the whole claim — a releaser's EC50 and a blocker's
    Ki describe different experiments. A row whose two halves disagree names an
    experiment nobody can identify, so it is dropped rather than re-filed under
    the column its action implies.
    """
    if fold_receptor_target(target).lower() not in _DOSEWIKI_TRANSPORTERS:
        return True
    expected = _DOSEWIKI_MEASURE_FOR_ACTION.get(action)
    return expected is None or column in expected


def load_dosewiki_ids() -> dict[str, dict]:
    """The hand-reviewed dose.wiki slug -> Piru substance join."""
    if not DOSEWIKI_IDS.exists():
        return {}
    return {
        slug: entry
        for slug, entry in json.loads(DOSEWIKI_IDS.read_text()).items()
        if not slug.startswith("_")
    }


@functools.cache
def load_dosewiki_reference_corrections(
    path: Path = DOSEWIKI_REFERENCE_CORRECTIONS,
) -> dict[str, dict]:
    """dose.wiki reference id -> the `doi`/`pmid` that replace the entry's own,
    for entries whose identifier names a different paper from their title."""
    if not path.exists():
        return {}
    return {
        ref_id: {key: entry[key] for key in ("doi", "pmid") if entry.get(key)}
        for ref_id, entry in json.loads(path.read_text()).items()
        if not ref_id.startswith("_")
    }


def load_shulgin_monographs(path: Path = SHULGIN_MONOGRAPHS) -> list[dict]:
    """Published numeric dosage/duration figures and verified identity mappings
    from Shulgin & Shulgin's PiHKAL (1991) and TiHKAL (1997)."""
    if not path.exists():
        return []
    return list(json.loads(path.read_text()).get("entries", []))


# ---------------------------------------------------------------------------
# Schema
# ---------------------------------------------------------------------------

SCHEMA_SQL = (
    r"""
PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;

CREATE TABLE sources (
    id                INTEGER PRIMARY KEY,
    slug              TEXT NOT NULL UNIQUE,
    display_name      TEXT NOT NULL,
    description       TEXT,
    default_priority  INTEGER NOT NULL,
    default_enabled   INTEGER NOT NULL DEFAULT 1
);

-- A source's rank for ONE field, where its material there is better than its
-- overall position says. `priority` is a rank in the same space as the user's
-- source order and REPLACES the source's own position when resolving that
-- field; a source with no row here keeps its position, and a tie is broken by
-- the ordinary source order. Seeded from SOURCE_FIELD_PRIORITY in
-- pipeline/build/sqlite.py, which is where the reason for each row is written.
--
-- Consulted by the descriptions, doses and durations resolvers, each joining on
-- its own field name. A resolver that wants to honor an override has to join
-- this table deliberately, so adding a row here cannot move a field nobody
-- meant to move.
CREATE TABLE source_field_priority (
    field     TEXT NOT NULL,
    source_id INTEGER NOT NULL REFERENCES sources(id),
    priority  INTEGER NOT NULL,
    note      TEXT,
    PRIMARY KEY (field, source_id)
);

CREATE TABLE citations (
    id        INTEGER PRIMARY KEY,
    doi       TEXT,
    pmid      INTEGER,
    url       TEXT,
    title     TEXT,
    year      INTEGER,
    authors   TEXT,
    is_review INTEGER DEFAULT 0,
    UNIQUE (doi, pmid, url)
);
CREATE INDEX idx_citations_doi  ON citations(doi)  WHERE doi  IS NOT NULL;
CREATE INDEX idx_citations_pmid ON citations(pmid) WHERE pmid IS NOT NULL;

CREATE TABLE substances (
    id              INTEGER PRIMARY KEY,
    canonical_name  TEXT NOT NULL UNIQUE,
    -- Optional human-facing title override. When set, the app shows this as the
    -- primary name and demotes canonical_name to the subtitle (e.g. show
    -- "2,5-DMBZP" with "1-(2,5-Dimethoxybenzyl) piperazine" beneath). canonical_name
    -- stays the UNIQUE dedup/merge key; only presentation changes. NULL = use canonical.
    display_name    TEXT,
    normalized_name TEXT NOT NULL,
    inchikey        TEXT,
    pubchem_cid     INTEGER,
    cas             TEXT,
    iupac_name      TEXT,
    smiles          TEXT,
    formula         TEXT,
    molecular_weight REAL,
    -- Physicochemical / forensic properties. NULL = unknown.
    -- Predicted/computed or rodent-assay values, NOT clinical: the app badges
    -- them as forensic (logP is computed, e.g. PubChem XLogP; LD50 is rodent and
    -- shown order-of-magnitude with species/route, never as a "safe dose").
    -- Filled by ingest_nps() and apply_pubchem_computed().
    logp                  REAL,    -- octanol/water partition coefficient (lipophilicity)
    tpsa                  REAL,    -- topological polar surface area (Å²)
    hba                   INTEGER, -- hydrogen-bond acceptor count
    hbd                   INTEGER, -- hydrogen-bond donor count
    ld50_oral_mg_per_kg   REAL,    -- rodent oral LD50 (mg/kg) — order-of-magnitude only
    ld50_dermal_mg_per_kg REAL,    -- rodent dermal LD50 (mg/kg) — order-of-magnitude only
    melting_point_c       REAL,    -- melting point (°C)
    boiling_point_c       REAL,    -- boiling point (°C)
    -- Display-policy classification, baked at build by classify_compounds().
    -- One of: recreational | dual_use | otc | medical_rx | non_recreational.
    -- Gates dose/duration visibility and recreational-browse surfacing in the app.
    display_class       TEXT,
    -- rx | otc | rx_otc_dependent | controlled_schedule_N (parsed from pyrls/medtap).
    regulatory_status   TEXT,
    -- 1 when total duration > 24h (the vitamin problem); OTC durations are
    -- suppressed when set. Recreational/dual-use are exempt (long psychedelics).
    duration_implausible INTEGER NOT NULL DEFAULT 0,
    -- Reproducible popularity score [0,1] from English-Wikipedia pageviews
    -- (data/sources/wikipedia-popularity.json, chemical-verified; applied by
    -- apply_wikipedia_popularity). Drives the "Popularity" sort — recognizable
    -- substances on top, the unmapped long tail at 0. 0 = no chemical article.
    popularity REAL NOT NULL DEFAULT 0,
    -- 1 when this substance carries NO dose_ranges, NO durations, and NO
    -- protocol_dosing rows from any source — a bare catalog stub (mostly medtap
    -- regulatory entries). The app can demote/badge these (cf.
    -- Substance.hasNoDoseData). Baked by flag_dose_less_stubs(); 0 = has at least
    -- one ladder.
    is_stub INTEGER NOT NULL DEFAULT 0,
    -- Canonical drug.community page slug (slugify of that source's drug_name),
    -- captured during ingest. drug.community's /drug/<slug> page resolves ONLY
    -- the canonical slug (no alias fallback), so the app can't derive a working
    -- link from its own name — it must use this. NULL when the substance has no
    -- drug.community entry. Carried across merges via _merge_into's COALESCE.
    drug_community_slug TEXT,
    -- FreeOD Wiki (freeodwiki.org/药物/<slug>) page slug, captured during
    -- ingest so the app can deep-link the source page (titles are Chinese).
    -- Carried across merges via _merge_into's COALESCE.
    freeodwiki_slug TEXT,
    -- dose.wiki (dose.wiki/<slug>) page slug, captured during ingest. Its slugs
    -- are lowercase-hyphenated forms of names Piru often spells differently
    -- (`4-meo-butyrfentanyl` for `4-Methoxybutyrfentanyl`), so the app cannot
    -- derive the link from its own name. Carried across merges via _merge_into's
    -- COALESCE. NULL when dose.wiki has no article.
    dosewiki_slug TEXT,
    -- The source's own page name for PsychonautWiki (its article title,
    -- psychonautwiki.org/wiki/<title>) and TripSit (its key,
    -- drugs.tripsit.me/<key>), captured during ingest from the record's name
    -- before Piru's renames. Piru's canonical name often differs (TripSit's
    -- `3-fmc` is `3-Fluoromethcathinone` here), so the app cannot build these
    -- links from its own name. Carried across merges via _merge_into's COALESCE.
    psychonautwiki_page TEXT,
    -- Pharmacokinetics REFERENCE-SUBSTANCE pointer (the derivation layer). When a
    -- substance has no citeable PK of its own, a curated flagship `pk_reference`
    -- names a structural-analogue surrogate whose PK the resolver may borrow
    -- (2-MMC → Mephedrone). pk_reference_fields is a CSV of the borrowable fields
    -- (vd,bioavailability,tmax,half_life); pk_reference_confidence caps every
    -- borrowed field's confidence. SINGLE-HOP only — a reference whose own target
    -- also carries a pk_reference is rejected at build (reject_transitive_pk_references).
    -- Carried across substance merges via _merge_into's COALESCE. NULL = no surrogate.
    pk_reference_name       TEXT,
    pk_reference_fields     TEXT,
    pk_reference_confidence TEXT,
    -- PSID FAMILY (Piru Substance ID skeleton): the stable, rebuild-invariant
    -- identity key. A 14-char InChIKey block-1 when that block is unique+trusted, else a
    -- sentinel-digit name-hash (see pipeline/psid.py). NOT unique per row:
    -- stereoisomer-family siblings (Ketamine/Esketamine) share a FAMILY and are
    -- distinguished by the form facets. Assigned by assign_substance_uids() and
    -- pinned via data/curated/substance-ids.json (derive-once). NULL only if
    -- assignment was skipped. DoseEntry.substanceUID references this value.
    substance_uid           TEXT,
    -- Curated editorial content (piru-curated only; JSON-blob TEXT, absent for
    -- the long tail — popular substances only). `popular_aliases` is a JSON
    -- array of ordered common names for the detail header (distinct from the
    -- `aliases` search index). `misconceptions` is a JSON array of MythBust
    -- (claim / correction / citations[{citation,role,note}] / pullQuote),
    -- serialized to the iOS `[MythBust]` Codable shape by
    -- build_misconceptions_json(). `combinations` is a JSON array of
    -- Combination (severity / name / description / note), built by
    -- build_combinations_json(). `water_heat` is a JSON WaterHeatGuidance
    -- object (headline / body), built by build_water_heat_json(). All decoded
    -- in SubstanceStore.decodeJSONBlob.
    -- Normalized therapeutic subclass (SSRI / SNRI / SARI / NDRI / TCA / MAOI / …),
    -- from data/curated/drug-classes.json. The free `tags` carry the same idea in
    -- four spellings and two granularities ("SSRI" and "ssri", "TCA" and
    -- "tricyclic antidepressant"), which no card can key off; this is the field
    -- that can. NULL where drug-classes.json has no entry. `drug_class_ambiguous` marks the assignments the classifier itself
    -- called contestable (bupropion, mirtazapine, tianeptine, ketamine …), so a
    -- UI can hedge rather than assert.
    drug_class              TEXT,
    drug_class_ambiguous    INTEGER NOT NULL DEFAULT 0,
    popular_aliases         TEXT,
    misconceptions          TEXT,
    combinations            TEXT,
    water_heat              TEXT,
    -- The route Quick Log and imports start on, from a curated file's
    -- `defaultRoute`: the way the substance is usually taken (Cocaine
    -- insufflated, Cannabis smoked). NULL = the app's oral-first route order.
    default_route           TEXT,
    -- The molecule this preparation's pharmacology is actually measured on, when
    -- the preparation has none of its own. A plant has no Kᵢ: every receptor
    -- number ever recorded "for cannabis" was measured on Δ9-THC, and filing them
    -- under the preparation both misattributes the assay and draws one molecule
    -- twice on any comparison ladder. So the preparation keeps its own dose,
    -- duration and logging identity and BORROWS its pharmacology from this row.
    -- Set only where ONE molecule carries the psychoactivity; ayahuasca does not
    -- qualify, its effect being the DMT × β-carboline MAOI interaction.
    active_ingredient_substance_id INTEGER REFERENCES substances(id),
    -- Schema v7: dual Medical / Recreational library framing (F028, F289, F290).
    -- Orthogonal to display_class so dual-use medicines (Ketamine, Methylphenidate,
    -- Diphenhydramine, Oxycodone) keep their recreational identity while presenting
    -- accurate clinical categories in Medicines mode.
    is_approved_medicine    INTEGER NOT NULL DEFAULT 0,
    medical_category        TEXT,
    atc_primary             TEXT,
    who_essential           INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_substances_normalized  ON substances(normalized_name);
CREATE INDEX idx_substances_inchikey    ON substances(inchikey)    WHERE inchikey    IS NOT NULL;
CREATE INDEX idx_substances_pubchem_cid ON substances(pubchem_cid) WHERE pubchem_cid IS NOT NULL;
CREATE INDEX idx_substances_cas         ON substances(cas)         WHERE cas         IS NOT NULL;
CREATE INDEX idx_substances_uid         ON substances(substance_uid) WHERE substance_uid IS NOT NULL;

CREATE TABLE aliases (
    substance_id     INTEGER NOT NULL REFERENCES substances(id),
    alias            TEXT NOT NULL,
    alias_normalized TEXT NOT NULL,
    -- BCP-47 tag for a name that only applies in one language/region: street
    -- names and locale-specific generics (paracetamol vs acetaminophen). NULL for
    -- language-neutral kinds (brand, chemical, code). Locale filters what the
    -- header *displays*; it never filters search — recall matches every name in
    -- every script regardless of app language.
    locale           TEXT,
    source_id        INTEGER REFERENCES sources(id),
    -- Form-facet annotation: the structured form an alias *names*, so a
    -- resolver (and the once-only DoseEntry backfill) can recover it from a logged
    -- string. "Focalin"/"Dexmethylphenidate" → isomer='D'; "Concerta"/"Adderall XR"
    -- → release_form='XR'; "Focalin XR" → BOTH (isomer='D', release_form='XR'). All
    -- NULL for a plain synonym that names the parent's canonical/unspecified form.
    -- Populated by annotate_alias_facets().
    --
    -- `salt_form` is populated only for injectable-ester aliases ("Estradiol
    -- Valerate" → salt_form='Valerate'), whose suffixes normalise() does NOT strip,
    -- so they stay distinct from the base's normalized key. It stays NULL for
    -- mineral salts (normalise() strips "Magnesium Citrate" → "magnesium", so a salt
    -- alias would collide with the base and can't be tagged unambiguously) and for
    -- plain synonyms. Populated for esters in build_ester_pk(). DoseEntry stores
    -- `saltForm` as a scalar, so a resolver recovers the ester from this facet.
    isomer           TEXT,
    salt_form        TEXT,
    release_form     TEXT,
    -- What kind of name this is: 'brand' for a marketed product name (Vyvanse,
    -- Ritalin, Concerta), or street, chemical, generic, product, abbreviation,
    -- code, combination, distinct_substance and the like; NULL when unclassified.
    -- Lets the display layer lead the "Also known as" subtitle with the names
    -- people recognize. 'brand' comes from annotate_alias_facets() (form-map brand
    -- lists + curated brands.json); the rest from apply_alias_kinds()
    -- (data/curated/alias-kinds.json). Not a facet and not a lookup key: display
    -- ordering only.
    kind             TEXT,
    -- Naming authority for generic (nonproprietary) names: INN, USAN, BAN, JAN,
    -- national, historical, common. NULL for non-generic kinds.
    authority        TEXT,
    -- Brand family grouping: brands sharing a family collapse to the flagship
    -- in the header subtitle (Adderall/Adderall IR/Adderall XR → "Adderall").
    -- Populated by collapse_brand_families() from shared prefix analysis.
    brand_family     TEXT,
    -- Ordering hint within the brands of one substance: 0 = a curated flagship
    -- (brands.json — the name people know best, e.g. Ritalin), 1 = an auto-derived
    -- form-map brand (a release/isomer product like Concerta/Focalin), NULL for a
    -- non-brand. Lets the subtitle lead with the iconic base brand instead of the
    -- alphabetically-first product.
    brand_rank       INTEGER,
    -- 1 when a lookup of `alias_normalized` resolves to this row's substance.
    -- Always 1 for a key one substance owns. A key several substances claim
    -- ("k": Ketamine and Clonazepam) resolves to exactly one of them, chosen by
    -- resolve_alias_owners(); the others keep the row for display and search
    -- with 0 here. The app's name→substance index reads only the 1 rows.
    owns_key         INTEGER NOT NULL DEFAULT 1,
    -- Schema v7: country-scoped proprietary brand metadata (F289, F290, #83).
    -- Comma-separated ISO-3166 alpha-2 codes (NULL = global), product-level Rx/OTC
    -- status when distinct from base drug, and exact-match guard for collision strings.
    country_codes    TEXT,
    rx_otc_status    TEXT,
    exact_match_only INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (substance_id, alias)
);
CREATE INDEX idx_aliases_normalized ON aliases(alias_normalized);

-- Enumerated valid *forms* per substance: one row per distinct
-- (substance_uid, stereo, salt, release) facet combination the catalog knows,
-- with its composed check-valid PSID and the display name to title it. The
-- single source both the QuickLog named-product picker and the migration's
-- displayNameSnapshot read, so they cannot drift. Facet columns hold the PSID
-- radix-36 CODES ('0' = unspecified; isomer D/S/L/R; salt CIT/GLY/…); the
-- `*_label` columns hold the app-facing display strings (isomer NULL, "Citrate")
-- that DoseEntry stores. Enumerated from the union of dose/duration facet tags
-- AND the facet-annotated aliases, so a dose-less folded enantiomer (D-meth,
-- Levetiracetam) still gets an identity + title even with no dose ladder.
CREATE TABLE substance_forms (
    substance_id  INTEGER NOT NULL REFERENCES substances(id),
    substance_uid TEXT NOT NULL,
    stereo        TEXT NOT NULL DEFAULT '0',
    salt          TEXT NOT NULL DEFAULT '0',
    release       TEXT NOT NULL DEFAULT '0',
    psid          TEXT NOT NULL,
    display_name  TEXT NOT NULL,
    isomer_label  TEXT,
    salt_label    TEXT,
    release_label TEXT,
    is_default    INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (substance_id, stereo, salt, release)
);
CREATE INDEX idx_substance_forms_uid ON substance_forms(substance_uid);

-- Per-product fixed strengths (product-strengths.json) — the tablet/capsule
-- strengths a branded medication ships in, so a logged brand ("Concerta") can be
-- logged as a *pill* (tap 36 mg) instead of typing raw milligrams. DISPLAY/ENTRY
-- ONLY: `strengths_mg` selects the dose `amount` (strength × count) and nothing
-- else — no fold, no facet, no dose ladder, no curve (the alcohol by-volume logger
-- picking grams is the analogue). One row per product; `strengths_mg` is a CSV of
-- ascending milligram strengths ("18,27,36,54"); `form` is 'tablet'|'capsule' (the
-- count noun). `substance_id` ties it to the brand's parent for the coverage gate.
-- Read by SubstanceStore.productStrengths(forProduct:) keyed on `product_normalized`.
CREATE TABLE product_strengths (
    product_normalized TEXT PRIMARY KEY,
    product            TEXT NOT NULL,
    substance_id       INTEGER REFERENCES substances(id),
    form               TEXT NOT NULL,
    strengths_mg       TEXT NOT NULL
);

-- Per-product duration-of-EFFECT envelopes (product-durations.json) — so an
-- extended-release brand ("Concerta", "Adderall XR") draws a curve of the labeled
-- LENGTH instead of its parent's immediate-release curve (or nothing, when the
-- release form is otherwise unmodeled). Keyed by the specific product name, NOT the
-- release-form umbrella (Concerta ~12 h ≠ Ritalin LA ~8 h ≠ Adderall XR ~11 h, all
-- 'XR'). Phases in minutes; a NULL phase means "not authored" (the app omits it).
-- These are duration-of-action envelopes (labeled efficacy hours / clinical
-- convention), NOT the plasma trace — for stimulants effect is dissociated from
-- plasma. Read by SubstanceStore.productDuration(forProduct:) keyed on
-- `product_normalized`; `substance_id` ties it to the parent for the coverage gate.
CREATE TABLE product_durations (
    product_normalized TEXT PRIMARY KEY,
    product            TEXT NOT NULL,
    substance_id       INTEGER REFERENCES substances(id),
    route              TEXT NOT NULL,
    onset_min          REAL, onset_max          REAL,
    comeup_min         REAL, comeup_max         REAL,
    peak_min           REAL, peak_max           REAL,
    offset_min         REAL, offset_max         REAL,
    afterglow_min      REAL, afterglow_max      REAL,
    total_min          REAL, total_max          REAL
);

-- Per-product drug-RELEASE profiles (product-release.json) — the plasma side of an
-- extended-release product, kept apart from its effect envelope above. One row per
-- release input: `fraction` of the dose, `lag_min` before it starts, and `kind`
-- 'first_order' (absorbed like the parent's immediate-release tablet; `tmax_min`
-- the plasma Tmax that input reaches alone, NULL for the parent's own; or
-- `absorption_half_life_min` instead, for an input that enters more slowly than
-- the parent is cleared, where a Tmax cannot name the rate) or 'zero_order'
-- (constant rate across `duration_min`). The app sums the inputs on
-- the parent's elimination half-life for every body-load figure of the dose. Read
-- by SubstanceStore.productRelease(forProduct:) keyed on `product_normalized`.
-- `relative_bioavailability` is the product's plasma exposure per labeled
-- milligram relative to the parent's plain oral form (the same value on each of
-- the product's rows): the effect model multiplies the dose by it, and the
-- inputs' fractions then split what is left.
CREATE TABLE product_release (
    product_normalized TEXT NOT NULL,
    input_index        INTEGER NOT NULL,
    product            TEXT NOT NULL,
    substance_id       INTEGER REFERENCES substances(id),
    fraction           REAL NOT NULL,
    kind               TEXT NOT NULL CHECK (kind IN ('first_order', 'zero_order')),
    lag_min            REAL NOT NULL DEFAULT 0,
    tmax_min           REAL,
    duration_min       REAL,
    absorption_half_life_min REAL,
    relative_bioavailability REAL NOT NULL DEFAULT 1,
    PRIMARY KEY (product_normalized, input_index)
);

-- Per-product measured time courses of EFFECT (product-effect-course.json) — the
-- effect side of an extended-release product, apart from its release inputs above
-- and its duration envelope. One row per point: `minutes` after the dose and the
-- `effect` there relative to the product's own peak (0–1), read from a table of a
-- placebo-controlled laboratory-classroom study. The timeline's effect curve for a
-- dose logged under the product passes through the points. Read by
-- SubstanceStore.productEffectCourse(forProduct:) keyed on `product_normalized`.
CREATE TABLE product_effect_course (
    product_normalized TEXT NOT NULL,
    point_index        INTEGER NOT NULL,
    product            TEXT NOT NULL,
    substance_id       INTEGER REFERENCES substances(id),
    minutes            REAL NOT NULL CHECK (minutes >= 0),
    effect             REAL NOT NULL CHECK (effect BETWEEN 0 AND 1),
    PRIMARY KEY (product_normalized, point_index)
);

-- Depot (oil/IM) PK parameters for injectable hormone esters (data/curated/
-- ester_pk/*.json) — the three-compartment rate constants the Injection Levels
-- tool needs to draw a serum-level curve for estradiol/testosterone esters. Rates
-- are per DAY (depot kinetics run on days-to-weeks, unlike the per-minute oral
-- model); `d` folds F/Vd into one amplitude in the analyte's canonical output unit
-- per mg (pg/mL for estradiol, ng/dL for testosterone). Keyed by `ester_id`;
-- `substance_id`/`parent_uid` tie the ester to its base substance for the coverage
-- gate and for matching a logged IM/SC dose to its ester. Read by
-- SubstanceStore.esterPK(forEsterID:) / estersForAnalyte(_:).
--
-- `modelable` = 1 when the row carries a validated curve (d/k1/k2/k3 present); 0 for
-- a catalog-only ester that real guides list and people inject but no retrievable
-- human concentration-time data can parameterize (e.g. undecylate). A non-modelable
-- ester is still loggable, titled, and searchable — the tool just declines to draw
-- it a curve rather than pretending to know one. So d/k1/k2/k3 are nullable.
CREATE TABLE ester_pk (
    ester_id     TEXT PRIMARY KEY,
    analyte      TEXT NOT NULL,
    parent       TEXT NOT NULL,
    substance_id INTEGER REFERENCES substances(id),
    parent_uid   TEXT,
    ester_label  TEXT NOT NULL,
    modelable    INTEGER NOT NULL DEFAULT 1,
    d            REAL,
    k1           REAL,
    k2           REAL,
    k3           REAL,
    confidence   TEXT NOT NULL,
    provenance   TEXT NOT NULL,
    routes       TEXT NOT NULL,
    -- Optional safety caution surfaced when the ester is logged (e.g. the Aveed
    -- boxed POME/anaphylaxis warning for testosterone undecanoate). NULL for most.
    caution      TEXT
);

-- Marketed products the box scanner identifies by barcode: a brand + strength +
-- form under a substance the catalog knows, one row per distinct product. Every
-- repackager's listing of the same brand/strength/form shares it, which keeps
-- the table a fraction of the registry's size. `psid` is the substance's base-form PSID (composed from
-- substance_uid; NULL when the row has no uid). `source` and `country` name the
-- registry ('openfda-ndc'/'US', 'bdpm'/'FR'). Strength/form/route are the
-- registry's own strings, shown as read; nothing here drives pharmacology,
-- dose ladders, or identity.
CREATE TABLE coded_products (
    id            INTEGER PRIMARY KEY,
    substance_id  INTEGER NOT NULL REFERENCES substances(id),
    psid          TEXT,
    brand         TEXT,
    strength      TEXT,
    form          TEXT,
    route         TEXT,
    country       TEXT NOT NULL,
    source        TEXT NOT NULL
);
CREATE INDEX idx_coded_products_substance ON coded_products(substance_id);

-- The barcodes those products print, keyed by the 14-digit GTIN as an integer:
-- a US package NDC as 003 + NDC-10 + check, a retail UPC-A or a French CIP13
-- (EAN-13) left-padded — so every symbology the camera reads normalizes to one
-- key (see pipeline/product_codes.py). `code_kind` says which: 'ndc' | 'upc' |
-- 'cip13'. `pack_count`/`pack_unit` are the registry's package contents
-- (30 'tablet', 118 'mL'); NULL when the description names only a container.
-- `code` is the rowid alias, so the table needs no extra index.
CREATE TABLE product_codes (
    code        INTEGER PRIMARY KEY,
    code_kind   TEXT NOT NULL,
    product_id  INTEGER NOT NULL REFERENCES coded_products(id),
    pack_count  REAL,
    pack_unit   TEXT
);

CREATE TABLE categories (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    category     TEXT NOT NULL,
    confidence   TEXT,
    PRIMARY KEY (substance_id, source_id)
);
CREATE INDEX idx_categories_category ON categories(category);

-- Additional browse homes for a substance, beyond its single resolved primary
-- category. Lets an intentionally cross-class compound surface under more than
-- one family (e.g. Tianeptine under both Antidepressant and Opioid). Curated-
-- only, written from a file's `extraCategories`. The PRIMARY category (card
-- color/icon, default home) stays the resolved `categories` winner; these are
-- purely additive browse membership. Auto-reassigned on merge via substance_id.
CREATE TABLE browse_extra_categories (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    category     TEXT NOT NULL,
    PRIMARY KEY (substance_id, category)
);
CREATE INDEX idx_browse_extra_category ON browse_extra_categories(category);

CREATE TABLE tags (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    tag          TEXT NOT NULL,
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    confidence   TEXT,
    -- 0 = shown as a chip on the detail card (default).
    -- 1 = stored for engine consumption but hidden from UI display.
    hidden       INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (substance_id, tag, source_id)
);
CREATE INDEX idx_tags_tag       ON tags(tag);
CREATE INDEX idx_tags_substance ON tags(substance_id);

CREATE TABLE dose_ranges (
    id            INTEGER PRIMARY KEY,
    substance_id  INTEGER NOT NULL REFERENCES substances(id),
    route         TEXT NOT NULL,
    source_id     INTEGER NOT NULL REFERENCES sources(id),
    unit          TEXT NOT NULL,
    threshold     REAL,
    light_lower   REAL,
    light_upper   REAL,
    common_lower  REAL,
    common_upper  REAL,
    strong_lower  REAL,
    strong_upper  REAL,
    heavy         REAL,
    notes         TEXT,
    salt_form     TEXT,
    -- Curated default-salt ordering for multi-salt families (0 = the default the
    -- app should pre-select; 1, 2, … = the rest). NULL for single-form / non-salt
    -- rows. The app's route resolution orders salts by this, then by label.
    salt_rank     INTEGER,
    -- Mass fraction of the elemental metal in this salt (e.g. Magnesium Citrate
    -- ≈ 0.16 means 1000 mg of the citrate salt ≈ 160 mg elemental Mg). NULL for
    -- everything that isn't an elemental-mineral salt row. Lets the app surface
    -- "= ⟨elemental⟩ mg elemental Mg" alongside the salt dose.
    elemental_fraction REAL,
    -- Stereoisomer facet. NULL = racemate/unspecified; else the stored
    -- CIP/rotation code that drives dedup + the PSID `<stereo>` field: D, L, R, S.
    -- A folded enantiomer's dose ladder rides under the parent tagged here, so
    -- Focalin (isomer='D') coexists with racemic Methylphenidate (isomer NULL).
    isomer        TEXT,
    -- The recognized name shown when *titling* this isomer form ("Dexmethylphenidate",
    -- "Esketamine", "Armodafinil") — distinct from the bare code above, which is not
    -- presentable. NULL for racemate/unspecified rows. Sourced from isomer-families.json.
    isomer_display_name TEXT,
    -- Which dosing regime this ladder describes: 'therapeutic' (a label/clinical
    -- dose), 'recreational', or 'unknown'. Several substances have BOTH and they
    -- are wildly different quantities — quetiapine's clinical range is 150-750 mg
    -- while its recreational one is 50-150 — so without this the two look like
    -- sources contradicting each other, and the audit flags honest data as an
    -- outlier. Comparison (cross-source, cross-route) is only meaningful WITHIN
    -- one context.
    --
    -- It also drives a shipping rule: therapeutic ladders are not shown for
    -- prescription medications, because a dose range next to a user's logged dose
    -- reads as medical advice. See `suppress_therapeutic_doses`.
    dose_context  TEXT NOT NULL DEFAULT 'unknown'
                  CHECK (dose_context IN ('therapeutic','recreational','unknown')),
    citation_id   INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_dose_substance_route ON dose_ranges(substance_id, route);
-- One row per form a source states. An expression index, because a UNIQUE
-- constraint over the nullable salt_form/isomer treats every NULL as distinct and
-- so admits any number of rows for the base form.
CREATE UNIQUE INDEX uq_dose_ranges_form ON dose_ranges(substance_id, route, source_id, ifnull(salt_form, ''), ifnull(isomer, ''));

CREATE TABLE durations (
    id            INTEGER PRIMARY KEY,
    substance_id  INTEGER NOT NULL REFERENCES substances(id),
    route         TEXT NOT NULL,
    source_id     INTEGER NOT NULL REFERENCES sources(id),
    phase         TEXT NOT NULL,
    min_minutes   REAL NOT NULL,
    max_minutes   REAL NOT NULL,
    salt_form     TEXT,
    -- Stereoisomer facet; see dose_ranges.isomer. Lets a resolved
    -- enantiomer carry its own distinct duration profile (e.g. armodafinil).
    isomer        TEXT,
    citation_id   INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_durations_substance_route ON durations(substance_id, route);
-- Source reference timelines are not sequential phase lengths. Retain them
-- separately so the activity model cannot fill unknown onsets or turn neutral
-- after-effects into afterglow. The key identifies a position in one snapshot;
-- duplicate routes remain distinct, including after substance deduplication.
CREATE TABLE drug_community_timelines (
    record_key         TEXT PRIMARY KEY,
    substance_id       INTEGER NOT NULL REFERENCES substances(id),
    source_id          INTEGER NOT NULL REFERENCES sources(id),
    source_name        TEXT NOT NULL,
    route              TEXT,
    kind               TEXT NOT NULL,
    entry_index        INTEGER NOT NULL,
    entry_json         TEXT NOT NULL,
    duration_text_json TEXT NOT NULL,
    citations_json     TEXT NOT NULL,
    profile_sha256     TEXT NOT NULL,
    snapshot_sha256    TEXT NOT NULL,
    release_id         TEXT,
    modeling_exclusion TEXT NOT NULL
);
CREATE INDEX idx_dc_timelines_substance ON drug_community_timelines(substance_id);

-- Published dose references retain original bands and evidence independently of
-- the numeric dose_ranges ladders. No reference amount is a calculator input.
CREATE TABLE drug_community_dose_references (
    record_key      TEXT PRIMARY KEY,
    substance_id    INTEGER NOT NULL REFERENCES substances(id),
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    source_name     TEXT NOT NULL,
    model_json      TEXT NOT NULL,
    profile_sha256  TEXT NOT NULL,
    snapshot_sha256 TEXT NOT NULL,
    release_id      TEXT
);
CREATE INDEX idx_dc_dose_references_substance ON drug_community_dose_references(substance_id);

-- Bundled Nervewing field reports (verbatim articles + per-substance summaries)
-- and isolated n=1 anecdotal dose/duration fallbacks. Anecdotal estimates never
-- enter `dose_ranges`, `durations`, or PK/calculator inputs.
CREATE TABLE nervewing_articles (
    id             INTEGER PRIMARY KEY,
    source_id      INTEGER NOT NULL REFERENCES sources(id),
    slug           TEXT NOT NULL UNIQUE,
    url            TEXT NOT NULL UNIQUE,
    title          TEXT NOT NULL,
    published_date TEXT NOT NULL,
    post_kind      TEXT NOT NULL,
    word_count     INTEGER NOT NULL,
    body_sha256    TEXT NOT NULL,
    body_markdown  TEXT NOT NULL
);

CREATE TABLE nervewing_substance_reports (
    id                        INTEGER PRIMARY KEY,
    substance_id              INTEGER NOT NULL REFERENCES substances(id),
    article_id                INTEGER NOT NULL REFERENCES nervewing_articles(id),
    source_id                 INTEGER NOT NULL REFERENCES sources(id),
    display_order             INTEGER NOT NULL,
    report_index              INTEGER NOT NULL,
    is_series_excerpt         INTEGER NOT NULL DEFAULT 0,
    one_liner                 TEXT NOT NULL,
    card_summary              TEXT NOT NULL,
    dose_tags_json            TEXT NOT NULL,
    has_high_tolerance        INTEGER NOT NULL DEFAULT 0,
    is_combination_confounded INTEGER NOT NULL DEFAULT 0,
    chemistry_notes           TEXT,
    caveats_json              TEXT NOT NULL,
    UNIQUE (substance_id, article_id)
);
CREATE INDEX idx_nervewing_reports_substance ON nervewing_substance_reports(substance_id, display_order);

CREATE TABLE nervewing_substance_estimates (
    substance_id           INTEGER PRIMARY KEY REFERENCES substances(id),
    source_id              INTEGER NOT NULL REFERENCES sources(id),
    overview_action        TEXT NOT NULL,
    lead_article_id        INTEGER REFERENCES nervewing_articles(id),
    rolled_up_one_liner    TEXT,
    fallback_dose_json     TEXT,
    fallback_duration_json TEXT
);

-- One row per form a source states. An expression index, because a UNIQUE
-- constraint over the nullable salt_form/isomer treats every NULL as distinct and
-- so admits any number of rows for the base form.
CREATE UNIQUE INDEX uq_durations_form ON durations(substance_id, route, source_id, phase, ifnull(salt_form, ''), ifnull(isomer, ''));

-- Release / duration-of-action window for long-acting formulations (depot
-- injections, esters, weekly peptides). Distinct from `durations` (the acute
-- dose-effect curve): days-to-weeks, shown in the drug card, never drawn as an
-- acute timeline curve. Stored normalized to minutes like `durations`.
CREATE TABLE durations_of_action (
    id            INTEGER PRIMARY KEY,
    substance_id  INTEGER NOT NULL REFERENCES substances(id),
    route         TEXT NOT NULL,
    source_id     INTEGER NOT NULL REFERENCES sources(id),
    min_minutes   REAL NOT NULL,
    max_minutes   REAL NOT NULL,
    salt_form     TEXT,
    -- Stereoisomer facet; see dose_ranges.isomer.
    isomer        TEXT,
    citation_id   INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_doa_substance_route ON durations_of_action(substance_id, route);
-- One row per form a source states. An expression index, because a UNIQUE
-- constraint over the nullable salt_form/isomer treats every NULL as distinct and
-- so admits any number of rows for the base form.
CREATE UNIQUE INDEX uq_durations_of_action_form ON durations_of_action(substance_id, route, source_id, ifnull(salt_form, ''), ifnull(isomer, ''));

CREATE TABLE half_lives (
    substance_id      INTEGER NOT NULL REFERENCES substances(id),
    source_id         INTEGER NOT NULL REFERENCES sources(id),
    -- The one number every engine runs on. When the source states a range it is
    -- the geometric mean of that range (see `half_life_min_minutes`), so a
    -- reader that knows nothing of ranges still gets the right magnitude.
    half_life_minutes REAL NOT NULL,
    -- The range the source states, when it states one rather than a point
    -- value: "4 to 26 hours" is stored as its own two ends and shown that way.
    -- A point value leaves both NULL. Never pick one number out of a range: it
    -- claims a precision no source has. `half_life_minutes` carries
    -- sqrt(min*max), the midpoint on the log scale elimination runs on.
    half_life_min_minutes REAL,
    half_life_max_minutes REAL,
    notes             TEXT,
    citation_id       INTEGER REFERENCES citations(id),
    PRIMARY KEY (substance_id, source_id),
    CHECK ((half_life_min_minutes IS NULL) = (half_life_max_minutes IS NULL)),
    CHECK (half_life_min_minutes IS NULL OR half_life_min_minutes < half_life_max_minutes)
);

-- Text-bearing tables carry a BCP-47 `language` tag ('en' | 'zh-Hans' |
-- 'zh-Hant' | 'und') and a `machine_translated` flag so the app can resolve
-- text locale-first (a Chinese source wins when the app runs in Chinese) and
-- mark machine-translated prose. The columns default to ('en', 0). `language` is part of mechanisms_summary's PK
-- so one source can hold both a zh original and an en translation.
CREATE TABLE mechanisms_summary (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    summary      TEXT NOT NULL,
    description  TEXT,
    language     TEXT NOT NULL DEFAULT 'en',
    machine_translated INTEGER NOT NULL DEFAULT 0,
    citation_id  INTEGER REFERENCES citations(id),
    PRIMARY KEY (substance_id, source_id, language)
);

-- Controlled effect vocabulary: ONE canonical effect with one translated label
-- set, instead of translating "Anxiety" once per substance. Raw effects.text
-- points at it via effects.vocab_id. Kept as data in the DB, so adding an
-- effect needs no app change. The canonical set comes from PsychonautWiki's SEI
-- (English labels + the PW effect→category map); FreeODwiki 药效 supplies
-- zh-Hans; zh-Hant derives from zh-Hans. Seeded by seed_effect_vocab().
CREATE TABLE effect_vocab (
    vocab_id  TEXT PRIMARY KEY,   -- stable slug, e.g. 'anxiety', 'visual_geometry'
    category  TEXT                 -- PsychonautWiki/SEI grouping (joins the PW category map)
);

-- Per-language label for a vocab_id. Row-per-language (mirroring descriptions /
-- effects / mechanisms_summary) so each language carries its own
-- machine_translated flag — zh-Hans from native 药效 is curated (0), zh-Hant
-- OpenCC-converted from zh-Hans is machine (1). The app resolves the label for
-- the current contentLanguage (exact → broader zh → en → und).
CREATE TABLE effect_vocab_labels (
    vocab_id           TEXT NOT NULL REFERENCES effect_vocab(vocab_id),
    language           TEXT NOT NULL,   -- 'en' | 'zh-Hans' | 'zh-Hant' | 'und'
    label              TEXT NOT NULL,
    machine_translated INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (vocab_id, language)
);

CREATE TABLE effects (
    id              INTEGER PRIMARY KEY,
    substance_id    INTEGER NOT NULL REFERENCES substances(id),
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    text            TEXT NOT NULL,
    kind            TEXT,
    effect_category TEXT,
    language        TEXT NOT NULL DEFAULT 'en',
    machine_translated INTEGER NOT NULL DEFAULT 0,
    -- Controlled-vocabulary reference: the effect_vocab slug this raw `text`
    -- normalizes to (effect_vocab.vocab_id_for). The app renders the localized
    -- vocab label for the current UI language for every substance, even
    -- English-only-source ones. NULL when nothing matches; `text` then stays the
    -- raw fallback (no-silent-caps).
    vocab_id        TEXT REFERENCES effect_vocab(vocab_id),
    citation_id     INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_effects_substance ON effects(substance_id);
CREATE INDEX idx_effects_vocab     ON effects(vocab_id) WHERE vocab_id IS NOT NULL;

CREATE TABLE subjective_effects (
    id           INTEGER PRIMARY KEY,
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    name         TEXT NOT NULL,
    description  TEXT,
    language     TEXT NOT NULL DEFAULT 'en',
    machine_translated INTEGER NOT NULL DEFAULT 0,
    -- Controlled-vocabulary reference, same role as `effects.vocab_id`: the app
    -- renders the vocab label for the CURRENT ui language and falls back to the
    -- raw `name`. Rows are stored per language, so without this a substance
    -- whose only source is Chinese has nothing to show an English reader. NULL = the name
    -- resolved to no canonical effect; it then renders only in its own language.
    vocab_id     TEXT REFERENCES effect_vocab(vocab_id),
    citation_id  INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_subjective_substance ON subjective_effects(substance_id);
CREATE INDEX idx_subjective_vocab     ON subjective_effects(vocab_id) WHERE vocab_id IS NOT NULL;

-- SubFxOnEx subjective-effects ontology (drug.community, LGPL-2.1): the
-- descriptor vocabulary on session notes. Substance-independent, so it has no
-- substance_id. `kind` is 'rollup' (a top-level group, one per domain,
-- parent_id NULL) or 'atomic' (a concept under one rollup). `position`
-- is the release's display order. Ids are the release's own UUIDs — a note
-- stores them, so they must survive every rebuild unchanged.
CREATE TABLE subjective_effect_concepts (
    id          TEXT PRIMARY KEY,
    name        TEXT NOT NULL,
    slug        TEXT NOT NULL UNIQUE,
    domain      TEXT NOT NULL,
    kind        TEXT NOT NULL CHECK (kind IN ('rollup', 'atomic')),
    parent_id   TEXT REFERENCES subjective_effect_concepts(id),
    position    INTEGER NOT NULL,
    definition  TEXT
);
CREATE INDEX idx_sec_parent ON subjective_effect_concepts(parent_id);
CREATE INDEX idx_sec_kind ON subjective_effect_concepts(kind, position);

-- Alias labels for the chip search ("absorbed in the present" → attentional
-- absorption). `normalized_label` follows the release's own normalization
-- (lowercase, NFKD, ASCII dashes, collapsed whitespace) so a lowercased query
-- can prefix-match it directly.
CREATE TABLE subjective_effect_concept_aliases (
    id               INTEGER PRIMARY KEY,
    label            TEXT NOT NULL,
    normalized_label TEXT NOT NULL,
    effect_id        TEXT NOT NULL REFERENCES subjective_effect_concepts(id),
    UNIQUE(normalized_label, effect_id)
);
CREATE INDEX idx_seca_effect ON subjective_effect_concept_aliases(effect_id);
CREATE INDEX idx_seca_label ON subjective_effect_concept_aliases(normalized_label);

-- drug.community intensity spectrum: one row per dose band (dc's 6 fixed levels
-- mapped onto Piru's dose-band vocabulary). Powers the circular dose-intensity
-- dial. `top_effects_json` = [{name, freq}] most-reported at that band;
-- `warnings_json` = generic safety lines for the high bands (dc's specific prose
-- claims are deliberately NOT ingested — see drug_community_effects.py).
CREATE TABLE spectrum_levels (
    id           INTEGER PRIMARY KEY,
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    band_index   INTEGER NOT NULL,              -- 0 (Threshold) .. 5 (Overdose)
    band_name    TEXT NOT NULL,
    description  TEXT,
    top_effects_json TEXT,
    warnings_json    TEXT,
    UNIQUE(substance_id, band_index)
);
CREATE INDEX idx_spectrum_substance ON spectrum_levels(substance_id);

-- drug.community reported effects: one enriched row per effect, merging the
-- spectrum's report frequency + dose-emergence band with the erowid-tagged
-- domain and a representative quote. Drives the grouped, frequency-barred
-- "Effects" list on the Effects & Intensity screen (distinct from the vetted,
-- PW-whitelisted `effects` table above — this is community-reported data).
-- First-hand reports come from FreeODWiki at the section level, never dc's erowid
-- quotes (which we don't translate/surface). `name` is the raw drug.community
-- string; `vocab_id` points at a canonical PsychonautWiki effect (effect_vocab)
-- when a curated alias matches, so the app can render the short, localized
-- effect_vocab_labels term instead — NULL keeps the raw `name` (no-silent-caps).
CREATE TABLE reported_effects (
    id           INTEGER PRIMARY KEY,
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    name         TEXT NOT NULL,
    domain       TEXT NOT NULL,                 -- Emotional/Cognitive/Sensory/Physical/Social
    report_count INTEGER NOT NULL DEFAULT 0,
    emerges_band INTEGER,                        -- 0..5, or NULL if unknown
    vocab_id     TEXT REFERENCES effect_vocab(vocab_id),
    UNIQUE(substance_id, name)
);
CREATE INDEX idx_reported_effects_substance ON reported_effects(substance_id);

-- Long-form substance overview prose ("what it is / history / risk profile"),
-- distinct from mechanisms_summary (pharmacology). The app shows it in an
-- "Overview" section, locale-first.
CREATE TABLE descriptions (
    id           INTEGER PRIMARY KEY,
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    text         TEXT NOT NULL,
    language     TEXT NOT NULL DEFAULT 'en',
    machine_translated INTEGER NOT NULL DEFAULT 0,
    citation_id  INTEGER REFERENCES citations(id),
    UNIQUE (substance_id, source_id, language)
);
CREATE INDEX idx_descriptions_substance ON descriptions(substance_id);

CREATE TABLE tolerance (
    substance_id    INTEGER NOT NULL REFERENCES substances(id),
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    half_life_days  REAL,
    full_reset_days REAL,
    build_rate      TEXT,
    notes           TEXT,
    citation_id     INTEGER REFERENCES citations(id),
    PRIMARY KEY (substance_id, source_id)
);

CREATE TABLE bindings (
    id                     INTEGER PRIMARY KEY,
    substance_id           INTEGER NOT NULL REFERENCES substances(id),
    target                 TEXT NOT NULL,
    -- The receptor `target` names, with every spelling and assay qualifier
    -- folded away (pipeline/target_names.py, normalize_target().base):
    -- 'α2δ-1 (recombinant human)', 'α2δ-1' and 'alpha2delta-1 (CACNA2D1)' all
    -- read 'alpha-2-delta-1'. Rows sharing it are measurements of one receptor;
    -- the tolerance engine keeps one per dose.
    target_base            TEXT NOT NULL,
    action                 TEXT NOT NULL,
    ki_nm                  REAL,
    ki_ci_lower_nm         REAL,
    ki_ci_upper_nm         REAL,
    kd_nm                  REAL,
    ec50_nm                REAL,
    ic50_nm                REAL,
    emax_pct               REAL,
    intrinsic_activity_pct REAL,
    -- Curated ordinal affinity tier (1 = weak, 2 = significant, 3 = primary)
    -- for hand-curated bindings that carry no numeric Ki. The app's displayed
    -- tier is COALESCE(affinity_tier, tier-derived-from-ki_nm) so curated rows
    -- keep their intended emphasis without faking a numeric Ki. NULL for
    -- measured rows (those rank by ki_nm).
    affinity_tier          INTEGER,
    -- Black-Leff operational efficacy (tau) expressed as a ratio to the reference
    -- agonist's tau measured in the SAME experiment. This is intrinsic efficacy
    -- and is the system-independent measure; emax_pct/intrinsic_activity_pct are
    -- intrinsic *activity*, which receptor reserve inflates. The two disagree
    -- hard: morphine is 94% of DAMGO by Emax but 0.18 by tau, so an Emax-only
    -- read renders every clinical opioid a full agonist. NULL unless the source
    -- fitted the operational model.
    relative_tau           REAL,
    -- Opaque tag for the experiment a row came from. Rows may only be ranked
    -- against other rows sharing this value: efficacy and affinity numbers are
    -- comparable within one assay system and not across them. NULL means the row
    -- was never established as part of a uniform panel — which is not the same as
    -- "comparable to everything".
    comparable_set         TEXT,
    reference_agonist      TEXT,
    species                TEXT,
    tissue_or_cell         TEXT,
    assay_system           TEXT,
    radioligand            TEXT,
    assay_notes            TEXT,
    source_id              INTEGER NOT NULL REFERENCES sources(id),
    citation_id            INTEGER REFERENCES citations(id),
    is_review              INTEGER DEFAULT 0,
    -- Citation-verification grade for this specific value (HIGH|MEDIUM|LOW),
    -- from the pharmacology evidence pass. NULL for un-graded rows; the app maps
    -- NULL → ordinal/unverified. Drives the in-UI ConfidenceTier badge.
    confidence             TEXT,
    notes                  TEXT
);
CREATE INDEX idx_bindings_target           ON bindings(target);
CREATE INDEX idx_bindings_target_ki        ON bindings(target, ki_nm);
CREATE INDEX idx_bindings_substance_target ON bindings(substance_id, target);
CREATE INDEX idx_bindings_substance        ON bindings(substance_id);

CREATE TABLE functional_assays (
    id                INTEGER PRIMARY KEY,
    substance_id      INTEGER NOT NULL REFERENCES substances(id),
    target            TEXT NOT NULL,
    readout           TEXT NOT NULL,
    ec50_nm           REAL,
    ic50_nm           REAL,
    emax_pct          REAL,
    reference_agonist TEXT,
    species           TEXT,
    cell_system       TEXT,
    assay_system      TEXT,
    source_id         INTEGER NOT NULL REFERENCES sources(id),
    citation_id       INTEGER REFERENCES citations(id),
    notes             TEXT
);
CREATE INDEX idx_functional_target    ON functional_assays(target);
CREATE INDEX idx_functional_substance ON functional_assays(substance_id);

CREATE TABLE biased_agonism (
    id                       INTEGER PRIMARY KEY,
    substance_id             INTEGER NOT NULL REFERENCES substances(id),
    target                   TEXT NOT NULL,
    pathways_compared        TEXT NOT NULL,
    bias_factor_log          REAL,
    bias_reference_compound  TEXT,
    interpretation           TEXT,
    source_id                INTEGER NOT NULL REFERENCES sources(id),
    citation_id              INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_biased_target    ON biased_agonism(target);
CREATE INDEX idx_biased_substance ON biased_agonism(substance_id);

CREATE TABLE receptor_oligomers (
    id                      INTEGER PRIMARY KEY,
    substance_id            INTEGER NOT NULL REFERENCES substances(id),
    complex_description     TEXT NOT NULL,
    evidence_type           TEXT,
    functional_consequence  TEXT,
    source_id               INTEGER NOT NULL REFERENCES sources(id),
    citation_id             INTEGER REFERENCES citations(id)
);

CREATE TABLE downstream_signalling (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    summary      TEXT NOT NULL,
    citation_id  INTEGER REFERENCES citations(id),
    PRIMARY KEY (substance_id, source_id)
);

CREATE TABLE neuroimaging (
    id            INTEGER PRIMARY KEY,
    substance_id  INTEGER NOT NULL REFERENCES substances(id),
    modality      TEXT NOT NULL,
    finding       TEXT NOT NULL,
    source_id     INTEGER NOT NULL REFERENCES sources(id),
    citation_id   INTEGER REFERENCES citations(id)
);

CREATE TABLE pk_routes (
    id                          INTEGER PRIMARY KEY,
    substance_id                INTEGER NOT NULL REFERENCES substances(id),
    route                       TEXT NOT NULL,
    source_id                   INTEGER NOT NULL REFERENCES sources(id),
    bioavailability_pct         REAL,
    cmax_ng_per_ml              REAL,
    tmax_min                    REAL,
    auc_0_inf_ng_h_per_ml       REAL,
    half_life_min               REAL,
    vd_l_per_kg                 REAL,
    clearance_ml_per_min_per_kg REAL,
    protein_binding_pct         REAL,
    dose_in_study_mg            REAL,
    subject_n                   INTEGER,
    demographics                TEXT,
    -- Study species (human|rat|mouse|pig|dog|monkey|…), NULL when unstated. Kept
    -- distinct from the free-text `demographics` so the resolver's interspecies
    -- allometric scaling (SubstanceStore.scaledToHuman) can floor a non-human
    -- row's confidence and pass its species-invariant Vd/kg through unchanged.
    -- Part of the dedup key so a scaled/borrowed animal row is never collapsed
    -- against an otherwise-identical human row.
    species                     TEXT,
    citation_id                 INTEGER REFERENCES citations(id),
    -- Citation-verification grade for this route's values (HIGH|MEDIUM|LOW),
    -- from the pharmacology evidence pass. NULL for un-graded rows. Drives the
    -- in-UI ConfidenceTier badge and lets the app prefer a graded Vd.
    confidence                  TEXT,
    notes                       TEXT
);
CREATE INDEX idx_pk_substance_route ON pk_routes(substance_id, route);

CREATE TABLE concentration_effects (
    id                  INTEGER PRIMARY KEY,
    substance_id        INTEGER NOT NULL REFERENCES substances(id),
    source_id           INTEGER NOT NULL REFERENCES sources(id),
    effect              TEXT NOT NULL,
    -- Machine-readable role of the row, or NULL for a descriptive row.
    -- 'therapeutic_range' is the TDM reference range, whose lower
    -- bound is the concentration at which the drug's effect is present. The
    -- tolerance engine reads it as the occupancy half-max for classes whose
    -- binding Ki sits far below the concentrations that act (gabapentinoids).
    kind                TEXT,
    concentration_unit  TEXT NOT NULL,
    threshold           REAL,
    peak_effect         REAL,
    citation_id         INTEGER REFERENCES citations(id)
);

CREATE TABLE metabolism (
    id                               INTEGER PRIMARY KEY,
    substance_id                     INTEGER NOT NULL REFERENCES substances(id),
    source_id                        INTEGER NOT NULL REFERENCES sources(id),
    enzyme                           TEXT NOT NULL,
    -- The ENZYME's share of the parent's clearance. NOT how much metabolite
    -- appears; that is formation_fraction_pct below.
    fraction_of_clearance_pct        REAL,
    metabolite_name                  TEXT,
    -- The metabolite AS A SUBSTANCE, when we already carry it as one. Most of
    -- the metabolites that matter are drugs in their own right — O-desmethyl-
    -- tramadol (O-DSMT), oxymorphone, morphine, paliperidone, desvenlafaxine,
    -- psilocin, norketamine, nortriptyline, MDA — each with its own sourced
    -- half-life, dose ranges, durations and binding profile.
    --
    -- Linking beats copying. The metabolite's own record is the single source of
    -- truth, it is far richer than anything the columns below can hold, and it
    -- lets the app offer the metabolite as a destination ("made from tramadol"
    -- ↔ "produces O-DSMT") instead of a dead string. It also defuses the
    -- potency-ratio problem: two substances with their own absolute data need no
    -- ratio between them. The scalar columns stay for metabolites we do NOT
    -- carry (norfluoxetine, cotinine, dextrorphan), where a number is all we have.
    metabolite_substance_id          INTEGER REFERENCES substances(id),
    metabolite_active                INTEGER,
    metabolite_potency_vs_parent_pct REAL,
    -- What metabolite_potency_vs_parent_pct MEANS: 'clinical' | 'receptor_affinity'
    -- | 'in_vitro' | 'unknown'. Required whenever a potency is present, because
    -- sources mix bases: "~200x higher MOR affinity" for tramadol -> M1 is 20000%
    -- as an affinity ratio, not a clinical potency. Any model multiplying by
    -- this column must branch on the
    -- basis (or refuse anything that is not 'clinical').
    metabolite_potency_basis         TEXT,
    -- WHICH TARGET the potency ratio was measured at ('MOR', 'NET', 'SERT',
    -- 'GABA-A', ...). A basis alone is not enough to make the number
    -- comparable: tramadol -> M1 is 20000% at MOR while quetiapine ->
    -- norquetiapine is 10000% at NET, and those are unrelated claims about
    -- unrelated receptors. NULL = the source did not scope it.
    metabolite_potency_target        TEXT,
    -- Whether the metabolite is pharmacologically the SAME drug at a different
    -- strength ('scaled'), or a qualitatively different one ('divergent'), or
    -- unestablished ('unknown').
    --
    -- This is the gate on any effect arithmetic, and it outranks the potency
    -- number. A ratio only means something for 'scaled' metabolites: nordazepam
    -- is diazepam-but-longer, so "100% of parent" converts cleanly. M1 is NOT
    -- strong tramadol — tramadol is an SNRI plus a weak opioid, M1 is a strong
    -- opioid with little monoaminergic action, so no scalar maps one onto the
    -- other. That is *why* no clinical ratio for M1 exists to be found, and why
    -- CYP2D6 status shifts the BALANCE of tramadol's two mechanisms rather than
    -- scaling its total effect. Same shape: trazodone -> mCPP,
    -- quetiapine -> norquetiapine, buprenorphine -> norbuprenorphine.
    --
    -- Only ('scaled' AND basis='clinical') may be folded into a parent's curve.
    -- A 'divergent' metabolite gets disclosed as its own agent, never summed.
    metabolite_mechanism_vs_parent   TEXT,
    -- The metabolite's OWN elimination half-life (minutes). The field that makes
    -- a two-compartment parent -> metabolite model possible at all; without it
    -- a long-lived active metabolite can only be disclosed, not simulated.
    metabolite_half_life_min         REAL,
    metabolite_half_life_low_min     REAL,
    metabolite_half_life_high_min    REAL,
    -- Percent of an administered PARENT dose that becomes this metabolite.
    -- Distinct from fraction_of_clearance_pct (see above).
    formation_fraction_pct           REAL,
    metabolite_tmax_min              REAL,
    route                            TEXT,
    -- Set when this metabolite forms ONLY alongside a second drug, naming the
    -- `combination_metabolites` row that says which. Such a species must never
    -- read as an unconditional "Also Active" metabolite of the parent: the body
    -- makes cocaethylene while ethanol is present, not whenever cocaine is. The
    -- column is derived after both tables are built, so a row can only be marked
    -- conditional by a combination that was actually declared.
    conditional_combination_id       TEXT REFERENCES combination_metabolites(combination_id),
    citation_id                      INTEGER REFERENCES citations(id),
    notes                            TEXT
);
CREATE INDEX idx_metabolism_enzyme    ON metabolism(enzyme);
CREATE INDEX idx_metabolism_substance ON metabolism(substance_id);

CREATE TABLE drug_interactions_pk (
    id              INTEGER PRIMARY KEY,
    substance_id    INTEGER NOT NULL REFERENCES substances(id),
    with_substance  TEXT NOT NULL,
    mechanism       TEXT,
    ki_um           REAL,
    clinical_effect TEXT,
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    citation_id     INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_ddi_substance ON drug_interactions_pk(substance_id);

CREATE TABLE pharmacogenetics (
    id                INTEGER PRIMARY KEY,
    substance_id      INTEGER NOT NULL REFERENCES substances(id),
    gene              TEXT NOT NULL,
    phenotype_effects TEXT NOT NULL,
    source_id         INTEGER NOT NULL REFERENCES sources(id),
    citation_id       INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_pgx_gene ON pharmacogenetics(gene);

CREATE TABLE off_targets (
    id                    INTEGER PRIMARY KEY,
    substance_id          INTEGER NOT NULL REFERENCES substances(id),
    target                TEXT NOT NULL,
    ki_or_ic50_nm         REAL,
    concern_level         TEXT,
    clinical_consequence  TEXT,
    source_id             INTEGER NOT NULL REFERENCES sources(id),
    citation_id           INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_offtargets_target ON off_targets(target);

-- A pharmacological class the deep-pharma research pass wrote up: what its
-- members share mechanistically, kinetically and in their safety profile, plus
-- the SAR that distinguishes them.
--
-- `display_name` is the short title and `subtitle` the qualifying enumeration
-- the authored name carried in parentheses ("Serotonergic phenethylamine
-- psychedelics" / "2C-x, DOx, mescaline analogues, NBOMe / NBOH / NBF / NBMD").
-- Split at build so a card has a title that fits one line.
--
-- Contexts whose authored name is a note to the next curator rather than a
-- class ("Data integrity issues in source list", anything ending "miscategorized
-- in this group") never reach this table — see data/curated/class-contexts.json.
CREATE TABLE class_contexts (
    id                INTEGER PRIMARY KEY,
    slug              TEXT NOT NULL UNIQUE,
    display_name      TEXT NOT NULL,
    -- The qualifying enumeration the authored name carried in parentheses
    -- ("2C-x, DOx, mescaline analogues, NBOMe / NBOH / NBF / NBMD"), split off
    -- at build so a card has a title that fits one line.
    subtitle          TEXT,
    -- The Library category this class belongs under, so the browse taxonomy can
    -- group its classes. Derived from the members' own dominant category by
    -- `prune_class_memberships`, which already computes it to decide which
    -- memberships to keep — a class IS what most of its members are.
    category          TEXT,
    shared_mechanism  TEXT,
    shared_pk         TEXT,
    shared_safety     TEXT,
    sar_summary       TEXT,
    source_id         INTEGER REFERENCES sources(id)
);

CREATE TABLE substance_classes (
    substance_id      INTEGER NOT NULL REFERENCES substances(id),
    class_context_id  INTEGER NOT NULL REFERENCES class_contexts(id),
    PRIMARY KEY (substance_id, class_context_id)
);

CREATE TABLE class_citations (
    class_context_id INTEGER NOT NULL REFERENCES class_contexts(id),
    citation_id      INTEGER NOT NULL REFERENCES citations(id),
    PRIMARY KEY (class_context_id, citation_id)
);

-- A safety warning a class declares for every member, from
-- data/curated/class-warnings.json. It reaches the substances with no rows of
-- their own: most phenethylamine psychedelics carry no 5-HT2B measurement,
-- so a warning derived from bindings alone never shows on them.
--
-- `kind` is a closed vocabulary the app switches on ('valvulopathy-5ht2b').
-- `basis` is the evidence in English, for a curator; the app renders its own
-- localized sentence. Every row carries at least one citation.
CREATE TABLE class_warnings (
    id               INTEGER PRIMARY KEY,
    class_context_id INTEGER NOT NULL REFERENCES class_contexts(id),
    kind             TEXT NOT NULL,
    basis            TEXT NOT NULL,
    source_id        INTEGER REFERENCES sources(id),
    UNIQUE (class_context_id, kind)
);

CREATE TABLE class_warning_citations (
    class_warning_id INTEGER NOT NULL REFERENCES class_warnings(id),
    citation_id      INTEGER NOT NULL REFERENCES citations(id),
    PRIMARY KEY (class_warning_id, citation_id)
);

-- Members a declared warning does not reach: a misfiled member, or a subfamily
-- the cited evidence leaves out (mescaline is the exception among the
-- phenethylamines, so the scalines do not inherit the 5-HT2B warning).
CREATE TABLE class_warning_exclusions (
    class_warning_id INTEGER NOT NULL REFERENCES class_warnings(id),
    substance_id     INTEGER NOT NULL REFERENCES substances(id),
    reason           TEXT NOT NULL,
    PRIMARY KEY (class_warning_id, substance_id)
);

-- Class-pair interaction rules: which two DrugClass values interact and how
-- badly. Populated exclusively from data/curated/interaction-rules.json, which
-- carries evidence-adjudicated verdicts (e.g. MDMA + SSRI is blockade, not danger).
CREATE TABLE interaction_rules (
    id           INTEGER PRIMARY KEY,
    class_a      TEXT NOT NULL,
    class_b      TEXT NOT NULL,
    severity     TEXT NOT NULL,
    -- English. The app renders a LOCALIZED sentence keyed by the same class pair
    -- and falls back to this when it has none, so every pair's note is
    -- pinned against the Swift copy by InteractionDataGatingTests.
    note         TEXT NOT NULL,
    status       TEXT,
    source_id    INTEGER REFERENCES sources(id),
    citation_id  INTEGER REFERENCES citations(id),
    UNIQUE (class_a, class_b)
);

-- Substance name → interaction DrugClass, overriding what the substance's
-- category would give. A category is a browsing taxonomy; an interaction class
-- is a mechanism claim, and where they disagree the substance is either
-- mis-matched or invisible (Phenobarbital's `Depressant` routes to `other`,
-- which participates in no rule at all).
CREATE TABLE substance_interaction_classes (
    -- NULL when the catalog carries no substance under this name. Those rows are
    -- still live: a person can log a name the library does not have, and the
    -- safety-relevant ones (xylazine, the rarer barbiturates and beta-blockers)
    -- are exactly those. A linked row additionally applies to every alias of its
    -- substance, so a dose logged under a brand name resolves too.
    substance_id INTEGER REFERENCES substances(id),
    name         TEXT NOT NULL,   -- normalized spelling the override is written under
    drug_class   TEXT NOT NULL,
    -- Position within the substance's own class list; the first is its dominant
    -- class. Presentation only — the checker takes the worst rule across all of
    -- them.
    rank         INTEGER NOT NULL DEFAULT 0,
    note         TEXT,
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    PRIMARY KEY (name, drug_class)
);
CREATE INDEX idx_substance_interaction_classes_sid
    ON substance_interaction_classes(substance_id);

-- The interaction DrugClass a category falls back to when no name override
-- names the substance. A category absent here resolves to `other`, which
-- participates in no rule — that default is what an unmapped category MEANS and
-- so stays in code rather than being written as a row.
CREATE TABLE category_interaction_classes (
    category   TEXT PRIMARY KEY,   -- SubstanceCategory raw value ("Depressant")
    drug_class TEXT NOT NULL,
    note       TEXT
);

-- The Pharmacology card's CATEGORY FLOOR: the mechanism prose shown for a
-- substance no source has described, one row per (SubstanceCategory raw value,
-- language). Relocated from the MechanismOfActionDatabase.swift `categoryData`
-- literal. The floor is composed at RUNTIME, not fanned out to substances at
-- build time (unlike class-mechanisms), because the choice between a substance's
-- own prose and the floor is language-dependent and the shipped DB carries one
-- set of rows for every language — a Chinese reader seeing English-only DB prose
-- must fall to the localized floor, which only the running app can decide.
-- Carries es as well as en/zh (the floor already shipped in Spanish); no
-- citation, because a category generalization is not a reading of a paper.
CREATE TABLE category_mechanisms (
    category    TEXT NOT NULL,     -- SubstanceCategory raw value ("Stimulant")
    language    TEXT NOT NULL,     -- en | zh-Hans | zh-Hant | es
    summary     TEXT NOT NULL,
    description TEXT NOT NULL,
    PRIMARY KEY (category, language)
);

-- The molecular targets a category itself names (only orexinAntagonist's
-- OX1R/OX2R today). A floor binding is shown only where the substance has no
-- row of its own; it carries an ordinal `affinity_tier`, never a system, a
-- pathway or "Various" — each renders as a graded chip claiming a measured
-- affinity, so a non-target here would fake one.
CREATE TABLE category_mechanism_bindings (
    category      TEXT NOT NULL,   -- SubstanceCategory raw value
    target        TEXT NOT NULL,
    action        TEXT NOT NULL,
    affinity_tier INTEGER NOT NULL, -- 1 weak | 2 significant | 3 primary
    PRIMARY KEY (category, target, action)
);

-- The mechanistic effect engine's per-substance override layer, relocated from
-- the SubstanceModelDatabase.swift `overrides` literal. Tier-C model constants
-- (store-depletion crash, DAT koff, µ-opioid drive/efficacy, GABA/CAE/respiratory
-- drive, multi-receptor antagonism) plus the DA-normalized reference dose and the
-- few felt-effect PK patches a prodrug needs. No citation: these calibrate Piru's
-- own engine rather than read a paper (the calibration STUDY is the
-- `model-calibrated` flag's citation, not this). `model_key` is the engine's own
-- folded lookup name (it keys its OWN relation, not the naming aliases — see
-- PharmacologyNameKey: `4-fa` keys 4-Fluoroamphetamine, `ppap` keys
-- Phenylpropylaminopentane). `substance_id` cross-references the catalog; NULL
-- when the engine knows a key the catalog has no substance for (BPAP), whose
-- override is inert until the substance exists.
--
-- `felt_half_life_minutes` is per MINUTE like every other elimination path (the
-- app converts it to the per-hour ke the engine works in); storing a per-hour ke
-- beside per-minute siblings was the 60× trap this move closes.
--
-- One row per (model_key, isomer). `isomer` is '' for the substance's default
-- form (the racemate, where there is one) and a stereo code from
-- isomer-families.json ('D', 'S', 'R', 'L') for an enantiomer the engine models
-- apart. An isomer row is complete: the build writes the parent's columns with
-- the isomer's own values over them, so a reader takes one row and never merges.
CREATE TABLE model_overrides (
    model_key              TEXT NOT NULL,
    isomer                 TEXT NOT NULL DEFAULT '',
    substance_id           INTEGER REFERENCES substances(id),
    felt_half_life_minutes REAL,   -- NULL ⇒ trust the DB half-life
    ka_per_hour            REAL,   -- NULL ⇒ derive ka from Tmax/ke
    reference_dose_mg      REAL,   -- NULL ⇒ DB dose ladder
    deplete                REAL,
    deplete_sert           REAL,   -- acute 5-HT vesicular depletion susceptibility
    koff                   REAL,
    mu                     REAL,
    mu_eff                 REAL,
    c50_mu_nm              REAL,   -- optional explicit µ-opioid unbound C50 (nM)
    gaba                   REAL,
    c50_gaba_nm            REAL,   -- optional explicit GABA-A unbound C50 (nM)
    alcohol_da             REAL,   -- ethanol VTA DA disinhibition drive
    wake_drive             REAL,   -- non-DA/NE eugeroic wakefulness drive (modafinil)
    c50_wake_nm            REAL,   -- unbound C50 for wake_drive (nM)
    cae                    REAL,
    resp                   REAL,
    rec_h1                 REAL,   -- receptor half-occupancy constants (unbound nM)
    rec_a2                 REAL,   -- α2-adrenergic antagonist (mirtazapine)
    rec_a2_ag              REAL,   -- α2A-adrenergic agonist (clonidine, guanfacine)
    rec_beta1              REAL,   -- β1-adrenergic blocker (propranolol)
    rec_2c                 REAL,   -- 5-HT2C antagonist
    rec_2a                 REAL,   -- 5-HT2A antagonist
    rec_d2                 REAL,   -- D2 antagonist (quetiapine)
    rec_a1_aden            REAL,   -- A1 adenosine antagonist (caffeine)
    rec_a2a_aden           REAL,   -- A2A adenosine antagonist (caffeine)
    rec_nachr              REAL,   -- α4β2 nAChR agonist (nicotine)
    rec_cb1                REAL,   -- CB1 partial agonist (THC)
    rec_mel                REAL,   -- MT1/MT2 melatonin receptor agonist (melatonin)
    active_mw              REAL,   -- PopPK active moiety molar mass (NULL ⇒ substances.molecular_weight)
    freebase_fraction      REAL,   -- salt/prodrug active freebase mass fraction
    fu                     REAL,   -- plasma unbound fraction
    vdf_l                  REAL,   -- apparent volume of distribution Vd/F (L)
    t_lag_hours            REAL,   -- baseline oral absorption lag (h)
    meal_lag_scale         REAL,   -- fraction of fed-state gastric lag applied
    is_prodrug             INTEGER, -- 1 when enzymatic conversion precedes active pool
    prodrug_lag_hours      REAL,   -- prodrug enzymatic cleavage lag (h)
    k_conv_per_hour        REAL,   -- prodrug conversion rate constant (h⁻¹)
    c50_da_nm              REAL,   -- unbound plasma C50 for 50% striatal DAT occupancy (nM)
    c50_sert_nm            REAL,   -- unbound plasma C50 for 50% SERT blocker occupancy (nM)
    c50_cyp_nm             REAL,   -- unbound plasma C50 for CYP inhibition/induction occupancy (nM)
    w_dat                  REAL,   -- optional coherent human-assay DAT weight override
    w_net                  REAL,   -- optional coherent human-assay NET weight override
    w_sert                 REAL,   -- optional coherent human-assay SERT weight override
    releaser               INTEGER, -- optional releaser(1)/blocker(0) override for prodrugs/coherent panels
    km_mg_per_l            REAL,   -- optional saturable elimination Km (mg/L)
    vmax_mg_per_hour       REAL,   -- optional saturable elimination Vmax (mg/h)
    cyp_roles_json         TEXT,   -- optional JSON array of supplemental CYP substrate/perpetrator roles
    omega_cl               REAL,   -- PopPK IIV log-SD for clearance
    omega_lag              REAL,   -- PopPK IIV log-SD for absorption lag
    omega_ec50             REAL,   -- PopPK IIV log-SD for PD potency
    note                   TEXT,
    PRIMARY KEY (model_key, isomer)
);

-- The engine's PD-inheritance relation, relocated from the
-- SubstanceModelDatabase.swift `aliases` literal: `alias_key` borrows the whole
-- model override of `canonical_key`. This is the "same PD calibration" relation
-- and MUST NOT be merged into `aliases` (the naming relation) — lisdexamfetamine
-- is its own substance for naming but amphetamine for the model. Both are folded
-- engine keys; `canonical_substance_id` cross-references the catalog where the
-- donor is a real substance. `canonical_isomer` names the donor's isomer row
-- ('' for its default form), so a name that is one enantiomer by definition
-- (`dexmethylphenidate`, `focalin`) reaches that row from a dose carrying no
-- isomer of its own.
CREATE TABLE model_alias (
    alias_key              TEXT PRIMARY KEY,
    canonical_key          TEXT NOT NULL,
    canonical_isomer       TEXT NOT NULL DEFAULT '',
    canonical_substance_id INTEGER REFERENCES substances(id)
);

-- Tolerance-modulation edges: while the modulator is onboard, scale the
-- affected class's tolerance DEVELOPMENT by mu_factor (< 1 attenuates).
--
-- Its two class columns are `ReceptorClasses.ReceptorClass` values, NOT the
-- `DrugClass` values in interaction_rules. Do not fold this into that table: the
-- two vocabularies answer different questions at different resolutions, and one
-- column holding both with no discriminator is how a mechanism family comes to
-- be read as an interaction bucket.
CREATE TABLE tolerance_modulation (
    modulator_class TEXT NOT NULL,
    affected_class  TEXT NOT NULL,
    mu_factor       REAL NOT NULL,
    confidence      TEXT NOT NULL,
    note            TEXT,
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    citation_id     INTEGER REFERENCES citations(id),
    PRIMARY KEY (modulator_class, affected_class)
);

-- Build-only: dropped before the database is sealed, so no indication text
-- reaches the app. It survives the build because `assign_dose_contexts` uses
-- "this compound has a label indication" to tell a therapeutic curated dose
-- ladder from a recreational one, and `regulatory_status` alone misses
-- compounds that carry a plainly clinical ladder.
CREATE TABLE indications (
    id           INTEGER PRIMARY KEY,
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    text         TEXT NOT NULL,
    UNIQUE (substance_id, source_id, text)
);
CREATE INDEX idx_indications_substance ON indications(substance_id);

-- Dose equivalence to 10 mg diazepam. The tolerance engine multiplies a logged
-- dose by this ratio to model a PK-less benzodiazepine AS diazepam, and promotes
-- the result from `.unverified` to `.low` on the strength of it — a confidence
-- upgrade that only a real clinical equivalence earns. `citation_id` is what
-- says whether this row earned it: the upstream `diazvalue` field carries no
-- per-value source, so a row without a citation here is a number of unknown
-- origin, and `SubstanceReadModel.diazepamPerMg` refuses to return it.
CREATE TABLE diazepam_equivalents (
    substance_id          INTEGER NOT NULL REFERENCES substances(id),
    source_id             INTEGER NOT NULL REFERENCES sources(id),
    dose_mg               REAL,
    equivalent_diazepam_mg REAL,
    display_text          TEXT,
    citation_id           INTEGER REFERENCES citations(id),
    PRIMARY KEY (substance_id, source_id)
);

-- Peptide/biologic-specific reference data (1:1 with a substance). Presence of
-- a row switches the iOS detail view to a peptide presentation (sequence /
-- handling / reconstitution) instead of the psychoactive trip model.
CREATE TABLE peptide_profiles (
    substance_id                 INTEGER PRIMARY KEY REFERENCES substances(id),
    source_id                    INTEGER REFERENCES sources(id),
    sequence                     TEXT,
    -- SuppliedForm raw value: lyophilized_vial | solution | topical | implant | oral_capsule
    supplied_form                TEXT,
    typical_vial_mg              REAL,
    reconstitution_solvent       TEXT,
    -- StorageRequirement.Temperature raw value: room_temp | refrigerate | freeze
    storage_temperature          TEXT,
    storage_light_sensitive      INTEGER NOT NULL DEFAULT 0,
    reconstituted_stability_days REAL,
    iu_per_mg                    REAL
);

-- Clinical-protocol dosing (peptides / some Rx) — a schedule, not a trip ladder.
-- Amounts are in `unit`. Titration ramp is stored as a JSON array of
-- {amount, label} for the app to decode. Replaces the DoseRange ladder in the UI.
CREATE TABLE protocol_dosing (
    id              INTEGER PRIMARY KEY,
    substance_id    INTEGER NOT NULL REFERENCES substances(id),
    route           TEXT NOT NULL,
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    unit            TEXT,
    low_amount      REAL,
    high_amount     REAL,
    frequency       TEXT NOT NULL,
    titration_json  TEXT,
    course_duration TEXT,
    notes           TEXT,
    salt_form       TEXT,
    -- Stereoisomer facet; see dose_ranges.isomer.
    isomer          TEXT,
    citation_id     INTEGER REFERENCES citations(id)
);
CREATE INDEX idx_protocol_substance_route ON protocol_dosing(substance_id, route);
-- One row per form a source states. An expression index, because a UNIQUE
-- constraint over the nullable salt_form/isomer treats every NULL as distinct and
-- so admits any number of rows for the base form.
CREATE UNIQUE INDEX uq_protocol_dosing_form ON protocol_dosing(substance_id, route, source_id, ifnull(salt_form, ''), ifnull(isomer, ''));

-- Substance-level primary references (the curated `sources` array): DOIs, PMIDs,
-- URLs, or free-text labels ("Egrifta SmPC"). Surfaced in the app as tappable
-- References. Per-fact citations live in each fact table's citation_id; this is
-- the home for whole-compound provenance.
CREATE TABLE substance_citations (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    citation_id  INTEGER NOT NULL REFERENCES citations(id),
    PRIMARY KEY (substance_id, citation_id)
);
CREATE INDEX idx_substance_citations_substance ON substance_citations(substance_id);

-- 2D skeletal-diagram coordinates for the Chemistry card's molecule hero.
-- Computed at build from the substance's `smiles` with RDKit's CoordGen
-- depiction, then reoriented and normalized (pipeline/build/molecule_shapes.py).
-- Derived data, so it has no source_id.
-- `atoms_json` = [{"el": "C", "x": .., "y": ..}, ...] (0-indexed, matching
-- bond indices); `bonds_json` = [{"a": i, "b": j, "order": 1|2|3}, ...].
-- Coordinates live in a 0..100 screen-space box (Y grows downward), which the
-- renderer draws directly.
CREATE TABLE molecule_shapes (
    id           INTEGER PRIMARY KEY,
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    atoms_json   TEXT NOT NULL,
    bonds_json   TEXT NOT NULL,
    UNIQUE(substance_id)
);
CREATE INDEX idx_molecule_shapes_substance ON molecule_shapes(substance_id);

CREATE TABLE manifest (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

-- The recognizable names a comparison is drawn against, ordered, per family. Every
-- consumer filters by `family`, so a family answers to exactly one screen: the
-- signature families (muOpioid, serotonin, …) label a binding axis, and
-- `benzodiazepine` is the duration ladder's rungs.
--
-- Chosen for recognition rather than coverage — a research chemical never anchors
-- a scale even when it would widen it, because a reader placing an unfamiliar
-- compound needs rungs they already know.
CREATE TABLE class_reference_compounds (
    family         TEXT NOT NULL,
    substance_id   INTEGER NOT NULL REFERENCES substances(id),
    rank           INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (family, substance_id)
);

-- The one PK-complete stand-in per tolerance mechanism class: a substance with no
-- full pharmacokinetics is modeled *as* this compound at an equivalent dose, so a
-- research-chemical benzo carrying only a dose ladder still accrues GABA tolerance.
--
-- Distinct from class_reference_compounds, which is an ordered display list of
-- recognizable names for the signature axis. This is a single canonical surrogate
-- per class, and its identity changes what the tolerance engine computes. One row
-- per class: receptor_class is the PRIMARY KEY.
CREATE TABLE class_representatives (
    receptor_class TEXT PRIMARY KEY,
    substance_id   INTEGER NOT NULL REFERENCES substances(id)
);

-- Boolean pharmacological facts about one substance that gate model behavior
-- rather than describe it. Separate from `tags`, which is a browse/display
-- vocabulary the app renders: a flag is read by an engine and never shown as a
-- chip, so putting these in `tags` would leak model internals into the UI.
CREATE TABLE substance_flags (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    flag         TEXT NOT NULL,
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    citation_id  INTEGER REFERENCES citations(id),
    notes        TEXT,
    PRIMARY KEY (substance_id, flag)
);
CREATE INDEX idx_substance_flags_flag ON substance_flags(flag);

-- Oral morphine-milligram-equivalent (MME) conversion factors: morphine-mg per
-- 1 mg of the named opioid. The opioid counterpart of diazepam_equivalents, and
-- read the same way — by the converter tool and by the tolerance engine's
-- missing-PK fallback, which must never disagree about a factor.
--
-- `mme_per_mg` is NULL for every opioid that is NOT linearly convertible, and
-- `convertibility` says which kind of un-convertible it is. That distinction is
-- the safety property of the table: a NULL here means the app refuses to
-- back-calculate a dose, and a factor invented to fill the gap would produce a
-- confident number for exactly the drugs where being wrong is most dangerous.
-- The per-case explanation shown to the reader is localized UI copy keyed by
-- `convertibility`, not a string stored here.
CREATE TABLE opioid_mme (
    substance_id   INTEGER NOT NULL REFERENCES substances(id),
    source_id      INTEGER NOT NULL REFERENCES sources(id),
    -- Morphine-mg per 1 mg of this opioid. NULL unless convertibility = 'linear'.
    mme_per_mg     REAL,
    -- linear | nonlinear | transdermal | excluded
    convertibility TEXT NOT NULL,
    -- Display order in the converter; morphine (the reference standard) leads.
    rank           INTEGER NOT NULL DEFAULT 0,
    citation_id    INTEGER REFERENCES citations(id),
    notes          TEXT,
    PRIMARY KEY (substance_id, source_id)
);

CREATE TABLE intrinsic_efficacy (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    -- Maximal receptor activation relative to a full agonist, on (0, 1]. Feeds the
    -- tolerance engine's occupancy-weighted drive: a partial agonist entrenches
    -- less tolerance per unit occupancy than a full one.
    --
    -- NOT `bindings.relative_tau`, which is Black-Leff operational tau against
    -- DAMGO — a different quantity on a different scale (buprenorphine 0.021 vs
    -- 0.2 here), with no row for any Mitragyna alkaloid. Wiring that column in
    -- would rescale the whole mu class.
    --
    -- Every row must come from ONE assay, named in the curated file, because
    -- measured efficacy tracks receptor reserve and readout amplification: the
    -- same compound reads 22% in a low-amplification assay and 96% in an
    -- amplified one, from one lab in one paper. A substance with no number in
    -- that assay gets no row and falls back to the full-agonist default, which
    -- is why this table is small and must stay that way.
    efficacy     REAL NOT NULL,
    citation_id  INTEGER REFERENCES citations(id),
    notes        TEXT,
    PRIMARY KEY (substance_id, source_id)
);

-- Which spelling of a substance's name to SHOW, by device region. The database
-- stores one canonical name and keeps the other spelling as a searchable alias;
-- this table only decides presentation, so search recall is identical everywhere.
--
-- The split is per-drug and cannot be reduced to a global "US vs rest" flag: the
-- US, Canada and Japan all say "acetaminophen", but only the UK and Commonwealth
-- say "oestradiol", and "albuterol" is US-only. It also cannot live in
-- `aliases`: that table is keyed (substance_id, alias) with a single `locale`,
-- so it cannot say that one spelling belongs to three regions at once.
CREATE TABLE regional_names (
    substance_id      INTEGER PRIMARY KEY REFERENCES substances(id),
    -- Shown by default, everywhere outside `alternate_regions`.
    base_name         TEXT NOT NULL,
    alternate_name    TEXT NOT NULL,
    -- Comma-separated ISO 3166-1 alpha-2 region codes, no spaces.
    alternate_regions TEXT NOT NULL
);

-- The name a native speaker expects as a substance's *title* in one app
-- language (Ketamine → Ketamina / 氯胺酮 / 愷他命). Curated, one per language,
-- and only where it differs from the canonical name — a research chemical or
-- code name (2C-B, MDMA) has no row and shows as-is. The app folds every row
-- into its search index whatever the app language, so search is the same in
-- every language, and falls back to the canonical name when the user prefers
-- English names.
--
-- Never copy these into `aliases`: the app lists aliases under the title in
-- every language, so an English reader would see "Amitriptilina" beside
-- Amitriptyline, and a late alias insert also skips the chemnoise purge.
CREATE TABLE localized_names (
    substance_id    INTEGER NOT NULL REFERENCES substances(id),
    -- App localization tag: 'es', 'zh-Hans', 'zh-Hant'.
    lang            TEXT NOT NULL,
    name            TEXT NOT NULL,
    -- normalise(name), the same key `aliases.alias_normalized` holds, so the
    -- app's search index can take both tables without re-deriving it.
    name_normalized TEXT NOT NULL,
    PRIMARY KEY (substance_id, lang)
);

-- One curated rule: a perpetrator inhibits or induces one metabolic enzyme, at
-- one qualitative magnitude. The substrate side is NOT stored — it is derived by
-- joining `metabolism.enzyme`, so a single row reaches every substance that
-- enzyme clears and a newly-added substrate needs no curation.
--
-- That derivation is what separates this from `drug_interactions_pk`, which
-- records one documented perpetrator/victim pair each carrying its own measured
-- effect. Writing these rules as pairs would mean materializing the cross
-- product and re-curating it on every substance import.
--
-- `substance_id` is NULL whenever the perpetrator is not a substances row of its
-- own: a lifestyle context that is never logged as a dose (grapefruit, tobacco
-- smoke), a compound the database does not carry (ritonavir, rifampicin, St
-- John's Wort), and one it carries only as an alias of another compound
-- (armodafinil is an alias row on Modafinil, and the two are separate rules).
-- Identity is `modulator_id`; the link is provenance, never the key.
CREATE TABLE enzyme_modulators (
    modulator_id TEXT PRIMARY KEY,
    substance_id INTEGER REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    -- substance | context | self
    origin       TEXT NOT NULL,
    -- Matched case-insensitively as a substring of a `metabolism.enzyme` cell,
    -- which is free text and may name several ("CYP2C19, CYP3A4").
    enzyme       TEXT NOT NULL,
    -- inhibits (slower clearance, higher levels) | induces (the reverse)
    direction    TEXT NOT NULL,
    -- weak | moderate | strong. Qualitative on purpose: no fold-change is stored,
    -- because none of these rules carries a substrate-specific measured one.
    strength     TEXT NOT NULL,
    -- ConfidenceTier raw value: high | medium | low | unverified
    confidence   TEXT NOT NULL,
    rank         INTEGER NOT NULL DEFAULT 0,
    -- Human-facing label for the modulator (e.g. "Bupropion", "Tobacco smoking").
    -- Localized via the xcstrings catalog keyed on this English string.
    display_name TEXT,
    -- One-sentence educational explanation shown in the app (e.g. "Bupropion's
    -- reductive metabolites strongly inhibit CYP2D6, ..."). Localized the same way.
    user_note    TEXT,
    citation_id  INTEGER REFERENCES citations(id),
    notes        TEXT
);

-- An active species two co-ingested drugs REACT to form, which neither carries
-- alone. Inexpressible both in an additive combination index and in the
-- per-substance metabolite path, because the species belongs to the pair.
CREATE TABLE combination_metabolites (
    combination_id  TEXT PRIMARY KEY,
    -- The formed species, as it is spelled in `metabolism.metabolite_name`. That
    -- is what the conditional flag is derived by matching, so the two must agree.
    metabolite_name TEXT NOT NULL,
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    -- ConfidenceTier raw value.
    confidence      TEXT NOT NULL,
    citation_id     INTEGER REFERENCES citations(id),
    notes           TEXT
);

-- The names that identify a participant in a curated pharmacology rule. A
-- relation of its own, deliberately NOT folded into `aliases`.
--
-- `aliases` is keyed (substance_id, alias) and answers "what else is this
-- compound called". These rows answer a different question and often cannot be
-- keyed on a substance at all: some enzyme modulators have no substances row,
-- armodafinil's names sit on Modafinil's row so keying there would merge two
-- rules, and a combination precursor is a POSITION in a reaction rather than
-- another name for a drug. `relation` keeps those questions apart; merging them
-- is a known correctness bug, so a new relation gets a new discriminator value
-- rather than a reused one.
--
-- `substance_id` is filled when the matcher does resolve to a compound, as a
-- cross-check that a matcher has not drifted to naming a different drug. It is
-- never the lookup key.
CREATE TABLE pharmacology_matchers (
    -- enzyme-modulator | combination-precursor
    relation     TEXT NOT NULL,
    -- enzyme_modulators.modulator_id / combination_metabolites.combination_id
    owner_id     TEXT NOT NULL,
    -- Which precursor slot this name fills; every slot must be onboard for a
    -- combination to form. Always 0 for a single-participant relation.
    slot         INTEGER NOT NULL DEFAULT 0,
    -- Lowercased.
    matcher      TEXT NOT NULL,
    substance_id INTEGER REFERENCES substances(id),
    PRIMARY KEY (relation, owner_id, slot, matcher)
);
CREATE INDEX idx_pharmacology_matchers_owner ON pharmacology_matchers(relation, owner_id);

-- Materialized enzyme-interaction pairs derived from CYP tags at build time.
-- Each row says: "perpetrator inhibits/induces enzyme X, and victim is
-- cleared/activated by it". The app reads this as a flat lookup rather than
-- parsing tags at runtime. Rows where the curated enzyme_modulators table
-- already covers the perpetrator are excluded at build time.
CREATE TABLE tag_enzyme_interactions (
    perpetrator_id  INTEGER NOT NULL REFERENCES substances(id),
    victim_id       INTEGER NOT NULL REFERENCES substances(id),
    enzyme          TEXT NOT NULL,
    direction       TEXT NOT NULL,
    strength        TEXT,
    victim_type     TEXT NOT NULL,
    PRIMARY KEY (perpetrator_id, victim_id, enzyme)
);
CREATE INDEX idx_tei_perpetrator ON tag_enzyme_interactions(perpetrator_id);
CREATE INDEX idx_tei_victim      ON tag_enzyme_interactions(victim_id);

-- The population onset/peak windows the benzodiazepine discontinuation screen
-- shows, and the half-life interval that decides which band a drug falls into.
--
-- The intervals must TILE the half-life line: sorted by `min_half_life_minutes`
-- the first starts at 0, each one's max is the next one's min, and the last is
-- unbounded. That is what makes "which band is this drug in" a total function
-- with no drug falling through, and it is gated rather than assumed.
--
-- Onset and peak are hours for every band, so the six windows stay comparable
-- and orderable. The phrase a reader sees picks days or hours for itself and is
-- localized copy keyed by `band`, never a string stored here.
--
-- `citation_id` is nullable and a NULL is not an oversight: a band whose windows
-- the cited review does not state must say so in `notes` instead of borrowing a
-- citation from the review's neighboring claims.
CREATE TABLE withdrawal_timing_bands (
    -- short | intermediate | long
    band                  TEXT PRIMARY KEY,
    -- Inclusive lower bound of the band's effective-half-life interval.
    min_half_life_minutes REAL NOT NULL,
    -- Exclusive upper bound; NULL is unbounded (the longest-acting band).
    max_half_life_minutes REAL,
    -- Nullable on purpose. Onset by half-life class has no source that survives
    -- checking: NAV26 Sec. 5.4's onset figures (2-3 d short, 5-10 d long) are at or
    -- past Rickels' measured PEAK for the same classes, so at least one of the two
    -- is mislabeled and neither can be shipped as onset. A band with nothing
    -- behind a window carries NULL and the screen shows nothing for it.
    onset_min_hours       REAL,
    onset_max_hours       REAL,
    peak_min_hours        REAL,
    peak_max_hours        REAL,
    source_id             INTEGER NOT NULL REFERENCES sources(id),
    citation_id           INTEGER REFERENCES citations(id),
    notes                 TEXT
);

-- The clinical acting-class FLOOR for a named benzodiazepine: the band it is
-- placed in regardless of what its half-life alone would say. Chlordiazepoxide is
-- the case that needs it — a ~10 h parent half-life that the boundaries read as
-- short, while its nordazepam tail makes the withdrawal behave long.
--
-- A floor only ever lengthens: a metabolite-extended half-life may move a drug to
-- a longer-acting band, never to a shorter one.
CREATE TABLE withdrawal_acting_class (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    band         TEXT NOT NULL REFERENCES withdrawal_timing_bands(band),
    citation_id  INTEGER REFERENCES citations(id),
    notes        TEXT,
    PRIMARY KEY (substance_id, source_id)
);

-- What the clinical-trial literature found for each intervention tried alongside
-- a benzodiazepine taper. Keyed by an intervention slug rather than a substance:
-- some interventions (a taper, a therapy, a switch) are not compounds at all.
--
-- `verdict` is the whole point of the table and the reason it is a column rather
-- than prose — the screen's more useful half is the one where the answer is "no
-- difference", and a row that loses its verdict silently changes sides.
--
-- No outcome-size column: effect sizes come as '82.6% vs 37.5%', '79% at
-- week 5' or 'more than 60%', and a REAL would store the last as 60 and drop
-- the bound.
CREATE TABLE taper_interventions (
    -- Slug; the raw value of the app's intervention enum.
    intervention TEXT PRIMARY KEY,
    -- supported | not-supported
    verdict      TEXT NOT NULL,
    -- Display order within the verdict's section.
    rank         INTEGER NOT NULL,
    -- n of the single controlled trial this row rests on; NULL when it rests on
    -- several trials with different ns, or on synthesis rather than one study.
    sample_size  INTEGER,
    -- How many trials the row summarizes, when the row is a count of them.
    trial_count  INTEGER,
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    citation_id  INTEGER REFERENCES citations(id),
    notes        TEXT
);

-- Substances dosed as a CONCENTRATION APPLIED TO A MEASURED VOLUME rather than a
-- mass typed in directly: the user measures a 330 mL can at 5% ABV and the app
-- stores the canonical mass. The conversion is exact arithmetic, not a model —
-- `grams = volume_ml x (strength / 100) x density_g_per_ml` — so this table
-- carries only its constants, and a substance without a row simply has no
-- by-volume input panel.
CREATE TABLE by_volume_dosing (
    substance_id       INTEGER NOT NULL REFERENCES substances(id),
    source_id          INTEGER NOT NULL REFERENCES sources(id),
    -- How the strength figure maps onto the volume. The app renders only
    -- 'percent_by_volume' (the strength field is % ABV).
    concentration_kind TEXT NOT NULL,
    -- Unit the converted mass is stored in on the logged dose ("g" for alcohol),
    -- and therefore the unit the dose ladder and PK pipeline consume.
    canonical_unit     TEXT NOT NULL,
    -- Liquid density in GRAMS PER MILLILITER at 20 C. Required for
    -- 'percent_by_volume'; the conversion is undefined without it. It carries no
    -- citation_id because a reference-table physical constant has no paper behind
    -- it — its provenance is stated in `notes`, and a database landing page is
    -- not a citation (is_identifier_citation drops one).
    density_g_per_ml   REAL,
    -- Mass of one colloquial "standard" unit, in `canonical_unit` (a US standard
    -- drink is 14 g of ethanol). A reading gloss for an amount already logged,
    -- never a threshold.
    standard_unit_mass REAL,
    -- What that colloquial unit is called ("drink"), matched case-insensitively
    -- when a dose is logged in it.
    standard_unit_label TEXT,
    standard_unit_citation_id INTEGER REFERENCES citations(id),
    notes              TEXT,
    PRIMARY KEY (substance_id, source_id)
);

-- Tappable presets for a by-volume substance: a fixed measured volume plus a
-- pre-filled strength the user nudges. `kind` is a closed vocabulary the app maps
-- to a localized label and a symbol, so a kind the app does not know is dropped
-- rather than rendered as a raw string.
CREATE TABLE drink_presets (
    substance_id     INTEGER NOT NULL REFERENCES substances(id),
    source_id        INTEGER NOT NULL REFERENCES sources(id),
    kind             TEXT NOT NULL,
    volume_ml        REAL NOT NULL,
    -- Pre-filled strength in the units of the parent row's concentration_kind
    -- (% ABV for 'percent_by_volume').
    default_strength REAL NOT NULL,
    rank             INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (substance_id, source_id, kind)
);

-- Substances whose clearing enzyme is SATURATED across the normal dose range, so
-- elimination runs at a fixed mass-per-time instead of halving each half-life.
-- The presence of a row is itself the switch: it is what puts a substance on the
-- dose-scaled linear-decline curve whose duration grows with dose, and a
-- substance with no row keeps the first-order phase bell. Kept as one table
-- rather than a flag plus parameters elsewhere, because a substance declared
-- zero-order with no Vmax has no curve to draw — the two cannot be allowed to
-- disagree.
--
-- Bioavailability is deliberately absent: it is the same quantity
-- `pk_routes.bioavailability_pct` already carries, resolved by source priority
-- with every other PK field.
CREATE TABLE zero_order_kinetics (
    substance_id             INTEGER NOT NULL REFERENCES substances(id),
    source_id                INTEGER NOT NULL REFERENCES sources(id),
    -- Maximal elimination rate in MILLIGRAMS PER MINUTE, whole body, at
    -- `vmax_reference_weight_kg`. (Note the unit: everything else PK-shaped in
    -- this database is per-minute too, but `pk_routes.clearance` is per-kg and
    -- this is not.)
    vmax_mg_per_min          REAL NOT NULL,
    -- Body weight (kg) `vmax_mg_per_min` is anchored to, so the app can scale it
    -- with the user's weight. Elimination throughput tracks lean/liver mass, so a
    -- heavier body clears a fixed mass proportionally faster. This is an app-side
    -- anchor, not necessarily a figure the cited study reports.
    vmax_reference_weight_kg REAL NOT NULL,
    -- First-order absorption rate constant, PER MINUTE.
    ka_per_min               REAL NOT NULL,
    citation_id              INTEGER REFERENCES citations(id),
    notes                    TEXT,
    PRIMARY KEY (substance_id, source_id)
);

-- How a meal moves an ORAL dose's absorption: the fed-vs-fasted Tmax delay a
-- food-effect study measured. The app shifts the curve's onset by this delay,
-- scaled by what the user logged (a full meal is the study's meal; a light snack
-- is half of it). A row with `substance_id` NULL is the generic delay applied to
-- any oral dose without a substance row, and is labeled as an estimate in the
-- app. A substance row with delay 0 is a real answer, since the study found that
-- food leaves its Tmax where it was.
CREATE TABLE food_effects (
    substance_id    INTEGER REFERENCES substances(id),
    -- Lowercased product name when the study measured one formulation
    -- ("adderall xr"); NULL for the substance's base/immediate-release form.
    product         TEXT,
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    -- Fed Tmax minus fasted Tmax, MINUTES. What the app applies.
    tmax_delay_min  REAL NOT NULL,
    tmax_fasted_min REAL,
    tmax_fed_min    REAL,
    -- Fed / fasted exposure ratios, NULL when the source does not state them.
    cmax_ratio      REAL,
    auc_ratio       REAL,
    -- The test meal, as the source describes it.
    meal            TEXT,
    citation_id     INTEGER REFERENCES citations(id),
    notes           TEXT
);
CREATE UNIQUE INDEX uq_food_effects ON food_effects(IFNULL(substance_id, 0), IFNULL(product, ''));

-- Capacity-limited (Michaelis-Menten) kinetics: the substances whose dose does
-- NOT map proportionally onto exposure, and which step runs out of capacity.
-- `mechanism` is elimination (the clearing enzyme saturates, exposure runs away
-- supralinearly), activation (the prodrug-converting enzyme saturates, the
-- active species plateaus) or absorption (the intestinal carrier saturates,
-- exposure lags sub-proportionally — its F-vs-dose table is in
-- bioavailability_by_dose).
--
-- Every kinetic column is NULL together on a qualitative row. A substance whose
-- nonlinearity is real but has no clean HUMAN Km/Vmax ships direction and words
-- only: GHB's published constants are rat and in-vitro, and drawing a curve from
-- them would put a fabricated number on a screen. The ingester refuses a row
-- carrying one of Km/Vmax without the other, so a half-filled row can never
-- reach a chart.
--
-- vd_l_per_kg lives here rather than being joined from pk_routes because the two
-- carry different conventions of the same name: this is the total-body-water
-- volume the Michaelis-Menten Vmax was fitted against, while pk_routes may hold
-- the forensic whole-body (Widmark) volume — 0.55 vs 0.7 L/kg for ethanol.
-- Pairing a Vmax with the other convention's Vd moves where the curve crosses
-- Km, so do not replace this column with a join.
--
-- There is deliberately NO bioavailability column, and adding one would fork a
-- fact that already has a home: oral F is resolved from pk_routes like every
-- other consumer's, so a correction to a substance's F reaches this tool without
-- anyone remembering that it also had a copy here. Vd is the exception above
-- precisely because it is NOT the same quantity under the same name; F is.
CREATE TABLE saturable_kinetics (
    substance_id    INTEGER NOT NULL REFERENCES substances(id),
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    -- elimination | activation | absorption
    mechanism       TEXT NOT NULL,
    -- Evidence grade for the profile as a whole: high | medium | low.
    confidence      TEXT NOT NULL,
    -- Michaelis constant, mg/L.
    km_mg_per_l     REAL,
    -- Maximum metabolic rate, in whichever convention vmax_basis names.
    vmax            REAL,
    -- whole_body_mg_per_min | mg_per_kg_per_day
    vmax_basis      TEXT,
    -- The TOTAL-BODY-WATER volume of distribution the Vmax above was fitted
    -- against (ethanol 0.55 L/kg, Holford's ~37 L / 70 kg). NOT the same
    -- quantity as pk_routes.vd_l_per_kg, which for ethanol holds the forensic
    -- whole-body (Widmark) volume of 0.7 L/kg. Never replace this column with a
    -- join to pk_routes: pairing a Michaelis-Menten Vmax with the other
    -- convention's Vd moves where the curve crosses Km.
    vd_l_per_kg     REAL,
    -- First-order absorption rate constant, per MINUTE (not per hour).
    ka_per_min      REAL,
    -- Terminal elimination half-life, minutes. Carried only on an `absorption`
    -- row, whose clearance is ordinary first-order.
    half_life_min   REAL,
    -- Display order in the ceiling tool.
    rank            INTEGER NOT NULL DEFAULT 0,
    citation_id     INTEGER REFERENCES citations(id),
    -- The full source line shown verbatim beneath the profile.
    citation_text   TEXT NOT NULL,
    notes           TEXT,
    PRIMARY KEY (substance_id, source_id)
);

-- Absolute oral bioavailability measured at more than one dose: the empirical
-- F-vs-dose line of a drug whose absorption saturates, and the flat line of the
-- drug it is taught against.
--
-- `dose_mg` is stated on the basis the source reports, named by `dose_basis`.
-- The FDA gabapentin table is per-day; turning it into a single dose means
-- assuming a dosing frequency, which is a modeling step and stays in code.
CREATE TABLE bioavailability_by_dose (
    substance_id        INTEGER NOT NULL REFERENCES substances(id),
    source_id           INTEGER NOT NULL REFERENCES sources(id),
    route               TEXT NOT NULL,
    dose_mg             REAL NOT NULL,
    -- per_day | single
    dose_basis          TEXT NOT NULL,
    bioavailability_pct REAL NOT NULL,
    citation_id         INTEGER REFERENCES citations(id),
    -- The series' source line, shown verbatim beneath the chart. Repeated on
    -- every point of a series so a consumer reading one series reads one string.
    citation_text       TEXT NOT NULL,
    notes               TEXT,
    PRIMARY KEY (substance_id, source_id, dose_basis, dose_mg)
);

-- How far a transporter substrate's (releaser's) effect is blunted when a
-- reuptake blocker occupies the same transporter.
--
-- A fractional RANGE, never a point: the relation between transporter occupancy
-- and subjective blunting is not 1:1, and a Hill occupancy computed against a
-- sub-nanomolar Kᵢ saturates to ~100% and over-predicts. Keyed by transporter
-- rather than by substance because the band is a property of the competition;
-- the drug pair the human studies used is named in `notes`.
CREATE TABLE attenuation_bands (
    transporter    TEXT PRIMARY KEY,
    source_id      INTEGER NOT NULL REFERENCES sources(id),
    reduction_low  REAL NOT NULL,
    reduction_high REAL NOT NULL,
    -- Evidence grade: high | medium | low.
    confidence     TEXT NOT NULL,
    citation_id    INTEGER REFERENCES citations(id),
    notes          TEXT
);
"""
    + open_pharma_v7.SCHEMA_V7_TABLES_SQL
)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


# Controlled salt-form vocabulary. Folding tags dose rows with these labels; the
# canonicaliser trims whitespace and maps case-/spelling-variants back to the one
# blessed spelling so the app sees a stable, deduplicated salt picker. Keep the
# values byte-identical to what SaltFormTests asserts ("Citrate", "Glycinate",
# "L-Threonate", "Carbonate", "Orotate") — never rename them here.
_SALT_FORM_CANON: dict[str, str] = {
    "citrate": "Citrate",
    "glycinate": "Glycinate",
    "bisglycinate": "Glycinate",
    "l-threonate": "L-Threonate",
    "threonate": "L-Threonate",
    "carbonate": "Carbonate",
    "orotate": "Orotate",
    "hydroxide": "Hydroxide",
    # Non-mineral drug-salt labels (Tianeptine sodium/sulfate, GHB sodium salt,
    # dopamine hydrobromide). No elemental-metal fraction applies to these.
    "sodium": "Sodium",
    "sulfate": "Sulfate",
    "sulphate": "Sulfate",
    "hydrobromide": "Hydrobromide",
    "hydrochloride": "Hydrochloride",
    "hcl": "Hydrochloride",
    "freebase": "Freebase",
    "base": "Freebase",
}


def canonical_salt_form(label: str | None) -> str | None:
    """Trim/canonicalise a salt label to the controlled vocabulary.

    Unknown labels pass through trimmed (we never *drop* a salt tag), so a future
    family works before its entry is added here — but the known forms collapse to
    one blessed spelling so the picker never shows 'glycinate' and 'Glycinate' as
    two options. Idempotent: canonical_salt_form(canonical_salt_form(x)) == it."""
    if label is None:
        return None
    trimmed = label.strip()
    if not trimmed:
        return None
    return _SALT_FORM_CANON.get(trimmed.lower(), trimmed)


def dc_slugify(name: str) -> str:
    """drug.community's page-slug function: lowercase, runs of non-alphanumeric
    characters collapsed to a single '-', leading/trailing '-' trimmed. Must
    match the site's ``Kt`` exactly — its /drug/<slug> route resolves only this
    canonical form."""
    return re.sub(r"(^-|-$)", "", re.sub(r"[^a-z0-9]+", "-", (name or "").lower()))


PUBCHEM_PROPERTIES = REPO / "data/sources/pubchem-properties.json"
PUBCHEM_PROPERTIES_BY_INCHIKEY = REPO / "data/sources/pubchem-properties-by-inchikey.json"
PUBCHEM_CIDS = REPO / "data/sources/pubchem-cids.json"
IDENTIFIER_RECONCILE = REPO / "data/sources/identifier-corrections.json"
IDENTIFIER_RECONCILE_MANUAL = REPO / "data/sources/identifier-corrections-manual.json"
WIKIPEDIA_POPULARITY = REPO / "data/sources/wikipedia-popularity.json"


def apply_wikipedia_popularity(con, data: dict) -> int:
    """Set `popularity` from the reproducible Wikipedia-pageviews snapshot
    (``data/sources/wikipedia-popularity.json``), keyed by canonical_name. This
    is the authoritative popularity source — it supersedes any hand-set curated
    value so the "by popularity" sort is fully reproducible. Substances absent
    from the snapshot (no chemical Wikipedia article) keep popularity 0."""
    cur = con.cursor()
    n = 0
    for name, entry in data.items():
        score = entry.get("score")
        if score is None:
            continue
        cur.execute(
            "UPDATE substances SET popularity = ? WHERE canonical_name = ?", (float(score), name)
        )
        n += cur.rowcount
    con.commit()
    return n


# Elements a real pharmaceutical counter-ion / desalt leftover may contain
# (HCl, HBr, HI, H2SO4, H3PO4, tartrate/citrate/fumarate/maleate/mesylate, Na/K).
# Notably NOT nitrogen — no common counter-ion carries N, so a "free base" that
# drops nitrogen vs its "salt" is a wrong CID, not a desalt.
_COUNTERION_ELEMENTS = frozenset({"H", "C", "O", "S", "Cl", "Br", "I", "P", "Na", "K"})


def parse_formula(formula: str | None) -> dict[str, int] | None:
    """Parse a Hill-notation molecular formula into an element→count map.
    ``None`` / empty → ``None``. Charge suffixes ("+"/"-") are ignored."""
    if not formula:
        return None
    out: dict[str, int] = {}
    for el, ct in re.findall(r"([A-Z][a-z]?)(\d*)", formula):
        if not el:
            continue
        out[el] = out.get(el, 0) + (int(ct) if ct else 1)
    return out or None


_CJK_OR_FULLWIDTH_RE = re.compile(r"[　-〿㐀-鿿＀-￯]")


def latin_iupac(value: str | None) -> str | None:
    """Reject a non-Latin IUPAC name. FreeOD's 系统名称 column carries Chinese
    systematic names ("1,3,7-三甲基嘌呤-2,6-二酮"); the `iupac_name` column is
    Latin-only (the English systematic name comes from PubChem). Returns the value
    unchanged when it's Latin, else None so the slot stays open for PubChem."""
    if value and _CJK_OR_FULLWIDTH_RE.search(value):
        return None
    return value


# Standard atomic weights (g/mol) for the elements that appear in catalog
# formulae — organics, common salt counter-ions, and peptide metals. Used to
# recompute molecular_weight from the formula so a salt mass can't sit on a
# free-base formula (amphetamine C9H13N must be 135.21, not the 368.5 sulfate).
_ATOMIC_WEIGHT: dict[str, float] = {
    "H": 1.008,
    "B": 10.81,
    "C": 12.011,
    "N": 14.007,
    "O": 15.999,
    "F": 18.998,
    "Na": 22.990,
    "Mg": 24.305,
    "Al": 26.982,
    "Si": 28.085,
    "P": 30.974,
    "S": 32.06,
    "Cl": 35.45,
    "K": 39.098,
    "Ca": 40.078,
    "Fe": 55.845,
    "Zn": 65.38,
    "Se": 78.971,
    "Br": 79.904,
    "I": 126.904,
    "Li": 6.94,
}


def formula_mass(formula: str | None) -> float | None:
    """Molecular weight (g/mol) computed from a Hill formula, or None when the
    formula is missing or contains an element we don't weigh (peptide 3-letter
    junk, isotope labels) — in which case the stored value is left untouched."""
    parsed = parse_formula(formula)
    if not parsed:
        return None
    total = 0.0
    for el, count in parsed.items():
        weight = _ATOMIC_WEIGHT.get(el)
        if weight is None:
            return None
        total += weight * count
    return round(total, 2)


def is_clean_desalt(freebase: str | None, salt: str | None) -> bool:
    """True when ``freebase`` is plausibly the salt-free form of ``salt`` — i.e.
    ``salt`` = k·``freebase`` + a nitrogen-free counter-ion, for a small base:acid
    ratio k. Guards the PubChem-by-CID override against wrong CIDs (a CID that
    points at an unrelated compound, e.g. VIP→C32H44O7 or a peptide→K-salt
    fragment): such a "free base" loses nitrogen or introduces foreign elements,
    which a genuine desalt never does. Structural halogens (2C-B's Br, 2C-C's
    ring Cl) are preserved because they appear in both formulae."""
    new = parse_formula(freebase)
    old = parse_formula(salt)
    if not new or not old or new == old:
        return False
    if new.get("N", 0) < 1:  # drugs keep their nitrogen; all-N-loss ⇒ wrong CID
        return False
    for k in (1, 2, 3):
        scaled = {el: c * k for el, c in new.items()}
        if any(scaled.get(el, 0) > old.get(el, 0) for el in set(old) | set(scaled)):
            continue  # k·freebase isn't contained in the salt
        remainder = {el: old.get(el, 0) - scaled.get(el, 0) for el in set(old) | set(scaled)}
        if remainder.get("N", 0) != 0 or remainder.get("P", 0) != 0:
            continue  # a counter-ion never carries N/P
        if any(c > 0 and el not in _COUNTERION_ELEMENTS for el, c in remainder.items()):
            continue  # leftover has a non-counter-ion element ⇒ not a desalt
        return True
    return False


# Verified-wrong chemical identifiers carried in from upstream sources, keyed by
# canonical_name. Resolved against PubChem by compound name + InChIKey audit
# (a stored CID/InChIKey whose structure doesn't match the compound). `cid: None`
# nulls an unresolvable wrong CID rather than keep it pointing at the wrong thing.
IDENTIFIER_CORRECTIONS: dict[str, dict] = {
    # Wrong CID (the stored CID pointed at an unrelated compound):
    "Diphenidine": {"cid": 206666},
    "Ephenidine": {"cid": 110821},
    "Methoxphenidine": {"cid": 67833251},
    "Dermorphin": {"cid": 5485199},
    "SS-31": {"cid": 11764719},  # elamipretide
    "AOD-9604": {"cid": 71300630},
    "VIP": {"cid": None},  # no PubChem match for the peptide — drop the wrong CID
    # Wrong InChIKey (CID was correct — the stored key belonged to another molecule):
    "Tropacocaine": {"inchikey": "XQJMXPAEFMWDOZ-UHFFFAOYSA-N"},
    # (−)-cocaine, the natural product and the medication (PubChem CID 446220):
    # the (1R,2R,3S,5S) enantiomer. No other ZPUCINDJVBIVPJ tropane collides on
    # the dedup skeleton, but a stereo-less SMILES draws the wrong molecule, and
    # the house rule is to store the stereoisomer that is the drug. Key and SMILES
    # are both the chiral form so they stay self-consistent.
    "Cocaine": {
        "inchikey": "ZPUCINDJVBIVPJ-LJISPDSOSA-N",
        "smiles": "CN1[C@H]2CC[C@@H]1[C@H]([C@H](C2)OC(=O)C3=CC=CC=C3)C(=O)OC",
    },
    # Formula/MW were the hydrochloride salt while the InChIKey/SMILES are the
    # free base — desalt the formula to match the structure (MW recomputed by
    # reconcile_formula_mass). PubChem CID 5284603.
    "Oxycodone": {"formula": "C18H21NO4"},
    "2C-IP": {"formula": "C13H21NO2"},
    # Stored as the hydrochloride (XEHNLVMHWYPNEQ, CID 122764, C9H12ClN) while
    # its merged-in 2-AI record carried the free base. The row is the molecule:
    # 2,3-dihydro-1H-inden-2-amine, CID 76310, C9H11N.
    "2-Aminoindane": {
        "cid": 76310,
        "inchikey": "LMHHFZAXSANGGM-UHFFFAOYSA-N",
        "smiles": "NC1Cc2ccccc2C1",
    },
    # --- InChIKey collisions (prerequisite to PSID minting). Each pair below
    # arrives sharing a full InChIKey because ONE row carries the OTHER's
    # structure. Correct keys/SMILES are re-derived from PubChem and
    # obabel-verified (obabel(smiles) == inchikey); see the collision registry
    # data/curated/inchikey-collisions.json for the classification.
    # Ephedrine / Pseudoephedrine: both rows arrive without their stereo (identical flat
    # key KWGRBVOPPLSCSI-PSASIEDQSA-N + identical flat SMILES). Restore the two
    # distinct diastereomer keys (1R,2S vs 1S,2S).
    "Ephedrine": {
        "cid": 9294,
        "inchikey": "KWGRBVOPPLSCSI-WPRPVWTQSA-N",
        "smiles": "C[C@@H]([C@@H](C1=CC=CC=C1)O)NC",
    },
    "Pseudoephedrine": {
        "cid": 7028,
        "inchikey": "KWGRBVOPPLSCSI-WCBMZHEXSA-N",
        "smiles": "C[C@@H]([C@H](C1=CC=CC=C1)O)NC",
    },
    # Dextromethorphan carried levomethorphan's key (MKXZASYAUGDDCJ-CGTJXYLNSA-N);
    # its own is -NJAFHUGGSA-N. Levomethorphan's stored key is already correct — we
    # only upgrade its flat SMILES to the stereo form so the pair is self-consistent.
    "Dextromethorphan": {
        "inchikey": "MKXZASYAUGDDCJ-NJAFHUGGSA-N",
        "smiles": "CN1CC[C@@]23CCCC[C@@H]2[C@@H]1CC4=C3C=C(C=C4)OC",
    },
    "Levomethorphan": {"smiles": "CN1CC[C@]23CCCC[C@H]2[C@H]1CC4=C3C=C(C=C4)OC"},
    # 4-HO-DiPT carried 4-HO-MPT's CID/key/structure (N-methyl-N-propyl, C14H20N2O).
    # Restore the di(isopropyl) structure (CID 21854225, C16H24N2O).
    "4-HO-DiPT": {
        "cid": 21854225,
        "inchikey": "KBRYKXCBGISXQV-UHFFFAOYSA-N",
        "smiles": "CC(C)N(CCC1=CNC2=C1C(=CC=C2)O)C(C)C",
        "formula": "C16H24N2O",
        "molecular_weight": 260.38,
    },
    # Butonitazene carried metodesnitazene's structure (4-methoxy, desnitro).
    # Restore the 4-butoxy / 5-nitro benzimidazole (CID 156588955, C24H32N4O3).
    "Butonitazene": {
        "cid": 156588955,
        "inchikey": "UZZPOLCDCVWLAZ-UHFFFAOYSA-N",
        "smiles": "CCCCOC1=CC=C(C=C1)CC2=NC3=C(N2CCN(CC)CC)C=CC(=C3)[N+](=O)[O-]",
        "formula": "C24H32N4O3",
        "molecular_weight": 424.54,
    },
    # 4F-PHP carried alpha-PHP's (fluorine-less) structure. Restore the 4'-fluoro
    # ketone (CID 132989300, C16H22FNO).
    "4F-PHP": {
        "cid": 132989300,
        "inchikey": "BCJXLSGKMNRRKO-UHFFFAOYSA-N",
        "smiles": "CCCCC(C(=O)C1=CC=C(C=C1)F)N2CCCC2",
        "formula": "C16H22FNO",
        "molecular_weight": 263.35,
    },
    # Cannabis is a plant, not a single molecule; upstream gives it delta-9-THC's
    # key, colliding with THC/Marinol. Null its structure so the plant claims no
    # molecular identity (its THC/CBD content is modeled elsewhere).
    "Cannabis": {"inchikey": None, "smiles": None},
    # --- Stereo-layer corrections. Each row's upstream InChIKey and SMILES
    # disagree in the STEREO block (both specified, different): a
    # wrong-enantiomer/diastereomer error a skeleton-only check can't see.
    # Corrected to PubChem's name-verified structure (obabel(smiles) == inchikey
    # confirmed). For most only the SMILES is wrong; Indatraline and RTI-113 also
    # carry a wrong key.
    "Dasotraline": {
        "inchikey": "SRPXSILJHWNFMK-MEDUHNTESA-N",
        "smiles": "C1C[C@H](C2=CC=CC=C2[C@@H]1C3=CC(=C(C=C3)Cl)Cl)N",
    },
    "Indatraline": {
        "inchikey": "SVFXPTLYMIXFRX-XJKSGUPXSA-N",
        "smiles": "CN[C@@H]1C[C@H](C2=CC=CC=C12)C3=CC(=C(C=C3)Cl)Cl",
    },
    "Phendimetrazine": {
        "inchikey": "MFOCDFTXLCYLKU-CMPLNLGQSA-N",
        "smiles": "C[C@H]1[C@@H](OCCN1C)C2=CC=CC=C2",
    },
    "Phenylephrine": {
        "inchikey": "SONNWYBIRXJNDC-VIFPVBQESA-N",
        "smiles": "CNC[C@@H](C1=CC(=CC=C1)O)O",
    },
    "RTI-113": {
        "inchikey": "AAEKULYONKUBOZ-NBYUQASBSA-N",
        "smiles": "CN1[C@H]2CC[C@@H]1[C@H]([C@H](C2)C3=CC=C(C=C3)Cl)C(=O)OC4=CC=CC=C4",
    },
}


def apply_identifier_reconciliation(con, mapping: dict, *, set_cid: bool = False) -> dict:
    """Apply PubChem-authoritative InChIKey/SMILES corrections from the
    ``data/sources/identifier-corrections.json`` snapshot (refresh via
    ``reconcile_identifiers_pubchem.py``). Keyed by canonical_name; each entry
    carries whichever field PubChem found wrong — ``inchikey`` and/or ``smiles``.

    The catalog's identifiers are corrupt in both directions (LLM-fabricated keys
    in enrichment; wrong-regioisomer SMILES in the NPS vendor dump), so the fix
    can't trust either field as the oracle. The snapshot only contains
    corrections PubChem corroborated against exactly one existing DB signal, so
    each names the field that was wrong. Runs after dedup (canonical_name matches
    the snapshot's basis) and **before** ``apply_pubchem_cids`` so CID resolution
    keys off the corrected InChIKey. ``set_cid`` also writes an entry's ``cid``;
    only the hand-verified manual layer passes it, because the CID fill that
    follows skips a row whose formula is not stored yet. Returns per-field
    change counts."""
    if not mapping:
        return {"inchikey": 0, "smiles": 0, "cas": 0, "formula": 0, "cid": 0}
    cur = con.cursor()
    res = {"inchikey": 0, "smiles": 0, "cas": 0, "formula": 0, "cid": 0}
    for name, fix in mapping.items():
        if set_cid and fix.get("cid"):
            cur.execute(
                "UPDATE substances SET pubchem_cid = ? WHERE canonical_name = ? AND pubchem_cid IS NOT ?",
                (fix["cid"], name, fix["cid"]),
            )
            res["cid"] += cur.rowcount
        if fix.get("inchikey"):
            cur.execute(
                "UPDATE substances SET inchikey = ? WHERE canonical_name = ? AND inchikey IS NOT ?",
                (fix["inchikey"], name, fix["inchikey"]),
            )
            res["inchikey"] += cur.rowcount
        if fix.get("smiles"):
            cur.execute(
                "UPDATE substances SET smiles = ? WHERE canonical_name = ? AND smiles IS NOT ?",
                (fix["smiles"], name, fix["smiles"]),
            )
            res["smiles"] += cur.rowcount
        if fix.get("cas"):
            cur.execute(
                "UPDATE substances SET cas = ? WHERE canonical_name = ? AND cas IS NOT ?",
                (fix["cas"], name, fix["cas"]),
            )
            res["cas"] += cur.rowcount
        # `formula` exists because fixing a structure without fixing the formula
        # leaves the row half-corrected and the MASS wrong: a corrected
        # theobromine SMILES beside the hydrochloride formula ships 216.63 g/mol
        # for a 180.16 compound.
        # molecular_weight is not settable directly — reconcile_formula_mass
        # derives it from this, so there is exactly one place a mass comes from.
        if fix.get("formula"):
            # NULL the mass with it. reconcile_formula_mass only *corrects* a
            # stored mass that is wrong by >2%, so a small correction would
            # leave the old value in place (Proscaline's C13H22NO3 → C13H21NO3
            # would keep 240.32 for a 239.31 compound, a 0.4% error). Nulling
            # routes it through that function's exact backfill arm instead.
            cur.execute(
                "UPDATE substances SET formula = ?, molecular_weight = NULL "
                "WHERE canonical_name = ? AND formula IS NOT ?",
                (fix["formula"], name, fix["formula"]),
            )
            res["formula"] += cur.rowcount
    con.commit()
    return res


def reject_unparseable_smiles(con) -> list[tuple[str, str]]:
    """NULL any stored SMILES that RDKit cannot parse, and report what was cut.

    A SMILES that does not parse is not a weaker structure — it is no structure
    at all, and it fails *silently* at every consumer: ``molecule_shapes`` skips
    it (so the Chemistry card draws nothing), the structural-duplicate pass
    can't key off it (so a real duplicate stays split), and formula/mass
    reconciliation has nothing to check against. Berberine's isoquinolinium
    nitrogen written as an aliphatic ``[N+]`` inside an aromatic ring system is
    the shape, invisible because every one of those consumers degrades quietly.

    Runs AFTER identifier reconciliation, so a curated correction gets its
    chance first and only genuinely-broken strings are dropped. Corrections live
    in ``data/sources/identifier-corrections-manual.json``; this function is the
    backstop that makes a missing correction loud instead of invisible.
    """
    try:
        from rdkit import Chem, RDLogger
    except ImportError:  # pragma: no cover - rdkit is a hard dep via molecule_shapes
        print("  unparseable-SMILES gate: rdkit unavailable, skipped", file=sys.stderr)
        return []
    RDLogger.DisableLog("rdApp.*")
    cur = con.cursor()
    bad: list[tuple[str, str]] = []
    for sid, name, smiles in cur.execute(
        "SELECT id, canonical_name, smiles FROM substances WHERE smiles IS NOT NULL AND smiles <> ''"
    ).fetchall():
        try:
            mol = Chem.MolFromSmiles(smiles)
        except Exception:
            mol = None
        if mol is None:
            bad.append((name, smiles))
            cur.execute("UPDATE substances SET smiles = NULL WHERE id = ?", (sid,))
    con.commit()
    return bad


# Counter-ions a pharmaceutical salt is actually made of, as element→count maps.
# Used to decide whether "stored formula minus structure formula" is a SALT or
# just a discrepancy. `is_clean_desalt` is deliberately looser than this — it
# guards a PubChem-CID lookup where an authority already vouched for the free
# base, so "nitrogen-free and no foreign elements" is enough there. As the SOLE
# arbiter it is not: a missing methyl (Dichloropane, CH2) and a missing H2
# (4-HO-MCPT) both pass it, and neither is a salt. Requiring the delta to BE a
# counter-ion, at a small whole-number stoichiometry, rejects both.
_COUNTER_IONS: dict[str, dict[str, int]] = {
    "HCl": {"H": 1, "Cl": 1},
    "HBr": {"H": 1, "Br": 1},
    "HI": {"H": 1, "I": 1},
    "HF": {"H": 1, "F": 1},
    "H2SO4": {"H": 2, "S": 1, "O": 4},
    "H3PO4": {"H": 3, "P": 1, "O": 4},
    "HNO3": {"H": 1, "N": 1, "O": 3},
    "tartrate": {"C": 4, "H": 6, "O": 6},
    "fumarate/maleate": {"C": 4, "H": 4, "O": 4},
    "succinate": {"C": 4, "H": 6, "O": 4},
    "citrate": {"C": 6, "H": 8, "O": 7},
    "oxalate": {"C": 2, "H": 2, "O": 4},
    "acetate": {"C": 2, "H": 4, "O": 2},
    "mesylate": {"C": 1, "H": 4, "O": 3, "S": 1},
    "tosylate": {"C": 7, "H": 8, "O": 3, "S": 1},
    "besylate": {"C": 6, "H": 6, "O": 3, "S": 1},
    "water": {"H": 2, "O": 1},
    "sodium": {"Na": 1},
    "potassium": {"K": 1},
}


def counterion_delta(structure_formula: str | None, stored_formula: str | None) -> str | None:
    """Name the counter-ion when ``stored`` is ``structure`` plus a salt, else None.

    Returns e.g. ``"HCl"`` / ``"2x HCl"`` / ``"tartrate"``. A delta that is not a
    whole multiple (1-3x) of a known counter-ion returns None, which is how a
    lost methyl or a lost H2 gets routed to the conflict list instead of being
    silently written over a formula that was right.
    """
    structure = parse_formula(structure_formula)
    stored = parse_formula(stored_formula)
    if not structure or not stored:
        return None
    delta: dict[str, int] = {}
    for element in set(structure) | set(stored):
        diff = stored.get(element, 0) - structure.get(element, 0)
        if diff < 0:
            return None  # the structure has atoms the "salt" lacks — not a salt
        if diff:
            delta[element] = diff
    if not delta:
        return None
    for label, ion in _COUNTER_IONS.items():
        for multiple in (1, 2, 3):
            if delta == {el: count * multiple for el, count in ion.items()}:
                return label if multiple == 1 else f"{multiple}x {label}"
    return None


def normalize_protonation_smiles(con) -> list[tuple[str, str, str]]:
    """Rewrite SMILES that carry a **bare proton as its own component**.

    Upstream hands us salts as ``[Cl-].<base>.[H+]`` and acids as
    ``<anion>.[H+]`` — a free H⁺ floating beside the molecule instead of a
    protonated heteroatom. It is a real malformation: the Chemistry card draws
    the stray proton, and it is why the salt rows' structural keys read oddly.

    The fix is an InChI round-trip, which re-seats the proton canonically. That
    is **identity-preserving by construction** — InChI models protonation in its
    own layer, so the round-tripped molecule has a *byte-identical* InChIKey and
    the same molecular formula. A row whose key would move is skipped and
    reported rather than changed, so a surprise can't silently re-key a
    substance.

    Deliberately NOT a desalting pass. Stripping counterions looks tempting here
    and is wrong: `Nabiximols` is a 1:1 THC/CBD mixture, `Tuinal` is
    amobarbital + secobarbital, and lithium citrate's metal *is* the drug — a
    "parent fragment" rule silently halves all three.
    """
    try:
        from rdkit import Chem, RDLogger
        from rdkit.Chem.inchi import MolFromInchi, MolToInchi, MolToInchiKey
    except ImportError:  # pragma: no cover - rdkit is a hard dep via molecule_shapes
        print("  protonation normalize: rdkit unavailable, skipped", file=sys.stderr)
        return []
    RDLogger.DisableLog("rdApp.*")
    cur = con.cursor()
    changed: list[tuple[str, str, str]] = []
    for sid, name, smiles in cur.execute(
        "SELECT id, canonical_name, smiles FROM substances "
        "WHERE smiles IS NOT NULL AND smiles <> ''"
    ).fetchall():
        # Component-level test: a bare proton is its OWN fragment. Substring
        # matching would also catch legitimate charged atoms (berberine's [N+]).
        if not any(part in ("[H+]", "[H-]") for part in smiles.split(".")):
            continue
        mol = Chem.MolFromSmiles(smiles)
        if mol is None:
            continue
        try:
            before = MolToInchiKey(mol)
            roundtrip = MolFromInchi(MolToInchi(mol))
        except Exception:
            continue
        if roundtrip is None:
            continue
        if MolToInchiKey(roundtrip) != before:
            print(f"  protonation normalize SKIPPED (key would move): {name}", file=sys.stderr)
            continue
        new = Chem.MolToSmiles(roundtrip)
        if new == smiles:
            continue
        cur.execute("UPDATE substances SET smiles = ? WHERE id = ?", (new, sid))
        changed.append((name, smiles, new))
    con.commit()
    return changed


def reconcile_formula_from_structure(con) -> dict[str, list[tuple[str, str, str]]]:
    """Rewrite ``formula`` from the SMILES wherever the InChIKey corroborates it.

    The failure this closes: **a hydrochloride formula sitting on a free-base
    structure**: theobromine as ``C7H9ClN4O2`` (MW 216.63) beside a neutral
    theobromine SMILES, where the real compound is ``C7H8N4O2``, 180.16.
    Ephedrine, α-PVP and Methadone arrive in the same shape. It is not cosmetic:
    ``reconcile_formula_mass`` derives ``molecular_weight`` **from the formula**,
    and that mass is what ``PKModel.concentrationMolar`` divides by, so a salt
    formula puts every molar concentration ~15-20% low.

    ``apply_pubchem_freebase`` already fixes this class *when the CID is in the
    committed PubChem snapshot*. This is the offline complement: the structure we
    already ship, arbitrated by the identifier we already ship.

    **"Structure and identifier agree" is NOT sufficient to overrule the
    formula**: assuming it makes the data worse. When a SMILES and an InChIKey come from the same bad source
    they corroborate each *other* while both being wrong for the compound named
    on the row, and then the formula is the only independent witness left:
    RTI-55 is the **iodo** compound (``C16H20INO2``) beside a fluoro SMILES;
    Tianeptine's corrected SMILES is missing a ring nitrogen; Dichloropane's is
    missing a methyl. In all three the formula was right and the structure wrong.

    So this only fires on the two cases where nothing can be destroyed:

    1. **Backfill** — the row has no formula at all. Writing one cannot lose
       information, and some rows arrive without one.
    2. **Clean desalt** — the stored formula is exactly the structure's formula
       plus a nitrogen-free counter-ion, per ``is_clean_desalt``. That is the
       salt-on-free-base defect and nothing else: an I→F swap, a lost nitrogen
       and a lost methyl are all rejected by that guard.

    Everything else is **reported, not rewritten** — a genuine three-way
    disagreement is an editorial question, and the returned ``conflicts`` list is
    the worklist. Runs BEFORE ``reconcile_formula_mass`` so a corrected formula
    drives the mass.
    """
    try:
        from rdkit import Chem, RDLogger
        from rdkit.Chem.inchi import MolToInchiKey
        from rdkit.Chem.rdMolDescriptors import CalcMolFormula
    except ImportError:  # pragma: no cover - rdkit is a hard dep via molecule_shapes
        print("  formula-from-structure: rdkit unavailable, skipped", file=sys.stderr)
        return []
    RDLogger.DisableLog("rdApp.*")
    cur = con.cursor()
    filled: list[tuple[str, str, str]] = []
    desalted: list[tuple[str, str, str]] = []
    conflicts: list[tuple[str, str, str]] = []
    for sid, name, smiles, inchikey, formula in cur.execute(
        "SELECT id, canonical_name, smiles, inchikey, formula FROM substances "
        "WHERE smiles IS NOT NULL AND smiles <> '' AND inchikey IS NOT NULL"
    ).fetchall():
        mol = Chem.MolFromSmiles(smiles)
        if mol is None:
            continue
        try:
            calc_key = MolToInchiKey(mol)
            calc_formula = CalcMolFormula(mol)
        except Exception:
            continue
        if not calc_key or calc_key.split("-")[0] != inchikey.split("-")[0]:
            continue  # structure and identifier disagree — not ours to arbitrate
        if parse_formula(calc_formula) == parse_formula(formula):
            continue  # charge-suffix spelling differences are not a change
        if not formula:
            bucket, note = filled, ""
        elif (ion := counterion_delta(calc_formula, formula)) is not None:
            bucket, note = desalted, f" (−{ion})"
        else:
            conflicts.append((name, formula, calc_formula))
            continue
        # Mass goes with the formula — see the note in apply_identifier_reconciliation:
        # reconcile_formula_mass only overrides a stored mass that is >2% wrong, so a
        # corrected formula must hand it a blank to fill rather than a near-miss.
        cur.execute(
            "UPDATE substances SET formula = ?, molecular_weight = NULL WHERE id = ?",
            (calc_formula, sid),
        )
        bucket.append((name, (formula or "(none)") + note, calc_formula))
    con.commit()
    return {"filled": filled, "desalted": desalted, "conflicts": conflicts}


def apply_pubchem_cids(con, mapping: dict) -> dict:
    """Fill ``pubchem_cid`` for substances that have an InChIKey but no CID,
    keyed by InChIKey from the ``data/sources/pubchem-cids.json`` snapshot
    (``{inchikey: {cid, formula}}``; refresh via ``fetch_pubchem_cids.py``).

    The CID was resolved *from* the substance's own InChIKey, so it is
    CID↔InChIKey-consistent by construction. **But that only helps if the stored
    InChIKey is itself right** — a slice of upstream keys are corrupt (point at an
    unrelated compound), so a faithful resolve yields a wrong CID. Guard exactly
    like ``apply_pubchem_freebase``: accept the CID only when PubChem's formula
    for it matches the substance's stored formula (equal, or a clean salt→free-
    base desalt). A corrupt key fails this because its stored formula is right
    while the wrong-CID formula differs and isn't a salt of it. When the stored
    formula is NULL we can't verify, so we skip (a wrong CID is worse than none).

    COALESCE-only: never overwrites an existing CID (those are audited/curated).
    Runs before ``apply_identifier_corrections`` so a known-wrong resolved CID can
    still be corrected, and before ``apply_pubchem_freebase`` so the verified CID
    drives the formula lookup. Returns counts + the rejected (mismatch) list."""
    if not mapping:
        return {"filled": 0, "skipped_unverifiable": 0, "rejected": []}
    cur = con.cursor()
    by_ik = {
        ik: row[0]
        for ik, row in (
            (
                ik,
                cur.execute(
                    "SELECT formula FROM substances WHERE inchikey = ? AND pubchem_cid IS NULL",
                    (ik,),
                ).fetchone(),
            )
            for ik in mapping
        )
        if row is not None
    }
    filled = skipped = 0
    rejected: list[str] = []
    for ik, entry in mapping.items():
        if ik not in by_ik:
            continue  # no NULL-CID substance carries this key
        cid = entry["cid"] if isinstance(entry, dict) else entry
        pubchem_formula = entry.get("formula") if isinstance(entry, dict) else None
        stored_formula = by_ik[ik]
        if stored_formula is None:
            skipped += 1
            continue
        if not (
            parse_formula(pubchem_formula) == parse_formula(stored_formula)
            or is_clean_desalt(pubchem_formula, stored_formula)
        ):
            rejected.append(f"{ik} cid={cid} stored={stored_formula} pubchem={pubchem_formula}")
            continue
        cur.execute(
            "UPDATE substances SET pubchem_cid = ? WHERE inchikey = ? AND pubchem_cid IS NULL",
            (cid, ik),
        )
        filled += cur.rowcount
    con.commit()
    return {"filled": filled, "skipped_unverifiable": skipped, "rejected": rejected}


def apply_identifier_corrections(con, props: dict | None = None) -> dict:
    """Overwrite verified-wrong pubchem_cid / inchikey values (see
    ``IDENTIFIER_CORRECTIONS``). Runs before ``apply_pubchem_freebase`` so the
    corrected CID drives the free-base formula lookup. When ``props`` (the
    PubChem snapshot) is given, a CID correction also adopts that CID's
    formula/MW — the CID was hand-verified, so PubChem is authoritative (fixes
    stale stored formulae the desalt guard would otherwise refuse). Returns
    {name: change}."""
    cur = con.cursor()
    changed: dict[str, str] = {}
    for name, fix in IDENTIFIER_CORRECTIONS.items():
        row = cur.execute(
            "SELECT id, pubchem_cid, inchikey FROM substances WHERE canonical_name = ?", (name,)
        ).fetchone()
        if not row:
            continue
        sid, old_cid, old_ik = row
        if "cid" in fix and fix["cid"] != old_cid:
            cur.execute("UPDATE substances SET pubchem_cid = ? WHERE id = ?", (fix["cid"], sid))
            changed[name] = f"cid {old_cid}→{fix['cid']}"
            prop = (props or {}).get(str(fix["cid"])) if fix["cid"] is not None else None
            if prop and prop.get("formula"):
                cur.execute(
                    "UPDATE substances SET formula = ?, molecular_weight = ? WHERE id = ?",
                    (prop["formula"], prop.get("molecular_weight"), sid),
                )
                changed[name] += f", formula→{prop['formula']}"
        if "inchikey" in fix and fix["inchikey"] != old_ik:
            cur.execute("UPDATE substances SET inchikey = ? WHERE id = ?", (fix["inchikey"], sid))
            changed[name] = (
                changed.get(name, "") + f" inchikey {old_ik}→{fix['inchikey']}"
            ).strip()
        # SMILES correction (presence-based, so an explicit null clears a bogus
        # structure — e.g. nulling a plant row that carried a single molecule's key).
        if "smiles" in fix:
            cur.execute("UPDATE substances SET smiles = ? WHERE id = ?", (fix["smiles"], sid))
            changed[name] = (changed.get(name, "") + " smiles→corrected").strip()
        if "formula" in fix:
            cur.execute("UPDATE substances SET formula = ? WHERE id = ?", (fix["formula"], sid))
            changed[name] = (changed.get(name, "") + f" formula→{fix['formula']}").strip()
        if "molecular_weight" in fix:
            # Pin the canonical PubChem MW for a formula correction whose CID is not in the offline
            # snapshots (so reconcile_formula_mass's own atomic-table value doesn't drift the last
            # digit vs the substance's isomers). Survives reconcile — the recomputed mass is within
            # its 2% tolerance, so the pinned value stands.
            cur.execute(
                "UPDATE substances SET molecular_weight = ? WHERE id = ?",
                (fix["molecular_weight"], sid),
            )
            changed[name] = (changed.get(name, "") + f" mw→{fix['molecular_weight']}").strip()
    con.commit()
    return changed


def apply_pubchem_freebase(con, props: dict) -> dict:
    """Set ``formula``/``molecular_weight`` from PubChem, keyed by ``pubchem_cid``.

    The identifier audit corrected every CID↔InChIKey mismatch, so **a substance
    that has both a CID and an InChIKey has a verified-consistent structure** —
    PubChem's formula/MW for that CID is authoritative. One rule then covers fill
    (was null), desalt (salt→free base), and stale-formula fix.

    A substance with a CID but **no InChIKey** can't be verified that way, so it
    stays conservative: apply only a clean desalt (``is_clean_desalt``); never
    fill from an unverifiable CID (some are wrong — GHK→C30H50, peptide→fragment)."""
    cur = con.cursor()
    rows = cur.execute(
        "SELECT id, canonical_name, pubchem_cid, formula, molecular_weight, inchikey "
        "FROM substances WHERE pubchem_cid IS NOT NULL"
    ).fetchall()
    trusted: list[str] = []  # CID verified by InChIKey → PubChem wins
    desalted: list[str] = []  # no InChIKey → clean desalt only
    flagged: list[str] = []
    unverified_no_formula = 0

    def write(sid, formula, mw):
        cur.execute(
            "UPDATE substances SET formula = ?, molecular_weight = ? WHERE id = ?",
            (formula, mw, sid),
        )

    for sid, name, cid, formula, _mw, inchikey in rows:
        prop = props.get(str(cid))
        if not prop or not prop.get("formula"):
            continue
        new_formula, new_mw = prop["formula"], prop.get("molecular_weight")
        if parse_formula(new_formula) == parse_formula(formula):
            continue  # already correct
        if inchikey:
            write(sid, new_formula, new_mw)
            trusted.append(name)
        elif formula is None:
            unverified_no_formula += 1  # can't verify an unmatched CID — leave null
        elif is_clean_desalt(new_formula, formula):
            write(sid, new_formula, new_mw)
            desalted.append(name)
        else:
            flagged.append(f"{name}({cid}): {formula}→{new_formula}")
    con.commit()
    return {
        "trusted": len(trusted),
        "desalted": len(desalted),
        "flagged": flagged,
        "unverified_no_formula": unverified_no_formula,
        "names": sorted(trusted + desalted),
    }


def reconcile_formula_mass(con, tolerance: float = 0.1) -> dict:
    """Recompute ``molecular_weight`` from ``formula`` — *backfilling* a missing
    mass and *correcting* a stored one that disagrees by more than ``tolerance``
    **daltons** (0.1 Da — a rounding epsilon, not a judgement call).

    A formula has exactly one molecular weight, so:

    - a row with a formula but **no** stored mass should get one (e.g. Diazepam
      C16H13ClN2O → 284.74): upstream ships some rows with a formula and a null
      MW, and the tolerance/occupancy pipeline needs a molar mass; and
    - a stored mass that **doesn't match** the formula is wrong — almost always a
      *salt* mass left on a *free-base* formula (amphetamine C9H13N tagged 368.5
      sulfate; MDMA C11H15NO2 tagged 229.71 HCl), because ``apply_pubchem_freebase``
      skips the MW when the formula already matches PubChem.

    Both recompute from the formula itself, so it's source-independent. Rows whose
    formula contains an element we don't weigh (peptide 3-letter codes) are left
    untouched. Returns the per-substance changes.

    The threshold is **absolute**. A relative 2% is a wide berth for a quantity
    that is a pure function of the formula: Bretazenil's 420.29 against a 418.29
    formula and 4-D's 214.24 against 211.26 both pass it. Upstream disagreements
    are rounding (278.3 vs 278.36); a whole dalton is a different compound."""
    cur = con.cursor()
    changed: list[str] = []
    filled: list[str] = []
    for sid, name, formula, mw in cur.execute(
        "SELECT id, canonical_name, formula, molecular_weight FROM substances "
        "WHERE formula IS NOT NULL"
    ).fetchall():
        computed = formula_mass(formula)
        if computed is None or computed <= 0:
            continue
        if mw is None:
            cur.execute("UPDATE substances SET molecular_weight = ? WHERE id = ?", (computed, sid))
            filled.append(f"{name}: ∅→{computed} ({formula})")
        elif abs(mw - computed) > tolerance:
            cur.execute("UPDATE substances SET molecular_weight = ? WHERE id = ?", (computed, sid))
            changed.append(f"{name}: {mw}→{computed} ({formula})")
    con.commit()
    return {
        "changed": len(changed),
        "filled": len(filled),
        "names": changed,
        "filled_names": filled,
    }


def dedup_pk_routes(con) -> dict:
    """Drop exact-duplicate ``pk_routes`` rows — same substance, route, source,
    every numeric, citation, and confidence grade (alprazolam ingested five
    identical "oral F 85%" rows). Keeps the lowest id of each identical group.
    ``confidence`` is part of the key so a graded flagship row is never collapsed
    into an otherwise-identical un-graded row (which would strip its grade).
    Returns the drop count."""
    cur = con.cursor()
    before = cur.execute("SELECT COUNT(*) FROM pk_routes").fetchone()[0]
    cur.execute("""
        DELETE FROM pk_routes WHERE id NOT IN (
            SELECT MIN(id) FROM pk_routes
            GROUP BY substance_id, route, source_id,
                     IFNULL(bioavailability_pct,''), IFNULL(cmax_ng_per_ml,''),
                     IFNULL(tmax_min,''), IFNULL(auc_0_inf_ng_h_per_ml,''),
                     IFNULL(half_life_min,''), IFNULL(vd_l_per_kg,''),
                     IFNULL(clearance_ml_per_min_per_kg,''), IFNULL(protein_binding_pct,''),
                     IFNULL(dose_in_study_mg,''), IFNULL(subject_n,''),
                     IFNULL(demographics,''), IFNULL(species,''), IFNULL(citation_id,''),
                     IFNULL(confidence,''), IFNULL(notes,'')
        )
    """)
    con.commit()
    return {"dropped": before - cur.execute("SELECT COUNT(*) FROM pk_routes").fetchone()[0]}


#: Preparations whose pharmacology is measured on a molecule the library carries
#: separately — mirrors `ActiveIngredient.map` on the Swift side. A binding row
#: filed under the preparation is a false attribution (every "cannabis" Kᵢ was
#: assayed on Δ9-THC) and draws the same molecule twice on every comparison, so
#: the build rejects one rather than letting a curated mechanism reintroduce it.
ACTIVE_INGREDIENT_PROXIES = {"cannabis": "THC"}


def grade_ordinal_only_bindings(con) -> dict:
    """Grade a binding that carries no absolute affinity number as LOW.

    ``ConfidenceTier.low`` is defined as "sparse binding data — ordinal
    affinity only, no reliable absolute number", which a row either satisfies
    or does not; reading it off the row restates the definition rather than
    judging the evidence.

    HIGH and MEDIUM are deliberately **not** derived. Tried against the 209
    hand-graded rows, the obvious rule (absolute number + primary citation =
    HIGH) called 63 curator-graded MEDIUM rows and 2 LOW ones HIGH: the curator
    weighs assay quality, species and replication, none of which the row
    encodes. An over-grade is worse than a blank, so those stay NULL until
    someone reads the evidence.
    """
    cur = con.execute(
        "UPDATE bindings SET confidence='LOW' WHERE confidence IS NULL"
        " AND affinity_tier IS NOT NULL"
        " AND ki_nm IS NULL AND kd_nm IS NULL AND ec50_nm IS NULL AND ic50_nm IS NULL"
    )
    graded = cur.rowcount
    pct = con.execute(
        "SELECT ROUND(100.0 * SUM(confidence IS NOT NULL) / COUNT(*)) FROM bindings"
    ).fetchone()[0]
    return {"graded_low": graded, "coverage_pct": pct}


def enforce_us_english(con) -> dict:
    """British spellings in every shipped text column, replaced.

    A sweep over the built DB rather than a filter at each ingest site, for the
    same reason `enforce_voice_rule` is one: the prose arrives from four sources
    through paths that keep being added, and a filter has to be remembered on
    every new one. Most of these are PsychonautWiki's; two were ours.
    """
    cur = con.cursor()
    tables = [
        r[0]
        for r in cur.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'"
        )
    ]
    # Identifier columns are names, not prose: a compound really is called
    # "Aluminium hydroxide" in some registries, and rewriting an InChIKey or a
    # SMILES would corrupt it.
    skip = {
        ("substances", "iupac_name"),
        ("substances", "smiles"),
        ("substances", "inchikey"),
        ("substances", "formula"),
        ("substances", "canonical_name"),
        ("substances", "normalized_name"),
        ("aliases", "alias"),
        ("aliases", "alias_normalized"),
        ("citations", "url"),
        ("citations", "doi"),
        ("molecule_shapes", "atoms_json"),
        ("molecule_shapes", "bonds_json"),
    }
    # The SubFxOnEx ontology ships verbatim (LGPL-2.1, and a note's descriptor
    # search matches the release's own normalized labels) — never rewrite it.
    verbatim_tables = {
        "subjective_effect_concepts",
        "subjective_effect_concept_aliases",
        # Hash-bound source quotations and field names must remain exact.
        "drug_community_timelines",
        "drug_community_dose_references",
        # Third-party published blog articles bundled verbatim with permission.
        "nervewing_articles",
    }
    rewritten = 0
    for table in tables:
        if table in verbatim_tables:
            continue
        columns = [
            r[1]
            for r in cur.execute(f'PRAGMA table_info("{table}")')
            if ("TEXT" in (r[2] or "").upper() or "CHAR" in (r[2] or "").upper())
            and (table, r[1]) not in skip
        ]
        for column in columns:
            rows = cur.execute(
                f'SELECT rowid, "{column}" FROM "{table}" WHERE "{column}" IS NOT NULL'
            ).fetchall()
            for rowid, value in rows:
                fixed = americanize(value)
                if fixed != value:
                    cur.execute(
                        f'UPDATE "{table}" SET "{column}" = ? WHERE rowid = ?', (fixed, rowid)
                    )
                    rewritten += 1
    return {"rewritten": rewritten}


def enforce_voice_rule(con) -> dict:
    """Repair the banned phrase in every shipped text column, then assert none
    survived.

    A sweep over the built DB rather than a filter at each of the two dozen
    ingest sites: the phrase arrives from four sources through paths that keep
    being added, and a filter has to be remembered on every new one. The sweep
    cannot be forgotten, and the assertion after it means a form the rewrite
    table does not cover fails the build instead of shipping.
    """
    cur = con.cursor()
    tables = [
        r[0]
        for r in cur.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'"
        )
        # Quoted evidence and verbatim third-party articles are not authored app prose.
        if r[0]
        not in {
            "drug_community_timelines",
            "drug_community_dose_references",
            "nervewing_articles",
        }
    ]
    rewritten = 0
    for table in tables:
        columns = [
            r[1]
            for r in cur.execute(f'PRAGMA table_info("{table}")')
            if "TEXT" in (r[2] or "").upper() or "CHAR" in (r[2] or "").upper()
        ]
        for column in columns:
            rows = cur.execute(
                f'SELECT rowid, "{column}" FROM "{table}" '
                f"WHERE \"{column}\" LIKE '%harm%reduction%' COLLATE NOCASE"
            ).fetchall()
            for rowid, value in rows:
                fixed = enforce_voice(value)
                if fixed != value:
                    cur.execute(
                        f'UPDATE "{table}" SET "{column}" = ? WHERE rowid = ?', (fixed, rowid)
                    )
                    rewritten += 1

    survivors: list[str] = []
    for table in tables:
        columns = [
            r[1]
            for r in cur.execute(f'PRAGMA table_info("{table}")')
            if "TEXT" in (r[2] or "").upper() or "CHAR" in (r[2] or "").upper()
        ]
        for column in columns:
            for (value,) in cur.execute(
                f'SELECT "{column}" FROM "{table}" '
                f"WHERE \"{column}\" LIKE '%harm%reduction%' COLLATE NOCASE"
            ):
                if value and BANNED_PHRASE.search(value):
                    survivors.append(f"{table}.{column}: {value[:110]}")
    if survivors:
        raise SystemExit(
            "The voice rule's banned phrase survived in "
            f"{len(survivors)} string(s) — add a form to _VOICE_REWRITES in "
            "pipeline/build/prose.py:\n  " + "\n  ".join(survivors[:8])
        )
    return {"rewritten": rewritten}


def assert_preparations_borrow_their_pharmacology(con) -> None:
    cur = con.cursor()
    for preparation, molecule in ACTIVE_INGREDIENT_PROXIES.items():
        rows = cur.execute(
            """
            SELECT b.target, src.slug
              FROM bindings b
              JOIN substances s ON s.id = b.substance_id
              JOIN sources src ON src.id = b.source_id
             WHERE LOWER(s.canonical_name) = ?
            """,
            (preparation,),
        ).fetchall()
        if rows:
            listing = ", ".join(f"{t} ({slug})" for t, slug in rows)
            raise SystemExit(
                f"{preparation} carries binding rows of its own: {listing}. Its "
                f"pharmacology belongs to {molecule} and is read through "
                f"ActiveIngredient — remove the `bindings` from its curated entry."
            )


def assert_effects_are_readable_in_english(con) -> dict:
    """Every substance with Chinese subjective effects must have some that an
    English reader can be shown.

    Rows are stored per language, so a Chinese-only source leaves the English
    Effects section empty, silently, because the resolver refuses to print Han
    and there is nothing else. The `vocab_id` bridge fills it, and this asserts
    the bridge reaches every such substance: an unbridgeable name is fine, a
    substance with *no* bridgeable name is not.
    """
    cur = con.cursor()
    stranded = cur.execute(
        """
        SELECT s.canonical_name,
               (SELECT COUNT(*) FROM subjective_effects e
                 WHERE e.substance_id = s.id AND e.language LIKE 'zh%')
          FROM substances s
         WHERE EXISTS (SELECT 1 FROM subjective_effects e
                        WHERE e.substance_id = s.id AND e.language LIKE 'zh%')
           AND NOT EXISTS (SELECT 1 FROM subjective_effects e2
                            WHERE e2.substance_id = s.id
                              AND (e2.language IN ('en', 'und') OR e2.vocab_id IS NOT NULL))
         ORDER BY 2 DESC
        """
    ).fetchall()
    if stranded:
        listing = ", ".join(f"{name} ({n})" for name, n in stranded[:10])
        raise SystemExit(
            f"{len(stranded)} substance(s) have Chinese subjective effects and none an "
            f"English reader can see: {listing}. Add the missing names to "
            f"`aliases` in pipeline/build/effect_vocab_zh.json, or to `non_effects` "
            f"if they are headings rather than effects."
        )
    cur.execute("SELECT COUNT(*), SUM(vocab_id IS NOT NULL) FROM subjective_effects")
    total, bridged = cur.fetchone()
    return {"rows": total or 0, "bridged": bridged or 0}


def isomer_label_tokens() -> dict[str, dict[str, str]]:
    """Family parent (normalised) -> {name a single isomer goes by: that isomer}.

    Read from ``data/curated/isomer-families.json``: each variant's own name,
    display name, brands and synonyms. A product label that names one of these
    describes the isomer, never the racemate."""
    path = CURATED_DIR.parent / "isomer-families.json"
    if not path.exists():
        return {}
    out: dict[str, dict[str, str]] = {}
    for family in json.loads(path.read_text()).get("families", []):
        tokens = out.setdefault(normalise(family["parent"]), {})
        for variant in family.get("variants", []):
            names = [variant.get("name"), variant.get("displayName")]
            names += variant.get("brands") or []
            names += variant.get("synonyms") or []
            for name in names:
                if name:
                    tokens[normalise(name)] = variant["name"]
    return out


def medtap_isomer_label(entry: dict, tokens: dict[str, dict[str, str]] | None = None) -> str | None:
    """The single isomer a MedTAP label is about when its substance is a racemic
    family parent, else None.

    MedTAP files a label under the molecule's base name, so Lunesta
    (eszopiclone) arrives as Zopiclone and a dexmethylphenidate label as
    Methylphenidate. The product name says which molecule the label measured:
    it is matched word for word against the isomer's names."""
    tokens = isomer_label_tokens() if tokens is None else tokens
    family = tokens.get(normalise(entry.get("substance") or ""))
    product = normalise(entry.get("brand") or "")
    if not family or not product:
        return None
    for token, variant in family.items():
        if re.search(rf"(?<![0-9a-z]){re.escape(token)}(?![0-9a-z])", product):
            return variant
    return None


def ingest_medtap_pk(build, path: Path) -> dict:
    """The reviewed FDA-label PK sidecar into `half_lives` and `pk_routes`.

    Written once by pipeline/fetch/brushers/medtap_pk.py and committed, so the
    build reads numbers a reviewer has seen rather than parsing label prose. The
    generator already refused combination products, values attributed to another
    ingredient, anything its strict parser could not read cleanly, and every
    half-life a second source disagrees with — see its docstring for why each of
    those is a refusal and not a merge.

    Half-life is per-source, so a `medtap` value does not displace a curated or
    peer-reviewed one: it fills a gap, and loses the moment a better source has
    a row. Protein binding and Vd attach to the oral route, which is what a
    label describes unless it says otherwise.
    """
    if not path.exists():
        return {
            "half_lives": 0,
            "pk_routes": 0,
            "unresolved": 0,
            "adjudicated_out": 0,
            "isomer_labels": [],
        }
    payload = json.loads(path.read_text())
    # Substances adjudicated as having no honest single half-life — a prodrug
    # whose label reports its metabolites' decay, an ester depot, a botanical
    # mixture. The label's number for those is precisely the one the
    # adjudication examined and rejected, so it must not come back in through
    # a different door.
    adjudications = json.loads((REPO / "data/curated/drugbank-adjudications.json").read_text())
    unresolvable = {
        normalise(entry["substance"]) for entry in adjudications.get("half_life_unresolvable", [])
    }
    written = {
        "half_lives": 0,
        "pk_routes": 0,
        "unresolved": 0,
        "adjudicated_out": 0,
        "isomer_labels": [],
    }
    setid_map: dict[str, dict] = {}
    setids_path = REPO / "data/sources/medtap-setids.json"
    if setids_path.exists():
        setid_map = json.loads(setids_path.read_text())
    tokens = isomer_label_tokens()
    for entry in payload.get("entries") or []:
        sid = build.substance_ids.get(normalise(entry["substance"]))
        if sid is None:
            written["unresolved"] += 1
            continue
        # A label for one isomer (Lunesta, Zenzedi, escitalopram) measured that
        # isomer, and the isomer is folded into this parent at this point, so none of
        # its numbers may land on the racemate's row: dropped and reported.
        isomer = medtap_isomer_label(entry, tokens)
        if isomer is not None:
            written["isomer_labels"].append(
                f"{entry['substance']} <- {entry.get('brand')} ({isomer})"
            )
            continue
        # The label is the citation; prefer the exact resolved DailyMed SPL
        # setid when known, falling back to the NDC search URL for discontinued
        # labels no longer indexed on DailyMed.
        citation_id = None
        if entry.get("ndc"):
            ndc_str = str(entry["ndc"])
            resolved = setid_map.get(ndc_str)
            if resolved and resolved.get("setid"):
                citation_id = build.cite(
                    "https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid="
                    + str(resolved["setid"]).lower()
                )
            else:
                citation_id = build.cite(
                    "https://dailymed.nlm.nih.gov/dailymed/search.cfm?labeltype=all&query="
                    + ndc_str
                )
        minutes = entry.get("half_life_minutes")
        if minutes and normalise(entry["substance"]) in unresolvable:
            written["adjudicated_out"] += 1
            minutes = None
        if minutes:
            try:
                build.cur.execute(
                    "INSERT INTO half_lives(substance_id, source_id, half_life_minutes, notes, "
                    "citation_id) VALUES (?, ?, ?, ?, ?)",
                    (
                        sid,
                        build.source_ids["medtap"],
                        minutes,
                        entry.get("half_life_label"),
                        citation_id,
                    ),
                )
                written["half_lives"] += 1
            except sqlite3.IntegrityError:
                pass
        protein_binding = entry.get("protein_binding_pct")
        vd = entry.get("vd_l_per_kg")
        if protein_binding is None and vd is None:
            continue
        build.cur.execute(
            "INSERT INTO pk_routes(substance_id, route, source_id, protein_binding_pct, "
            "vd_l_per_kg, species, citation_id, notes) "
            "VALUES (?, 'oral', ?, ?, ?, 'human', ?, ?)",
            (
                sid,
                build.source_ids["medtap"],
                protein_binding,
                vd,
                citation_id,
                entry.get("protein_binding_label") or entry.get("vd_label"),
            ),
        )
        written["pk_routes"] += 1
    return written


#: `BindingAction` in Piru/Domain/Substance.swift. A value outside this set is
#: not decoded by the app: `BindingAction(rawValue:)` returns nil and the row
#: renders as an unlabeled affinity, so "weak agonist / partial agonist" would
#: say nothing at all on screen.
BINDING_ACTIONS = {
    "agonist",
    "partialAgonist",
    "antagonist",
    "inverseAgonist",
    "positiveAllostericModulator",
    "negativeAllostericModulator",
    "reuptakeInhibitor",
    "releasingAgent",
    "enzymeInhibitor",
    "channelBlocker",
    "modulator",
}

#: Prose forms the research passes wrote, and the enum each is. The qualifier
#: they carry is not lost — it moves to `notes`, which the app renders.
_BINDING_ACTION_ALIASES = {
    "weak agonist": "agonist",
    "weak agonist / partial agonist": "partialAgonist",
    "partial agonist": "partialAgonist",
    "full agonist": "agonist",
    "inverse agonist": "inverseAgonist",
    "reuptake inhibitor": "reuptakeInhibitor",
    "releasing agent": "releasingAgent",
    "enzyme inhibitor": "enzymeInhibitor",
    "channel blocker": "channelBlocker",
    "blocker": "channelBlocker",
    # Acts through endogenous release rather than binding the receptor itself.
    # `agonist` would claim a binding nothing measured; `modulator` is the
    # honest weakest reading and the note carries the mechanism.
    "indirect agonist": "modulator",
}


def normalise_binding_action(raw: str | None) -> tuple[str, str | None]:
    """`(enum value, qualifier)` for an authored action.

    A trailing parenthetical is a qualifier, not part of the action:
    "reuptakeInhibitor (non-competitive)" is a reuptake inhibitor and a note.
    Returns the raw string unchanged when nothing matches, so the build gate
    below catches it rather than this quietly guessing.
    """
    text = (raw or "").strip()
    if not text:
        return "modulator", None
    if text in BINDING_ACTIONS:
        return text, None
    qualifier = None
    match = re.match(r"^(.*?)\s*\(([^()]+)\)\s*$", text)
    if match:
        text, qualifier = match.group(1).strip(), match.group(2).strip()
    if text in BINDING_ACTIONS:
        return text, qualifier
    lowered = text.lower()
    mapped = _BINDING_ACTION_ALIASES.get(lowered)
    if mapped is None:
        # A sentence that OPENS with a known action — "indirect agonist via
        # endogenous enkephalin release in the periaqueductal gray". The rest is
        # the mechanism, which the note keeps in full.
        for alias, target in sorted(_BINDING_ACTION_ALIASES.items(), key=lambda kv: -len(kv[0])):
            if lowered.startswith(alias + " "):
                mapped = target
                break
    if mapped:
        # The prose said more than the enum can, so the note keeps the WHOLE of
        # it — not the trailing parenthetical the split above happened to take,
        # which turned nitrous's mechanism into the single word "PAG".
        return mapped, (raw or "").strip()
    return (raw or "").strip(), None


def assert_binding_actions_are_decodable(con) -> None:
    """No `bindings.action` outside the app's enum."""
    rows = con.execute(
        "SELECT DISTINCT action FROM bindings WHERE action NOT IN ({})".format(
            ",".join("?" * len(BINDING_ACTIONS))
        ),
        sorted(BINDING_ACTIONS),
    ).fetchall()
    if rows:
        raise SystemExit(
            "bindings.action values the app cannot decode: "
            + ", ".join(repr(r[0]) for r in rows)
            + "\nAdd a form to _BINDING_ACTION_ALIASES in pipeline/build/sqlite.py, "
            "or correct the source row."
        )


def prune_class_memberships(con) -> dict:
    """Drop a class membership whose substance's own category contradicts the
    class's dominant one.

    The enrichment files tag comparison compounds with the class of the file
    they appear in, so 2C-B ships as an amphetamine-type monoamine releaser and
    nitrazepam as a serotonergic phenethylamine psychedelic. Both are false
    claims of exactly the kind a reference must not make, and neither is
    distinguishable from a real membership at the record level — the substance's
    resolved category is the independent check.

    A substance whose category is absent or 'Other' cannot disagree and is kept:
    that is the long tail, where the class is most of what is known.
    """
    cur = con.cursor()
    rows = cur.execute(
        """
        SELECT sc.class_context_id, cc.slug, sc.substance_id, s.canonical_name,
               (SELECT c.category FROM categories c
                  JOIN sources src ON src.id = c.source_id
                 WHERE c.substance_id = s.id
                 ORDER BY src.default_priority LIMIT 1)
          FROM substance_classes sc
          JOIN class_contexts cc ON cc.id = sc.class_context_id
          JOIN substances s ON s.id = sc.substance_id
        """
    ).fetchall()

    members: dict[int, list] = {}
    for class_id, slug, sid, name, category in rows:
        members.setdefault(class_id, []).append((slug, sid, name, category))

    dropped: list[str] = []
    for class_id, entries in members.items():
        tally = Counter(c for _, _, _, c in entries if c and c not in CLASS_UNJUDGEABLE_CATEGORIES)
        if not tally:
            continue
        dominant = tally.most_common(1)[0][0]
        for slug, sid, name, category in entries:
            if not category or category in CLASS_UNJUDGEABLE_CATEGORIES:
                continue
            if category == dominant or (dominant, category) in CLASS_COMPATIBLE_CATEGORIES:
                continue
            if (slug, normalise(name)) in CLASS_MEMBERSHIP_KEEP:
                continue
            cur.execute(
                "DELETE FROM substance_classes WHERE substance_id=? AND class_context_id=?",
                (sid, class_id),
            )
            dropped.append(f"{name} ({category}) out of {slug} [{dominant}]")
        # The dominant category is also what the class IS, which is what lets the
        # Library group its classes under the family a reader already browses.
        cur.execute("UPDATE class_contexts SET category=? WHERE id=?", (dominant, class_id))
    return {"dropped": len(dropped), "names": dropped}


def reject_transitive_pk_references(con) -> dict:
    """Enforce the derivation layer's SINGLE-HOP rule: a substance's
    ``pk_reference`` may point at a surrogate, but that surrogate must carry
    real PK — never *another* ``pk_reference``.

    A transitive pointer (A→B where B→C) would let borrowed kinetics chain
    arbitrarily far from any measurement, silently laundering a guess into a
    third substance. The Swift resolver already keeps a visited-set at read time,
    but we reject the cycle at build so the shipped DB is clean and the WARNING is
    visible in the build log. The offending pointer is NULLed (name + fields +
    confidence), leaving the substance simply PK-less (the honest state).

    Matches the reference name against canonical_name and aliases (normalised).
    Returns the dropped pointer descriptions."""
    cur = con.cursor()
    name_to_sid: dict[str, int] = {}
    for sid, cname in cur.execute("SELECT id, canonical_name FROM substances").fetchall():
        name_to_sid.setdefault(normalise(cname), sid)
    for sid, alias in cur.execute("SELECT substance_id, alias_normalized FROM aliases").fetchall():
        name_to_sid.setdefault(alias, sid)
    dropped: list[str] = []
    rows = cur.execute(
        "SELECT id, canonical_name, pk_reference_name FROM substances "
        "WHERE pk_reference_name IS NOT NULL"
    ).fetchall()
    for sid, cname, ref_name in rows:
        ref_sid = name_to_sid.get(normalise(ref_name))
        if ref_sid is None:
            print(
                f"WARNING: pk_reference '{cname}'→'{ref_name}' does not resolve to a "
                f"substance; dropping the pointer.",
                file=sys.stderr,
            )
            dropped.append(f"{cname}→{ref_name} (unresolved)")
            _null_pk_reference(cur, sid)
            continue
        ref_ref = cur.execute(
            "SELECT pk_reference_name FROM substances WHERE id=?", (ref_sid,)
        ).fetchone()
        if ref_ref and ref_ref[0]:
            print(
                f"WARNING: pk_reference '{cname}'→'{ref_name}' is transitive "
                f"('{ref_name}' itself references '{ref_ref[0]}'); single-hop only — "
                f"dropping the '{cname}' pointer.",
                file=sys.stderr,
            )
            dropped.append(f"{cname}→{ref_name} (transitive)")
            _null_pk_reference(cur, sid)
    con.commit()
    return {"dropped": len(dropped), "names": dropped}


def _null_pk_reference(cur, sid: int) -> None:
    cur.execute(
        "UPDATE substances SET pk_reference_name=NULL, pk_reference_fields=NULL, "
        "pk_reference_confidence=NULL WHERE id=?",
        (sid,),
    )


def reconcile_mp_bp(con) -> dict:
    """Null a ``boiling_point_c`` that sits below its own ``melting_point_c``.

    A boiling point below the melting point is physically impossible — the value
    is a *sublimation* point mislabeled as a BP (caffeine: mp 234 °C, "bp"
    178 °C is the sublimation temperature). The MP is the trustworthy figure, so
    drop the bad BP rather than inventing one. Returns the affected substances."""
    cur = con.cursor()
    rows = cur.execute(
        "SELECT id, canonical_name, melting_point_c, boiling_point_c FROM substances "
        "WHERE melting_point_c IS NOT NULL AND boiling_point_c IS NOT NULL "
        "AND boiling_point_c < melting_point_c"
    ).fetchall()
    for sid, _name, _mp, _bp in rows:
        cur.execute("UPDATE substances SET boiling_point_c = NULL WHERE id = ?", (sid,))
    con.commit()
    return {"cleared": len(rows), "names": [f"{n}: bp {bp}<mp {mp}" for _, n, mp, bp in rows]}


def apply_pubchem_computed(con, props: dict, ik_props: dict | None = None) -> dict:
    """Set computed physicochemical descriptors (``logp``/``tpsa``/``hba``/``hbd``)
    from PubChem.

    PubChem computes XLogP3/TPSA/H-bond counts by a single consistent method, so
    these supersede NPS-DataHub's mixed-provenance values wherever the structure
    is trusted. Two trusted paths:

    1. ``props`` keyed by ``pubchem_cid`` — applied where a CID is also
       InChIKey-verified (same gate as ``apply_pubchem_freebase``). An unverified
       CID is skipped: if the structure can't be trusted, neither can a descriptor
       computed from it — NPS's own value (from ``ingest_nps``) stands.
    2. ``ik_props`` keyed by ``inchikey`` — for substances with an InChIKey but no
       CID (codeine, many NPS analogues). The InChIKey *is* the structure, so
       descriptors fetched by it are unambiguously the right molecule.

    NPS retains the columns PubChem doesn't supply (LD50/melting/
    boiling point). All values are predicted/computed, never measured — forensic."""
    cur = con.cursor()
    # (column, prop-key) — only descriptors PubChem computes consistently.
    fields = [("logp", "xlogp"), ("tpsa", "tpsa"), ("hba", "hba"), ("hbd", "hbd")]
    applied = {col: 0 for col, _ in fields} | {"iupac": 0}

    def write(sid: int, prop: dict) -> None:
        sets, vals = [], []
        for col, key in fields:
            v = prop.get(key)
            if v is None:
                continue
            sets.append(f"{col} = ?")
            vals.append(v)
            applied[col] += 1
        if sets:
            cur.execute(f"UPDATE substances SET {', '.join(sets)} WHERE id = ?", [*vals, sid])
        # English systematic name — fill only when empty (the CJK gate leaves the
        # FreeOD-only rows NULL; a curated/NPS Latin name already present wins).
        iupac = latin_iupac(prop.get("iupac"))
        if iupac:
            cur.execute(
                "UPDATE substances SET iupac_name = ? WHERE id = ? AND iupac_name IS NULL",
                (iupac, sid),
            )
            applied["iupac"] += cur.rowcount

    for sid, cid in cur.execute(
        "SELECT id, pubchem_cid FROM substances "
        "WHERE pubchem_cid IS NOT NULL AND inchikey IS NOT NULL"
    ).fetchall():
        prop = props.get(str(cid))
        if prop:
            write(sid, prop)

    if ik_props:
        for sid, ik in cur.execute(
            "SELECT id, inchikey FROM substances WHERE inchikey IS NOT NULL AND pubchem_cid IS NULL"
        ).fetchall():
            prop = ik_props.get(ik)
            if prop:
                write(sid, prop)

    con.commit()
    return applied


# Capital Greek letters that are pixel-identical to Latin capitals. Genuine
# chemical nomenclature uses *lowercase* α/β/γ locants; a CAPITAL Greek letter
# inside a name is always an encoding/data-entry error for the Latin capital
# (e.g. "ΑMT" → AMT, "ΒK-2C-B" → BK-2C-B). Folding these *before* casefolding
# collapses the look-alike duplicates while leaving legitimate lowercase α/β
# nomenclature (α-PVP, βH-2C-B) untouched.
_GREEK_CAPS_TO_LATIN = str.maketrans(
    {
        "Α": "A",
        "Β": "B",
        "Ε": "E",
        "Ζ": "Z",
        "Η": "H",
        "Ι": "I",
        "Κ": "K",
        "Μ": "M",
        "Ν": "N",
        "Ο": "O",
        "Ρ": "P",
        "Τ": "T",
        "Υ": "Y",
        "Χ": "X",
    }
)


def normalise(s: str) -> str:
    s = (s or "").translate(_GREEK_CAPS_TO_LATIN)
    s = unicodedata.normalize("NFKD", s).lower().strip()
    s = re.sub(r"^\(\s*[+\-±rs]\s*\)\s*-?\s*", "", s)
    s = re.sub(
        r"\s*[·.]?\s*(hcl|hydrochloride|sulfate|sulphate|fumarate|tartrate|maleate|mesylate|citrate|hbr|hydrobromide)\s*$",
        "",
        s,
    )
    s = re.sub(r"\s+", " ", s)
    return s


_CHARGE_STATE_NAME_RE = re.compile(r"(\(\d*[+\-−]\)|aminium)$", re.IGNORECASE)


def is_charge_state_name(name: str) -> bool:
    """A record named for one protonation state: "Serotonin(1+)",
    "D-synephrine(1+)", "Phenylethanolaminium". ChEBI files these as species of
    the neutral compound, which the catalog already carries; a dose is never
    recorded against a charge state. Bare "-ium" stays: Lithium and Sodium are
    real rows."""
    return bool(_CHARGE_STATE_NAME_RE.search((name or "").strip()))


def is_short_code(name: str) -> bool:
    """A name of at most two letters/digits: "M", "T", "E", "AL", "IP", "Ma".

    These are Shulgin's book codes and street slang, and each one names several
    unrelated drugs at once ("M" is mescaline in PiHKAL and morphine on the
    street; "T" is tryptamine in TiHKAL and methamphetamine on the street). They
    stay as search aliases but never decide which substance a record belongs
    to: alias matching across sources skips them."""
    return len(re.sub(r"[^0-9a-z]", "", normalise(name))) <= 2


# Stereo/IUPAC prefixes that mark a name as a chemistry-noise variant.
# e.g. "(+/-)-noradrenaline", "(R)-N-trans-feruloyloctopamine",
# "(E,E)-bastadin 19", "(2E)-3-(...)", "(2R)-1-(3-chlorophenyl)-...",
# "(−)-cathinone" (U+2212 minus), "(±)-adrenaline".
_CHEM_NOISE_PREFIX = re.compile(
    r"^\(\s*[+\-±−/RrSsEeZz0-9, ]+\s*\)\s*-",
)
# Square-bracket / fully-IUPAC body patterns.
_CHEM_NOISE_BODY = re.compile(r"[\[\]]")

# Salt/descriptor suffixes that make an alias a redundant chemistry variant
# rather than a name anyone searches by ("Lisdexamfetamine dimesylate",
# "… freebase", "Dextroamphetamine prodrug"). `normalise()` already strips a
# few salts for *dedup*, but these survive as separately-displayed aliases, so
# we drop them outright from the alias list.
_ALIAS_SALT_SUFFIX = re.compile(
    r"\b(free\s*base|hydrochlorides?|dihydrochloride|hydrobromide|hbr|hcl|"
    r"di?mesylate|besylate|sulfates?|sulphates?|bisulfate|fumarate|"
    r"hemifumarate|tartrate|bitartrate|maleate|malate|citrate|phosphate|"
    r"acetate|oxalate|succinate|lactate|napsylate|pamoate|prodrug)\s*$",
    re.IGNORECASE,
)


#: Searchable clinical/biochemical names that carry a suffix like ``phosphate``
#: or ``citrate`` as part of the active entity itself rather than a counter-ion.
_ALIAS_CHEMNOISE_KEEP = {
    "pyridoxal 5'-phosphate",
    "sodium citrate",
}


def is_chemnoise_alias(alias: str) -> bool:
    """True for aliases that are systematic/IUPAC chemistry noise rather than a
    common name, brand, or short code. Drops salt forms ("… dimesylate"),
    stereo-prefixed and bracketed IUPAC names ("(R)-…", "…[…]…"), parenthetical
    locant names ("1-(2,5-dimethoxybenzyl)…"), and long multi-locant systematic
    strings ("L-lysine-d-amphetamine"). Keeps brands (Vyvanse) and short codes
    (LDX, 2,5-DMBZP, 2,3-MDMA, 5-MeO-DMT)."""
    a = (alias or "").strip()
    if not a or a.lower() in _ALIAS_CHEMNOISE_KEEP:
        return False
    if _ALIAS_SALT_SUFFIX.search(a):
        return True
    if _CHEM_NOISE_PREFIX.match(a) or _CHEM_NOISE_BODY.search(a):
        return True
    if re.search(r"\(\s*\d", a):  # parenthetical locant: "(2,5-", "(1-"
        return True
    # long multi-locant systematic name
    return a.count("-") >= 3 and len(a) > 16


# Per-compound curated data (display-name override, popularity, category,
# aliases incl. CJK, dose overrides, peptideProfile, protocol dosing) lives in
# that compound's data/curated/substances/<slug>.json, ingested by
# ingest_curated_substances(). One file fully describes one substance; the build
# has a single curated source.


# Three-letter+ acronyms that should be ALL CAPS even after title-casing.
# Used by `smart_title_case` to handle entries that arrived all-lowercase
# from drug.community / TripSit but represent acronyms (lsd, mdma, gbl).
_ACRONYMS = {
    "lsd",
    "mdma",
    "mda",
    "mde",
    "dmt",
    "dxm",
    "pcp",
    "mxe",
    "thc",
    "cbd",
    "cbn",
    "cbg",
    "cbc",
    "cbdv",
    "thcv",
    "thcp",
    "hhc",
    "gbl",
    "ghb",
    "gaba",
    "maoi",
    "ssri",
    "snri",
    "ndri",
    "sari",
    "lsa",
    "lsh",
    "amt",
    "aet",
    "dpt",
    "dipt",
    "mipt",
    "dmd",
    "nbome",
    "nboh",
    "nbmd",
    "nbf",
    "pmma",
    "pma",
    "mbdb",
    "tfmpp",
    "mcpp",
    "5-meo",
    "4-aco",
    "4-ho",
    "5-ho",
    "5-ht",
    "4-fa",
    "4-ma",
    "2c",
    "25i",
    "25c",
    "25b",
    "25h",
    "25n",
    "iv",
    "im",
    "po",
    "sl",
    "br",
    "us",
    "uk",
    "eu",
}


# Canonical-name fixups for scraped sources that mislabel a compound — keyed by
# normalized incoming name. The Swift web collector names some TripSit entries
# from the dataset *key* rather than its `pretty_name`, so paracetamol arrived as
# "apap" (the US clinical abbreviation, not a name people search). Remapping it to
# "Acetaminophen" before upsert lets it merge with the curated/pyrls entry instead
# of standing as a cryptic, recreational-classed duplicate.
_SOURCED_NAME_FIX = {
    "apap": "Acetaminophen",
}


def smart_title_case(name: str) -> str:
    """Title-case a substance name when the source supplied it all-lowercase.
    Preserves chemical naming conventions: known acronyms (LSD, MDMA, GBL)
    stay uppercase; words with embedded digits/hyphens get their first letter
    of each alpha run capitalised.

    Names already containing any uppercase letter are returned unchanged —
    the source's casing is presumed intentional (preserves "MDMA", "5-MeO-DMT",
    etc.) — EXCEPT a fully-uppercase single alphabetic word that isn't a known
    acronym, which is a SHOUTED common name (e.g. "IBOGAINE", "HARMALINE") and
    gets title-cased. Genuine acronyms are short and/or carry digits/hyphens, so
    the `isalpha()` + length≥7 + `_ACRONYMS` guard keeps "MBDB", "ADBICA",
    "25I-NBOMe" untouched. `_CANONICAL_CASE` overrides any residual edge case.
    """
    if not name:
        return name
    if name.isupper() and name.isalpha() and len(name) >= 7 and name.lower() not in _ACRONYMS:
        return name[0] + name[1:].lower()
    if any(c.isupper() for c in name):
        return name
    # Tokenise on word-separator characters, keeping the separators.
    parts = re.split(r"([\s\-,;()/.])", name)
    out: list[str] = []
    for p in parts:
        if not p or (not p.isalpha() and not (p and p[0].isalpha())):
            # Mixed-alpha tokens (e.g. "2c-b") handled by the alpha-run loop below.
            if any(c.isalpha() for c in p):
                # Title-case the first alpha character of the token
                low = p.lower()
                if low in _ACRONYMS:
                    out.append(p.upper())
                else:
                    chars = list(p)
                    for i, c in enumerate(chars):
                        if c.isalpha():
                            chars[i] = c.upper()
                            break
                    out.append("".join(chars))
            else:
                out.append(p)
            continue
        low = p.lower()
        if low in _ACRONYMS:
            out.append(p.upper())
        else:
            out.append(p[0].upper() + p[1:])
    return "".join(out)


# Display titles for canonical names that title-casing took the acronym out of
# and that no source spells in a casing `display_casing_from_sources` accepts:
# TripSit's all-caps words are refused there because TripSit also shouts plain
# words (YOPO, YERBA-MATE). Keyed on normalise(canonical name).
_DISPLAY_CASE: dict[str, str] = {
    "doip": "DOIP",
    "5-dbfpv": "5-DBFPV",
    "5-mapdb": "5-MAPDB",
    "ab-chminaca": "AB-CHMINACA",
}

_CASE_SEGMENT_RE = re.compile(r"([^A-Za-z0-9]+)")


def _has_interior_capital(segment: str) -> bool:
    letters = segment.lstrip("0123456789")
    return any(c.isupper() for c in letters[1:])


def restores_acronym_casing(canonical: str, spelling: str, *, shouts: bool) -> bool:
    """Whether `spelling` is `canonical` with the capitals title-casing removed:
    "O-PCE" for "O-pce", "Bromo-DragonFLY" for "Bromo-dragonfly", "1cP-LSD" for
    "1Cp-LSD". Every segment that differs must gain an interior capital its
    canonical form lacks, so a deliberate camel name (mCPP, DiPT) and a mere
    Title-Case variant ("Methoxyacetyl-Fentanyl") are refused. With `shouts`,
    a source that writes plain words in capitals, an all-caps word of four or
    more letters is refused too (YOPO, YERBA-MATE)."""
    if spelling == canonical or spelling.lower() != canonical.lower():
        return False
    pairs = zip(_CASE_SEGMENT_RE.split(canonical), _CASE_SEGMENT_RE.split(spelling), strict=True)
    changed = [(a, b) for a, b in pairs if a != b]
    for was, now in changed:
        if _has_interior_capital(was) or not _has_interior_capital(now):
            return False
        if shouts and now.isalpha() and now.isupper() and len(now) >= 4:
            return False
    return bool(changed)


# Names that leaked from an LLM enrichment prompt into the data (e.g. the
# row "AMB-FUBINACA (AMB) — augmentation plan and justifications BEFORE JSON
# changes"). Never a real substance.
_LEAKED_PROMPT_RE = re.compile(
    r"augmentation plan|before json|justifications? before|enter section text",
    re.IGNORECASE,
)


def is_chemistry_noise(name: str) -> bool:
    """True if the substance name looks like a IUPAC chemistry artefact rather
    than a substance someone would log in a harm-reduction tracker."""
    n = (name or "").strip()
    if not n or _LEAKED_PROMPT_RE.search(n):
        return True
    return bool(_CHEM_NOISE_PREFIX.search(n)) or bool(_CHEM_NOISE_BODY.search(n))


# ---------------------------------------------------------------------------
# Display-policy classification vocab (consumed by Build.classify_compounds)
# ---------------------------------------------------------------------------

# STRONG recreational provenance — the harm-reduction wikis. A dose/duration
# here is the authoritative recreational signal AND the literal "if PsychonautWiki
# has the data, show it" dual-use rule: a medical-category drug appearing here is
# dual_use (dose shown). drug.community is deliberately EXCLUDED — it is a
# long-tail dataset that also carries CLINICAL doses for prescription meds, so
# trusting it would promote SSRIs/MAOIs/antipsychotics to a recreational ladder.
REC_SOURCE_SLUGS = {"psychonautwiki"}
# WEAK recreational provenance: confers recreational status only to NON-medical
# compounds (long-tail research chemicals), never promotes a medical drug.
WEAK_REC_SOURCE_SLUGS = {"drug.community", "dosewiki", "freeodwiki"}

# Resolved categories that are recreational by nature.
RECREATIONAL_CATEGORIES = {
    "Stimulant",
    "Psychedelic",
    "Dissociative",
    "Dysdelic",
    "Opioid",
    "Benzodiazepine",
    "GABAergic",
    "Empathogen",
    "Cannabinoid",
    "Nootropic",
    "AMPAkine",
    "Eugeroic",
    "Depressant",
}
# Resolved categories that are medical/therapeutic. A compound here with a
# recreational dose signal is DUAL_USE; without one it is MEDICAL_RX.
MEDICAL_CATEGORIES = {
    "OrexinAntagonist",
    "Antidepressant",
    "Antipsychotic",
    "Anticonvulsant",
    "Antihistamine",
    "Analgesic",
    "Cardiovascular",
    "Antimicrobial",
    "Gastrointestinal",
    "Respiratory",
    "Endocrine",
    "Immunological",
    "Peptide",
}
# Tags that establish recreational lineage even with no dose data (the RC
# stubs — novel psychedelics/cathinones/etc. cataloged without human dosing).
REC_TAGS = {
    "research-chemical",
    "no-human-data",
    "PIHKAL",
    "TIHKAL",
    "tryptamine",
    "phenethylamine",
    "cathinone",
    "arylcyclohexylamine",
    "designer-benzo",
    "designer-dissociative",
    "fentanyl-analog",
    "nitazene",
    "synthetic-cannabinoid",
    "semi-synthetic-cannabinoid",
    "lysergamide",
    "NBOMe",
    "psychedelic",
    "dissociative",
    "mu-opioid-agonist",
    "NMDA-antagonist",
    "salvinorin",
}
# Tags / category that mark a compound as having NO recreational value: it stays
# trackable for medication adherence but is hidden from recreational browsing.
ANTIBIOTIC_TAGS = {"antibiotic", "antiviral", "antifungal", "antiparasitic", "antimicrobial"}

# OTC compounds whose dose is on the package — dose may be shown even without a
# recreational signal (the developer's explicit exception to dose-suppression).
OTC_ALLOWLIST = {
    "guaifenesin",
}

# OTC medicines with **no** recreational use that harm-reduction wikis still list
# (for overdose/interaction safety) and that aggregators tag "common". Without
# this, a TripSit/drug.community dose row classes paracetamol/ibuprofen as
# "recreational" and the TripSit "common" tag drops them into the recreational
# Common browse card — wrong for a painkiller. These are forced to `otc` and have
# the "common" tag stripped so they live in their clinical category instead.
# Deliberately excludes genuinely-abused OTC drugs (DXM, diphenhydramine,
# pseudoephedrine), which keep their recreational signal.
NON_RECREATIONAL_OTC = {
    "acetaminophen",
    "ibuprofen",
    "aspirin",
    "naproxen",
    # Endogenous hormone / OTC sleep supplement — PsychonautWiki lists a dose,
    # but that's a harm-reduction reference, not a recreational signal.
    "melatonin",
}

#: Class contexts that are research notes rather than classes, and short titles
#: for the ones whose authored name is a bucket label. See the file's `_meta`.
_CLASS_CONTEXT_POLICY = json.loads(
    (REPO / "data/curated/class-contexts.json").read_text(encoding="utf-8")
)
CLASS_CONTEXT_EXCLUDE: set[str] = set(_CLASS_CONTEXT_POLICY.get("exclude") or ())
CLASS_CONTEXT_NAMES: dict[str, str] = _CLASS_CONTEXT_POLICY.get("name") or {}
#: Category pairs that legitimately share one class, both directions.
CLASS_COMPATIBLE_CATEGORIES: set[tuple[str, str]] = {
    tuple(pair) for pair in _CLASS_CONTEXT_POLICY.get("compatible_categories") or []
} | {tuple(reversed(pair)) for pair in _CLASS_CONTEXT_POLICY.get("compatible_categories") or []}
#: `[slug, substance]` memberships kept despite disagreeing — verified by hand.
CLASS_MEMBERSHIP_KEEP: set[tuple[str, str]] = {
    (slug, normalise(name)) for slug, name in _CLASS_CONTEXT_POLICY.get("keep") or []
}
#: A category that cannot contradict anything, so it cannot be used to drop.
CLASS_UNJUDGEABLE_CATEGORIES = {"", "Other"}


def split_class_name(name: str) -> tuple[str, str | None]:
    """`name` split into a one-line title and the qualifier it carried.

    The authored names put the class first and its membership in parentheses or
    after a dash — "Arylcyclohexylamines (NMDA antagonists at the PCP binding
    site)". Both halves are worth keeping; only the first belongs in a title.
    """
    name = name.strip()
    # A trailing parenthetical is the qualifier. Only a TRAILING one: "Benzo
    # diazepines (classical and designer) + Z-drugs" closes mid-string, and the
    # part after the bracket belongs in the title.
    match = re.match(r"^(.+?)\s*\(([^()]+)\)$", name, re.DOTALL)
    if match and len(match.group(1).strip()) >= 6:
        return match.group(1).strip(), match.group(2).strip()
    # Otherwise a spaced dash. Spaced, because the hyphen in "Fentanyl-family"
    # and "Non-recreational" is part of a word, not a separator.
    match = re.match(r"^(.+?)\s+[\u2014\u2013-]\s+(.+)$", name, re.DOTALL)
    if match and len(match.group(1).strip()) >= 6:
        return match.group(1).strip(), match.group(2).strip()
    return name, None


# The mechanism *summary* is a headline slot that the detail page renders as one
# paragraph. Curated and pyrls summaries stay far below this bound; anything above
# it is a concatenated document (medtap's Pharmacology section can carry a whole
# FDA label table, "Figure 1" and all). The bound is checked at the single
# insertion point, and `test_sqlite.py` asserts it against the built database.
MAX_MECHANISM_SUMMARY_CHARS = 1200

# The Library's "Common" card is a curated entry point: "everyday substances, by
# the names most people know". Upstream "common" tags (TripSit et al.) cover
# research chemicals, designer benzos and obscure isomers (25I-NBOMe, clonazolam,
# 4-HO-MET, …), so the build OWNS this tag: every upstream `common` tag is dropped
# and re-asserted for exactly this hand-picked set. To add/remove a substance from
# the Common card, edit this set and nothing else. Matched by normalise()d name against the
# final (post-dedup) survivors; a name that resolves to nothing is reported
# (no silent drops), so a rename/merge that orphans an entry is caught at build.
COMMON_CARD_ALLOWLIST = {
    # Legal / ubiquitous
    "caffeine",
    "alcohol",
    "nicotine",
    "cannabis",
    # Well-known recreational
    "cocaine",
    "heroin",
    "mdma",
    "lsd",
    "psilocybin mushrooms",
    "methamphetamine",
    "ketamine",
    "amphetamine",
    # Household opioid names
    "morphine",
    "codeine",
    "oxycodone",
    # Household benzo names
    "diazepam",
    "alprazolam",
    # Other names most people know
    "methylphenidate",
    "nitrous",
    "melatonin",
}

# Dosage-form vocabulary. pyrls/medtap dump the FDA `dosageForm` string straight
# into tags ("tablet, chewable tablet, extended release tablet, …"), which is
# noise as a class chip — the form lives in its own field. A tag whose *every*
# comma-part names a dosage form is dropped; a mixed drug-class label like
# "calcium channel blocker, dihydropyridine" is kept (not all parts are forms).
_DOSAGE_FORM_RE = re.compile(
    r"\b(tablet|capsule|injection|solution|suspension|syrup|cream|ointment|lotion|"
    r"gel|patch|suppositor(?:y|ies)|spray|powder|granules?|lozenge|elixir|aerosol|"
    r"drops?|film|wafer|implant|emulsion|paste|foam|enema|troche|sachet|concentrate|"
    r"liquid|inhalant|inhaler|pellet|sprinkle|syringe|cartridge|pen|packet|infusor|"
    r"delivery system|nebuli[sz]er|douche|shampoo|kit)\b",
    re.I,
)
# Form qualifiers that can stand alone as a comma-part ("orally disintegrating").
_DOSAGE_MODIFIER_RE = re.compile(
    r"^(extended[- ]release|delayed[- ]release|immediate[- ]release|modified[- ]release|"
    r"controlled[- ]release|sustained[- ]release|delayed onset|orally disintegrating|"
    r"chewable|dispersible|sublingual|buccal|effervescent|pre[- ]?filled|metered dose|"
    r"dry powder|osmotic|oral|topical|nasal|ophthalmic|otic|rectal|vaginal|"
    r"\d+ ?hour)\b",
    re.I,
)


def is_dosage_form_tag(tag: str) -> bool:
    # Drop brand parentheticals first — their inner commas ("(diskus, hfa)") would
    # otherwise split into non-form fragments and defeat the all-parts test.
    stripped = re.sub(r"\([^)]*\)", "", tag)
    parts = [p.strip() for p in stripped.split(",") if p.strip()]
    if not parts:
        return False
    return all(_DOSAGE_FORM_RE.search(p) or _DOSAGE_MODIFIER_RE.match(p) for p in parts)


# ---------------------------------------------------------------------------
# Name normalization helpers (chirality, chemical-abbreviation casing)
# ---------------------------------------------------------------------------

# Leading chirality/optical prefix. Two names equal after stripping it but
# different before are stereoisomers (distinct compounds). Single-letter forms
# require a following hyphen/space so they can't eat the first letter of an
# ordinary name (lsd, dmt). Operates on a normalise()d (lowercased) string.
_STEREO_PREFIX_RE = re.compile(
    r"^(dextro|laevo|levo|dex|lev|rac|racemic|meso|es|ar|[dlrs](?=[\-\s]))[\-\s]*"
)


def strip_stereo(normalised: str) -> str:
    return _STEREO_PREFIX_RE.sub("", normalised)


# Short morphemes that must stay lowercase even inside a chemical code (so we
# don't render "2-oxo-PCE" as "2-OXO-PCE"). Everything else ≤4 chars in a
# code-style name is treated as an acronym and upper-cased.
# Note: chemical locant prefixes N-, O-, S- ARE upper-case ("N-methyl"), so they
# are deliberately NOT kept lower. "bk" (beta-keto) is the main lowercase prefix.
_CHEM_KEEP_LOWER = {
    "bk",
    "cis",
    "oxo",
    "keto",
    "aza",
    "oxa",
    "nor",
    "iso",
    "neo",
    "di",
    "tri",
    "bis",
    "mono",
    "homo",
    "seco",
    "nido",
    "para",
    "meta",
    "iodo",
    "endo",
    "exo",
    "syn",
    "thia",
    "sec",
    "tert",
}
# Alkyl-group morphemes that read as title-case in RC codes ("2-Me-PiHP",
# "N-Et-…"), NOT acronyms — so they aren't upper-cased to ME/ET. Distinct from
# hydroxy/methoxy (HO/MeO) which ARE upper/camel. Kept deliberately small to
# avoid clobbering real acronyms.
_CHEM_KEEP_TITLE = {"me", "et", "pr", "bu"}
# Conventional camelCase chemical segments. When a source supplies the name
# all-lowercase, title-casing produces "Meo"/"Mipt" and the acronym rule would
# upper-case them to MEO/MIPT; these restore the standard mixed-case form. Keyed
# by lowercased segment. (Names that arrive already cased are preserved by the
# interior-uppercase rule and never reach here.)
_CHEM_CAMEL = {
    "meo": "MeO",
    "aco": "AcO",
    "eto": "EtO",
    "tho": "ThO",
    "mipt": "MiPT",
    "dipt": "DiPT",
    "eipt": "EiPT",
    "pipt": "PiPT",
    "pihp": "PiHP",
    "nbome": "NBOMe",
    "nboh": "NBOH",
    "ipr": "iPr",
}
# Chemical-code names contain a digit (2-FMA, 4-HO-MET, bk-MDMA, 1P-LSD).
_CHEM_SEG_RE = re.compile(r"([\-/])")


def chem_caps(name: str) -> str:
    """Upper-case acronym segments in a chemical-code name so abbreviations read
    correctly: '2-Fma' → '2-FMA', '4-Ho-Met' → '4-HO-MET', 'bk-Mdma' → 'bk-MDMA'.
    Only touches names containing a digit (true chemical codes), and only short
    (≤4-char) alpha segments that aren't known lowercase morphemes — long word
    segments like '2-Aminoindane' are left title-cased.

    A segment with an INTERIOR uppercase letter is already intentionally
    mixed-case (PiHP, MeO, MiPT, NBOMe) and is left untouched — only the
    leading-cap form that title-casing produces from lowercase input
    ('fma'→'Fma') is treated as an acronym to upper-case."""
    if not any(c.isdigit() for c in name):
        return name
    out = []
    for seg in _CHEM_SEG_RE.split(name):
        if seg in ("-", "/") or not seg.isalpha():
            out.append(seg)
            continue
        low = seg.lower()
        if low in _CHEM_KEEP_LOWER:
            out.append(low)
        elif low in _CHEM_CAMEL:
            # Authoritative camelCase for known morphemes, regardless of input
            # case — canonicalises MEO/Meo/meo → MeO, MIPT → MiPT, NBOME → NBOMe.
            out.append(_CHEM_CAMEL[low])
        elif any(c.isupper() for c in seg[1:]):
            out.append(seg)  # other intentional interior caps — preserve as authored
        elif low in _CHEM_KEEP_TITLE:
            out.append(seg[0].upper() + seg[1:].lower())  # alkyl morpheme: Me, Et…
        elif len(seg) <= 4:
            out.append(seg.upper())
        else:
            out.append(seg)
    return "".join(out)


# Canonical category enum (mirrors SubstanceCategory in Swift). Keep in sync
# with Piru/Models/Substance.swift `SubstanceCategory` rawValue strings.
_CATEGORY_ENUM = {
    "Stimulant",
    "Psychedelic",
    "Dissociative",
    "Dysdelic",
    "Deliriant",
    "Opioid",
    "Benzodiazepine",
    "GABAergic",
    "Empathogen",
    "Cannabinoid",
    "Nootropic",
    "AMPAkine",
    "Eugeroic",
    "Depressant",
    "OrexinAntagonist",
    "Antidepressant",
    "Antipsychotic",
    "Analgesic",
    "Antihistamine",
    "Cardiovascular",
    "Antimicrobial",
    "Gastrointestinal",
    "Respiratory",
    "Endocrine",
    "Immunological",
    "Supplement",
    "Peptide",
    "Anticonvulsant",
    "Other",
}

# Category normalization rules — (regex, canonical). FIRST match wins, so
# order encodes priority. Substance-class identifiers like "MAOI", "tricyclic"
# come before generic "antidepressant"; "NMDA antagonist" beats "psychedelic"
# (dissociatives are NOT psychedelics in our taxonomy); psychedelic beats
# stimulant/empathogen (per user: 2C-B is psychedelic first, not empathogen).
_CATEGORY_RULES: list[tuple[re.Pattern, str]] = [
    # --- Highest priority: medication classes ---
    # Peptide first — GLP-1 agonists, GH secretagogues, etc. are categorized by
    # delivery class, not by the Endocrine effect they have.
    (
        re.compile(
            r"\b(peptide|peptide[\s-]?mimetic|GLP[\s-]?1[\s-]?agonist|GIP[\s-]?agonist|GHRH[\s-]?analogue|GH[\s-]?secretagogue|healing[\s-]?peptide|nootropic[\s-]?peptide|melanocortin[\s-]?agonist)\b",
            re.I,
        ),
        "Peptide",
    ),
    # Anticonvulsant / mood-stabilizer covers antiseizure meds AND lithium.
    # Mood stabilizers used psychiatrically (lamotrigine, valproate, lithium)
    # land here rather than Antidepressant — they aren't antidepressants.
    (
        re.compile(
            r"\b(anticonvulsant|antiepileptic|mood[\s-]?(stabiliser|stabilizer)|antiseizure)\b",
            re.I,
        ),
        "Anticonvulsant",
    ),
    (re.compile(r"\b(antipsychotic|neuroleptic|atypical antipsychotic)\b", re.I), "Antipsychotic"),
    (
        re.compile(r"\b(antihistamine|H[12][\s-]?antagonist|H[12][\s-]?blocker)\b", re.I),
        "Antihistamine",
    ),
    (
        re.compile(
            r"\b(SSRI|SNRI|MAOI|NDRI|SARI|NaSSA|TCA|tricyclic|tetracyclic|monoamine[\s-]?oxidase[\s-]?inhibitor)\b",
            re.I,
        ),
        "Antidepressant",
    ),
    (re.compile(r"\bantidepressant\b", re.I), "Antidepressant"),
    # --- Cannabinoid & opioid (chemistry-defined, take precedence) ---
    (
        re.compile(r"\bcannabinoid\b|\bCB[12][\s-]?agonist\b|\bphytocannabinoid\b", re.I),
        "Cannabinoid",
    ),
    (
        re.compile(
            r"\b(μ[\s-]?opioid|µ[\s-]?opioid|mu[\s-]?opioid|opioid|opiate|narcotic|nitazene|fentanyl|fentanyl[\s-]?class)\b",
            re.I,
        ),
        "Opioid",
    ),
    # --- Dissociative beats psychedelic (NMDA mechanism) ---
    (
        re.compile(
            r"\bdissociative\b|\bNMDA[\s-]?(receptor[\s-]?)?antagonist\b|\bPCP[\s-]?(site|analogue|class)\b|\bketamine[\s-]?class\b",
            re.I,
        ),
        "Dissociative",
    ),
    # --- Dysdelic (κ-opioid hallucinogens) ---
    (re.compile(r"\bdysdelic\b|\b(κ|kappa)[\s-]?opioid\b|\bsalvinorin\b", re.I), "Dysdelic"),
    # --- Psychedelic beats empathogen + stimulant ---
    (
        re.compile(
            r"\bpsychedelic\b|\bhallucinogen\b|\b5[\s-]?HT2A[\s-]?(agonist|partial[\s-]?agonist)\b|\bDOx\b|\b2C[\s-]?[xX]?\b",
            re.I,
        ),
        "Psychedelic",
    ),
    # --- Empathogen / entactogen ---
    (re.compile(r"\b(empathogen|entactogen)\b", re.I), "Empathogen"),
    # --- GABAergic & benzodiazepine ---
    (re.compile(r"\bbenzodiazepine\b", re.I), "Benzodiazepine"),
    (re.compile(r"\b(gabapentinoid|gabaergic|alpha[\s-]?2[\s-]?delta|α2δ)\b", re.I), "GABAergic"),
    # --- Eugeroic before generic stimulant ---
    (re.compile(r"\b(eugeroic|wakefulness[\s-]?promoting|afinil)\b", re.I), "Eugeroic"),
    # --- AMPAkine (ampakine, AMPA PAM) ---
    (
        re.compile(
            r"\b(AMPAkine|ampakine|AMPA[\s-]?(receptor[\s-]?)?(positive[\s-]?)?modulator|AMPA[\s-]?PAM)\b",
            re.I,
        ),
        "AMPAkine",
    ),
    # --- Nootropic ---
    (re.compile(r"\b(nootropic|racetam)\b", re.I), "Nootropic"),
    # --- Antimicrobial ---
    (
        re.compile(
            r"\b(antimicrobial|antibiotic|antifungal|antiviral|antimalarial|antiparasitic)\b", re.I
        ),
        "Antimicrobial",
    ),
    # --- Cardiovascular ---
    (
        re.compile(
            r"\b(cardiovascular|beta[\s-]?blocker|β[\s-]?blocker|antihypertensive|alpha[\s-]?(1|2)[\s-]?(agonist|blocker)|calcium[\s-]?channel[\s-]?blocker|ACE[\s-]?inhibitor|ARB|statin|diuretic|antiarrhythmic|vasodilator)\b",
            re.I,
        ),
        "Cardiovascular",
    ),
    # --- Gastrointestinal / antiemetic ---
    (
        re.compile(
            r"\b(antiemetic|antidiarrhe[ai]l|laxative|proton[\s-]?pump[\s-]?inhibitor|PPI|prokinetic)\b",
            re.I,
        ),
        "Gastrointestinal",
    ),
    # --- Respiratory ---
    (
        re.compile(r"\b(bronchodilator|β2[\s-]?agonist|mucolytic|antitussive|expectorant)\b", re.I),
        "Respiratory",
    ),
    # --- Endocrine ---
    (
        re.compile(
            r"\b(estrogen|androgen|progestin|insulin|thyroid|GLP[\s-]?1|GIP|aromatase|hormone|steroid|corticosteroid)\b",
            re.I,
        ),
        "Endocrine",
    ),
    # --- Analgesic (non-opioid) ---
    (re.compile(r"\b(NSAID|paracetamol|acetaminophen|analgesic)\b", re.I), "Analgesic"),
    # --- Supplement / vitamin ---
    (
        re.compile(
            r"\b(supplement|vitamin|mineral|adaptogen|amino[\s-]?acid|herbal|nutraceutical)\b", re.I
        ),
        "Supplement",
    ),
    # --- Stimulant (after all higher-priority classes) ---
    (
        re.compile(
            r"\b(stimulant|sympathomimetic|monoamine[\s-]?releaser|DA[\s-]?releaser|NDRI[\s-]?stimulant|amphetamine|cathinone|piperazine[\s-]?stimulant|psychostimulant)\b",
            re.I,
        ),
        "Stimulant",
    ),
    # --- Depressant (catch-all for sedative-hypnotics not benzo/GABAergic) ---
    (
        re.compile(
            r"\b(depressant|sedative|hypnotic|anxiolytic|barbiturate|GHB|GABA[\s-]?A[\s-]?(positive[\s-]?)?(allosteric[\s-]?)?modulator|GABAA[\s-]?PAM)\b",
            re.I,
        ),
        "Depressant",
    ),
    # --- Deliriant (anticholinergic/antimuscarinic hallucinogens: tropane alkaloids,
    # glycolate-ester incapacitants, and the deliriant first-gen antihistamines) ---
    (
        re.compile(
            r"\b(deliriant|anticholinergic|antimuscarinic|muscarinic[\s-]?antagonist)\b", re.I
        ),
        "Deliriant",
    ),
]


def normalize_category(raw: str | None) -> str:
    """Map any free-form category string from any source to one of the
    canonical SubstanceCategory rawValue strings. Used at build time so the
    iOS app's `SubstanceCategory(rawValue:)` decode succeeds for every row
    and substances land in the correct grouping instead of "Other"."""
    if not raw:
        return "Other"
    s = str(raw).strip()
    if not s:
        return "Other"
    if s in _CATEGORY_ENUM:
        return s
    for pat, canonical in _CATEGORY_RULES:
        if pat.search(s):
            return canonical
    return "Other"


def _load_identifier_xref() -> tuple[dict[str, int], dict[int, str]]:
    """Build DOI↔PMID cross-reference from the local papers cache."""
    doi_to_pmid: dict[str, int] = {}
    pmid_to_doi: dict[int, str] = {}
    if PAPERS_INDEX.exists():
        try:
            with PAPERS_INDEX.open() as fh:
                idx = json.load(fh)
            for entry in idx.values():
                doi = entry.get("doi")
                pmid = entry.get("pmid")
                if doi and pmid:
                    try:
                        pmid_int = int(pmid)
                    except ValueError, TypeError:
                        continue
                    doi_to_pmid[doi.lower()] = pmid_int
                    pmid_to_doi[pmid_int] = doi.lower()
        except json.JSONDecodeError, OSError:
            pass
    return doi_to_pmid, pmid_to_doi


def parse_reference(ref: str | None) -> tuple[str | None, int | None, str | None, str | None]:
    """Parse a reference string into ``(doi, pmid, url, title)``.

    Beyond the clean ``doi:`` / ``pmid:`` / ``https://`` forms, sources hand us
    free text with a structured id embedded in a human label:
      - "PubChem CID 170703347"           → a real PubChem compound link
      - "PMID 12345"                       → a PubMed id (space form, no colon)
      - "Baar 2017 Cell; https://…/FOXO4"  → the URL + "Baar 2017 Cell" as title
      - "Azuma 2026 Drug Test Anal DOI:10.1002/…" → the DOI + label as title
    Extracting these turns dead-text "references" into tappable, titled links. A pure label with no id (e.g. "Ambien FDA label", "CAS 50-37-3") is
    kept verbatim in ``url`` — it both renders as readable text and keeps the
    (doi,pmid,url) dedup key unique (a bare title in the 4th slot would collapse
    every label onto one citation)."""
    if not ref:
        return (None, None, None, None)
    s = str(ref).strip()
    if not s:
        return (None, None, None, None)
    low = s.lower()
    if low.startswith("doi:"):
        rest = s[4:].strip()
        m = re.match(r"^(10\.\d{4,9}/\S+)", rest)
        if m:
            doi = m.group(1).rstrip(").,;]").lower()
            title = rest[m.end() :].strip(" ;,-—:").strip("()").strip() or None
            return (doi, None, None, title)
        return (rest.lower(), None, None, None)
    if low.startswith("pmid:"):
        rest = s[5:].strip()
        m = re.match(r"^(\d{5,9})(?:\b|$)", rest)
        if m:
            title = rest[m.end() :].strip(" ;,-—:").strip("()").strip() or None
            return (None, int(m.group(1)), None, title)
        return (None, None, s, None)
    if low.startswith("https://") or low.startswith("http://"):
        # Try to extract DOI from URL
        m = re.search(r"10\.\d{4,9}/[^\s]+", s)
        if m:
            return (m.group(0).lower(), None, s, None)
        m = re.search(r"/(\d{6,9})(?:/|$)", s)
        if m and "pubmed" in low:
            try:
                return (None, int(m.group(1)), s, None)
            except ValueError:
                pass
        return (None, None, s, None)
    m = re.match(r"^(10\.\d{4,9}/\S+)", s)
    if m:
        doi = m.group(1).rstrip(").,;]").lower()
        title = s[m.end() :].strip(" ;,-—:").strip("()").strip() or None
        return (doi, None, None, title)
    # "PubChem CID <n>" → canonical compound link.
    m = re.fullmatch(r"(?i)pubchem\s+cid[:\s]+(\d+)", s)
    if m:
        return (None, None, f"https://pubchem.ncbi.nlm.nih.gov/compound/{m.group(1)}", None)
    # "PMID <n>" anywhere in prose (bare, leading with trailing label, or trailing after author/title).
    m = re.search(r"(?i)\bpmid[:\s]+(\d{5,9})\b", s)
    if m:
        before = s[: m.start()].strip(" ;,-—:.")
        after = s[m.end() :].strip(" ;,-—:.").strip("()").strip()
        title = before or after or None
        return (None, int(m.group(1)), None, title)
    # "PMC11051472", "pmc:PMC10893209", "pmc:7415729" → canonical PMC article URL.
    m = re.match(r"(?i)^(?:pmc\s*:\s*)?(?:pmc)?(\d{5,9})\b(.*)$", s)
    if m and low.startswith("pmc"):
        title = m.group(2).strip(" ;,-—:").strip("()").strip() or None
        return (None, None, f"https://pmc.ncbi.nlm.nih.gov/articles/PMC{m.group(1)}/", title)
    # "ncbi:books/NBK534844 (...)" → canonical NCBI Bookshelf URL.
    m = re.match(r"(?i)^ncbi:books/(NBK\d+)\b(.*)$", s)
    if m:
        title = m.group(2).strip(" ;,-—:").strip("()").strip() or None
        return (None, None, f"https://www.ncbi.nlm.nih.gov/books/{m.group(1).upper()}/", title)
    # DailyMed SPL setid embedded in prose ("... DailyMed setid <uuid>" / "set_id <uuid>").
    m = re.search(
        r"(?i)\bset_?id[:\s]+([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b",
        s,
    )
    if m:
        title = s[: m.start()].strip(" ;,-—:") or None
        return (
            None,
            None,
            f"https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid={m.group(1).lower()}",
            title,
        )
    # Bare ClinicalTrials.gov identifier ("NCT02735629").
    m = re.fullmatch(r"(?i)(NCT\d{8})", s)
    if m:
        return (None, None, f"https://clinicaltrials.gov/study/{m.group(1).upper()}", None)
    # Descriptive label with an embedded URL — keep the prose as the title.
    m = re.search(r"https?://[^\s;]+", s)
    if m:
        url = m.group(0).rstrip(".,;")
        title = s[: m.start()].strip(" ;,-—:") or None
        dm = re.search(r"10\.\d{4,9}/[^\s]+", url)
        return (dm.group(0).lower() if dm else None, None, url, title)
    # Descriptive label with an embedded DOI.
    m = re.search(r"(?i)\bdoi[:\s]+(10\.\d{4,9}/\S+)", s) or re.search(r"\b(10\.\d{4,9}/\S+)", s)
    if m:
        title = s[: m.start()].strip(" ;,-—:") or None
        return (m.group(1).rstrip(".,;").lower(), None, None, title)
    return (None, None, s, None)


#: Valid ``MythCitation.role`` raw values (mirror the iOS enum). A curated role
#: outside this set falls back to ``refutes`` at build.
_MYTH_ROLES = {"refutes", "retractedSource", "dataset"}


def _citation_dict(ref: str | None) -> dict | None:
    """Parse a reference string into the iOS ``Citation`` Codable shape
    (``{doi?, pmid?, url?, title?}``), dropping null keys so the Swift decoder's
    ``decodeIfPresent`` sees only populated fields. Returns None for an empty /
    unparseable ref (the caller drops citation-less myths; the validator errors
    on them upstream)."""
    doi, pmid, url, title = parse_reference(ref)
    if doi is None and pmid is None and url is None and title is None:
        return None
    out: dict = {}
    if doi is not None:
        out["doi"] = doi
    if pmid is not None:
        out["pmid"] = pmid
    if url is not None:
        out["url"] = url
    if title is not None:
        out["title"] = title
    return out


def build_misconceptions_json(raw) -> str | None:
    """Transform curated author-shape ``misconceptions`` into the iOS
    ``[MythBust]`` Codable JSON stored in ``substances.misconceptions``.

    Author shape (one list item)::

        {"claim": str,
         "correction": str,                       # may contain **markdown bold**
         "citations": [{"ref": str,               # a parse_reference() string
                        "role": "refutes"|"retractedSource"|"dataset",
                        "note": str?}],
         "pullQuote": {"text": str, "attribution": str}?}

    Each citation ``ref`` is parsed into a ``Citation`` object. Malformed items
    are skipped defensively (``validate_curated.py`` is the authoritative gate).
    Returns a compact JSON string, or None when there is nothing to store."""
    if not isinstance(raw, list) or not raw:
        return None
    out: list[dict] = []
    for m in raw:
        if not isinstance(m, dict):
            continue
        claim = (m.get("claim") or "").strip()
        correction = (m.get("correction") or "").strip()
        if not claim or not correction:
            continue
        cites: list[dict] = []
        for c in m.get("citations") or []:
            if not isinstance(c, dict):
                continue
            cd = _citation_dict(c.get("ref"))
            if cd is None:
                continue
            role = c.get("role") if c.get("role") in _MYTH_ROLES else "refutes"
            entry: dict = {"citation": cd, "role": role}
            note = (c.get("note") or "").strip()
            if note:
                entry["note"] = note
            cites.append(entry)
        if not cites:
            # A myth with no resolvable citation is just a counter-assertion;
            # drop it (the validator also errors on it).
            continue
        item: dict = {"claim": claim, "correction": correction, "citations": cites}
        pq = m.get("pullQuote")
        if (
            isinstance(pq, dict)
            and (pq.get("text") or "").strip()
            and (pq.get("attribution") or "").strip()
        ):
            item["pullQuote"] = {
                "text": pq["text"].strip(),
                "attribution": pq["attribution"].strip(),
            }
        out.append(item)
    if not out:
        return None
    return json.dumps(out, ensure_ascii=False)


#: Valid ``Combination.severity`` raw values (mirror the iOS enum). An item with
#: a severity outside this set is dropped at build.
_COMBINATION_SEVERITIES = {"danger", "caution", "note"}


def build_combinations_json(raw) -> str | None:
    """Transform curated ``combinations`` into the iOS ``[Combination]``
    Codable JSON stored in ``substances.combinations``.

    Author shape (one list item)::

        {"severity": "danger"|"caution"|"note",
         "name": str,                             # substance or class name
         "description": str,                      # may contain **markdown bold**
         "note": str?}                            # optional qualifier tag

    Malformed items are skipped defensively (``validate_curated.py`` is the
    authoritative gate). Returns a compact JSON string, or None when there is
    nothing to store."""
    if not isinstance(raw, list) or not raw:
        return None
    out: list[dict] = []
    for c in raw:
        if not isinstance(c, dict):
            continue
        severity = c.get("severity")
        name = (c.get("name") or "").strip()
        description = (c.get("description") or "").strip()
        if severity not in _COMBINATION_SEVERITIES or not name or not description:
            continue
        item: dict = {"severity": severity, "name": name, "description": description}
        note = (c.get("note") or "").strip()
        if note:
            item["note"] = note
        out.append(item)
    if not out:
        return None
    return json.dumps(out, ensure_ascii=False)


def build_water_heat_json(raw) -> str | None:
    """Transform curated ``waterHeat`` into the iOS ``WaterHeatGuidance``
    Codable JSON stored in ``substances.water_heat`` — a straight passthrough
    of ``{"headline": str, "body": str}``. Returns None when either field is
    missing or empty."""
    if not isinstance(raw, dict):
        return None
    headline = (raw.get("headline") or "").strip()
    body = (raw.get("body") or "").strip()
    if not headline or not body:
        return None
    return json.dumps({"headline": headline, "body": body}, ensure_ascii=False)


# Citation URLs/labels that are chemical identifiers or database landing pages,
# NOT primary literature. They already appear elsewhere — CAS/InChIKey in the
# Chemistry card, PubChem behind "View on PubChem", and tripsit/psychonautwiki/
# wikidata/drug.community in the Databases provenance subsection — so listing
# them again as "references" reads as spurious citations for trivial claims.
_NON_LITERATURE_HOSTS = (
    "pubchem.ncbi.nlm.nih.gov",
    "wikidata.org",
    "psychonautwiki.org",
    "drug.community",
    "tripsit.me",
    "github.com/tripsit",
)
_IDENTIFIER_LABEL_RE = re.compile(
    r"(?i)^(cas|pubchem(\s+cid)?|wikidata|inchi(key)?|unii|chembl|drugbank|smiles|chemspider)\b"
)


def is_identifier_citation(
    doi: str | None, pmid: int | None, url: str | None, title: str | None
) -> bool:
    """True when a parsed reference is a bare chemical identifier or a database
    landing page rather than primary literature, so it should not be stored as a
    citation. A DOI or PMID is always real literature and never matches; Erowid
    book pages and ordinary paper/article URLs are kept."""
    if doi or pmid:
        return False
    if not url:
        return True  # a label with no id and no link — nothing to cite
    u = url.strip().lower()
    if u.startswith("http"):
        return any(host in u for host in _NON_LITERATURE_HOSTS)
    return bool(_IDENTIFIER_LABEL_RE.match(u))


def first_citable_reference(refs: list | None) -> str | None:
    """The first reference in a list that ``cite()`` would keep.

    A curated record lists its references in the order they were collected, and
    that order often opens with a PubChem CID — an identifier, which ``cite()``
    drops. Taking ``references[0]`` then leaves the row uncited while a paper or
    a Wikipedia article sits at index 1."""
    for ref in refs or []:
        if not isinstance(ref, str) or not ref.strip():
            continue
        doi, pmid, url, title = parse_reference(ref)
        if (doi, pmid, url) != (None, None, None) and not is_identifier_citation(
            doi, pmid, url, title
        ):
            return ref
    return None


def to_float(v) -> float | None:
    if v is None or v == "":
        return None
    try:
        return float(v)
    except TypeError, ValueError:
        return None


def to_int(v) -> int | None:
    if v is None or v == "":
        return None
    try:
        return int(v)
    except TypeError, ValueError:
        try:
            return int(float(v))
        except TypeError, ValueError:
            return None


_ASSAY_RECOMBINANT = re.compile(
    r"hek|cho[-\s]|cos-|att-?20|sf9|xenopus|aequoscreen|recombinant|cloned|transfect|expressing|purified human",
    re.IGNORECASE,
)
_ASSAY_NATIVE = re.compile(
    r"homogenate|membrane|cortex|striatum|hippocampus|cerebellum|forebrain|brain|spleen|liver|kidney|lung|heart|ileum",
    re.IGNORECASE,
)
_ASSAY_IN_VIVO = re.compile(r"in.vivo|hot.plate|tail.flick|writhing", re.IGNORECASE)


def classify_assay_system(tissue: str | None) -> str | None:
    if not tissue:
        return None
    t = tissue.lower()
    if "synaptosom" in t:
        return "synaptosome"
    if "mixed" in t or "various" in t:
        return "mixed"
    if _ASSAY_IN_VIVO.search(tissue):
        return "in-vivo"
    if _ASSAY_RECOMBINANT.search(tissue):
        return "recombinant"
    if _ASSAY_NATIVE.search(tissue):
        return "native-membrane"
    return None


def normalise_confidence(v) -> str | None:
    """Canonicalise a citation-verification grade to HIGH|MEDIUM|LOW, or None.

    The app maps a NULL/absent grade to its ``unverified`` tier, so anything not
    recognised as a real grade (incl. "NONE") returns None rather than a fake tier."""
    if not v:
        return None
    s = str(v).strip().upper()
    if s in ("HIGH", "MEDIUM", "LOW"):
        return s
    if s == "MED":
        return "MEDIUM"
    return None


# Locus prefixes spelled out in Latin, which the catalog otherwise writes as the
# Greek letter (27 names to 4 at last count). Only matched with the hyphen, so
# alphaprodine — an actual opioid — is never touched.
_SPELLED_GREEK = re.compile(r"\b(alpha|beta|gamma|delta|omega)-", re.IGNORECASE)
_SPELLED_GREEK_TO_LETTER = {
    "alpha": "α",
    "beta": "β",
    "gamma": "γ",
    "delta": "δ",
    "omega": "ω",
}


def normalise_locus_prefix(name: str | None) -> str | None:
    """Fold a spelled-out Greek locus prefix onto its letter.

    The app groups metabolite rows by ``metaboliteName.lowercased()``, so
    "alpha-hydroxyalprazolam" and "α-hydroxyalprazolam" are two different
    metabolites as far as it is concerned, and alprazolam, etizolam and
    triazolam would each show two cards for one molecule, differing only in how
    the same letter was typed. One spelling, one card.
    """
    if not name:
        return name
    return _SPELLED_GREEK.sub(lambda m: f"{_SPELLED_GREEK_TO_LETTER[m.group(1).lower()]}-", name)


# "Oral 80-90%", "Oral: 84%.", "Oral 70% +/- 24%.", and pipe-joined multi-route
# strings ("Oral 85-90% | Insufflated 76-80%"). Pull (route, pct) per segment:
# pct is the first %-value or a range midpoint; segments with no % (e.g. "Oral
# [variable - first-pass]") yield no row. The raw segment is kept as the note.
def split_compound_name(name: str) -> tuple[str, list[str]]:
    """drug.community formats names as 'Primary (alias1, alias2)' — split."""
    if not name:
        return ("", [])
    if "(" in name and name.endswith(")"):
        base, parens = name.split("(", 1)
        return (base.strip(), [a.strip() for a in parens.rstrip(")").split(",") if a.strip()])
    return (name.strip(), [])


# Map source-specific route name spellings onto the canonical
# RouteOfAdministration raw values used by the iOS app's enum. The query
# layer relies on these strings matching across rows, so normalize here.
#
# Inhalation collapse: smoking, vaping, and vaporising are physiologically
# the same route — the substance enters via the lungs. Sources disagree on
# the label (PsychonautWiki "smoked", TripSit "inhalation", others "vaped"),
# which split the resolver and caused Cannabis to lose its 2–4 mg common
# dose data under "smoked" in favour of TripSit's 20–60 mg under "inhalation".
# Route alias table and `normalise_route` live in `routes.py` so both `sqlite.py`
# and `validate_curated.py` share one source of truth without a circular import.


# Name remap: when a source uses an alternate name for an existing canonical
# substance, redirect to the canonical name BEFORE row insertion so the
# duplicate substance row never gets created. Keyed by the lowercased
# alternate name; value is the canonical name we want to use everywhere.
#
# drug.community ingested "Cannabidiol" as a separate substance from PW's
# "CBD" entry, creating two parallel rows with different data attached.
# This map collapses them at the ingester.
_NAME_REMAP: dict[str, str] = {
    "cannabidiol": "CBD",
    "cannabichromene": "CBC",
    "cannabigerol": "CBG",
    # Wikidata's (±)-ephedrine, filed under a systematic name. Named at ingest
    # because structural dedup keeps the richer row's name, which was this one.
    "2-(methylamine)-1-phenyl-1-propanol": "Ephedrine",
    # Brand → generic for compounds whose brand record carries no InChIKey, so
    # the structural auto-dedup can't catch them. (The InChIKey connectivity
    # match handles all structurally-confirmed duplicates automatically.)
    "vyvanse": "Lisdexamfetamine",
    # Demerol is a BRAND, and it was sitting in the catalog as a canonical name —
    # carrying pethidine's own InChIKey (XADCESSVHJOZHK) and CID 4058, with
    # Morpheridine filed separately as though they were peers. Canonicalise to the
    # INN; Demerol survives as an alias. Same defect class as the PMA duplication.
    "demerol": "Pethidine",
    "focalin": "Dexmethylphenidate",
    # Wikidata long-form / synonym variants that never matched the enriched
    # canonical (different or absent InChIKey) and would otherwise be dropped as
    # content-less stubs — fold them so their name survives as a search alias.
    # LSD's systematic name wins the InChIKey dedup over the curated "LSD" row
    # (TripSit/drug.community/freeodwiki all ship the long form), leaving "LSD" an
    # alias. Remap at ingest so the common name is the canonical and the systematic
    # name folds to an alias — nobody calls it "Lysergic Acid Diethylamide".
    "lysergic acid diethylamide": "LSD",
    "crack": "Cocaine",
    "dxme": "DMXE",
    "4-chlorodiazepam": "4'-Chlorodiazepam",
    "md-php": "MDPHP",
    "dichloropane": "RTI-111",
    "eticyclidone": "O-pce",
    "mdnmp": "Pentylone",
    "dimethyltryptamine": "DMT",  # DMT = N,N-dimethyltryptamine
    "dimethyltryptamine fumarate": "DMT",  # DMT fumarate salt
    "dimethyltryptamine hydrochloride": "DMT",  # DMT HCl salt
    "indopan": "AMT",  # Indopan = brand name for α-methyltryptamine
    "5-bromodimethyltryptamine": "5-Bromo-DMT",  # same InChIKey ATEYZYQLBQUZJE
    "4-hydroxy-n,n diethyltryptamine": "4-HO-DET",  # same InChIKey OHHYMKDBKJPILO
    # "2-PA" is TripSit's RC-market label for plain cathinone — its own summary
    # says "amphetamine with the alpha-methyl replaced by ketone" (= β-keto-
    # amphetamine), it already carries `cathinone` and `2-Aminopropiophenone` as
    # aliases, and the row resolved to CID 107786 / PUAQLLVFLMYYJJ. drug.community
    # files the same name under the cathinone market. So the catalog was shipping
    # the parent of the whole cathinone class under a code name nobody searches,
    # while the name everybody searches — the khat alkaloid — resolved to nothing.
    # Remap so "Cathinone" is the canonical and "2-PA" survives as an alias.
    "2-pa": "Cathinone",
    # "Mephenmetrazine" is an AMBIGUOUS name and the catalog carried both readings
    # as separate rows. TripSit's entry is `pretty_name: "4-MPM"` with aliases
    # `4-mpm`/`4-methylphenmetrazine`, and nps-datahub files the same structure as
    # `4-MPH_(Mephenmetrazine)` — so on the RC side it means 4-methylphenmetrazine
    # (a ring methyl, mephedrone-style "me-"). PubChem, meanwhile, maps the name to
    # **phendimetrazine** — a different drug, methyl on the NITROGEN, CAS 634-03-7,
    # brand Bontril — which we also carry, correctly, under its own name.
    #
    # Fold to the unambiguous name, exactly as GHB/GBL was resolved: the two rows
    # really were one molecule (identical SMILES, and the stub had no InChIKey/CID/
    # CAS at all), but merging under "Mephenmetrazine" would have left a canonical
    # that half the world reads as the other drug.
    "mephenmetrazine": "4-Methylphenmetrazine",
    # AMT is the collision registry's merge winner for this molecule. FreeOD's
    # αMT page lists both names, which joins them under the long one unless
    # the long one folds here.
    "alpha-methyltryptamine": "AMT",
    # Brexanolone is the INN for allopregnanolone (Zulresso, curated row);
    # substance.wiki files the neurosteroid under Allopregnanolone with
    # Brexanolone as an alias, so fold onto Brexanolone and retain the alias.
    "allopregnanolone": "Brexanolone",
}


def remapped_record(name: str) -> bool:
    """A record whose own name `_NAME_REMAP` folds into another substance.

    Ingesters sort these after the substance's own record: a dose or duration
    is stored once per (substance, route, source, form), first writer wins, and
    TripSit's Adderall page should not decide Amphetamine's insufflated afterglow."""
    target = _NAME_REMAP.get(name.strip().lower())
    return target is not None and target.lower() != name.strip().lower()


# Same-compound clusters the structural auto-dedup leaves split because the
# members carry different/absent InChIKeys (RC analogues cataloged under a code
# name, a code name, AND a trivial name, each holding partial dose/duration
# data). Unlike _NAME_REMAP these fire AFTER all ingest+dedup, by exact current
# canonical name, so they consolidate whatever survived. Each tuple is
# (loser canonical, winner canonical, fold loser's aliases?). Verified synonyms
# only — never enantiomers or merely-related drugs.
_FORCE_MERGE: list[tuple[str, str, bool]] = [
    # "PMA" and "Para-Methoxyamphetamine" are one molecule under two names, and
    # BOTH displayed as "PMA" — two different dose ladders under one shown name.
    # The short-name row is a bare stub (no InChIKey, no formula, no CID), which
    # is exactly why structural dedup never matched it to the identified record
    # (NEGYEDYHPHMHGK / CID 31721). Fold into the identified one; "PMA" survives
    # as its alias and its display_name already reads PMA.
    ("PMA", "Para-Methoxyamphetamine", True),
    # Bisfluoro-modafinil (flmodafinil = bisfluoromodafinil = CRL-40,940)
    ("Bisfluoromodafinil", "Flmodafinil", True),
    ("CRL-40,940", "Flmodafinil", True),
    ("CRL-40-940", "Flmodafinil", True),
    # Fladrafinil = CRL-40,941
    ("CRL-40,941", "Fladrafinil", True),
    ("CRL-40-941", "Fladrafinil", True),
    # Desoxypipradrol = 2-DPMP (2-diphenylmethylpiperidine)
    ("Desoxypipradrol", "2-DPMP", True),
    # N-Ethylpentedrone = NEP = ethyl-pentedrone
    ("NEP", "N-Ethylpentedrone", True),
    ("Ethyl-pentedrone", "N-Ethylpentedrone", True),
    # Aspirin = acetylsalicylic acid (Aspirin is the recognizable canonical)
    ("Acetylsalicylic acid", "Aspirin", True),
    # "Methylphenidate-transdermal" (Daytrana) is a scraped stub for the patch —
    # same molecule as Methylphenidate, delivered transdermally, so it is a ROUTE
    # not a distinct drug. Fold it in (Daytrana survives as an alias); the patch
    # route lives on Methylphenidate via the curated transdermal route.
    ("Methylphenidate-transdermal", "Methylphenidate", True),
    # Same-InChIKey real duplicates dedup missed (not alias-linked).
    ("S-Ketamine", "Esketamine", True),  # esketamine IS the S-enantiomer (YQEZLKZALYSWHR)
    # Same-InChIKey connectivity-block duplicates that dedup left split because
    # BOTH rows carry their own dose/duration (the auto-merge gate only folds a
    # data-poor stub, never two data-rich rows). All verified same molecule.
    ("2-Bromodeschloroketamine", "Bromoketamine", True),  # XPMMBFIMXKSQIQ
    ("Phenazolam", "Clobromazolam", True),  # BUTCFAZTKZDYCN (phenazolam = vendor name)
    ("Sonata", "Zaleplon", True),  # HUNXMJYCHXQEGX (brand → generic)
    ("N,N-diethyltryptamine", "DET", True),  # LSSUMOWDTKZHHT
    ("3-Fluorophenmetrazine", "3-FPM", True),  # VHYVKJAQSJCYCK
    ("Eticyclidone", "O-pce", True),  # IDLSBAANXISGEI
    ("4-Fluoromethylphenidate", "4F-MPH", True),  # XISBAJBPDVRSPG
    # Name-variant duplicates (abbreviation / brand / INN / vitamer / dev-code)
    # the structural pass missed — different or absent InChIKeys.
    ("4-MTA", "4-Methylthioamphetamine", True),  # 4-MTA stub carried a wrong key
    ("Albuterol", "Salbutamol", True),  # US adopted name → INN
    ("Cyanocobalamin", "Vitamin B12", True),
    ("Thiamine", "Vitamin B1", True),
    ("Tryptophan", "L-Tryptophan", True),
    ("Valproic Acid", "Valproate", True),
    ("SEP-225289", "Dasotraline", True),  # development code → name
    ("Etazene", "Etodesnitazene", True),
    # Hyphenation variant of one fentanyl analogue; both rows carry CAS
    # 82003-75-6 and each lists the other's spelling as an alias, but the
    # hyphenated stub has no SMILES at all, so the structural pass cannot see
    # (or re-verify) the pair. Winner holds the full identifiers and 4 dose rows.
    ("Acryl-fentanyl", "Acrylfentanyl", True),
    # One compound, CAS 1443-58-9 on both rows. The loser's "Butry" is a
    # misspelling of "Butyr" but it carries the InChIKey/CID (which COALESCE
    # into the winner); the correctly-spelled full-name row holds the 3 dose
    # rows and no SMILES, so the structural pass cannot reach the pair.
    ("4-MeO-Butryfentanyl", "4-Methoxybutyrfentanyl", True),
    # Dramamine is dimenhydrinate's brand — the curated dimenhydrinate.json
    # already lists it as an alias, but a scraped brand stub (no CAS/InChIKey,
    # its own aliases are just "dimenhydrinate"/"gravol"/茶苯海明) survived as a
    # separate row. Same pattern as Sonata → Zaleplon.
    ("Dramamine", "Dimenhydrinate", True),
    ("4-CMA", "4-Chloromethamphetamine", True),
    ("Mexamine", "5-Methoxytryptamine", True),
    # Dexedrine is the brand for dextroamphetamine (it already lists it as an
    # alias); no InChIKey on the brand stub + data on both sides kept them split.
    ("Dexedrine", "Dextroamphetamine", True),
    # Greek/Latin spelling variant the capital-Greek normalise() fold can't
    # reach (βH spelled out as "BOH"). Keep the curated β-hydroxy canonical.
    ("BOH-2C-B", "βH-2C-B", True),
    # Viagra is Sildenafil's brand. The pyrls extract supplies a bare "Viagra"
    # row (mechanism only, no InChIKey), which survives ingest+dedup as its own
    # entry beside the generic — _NAME_REMAP fires at ingest and can't reach the
    # extract path. Fold it into the INN; "Viagra" survives as an alias (already
    # on Sildenafil).
    ("Viagra", "Sildenafil", True),
    # Same-drug rows that collide on an EXACT InChIKey (a dronabinol brand, split
    # RC dupes). Sourced from the unified collision registry so the disposition
    # lives in one place — see data/curated/inchikey-collisions.json.
] + collision_registry.force_merge_tuples()

# Distinct compounds whose source InChIKeys collide on the connectivity block
# (one record carries a wrong key) and must NEVER fuse in dedup. Derived from the
# unified collision registry (data/curated/inchikey-collisions.json) so this
# guard, the forced-merge pass, and the overlay-integrity test share one source
# of truth instead of drifting apart. Names normalized here; the registry stores
# raw canonical names.
_DO_NOT_MERGE: set[frozenset[str]] = {
    frozenset(normalise(n) for n in pair) for pair in collision_registry.do_not_merge_pairs()
}

# Force a specific canonical display casing for names that arrive mis-cased and
# that smart_title_case can't fix (all-caps like "MELATONIN", or mixed-case
# chemistry conventions like AcO / NBOMe). Keyed on normalise(name).
# A pin that keeps a mis-cased shipped name ("O-pce", "A-pvp") holds the
# journal identity only; the title people read comes from `_DISPLAY_CASE` or
# `display_casing_from_sources`.
_CANONICAL_CASE: dict[str, str] = {
    "lsa": "LSA",  # was Lsa
    # 2C = phenethylamine class, uppercase C (the fused "2c" segment carries a
    # digit so chem_caps skips it; bare 2C-B/2C-I arrive cased from source).
    "bk-2c-b": "bk-2C-B",
    "bk-2c-i": "bk-2C-I",
    "bh-2c-b": "βH-2C-B",  # β-hydroxy-2C-B (capital-Β source folds to a Latin key)
    # Cathinones / piperazines / RCs whose lowercase-from-source names get
    # title-cased to "Mdpv"/"Bzp" — these are acronyms and read ALL CAPS.
    "mdpv": "MDPV",
    "mdai": "MDAI",
    "mdpa": "MDPA",
    "mdphp": "MDPHP",
    "2c-ip": "2C-IP",
    "25ip-nbome": "25Ip-NBOMe",
    "3-meo-pcmo": "3-MeO-PCMO",
    "3-meo-pcpr": "3-MeO-PCPR",
    "3-meo-pcpy": "3-MeO-PCPY",
    "4-ho-mcpt": "4-HO-MCPT",
    "5-bpdi": "5-BPDI",
    "5-dbfpv": "5-Dbfpv",
    "5f-akb48": "5F-Akb48",
    "5-meo-dibf": "5-MeO-DIBF",
    "5-meo-nipt": "5-MeO-NIPT",
    "ab-chminaca": "Ab-chminaca",
    "ab-fubinaca": "Ab-fubinaca",
    "a-pvp": "A-pvp",
    "o-desmethyltramadol": "O-desmethyltramadol",
    "o-pce": "O-pce",
    "rti-111": "RTI-111",
    "mbdb": "MBDB",
    "mbzp": "MBZP",
    "bzp": "BZP",
    "dmaa": "DMAA",
    "mpa": "MPA",
    "pce": "PCE",
    "aet": "AET",
    "lsz": "LSZ",
    "pma": "PMA",
    "mcpp": "mCPP",  # meta-chlorophenylpiperazine — lowercase locant m
    "pipt": "PiPT",  # propyl-isopropyltryptamine — camel morpheme
}


# Per-substance tag blocklist: tags a source wrongly attaches to the keyed
# substance. Keys are normalized canonical names; values are tags to drop.
# Applied AFTER dedup so it catches tags inherited from a merged-in stub
# (e.g. Wikidata's LSD record tags it "phenethylamine", though it is a tryptamine /
# lysergamide, and "no-human-data", though it is the most-studied psychedelic).
# Dropping these changes no classification: LSD keeps recreational lineage via
# its category + lysergamide/tryptamine/TIHKAL/common tags.
_TAG_BLOCKLIST: dict[str, set[str]] = {
    "lsd": {"no-human-data", "phenethylamine"},
    # An endogenous mu-opioid tetrapeptide (Tyr-Pro-Trp-Phe-NH2), tagged by a bad
    # wikidata ingest as a 5-HT2A-agonist phenethylamine tryptamine DOx, all four
    # at once. That ingest also categorizes the row Psychedelic (pinned to Peptide
    # in _CATEGORY_OVERRIDES).
    "endomorphin-1": {"5-HT2A-agonist", "DOx", "phenethylamine", "tryptamine"},
    # An endogenous hormone / OTC sleep aid mis-tagged as a recreational TIHKAL
    # tryptamine (erowid-tihkal false-match) with "no-human-data", though it is
    # among the best-studied supplements. Category pinned to Supplement via
    # curated; strip the rec/quality tags so it doesn't read as a psychedelic.
    "melatonin": {"no-human-data", "TIHKAL"},
    # Propranolol is not a strong clinical CYP2D6 inhibitor (FDA DDI table); Fluoxetine
    # is a weak, not moderate, clinical CYP3A4 inhibitor. Both tags generated false alerts.
    "propranolol": {"CYP2D6-MBI"},
    "fluoxetine": {"CYP3A4-inhibitor-moderate"},
}

# Final removal blocklist: rows that are NOT consumable substances and should
# never reach the app. Keyed on normalise(canonical_name). Distinct from the
# medtap protein-name regex (which fires at ingest): these are arbitrary
# non-drug entries (enzymes, lab reagents, hoaxes) that slipped through from
# any source. Verified non-substances only.
_REMOVE_NAMES: set[str] = {
    normalise("Tetrakis(2-Methoxyisobutylisocyanide)Copper(I) Tetrafluoroborate"),
    # Periodic-table / biomolecule entries that aren't consumable substances —
    # this is a substance tracker, not a chemistry catalog. (Calcium / Iodine /
    # Lithium / Potassium / Sodium stay: they're real supplements / medications.)
    normalise("DNA"),
    normalise("Silver"),
    normalise("Hydrogen"),
    # Pharmacologically inactive modafinil metabolites — not consumable/loggable
    # substances (no wake-promoting activity, no human dosing). PROVIGIL label
    # (DailyMed set id 0391f182-1958-9fef-a944-53b229ce99e7) §12.1: the two
    # metabolites "do not appear to contribute to the CNS-activating
    # properties of modafinil"; §12.3: inactive in preclinical models.
    normalise("Modafinil acid"),
    normalise("Modafinil sulfone"),
    # Pharmacologically inactive compounds without human dosing.
    normalise("C30-NBOMe"),
    normalise("Dimethylone"),
}

# Tags that mark a row as pharmacologically inert / fake. A substance carrying
# any of these AND with no dose data AND no curated file is dropped as clutter
# (PV-9/PV-10/4-CIC/Methoxypiperamide-class inert RCs). Recreational provenance
# or a dose ladder protects it (we never drop something with real data).
_INERT_TAGS: set[str] = {
    "inactive",
    "not-psychoactive",
    "no-known-active-pharmacology",
    "hoax",
    "hoax-or-urban-legend",
}


# Per-substance alias blocklist: aliases that sources sometimes provide for
# the keyed substance but that refer to a structurally distinct compound.
# drug.community + a few other sources list "THC", "CBD", "Dronabinol",
# "Epidiolex", and similar specific molecule names as aliases of "Cannabis"
# (the plant). They're not — they're individual constituents OF the plant,
# and the app already carries them as separate substance entries. Surfacing
# them as Cannabis aliases makes the search results misleading and conflates
# logging a joint with logging a pure-cannabinoid product.
#
# Keys are normalized canonical names (lowercase). Values are sets of
# normalized alias strings to drop on insert.
_ALIAS_BLOCKLIST: dict[str, set[str]] = {
    # Generic chemical-class names that upstream pages attached to one specific
    # member, plus a wrong-molecule family code ("25I" on 2C-I — 25I is the
    # µg-dosed N-benzyl series, not mg-dosed 2C-I).
    "2c-p-nbome": {"nbome"},
    "n-desethylprotonitazene": {"nitazene"},
    "2c-i": {"25i"},
    # FreeOD's kava page lists "ava", which is also apovincaminic acid (AVA),
    # vinpocetine's metabolite.
    "kava": {"ava"},
    # FreeOD's α-PiHP page lists α-PHP's systematic name among its own; α-PiHP is
    # the isohexyl isomer, so the name stays on alpha-Pyrrolidinohexiophenone.
    "alpha-pihp": {"alpha-pyrrolidinohexiophenone"},
    # ── The arylcyclohexylamine tangle (SAFETY) ──────────────────────────────
    # Three distinct molecules, cross-wired so that two of the names resolved to
    # the wrong compound. This is the one dissociative family where getting the
    # identity wrong actually kills people — samples sold as ketamine that turn
    # out to be a 2'-oxo-PCE.
    #
    #   2-Fluorodeschloroketamine  CNC1(CCCCC1=O)c1ccccc1F      N-METHYL, 2-F
    #   Canket                     CCNC1(CCCCC1=O)c1ccccc1F     N-ETHYL,  2-F (ortho)
    #   Fluorexetamine             CCNC1(CCCCC1=O)c1cccc(c1)F   N-ETHYL,  3-F (meta)
    #
    # 2-FDCK is the N-methyl compound and has no business carrying either
    # N-ethyl name; Canket is the ortho isomer and must not answer to FXE or
    # 3-FXE, which are the meta compound's names. Canket keeps 2-FXE, which is
    # correctly its own.
    "2-fluorodeschloroketamine": {"canket", "fluorexetamine"},
    "canket": {"fluorexetamine", "fxe", "3-fxe"},
    # The plant has its own row; the molecule keeps only its own names.
    "ibogaine": {"tabernanthe iboga", "t. iboga root bark"},
    # FreeOD's 2-MMSB article is titled 鼠尾草素乙, which is salvinorin B itself.
    "2-methoxymethyl-salvinorin b": {"鼠尾草素乙"},
    # PiHKAL compounds with rows of their own, listed by other sources as names
    # of a neighbor: MDPH is 3,4-methylenedioxyphentermine, Ψ-2C-T-4 the
    # 2,6-dimethoxy isomer of 2C-T-4, and TMPEA (#168) the 2,4,5 isomer of
    # mescaline.
    "mdphp": {"mdph"},
    "2c-t-4": {"psi-2c-t-4"},
    # Lean is promethazine-codeine syrup and has its own row, dosed in mL.
    "codeine": {"lean", "purple drank", "syrup"},
    # Same tangle, methoxy edition: 2-MeO-ketamine is the ortho compound
    # (CNC1(CCCCC1=O)c1ccccc1OC); MXM, methoxmetamine, is the meta one.
    # drug.community's 2-MeO-ketamine page lists MXM among its names.
    "2-meo-ketamine": {"mxm"},
    # GHB carries the names of its two PRODRUGS. They are separate substances in
    # this DB with their own ladders — and, critically, dosed in **millilitres**
    # where GHB is dosed in **grams**, so a reader who searched "GBL" and landed
    # on GHB's ladder got both the wrong compound and the wrong unit.
    #
    # The Chinese names were the same error, unnoticed because nobody reading the
    # English screen sees them: 内酯 is *lactone*, so every 内酯 name here is GBL,
    # not GHB. They move to gbl.json so zh recall improves rather than vanishing.
    # GHB keeps 羟基丁酸 (hydroxybutyric acid) and the Xyrem/oxybate names.
    #
    # NOT blocked, deliberately: G, Liquid Ecstasy, Liquid X, Scoop. Those street
    # names really are used for both compounds — that ambiguity is the world's,
    # not the data's, and dropping them would break real searches.
    "ghb": {
        "gbl",
        "1,4-bd",
        "γ-丁内酯",
        "4-丁内酯",
        "γ-羟基丁酸内酯",
        "4-羟基丁酸内酯",
        "氧杂环戊烷-2-酮",
    },
    "cannabis": {
        # Δ⁹-THC and CBD: distinct molecules with entries of their own
        "thc",
        "delta-9-thc",
        "delta-9 thc",
        "δ9-thc",
        "dronabinol",
        "cbd",
        "cannabidiol",
        "epidiolex",
        # Mixtures and prepared products — not synonyms for raw cannabis
        "nabiximols",
        "thc+cbd",
        "tetrahydrocannabinol+cannabidiol",
    },
    # Plant / preparation aliased onto the active MOLECULE (each has its own entry).
    "mescaline": {
        "tmpea",
        "peyote",
        "san pedro",
        "san-pedro",
        "san",
        "peyote alkaloid",
        "san pedro/trichocereus cactus alkaloid",
    },
    "caffeine": {"coffee"},
    # Hyoscine butylbromide (Buscopan) is butylscopolamine, a quaternary ammonium
    # held outside the brain: a peripheral gut antispasmodic, a different drug.
    # Sources list it among scopolamine's synonyms with the qualifier in a
    # parenthetical, which _add_alias strips.
    "scopolamine": {
        "hyoscine butylbromide",
        "butylscopolamine",
        "scopolamine butylbromide",
        "buscopan",
    },
    # Distinct compounds wrongly cross-aliased (dangerous in a HR tracker).
    # "ma" = methamphetamine abbrev. "tenamfetamine" is the INN of **MDA**, not
    # MDMA (PubChem CID 1614, C10H13NO2, vs midomafetamine CID 1615, C11H15NO2) —
    # it is already correctly attached to the MDA record; here it pointed one
    # methyl group away.
    "mdma": {"ma", "tenamfetamine"},
    "methylone": {"molly", "bath salt"},  # Molly = MDMA slang
    "5-htp": {"l-tryptophan", "tryptophan"},  # distinct precursor
    "melatonin": {"5-mt"},
    "diphenhydramine": {"dimenhydrinate", "fexofenadine", "meclizine"},
    "4-ho-met": {"ethocin"},  # ethocin = 4-HO-DET
    "dextromethorphan": {"duract"},  # bromfenac (an NSAID)
    # No "methylphenidate" entry: fold_isomer_families() folds Dexmethylphenidate
    # INTO Methylphenidate as the isomer='D' form, with Focalin surviving as a
    # facet-annotated brand alias, so both are meant to be its aliases.
    # medtap (FDA product labels) cross-drug contamination: a combo-product or
    # related-drug label leaked another compound's name in as an alias. Each
    # alias below names a DIFFERENT substance that has its own entry — dangerous
    # in a dose tracker (searching the alias resolves to the wrong drug).
    "salicylic acid": {"bismuth", "ibuprofen", "ibuprofen sodium", "magnesium"},
    "loratadine": {"fexofenadine"},
    "famotidine": {"ranitidine"},
    "epinephrine": {"bupivacaine"},
    "estradiol": {"ethynodiol"},
    "d-glucose": {"heparin"},
    "aluminum hydroxide": {"calcium"},
    "bismuth subsalicylate": {"bismuth"},
    "docusate/sennosides": {"sennosides"},
    # TripSit lists "2-phenylacetamide" as an alias of its "2-PA" entry
    # (canonicalized to Cathinone, see _NAME_REMAP). Phenylacetamide is C8H9NO,
    # a non-psychoactive amide — not the C9H11NO β-keto-amphetamine the entry's
    # own summary, dose ladder and InChIKey describe. It is the abbreviation
    # being back-expanded wrongly, and it makes a search for an inert amide land
    # on a stimulant's ladder.
    "cathinone": {"2-phenylacetamide"},
    # The structural merge of the mangled "E; ESCALINE" row would otherwise
    # re-attach that broken synonym list ('E' is the PiHKAL code) as an alias.
    "escaline": {"e; escaline"},
}


# Class-keyed dose-magnitude invariants. Same family as the existing
# tier-inversion / tier-regression / ambiguous-unit guards in `add_dose`,
# but informed by chemistry rather than purely structural shape. The
# guard targets the failure mode the audit caught most often: a row
# with a single tier value, structurally consistent (no inversion, no
# regression), but with the magnitude grossly wrong for the chemistry
# (e.g. TripSit's Valerylfentanyl bare "50 mg" — a single tier, valid
# unit, but ~100× lethal for a fentanyl-class opioid).
#
# Tags chosen for high precision: each identifies a class whose safe
# maximum dose is well under the ceiling regardless of route. We
# deliberately avoid broader tags (e.g. plain `nitazene` without an
# explicit potency marker) because they include weaker analogs like
# Clonitazene where upstream values may be legitimately higher.
_CLASS_DOSE_CEILING_MG: dict[str, float] = {
    # Fentanyl-class opioids: every clinically-used route fits in <2 mg.
    "fentanyl-class-potency": 2.0,
    # Nitazenes flagged as extreme-potency (etonitazene & friends).
    # `extreme-potency` also covers designer-benzos (clonazolam etc.)
    # whose heavy doses are at most ~2 mg, so the same ceiling fits.
    "extreme-potency": 2.0,
    "ultra-high-potency": 2.0,
    # Benzodiazepines: most max-therapeutic single doses are ≤100 mg, but
    # legacy compounds like Tetrazepam (50–200 mg) and Cinolazepam (≤120
    # mg in some references) sit higher. Ceiling at 300 mg preserves
    # those while still catching obvious unit confusion (e.g. Halazepam
    # "3600 mg" from a row whose value is really a daily-total artefact).
    "benzodiazepine": 300.0,
    "designer-benzo": 300.0,
    "triazolobenzodiazepine": 300.0,
    # Lysergamides: LSD threshold ~15 µg, heavy ~300 µg. 5 mg = 5000 µg,
    # which is well above every entry in the DB but flags obvious
    # mg/µg unit confusion (e.g. a `light 100 mg` LSD row).
    "lysergamide": 5.0,
}


# One spelling per mass unit. Upstreams type the micro prefix at least four
# ways and the app converts on an exact string match, so unfolded "μg" (GREEK
# SMALL LETTER MU, U+03BC) and "µg" (MICRO SIGN, U+00B5) would be two units, and
# a ladder in the unknown one converts to nothing, suppressing the sub-milligram
# precision warning on exactly the drugs that need it (LSD, fentanyl). Bare
# spellings only: a qualified unit ("mg (freebase)") states a basis and a rate
# ("µg/hr") is not a mass, and folding either onto plain mg erases that.
_CANONICAL_MASS_UNIT = {
    **dict.fromkeys(("µg", "μg", "ug", "mcg", "microgram", "micrograms", "mcgs", "ugs"), "µg"),
    **dict.fromkeys(("mg", "mgs", "milligram", "milligrams"), "mg"),
    **dict.fromkeys(("g", "gs", "gram", "grams", "gm"), "g"),
}


#: Dose units that name no quantity. A "unit" of alcohol is a standard drink,
#: which is 8 g of ethanol in the UK, 10 g in Australia and 14 g in the US.
UNQUANTIFIED_DOSE_UNITS = frozenset({"unit", "units"})


def canonical_mass_unit(unit: str | None) -> str | None:
    """Fold a bare mass unit onto one spelling; anything else passes through."""
    if unit is None:
        return None
    return _CANONICAL_MASS_UNIT.get(unit.strip().lower(), unit)


def unit_to_mg_factor(unit: str | None) -> float | None:
    """Milligram multiplier for a dose unit string. None for non-mass units
    (mg/kg, per-day, seeds, IU, sprays, ml, %): those rows can't be
    magnitude-checked against the class ceiling and pass the invariant gate
    unchanged."""
    if unit is None:
        return 1.0
    u = unit.lower().strip()
    if not u:
        return 1.0
    # Reject anything with per-kg, per-day, per-hour-of-non-mass,
    # salt/freebase qualifiers — the bare numeric tier value is not a
    # direct mass and the invariant doesn't apply cleanly. (Note: pure
    # `µg/hr` patch units ARE handled below, since the numeric value
    # is still a microgram quantity.)
    if "/kg" in u or "/day" in u or "/24h" in u:
        return None
    if u in ("mg", "mgs"):
        return 1.0
    if u in ("g", "gram", "grams"):
        return 1000.0
    if u in ("µg", "ug", "mcg", "μg", "micrograms"):
        return 0.001
    # Patch / per-hour delivery rates: the numeric magnitude check still
    # applies — a "100 µg/hr" patch's numeric is in micrograms.
    if u in ("µg/hr", "ug/hr", "mcg/hr", "mcg/hour", "mcg/hr (patch)"):
        return 0.001
    # Anything else (seeds, drops, sprays, IU, ml, mg-with-qualifier-text,
    # percentages) can't be safely interpreted — skip the check.
    return None


# ---------------------------------------------------------------------------
# Build pipeline
# ---------------------------------------------------------------------------


class Build:
    def __init__(self, db: sqlite3.Connection):
        self.db = db
        self.cur = db.cursor()
        self.source_ids: dict[str, int] = {}
        # Pyrls record name -> substance id, filled by ingest_pyrls so the mechanism
        # lines keyed by that name land on the same row without a second resolve.
        self._pyrls_sids: dict[str, int] = {}
        # Normalized salt-variant names (Magnesium Citrate, …) folded into a
        # salt-family parent — protected from the chemnoise alias purge so the
        # variant stays searchable. Populated by fold_salt_families().
        self.salt_alias_protect: set[str] = set()
        # Normalized isomer-variant names + brands (Dexmethylphenidate, Focalin,
        # Esketamine, …) folded into a racemic parent — protected from BOTH the
        # strip_stereo chiral-alias drop and the chemnoise purge so they stay
        # searchable. Populated by fold_isomer_families().
        self.isomer_alias_protect: set[str] = set()
        # `pk_routes` rowids that reached a racemic parent by folding one of its
        # enantiomers in. The rows stay (the pharmacology engine reads a coherent
        # PK row and needs them) but `derive_half_lives_from_pk` must not promote
        # their t½ into the parent's single `half_lives` value. See
        # _drop_variant_half_lives.
        self.isomer_pk_rowids: set[int] = set()
        self.substance_ids: dict[str, int] = {}  # normalised_name -> id
        # normalized preparation name -> the ingredient name its curated file
        # gives, resolved to an id by populate_active_ingredients() once every
        # substance exists.
        self._active_ingredients: dict[str, str] = {}
        self.citation_cache: dict[tuple[str | None, int | None, str | None], int] = {}
        self._doi_to_pmid, self._pmid_to_doi = _load_identifier_xref()
        # Per-substance union of tags seen across every source so far. The
        # tag-keyed dose-magnitude gate in `add_dose` consults this; populated
        # by `add_tag`.
        self.substance_tags: dict[int, set[str]] = defaultdict(set)
        # Whitelisted PW effect strings that resolved to no controlled-vocab
        # entry (vocab_id NULL). Surfaced as curation candidates at build end —
        # no-silent-caps: they still ship (raw `text` is the fallback).
        self.effect_vocab_unmatched: Counter[str] = Counter()
        self.stats: dict[str, int] = defaultdict(int)
        # Rejected inputs, kept alongside the counter that drops them. A count
        # says how much was refused; only the values say *why*, and the answer
        # is often a wrong character (µ U+00B5 vs μ U+03BC, an en dash for a
        # hyphen) rather than data the rule was written to catch. Set
        # PIRU_REJECTS=<path> to write them; off by default.
        self.rejects: dict[str, list[dict]] = defaultdict(list)
        #: Identifier columns a source was allowed to overwrite, one dict per
        #: write, for the build report — an overwrite that leaves no trace is
        #: indistinguishable from the corruption it replaced.
        self.corrections: list[dict] = []
        #: dose.wiki's chemistry per joined substance id, applied as corrections
        #: after the PubChem reconciliation passes.
        self.dosewiki_claims: dict[int, dict[str, str]] = {}
        #: Rows an ingester refused on the grounds a dose gate would use (a
        #: Shulgin no-activity bound, a tag ceiling); they join the gate report.
        self.ingest_gate_hits: list[dose_gates.GateHit] = []
        #: Upstream dose and duration values the build could not read, or read
        #: only part of, written to UPSTREAM_DROPS for reporting upstream.
        self.upstream_drops: list[dict] = []

    def note_upstream_drop(
        self, source: str, sid: int | None, route: str, field: str, raw, reason: str
    ) -> None:
        """Record one upstream value the build refused or truncated."""
        name = None
        if sid is not None:
            row = self.cur.execute(
                "SELECT canonical_name FROM substances WHERE id = ?", (sid,)
            ).fetchone()
            name = row[0] if row else None
        self.upstream_drops.append(
            {
                "source": source,
                "substance": name,
                "route": normalise_route(route or "") or route,
                "field": field,
                "raw": raw if isinstance(raw, str) else json.dumps(raw, ensure_ascii=False),
                "reason": reason,
            }
        )

    # ---- seeds ----

    def seed_sources(self) -> None:
        for prio, (slug, name, desc) in enumerate(SOURCES, start=1):
            self.cur.execute(
                "INSERT INTO sources(slug, display_name, description, default_priority, default_enabled) VALUES (?, ?, ?, ?, 1)",
                (slug, name, desc, prio),
            )
            self.source_ids[slug] = self.cur.lastrowid
        self.seed_source_field_priority()

    def seed_source_field_priority(self) -> None:
        """Write the per-field rank overrides declared in SOURCE_FIELD_PRIORITY.

        The stored rank is the anchor source's position plus one, so the
        override reads as "directly beneath <anchor> for this field" rather than
        as a magic number that has to be recomputed whenever SOURCES changes.
        """
        ranks = {slug: index for index, (slug, _, _) in enumerate(SOURCES)}
        for field, slug, after, note in SOURCE_FIELD_PRIORITY:
            self.cur.execute(
                "INSERT INTO source_field_priority(field, source_id, priority, note) "
                "VALUES (?, ?, ?, ?)",
                (field, self.source_ids[slug], ranks[after] + 1, f"directly after {after}. {note}"),
            )

    def seed_effect_vocab(self) -> None:
        """Seed the controlled effect vocabulary (Track 1 localization).

        Populates ``effect_vocab`` (slug + category) and ``effect_vocab_labels``
        (en + curated zh-Hans/zh-Hant). Must run after ``seed_sources`` and
        before any ingest, so the FK from ``effects.vocab_id`` is satisfiable
        (foreign_keys is ON). The English label + category come from the PW SEI
        whitelist; zh labels from the curated crosswalk JSON.
        """
        for vid, (_en_label, category) in EFFECT_VOCAB.items():
            self.cur.execute(
                "INSERT INTO effect_vocab(vocab_id, category) VALUES (?, ?)",
                (vid, category),
            )
        for vid, language, label, machine_translated in vocab_labels():
            self.cur.execute(
                "INSERT INTO effect_vocab_labels(vocab_id, language, label, machine_translated) VALUES (?, ?, ?, ?)",
                (vid, language, label, machine_translated),
            )
        self.stats["effect_vocab"] = len(EFFECT_VOCAB)

    # ---- citations ----

    def cite(self, ref: str | None) -> int | None:
        if not ref:
            return None
        doi, pmid, url, title = parse_reference(ref)
        if (doi, pmid, url) == (None, None, None):
            return None
        if is_identifier_citation(doi, pmid, url, title):
            self.stats["citations_dropped_identifier"] = (
                self.stats.get("citations_dropped_identifier", 0) + 1
            )
            return None

        # Cross-fill DOI↔PMID from the papers cache so that "pmid:27216487"
        # and "doi:10.1016/j.euroneuro.2016.05.001" collapse onto one row.
        if doi and not pmid:
            pmid = self._doi_to_pmid.get(doi)
        elif pmid and not doi:
            doi = self._pmid_to_doi.get(pmid)

        key = (doi, pmid, url)
        if key in self.citation_cache:
            cid = self.citation_cache[key]
            if title:
                self.cur.execute(
                    "UPDATE citations SET title=COALESCE(title, ?) WHERE id=?", (title, cid)
                )
            return cid

        # A prior call may have inserted this paper under the other identifier
        # (or with a different URL) before the cross-fill resolved it.
        existing_cid = None
        if doi or pmid:
            clauses, params = [], []
            if doi:
                clauses.append("doi = ?")
                params.append(doi)
            if pmid:
                clauses.append("pmid = ?")
                params.append(pmid)
            row = self.cur.execute(
                f"SELECT id FROM citations WHERE {' OR '.join(clauses)}",
                params,
            ).fetchone()
            if row:
                existing_cid = row[0]
                self.cur.execute(
                    "UPDATE citations SET doi=COALESCE(doi, ?), pmid=COALESCE(pmid, ?), title=COALESCE(title, ?) WHERE id=?",
                    (doi, pmid, title, existing_cid),
                )
                self.stats["citations_deduped"] = self.stats.get("citations_deduped", 0) + 1

        if existing_cid:
            cid = existing_cid
        else:
            try:
                self.cur.execute(
                    "INSERT INTO citations(doi, pmid, url, title) VALUES (?, ?, ?, ?)",
                    (doi, pmid, url, title),
                )
                cid = self.cur.lastrowid
            except sqlite3.IntegrityError:
                row = self.cur.execute(
                    "SELECT id FROM citations WHERE doi IS ? AND pmid IS ? AND url IS ?",
                    (doi, pmid, url),
                ).fetchone()
                cid = row[0]
                if title:
                    self.cur.execute(
                        "UPDATE citations SET title=COALESCE(title, ?) WHERE id=?", (title, cid)
                    )

        self.citation_cache[key] = cid
        # Also cache under partial keys so later lookups hit regardless of
        # which identifier form the enrichment uses.
        if doi:
            self.citation_cache[(doi, None, None)] = cid
        if pmid:
            self.citation_cache[(None, pmid, None)] = cid
        return cid

    # ---- substances ----

    def upsert_substance(
        self,
        name: str,
        *,
        aliases: list[str] | None = None,
        inchikey: str | None = None,
        pubchem_cid: int | None = None,
        cas: str | None = None,
        iupac: str | None = None,
        smiles: str | None = None,
        formula: str | None = None,
        molecular_weight: float | None = None,
        regulatory_status: str | None = None,
        source_slug: str | None = None,
    ) -> int | None:
        name = (name or "").strip()
        if not name:
            return None
        # Fold capital-Greek look-alikes (ΑMT → AMT) in the *display* name too,
        # not just the dedup key, so whichever source lands first the survivor
        # shows the Latin spelling. Lowercase α/β are left as-authored.
        name = name.translate(_GREEK_CAPS_TO_LATIN)
        # Single choke-point for blocking IUPAC chemistry noise from any
        # ingester (wikidata SPARQL, drug.community, enrichment).
        if is_chemistry_noise(name) or is_charge_state_name(name):
            return None
        # Never let a non-Latin (Chinese) IUPAC name land — PubChem supplies the
        # English systematic name (see apply_pubchem_computed).
        iupac = latin_iupac(iupac)
        # Collapse known alt-names onto their canonical entry so a source
        # supplying "Cannabidiol" merges into the existing "CBD" row instead
        # of creating a parallel one. The original name still gets preserved
        # as an alias of the canonical via the caller's aliases list.
        remapped = _NAME_REMAP.get(name.lower())
        if remapped is not None and remapped.lower() != name.lower():
            original_name = name
            name = remapped
            # Keep the original as an alias so it's still searchable.
            aliases = list(aliases or [])
            if original_name not in aliases:
                aliases.append(original_name)
            self.stats.setdefault("name_remapped", 0)
            self.stats["name_remapped"] += 1
        name = smart_title_case(name)
        name = chem_caps(name)
        name = _CANONICAL_CASE.get(normalise(name), name)
        norm = normalise(name)
        if norm in self.substance_ids:
            sid = self.substance_ids[norm]
            # Backfill identifier columns if we now have something better
            self.cur.execute(
                "UPDATE substances SET inchikey = COALESCE(inchikey, ?), pubchem_cid = COALESCE(pubchem_cid, ?), cas = COALESCE(cas, ?), iupac_name = COALESCE(iupac_name, ?), smiles = COALESCE(smiles, ?), formula = COALESCE(formula, ?), molecular_weight = COALESCE(molecular_weight, ?), regulatory_status = COALESCE(regulatory_status, ?) WHERE id = ?",
                (
                    inchikey,
                    pubchem_cid,
                    cas,
                    iupac,
                    smiles,
                    formula,
                    molecular_weight,
                    regulatory_status,
                    sid,
                ),
            )
        else:
            try:
                self.cur.execute(
                    "INSERT INTO substances(canonical_name, normalized_name, inchikey, pubchem_cid, cas, iupac_name, smiles, formula, molecular_weight, regulatory_status) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        name,
                        norm,
                        inchikey,
                        pubchem_cid,
                        cas,
                        iupac,
                        smiles,
                        formula,
                        molecular_weight,
                        regulatory_status,
                    ),
                )
                sid = self.cur.lastrowid
            except sqlite3.IntegrityError:
                # Race on canonical_name — happens when name normalizes to existing entry
                row = self.cur.execute(
                    "SELECT id FROM substances WHERE canonical_name = ?", (name,)
                ).fetchone()
                if not row:
                    return None
                sid = row[0]
            self.substance_ids[norm] = sid
            self.stats["substances"] += 1

        # Sorted so alias rows insert in a stable order regardless of how the
        # caller built the list (many sources pass a set-derived list, whose
        # iteration order is randomized by str hashing — see _add_alias). This
        # keeps the built DB byte-reproducible across runs.
        for alias in sorted(aliases or []):
            self._add_alias(sid, alias, source_slug)
        return sid

    # A trailing "(...)" annotation sources tack onto brand names, e.g.
    # "OxyContin (ER oxycodone)" → "OxyContin", "Nicorette (gum, brand)".
    _ALIAS_PAREN_RE = re.compile(r"\s*\([^()]*\)\s*$")

    #: Unicode dashes that look identical to a hyphen but are not one. Sources
    #: mix them freely (Canket writes "2‑FXE" with U+2011 beside the ASCII
    #: spelling), and unfolded, every dedup, blocklist and collision check sees
    #: two different aliases, so an empty duplicate row survives beside a
    #: populated one. Folded to ASCII on the way in.
    _DASH_VARIANTS = str.maketrans(
        {
            "‐": "-",  # hyphen
            "‑": "-",  # non-breaking hyphen
            "‒": "-",  # figure dash
            "–": "-",  # en dash
            "—": "-",  # em dash
            "−": "-",  # minus sign
            "′": "'",  # prime (2′-oxo-PCE)
        }
    )

    def _add_alias(self, sid: int, alias: str, source_slug: str | None) -> None:
        alias = (alias or "").strip().strip('"“”').strip().translate(self._DASH_VARIANTS)
        # Strip a trailing parenthetical annotation, then drop descriptive /
        # list / fragment junk that leaked in as aliases: colons ("Counterfeit
        # slang: M30 blues"), braces ("{N-[2-...]} Acetamide"), ", "-separated
        # combo-product lists ("Brompheniramine Maleate, Pseudoephedrine ..."),
        # and absurdly long systematic strings. Chemical names with bare commas
        # ("1,3,7-trimethylxanthine") are kept — only comma+space is a list.
        alias = self._ALIAS_PAREN_RE.sub("", alias).strip()
        if not alias:
            return
        # Drop structural junk + fragments: a bare number ("3", split out of a
        # "3,4-…" systematic name) or a CAS registry number ("87913-26-6") is
        # noise as an "also known as" chip and useless for search. Single letters
        # are kept — some are real slang (G, K, L, H).
        if (
            ":" in alias
            or "{" in alias
            or "}" in alias
            or ", " in alias
            or len(alias) > 70
            or alias.isdigit()
            or re.fullmatch(r"\d{2,7}-\d{2}-\d", alias) is not None
        ):
            self.stats["dropped_junk_alias"] = self.stats.get("dropped_junk_alias", 0) + 1
            return
        # Per-substance alias blocklist: drop aliases that name a structurally
        # distinct compound (e.g. "psilocybin" on the Mushrooms plant record).
        canon = self.cur.execute(
            "SELECT canonical_name FROM substances WHERE id=?", (sid,)
        ).fetchone()
        if canon:
            if alias.lower() in _ALIAS_BLOCKLIST.get(canon[0].lower(), ()):
                self.stats["dropped_blocked_alias"] = self.stats.get("dropped_blocked_alias", 0) + 1
                return
            if alias.lower() == canon[0].lower():
                return  # don't alias a substance to its own canonical name
            # Strip chiral/optical variants of the base canonical name — pure
            # clutter ("(±)-MDMA"; "Dextroamphetamine" on the "Amphetamine"
            # base). Only when the canonical is itself the prefix-free base, so
            # the Dextroamphetamine record keeps its own name.
            cnorm = normalise(canon[0])
            anorm = normalise(alias)
            if (
                anorm != cnorm
                and strip_stereo(anorm) == cnorm
                and strip_stereo(cnorm) == cnorm
                and anorm not in self.isomer_alias_protect
            ):
                self.stats["dropped_chiral_alias"] = self.stats.get("dropped_chiral_alias", 0) + 1
                return
        norm = normalise(alias)
        # Case-/salt-insensitive dedup: skip if a variant alias already exists
        # (collapses "Acid"/"acid", "Robitussin"/"robitussin", "X"/"X HCl").
        # Exception: if the stored variant is chemistry-noise ("(+)-LSD") and
        # the incoming one is a clean common name ("LSD"), swap in the clean
        # variant. Otherwise the noise variant holds the normalized slot and the
        # final chemnoise-alias purge deletes it — leaving the form (e.g. plain
        # "LSD") with no alias at all.
        existing = self.cur.execute(
            "SELECT rowid, alias FROM aliases WHERE substance_id=? AND alias_normalized=?",
            (sid, norm),
        ).fetchone()
        if existing:
            existing_rowid, existing_alias = existing
            if is_chemnoise_alias(existing_alias) and not is_chemnoise_alias(alias):
                self.cur.execute(
                    "UPDATE aliases SET alias=? WHERE rowid=?", (alias, existing_rowid)
                )
            elif (
                is_chemnoise_alias(alias) == is_chemnoise_alias(existing_alias)
                and alias < existing_alias
            ):
                # Deterministic casing tiebreak. Two spellings that normalize to
                # the same form but differ only in case ("Alpha-O"/"alpha-O",
                # "Indian Pipe"/"Indian pipe") would otherwise race on insertion
                # order, which Python's per-process str hashing randomizes. Keep
                # the lexicographically smaller spelling: order-independent, and
                # it prefers the capitalized display form (ASCII upper < lower).
                self.cur.execute(
                    "UPDATE aliases SET alias=? WHERE rowid=?", (alias, existing_rowid)
                )
            self.stats["dropped_dup_alias"] = self.stats.get("dropped_dup_alias", 0) + 1
            return
        source_id = self.source_ids.get(source_slug) if source_slug else None
        try:
            self.cur.execute(
                "INSERT INTO aliases(substance_id, alias, alias_normalized, source_id) VALUES (?, ?, ?, ?)",
                (sid, alias, norm, source_id),
            )
            self.stats["aliases"] += 1
        except sqlite3.IntegrityError:
            pass  # already present

    # ---- per-source field inserters ----

    def add_category(
        self, sid: int, source_slug: str, category: str, confidence: str | None = None
    ) -> None:
        if not category:
            return
        # drug.community's categories are coarse ("Depressant" for benzodiazepines,
        # "Depressant" for GABAergics, etc.), which blurs the drug-class granularity
        # that safety-critical interaction rules depend on — a benzo mislabeled
        # "Depressant" loses its benzo+opioid danger flag. Because drug.community
        # outranks the volunteer wikis, its coarse category would win. Per the
        # effects-only data-trust policy we do NOT ingest its categories; its
        # dose/duration/effects still resolve at full priority.
        if source_slug == "drug.community":
            self.stats["dropped_dc_category"] = self.stats.get("dropped_dc_category", 0) + 1
            return
        # dose.wiki's psychoactive class disagrees with Piru's category on 2C-T,
        # ALEPH (Psychedelic where Piru reads Empathogen — different MAOI and
        # SSRI rules), lithium and phenethylamine. Category is what the
        # interaction engine keys on, and its articles are AI-drafted, so no
        # dose.wiki row may reach a class-driving field.
        if source_slug == "dosewiki":
            self.stats["dropped_dosewiki_category"] = (
                self.stats.get("dropped_dosewiki_category", 0) + 1
            )
            return
        # Normalize to the canonical SubstanceCategory enum at write time so
        # the iOS app's `SubstanceCategory(rawValue:)` decode succeeds for
        # every row. Without this, drug.community's long descriptive
        # categories ("Antidepressant (NaSSA: noradrenergic...)") and the
        # enrichment swarm's mechanism-heavy strings all fall into "Other".
        category = normalize_category(category)
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO categories(substance_id, source_id, category, confidence) VALUES (?, ?, ?, ?)",
                (sid, src, category, confidence),
            )
            self.stats["categories"] += 1
        except sqlite3.IntegrityError:
            pass

    _TAG_NORMALIZE: dict[str, str] = {
        # Antidepressant class acronyms
        "ssri": "SSRI",
        "snri": "SNRI",
        "sari": "SARI",
        "ndri": "NDRI",
        "nassa": "NaSSA",
        "rima": "RIMA",
        "maoi": "MAOI",
        "tca": "TCA",
        "tricyclic antidepressant": "TCA",
        "tricyclic": "TCA",
        # --- class: prefix → bare canonical form ---
        "class:benzodiazepine": "benzodiazepine",
        "class:benzodiazepines": "benzodiazepine",
        "class:arylcyclohexylamines": "arylcyclohexylamine",
        "class:arylcyclohexylamine": "arylcyclohexylamine",
        "class:arylcyclohexylamine dissociative": "arylcyclohexylamine",
        "class:tryptamine": "tryptamine",
        "class:substituted tryptamines": "tryptamine",
        "class:substituted tryptamine": "tryptamine",
        "class:phenethylamine": "phenethylamine",
        "class:substituted phenethylamines": "phenethylamine",
        "class:cathinone": "cathinone",
        "class:substituted cathinones": "cathinone",
        "class:substituted cathinone": "cathinone",
        "class:lysergamides": "lysergamide",
        "class:lysergamide": "lysergamide",
        "class:racetam": "racetam",
        "class:racetams": "racetam",
        "class:cannabinoid": "cannabinoid",
        "class:phytocannabinoid": "phytocannabinoid",
        "class:barbiturates": "barbiturate",
        "class:barbiturate": "barbiturate",
        "class:phenothiazine": "phenothiazine",
        "class:quinazolinone": "quinazolinone",
        "class:butyrophenone": "butyrophenone",
        "class:piperazine": "piperazine",
        "class:carbamate": "carbamate",
        "class:cyclopyrrolone": "cyclopyrrolone",
        "class:thienobenzodiazepine": "thienobenzodiazepine",
        "class:thienotriazolodiazepine": "thienotriazolodiazepine",
        "class:dibenzothiazepine": "dibenzothiazepine",
        "class:imidazoline": "imidazoline",
        "class:salvinorin": "salvinorin",
        "class:cholinergic": "cholinergic",
        "class:peptide": "peptide",
        # --- 5-HT receptor naming: canonical "5-HT2A-agonist" ---
        "5ht2a-agonist": "5-HT2A-agonist",
        "5ht2a-antagonist": "5-HT2A-antagonist",
        "5-ht2a antagonist": "5-HT2A-antagonist",
        "5ht1a-agonist": "5-HT1A-agonist",
        "5ht1a-partial-agonist": "5-HT1A-partial-agonist",
        "5-ht1a agonist": "5-HT1A-agonist",
        "5-ht3 receptor antagonist": "5-HT3-antagonist",
        # --- MOR naming: canonical "MOR-full-agonist" ---
        "mu-full-agonist": "MOR-full-agonist",
        "mu-opioid-agonist": "MOR-agonist",
        "mu-opioid-full-agonist": "MOR-full-agonist",
        "mu-agonist": "MOR-agonist",
        "mu-agonist-presumed": "MOR-agonist-presumed",
        "mu-partial-agonist": "MOR-partial-agonist",
        # --- Case collisions ---
        "miscategorized": "MISCATEGORIZED",
        "misclassification": "MISCATEGORIZED",
        "cyp1a2-substrate": "CYP1A2-substrate",
        # --- Antihistamine generation ---
        "antihistamine, 1st generation": "first-gen-antihistamine",
        "antihistamine, 2nd generation": "second-gen-antihistamine",
        "antihistamine, 3rd generation": "third-gen-antihistamine",
        # --- Alpha receptor naming ---
        "centrally-acting alpha-2 agonist": "alpha2-agonist",
        "alpha adrenergic agonist": "alpha-agonist",
        "alpha-2 agonist": "alpha2-agonist",
        # --- Histamine receptor ---
        "histamine-2 receptor antagonist": "H2-antagonist",
        # --- Dopamine ---
        "dopamine/ne reuptake inhibitor": "NDRI",
        "dopamine agonist": "dopamine-agonist",
        "dopamine precursor": "dopamine-precursor",
        # --- Drop: CYP non-specific (too vague) ---
        "cyp-inhibitor": "",
        "cyp450-inhibitor": "",
        "cyp450-inducer": "",
        # --- Drop: noise/strays ---
        "easter-egg": "",
        "fictional": "",
        "deadly": "",
        "should-be-regrouped": "",
        "wrong-group-classification": "",
    }

    @staticmethod
    def _tag_hidden(tag: str) -> bool:
        """Tags stored for engine/pipeline use but hidden from the detail-card UI.

        Tags whose content is already shown by a dedicated UI panel (the
        bindings table, the category label) add noise as chips. The enzyme-role
        tags are *not* hidden — they say something the mechanism panel does not.
        """
        return tag.lower().startswith("class:")

    def add_tag(self, sid: int, source_slug: str, tag: str, confidence: str | None = None) -> None:
        if not tag or is_dosage_form_tag(tag):
            return
        tag = self._TAG_NORMALIZE.get(tag.lower(), tag)
        if not tag:
            return
        if tag.startswith("duplicate-of"):
            return
        hidden = 1 if self._tag_hidden(tag) else 0
        src = self.source_ids[source_slug]
        self.substance_tags[sid].add(tag)
        try:
            self.cur.execute(
                "INSERT INTO tags(substance_id, tag, source_id, confidence, hidden)"
                " VALUES (?, ?, ?, ?, ?)",
                (sid, tag, src, confidence, hidden),
            )
            self.stats["tags"] += 1
        except sqlite3.IntegrityError:
            pass

    def add_dose(
        self,
        sid: int,
        source_slug: str,
        route: str,
        unit: str,
        *,
        threshold=None,
        light=None,
        common=None,
        strong=None,
        heavy=None,
        notes: str | None = None,
        citation: str | None = None,
        salt_form: str | None = None,
    ) -> None:
        route = normalise_route(route)
        if not route:
            return

        # A dose row with no tier at all says nothing. It renders as an empty
        # ladder that reads sub-threshold, and it blocks the legitimate curated
        # shape of "this route has durations but no attributable dose". Every
        # ingester can produce these (an empty drug.community row, a curated
        # `"doses": {}`), so the guard belongs here at the single choke point
        # rather than at each call site.
        if all(v is None for v in (threshold, light, common, strong, heavy)):
            self.stats["dropped_empty_dose"] = self.stats.get("dropped_empty_dose", 0) + 1
            self.note_reject("dropped_empty_dose", unit, sid=sid, route=route, source=source_slug)
            return
        raw_ladder = {
            "unit": unit,
            **{
                tier: value
                for tier, value in (
                    ("threshold", threshold),
                    ("light", light),
                    ("common", common),
                    ("strong", strong),
                    ("heavy", heavy),
                )
                if value is not None
            },
        }

        def refused(reason: str) -> None:
            self.note_upstream_drop(source_slug, sid, route, "ladder", raw_ladder, reason)

        # Reject ambiguous unit strings. Sources occasionally store dose-row
        # units as "mg (weighed) or µg (weighed)" or "mg (or mcg)" — the
        # numeric tier values then become unintelligible since they could be
        # in either unit (and the two differ by 1000×). The display has no
        # way to reconcile this; safer to drop than to render ambiguous
        # values for a harm-reduction app.
        if unit and (" or " in unit.lower() or "(or " in unit.lower()):
            self.stats.setdefault("dropped_ambiguous_unit", 0)
            self.stats["dropped_ambiguous_unit"] += 1
            self.note_reject(
                "dropped_ambiguous_unit", unit, sid=sid, route=route, source=source_slug
            )
            refused("dropped_ambiguous_unit")
            return

        # Drop per-day dose totals on non-patch routes. A per-dose logger cannot
        # meaningfully show "150 mg/day" — it is a daily target, not a dose. Patch
        # routes (transdermal) are exempt: the delivery IS daily by nature.
        if unit and "/day" in unit.lower() and route != "transdermal":
            self.stats.setdefault("dropped_daily_unit", 0)
            self.stats["dropped_daily_unit"] += 1
            self.note_reject("dropped_daily_unit", unit, sid=sid, route=route, source=source_slug)
            refused("dropped_daily_unit")
            return

        if unit and unit.strip().lower() in UNQUANTIFIED_DOSE_UNITS:
            self.stats.setdefault("dropped_unquantified_unit", 0)
            self.stats["dropped_unquantified_unit"] += 1
            self.note_reject(
                "dropped_unquantified_unit", unit, sid=sid, route=route, source=source_slug
            )
            refused("dropped_unquantified_unit")
            return

        unit = canonical_mass_unit(unit)

        src = self.source_ids[source_slug]
        ll, lu = (
            (None, None)
            if not light
            else (to_float(light.get("lower")), to_float(light.get("upper")))
        )
        cl, cu = (
            (None, None)
            if not common
            else (to_float(common.get("lower")), to_float(common.get("upper")))
        )
        sl, su = (
            (None, None)
            if not strong
            else (to_float(strong.get("lower")), to_float(strong.get("upper")))
        )
        t = to_float(threshold)
        h = to_float(heavy)

        # Monotonicity sanity check #1: gross inversion (≥10×). Catches
        # unit-mixing within a row (e.g. Butyrfentanyl oral light 400–800,
        # common 800–1500, strong 1.5–3 — first two are µg miscoded as mg).
        # Source data is structurally untrustworthy; show nothing rather
        # than a "common 800 mg" tier of a fentanyl analogue.
        tiers_flat = [v for v in (t, ll, lu, cl, cu, sl, su, h) if v is not None and v > 0]
        if len(tiers_flat) >= 2:
            for prev, nxt in zip(tiers_flat, tiers_flat[1:], strict=False):
                if prev > nxt * 10:
                    self.stats.setdefault("dropped_inverted_tiers", 0)
                    self.stats["dropped_inverted_tiers"] += 1
                    refused("dropped_inverted_tiers")
                    return

        # Monotonicity sanity check #2: tier-upper regression. Each tier's
        # upper bound must be ≥ the previous tier's upper bound. Catches
        # cases like Cloniprazepam oral light 1–5 mg, common 1–2 mg —
        # `level(dose)` would classify a 3 mg dose as "light" even though
        # it's above the common upper bound, which is misleading.
        tier_uppers = [
            (name, val)
            for name, val in (("light", lu), ("common", cu), ("strong", su), ("heavy", h))
            if val is not None and val > 0
        ]
        if len(tier_uppers) >= 2:
            for (_, prev), (_, nxt) in zip(tier_uppers, tier_uppers[1:], strict=False):
                if prev > nxt:
                    self.stats.setdefault("dropped_regressed_tiers", 0)
                    self.stats["dropped_regressed_tiers"] += 1
                    refused("dropped_regressed_tiers")
                    return

        # Class-keyed dose-magnitude sanity check. Each tag the substance
        # carries (across every source seen so far) contributes a max-dose
        # ceiling in mg; the effective ceiling for this row is the strictest
        # of them. Any tier value that, once converted to mg, exceeds the
        # ceiling indicates source-data unit confusion or a content error
        # — the same failure mode as the BLOCKER curated overrides this
        # session (Valerylfentanyl oral "50 mg", Acetylfentanyl insufflation
        # "10–15 mg common", etc.) but caught at ingest rather than after
        # the audit.
        tags = self.substance_tags.get(sid, ())
        ceilings = [_CLASS_DOSE_CEILING_MG[t] for t in tags if t in _CLASS_DOSE_CEILING_MG]
        if ceilings:
            factor = unit_to_mg_factor(unit)
            if factor is not None:
                ceiling_mg = min(ceilings)
                for v in tiers_flat:
                    if v * factor > ceiling_mg:
                        self.stats.setdefault("dropped_class_dose_ceiling", 0)
                        self.stats["dropped_class_dose_ceiling"] += 1
                        tag = min(
                            (t for t in tags if t in _CLASS_DOSE_CEILING_MG),
                            key=lambda t: (_CLASS_DOSE_CEILING_MG[t], t),
                        )
                        name = self.cur.execute(
                            "SELECT canonical_name FROM substances WHERE id = ?", (sid,)
                        ).fetchone()
                        self.ingest_gate_hits.append(
                            dose_gates.GateHit(
                                rule=f"tag ceiling (ingest) · {tag} ≤ {ceiling_mg:g} mg",
                                substance=name[0] if name else str(sid),
                                source=source_slug,
                                route=route,
                                detail=f"{max(tiers_flat):g} {unit} — {raw_ladder}",
                            )
                        )
                        return

        try:
            self.cur.execute(
                "INSERT INTO dose_ranges(substance_id, route, source_id, unit, threshold, light_lower, light_upper, common_lower, common_upper, strong_lower, strong_upper, heavy, notes, salt_form, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    route,
                    src,
                    unit or "mg",
                    t,
                    ll,
                    lu,
                    cl,
                    cu,
                    sl,
                    su,
                    h,
                    notes,
                    salt_form,
                    self.cite(citation),
                ),
            )
            self.stats["dose_ranges"] += 1
        except sqlite3.IntegrityError:
            self.stats["dose_ranges_duplicate_dropped"] = (
                self.stats.get("dose_ranges_duplicate_dropped", 0) + 1
            )
            refused("dose_ranges_duplicate_dropped")

    def add_peptide_profile(self, sid: int, source_slug: str, profile: dict) -> None:
        """Insert the 1:1 peptide/biologic reference row. No-op if every field
        is empty (so a bare `{}` doesn't create a useless row)."""
        if not isinstance(profile, dict):
            return
        storage = profile.get("storage") if isinstance(profile.get("storage"), dict) else {}
        fields = (
            profile.get("sequence"),
            profile.get("suppliedForm"),
            to_float(profile.get("typicalVialMg")),
            profile.get("reconstitutionSolvent"),
            storage.get("temperature"),
            to_float(profile.get("iuPerMg")),
        )
        if not any(v is not None for v in fields):
            return
        src = self.source_ids.get(source_slug)
        try:
            self.cur.execute(
                "INSERT INTO peptide_profiles(substance_id, source_id, sequence, supplied_form, "
                "typical_vial_mg, reconstitution_solvent, storage_temperature, "
                "storage_light_sensitive, reconstituted_stability_days, iu_per_mg) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    src,
                    profile.get("sequence"),
                    profile.get("suppliedForm"),
                    to_float(profile.get("typicalVialMg")),
                    profile.get("reconstitutionSolvent"),
                    storage.get("temperature"),
                    1 if storage.get("lightSensitive") else 0,
                    to_float(storage.get("reconstitutedStabilityDays")),
                    to_float(profile.get("iuPerMg")),
                ),
            )
            self.stats["peptide_profiles"] = self.stats.get("peptide_profiles", 0) + 1
        except sqlite3.IntegrityError:
            pass

    def add_protocol_dosing(
        self,
        sid: int,
        source_slug: str,
        route: str,
        unit: str,
        protocol: dict,
        salt_form: str | None = None,
    ) -> None:
        """Insert a clinical-protocol dosing row (peptides/Rx). Requires a
        frequency — that's the minimum that makes a schedule meaningful. An
        optional `source` ref on the protocol is recorded as its citation."""
        route = normalise_route(route)
        if not route or not isinstance(protocol, dict):
            return
        freq = protocol.get("frequency")
        if not freq:
            return
        src = self.source_ids[source_slug]
        titration = protocol.get("titration")
        titration_json = json.dumps(titration, ensure_ascii=False) if titration else None
        try:
            self.cur.execute(
                "INSERT INTO protocol_dosing(substance_id, route, source_id, unit, low_amount, "
                "high_amount, frequency, titration_json, course_duration, notes, salt_form, citation_id) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    route,
                    src,
                    unit or None,
                    to_float(protocol.get("lowAmount")),
                    to_float(protocol.get("highAmount")),
                    freq,
                    titration_json,
                    protocol.get("courseDuration"),
                    protocol.get("notes"),
                    salt_form,
                    self.cite(protocol.get("source")),
                ),
            )
            self.stats["protocol_dosing"] = self.stats.get("protocol_dosing", 0) + 1
        except sqlite3.IntegrityError:
            pass

    def add_substance_citation(self, sid: int, ref: str) -> None:
        """Link a substance-level primary reference (the curated `sources` array)
        to the compound. Free-text labels and URLs both dedup via cite()."""
        cid = self.cite(ref)
        if cid is None:
            return
        try:
            self.cur.execute(
                "INSERT INTO substance_citations(substance_id, citation_id) VALUES (?, ?)",
                (sid, cid),
            )
            self.stats["substance_citations"] = self.stats.get("substance_citations", 0) + 1
        except sqlite3.IntegrityError:
            pass

    def prune_generic_book_citations(self) -> int:
        """Drop the generic PIHKAL/TIHKAL index link from a substance that also
        cites its specific chapter. Erowid's ``tihkal.shtml`` / ``pihkal.shtml``
        are book front-matter; ``tihkalNN.shtml`` / ``pihkalNN.shtml`` are the
        per-compound entries. Many substances carry both, so the index page reads
        as a duplicate of the real chapter (the "TIHKAL referenced twice" case).
        The generic citation row stays for substances that have only it."""
        rows = self.cur.execute(
            """
            SELECT sc.substance_id, sc.citation_id, c.url
              FROM substance_citations sc
              JOIN citations c ON c.id = sc.citation_id
             WHERE c.url LIKE '%erowid.org/library/books_online/%hkal/%'
            """
        ).fetchall()
        by_sub: dict[int, list[tuple[int, str]]] = defaultdict(list)
        for sub, cid, url in rows:
            by_sub[sub].append((cid, url or ""))
        generic_re = re.compile(r"/(?:pi|ti)hkal\.shtml(?:[?#].*)?$", re.I)
        specific_re = re.compile(r"/(?:pi|ti)hkal\d+\.shtml(?:[?#].*)?$", re.I)
        removed = 0
        for sub, items in by_sub.items():
            if not any(specific_re.search(u) for _, u in items):
                continue
            for cid, u in items:
                if generic_re.search(u):
                    self.cur.execute(
                        "DELETE FROM substance_citations WHERE substance_id=? AND citation_id=?",
                        (sub, cid),
                    )
                    removed += 1
        return removed

    def drop_dead_citations(self, cache_path: Path) -> int:
        """Remove citations the link validator confirmed dead (HTTP 404/410) so
        the app never ships a broken reference link. Reads the committed
        link-cache.json — the audit trail of what we checked. A fresh citation
        not yet in the cache is kept until the next validation run; unknown /
        bot-blocked links are NOT removed (they aren't proof of death)."""
        if not cache_path.exists():
            return 0
        cache = json.loads(cache_path.read_text())
        dead = [u for u, e in cache.items() if e.get("verdict") == "dead"]
        if not dead:
            return 0
        # Fact tables that carry a nullable citation_id (everything except the
        # substance_citations link table, which we clear by deletion instead).
        cit_tables = [
            t
            for (t,) in self.cur.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
            if t != "substance_citations"
            and any(
                col[1] == "citation_id"
                for col in self.cur.execute(f"PRAGMA table_info({t})").fetchall()
            )
        ]
        removed = 0
        for url in dead:
            for (cid,) in self.cur.execute(
                "SELECT id FROM citations WHERE url=?", (url,)
            ).fetchall():
                self.cur.execute("DELETE FROM substance_citations WHERE citation_id=?", (cid,))
                for t in cit_tables:
                    self.cur.execute(f"UPDATE {t} SET citation_id=NULL WHERE citation_id=?", (cid,))
                self.cur.execute("DELETE FROM citations WHERE id=?", (cid,))
                removed += 1
        return removed

    # A residual tail longer than three days is not a tail. Sources genuinely cap
    # afterglow at 72 h for MDMA, buprenorphine and the long psychedelics, so the
    # bound sits just above that convention rather than cutting into it.
    _MAX_CREDIBLE_AFTERGLOW_MIN = 72 * 60
    # Swallowed routes only — sublingual/intranasal absorb transmucosally and are
    # legitimately fast, so they are deliberately excluded.
    _ENTERAL_ROUTES = frozenset({"oral", "rectal"})
    _MIN_ENTERAL_ONSET_MIN = 5.0

    @staticmethod
    def _duration_profile_faults(profile: dict, route: str = "") -> tuple[bool, bool, bool]:
        """Screen one duration profile for internal contradictions.

        Returns ``(drop_whole_profile, drop_afterglow, drop_onset)``.

        `onset`/`comeup`/`peak`/`offset` are **segments of** `total`, so if even
        their *minimum* readings summed cannot fit inside the *longest* stated
        total, the profile disagrees with itself. Which field is corrupt is not
        knowable from here and guessing gets it backwards: Gaboxadol's PW profile
        reads onset 1–3 min, peak 60–120 min, total 2–5 min, where the ruined
        field is `total`, not the phases. So the whole profile goes and the next
        source backfills, as a dose-source exception does for doses. Gaboxadol,
        Caffeine on two routes, and Phenobarbital trip this.

        `afterglow` is a tail *after* total, so `total` does not bound it and an
        `afterglow ≤ total` invariant would delete correct rows. What is not credible is a multi-day one: 25I-NBOH claimed 288 h of
        afterglow on an 8 h experience, which is an elimination half-life written
        into the wrong field. Only the afterglow row goes, and only when it also
        exceeds the total — that spares the long deliriants (EA-3167, 3-quinuclidinyl
        benzilate) whose whole experience genuinely runs for days.

        `onset` on a **swallowed** route has a floor that is not a matter of
        opinion: nothing crosses the gut and reaches the brain inside a few
        minutes, because gastric emptying alone takes longer than that. Sources
        nonetheless carry oral morphine at 0 min, oral DMT at 2–10 **seconds**
        and Blue Lotus at 10 s–1 min — smoked and IV onsets landing on an enteral
        route. Only oral and rectal are screened; sublingual and intranasal
        absorb transmucosally and can legitimately be fast.
        """
        segments = ("onset", "comeup", "peak", "offset")

        def bound(phase: str, key: str) -> float | None:
            p = profile.get(phase)
            return to_float(p.get(key)) if isinstance(p, dict) else None

        total_max = bound("total", "max")
        if total_max:
            floors = [bound(ph, "min") for ph in segments]
            present = [v for v in floors if v is not None]
            if present and sum(present) > total_max:
                return True, False, False
        afterglow_max = bound("afterglow", "max")
        implausible = bool(
            afterglow_max
            and afterglow_max > Build._MAX_CREDIBLE_AFTERGLOW_MIN
            and (total_max is None or afterglow_max > total_max)
        )
        onset_max = bound("onset", "max")
        impossible_onset = bool(
            normalise_route(route) in Build._ENTERAL_ROUTES
            and onset_max is not None
            and onset_max < Build._MIN_ENTERAL_ONSET_MIN
        )
        return False, implausible, impossible_onset

    def add_duration_profile(
        self,
        sid: int,
        source_slug: str,
        route: str,
        profile: dict,
        citation: str | None = None,
        salt_form: str | None = None,
    ) -> None:
        route = normalise_route(route)
        if not route or not profile:
            return
        src = self.source_ids[source_slug]
        drop_all, drop_afterglow, drop_onset = self._duration_profile_faults(profile, route)
        if drop_all:
            self.stats["duration_profile_contradictory"] += 1
            self.note_upstream_drop(
                source_slug, sid, route, "timeline", profile, "duration_profile_contradictory"
            )
            return
        for phase in ("onset", "comeup", "peak", "offset", "afterglow", "total"):
            p = profile.get(phase)
            if not p:
                continue
            if phase == "afterglow" and drop_afterglow:
                self.stats["duration_afterglow_implausible"] += 1
                self.note_upstream_drop(
                    source_slug, sid, route, phase, p, "duration_afterglow_implausible"
                )
                continue
            if phase == "onset" and drop_onset:
                self.stats["duration_onset_impossible"] += 1
                self.note_upstream_drop(
                    source_slug, sid, route, phase, p, "duration_onset_impossible"
                )
                continue
            mn = to_float(p.get("min"))
            mx = to_float(p.get("max"))
            if mn is None or mx is None:
                self.note_upstream_drop(source_slug, sid, route, phase, p, "phase_missing_a_bound")
                continue
            try:
                self.cur.execute(
                    "INSERT INTO durations(substance_id, route, source_id, phase, min_minutes, max_minutes, salt_form, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                    (sid, route, src, phase, mn, mx, salt_form, self.cite(citation)),
                )
                self.stats["durations"] += 1
            except sqlite3.IntegrityError:
                self.stats["durations_duplicate_dropped"] = (
                    self.stats.get("durations_duplicate_dropped", 0) + 1
                )

    _DOA_UNIT_MINUTES = {
        "hour": 60,
        "hours": 60,
        "h": 60,
        "day": 1440,
        "days": 1440,
        "d": 1440,
        "week": 1440 * 7,
        "weeks": 1440 * 7,
        "w": 1440 * 7,
        "month": 1440 * 30,
        "months": 1440 * 30,
        "mo": 1440 * 30,
    }

    def add_duration_of_action(
        self,
        sid: int,
        source_slug: str,
        route: str,
        doa: dict,
        citation: str | None = None,
        salt_form: str | None = None,
    ) -> None:
        """Ingest a long-acting release/duration-of-action window ({min, max, unit})."""
        route = normalise_route(route)
        if not route or not isinstance(doa, dict):
            return
        mn = to_float(doa.get("min"))
        mx = to_float(doa.get("max"))
        if mn is None or mx is None:
            return
        factor = self._DOA_UNIT_MINUTES.get(str(doa.get("unit", "days")).lower(), 1440)
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO durations_of_action(substance_id, route, source_id, min_minutes, max_minutes, salt_form, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (sid, route, src, mn * factor, mx * factor, salt_form, self.cite(citation)),
            )
            self.stats["durations_of_action"] = self.stats.get("durations_of_action", 0) + 1
        except sqlite3.IntegrityError:
            pass

    # Substances (canonical_name lowercased) whose acute `durations` are a
    # chronic / therapeutic-timescale miscode — there is no genuine
    # onset→peak→offset curve. Drop ALL their duration rows so the dose logs as a
    # point marker and no multi-day "Total" surfaces on the card. Deliberately
    # excludes genuinely-long *acute* trips (the DOx family, long-acting benzos,
    # ibogaine, bromo-dragonfly, 2-DPMP / desoxypipradrol), which are correct and
    # left intact. See acute-vs-depot-duration.
    #
    # name → (why there is no acute curve, the source for it). An empty citation
    # is a judgment the literature cannot settle, and the ratchet in
    # pipeline/build/tests/test_exception_sourcing.py holds those to a
    # shrink-only list.
    DURATION_SCRUB_NAMES = {
        "tranylcypromine": (
            "The upstream multi-day figure is recovery of irreversibly inhibited MAO, not "
            "an effect curve: inhibition persists up to 10 days after the last dose and a "
            "week must elapse before another MAOI.",
            "DailyMed Tranylcypromine tablets, set_id 3c14a558-2df4-4d93-97dd-640dec6ee785, §5.9",
        ),
        "fluconazole": (
            "A once-daily antifungal with a ~30 h terminal half-life: the upstream curve is "
            "the dosing interval.",
            "DailyMed Fluconazole tablets, set_id 01df20c4-7b94-044e-e063-6394a90a406a, "
            "§Clinical Pharmacology",
        ),
        "sibutramine": (
            "A withdrawn appetite suppressant taken once daily for months — the SCOUT trial "
            "dosed it for five years — so there is no per-dose curve to draw.",
            "pmid:20860415",
        ),
        "arimistane": (
            "No human pharmacodynamic data exists: the only human study is a metabolite-"
            "detection run in three volunteers that found no relevant effect on the steroid "
            "profile, and every other indexed paper is anti-doping analytics.",
            "pmid:31295379",
        ),
        "creatine monohydrate": (
            "The effect follows saturation of the muscle creatine pool over days and washes "
            "out over weeks — total muscle creatine rose ~20% over 6 days of loading and had "
            "returned to baseline 30 days after stopping — not a per-dose curve.",
            "pmid:8828669",
        ),
        "theobromine": (
            "Acute effects at dietary doses are weak and peak at 2-3 h against a 7 h "
            "half-life, so the multi-day upstream curve is a miscode; what it would replace "
            "is not a measured timeline either.",
            "pmid:3756065",
        ),
    }

    # Real depot / long-acting release windows that arrived miscoded as acute
    # `durations`. Move them to `durations_of_action` (the card's "Release window"
    # row) and drop the bogus acute rows for that route only. Keyed by
    # canonical_name lowercased → [(route, min, max, unit, citation)]; the window
    # is the labeled dosing interval, and the citation is the label that sets it.
    DURATION_TO_DOA = {
        "estradiol": [
            (
                "intramuscular",
                7,
                28,
                "days",
                "DailyMed Estradiol Valerate Injection, "
                "set_id 2984bce2-89bf-4768-a1ca-ccf03b1197be, §Dosage and Administration; "
                "DailyMed Depo-Estradiol, set_id 9a4229fd-fecd-4ac1-9c4f-6d442533457f",
            ),
            (
                "transdermal",
                3,
                7,
                "days",
                "DailyMed Vivelle-Dot, set_id 5ccb77f9-d47b-4381-ad5c-5b92524e1c4a, §2.5 "
                "(replace twice weekly); DailyMed Climara, "
                "set_id 1e9702c4-f2d7-4ea8-b6e8-7dca31671864, §2.5 (7-day dosing interval)",
            ),
        ],
        "buprenorphine": [
            (
                "transdermal",
                3,
                7,
                "days",
                "DailyMed Butrans, set_id 794aa355-66de-41b8-aedf-f2c40f6bc664, §2.1 "
                "(worn for 7 days); Transtec 35 µg/h SmPC §4.2 (replaced after 96 hours at "
                "the latest)",
            ),
        ],
        "fentanyl": [
            (
                "transdermal",
                2,
                3,
                "days",
                "DailyMed Fentanyl transdermal system, "
                "set_id 242759ef-cb6d-4e3e-9f8d-5e31efa1f289, §2.4 (72-hour interval, 48 "
                "hours where pain control needs it)",
            ),
        ],
    }

    def scrub_durations(self) -> dict:
        """Remove chronic/therapeutic durations miscoded as acute curves, and
        migrate real depot/long-acting windows into ``durations_of_action``.

        Runs after all ingest but BEFORE ``classify_compounds`` so the
        ``duration_implausible`` flag is baked from the cleaned table."""
        cur = self.cur
        stats = {"scrub_substances": 0, "scrub_rows": 0, "migrated_doa": 0}
        name_to_id: dict[str, int] = {}
        for sid, cname in cur.execute("SELECT id, canonical_name FROM substances"):
            if cname:
                name_to_id[cname.lower()] = sid

        for name in self.DURATION_SCRUB_NAMES:
            sid = name_to_id.get(name)
            if sid is None:
                continue
            n = cur.execute("DELETE FROM durations WHERE substance_id = ?", (sid,)).rowcount
            if n:
                stats["scrub_substances"] += 1
                stats["scrub_rows"] += n

        for name, entries in self.DURATION_TO_DOA.items():
            sid = name_to_id.get(name)
            if sid is None:
                continue
            for route, mn, mx, unit, citation in entries:
                r = normalise_route(route)
                deleted = cur.execute(
                    "DELETE FROM durations WHERE substance_id = ? AND route = ?",
                    (sid, r),
                ).rowcount
                stats["scrub_rows"] += max(deleted, 0)
                self.add_duration_of_action(
                    sid,
                    "piru-curated",
                    r,
                    {"min": mn, "max": mx, "unit": unit},
                    citation=citation,
                )
                stats["migrated_doa"] += 1
        return stats

    def add_half_life(
        self,
        sid: int,
        source_slug: str,
        minutes: float | None,
        citation: str | None = None,
        notes: str | None = None,
        minutes_min: float | None = None,
        minutes_max: float | None = None,
    ) -> None:
        """One substance's elimination half-life from one source.

        A source that states a range passes `minutes_min`/`minutes_max` and may leave
        `minutes` out: the single number is then the range's geometric mean, which is what
        the engines run on and what an older reader of this column sees.
        """
        if minutes_min is not None and minutes_max is not None:
            if minutes_min >= minutes_max:
                self.stats["half_life_range_rejected"] += 1
                return
            if minutes is None:
                minutes = math.sqrt(minutes_min * minutes_max)
        elif minutes_min is not None or minutes_max is not None:
            # Half a range is not a range.
            self.stats["half_life_range_rejected"] += 1
            minutes_min = minutes_max = None
        if minutes is None:
            return
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO half_lives(substance_id, source_id, half_life_minutes, "
                "half_life_min_minutes, half_life_max_minutes, notes, citation_id) "
                "VALUES (?, ?, ?, ?, ?, ?, ?)",
                (sid, src, minutes, minutes_min, minutes_max, notes, self.cite(citation)),
            )
            self.stats["half_lives"] += 1
            if minutes_min is not None:
                self.stats["half_life_ranges"] += 1
        except sqlite3.IntegrityError:
            pass

    def add_mechanism_summary(
        self,
        sid: int,
        source_slug: str,
        summary: str,
        description: str | None = None,
        citation: str | None = None,
        language: str = "en",
        machine_translated: bool = False,
    ) -> None:
        summary = clean_wiki_prose(summary)
        description = clean_wiki_prose(description) or None
        if not summary:
            return
        # A summary this long is not a summary. Rejecting rather than truncating is the
        # point: the slot then falls through to the next source, or to the Swift class
        # template, either of which reads better than the opening of something that
        # was never written as a headline.
        if len(summary) > MAX_MECHANISM_SUMMARY_CHARS:
            self.stats["mechanism_summary_too_long"] += 1
            return
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO mechanisms_summary(substance_id, source_id, summary, description, language, machine_translated, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    src,
                    summary,
                    description,
                    language,
                    1 if machine_translated else 0,
                    self.cite(citation),
                ),
            )
            self.stats["mechanisms_summary"] += 1
        except sqlite3.IntegrityError:
            pass

    def add_description(
        self,
        sid: int,
        source_slug: str,
        text: str,
        language: str = "en",
        machine_translated: bool = False,
        citation: str | None = None,
    ) -> None:
        # Wiki scaffolding (reference markers, "[citation needed]", the
        # "Main article:" line) and the closing harm-reduction exhortation are
        # not description; see pipeline/build/prose.py.
        text = clean_wiki_prose(text)
        if not text:
            return
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO descriptions(substance_id, source_id, text, language, machine_translated, citation_id) VALUES (?, ?, ?, ?, ?, ?)",
                (sid, src, text, language, 1 if machine_translated else 0, self.cite(citation)),
            )
            self.stats["descriptions"] = self.stats.get("descriptions", 0) + 1
        except sqlite3.IntegrityError:
            pass

    def add_indication(self, sid: int, source_slug: str, text: str) -> None:
        # A label that repeats its own heading inside the body yields the word
        # "indications" as an indication; a pointer to "see below" points at a
        # section Piru does not ship.
        text = clean_label_prose(text)
        if not text:
            return
        try:
            self.cur.execute(
                "INSERT INTO indications(substance_id, source_id, text) VALUES (?, ?, ?)",
                (sid, self.source_ids[source_slug], text),
            )
            self.stats["indications"] += 1
        except sqlite3.IntegrityError:
            pass

    def add_diazepam_equivalent(
        self,
        sid: int,
        source_slug: str,
        *,
        dose_mg: float | None,
        equivalent_diazepam_mg: float | None,
        display_text: str | None,
        citation: str | None = None,
    ) -> None:
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO diazepam_equivalents(substance_id, source_id, dose_mg, equivalent_diazepam_mg, display_text, citation_id) VALUES (?, ?, ?, ?, ?, ?)",
                (sid, src, dose_mg, equivalent_diazepam_mg, display_text, self.cite(citation)),
            )
            self.stats["diazepam_equivalents"] += 1
            if citation:
                self.stats["diazepam_equivalents_cited"] = (
                    self.stats.get("diazepam_equivalents_cited", 0) + 1
                )
        except sqlite3.IntegrityError:
            pass

    def add_effect(
        self,
        sid: int,
        source_slug: str,
        text: str,
        kind: str | None = None,
        language: str = "en",
        machine_translated: bool = False,
        citation: str | None = None,
    ) -> None:
        if not text:
            return
        # Whitelist + categorize against the canonical PsychonautWiki subjective
        # effect index. The `effects` arrays across every source are heavily
        # polluted with non-effects — TripSit/Erowid mis-ingest substance-summary
        # prose and PiHKAL/TiHKAL dose-report fragments, and curated NPS files
        # dump SAR/risk descriptors ("DAT-selective DRI", "No human data"). Only
        # genuine PW taxonomy terms survive, each tagged with its category so the
        # detail view can group them. Source JSON is untouched, so relocating the
        # descriptor blurbs to a dedicated notes field later remains possible.
        category = PW_EFFECT_CATEGORY.get(normalize_effect(text))
        if category is None:
            self.stats["effects_dropped"] = self.stats.get("effects_dropped", 0) + 1
            self.note_reject(
                "effects_dropped", text, sid=sid, source=source_slug, language=language
            )
            return
        # Controlled-vocabulary reference (Track 1). Deterministic — `text` is
        # already a whitelisted PW name, so this resolves by normalized lookup
        # (no fuzzy auto-merge). NULL keeps the raw `text` as the localized
        # fallback; such strings are surfaced as curation candidates, not dropped.
        vocab_id = vocab_id_for(text)
        if vocab_id is None:
            self.effect_vocab_unmatched[text] += 1
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO effects(substance_id, source_id, text, kind, effect_category, language, machine_translated, vocab_id, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                src,
                text,
                kind,
                category,
                language,
                1 if machine_translated else 0,
                vocab_id,
                self.cite(citation),
            ),
        )
        self.stats["effects"] += 1

    def note_reject(self, bucket: str, value, **context) -> None:
        """Record one refused input under the counter that refused it."""
        if not REJECT_LOG_PATH:
            return
        self.rejects[bucket].append({"value": value, **context})

    def add_subjective_effect(
        self,
        sid: int,
        source_slug: str,
        name: str,
        description: str | None = None,
        language: str = "en",
        machine_translated: bool = False,
        citation: str | None = None,
    ) -> None:
        if not name:
            return
        if is_non_effect(name):
            self.stats["subjective_effects_rejected"] += 1
            self.note_reject(
                "subjective_effects_rejected", name, sid=sid, source=source_slug, language=language
            )
            return
        vocab_id = zh_vocab_id_for(name) if language.startswith("zh") else vocab_id_for(name)
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO subjective_effects(substance_id, source_id, name, description, language, machine_translated, vocab_id, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                src,
                name,
                description,
                language,
                1 if machine_translated else 0,
                vocab_id,
                self.cite(citation),
            ),
        )
        self.stats["subjective_effects"] += 1

    def add_tolerance(self, sid: int, source_slug: str, t: dict) -> None:
        if not t:
            return
        half_life = to_float(t.get("halfLife") or t.get("half_life_days"))
        full_reset = to_float(t.get("fullResetDays") or t.get("full_reset_days"))
        build_rate = t.get("buildRate") or t.get("build_rate")
        # The app reads a tolerance row only when all three numbers are present
        # (`resolvedTolerance` in SubstanceReadModel.swift), so a notes-only row
        # ships in the bundle and reaches no screen.
        if half_life is None or full_reset is None or not build_rate:
            self.stats["tolerance_unrenderable"] += 1
            return
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO tolerance(substance_id, source_id, half_life_days, full_reset_days, build_rate, notes) VALUES (?, ?, ?, ?, ?, ?)",
                (sid, src, half_life, full_reset, build_rate, t.get("notes")),
            )
            self.stats["tolerance"] += 1
        except sqlite3.IntegrityError:
            pass

    # ---- deep-pharma inserters ----

    def add_binding(self, sid: int, source_slug: str, b: dict) -> None:
        if not isinstance(b, dict) or not b.get("target"):
            return
        src = self.source_ids[source_slug]
        action, qualifier = normalise_binding_action(b.get("action"))
        notes = b.get("notes")
        if qualifier:
            notes = f"{notes} ({qualifier})" if notes else qualifier
        ki_ci = b.get("ki_ci_nm") or [None, None]
        self.cur.execute(
            "INSERT INTO bindings(substance_id, target, target_base, action, ki_nm, ki_ci_lower_nm, ki_ci_upper_nm, kd_nm, ec50_nm, ic50_nm, emax_pct, intrinsic_activity_pct, affinity_tier, relative_tau, comparable_set, reference_agonist, species, tissue_or_cell, assay_system, radioligand, assay_notes, source_id, citation_id, is_review, confidence, notes) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                b.get("target"),
                normalize_target(b.get("target")).base,
                action,
                to_float(b.get("ki_nm")),
                to_float(ki_ci[0]) if isinstance(ki_ci, list) and len(ki_ci) > 0 else None,
                to_float(ki_ci[1]) if isinstance(ki_ci, list) and len(ki_ci) > 1 else None,
                to_float(b.get("kd_nm")),
                to_float(b.get("ec50_nm")),
                to_float(b.get("ic50_nm")),
                to_float(b.get("emax_pct")),
                to_float(b.get("intrinsic_activity_pct")),
                to_int(
                    b.get("affinity_tier")
                    if b.get("affinity_tier") is not None
                    else b.get("affinity")
                ),
                to_float(b.get("relative_tau")),
                b.get("comparable_set"),
                b.get("reference_agonist"),
                b.get("species"),
                b.get("tissue_or_cell"),
                classify_assay_system(b.get("tissue_or_cell")),
                b.get("radioligand_or_probe") or b.get("radioligand"),
                b.get("assay_buffer_notes") or b.get("assay_notes"),
                src,
                self.cite(b.get("reference")),
                1 if b.get("is_review") else 0,
                normalise_confidence(b.get("confidence")),
                notes,
            ),
        )
        self.stats["bindings"] += 1

    def add_functional(self, sid: int, source_slug: str, f: dict) -> None:
        if not isinstance(f, dict) or not f.get("target"):
            return
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO functional_assays(substance_id, target, readout, ec50_nm, ic50_nm, emax_pct, reference_agonist, species, cell_system, assay_system, source_id, citation_id, notes) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                f.get("target"),
                f.get("readout") or "unspecified",
                to_float(f.get("ec50_nm")),
                to_float(f.get("ic50_nm")),
                to_float(f.get("emax_pct")),
                f.get("reference_agonist"),
                f.get("species"),
                f.get("cell_system"),
                classify_assay_system(f.get("cell_system") or f.get("tissue_or_cell")),
                src,
                self.cite(f.get("reference")),
                f.get("notes"),
            ),
        )
        self.stats["functional_assays"] += 1

    def add_biased(self, sid: int, source_slug: str, b: dict) -> None:
        if not isinstance(b, dict) or not b.get("target"):
            return
        src = self.source_ids[source_slug]
        pathways = b.get("pathways_compared") or []
        if isinstance(pathways, list):
            pathways = ",".join(pathways)
        self.cur.execute(
            "INSERT INTO biased_agonism(substance_id, target, pathways_compared, bias_factor_log, bias_reference_compound, interpretation, source_id, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                b.get("target"),
                pathways,
                to_float(b.get("bias_factor_log")),
                b.get("bias_reference_compound"),
                b.get("interpretation"),
                src,
                self.cite(b.get("reference")),
            ),
        )
        self.stats["biased_agonism"] += 1

    def add_oligomer(self, sid: int, source_slug: str, o: dict) -> None:
        if not isinstance(o, dict) or not o.get("complex"):
            return
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO receptor_oligomers(substance_id, complex_description, evidence_type, functional_consequence, source_id, citation_id) VALUES (?, ?, ?, ?, ?, ?)",
            (
                sid,
                o.get("complex"),
                o.get("evidence"),
                o.get("functional_consequence"),
                src,
                self.cite(o.get("reference")),
            ),
        )
        self.stats["receptor_oligomers"] += 1

    def add_downstream(
        self, sid: int, source_slug: str, summary: str, citation: str | None = None
    ) -> None:
        if not summary:
            return
        # The enrichment passes that filled this table left notes to the curator
        # inline — "MISCATEGORIZED: …", "See deliriants enrichment file." — and
        # those shipped to the screen. A row that is nothing but notes goes.
        cleaned = strip_curator_notes(summary)
        if cleaned != summary:
            self.stats["curator_notes_stripped"] += 1
        if not cleaned:
            self.stats["downstream_all_curator_note"] += 1
            self.note_reject("downstream_all_curator_note", summary, sid=sid, source=source_slug)
            return
        summary = cleaned
        src = self.source_ids[source_slug]
        try:
            self.cur.execute(
                "INSERT INTO downstream_signalling(substance_id, source_id, summary, citation_id) VALUES (?, ?, ?, ?)",
                (sid, src, summary, self.cite(citation)),
            )
            self.stats["downstream_signalling"] += 1
        except sqlite3.IntegrityError:
            pass

    def add_neuroimaging(self, sid: int, source_slug: str, n: dict) -> None:
        if not isinstance(n, dict) or not n.get("modality"):
            return
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO neuroimaging(substance_id, modality, finding, source_id, citation_id) VALUES (?, ?, ?, ?, ?)",
            (sid, n.get("modality"), n.get("finding") or "", src, self.cite(n.get("reference"))),
        )
        self.stats["neuroimaging"] += 1

    def add_pk_route(self, sid: int, source_slug: str, r: dict) -> None:
        if not isinstance(r, dict) or not r.get("route"):
            return
        route = normalise_route(r.get("route", ""))
        if not route:
            return
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO pk_routes(substance_id, route, source_id, bioavailability_pct, cmax_ng_per_ml, tmax_min, auc_0_inf_ng_h_per_ml, half_life_min, vd_l_per_kg, clearance_ml_per_min_per_kg, protein_binding_pct, dose_in_study_mg, subject_n, demographics, species, citation_id, confidence, notes) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                route,
                src,
                to_float(r.get("bioavailability_pct")),
                to_float(r.get("cmax_ng_per_ml")),
                to_float(r.get("tmax_min")),
                to_float(r.get("auc_0_inf_ng_h_per_ml")),
                to_float(r.get("half_life_min")),
                to_float(r.get("vd_l_per_kg")),
                to_float(r.get("clearance_ml_per_min_per_kg")),
                to_float(r.get("protein_binding_pct")),
                to_float(r.get("dose_in_study_mg")),
                to_int(r.get("subject_n")),
                r.get("subject_demographics") or r.get("demographics"),
                (r.get("species") or None),
                self.cite(r.get("reference")),
                normalise_confidence(r.get("confidence")),
                r.get("notes"),
            ),
        )
        self.stats["pk_routes"] += 1

    #: Accepted values for ``concentration_effects.kind``. Anything else is stored
    #: as NULL (a descriptive row), so a consumer can trust that a non-null kind
    #: is one it knows how to interpret.
    CONC_EFFECT_KINDS = {"therapeutic_range"}

    def add_conc_effect(self, sid: int, source_slug: str, c: dict) -> None:
        if not isinstance(c, dict) or not c.get("effect"):
            return
        src = self.source_ids[source_slug]
        kind = c.get("kind")
        kind = kind if kind in self.CONC_EFFECT_KINDS else None
        self.cur.execute(
            # U+00B5 MICRO SIGN and U+03BC GREEK SMALL LETTER MU are
            # indistinguishable on screen and sort apart everywhere else; the
            # research pass used both. SI says micro is U+00B5.
            "INSERT INTO concentration_effects(substance_id, source_id, effect, kind, concentration_unit, threshold, peak_effect, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                src,
                c.get("effect"),
                kind,
                # U+00B5 MICRO SIGN and U+03BC GREEK SMALL LETTER MU look
                # identical and sort apart; the research pass used both.
                # SI says micro is U+00B5.
                (c.get("concentration_unit") or "ng/mL").replace("\u03bc", "\u00b5"),
                to_float(c.get("threshold")),
                to_float(c.get("peak_effect")),
                self.cite(c.get("reference")),
            ),
        )
        self.stats["concentration_effects"] += 1

    #: Accepted values for ``metabolism.metabolite_potency_basis``. Anything else
    #: is dropped to NULL rather than stored, so a consumer can trust that a
    #: non-null basis is one it knows how to interpret.
    POTENCY_BASES = {"clinical", "receptor_affinity", "in_vitro", "unknown"}

    #: Accepted values for ``metabolism.metabolite_mechanism_vs_parent``. See the
    #: column comment: only ``scaled`` licenses treating a potency as a
    #: multiplier. Anything unrecognized is stored as ``unknown``, never dropped
    #: to NULL, because "we did not classify this" and "this is not a scaled
    #: copy" must not look alike to a consumer.
    MECHANISM_VS_PARENT = {"scaled", "divergent", "unknown"}

    def add_metabolism(self, sid: int, source_slug: str, m: dict) -> None:
        if not isinstance(m, dict) or not m.get("enzyme"):
            return
        src = self.source_ids[source_slug]
        low, high = self._range_pair(m.get("metabolite_half_life_range_min"))
        basis = m.get("metabolite_potency_basis")
        basis = basis if basis in self.POTENCY_BASES else None
        # A potency with no basis is uninterpretable — the column has held both
        # clinical ratios and receptor-affinity ratios. Record it as 'unknown'
        # rather than letting it pass as though it were clinical.
        potency = to_float(m.get("metabolite_potency_vs_parent_pct"))
        if potency is not None and basis is None:
            basis = "unknown"
        if potency is None:
            basis = None
        mechanism = m.get("metabolite_mechanism_vs_parent")
        mechanism = mechanism if mechanism in self.MECHANISM_VS_PARENT else "unknown"
        # A target only means something next to a number to scope.
        target = m.get("metabolite_potency_target") if potency is not None else None
        # The mechanism note belongs with the row's prose rather than in a column
        # of its own — it exists to explain a 'divergent' call.
        notes = m.get("notes")
        if m.get("mechanism_note"):
            notes = f"{notes} {m['mechanism_note']}".strip() if notes else m["mechanism_note"]
        self.cur.execute(
            "INSERT INTO metabolism(substance_id, source_id, enzyme, fraction_of_clearance_pct, metabolite_name, metabolite_active, metabolite_potency_vs_parent_pct, metabolite_potency_basis, metabolite_potency_target, metabolite_mechanism_vs_parent, metabolite_half_life_min, metabolite_half_life_low_min, metabolite_half_life_high_min, formation_fraction_pct, metabolite_tmax_min, route, citation_id, notes) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                src,
                m.get("enzyme"),
                to_float(m.get("fraction_of_clearance_pct")),
                normalise_locus_prefix(m.get("metabolite_name")),
                1
                if m.get("metabolite_active")
                else (0 if m.get("metabolite_active") is False else None),
                potency,
                basis,
                target,
                mechanism,
                to_float(m.get("metabolite_half_life_min")),
                low,
                high,
                to_float(m.get("formation_fraction_pct")),
                to_float(m.get("metabolite_tmax_min")),
                m.get("route"),
                self.cite(m.get("reference")),
                notes,
            ),
        )
        self.stats["metabolism"] += 1

    @staticmethod
    def _range_pair(value: object) -> tuple[float | None, float | None]:
        """Split a ``[low, high]`` range into a pair, tolerating junk shapes."""
        if not isinstance(value, (list, tuple)) or len(value) != 2:
            return (None, None)
        low, high = to_float(value[0]), to_float(value[1])
        if low is not None and high is not None and low > high:
            low, high = high, low
        return (low, high)

    def add_ddi(self, sid: int, source_slug: str, d: dict) -> None:
        if not isinstance(d, dict) or not d.get("with"):
            return
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO drug_interactions_pk(substance_id, with_substance, mechanism, ki_um, clinical_effect, source_id, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                d.get("with"),
                d.get("mechanism"),
                to_float(d.get("ki_um")),
                d.get("clinical_effect"),
                src,
                self.cite(d.get("reference")),
            ),
        )
        self.stats["drug_interactions_pk"] += 1

    def add_pgx(
        self, sid: int, source_slug: str, gene: str, phenotype: str, citation: str | None = None
    ) -> None:
        if not gene or not phenotype:
            return
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO pharmacogenetics(substance_id, gene, phenotype_effects, source_id, citation_id) VALUES (?, ?, ?, ?, ?)",
            (sid, gene, phenotype, src, self.cite(citation)),
        )
        self.stats["pharmacogenetics"] += 1

    def add_off_target(self, sid: int, source_slug: str, o: dict) -> None:
        if not isinstance(o, dict) or not o.get("target"):
            return
        src = self.source_ids[source_slug]
        self.cur.execute(
            "INSERT INTO off_targets(substance_id, target, ki_or_ic50_nm, concern_level, clinical_consequence, source_id, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (
                sid,
                o.get("target"),
                to_float(o.get("ki_or_ic50_nm")),
                o.get("concern_level"),
                o.get("clinical_consequence"),
                src,
                self.cite(o.get("reference")),
            ),
        )
        self.stats["off_targets"] += 1

    def add_class_context(self, ctx: dict, source_slug: str = "peer-review-primary") -> int | None:
        if not isinstance(ctx, dict):
            return None
        slug = ctx.get("class_context_id") or ctx.get("slug")
        name = ctx.get("class_name") or ctx.get("display_name") or slug
        if not slug or not name:
            return None
        # Some of these records are findings about the source data, not classes:
        # "Data integrity issues in source list", "…— miscategorized in this
        # group". They are excluded here rather than filtered in the app, so
        # nothing downstream has to know which is which.
        if slug in CLASS_CONTEXT_EXCLUDE:
            self.stats["class_contexts_excluded"] += 1
            return None
        name = CLASS_CONTEXT_NAMES.get(slug, name)
        name, subtitle = split_class_name(name)
        src = self.source_ids.get(source_slug)
        try:
            self.cur.execute(
                "INSERT INTO class_contexts(slug, display_name, subtitle, shared_mechanism, shared_pk, shared_safety, sar_summary, source_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    slug,
                    name,
                    subtitle,
                    normalize_class_quotes(ctx.get("shared_mechanism")),
                    normalize_class_quotes(ctx.get("shared_pk_summary") or ctx.get("shared_pk")),
                    normalize_class_quotes(ctx.get("shared_safety")),
                    normalize_class_quotes(ctx.get("sar_summary")),
                    src,
                ),
            )
            cid = self.cur.lastrowid
        except sqlite3.IntegrityError:
            row = self.cur.execute(
                "SELECT id FROM class_contexts WHERE slug = ?", (slug,)
            ).fetchone()
            cid = row[0] if row else None
        if cid:
            for ref in ctx.get("key_references") or []:
                citation_id = self.cite(ref)
                if citation_id:
                    try:
                        self.cur.execute(
                            "INSERT INTO class_citations(class_context_id, citation_id) VALUES (?, ?)",
                            (cid, citation_id),
                        )
                    except sqlite3.IntegrityError:
                        pass
            self.stats["class_contexts"] += 1
        return cid

    def link_substance_class(self, sid: int, class_context_id: int) -> None:
        try:
            self.cur.execute(
                "INSERT INTO substance_classes(substance_id, class_context_id) VALUES (?, ?)",
                (sid, class_context_id),
            )
        except sqlite3.IntegrityError:
            pass

    # ---- file ingesters ----

    def _ingest_substance_record(
        self,
        s: dict,
        slug: str,
        *,
        inchikey: str | None = None,
        pubchem_cid: int | None = None,
        cas: str | None = None,
    ) -> int | None:
        """Insert all facts from one BundledSubstance dict, attributing every
        row to the given source slug. Shared body for the merged-JSON and
        sourced-JSON ingesters.

        Records with chemistry-noise names ("(R)-...", "(+/-)-..." etc.) are
        skipped at the source — they're IUPAC artefacts, not substances anyone
        would log in a harm-reduction tracker.
        """
        name = s.get("name") or ""
        if is_chemistry_noise(name):
            return None
        source_page = name
        # Fix up scraped-source mislabels (e.g. TripSit's "apap" → Acetaminophen)
        # so they merge with the properly-named entry rather than duplicating it.
        name = _SOURCED_NAME_FIX.get(normalise(name), name)
        # Chemical identifiers ride the provenance wrapper for scraped sources
        # (inchikey/pubchem_cid/cas kwargs); the curated overlay carries them —
        # plus formula/molarMass — on the substance object itself. Prefer the
        # wrapper, fall back to the object, so both paths populate the row.
        sid = self.upsert_substance(
            name,
            aliases=s.get("aliases") or [],
            inchikey=inchikey or s.get("inchikey"),
            pubchem_cid=pubchem_cid if pubchem_cid is not None else to_int(s.get("pubchemCID")),
            cas=cas or s.get("cas"),
            # Without this, a curated file pins the InChIKey but not the
            # structure, and a source back-fills a SMILES that contradicts it
            # (racemic norephedrine·HCl over Cathine's (1S,2S) free-base key).
            # Curated is ingested first, so this wins the COALESCE.
            smiles=s.get("smiles"),
            formula=s.get("formula"),
            molecular_weight=to_float(s.get("molarMass")),
            source_slug=slug,
        )
        if sid is None:
            return None
        if slug in _SOURCE_PAGE_COLUMNS:
            column, page = _SOURCE_PAGE_COLUMNS[slug], source_page
            self.cur.execute(
                f"UPDATE substances SET {column}=COALESCE({column}, ?) WHERE id=?", (page, sid)
            )
        # Curated presentation/sort overrides (also valid on override-only files).
        if slug == "piru-curated":
            if s.get("displayName"):
                self.cur.execute(
                    "UPDATE substances SET display_name = ? WHERE id = ?", (s["displayName"], sid)
                )
            if s.get("popularity") is not None:
                self.cur.execute(
                    "UPDATE substances SET popularity = ? WHERE id = ?",
                    (to_float(s["popularity"]), sid),
                )
            if s.get("defaultRoute"):
                self.cur.execute(
                    "UPDATE substances SET default_route = ? WHERE id = ?",
                    (normalise_route(s["defaultRoute"]), sid),
                )
            # Curated editorial content (JSON-blob columns). Popular-substances
            # only; absent (NULL) for everything else. Never auto-derived.
            aka = s.get("popularAliases")
            if isinstance(aka, list):
                clean = [a.strip() for a in aka if isinstance(a, str) and a.strip()]
                if clean:
                    self.cur.execute(
                        "UPDATE substances SET popular_aliases = ? WHERE id = ?",
                        (json.dumps(clean, ensure_ascii=False), sid),
                    )
            myths = build_misconceptions_json(s.get("misconceptions"))
            if myths:
                self.cur.execute(
                    "UPDATE substances SET misconceptions = ? WHERE id = ?",
                    (myths, sid),
                )
                self.stats["curated_misconceptions"] = (
                    self.stats.get("curated_misconceptions", 0) + 1
                )
            combos = build_combinations_json(s.get("combinations"))
            if combos:
                self.cur.execute(
                    "UPDATE substances SET combinations = ? WHERE id = ?",
                    (combos, sid),
                )
                self.stats["curated_combinations"] = self.stats.get("curated_combinations", 0) + 1
            water = build_water_heat_json(s.get("waterHeat"))
            if water:
                self.cur.execute(
                    "UPDATE substances SET water_heat = ? WHERE id = ?",
                    (water, sid),
                )
                self.stats["curated_water_heat"] = self.stats.get("curated_water_heat", 0) + 1
        if s.get("category"):
            self.add_category(sid, slug, s["category"])
        for tag in s.get("tags") or []:
            self.add_tag(sid, slug, tag)
        # Per-source dose exceptions (data/curated/dose-source-exceptions.json).
        # drug.community applies this in its own ingester; every other source
        # flows through here, which is how the erowid books are reached.
        #
        # Matched against the record's own name AND the name it resolved to, so
        # an entry can be written once under the name the catalog shows. Sources
        # disagree constantly about what a compound is called — PsychonautWiki
        # files CDP-Choline under "Citicoline", drug.community files MXP as
        # "MXP (Methoxphenidine)" — and keying on the raw record alone means an
        # exception silently does nothing, which looks exactly like a fixed row.
        # An Erowid record is filed under its chapter's substance, and its book
        # code (`_record_name`) is still the name its exceptions are keyed on.
        record_name = s.get("_record_name") or name
        skip_routes = self._exception_for(self._dose_skip_map(slug), record_name, sid)
        drop_routes = self._exception_for(self._route_drop_map(slug), record_name, sid)
        drop_durations = self._exception_for(self._duration_drop_map(slug), record_name, sid)
        for r in s.get("routes") or []:
            if not isinstance(r, dict):
                continue
            route_key = normalise_route(r.get("route") or "")
            # `"drop": "route"` — the route is not offered at all, so nothing
            # from it is ingested (ladder, timeline or protocol).
            if drop_routes and drop_routes.covers(
                route_key, effective=bool(r.get("doses") or r.get("duration"))
            ):
                self.stats["route_dropped"] += 1
                continue
            doses = r.get("doses") or {}
            route_ref = r.get("source")  # optional per-route citation (dose + duration)
            # A curated route may cite its ladder and its timeline separately.
            dose_ref = r.get("doseSource") or route_ref
            duration_ref = r.get("durationSource") or route_ref
            if doses and skip_routes and skip_routes.covers(route_key):
                self.stats["dose_skipped"] += 1
                doses = {}  # drop the ladder, keep whatever duration rides with it
            # An empty `doses` block is fine here — `add_dose` drops a row with
            # no tiers, so a curated route can carry durations alone.
            self.add_dose(
                sid,
                slug,
                r.get("route", ""),
                r.get("unit", "mg"),
                threshold=doses.get("threshold"),
                light=doses.get("light"),
                common=doses.get("common"),
                strong=doses.get("strong"),
                heavy=doses.get("heavy"),
                notes=r.get("notes"),
                salt_form=canonical_salt_form(r.get("saltForm")),
                citation=dose_ref,
            )
            if r.get("duration"):
                if drop_durations and drop_durations.covers(route_key):
                    self.stats["duration_skipped"] += 1
                else:
                    self.add_duration_profile(
                        sid, slug, r.get("route", ""), r["duration"], citation=duration_ref
                    )
            if r.get("durationOfAction"):
                self.add_duration_of_action(
                    sid, slug, r.get("route", ""), r["durationOfAction"], citation=route_ref
                )
            if r.get("protocolDosing"):
                self.add_protocol_dosing(
                    sid, slug, r.get("route", ""), r.get("unit", "mg"), r["protocolDosing"]
                )
        if s.get("peptideProfile"):
            self.add_peptide_profile(sid, slug, s["peptideProfile"])
        # A curated half-life is either a point value or the range its source states; the
        # range carries the point value with it, as sqrt(min*max), so every reader of
        # `half_life_minutes` keeps working.
        lo, hi = s.get("halfLifeMinutesMin"), s.get("halfLifeMinutesMax")
        if s.get("halfLifeMinutes") is not None or (lo is not None and hi is not None):
            point = s.get("halfLifeMinutes")
            self.add_half_life(
                sid,
                slug,
                float(point) if point is not None else None,
                citation=s.get("halfLifeSource"),
                minutes_min=float(lo) if lo is not None else None,
                minutes_max=float(hi) if hi is not None else None,
            )
        if s.get("mechanismOfAction"):
            moa = s["mechanismOfAction"]
            self.add_mechanism_summary(
                sid,
                slug,
                moa.get("summary") or moa.get("description") or "",
                description=moa.get("description"),
                citation=first_citable_reference(moa.get("references")),
            )
            for b in moa.get("bindings") or []:
                if not isinstance(b, dict):
                    continue
                # Pass the binding through intact so a per-binding `reference`
                # (and any measured Ki/IC50) is preserved, not dropped.
                self.add_binding(sid, slug, {**b, "action": b.get("action") or "modulator"})
        # Substance-level references: the top-level `sources` plus any mechanism
        # `references`. Every distinct primary ref becomes a tappable citation.
        refs = list(s.get("sources") or [])
        refs += list((s.get("mechanismOfAction") or {}).get("references") or [])
        refs += list(s.get("descriptionReferences") or [])
        for ref in refs:
            if isinstance(ref, str) and ref.strip():
                self.add_substance_citation(sid, ref.strip())
        # Prose description. No scraped source carries this key — PsychonautWiki's
        # descriptions arrive through their own ingester — so it exists to give the
        # curated layer a way to supply one, for substances where the scrapers left
        # the slot empty (codeine, melatonin).
        if s.get("description"):
            self.add_description(
                sid,
                slug,
                s["description"],
                citation=first_citable_reference(s.get("descriptionReferences")),
            )
        effects_ref = s.get("effectsSource")
        for e in s.get("effects") or []:
            self.add_effect(sid, slug, e, citation=effects_ref)
        se_ref = s.get("subjectiveEffectsSource")
        for se in s.get("subjectiveEffects") or []:
            if isinstance(se, dict):
                self.add_subjective_effect(
                    sid, slug, se.get("name"), se.get("description"), citation=se_ref
                )
            elif isinstance(se, str):
                self.add_subjective_effect(sid, slug, se, citation=se_ref)
        if s.get("toleranceInfo"):
            self.add_tolerance(sid, slug, s["toleranceInfo"])
        return sid

    def ingest_curated_substances(self, directory: Path) -> list[str]:
        """Ingest the hand-curated per-substance files (data/curated/substances/
        *.json). Each file is one substance object matching the iOS `Substance`
        Codable; attributed to `piru-curated`. Run BEFORE the scraped sources so
        curated chemical identifiers win the COALESCE in `upsert_substance`.

        Returns the list of normalised curated names so the sourced-JSON
        ingester can treat them as known (and let Wikidata enrich rather than
        skip a noise-named variant of a curated compound)."""
        names: list[str] = []
        if not directory.is_dir():
            return names
        # Sort by filename for a deterministic, reproducible ingest order.
        for fp in sorted(directory.glob("*.json")):
            try:
                entry = json.loads(fp.read_text())
            except (ValueError, OSError) as exc:
                print(f"  WARNING: curated file {fp.name} failed to load: {exc}", file=sys.stderr)
                continue
            if not isinstance(entry, dict) or not entry.get("name"):
                print(
                    f"  WARNING: curated file {fp.name} is not a substance object", file=sys.stderr
                )
                continue
            names.append(normalise(entry["name"]))
            if entry.get("activeIngredient"):
                self._active_ingredients[normalise(entry["name"])] = entry["activeIngredient"]
            self._ingest_substance_record(
                entry,
                "piru-curated",
                inchikey=entry.get("inchikey"),
                pubchem_cid=to_int(entry.get("pubchemCID")),
                cas=entry.get("cas"),
            )
            # Additional browse homes (multi-class compounds). Primary category
            # stays the resolved winner; these only add browse membership.
            extra = entry.get("extraCategories") or []
            if extra:
                sid = self.substance_ids.get(normalise(entry["name"]))
                if sid is not None:
                    for cat in extra:
                        self.cur.execute(
                            "INSERT OR IGNORE INTO browse_extra_categories"
                            "(substance_id, category) VALUES(?, ?)",
                            (sid, cat),
                        )
        self.stats["curated_files"] = len(names)
        return names

    def ingest_curated_mechanisms(self, path: Path) -> None:
        """Ingest the curated mechanism-of-action records relocated from the iOS
        ``MechanismOfActionDatabase`` Swift file. Each record is::

            {"name", "summary", "description",
             "bindings": [{"target", "action", "affinity_tier"}],
             "references": ["doi/pmid", ...]}

        attributed to ``piru-curated``. Run AFTER every substance is ingested so
        a name resolves whether it originates from curated, scraped, or
        FreeOD/PW data. Names are resolved canonical-first, then via the alias
        table (so an alias-keyed record like a salt form still lands). Records
        whose name resolves to no substance are skipped with a warning
        (no-silent-drops). The summary/description ship as ``language = 'en'``;
        a later translation stage fills zh. Bindings carry an ordinal
        ``affinity_tier`` (no numeric Ki) — the app union-merges them with any
        measured rows, preferring numeric Ki where present."""
        if not path.exists():
            return
        try:
            records = json.loads(path.read_text())
        except (ValueError, OSError) as exc:
            print(f"  WARNING: {path.name} failed to load: {exc}", file=sys.stderr)
            return
        if not isinstance(records, list):
            return
        skipped: list[str] = []
        for rec in records:
            if not isinstance(rec, dict) or not rec.get("name"):
                continue
            name = rec["name"]
            sid = self.substance_ids.get(normalise(name))
            if sid is None:
                row = self.cur.execute(
                    "SELECT substance_id FROM aliases WHERE lower(alias) = ? LIMIT 1",
                    (name.lower(),),
                ).fetchone()
                sid = row[0] if row else None
            if sid is None:
                skipped.append(name)
                continue
            refs = rec.get("references") or []
            self.add_mechanism_summary(
                sid,
                "piru-curated",
                rec.get("summary") or rec.get("description") or "",
                description=rec.get("description"),
                citation=first_citable_reference(refs),
            )
            for b in rec.get("bindings") or []:
                if isinstance(b, dict) and b.get("target"):
                    self.add_binding(sid, "piru-curated", b)
            for ref in refs:
                if isinstance(ref, str) and ref.strip():
                    self.add_substance_citation(sid, ref.strip())
        self.stats["curated_mechanisms"] = len(records) - len(skipped)
        if skipped:
            print(
                f"  WARNING: curated mechanisms skipped (no substance match): {skipped}",
                file=sys.stderr,
            )

    def ingest_mechanism_lines(self, path: Path = MECHANISM_LINES) -> None:
        """Piru's one-sentence mechanism line for each Pyrls medication that no curated
        mechanism covers, as ``piru-curated``.

        Keyed by Pyrls record name and resolved through ``ingest_pyrls``'s own mapping,
        so a line lands on the row that record became. Runs after
        ``ingest_curated_mechanisms`` and before ``ingest_class_mechanisms``: a
        per-substance curated record keeps its slot (the insert collides and is
        counted as ``mechanism_lines_superseded``), and a line, being about this one
        drug, keeps a class paragraph off it."""
        if not path.exists():
            return
        lines = json.loads(path.read_text())["lines"]
        written = superseded = 0
        unmatched: list[str] = []
        for name, line in sorted(lines.items()):
            sid = self._pyrls_sids.get(name)
            if sid is None:
                unmatched.append(name)
                continue
            before = self.stats["mechanisms_summary"]
            self.add_mechanism_summary(sid, "piru-curated", line)
            if self.stats["mechanisms_summary"] > before:
                written += 1
            else:
                superseded += 1
        self.stats["mechanism_lines"] = written
        self.stats["mechanism_lines_superseded"] = superseded
        if unmatched:
            print(
                f"  WARNING: mechanism lines with no pyrls substance: {unmatched}",
                file=sys.stderr,
            )

    def apply_mechanism_overrides(self, path: Path = MECHANISM_LINES) -> None:
        """Replace the English mechanism prose of a row whose source Piru cannot edit.

        A cached scrape has no editable origin in this repo, so a sentence in it that
        claims efficacy or hands out guidance can only be corrected here. The
        replacement keeps the source's pharmacology and its attribution; only the
        claim is cut. Keyed by canonical substance name, applied after every ingester
        so the row it rewrites exists. `piru-curated` rows are left alone: Piru edits
        those at their source, and a substance can carry both. `pipeline/audit/claim_language.py` gates the
        replacements.
        """
        if not path.exists():
            return
        overrides = json.loads(path.read_text()).get("overrides", {})
        applied = 0
        unmatched: list[str] = []
        for name, prose in sorted(overrides.items()):
            n = self.cur.execute(
                """UPDATE mechanisms_summary
                      SET summary = ?, description = NULL
                    WHERE language = 'en'
                      AND source_id <> (SELECT id FROM sources WHERE slug = 'piru-curated')
                      AND substance_id = (SELECT id FROM substances WHERE canonical_name = ?)""",
                (prose, name),
            ).rowcount
            if n:
                applied += n
            else:
                unmatched.append(name)
        self.stats["mechanism_overrides"] = applied
        if unmatched:
            print(
                f"  WARNING: mechanism overrides with no English row: {unmatched}",
                file=sys.stderr,
            )

    def ingest_class_mechanisms(self, path: Path) -> None:
        """The class-level mechanism layer — shared prose and receptor targets — fanned out
        to each member substance.

        Relocated from the iOS ``MechanismOfActionDatabase`` class templates. The file is
        ``{"classes": [{"class", "substances": [...], "prose": {lang: {summary, description}},
        "bindings": [{target, action, affinity_tier}], "why"}]}``; everything is attributed to
        ``piru-curated``, prose in each of en / zh-Hans / zh-Hant, bindings as an ordinal tier
        with no numeric value and no citation.

        **Both fan-outs write only where the substance has nothing of that kind already**, and
        for the same reason in two registers — a class generalisation may never displace a
        per-substance fact:

        * **Prose is written ONLY where no reader of that language has a ``mechanisms_summary``
          row**: English where the substance has no English row, Chinese where it has none at all.
          ``piru-curated`` outranks every other source, so a class paragraph written over a
          substance that already has a pyrls or medtap summary would put "Selective Serotonin
          Reuptake Inhibitor (SSRI)" above the text written about that specific drug.
        * **A binding is written ONLY where the substance has no row for that target yet.** The
          app resolves a displayed tier as ``COALESCE(MAX(curated_tier), MAX(derived_tier), 1)``
          per (target, action), so a generic class tier written beside a measured row would
          override the measurement. Skipping keeps "the cited panel wins" true structurally rather than by convention.
        * **No citation.** These are class generalizations, not readings of a paper. A value-less
          row carrying a ``citation_id`` joins that citation's comparability group and, having no
          value on any basis, makes the whole group unplottable — it would silently delete a
          signature chart.

        Runs after every binding source (flagship included) so the skip sees the final panel. The
        reported count is rows written; the substance-merge passes further down can collapse a
        couple of them, so the shipped total runs slightly under it.
        """
        if not path.exists():
            return
        try:
            doc = json.loads(path.read_text())
        except (ValueError, OSError) as exc:
            print(f"  WARNING: {path.name} failed to load: {exc}", file=sys.stderr)
            return
        classes = doc.get("classes") if isinstance(doc, dict) else None
        if not isinstance(classes, list):
            return

        def fold(target: str) -> str:
            """Mirror of ReceptorTargetKey.fold: drop a non-leading qualifier parenthetical and a
            trailing ' receptor(s)', then casefold. Keeps a leading parenthetical, which is the
            whole name rather than a qualifier."""
            t = target.strip()
            if not t.startswith("("):
                t = re.sub(r"\s*\([^)]*\)\s*$", "", t).strip()
            t = re.sub(r"\s+receptors?$", "", t, flags=re.IGNORECASE).strip()
            return t.casefold()

        written = skipped_existing = prose_written = prose_skipped = 0
        unmatched: list[str] = []
        for rec in classes:
            if not isinstance(rec, dict):
                continue
            bindings = [
                b for b in rec.get("bindings") or [] if isinstance(b, dict) and b.get("target")
            ]
            prose = rec.get("prose") or {}
            for name in rec.get("substances") or []:
                sid = self.substance_ids.get(normalise(name))
                if sid is None:
                    row = self.cur.execute(
                        "SELECT substance_id FROM aliases WHERE lower(alias) = ? LIMIT 1",
                        (name.lower(),),
                    ).fetchone()
                    sid = row[0] if row else None
                if sid is None:
                    unmatched.append(name)
                    continue
                # Prose: only where no reader of that language already has a summary.
                # An English reader sees only English rows, so a FreeOD summary in
                # Chinese leaves them nothing and the class paragraph fills English. A
                # Chinese reader falls back to any row, English included, so Chinese
                # class prose goes only to a substance with no summary at all.
                described = {
                    r[0]
                    for r in self.cur.execute(
                        "SELECT language FROM mechanisms_summary WHERE substance_id = ?", (sid,)
                    )
                }
                for lang, text in prose.items():
                    if not isinstance(text, dict) or not text.get("summary"):
                        continue
                    english = lang in ("en", "und")
                    if (described & {"en", "und"}) if english else described:
                        prose_skipped += 1
                        continue
                    self.add_mechanism_summary(
                        sid,
                        "piru-curated",
                        text["summary"],
                        description=text.get("description"),
                        language=lang,
                    )
                    prose_written += 1

                have = {
                    fold(r[0])
                    for r in self.cur.execute(
                        "SELECT target FROM bindings WHERE substance_id = ?", (sid,)
                    )
                }
                for b in bindings:
                    if fold(b["target"]) in have:
                        skipped_existing += 1
                        continue
                    # `notes` is unread by the app and is the only way to tell these apart from
                    # the per-substance curated rows that share the source slug — which the
                    # shipped-DB gate in test_sqlite.py needs, since the two kinds must obey
                    # different rules about sitting beside a measurement.
                    self.add_binding(
                        sid,
                        "piru-curated",
                        {
                            **b,
                            "reference": None,
                            "notes": f"class-level generalization ({rec.get('class')})",
                        },
                    )
                    have.add(fold(b["target"]))
                    written += 1
        self.stats["class_mechanism_bindings"] = written
        self.stats["class_mechanism_bindings_skipped"] = skipped_existing
        self.stats["class_mechanism_prose"] = prose_written
        self.stats["class_mechanism_prose_skipped"] = prose_skipped
        if unmatched:
            print(
                f"  WARNING: class-mechanism bindings, no substance match: {sorted(set(unmatched))}",
                file=sys.stderr,
            )

    def ingest_sourced_substances(self, path: Path, *, known_names: set[str] | None = None) -> None:
        """SubstanceCollector's per-record sourced output. Each record carries
        its provenance (mapped 1:1 to sources.slug) so every fact gets
        attributed correctly without merge-time information loss.

        `piru-curated` records here are IGNORED — curated data is ingested
        directly from CURATED_DIR by ingest_curated_substances(). This keeps a
        single source of truth that holds even if a stale collector run
        re-bakes the overlay into this file. `known_names` (the curated names)
        seed the Wikidata-noise allowlist so a noise-named Wikidata variant of a
        curated compound enriches it instead of being dropped.

        Wikidata's SPARQL net catches IUPAC chemistry noise that isn't useful
        in a harm-reduction library: stereo-prefixed variants like
        "(+/-)-noradrenaline", "(R)-N-trans-feruloyloctopamine",
        "(E,E)-bastadin 19" — chemical curiosities, not consumed substances.
        Skip wikidata records whose name matches the noise pattern UNLESS
        another source also carries them (in which case the merged record
        keeps real data and the wikidata row just adds aliases).
        """
        if not path.exists():
            return
        data = json.loads(path.read_text())
        if not isinstance(data, list):
            return
        # Index non-wikidata names so we can let wikidata enrich them but
        # skip the wikidata-only noise rows. Seed with the curated names too —
        # curated substances were ingested separately and are real compounds, so
        # a wikidata noise-variant of one should enrich it, not be dropped.
        non_wikidata_names: set[str] = set(known_names or set())
        for rec in data:
            substance = rec.get("substance")
            slug = rec.get("provenance")
            if isinstance(substance, dict) and slug and slug != "wikidata":
                name = (substance.get("name") or "").strip()
                if name:
                    non_wikidata_names.add(normalise(name))

        records = sorted(
            data,
            key=lambda r: (
                r.get("provenance", ""),
                remapped_record((r.get("substance") or {}).get("name", "")),
                (r.get("substance") or {}).get("name", "").lower(),
            ),
        )
        for rec in records:
            substance = rec.get("substance")
            slug = rec.get("provenance")
            if not isinstance(substance, dict) or not slug:
                continue
            # Curated data is ingested from CURATED_DIR, not here — ignore any
            # stale piru-curated rows a collector run may have left behind.
            if slug in ("piru-curated", "erowid-pihkal", "erowid-tihkal", "tripsit"):
                continue
            if slug == "wikidata":
                name = (substance.get("name") or "").strip()
                if is_chemistry_noise(name) and normalise(name) not in non_wikidata_names:
                    continue
            if slug not in self.source_ids:
                slug = "piru-curated"
            self._ingest_substance_record(
                substance,
                slug,
                inchikey=rec.get("inchiKey"),
                pubchem_cid=to_int(rec.get("pubchemCID")),
                cas=rec.get("cas"),
            )

    def ingest_shulgin_monographs_identity(self, path: Path = SHULGIN_MONOGRAPHS) -> set[str]:
        """Seed verified Shulgin monograph compounds, taxonomy, and bibliographic
        ISBN citations under `peer-review-primary` without minting InChIKeys at
        ingest (preserving structural dedup behavior). Returns normalized names
        so Wikidata enrichment and stub pruning preserve monograph compounds."""
        names: set[str] = set()
        for entry in load_shulgin_monographs(path):
            target = (entry.get("substance") or "").strip()
            if not target:
                continue
            names.add(normalise(target))
            aliases = [a for a in (entry.get("aliases") or []) if isinstance(a, str) and a.strip()]
            sid = self.upsert_substance(target, aliases=aliases, source_slug="peer-review-primary")
            for tag in entry.get("tags") or []:
                self.add_tag(sid, "peer-review-primary", tag)
            if entry.get("citation"):
                self.add_substance_citation(sid, entry["citation"])
        return names

    def ingest_shulgin_monographs_dosing(self, path: Path = SHULGIN_MONOGRAPHS) -> dict[str, int]:
        """Ingest purely factual numeric dosage and duration figures from
        Shulgin & Shulgin's published monographs under `peer-review-primary`
        with bibliographic ISBN citations.

        Runs after the open-wiki ingesters and fills routes that no open wiki
        already covers, so higher-resolution 5-tier dose ladders and multi-phase
        timelines on flagship compounds stay undisturbed while monograph-only
        compounds and routes retain complete cited coverage."""
        stats = {"doses": 0, "durations": 0, "doses_covered": 0, "durations_covered": 0}
        index = self._alias_index()
        for entry in load_shulgin_monographs(path):
            target = (entry.get("substance") or "").strip()
            if not target:
                continue
            sid = self.substance_ids.get(normalise(target)) or index.get(normalise(target))
            if sid is None:
                continue
            if entry.get("category"):
                has_cat = self.cur.execute(
                    "SELECT 1 FROM categories c JOIN sources so ON so.id = c.source_id "
                    "WHERE c.substance_id = ? AND so.slug IN ("
                    "'piru-curated', 'dosewiki', 'drug.community', 'psychonautwiki', "
                    "'dailymed', 'freeodwiki') LIMIT 1",
                    (sid,),
                ).fetchone()
                if not has_cat:
                    self.add_category(sid, "peer-review-primary", entry["category"])
            citation = entry.get("citation")
            book_label = f"shulgin-{entry.get('book', 'monograph')}"
            for r in entry.get("routes") or []:
                if not isinstance(r, dict):
                    continue
                route_key = normalise_route(r.get("route") or "oral")
                doses = r.get("doses") or {}
                if doses:
                    doses = self._shulgin_dosage_gate(
                        sid, book_label, route_key, {"dosageText": r.get("dosage_text")}, doses
                    )
                if doses:
                    has_open_dose = self.cur.execute(
                        "SELECT 1 FROM dose_ranges WHERE substance_id = ? AND route = ? LIMIT 1",
                        (sid, route_key),
                    ).fetchone()
                    if has_open_dose:
                        stats["doses_covered"] += 1
                    else:
                        before = self.stats["dose_ranges"]
                        self.add_dose(
                            sid,
                            "peer-review-primary",
                            route_key,
                            r.get("unit", "mg"),
                            threshold=doses.get("threshold"),
                            light=doses.get("light"),
                            common=doses.get("common"),
                            strong=doses.get("strong"),
                            heavy=doses.get("heavy"),
                            citation=citation,
                        )
                        if self.stats["dose_ranges"] > before:
                            stats["doses"] += 1
                if r.get("duration"):
                    has_open_dur = self.cur.execute(
                        "SELECT 1 FROM durations WHERE substance_id = ? AND route = ? LIMIT 1",
                        (sid, route_key),
                    ).fetchone()
                    if has_open_dur:
                        stats["durations_covered"] += 1
                    else:
                        before = self.stats["durations"]
                        self.add_duration_profile(
                            sid,
                            "peer-review-primary",
                            route_key,
                            r["duration"],
                            citation=citation,
                        )
                        if self.stats["durations"] > before:
                            stats["durations"] += 1
        return stats

    def ingest_catalog_taxonomy_identity(self, path: Path = CATALOG_TAXONOMY) -> set[str]:
        """Seed catalog-only substances from `data/curated/catalog-taxonomy.json`
        so downstream identifier backfill (PubChem, Wikidata, NPS) attaches to them
        and stub pruning preserves them."""
        names: set[str] = set()
        if not path.exists():
            return names
        for entry in json.loads(path.read_text()).get("entries", []):
            target = (entry.get("substance") or "").strip()
            if not target:
                continue
            if entry.get("seed_substance"):
                names.add(normalise(target))
                self.upsert_substance(target, source_slug="piru-curated")
        return names

    def ingest_catalog_taxonomy_metadata(self, path: Path = CATALOG_TAXONOMY) -> dict[str, int]:
        """Gap-fill curated categories, synonyms, and structural tags from
        `data/curated/catalog-taxonomy.json`. Category rows are written only where
        no higher-priority community or clinical source already supplied one."""
        stats = {"categories": 0, "aliases": 0, "tags": 0, "unmatched": 0}
        if not path.exists():
            return stats
        index = self._alias_index()
        for entry in json.loads(path.read_text()).get("entries", []):
            target = (entry.get("substance") or "").strip()
            if not target:
                continue
            sid = self.substance_ids.get(normalise(target)) or index.get(normalise(target))
            if sid is None:
                stats["unmatched"] += 1
                continue
            if entry.get("category"):
                has_cat = self.cur.execute(
                    "SELECT 1 FROM categories c JOIN sources so ON so.id = c.source_id "
                    "WHERE c.substance_id = ? AND so.slug IN ("
                    "'piru-curated', 'dosewiki', 'drug.community', 'psychonautwiki', "
                    "'dailymed', 'freeodwiki') LIMIT 1",
                    (sid,),
                ).fetchone()
                if not has_cat:
                    before = self.stats["categories"]
                    self.add_category(sid, "piru-curated", entry["category"])
                    if self.stats["categories"] > before:
                        stats["categories"] += 1
            for alias in entry.get("aliases") or []:
                before = self.stats["aliases"]
                self._add_alias(sid, alias, "piru-curated")
                if self.stats["aliases"] > before:
                    stats["aliases"] += 1
            for tag in entry.get("tags") or []:
                before = self.stats["tags"]
                self.add_tag(sid, "piru-curated", tag)
                if self.stats["tags"] > before:
                    stats["tags"] += 1
        return stats

    def ingest_bundled_substances(self, path: Path) -> None:
        """Legacy ingester for the post-merge bundled JSON. Attributes
        everything to piru-curated. Used only when sourced-substances.json is
        absent (e.g. a clean clone that hasn't run the Swift collector yet);
        in that case we still want *something* in the DB rather than nothing.
        """
        if not path.exists():
            return
        data = json.loads(path.read_text())
        for s in sorted(data, key=lambda x: x.get("name", "").lower()):
            self._ingest_substance_record(s, "piru-curated")

    def ingest_subfxonex(self, path: Path) -> None:
        """Load the SubFxOnEx ontology release into the two concept tables.

        Rollups are inserted before atomics so the parent FK resolves
        (foreign_keys is ON). Every concept and alias in the release is shipped
        — the license asks for the data unmodified in shape, and a trimmed
        vocabulary would silently orphan any descriptor id a note already holds.
        """
        if not path.exists():
            print(
                f"  (no SubFxOnEx snapshot at {path}; run pipeline/fetch/subfxonex.py)",
                file=sys.stderr,
            )
            return
        data = json.loads(path.read_text())
        concepts = data.get("concepts") or []
        aliases = data.get("aliases") or []
        overrides: dict[str, str] = {}
        if EFFECT_GLOSSARY_OVERRIDES.exists():
            overrides = json.loads(EFFECT_GLOSSARY_OVERRIDES.read_text()).get("overrides") or {}
        by_kind = {"rollup": 0, "atomic": 1}
        ordered = sorted(
            concepts, key=lambda c: (by_kind.get(c.get("kind"), 2), c.get("position", 0), c["id"])
        )
        known: set[str] = set()
        used_overrides: set[str] = set()
        for c in ordered:
            parent = c.get("parent_id")
            if parent is not None and parent not in known:
                raise ValueError(
                    f"SubFxOnEx concept {c['id']} ({c.get('name')}) names unknown parent {parent}"
                )
            slug = c["slug"]
            definition = overrides.get(slug, c.get("definition"))
            if slug in overrides:
                used_overrides.add(slug)
            self.cur.execute(
                "INSERT INTO subjective_effect_concepts(id, name, slug, domain, kind, parent_id, position, definition)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    c["id"],
                    c["name"],
                    slug,
                    c["domain"],
                    c["kind"],
                    parent,
                    int(c.get("position", 0)),
                    definition,
                ),
            )
            known.add(c["id"])
        unused_overrides = sorted(set(overrides) - used_overrides)
        if unused_overrides:
            raise ValueError(
                f"effect-glossary-overrides.json names unknown SubFxOnEx slugs: {unused_overrides}"
            )
        alias_rows = 0
        for a in aliases:
            if a.get("effect_id") not in known:
                raise ValueError(
                    f"SubFxOnEx alias {a.get('label')!r} names unknown concept {a.get('effect_id')}"
                )
            self.cur.execute(
                "INSERT OR IGNORE INTO subjective_effect_concept_aliases(label, normalized_label, effect_id) VALUES (?, ?, ?)",
                (a["label"], a.get("normalized_label") or a["label"].lower(), a["effect_id"]),
            )
            alias_rows += self.cur.rowcount
        self.stats["subjective_effect_concepts"] = len(ordered)
        self.stats["subjective_effect_concept_aliases"] = alias_rows

    def ingest_psychonautwiki_snapshot(self, path: Path) -> None:
        """Ingest the PsychonautWiki GraphQL snapshot generated by
        ``Tools/SubstanceCollector/fetch-psychonautwiki.py``. Each record has
        the same shape as ``sourced-substances.json`` records but is read
        from a separate file so the snapshot is regeneratable and reviewable
        independently of the SubstanceCollector pipeline. Without it PW
        contributes zero rows and many substances lose their duration coverage.
        """
        if not path.exists():
            print(
                f"  (no psychonautwiki snapshot at {path}; run fetch-psychonautwiki.py)",
                file=sys.stderr,
            )
            return
        data = json.loads(path.read_text())
        if not isinstance(data, list):
            return
        for rec in sorted(data, key=lambda r: ((r.get("substance") or {}).get("name", "")).lower()):
            substance = rec.get("substance")
            if not isinstance(substance, dict):
                continue
            self._ingest_substance_record(substance, "psychonautwiki")

    def _shulgin_dosage_gate(self, sid: int, slug: str, route: str, r: dict, doses: dict) -> dict:
        """The ladder a PIHKAL/TIHKAL route may ship, judged on the book's own
        DOSAGE clause (`dosageText`). A no-activity bound or "unknown" ships
        nothing and is reported: "greater than 60 mg" is the amount that did
        nothing, and the collector's parser reads its 60 like any other figure."""
        text = r.get("dosageText")
        if dose_gates.shulgin_dosage_verdict(text) != "bound":
            return doses
        self.stats["shulgin_no_activity_bound"] += 1
        name = self.cur.execute("SELECT canonical_name FROM substances WHERE id = ?", (sid,))
        row = name.fetchone()
        self.ingest_gate_hits.append(
            dose_gates.GateHit(
                rule="Shulgin no-activity bound · the DOSAGE line is not a dose",
                substance=row[0] if row else str(sid),
                source=slug,
                route=route,
                detail=f"DOSAGE: “{text}”",
            )
        )
        return {}

    @staticmethod
    @functools.cache
    def _dose_skip_map(source_slug: str) -> dict[str, set[str] | None]:
        """Load the per-substance dose-skip list for a source (see
        ``dose-source-exceptions.json``): the entries with no ``drop`` tag.
        Returns {normalized name: set of lowercased routes to skip, or None to
        skip every route}.

        Cached: `_ingest_substance_record` consults it once per record, and the
        file is a build-time constant."""
        return Build._exception_map(source_slug, None)

    @staticmethod
    @functools.cache
    def _duration_drop_map(source_slug: str) -> dict[str, set[str] | None]:
        """Entries marked ``"drop": "durations"`` — the ladder is fine, the
        timeline is not.

        Almost always a profile copied from the wrong route: TripSit gives oral
        sufentanil a 5–10 min total, which is the **IV** curve, on a drug whose
        oral absorption alone takes 30–90 min. Nothing backfills these (TripSit
        is the only source for the route), so the route keeps its doses and
        renders without a curve rather than with a fictional one."""
        return Build._exception_map(source_slug, "durations")

    @staticmethod
    @functools.cache
    def _route_drop_map(source_slug: str) -> dict[str, set[str] | None]:
        """Entries marked ``"drop": "route"`` — the route itself should not be
        offered, not merely its ladder.

        A dose exception alone leaves the route present with a timeline and no
        numbers, which reads as "we have no dose for this" rather than "this
        route does not do anything". Oral naloxone is the case: ~2%
        bioavailable, used orally *because* it is systemically
        inactive, and PsychonautWiki still gives it a 5–15 min onset and a 1–2 h
        total. Dropping the ladder and keeping that timeline would still promise
        an opioid reversal that will not happen."""
        return Build._exception_map(source_slug, "route")

    def _exception_for(
        self, mapping: ExceptionMap, record_name: str, sid: int
    ) -> ExceptionHit | bool:
        """Look an exception up by the source's own name for a substance, then by
        the canonical name it actually resolved to. False for no exception."""
        key = (record_name or "").strip().lower()
        if key in mapping:
            return mapping.get(key)
        row = self.cur.execute(
            "SELECT canonical_name FROM substances WHERE id=?", (sid,)
        ).fetchone()
        if row and (canon := row[0].strip().lower()) in mapping:
            return mapping.get(canon)
        return False

    @staticmethod
    @functools.cache
    def _exception_map(source_slug: str, kind: str | None) -> ExceptionMap:
        """One source's entries whose ``drop`` tag is `kind` (None: untagged,
        which drops the dose ladder)."""
        if not DOSE_SOURCE_EXCEPTIONS.exists():
            return ExceptionMap()
        entries = json.loads(DOSE_SOURCE_EXCEPTIONS.read_text()).get(source_slug) or []
        out = ExceptionMap()
        for e in entries:
            if e.get("drop") != kind:
                continue
            key = (e.get("name") or "").strip().lower()
            if not key:
                continue
            routes = e.get("routes")
            out[key] = {normalise_route(str(r)) for r in routes} if routes else None
        return out

    @staticmethod
    def unmatched_dose_exceptions() -> list[str]:
        """Entries of ``dose-source-exceptions.json`` no ingested record reached.

        An exception that matches nothing does nothing, which looks exactly like
        one that is working: the source renamed the substance, dropped the
        route, or the entry was keyed on a name the ingest never sees.
        """
        if not DOSE_SOURCE_EXCEPTIONS.exists():
            return []
        unmatched = []
        for slug, entries in json.loads(DOSE_SOURCE_EXCEPTIONS.read_text()).items():
            if not isinstance(entries, list):
                continue
            for entry in entries:
                key = (entry.get("name") or "").strip().lower()
                used = {
                    route
                    for name, route in Build._exception_map(slug, entry.get("drop")).used
                    if name == key
                }
                routes = {normalise_route(str(r)) for r in entry.get("routes") or []}
                idle = sorted(routes - used) if routes else ([] if used else ["every route"])
                if idle:
                    unmatched.append(
                        f"{slug}: {entry.get('name')} ({entry.get('drop') or 'doses'}; "
                        f"suppresses nothing on {', '.join(idle)})"
                    )
        return unmatched

    def ingest_drug_community(self, path: Path) -> None:
        if not path.exists():
            return
        data = json.loads(path.read_text())
        snapshot_sha, release_id = snapshot_binding(path)
        slug = "drug.community"
        dose_skip = self._dose_skip_map(slug)
        # A refreshed snapshot replaces this source's references and timings,
        # including withdrawals. Never leave old inferred phase lengths behind.
        for table in ("drug_community_timelines", "drug_community_dose_references", "durations"):
            self.cur.execute(f"DELETE FROM {table} WHERE source_id=?", (self.source_ids[slug],))
        # Profiles whose legacy intensity spectrum the source itself excluded
        # (unreviewed lineage); read by ingest_drug_community_experiential.
        self.dc_spectrum_excluded: set[str] = set()
        for s in sorted(
            data,
            key=lambda x: (
                remapped_record(split_compound_name(x.get("drug_name") or "")[0] or ""),
                (x.get("drug_name") or "").lower(),
            ),
        ):
            raw = s.get("drug_name") or ""
            name, paren_aliases = split_compound_name(raw)
            if not name:
                continue
            alt = s.get("alternative_names") or []
            aliases = list({a for a in (paren_aliases + alt) if a and a.lower() != name.lower()})
            sid = self.upsert_substance(name, aliases=aliases, source_slug=slug)
            if sid is None:
                continue
            # Record the canonical drug.community page slug (from the full
            # original drug_name) so the app can deep-link /drug/<slug> reliably.
            self.cur.execute(
                "UPDATE substances SET drug_community_slug=COALESCE(drug_community_slug, ?) WHERE id=?",
                (dc_slugify(raw), sid),
            )
            dose_reference = dose_reference_row(s, snapshot_sha)
            if dose_reference is not None:
                row = {
                    **dose_reference,
                    "substance_id": sid,
                    "source_id": self.source_ids[slug],
                    "release_id": release_id,
                }
                columns = ", ".join(row)
                placeholders = ", ".join("?" for _ in row)
                self.cur.execute(
                    f"INSERT INTO drug_community_dose_references ({columns}) VALUES ({placeholders})",
                    tuple(row.values()),
                )
                self.stats["dc_dose_references"] += 1
            spectrum_policy = s.get("legacy_intensity_spectrum_policy")
            if isinstance(spectrum_policy, dict) and spectrum_policy.get("status") == "excluded":
                self.dc_spectrum_excluded.add(dc_slugify(raw))
            if s.get("psychoactive_class"):
                self.add_category(sid, slug, s["psychoactive_class"])
            elif s.get("categories"):
                cats = s["categories"]
                if cats:
                    self.add_category(sid, slug, cats[0] if isinstance(cats, list) else str(cats))
            if s.get("chemical_class"):
                # drug.community sometimes stores a paragraph of chemistry here
                # rather than a class label; keep only concise labels as a chip.
                cc = str(s["chemical_class"]).strip()
                if cc and len(cc) <= 48 and ";" not in cc and "(" not in cc:
                    self.add_tag(sid, slug, f"class:{cc}")
            skip_routes = dose_skip.get(name.strip().lower(), False)
            drop_routes = self._route_drop_map(slug).get(name.strip().lower(), False)
            dosages = (s.get("dosages") or {}).get("routes_of_administration") or []
            for r in dosages:
                # Normalize the raw dc route ("IV", "insufflated", …) to Piru's
                # canonical route the same way add_dose does, so the exception
                # list can be written in canonical terms (intravenous, …).
                route_key = normalise_route(r.get("route") or "")
                dr = r.get("dose_ranges") or {}
                # Correction override: drop dc's dose ladder for excepted
                # substances/routes so the next-priority source backfills.
                has_numbers = any(re.search(r"\d", str(v)) for v in dr.values() if v)
                if any(
                    [
                        bool(skip_routes) and skip_routes.covers(route_key, effective=has_numbers),
                        bool(drop_routes) and drop_routes.covers(route_key, effective=has_numbers),
                    ]
                ):
                    self.stats["dc_dose_skipped"] += 1
                    continue
                row_unit = r.get("units") or "mg"
                route_raw = r.get("route", "")
                tiers = {
                    tier: self._read_dc_tier(sid, route_raw, tier, dr.get(tier), row_unit)
                    for tier in ("threshold", "light", "common", "strong", "heavy")
                }
                threshold, light, common, strong, heavy = tiers.values()
                # A ladder left with only its ends because the middle could not
                # be read is not what the source said: it would class every
                # logged dose against a threshold and a heavy mark alone.
                if light is common is strong is None and any(
                    re.search(r"\d", str(dr.get(t) or "")) for t in ("light", "common", "strong")
                ):
                    self.note_upstream_drop(
                        slug, sid, route_raw, "ladder", dr, "degenerate_after_unreadable_tiers"
                    )
                    continue
                self.add_dose(
                    sid,
                    slug,
                    r.get("route", ""),
                    row_unit,
                    threshold=threshold,
                    light=light,
                    common=common,
                    strong=strong,
                    heavy=heavy,
                    notes=r.get("notes"),
                )
            duration_exceptions = self._exception_for(self._duration_drop_map(slug), name, sid)
            for timeline in reference_timelines(s, snapshot_sha):
                route_key = normalise_route(timeline["route"] or "")
                source_exception = bool(drop_routes and drop_routes.applies(route_key)) or bool(
                    duration_exceptions and duration_exceptions.applies(route_key)
                )
                row = {
                    **timeline,
                    "substance_id": sid,
                    "source_id": self.source_ids[slug],
                    "release_id": release_id,
                    "modeling_exclusion": "source_exception"
                    if source_exception
                    else "reference_only",
                }
                columns = ", ".join(row)
                placeholders = ", ".join("?" for _ in row)
                self.cur.execute(
                    f"INSERT INTO drug_community_timelines ({columns}) VALUES ({placeholders})",
                    tuple(row.values()),
                )
                self.stats["dc_reference_timelines"] += 1
                self.stats["dc_source_exception_timelines"] += int(source_exception)
                self.stats[f"dc_{timeline['kind']}"] += 1
            # A complete legacy curve also feeds `durations`, ranked beneath every
            # source that states an interval (see SOURCE_FIELD_PRIORITY), so a
            # substance only substance.wiki describes still draws an effect curve.
            # Partial curves, studies and the 0.3.0 duration charts stay reference
            # material only.
            for dc in s.get("duration_curves") or []:
                curve = dc.get("duration_curve")
                if not isinstance(curve, dict):
                    continue
                route = (dc.get("method") or "oral").lower()
                route_key = normalise_route(route)
                profile = self._dc_duration_profile(curve)
                if any(
                    [
                        bool(drop_routes)
                        and drop_routes.covers(route_key, effective=bool(profile)),
                        bool(duration_exceptions)
                        and duration_exceptions.covers(route_key, effective=bool(profile)),
                    ]
                ):
                    self.stats["duration_skipped"] += 1
                    continue
                if profile:
                    self.add_duration_profile(sid, slug, route, profile)
                    self.stats["dc_durations_derived"] += 1
                else:
                    self.stats["duration_skipped"] += 1
                    self.note_upstream_drop(slug, sid, route, "timeline", curve, "curve_unreadable")
            for se in s.get("subjective_effects") or []:
                if isinstance(se, str):
                    self.add_subjective_effect(sid, slug, se)

    def ingest_drug_community_experiential(self, spectra_path: Path, effects_path: Path) -> None:
        """Ingest dc intensity spectra + reported effects → spectrum_levels /
        reported_effects, keyed on the already-stamped ``drug_community_slug``.

        Must run AFTER :meth:`ingest_drug_community` (which stamps the slug).
        Takes only dc's structured signals (frequency, dose-emergence, domain,
        quotes); the prose transform lives in ``drug_community_effects.py``.
        """
        slug = "drug.community"
        src = self.source_ids[slug]

        def _sid_for(dc_slug: str) -> int | None:
            row = self.cur.execute(
                "SELECT id FROM substances WHERE drug_community_slug = ?", (dc_slug,)
            ).fetchone()
            return row[0] if row else None

        # Effects records are keyed by slug → dict; spectra is a flat list.
        effects_by_slug: dict[str, dict] = {}
        if effects_path.exists():
            payload = json.loads(effects_path.read_text())
            effects_by_slug = payload.get("drugEffects") or {}

        spectra = json.loads(spectra_path.read_text()) if spectra_path.exists() else []
        excluded = getattr(self, "dc_spectrum_excluded", set())
        for rec in spectra:
            dc_slug = rec.get("drug_slug")
            spectrum = rec.get("spectrum_data") or {}
            if not dc_slug or not spectrum:
                continue
            if dc_slug in excluded:
                self.stats["dc_spectrum_excluded_by_source"] += 1
                continue
            sid = _sid_for(dc_slug)
            if sid is None:
                continue
            for lvl in dc_spectrum_levels(spectrum):
                self.cur.execute(
                    "INSERT OR IGNORE INTO spectrum_levels(substance_id, source_id, "
                    "band_index, band_name, description, top_effects_json, warnings_json) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?)",
                    (
                        sid,
                        src,
                        lvl["band_index"],
                        lvl["band_name"],
                        lvl["description"] or None,
                        json.dumps(lvl["top_effects"], ensure_ascii=False),
                        json.dumps(lvl["warnings"], ensure_ascii=False)
                        if lvl["warnings"]
                        else None,
                    ),
                )
                self.stats["spectrum_levels"] += 1
            for eff in dc_reported_effects(effects_by_slug.get(dc_slug), spectrum):
                self.cur.execute(
                    "INSERT OR IGNORE INTO reported_effects(substance_id, source_id, name, "
                    "domain, report_count, emerges_band, vocab_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
                    (
                        sid,
                        src,
                        eff["name"],
                        eff["domain"],
                        eff["report_count"],
                        eff["emerges_band"],
                        dc_alias_for(eff["name"]),
                    ),
                )
                self.stats["reported_effects"] += 1

    # Minutes per unit of a substance.wiki timeline. A curve whose unit is not
    # here is not projected.
    _DC_TIME_UNITS = {
        "h": 60.0,
        "hour": 60.0,
        "hours": 60.0,
        "m": 1.0,
        "min": 1.0,
        "mins": 1.0,
        "minute": 1.0,
        "minutes": 1.0,
        "s": 1.0 / 60.0,
        "sec": 1.0 / 60.0,
        "secs": 1.0 / 60.0,
        "second": 1.0 / 60.0,
        "seconds": 1.0 / 60.0,
        "d": 1440.0,
        "day": 1440.0,
        "days": 1440.0,
    }

    @classmethod
    def _dc_duration_profile(cls, curve: dict) -> dict:
        """Per-phase durations (minutes) from a substance.wiki legacy curve.

        substance.wiki legacy curves mix two conventions under `{start, end}`:
        1. Absolute clock windows counted from the dose (`peak` `[1, 3]`,
           `offset` `[3, 6]`, `total` `[4, 8]`). Come-up, peak, offset and
           afterglow are recovered by differencing consecutive boundaries;
           come-up subtracts `onset`'s midpoint (not its upper bound) so
           `DurationProfile.phaseBoundaries` lands on `peak.start` and
           `offset.end`.
        2. Per-phase length ranges stored in `{start, end}` (`peak` `[1.5, 3]`
           and `offset` `[2, 3]` for `2-MAPB`, `total` `[5, 8]`). Detected when
           `offset.end <= peak.end` or when `offset.end` falls well short of
           `total` while the sum of phase midpoints matches `total` closer than
           the absolute-timestamp interpretation; emitted directly as `[min, max]`
           phase lengths without inventing a come-up.

        Empty when the unit is unknown or no phase is complete.
        """
        unit = (curve.get("units") or "").lower()
        to_minutes = cls._DC_TIME_UNITS.get(unit)
        if to_minutes is None:
            return {}
        onset_b = cls._dc_phase_bounds(curve.get("onset"))
        peak_b = cls._dc_phase_bounds(curve.get("peak"))
        offset_b = cls._dc_phase_bounds(curve.get("offset"))
        after_b = cls._dc_phase_bounds(curve.get("after_effects"))

        td = curve.get("total_duration")
        total_min = total_max = None
        if isinstance(td, dict) and td.get("min") is not None and td.get("max") is not None:
            try:
                total_min = float(td["min"]) * to_minutes
                total_max = float(td["max"]) * to_minutes
            except TypeError, ValueError:
                total_min = total_max = None

        is_length_encoded = False
        if onset_b and peak_b and offset_b and total_min is not None and total_max is not None:
            onset_mid = (onset_b[0] + onset_b[1]) / 2.0
            abs_comeup = max(0.0, (peak_b[0] - onset_b[1]) * to_minutes)
            abs_peak = max(0.0, (peak_b[1] - peak_b[0]) * to_minutes)
            abs_offset = (offset_b[1] - peak_b[1]) * to_minutes
            if abs_offset <= 0:
                abs_offset = (offset_b[1] - offset_b[0]) * to_minutes
            abs_end = onset_mid * to_minutes + abs_comeup + abs_peak + max(0.0, abs_offset)
            len_end = (
                onset_mid + (peak_b[0] + peak_b[1]) / 2.0 + (offset_b[0] + offset_b[1]) / 2.0
            ) * to_minutes
            total_mid = (total_min + total_max) / 2.0
            if (
                (
                    offset_b[1] <= peak_b[1]
                    or offset_b[1] * to_minutes < total_min
                    or total_mid > 1.15 * abs_end
                )
                and abs(len_end - total_mid) < abs(abs_end - total_mid)
                and offset_b[1] * to_minutes <= total_mid
            ):
                is_length_encoded = True

        profile: dict = {}
        if onset_b:
            profile["onset"] = {"min": onset_b[0] * to_minutes, "max": onset_b[1] * to_minutes}
        if is_length_encoded:
            if peak_b:
                profile["peak"] = {"min": peak_b[0] * to_minutes, "max": peak_b[1] * to_minutes}
            if offset_b:
                profile["offset"] = {
                    "min": offset_b[0] * to_minutes,
                    "max": offset_b[1] * to_minutes,
                }
            if after_b:
                profile["afterglow"] = {
                    "min": after_b[0] * to_minutes,
                    "max": after_b[1] * to_minutes,
                }
        else:
            if onset_b and peak_b:
                comeup = max(0.0, (peak_b[0] - onset_b[1]) * to_minutes)
                if comeup > 0:
                    profile["comeup"] = {"min": comeup, "max": comeup}
            if peak_b:
                peak_len = max(0.0, (peak_b[1] - peak_b[0]) * to_minutes)
                profile["peak"] = {"min": peak_len, "max": peak_len}
            if peak_b and offset_b:
                # Offset normally runs from the peak's end to the offset's end. When
                # the source gives offset the same or an earlier window as peak, the
                # offset window's own length still draws a comedown.
                offset_len = (offset_b[1] - peak_b[1]) * to_minutes
                if offset_len <= 0:
                    offset_len = (offset_b[1] - offset_b[0]) * to_minutes
                if offset_len > 0:
                    profile["offset"] = {"min": offset_len, "max": offset_len}
            if offset_b and after_b:
                afterglow = max(0.0, (after_b[1] - offset_b[1]) * to_minutes)
                if afterglow > 0:
                    profile["afterglow"] = {"min": afterglow, "max": afterglow}
        if total_min is not None and total_max is not None:
            profile["total"] = {"min": total_min, "max": total_max}
        return profile

    @staticmethod
    def _dc_phase_bounds(phase) -> tuple[float, float] | None:
        """Absolute (start, end) of a substance.wiki phase dict, in source units;
        None when the phase is absent or either side is missing."""
        if not isinstance(phase, dict):
            return None
        start, end = phase.get("start"), phase.get("end")
        if start is None or end is None:
            return None
        try:
            return (float(start), float(end))
        except TypeError, ValueError:
            return None

    # Unit-to-mg conversion factors. Anything not here keeps its row unit.
    _DC_UNIT_FACTORS = {
        "g": 1000.0,
        "mg": 1.0,
        "µg": 0.001,
        "ug": 0.001,
        "mcg": 0.001,
        "ng": 1e-6,
        "ml": 1.0,
        "l": 1000.0,
    }

    # Inline unit between a number and a range dash ("5 mg - 15 mg").
    # Stripped before the range regex so the trailing unit is the only one
    # left; without this such drug.community ranges parse as None.
    _DC_INLINE_UNIT_RE = re.compile(
        r"(\d)\s*(?:mg|µg|ug|mcg|ng|g|ml|l)\s*(?=[-–])",
        re.IGNORECASE,
    )

    @classmethod
    def _dc_clean(cls, s: str) -> str:
        # drug.community uses three thousand separators: comma ("1,000 mg"),
        # non-breaking space ("1 200 µg"), and regular space
        # ("1 000 µg"). Without normalizing, `\d+` matches "1" and
        # silently truncates the value to 1.0.
        cleaned = str(s).replace(",", "").replace(" ", " ")
        # Collapse whitespace BETWEEN digits ("1 000" → "1000") but
        # preserve number-unit spacing ("5 mg").
        cleaned = re.sub(r"(?<=\d)\s+(?=\d)", "", cleaned)
        return cls._DC_INLINE_UNIT_RE.sub(r"\1", cleaned)

    # Match the FIRST unit token following a digit, tolerating operators
    # (+, >, <, ≥, ≤, ~, =, -) and whitespace between the number and unit.
    # A bare `\d\s*unit` pattern misses "200+ µg", ">800 µg" etc., and those
    # rows inherit the row-level unit ("mg"), storing e.g. Fentanyl oral heavy
    # as 200 mg (lethal) instead of 200 µg. Using the first match (not last) matters
    # because drug.community frequently annotates the primary value with a
    # parenthetical equivalent — "0.01 mg (10 µg)" — and the primary unit
    # is always the first one.
    _DC_UNIT_TOKEN_RE = re.compile(
        r"\d[+\->≥<≤~=\s]*(g|mg|µg|ug|mcg|ng|ml|l)(?![a-z])",
        re.IGNORECASE,
    )

    @classmethod
    def _dc_unit_factor(cls, cleaned: str, row_unit: str) -> float:
        """If the value string contains an explicit unit that differs from the
        row's declared unit, return the conversion factor so the value can be
        rescaled into `row_unit`. Otherwise 1.0.

        drug.community frequently switches units inside a single dose row
        (e.g. row unit "mg" but heavy="200+ µg"). Without this conversion,
        Fentanyl oral heavy would store as 200 mg — a lethal value hundreds
        of times the actual 200 µg threshold.
        """
        m = cls._DC_UNIT_TOKEN_RE.search(cleaned)
        if not m:
            return 1.0
        inline = m.group(1).lower()
        if inline == row_unit.lower():
            return 1.0
        f_in = cls._DC_UNIT_FACTORS.get(inline)
        f_row = cls._DC_UNIT_FACTORS.get(row_unit.lower())
        if f_in is None or f_row is None or f_row == 0:
            return 1.0
        return f_in / f_row

    #: A tier holding one figure and nothing else: "1 mg", "~5 µg". Text after
    #: the unit (a percent, "/kg/day", "or 180") means the figure is not a dose
    #: in the row's unit, so it is not read as one.
    _DC_LONE_VALUE_RE = re.compile(
        r"^\s*~?\s*(\d+(?:\.\d+)?)\s*(?:g|mg|µg|ug|mcg|ng|ml)?\.?\s*$", re.IGNORECASE
    )
    _DC_NUMBER_RE = re.compile(r"\d+(?:\.\d+)?")
    _DC_PARENTHETICAL_RE = re.compile(r"\([^)]*\)")
    #: A tier that reports the absence of an effect. "No activity observed up
    #: to 220 mg" carries a number, and reading it as a threshold turns the
    #: amount that did nothing into the amount where effects begin.
    _DC_NOT_A_DOSE_RE = re.compile(
        r"\bno (?:activity|effects?)\b|\bsub[-‑ ]?threshold\b|\bnot established\b",
        re.IGNORECASE,
    )

    def _read_dc_tier(self, sid: int, route: str, tier: str, raw, row_unit: str):
        """One drug.community tier string, read the way its tier is stored, with
        anything the read could not use written to the upstream-drop report.

        A range tier given one figure ("1 mg") is stored as that figure on both
        ends: the source said one number, and dropping it left ladders of a
        threshold and a heavy mark alone. A string with letters from another
        script is refused whole — "15ፀ mg" was some range, never 15."""
        if raw is None or not str(raw).strip():
            return None
        text = str(raw)
        if not re.search(r"\d", text):
            return None  # "—", "N/A": nothing stated
        slug = "drug.community"
        if dose_gates.foreign_characters(text, name_column=False, foreign_row=False):
            self.note_upstream_drop(slug, sid, route, tier, text, "foreign_characters")
            return None
        if self._DC_NOT_A_DOSE_RE.search(text):
            self.note_upstream_drop(slug, sid, route, tier, text, "no_activity_reported")
            return None
        cleaned = self._dc_clean(text)
        outside = self._DC_PARENTHETICAL_RE.sub(" ", cleaned)
        numbers = self._DC_NUMBER_RE.findall(outside)
        if tier in ("threshold", "heavy"):
            value = self._parse_dc_scalar(text, row_unit)
            if value is not None and len(numbers) > 1:
                reason = (
                    "range_in_single_value_tier"
                    if self._parse_dc_range(text, row_unit)
                    else "extra_numbers_ignored"
                )
                self.note_upstream_drop(slug, sid, route, tier, text, reason)
            return value
        span = self._parse_dc_range(text, row_unit)
        if span is not None:
            if len(numbers) > 2:
                self.note_upstream_drop(slug, sid, route, tier, text, "extra_numbers_ignored")
            return span
        lone = self._DC_LONE_VALUE_RE.match(outside)
        if lone:
            value = float(lone.group(1)) * self._dc_unit_factor(cleaned, row_unit)
            return {"lower": value, "upper": value}
        self.note_upstream_drop(slug, sid, route, tier, text, "unparsed")
        return None

    @classmethod
    def _parse_dc_scalar(cls, s: str | None, row_unit: str = "mg") -> float | None:
        if not s:
            return None
        cleaned = cls._dc_clean(s)
        m = re.search(r"(\d+(?:\.\d+)?)", cleaned)
        if not m:
            return None
        return float(m.group(1)) * cls._dc_unit_factor(cleaned, row_unit)

    @classmethod
    def _parse_dc_range(cls, s: str | None, row_unit: str = "mg") -> dict | None:
        if not s:
            return None
        cleaned = cls._dc_clean(s)
        m = re.search(r"(\d+(?:\.\d+)?)\s*[-–]\s*(\d+(?:\.\d+)?)", cleaned)
        if not m:
            return None
        factor = cls._dc_unit_factor(cleaned, row_unit)
        return {"lower": float(m.group(1)) * factor, "upper": float(m.group(2)) * factor}

    def promote_via_tags(self) -> dict[str, int]:
        """For each substance whose resolved category would be 'Other' (either
        because no source supplied a category, or every supplied category
        already normalised to 'Other'), check tags for a class-specific
        signal and insert a piru-curated category row that wins resolution.

        Returns counts of promotions per derived category.
        """
        # (priority-ordered tag predicates → canonical category)
        tag_rules: list[tuple[set[str], str]] = [
            ({"peptide", "peptide-mimetic"}, "Peptide"),
            # GABAergic must come before Anticonvulsant — gabapentin/pregabalin
            # carry both `gabapentinoid` AND `anticonvulsant` tags, but their
            # primary class is gabapentinoid (α2δ ligand). Without this
            # ordering they regress out of GABAergic into Anticonvulsant.
            ({"gabapentinoid", "alpha2-delta-ligand", "GABAergic"}, "GABAergic"),
            (
                {"anticonvulsant", "antiepileptic", "mood-stabilizer", "mood-stabiliser"},
                "Anticonvulsant",
            ),
            ({"antipsychotic", "atypical-antipsychotic", "typical-antipsychotic"}, "Antipsychotic"),
            (
                # NB: `NDRI` deliberately excluded — bupropion is an NDRI but so
                # are many stimulants (pyrovalerones like MD-PiHP). The NDRI tag
                # alone is not antidepressant-specific and would drag stimulants
                # into Antidepressant. Require an antidepressant-class tag instead.
                {"antidepressant", "SSRI", "SNRI", "TCA", "MAOI", "SARI", "NaSSA"},
                "Antidepressant",
            ),
            ({"antihistamine", "H1-antagonist", "H2-antagonist", "deliriant"}, "Antihistamine"),
            (
                {
                    "cannabinoid",
                    "phytocannabinoid",
                    "synthetic-cannabinoid",
                    "semi-synthetic-cannabinoid",
                    "CB1-agonist",
                    "CB1-partial-agonist",
                },
                "Cannabinoid",
            ),
            (
                {
                    "opioid",
                    "mu-opioid-agonist",
                    "designer-opioid",
                    "nitazene",
                    "fentanyl-class-potency",
                },
                "Opioid",
            ),
            ({"dissociative", "NMDA-antagonist"}, "Dissociative"),
            ({"benzodiazepine"}, "Benzodiazepine"),
            ({"eugeroic", "wakefulness-promoting"}, "Eugeroic"),
            ({"AMPAkine", "ampakine", "AMPA-PAM"}, "AMPAkine"),
            ({"nootropic", "racetam", "nootropic-peptide"}, "Nootropic"),
            (
                {
                    "beta-blocker",
                    "antihypertensive",
                    "alpha2-agonist",
                    "alpha1-blocker",
                    "calcium-channel-blocker",
                },
                "Cardiovascular",
            ),
            (
                {"supplement", "vitamin", "mineral", "adaptogen", "amino-acid", "herbal"},
                "Supplement",
            ),
            ({"antiemetic"}, "Gastrointestinal"),
            ({"stimulant", "psychostimulant", "amphetamine", "cathinone-derivative"}, "Stimulant"),
            # Both `5HT2A-agonist` and `5-HT2A-agonist` (with hyphen) appear
            # depending on source — accept both. `tryptamine-not-phenethylamine`
            # is the peer-review-primary tag for classical tryptamine psychedelics.
            (
                {
                    "psychedelic",
                    "5HT2A-agonist",
                    "5-HT2A-agonist",
                    "phenethylamine-psychedelic",
                    "tryptamine-not-phenethylamine",
                    "psilocybe-mushroom",
                    "DMT-containing",
                    "PIHKAL",
                    "TIHKAL",
                },
                "Psychedelic",
            ),
            ({"empathogen", "entactogen"}, "Empathogen"),
            # Orexin antagonists (DORAs) before the sedative-hypnotic catch-all —
            # they carry BOTH the `orexin-antagonist` and `sedative-hypnotic` tags,
            # but their class is the orexin receptor, not GABAergic depression.
            ({"orexin-antagonist", "DORA"}, "OrexinAntagonist"),
            (
                {
                    "muscle-relaxant",
                    "Z-drug",
                    "sedative-hypnotic",
                    "barbiturate",
                },
                "Depressant",
            ),
        ]

        # Substances whose effective resolved category is "Other" or absent.
        rows = self.cur.execute("""
            SELECT s.id
              FROM substances s
             WHERE NOT EXISTS (
                 SELECT 1 FROM categories c
                  WHERE c.substance_id = s.id AND c.category != 'Other'
             )
        """).fetchall()
        target_sids = [r[0] for r in rows]
        if not target_sids:
            return {}

        # Pull each substance's tag set (any source).
        tags_by_sid: dict[int, set[str]] = {sid: set() for sid in target_sids}
        for r in self.cur.execute(
            f"SELECT substance_id, tag FROM tags WHERE substance_id IN ({','.join('?' * len(target_sids))})",
            target_sids,
        ):
            tags_by_sid[r[0]].add(r[1])

        counts: dict[str, int] = {}
        for sid, tagset in tags_by_sid.items():
            for required_tags, canonical in tag_rules:
                if tagset & required_tags:
                    self.add_category(sid, "piru-curated", canonical)
                    counts[canonical] = counts.get(canonical, 0) + 1
                    break
        return counts

    # ---- external datasource ingesters (pyrls / medtap / benzos / nps) ----

    @staticmethod
    def _parse_regulatory(raw: str | None) -> str | None:
        """Normalise pyrls/medtap regulatory strings into a canonical token.
        pyrls: 'rx; Prescription only', 'otc; ...'; medtap: 'OTC' / 'Rx'."""
        if not raw:
            return None
        s = raw.lower()
        has_otc = "otc" in s or "over-the-counter" in s or "over the counter" in s
        has_rx = "rx" in s or "prescription" in s
        m = re.search(r"\bc([1-5])\b", s)
        if m:
            return f"controlled_schedule_{m.group(1)}"
        if has_otc and has_rx:
            return "rx_otc_dependent"
        if has_otc:
            return "otc"
        if has_rx:
            return "rx"
        return None

    @staticmethod
    def _as_text_list(value) -> list[str]:
        """pyrls indications are arrays; medtap are single strings. Normalise to
        a clean list, dropping placeholder text."""
        if value is None:
            return []
        items = value if isinstance(value, list) else [value]
        out: list[str] = []
        for it in items:
            t = (str(it) if it is not None else "").strip()
            if not t or t.lower() in ("enter section text here", "n/a", "none"):
                continue
            out.append(t)
        return out

    def reapply_curated_display_names(self, directory: Path) -> int:
        """Re-stamp curated `displayName` overrides onto the surviving rows after
        all dedup/fold passes. display_name is first set during curated ingest,
        but later merges (which pick a survivor and demote the other name to an
        alias) can land the survivor on the row that lacked the override — e.g.
        a FreeOD-introduced synonym absorbing the curated entry. Resolving each
        curated name through canonical-then-alias finds the survivor regardless
        of which name won, so the override is authoritative and applied last."""
        canon = {
            norm: sid
            for sid, norm in self.cur.execute("SELECT id, normalized_name FROM substances")
        }
        alias: dict[str, int] = {}
        for sid, anorm in self.cur.execute("SELECT substance_id, alias_normalized FROM aliases"):
            alias.setdefault(anorm, sid)
        n = 0
        for fp in sorted(directory.glob("*.json")):
            e = json.loads(fp.read_text())
            dn, nm = e.get("displayName"), e.get("name")
            if not dn or not nm or is_chemistry_noise(nm):
                continue
            sid = canon.get(normalise(nm)) or alias.get(normalise(nm))
            if sid is None:
                continue
            self.cur.execute("UPDATE substances SET display_name = ? WHERE id = ?", (dn, sid))
            n += 1
        return n

    def display_casing_from_sources(self) -> dict[str, int]:
        """Title a substance whose canonical name lost its acronyms to
        title-casing ("O-pce", from TripSit's lowercase key) with the casing a
        source writes ("O-PCE"), as display_name. canonical_name stays as it
        is: shipped journals logged it, and `_CANONICAL_CASE` pins it.

        Sources in order: `_DISPLAY_CASE`, PsychonautWiki, dose.wiki, TripSit's
        `pretty_name`, each spelling checked by `restores_acronym_casing`. A row
        with a display_name, a localized name or a regional spelling is left
        alone, since display_name would outrank those in the app."""
        spellings: dict[str, list[tuple[str, bool]]] = {}

        def offer(name: object, *, shouts: bool) -> None:
            if isinstance(name, str) and name.strip():
                spellings.setdefault(normalise(name), []).append((name.strip(), shouts))

        if PSYCHONAUTWIKI.exists():
            for rec in json.loads(PSYCHONAUTWIKI.read_text()):
                offer((rec.get("substance") or {}).get("name"), shouts=False)
        if DOSEWIKI.exists():
            for rec in json.loads(DOSEWIKI.read_text()).get("records", []):
                offer(rec.get("title"), shouts=False)
        if TRIPSIT_SNAPSHOT.exists():
            for rec in json.loads(TRIPSIT_SNAPSHOT.read_text()).values():
                if isinstance(rec, dict):
                    offer(rec.get("pretty_name"), shouts=True)

        named_elsewhere = {
            sid
            for (sid,) in self.cur.execute(
                "SELECT substance_id FROM localized_names UNION SELECT substance_id FROM regional_names"
            )
        }
        stats = {"titled": 0, "skipped_named": 0}
        rows = self.cur.execute(
            "SELECT id, canonical_name FROM substances WHERE display_name IS NULL"
        ).fetchall()
        for sid, canonical in rows:
            key = normalise(canonical)
            title = _DISPLAY_CASE.get(key)
            if title is None:
                title = next(
                    (
                        name
                        for name, shouts in spellings.get(key, [])
                        if restores_acronym_casing(canonical, name, shouts=shouts)
                    ),
                    None,
                )
            if title is None or title == canonical:
                continue
            if sid in named_elsewhere:
                stats["skipped_named"] += 1
                continue
            self.cur.execute("UPDATE substances SET display_name = ? WHERE id = ?", (title, sid))
            stats["titled"] += 1
        return stats

    def ingest_freeodwiki(self, path: Path) -> None:
        """FreeOD Wiki (CC BY-SA 4.0) Chinese harm-reduction data.

        Lowest priority, so its numeric facts (dose/duration) only FILL GAPS in
        English, while its zh text (description/mechanism/effects) is stored
        language-tagged so the app's locale-aware resolver floats it above
        higher-priority English sources when the app runs in Chinese. Optional
        machine-translated English fields (``*_en``) ride along as en rows that
        fill gaps for substances English sources don't cover.

        FreeOD pages are titled in Chinese; ``upsert_substance`` matches only by
        normalised canonical name, so we feed it a Latin name (from the page's
        extracted aliases) and keep the zh title as an alias — which also
        enriches Chinese search. Compounds with no Latin name keep their zh
        title as canonical (a new FreeOD-only substance).
        """
        if not path.exists():
            return
        data = json.loads(path.read_text())
        slug = "freeodwiki"
        created: list[str] = []
        # upsert_substance matches only by canonical name. FreeOD's English
        # names are frequently RC acronyms (DCK, O-DSMT, α-PVP) that exist in
        # the DB under a fuller canonical name with the acronym as an alias, so
        # resolve names against existing aliases too to avoid duplicate rows.
        # Canonical-name match first (strongest); alias match only for names
        # specific enough (≥4 chars) to avoid "K"/"E"/"X" false merges.
        # Alias- and display-name-keyed lookup. display_name is a presentation
        # override (e.g. "2-FA" for "2-Fluoroamphetamine") that is NOT in the
        # aliases table, so match it too or FreeOD duplicates those entries.
        existing_alias: dict[str, int] = {}
        for anorm, asid in self.cur.execute(
            "SELECT alias_normalized, substance_id FROM aliases"
        ).fetchall():
            existing_alias.setdefault(anorm, asid)
        for dname, dsid in self.cur.execute(
            "SELECT display_name, id FROM substances WHERE display_name IS NOT NULL"
        ).fetchall():
            existing_alias.setdefault(normalise(dname), dsid)

        def canonical_of(sid_: int) -> str | None:
            row = self.cur.execute(
                "SELECT canonical_name FROM substances WHERE id=?", (sid_,)
            ).fetchone()
            return row[0] if row else None

        def cas_of(sid_: int) -> str | None:
            row = self.cur.execute("SELECT cas FROM substances WHERE id=?", (sid_,)).fetchone()
            return (row[0] or "").strip() if row and row[0] else None

        def cas_compatible(sid_: int, rec_cas: str | None) -> bool:
            """Refuse an alias-only match when both sides carry valid differing CAS numbers."""
            if not rec_cas or not cas_check_digit_holds(rec_cas):
                return True
            existing_cas = cas_of(sid_)
            if not existing_cas or not cas_check_digit_holds(existing_cas):
                return True
            return existing_cas == rec_cas

        isomer_variants = {
            normalise(v["name"])
            for fam in collision_registry.fold_families()
            for v in fam.get("variants", [])
        }

        def resolve_existing(
            cands: list[str],
            *,
            rec_cas: str | None = None,
            check_cas: bool = True,
        ) -> str | None:
            for cand in cands:
                n = normalise(cand)
                sid_canon = self.substance_ids.get(n)
                sid_alias = existing_alias.get(n)
                if sid_canon and sid_alias and sid_alias != sid_canon:
                    if not check_cas or cas_compatible(sid_alias, rec_cas):
                        name = canonical_of(sid_alias)
                        if name and normalise(name) not in isomer_variants:
                            return name
                if sid_canon and (not check_cas or cas_compatible(sid_canon, rec_cas)):
                    return cand
            for cand in cands:
                if len(cand) >= 3 and any(ch.isalpha() for ch in cand):
                    if sid_ := existing_alias.get(normalise(cand)):
                        if check_cas and not cas_compatible(sid_, rec_cas):
                            self.stats["freeodwiki_cas_collision_blocked"] += 1
                            continue
                        if name := canonical_of(sid_):
                            return name
            return None

        zh_titles = localized_zh_titles()
        for rec in sorted(data, key=lambda r: r.get("page_slug") or ""):
            page_slug = (rec.get("page_slug") or "").strip()
            title = (rec.get("title") or "").strip()
            slug_key = page_slug or title
            if slug_key in FREEOD_SKIP_PAGES or title in FREEOD_SKIP_PAGES:
                continue
            names = rec.get("names") or []
            rec_cas = (rec.get("cas") or "").strip() or None
            canonical = _freeod_canonical_name(title, names)
            if not canonical:
                continue
            # Prefer an existing substance the page's names already resolve to.
            # Overrides key on stable page_slug first (frontmatter titles drift upstream).
            override = FREEOD_NAME_OVERRIDE.get(slug_key) or FREEOD_NAME_OVERRIDE.get(title)
            if override is None and not _LATIN_RE.search(slug_key):
                override = zh_titles.get(slug_key) or zh_titles.get(title)
            latin_cands = (
                ([override] if override else [])
                + [canonical]
                + [n for n in names if n and not _CJK_RE.search(n)]
            )
            if override:
                canonical = resolve_existing([override], check_cas=False) or override
            else:
                canonical = resolve_existing(latin_cands, rec_cas=rec_cas) or canonical
            former = FREEOD_FORMER_TITLES.get(slug_key) or FREEOD_FORMER_TITLES.get(title) or []
            aliases = list(
                dict.fromkeys(
                    n for n in ([page_slug, title] + names + former) if n and n != canonical
                )
            )
            before = self.stats["substances"]
            sid = self.upsert_substance(
                canonical,
                aliases=aliases,
                cas=rec_cas,
                formula=rec.get("formula") or None,
                iupac=rec.get("iupac") or None,
                source_slug=slug,
            )
            if sid is None:
                continue
            if self.stats["substances"] > before:
                created.append(f"{canonical}  ←  {slug_key}")

            if page_slug:
                self.cur.execute(
                    "UPDATE substances SET freeodwiki_slug=COALESCE(freeodwiki_slug, ?) WHERE id=?",
                    (page_slug, sid),
                )

            for raw_cat in rec.get("categories") or []:
                for cat in re.split(r"\s{2,}", raw_cat.strip()):
                    mapped = FREEOD_CATEGORY_MAP.get(cat.strip())
                    if mapped:
                        self.add_category(sid, slug, mapped)

            # Exceptions key on the RESOLVED canonical name — FreeOD pages are
            # titled in Chinese and their Latin name is chosen above, so keying
            # on the record would never match an English exception entry.
            ex_key = canonical.strip().lower()
            skip_routes = self._dose_skip_map(slug).get(ex_key, False)
            drop_routes = self._route_drop_map(slug).get(ex_key, False)
            drop_durations = self._duration_drop_map(slug).get(ex_key, False)

            def excepted(mapping: ExceptionHit | bool, route: str, effective: bool = True) -> bool:
                return bool(mapping) and mapping.covers(route, effective=effective)

            for route, d in (rec.get("doses") or {}).items():
                tiers = ("threshold", "light", "common", "strong", "heavy")
                full = any((d or {}).get(t) is not None for t in tiers)
                if any([excepted(drop_routes, route, full), excepted(skip_routes, route, full)]):
                    self.stats["dose_skipped"] += 1
                    continue
                unit = d.get("unit") or "mg"
                self.add_dose(
                    sid,
                    slug,
                    route,
                    unit,
                    threshold=d.get("threshold"),
                    light=_freeod_range(d.get("light")),
                    common=_freeod_range(d.get("common")),
                    strong=_freeod_range(d.get("strong")),
                    heavy=d.get("heavy"),
                )
            for route, phases in (rec.get("durations") or {}).items():
                full = bool(phases)
                if any([excepted(drop_routes, route, full), excepted(drop_durations, route, full)]):
                    self.stats["duration_skipped"] += 1
                    continue
                if phases:
                    self.add_duration_profile(sid, slug, route, phases)

            # zh originals (language-tagged); the resolver floats them above
            # English sources only when the app runs in Chinese.
            if rec.get("description"):
                self.add_description(sid, slug, rec["description"], language="zh-Hans")
            if rec.get("mechanism"):
                self.add_mechanism_summary(sid, slug, rec["mechanism"], language="zh-Hans")
            excluded = (
                FREEOD_EFFECT_EXCLUSIONS.get(slug_key) or FREEOD_EFFECT_EXCLUSIONS.get(title) or {}
            )
            for eff in rec.get("subjective_effects") or []:
                if eff not in excluded:
                    self.add_subjective_effect(sid, slug, eff, language="zh-Hans")

            # English text for the Overview. Authentic PsychonautWiki lead prose is
            # attributed to `psychonautwiki` (not machine-translated); the remainder
            # is machine-translated from FreeOD's zh and attributed to `freeodwiki`.
            # English subjective effects come from effect_vocab bridging the zh-Hans
            # rows rather than unmapped machine-translated freeodwiki-en strings.
            if rec.get("description_en"):
                self.add_description(
                    sid,
                    rec.get("description_en_source", slug),
                    rec["description_en"],
                    language="en",
                    machine_translated=bool(rec.get("description_en_mt", True)),
                )
            if rec.get("mechanism_en"):
                self.add_mechanism_summary(
                    sid,
                    slug,
                    rec["mechanism_en"],
                    language="en",
                    machine_translated=bool(rec.get("mechanism_en_mt", True)),
                )

        self.stats["freeodwiki_substances"] = len(data)
        self.stats["freeodwiki_created"] = len(created)
        if created:
            print(
                f"[freeodwiki] {len(data)} records: "
                f"{len(data) - len(created)} matched, {len(created)} new"
            )

    def _dosewiki_target_spellings(self) -> dict[str, str]:
        """Fold key -> the spelling Piru already uses most for that target.

        `bindings.target` is free text and many of Piru's targets are written
        more than one way, so a dose.wiki row inserted under its own spelling
        would add another. Folding onto the majority spelling keeps a per-target
        query reaching every row for that receptor.
        """
        counts: dict[str, Counter[str]] = defaultdict(Counter)
        for (target,) in self.cur.execute(
            "SELECT target FROM bindings WHERE target IS NOT NULL"
        ).fetchall():
            counts[fold_receptor_target(target)][display_receptor_target(target)] += 1
        return {key: spellings.most_common(1)[0][0] for key, spellings in counts.items()}

    def ingest_dosewiki(self, path: Path) -> None:
        """dose.wiki (CC0 1.0) — EN + ZH snapshots built by pipeline/fetch/dosewiki.py.

        Leads the community sources in `SOURCES` (directly beneath `piru-curated`
        and `peer-review-primary`), and `source_field_priority` places its EN and
        ZH overviews right after `piru-curated`.

        Every mapped article in `data/curated/dosewiki-ids.json` contributes
        chemistry (unless `skip_chemistry` is set), aliases, page slug, dose
        ladders, durations, half-lives, cited bindings, structured subjective
        effects (bridged through `effect_vocab`), and EN + ZH-Hans summaries.
        Legality merges post-dedup inside `open_pharma_v7.ingest_post_merge`
        alongside national pharmaceutical registries.
        """
        if not path.exists():
            return
        slug = "dosewiki"
        records = json.loads(path.read_text()).get("records") or []
        zh_by_slug: dict[str, dict] = {}
        if DOSEWIKI_ZH.exists():
            for zrec in json.loads(DOSEWIKI_ZH.read_text()).get("records") or []:
                if zrec.get("slug"):
                    zh_by_slug[zrec["slug"]] = zrec
        entries = load_dosewiki_ids()
        pinned = (
            {
                name: uid
                for name, uid in json.loads(SUBSTANCE_IDS.read_text()).items()
                if not name.startswith("_")
            }
            if SUBSTANCE_IDS.exists()
            else {}
        )
        spellings = self._dosewiki_target_spellings()
        alias_index = self._alias_index()
        skeleton_owners: dict[str, set[int]] = defaultdict(set)
        for owner_id, key in self.cur.execute(
            "SELECT id, inchikey FROM substances WHERE inchikey IS NOT NULL AND inchikey != ''"
        ).fetchall():
            skeleton_owners[key[:14]].add(owner_id)

        undecided = [rec["slug"] for rec in records if rec["slug"] not in entries]
        if undecided:
            raise SystemExit(
                "dose.wiki lists these articles and data/curated/dosewiki-ids.json "
                "does not say which substance they are about. Add each one with the "
                "Piru substance it names, or an explicit null with the reason:\n  "
                + "\n  ".join(sorted(undecided))
            )
        misfiled = [
            f"{dw}: {entry['name']} is pinned {pinned.get(entry['name'])!r}, "
            f"the join says {entry['substance_uid']!r}"
            for dw, entry in entries.items()
            if entry.get("substance_uid")
            and entry.get("name") in pinned
            and pinned[entry["name"]] != entry["substance_uid"]
        ]
        if misfiled:
            raise SystemExit(
                "data/curated/dosewiki-ids.json points at a substance whose identity "
                "moved. Re-check the structure before re-pinning:\n  " + "\n  ".join(misfiled)
            )

        unresolved: list[str] = []
        for rec in records:
            entry = entries[rec["slug"]]
            name = entry.get("name") if entry.get("substance_uid") else None
            if not name:
                self.stats["dosewiki_unmapped"] += 1
                continue
            key = normalise(name)
            sid = self.substance_ids.get(key) or alias_index.get(key)
            if sid is None:
                unresolved.append(f"{rec['slug']} -> {name}")
                continue
            self.stats["dosewiki_matched"] += 1
            self.cur.execute(
                "UPDATE substances SET dosewiki_slug=COALESCE(dosewiki_slug, ?) WHERE id=?",
                (rec["slug"], sid),
            )
            if entry.get("skip_chemistry"):
                self._dosewiki_aliases(sid, slug, rec)
            else:
                self._dosewiki_identity(sid, slug, rec, skeleton_owners)
            self._dosewiki_content(sid, slug, rec, zh_by_slug.get(rec["slug"]), spellings)

        if unresolved:
            print(
                f"⚠️  [dosewiki] {len(unresolved)} joined names resolve to no substance:\n     "
                + "\n     ".join(sorted(unresolved)),
                file=sys.stderr,
            )
        print(
            f"[dosewiki] {len(records)} articles: {self.stats['dosewiki_matched']} matched, "
            f"{self.stats['dosewiki_unmapped']} deliberately unmapped — "
            f"{self.stats['dosewiki_identifiers']} identifier fields filled, "
            f"{self.stats['dosewiki_doses']} doses, {self.stats['dosewiki_durations']} durations, "
            f"{self.stats['dosewiki_half_lives']} half-lives, "
            f"{self.stats['dosewiki_bindings']} bindings, "
            f"{self.stats['dosewiki_effects']} effects, "
            f"{self.stats['dosewiki_descriptions']} EN summaries, "
            f"{self.stats['dosewiki_descriptions_zh']} ZH summaries"
        )

    def _dosewiki_identity(
        self, sid: int, slug: str, rec: dict, skeleton_owners: dict[str, set[int]]
    ) -> None:
        """Chemistry and names, from any published article.

        The fill writes under an is-empty condition. Before it, a Piru row that
        contradicts itself — a key its own SMILES does not recompute to, a
        salt where the convention is the freebase, a CAS that fails its check
        digit — is corrected from dose.wiki's consistent record of the same
        skeleton (``dosewiki_identity_corrections``). Where both sides state a
        stereo layer and disagree, the disagreement is a question for a person,
        and it is counted and logged rather than settled by overwriting.
        """
        identification = rec.get("identification") or {}
        smiles = (identification.get("smiles") or "").strip()
        stated_key = (identification.get("inchi_key") or "").strip()
        inchikey = inchikey_from_smiles(smiles) if smiles else None
        if inchikey and stated_key and inchikey != stated_key:
            self.stats["dosewiki_inchikey_mismatch"] += 1
            self.note_reject(
                "dosewiki_inchikey_mismatch", stated_key, slug=rec["slug"], computed=inchikey
            )
            inchikey = None
        if inchikey and not (skeleton_owners.get(inchikey[:14], set()) - {sid}):
            # Kept for `apply_dosewiki_identity_corrections`, which runs after the
            # PubChem reconciliation passes: those write a SMILES without its
            # key (or a name-lookup's structure), so the contradiction they can
            # leave behind is only visible once they have run.
            self.dosewiki_claims[sid] = {
                "slug": rec["slug"],
                "smiles": smiles,
                "inchikey": stated_key,
                "cas": (identification.get("cas_number") or "").strip(),
            }
        if inchikey and skeleton_owners.get(inchikey[:14], set()) - {sid}:
            self.stats["dosewiki_structure_owned_elsewhere"] += 1
            self.note_reject("dosewiki_structure_owned_elsewhere", inchikey, slug=rec["slug"])
        else:
            cas = (identification.get("cas_number") or "").strip()
            if cas and not cas_check_digit_holds(cas):
                self.stats["dosewiki_bad_cas"] += 1
                self.note_reject("dosewiki_bad_cas", cas, slug=rec["slug"])
                cas = ""
            # "393.522 g/mol" — g/mol is the only unit dose.wiki writes.
            stated_weight = (identification.get("molecular_weight") or "").split()
            columns = {
                "smiles": smiles or None,
                "inchikey": inchikey,
                "cas": cas or None,
                "formula": (identification.get("molecular_formula") or "").strip() or None,
                "molecular_weight": to_float(stated_weight[0]) if stated_weight else None,
                "iupac_name": latin_iupac((identification.get("iupac_name") or "").strip() or None),
            }
            for column, value in columns.items():
                if value is None:
                    continue
                changed = self.cur.execute(
                    f"UPDATE substances SET {column} = ? "
                    f" WHERE id = ? AND ({column} IS NULL OR {column} = '')",
                    (value, sid),
                ).rowcount
                self.stats["dosewiki_identifiers"] += changed

        self._dosewiki_aliases(sid, slug, rec)

    def _dosewiki_aliases(self, sid: int, slug: str, rec: dict) -> None:
        """The names half of an article's identity, which a `skip_chemistry` join still takes: a
        preparation's vernacular names (Maeng Da, Thom) are about the preparation even when the
        structure beside them is its active molecule's."""
        for raw_alias in (rec.get("identification") or {}).get("alternative_names") or []:
            alias = dosewiki_clean(raw_alias)
            # An alias that is another substance's canonical name sends search to
            # the wrong compound. dose.wiki's alternative_names carry plant common
            # names and brands Piru files as rows of their own (Datura lists
            # "Angel's Trumpets", Quetiapine "Xeroquel"), and one outright error:
            # its memantine page lists DMAA, a different amine entirely.
            owner = self.substance_ids.get(normalise(alias))
            if owner is not None and owner != sid:
                self.stats["dosewiki_alias_names_another_substance"] += 1
                self.note_reject("dosewiki_alias_names_another_substance", alias, slug=rec["slug"])
                continue
            self._add_alias(sid, alias, slug)

    def apply_dosewiki_identity_corrections(self) -> int:
        """Correct every joined row that contradicts itself from dose.wiki's
        consistent record of the same skeleton (``dosewiki_identity_corrections``).

        Runs after ``apply_identifier_reconciliation``: the automated PubChem
        name lookup writes a SMILES without its key — 1P-LSD, ETH-LAD and LSA
        come out of it with a stereo SMILES under a flat key — and it is that
        lookup, resolving "4-AcO-MET" to the MiPT, that put a wrong molecule on
        a named row. A record that is consistent with itself and names the
        same skeleton is the better arbiter, and each write is listed in the
        build report. Where both sides state a stereo layer and disagree,
        nothing is written and the row is counted for a person.
        """
        written = 0
        for sid, claimed in sorted(self.dosewiki_claims.items()):
            row = self.cur.execute(
                "SELECT smiles, inchikey, cas FROM substances WHERE id = ?", (sid,)
            ).fetchone()
            if row is None:
                continue  # merged away by dedup
            stored = {"smiles": row[0], "inchikey": row[1], "cas": row[2]}
            for column, value, rule in dosewiki_identity_corrections(stored, claimed):
                if column == "formula":
                    self.cur.execute(
                        "UPDATE substances SET formula = NULL, molecular_weight = NULL WHERE id = ?",
                        (sid,),
                    )
                else:
                    self.cur.execute(
                        f"UPDATE substances SET {column} = ? WHERE id = ?", (value, sid)
                    )
                written += 1
                self.corrections.append(
                    {
                        "substance_id": sid,
                        "slug": claimed["slug"],
                        "column": column,
                        "was": stored.get(column),
                        "now": value or None,
                        "rule": rule,
                    }
                )
            claimed_key = inchikey_from_smiles(claimed["smiles"]) if claimed["smiles"] else None
            stored_key = stored["inchikey"] or ""
            if claimed_key and stored_key and stored_key[:14] == claimed_key[:14]:
                stereo = (stored_key[15:25], claimed_key[15:25])
                if (
                    stereo[0] != stereo[1]
                    and _STEREO_UNSPECIFIED not in stereo
                    and inchikey_from_smiles(stored["smiles"] or "") == stored_key
                ):
                    self.stats["dosewiki_stereo_conflict"] += 1
                    self.note_reject(
                        "dosewiki_stereo_conflict",
                        claimed_key,
                        slug=claimed["slug"],
                        stored=stored_key,
                    )
        self.stats["dosewiki_identity_corrected"] = written
        return written

    def _dosewiki_content(
        self,
        sid: int,
        slug: str,
        rec: dict,
        zh_rec: dict | None,
        spellings: dict[str, str],
    ) -> None:
        """Doses, durations, half-lives, cited bindings, structured subjective effects,
        and EN + ZH-Hans summaries from any mapped dose.wiki article."""
        name = self.cur.execute(
            "SELECT canonical_name FROM substances WHERE id=?", (sid,)
        ).fetchone()[0]
        exception_key = name.strip().lower()
        skip_doses = self._dose_skip_map(slug).get(exception_key, False)
        drop_routes = self._route_drop_map(slug).get(exception_key, False)
        drop_durations = self._duration_drop_map(slug).get(exception_key, False)

        def excepted(mapping: ExceptionHit | bool, route: str, effective: bool = True) -> bool:
            return bool(mapping) and mapping.covers(route, effective=effective)

        is_reviewed = rec.get("review_state") == "completed" or bool(rec.get("expert_reviewed"))
        for entry in (rec.get("dosage") or {}).get("routes") or []:
            route = entry.get("route") or ""
            full = any(
                isinstance(b, dict) and (b.get("min") is not None or b.get("max") is not None)
                for b in (entry.get("dose_ranges") or {}).values()
            )
            if any([excepted(drop_routes, route, full), excepted(skip_doses, route, full)]):
                self.stats["dose_skipped"] += 1
                continue
            bands = entry.get("dose_ranges") or {}
            # A ladder mixing units within one route is unintelligible: the
            # tiers are then in two magnitudes with nothing saying which.
            units = {
                (band or {}).get("unit") for band in bands.values() if (band or {}).get("unit")
            }
            canonical = {canonical_mass_unit(unit) for unit in units}
            if len(canonical) != 1:
                self.stats["dosewiki_mixed_units"] += 1
                continue
            tiers: dict[str, object] = {}
            for raw_tier, band in bands.items():
                tier = DOSEWIKI_TIERS.get(raw_tier)
                if not tier or not isinstance(band, dict):
                    continue
                low, high = to_float(band.get("min")), to_float(band.get("max"))
                if low is None and high is None:
                    continue
                if tier in ("threshold", "heavy"):
                    # Both are open-ended in Piru's schema: a single number.
                    tiers[tier] = low if low is not None else high
                else:
                    tiers[tier] = {"lower": low, "upper": high if high is not None else low}
            if not tiers:
                continue
            # Refuse degenerate upper-tier-only stubs (only strong/heavy with no
            # threshold, light, or common tier — e.g. single extreme case reports)
            # and internally inverted threshold > light_lower ladders.
            if not any(t in tiers for t in ("threshold", "light", "common")):
                self.stats["dosewiki_incomplete_ladder"] += 1
                continue
            thresh = tiers.get("threshold")
            light_tier = tiers.get("light")
            if (
                isinstance(thresh, (int, float))
                and isinstance(light_tier, dict)
                and isinstance(light_tier.get("lower"), (int, float))
                and thresh > light_tier["lower"]
            ):
                self.stats["dosewiki_inverted_ladder"] += 1
                continue
            # Unreviewed articles backfill missing routes without overriding
            # higher-coverage curated, PsychonautWiki, or drug.community ladders.
            norm_r = normalise_route(route)
            if not is_reviewed and norm_r:
                has_existing = self.cur.execute(
                    "SELECT 1 FROM dose_ranges d JOIN sources s ON s.id = d.source_id"
                    " WHERE d.substance_id = ? AND d.route = ?"
                    "   AND s.slug IN ('piru-curated', 'psychonautwiki', 'drug.community')"
                    " LIMIT 1",
                    (sid, norm_r),
                ).fetchone()
                if has_existing:
                    self.stats["dosewiki_unreviewed_route_backfill_skipped"] += 1
                    continue
            before = self.stats["dose_ranges"]
            self.add_dose(
                sid,
                slug,
                route,
                canonical.pop(),
                threshold=tiers.get("threshold"),
                light=tiers.get("light"),
                common=tiers.get("common"),
                strong=tiers.get("strong"),
                heavy=tiers.get("heavy"),
                # The ladder is what dose.wiki adds here. Its route `notes` are
                # an AI-drafted paragraph about the substance rather than a
                # qualifier on these numbers, and they carry the phrase the
                # voice rule bans, so they stay out.
                notes=None,
                # dose.wiki never states a salt basis. Its ladders come from
                # TripSit and PsychonautWiki, which usually leave it unstated
                # too, so claiming one here would invent the fact.
                salt_form=None,
            )
            self.stats["dosewiki_doses"] += self.stats["dose_ranges"] - before

        for entry in (rec.get("duration") or {}).get("routes") or []:
            route = entry.get("route") or ""
            full = bool(dosewiki_duration_profile(entry.get("stages")))
            if any([excepted(drop_routes, route, full), excepted(drop_durations, route, full)]):
                self.stats["duration_skipped"] += 1
                continue
            profile = dosewiki_duration_profile(entry.get("stages"))
            for raw_phase, value in (entry.get("stages") or {}).items():
                phase = DOSEWIKI_STAGES.get(raw_phase)
                if (
                    phase
                    and phase not in profile
                    and isinstance(value, dict)
                    and any(value.get(k) is not None for k in ("min", "max"))
                ):
                    self.note_upstream_drop(
                        slug, sid, route, phase, value, "stage_unit_unknown_or_half_open"
                    )
            if profile:
                before = self.stats["durations"]
                self.add_duration_profile(sid, slug, route, profile)
                self.stats["dosewiki_durations"] += self.stats["durations"] - before

        corrections = load_dosewiki_reference_corrections()
        references = {
            ref["id"]: {**ref, **corrections.get(ref["id"], {})}
            for ref in rec.get("references") or []
            if ref.get("id")
        }
        self._dosewiki_half_lives(sid, slug, rec, name, references)
        for row in (
            ((rec.get("pharmacology") or {}).get("binding_sites") or []) if is_reviewed else []
        ):
            target = dosewiki_clean(row.get("target"))
            affinity = dosewiki_affinity(row.get("affinity"))
            action = dosewiki_action(row.get("tag"), row.get("efficacy"))
            reference = dosewiki_row_reference(row, references)
            if not target or not affinity or not action or not reference:
                self.stats["dosewiki_bindings_skipped"] += 1
                continue
            column, value = affinity
            if not dosewiki_measure_fits_action(target, action, column):
                self.stats["dosewiki_binding_measure_mismatch"] += 1
                continue
            target_display = spellings.get(
                fold_receptor_target(target), display_receptor_target(target)
            )
            citation_id = self.cite(reference)
            existing_query = {
                "ki_nm": "SELECT 1 FROM bindings WHERE substance_id=? AND target_base=? AND citation_id=? AND ki_nm IS NOT NULL LIMIT 1",
                "ec50_nm": "SELECT 1 FROM bindings WHERE substance_id=? AND target_base=? AND citation_id=? AND ec50_nm IS NOT NULL LIMIT 1",
                "ic50_nm": "SELECT 1 FROM bindings WHERE substance_id=? AND target_base=? AND citation_id=? AND ic50_nm IS NOT NULL LIMIT 1",
            }.get(column)
            if (
                citation_id is not None
                and existing_query is not None
                and self.cur.execute(
                    existing_query,
                    (sid, normalize_target(target_display).base, citation_id),
                ).fetchone()
            ):
                self.stats["dosewiki_bindings_skipped"] += 1
                continue
            self.add_binding(
                sid,
                slug,
                {
                    "target": target_display,
                    "action": action,
                    column: value,
                    "reference": reference,
                    "confidence": "low",
                    "notes": dosewiki_clean(row.get("efficacy")) or None,
                },
            )
            self.stats["dosewiki_bindings"] += 1

        summary = enforce_voice(clean_wiki_prose(dosewiki_clean(rec.get("summary"))))
        if summary and not BANNED_PHRASE.search(summary):
            before = self.stats.get("descriptions", 0)
            self.add_description(sid, slug, summary, language="en")
            self.stats["dosewiki_descriptions"] += self.stats.get("descriptions", 0) - before
        elif summary:
            self.stats["dosewiki_summary_off_voice"] += 1

        if zh_rec:
            zh_summary = enforce_voice(clean_wiki_prose(dosewiki_clean(zh_rec.get("summary"))))
            if zh_summary and not BANNED_PHRASE.search(zh_summary):
                zh_mt = (zh_rec.get("translation") or {}).get("status") != "human_reviewed"
                before_zh = self.stats.get("descriptions", 0)
                self.add_description(
                    sid, slug, zh_summary, language="zh-Hans", machine_translated=zh_mt
                )
                self.stats["dosewiki_descriptions_zh"] += (
                    self.stats.get("descriptions", 0) - before_zh
                )
            for raw_alias in zh_rec.get("alternative_names_zh") or []:
                alias = dosewiki_clean(raw_alias)
                if not alias:
                    continue
                owner = self.substance_ids.get(normalise(alias))
                if owner is not None and owner != sid:
                    self.stats["dosewiki_alias_names_another_substance"] += 1
                    continue
                self._add_alias(sid, alias, slug)

        # Structured subjective effects bridged through effect_vocab so EN, zh-Hans,
        # and zh-Hant all render canonical labels with zero duplicate chips.
        seen_vids: set[str] = set()
        for domain, items in (rec.get("subjective_effects") or {}).items():
            if not isinstance(items, list):
                continue
            for raw_eff in items:
                eff_name = dosewiki_clean(raw_eff)
                if not eff_name:
                    continue
                if eff_name.lower() == "euphoria":
                    if domain == "cognitive":
                        eff_name = "Cognitive euphoria"
                    elif domain == "physical":
                        eff_name = "Physical euphoria"
                vid = vocab_id_for(eff_name)
                if not vid or vid in seen_vids:
                    continue
                seen_vids.add(vid)
                canonical_label = EFFECT_VOCAB[vid][0]
                before_eff = self.stats.get("subjective_effects", 0)
                self.add_subjective_effect(sid, slug, canonical_label, language="en")
                self.stats["dosewiki_effects"] += (
                    self.stats.get("subjective_effects", 0) - before_eff
                )

    def _dosewiki_half_lives(
        self,
        sid: int,
        slug: str,
        rec: dict,
        canonical_name: str,
        references: dict[str, dict],
    ) -> None:
        """One half-life per substance from the first route that states a parseable value.

        When the route's half-life text or route note cites a DOI/PMID in the article's
        reference list, stores the cited value (including geometric-mean range bounds).
        Uncited half-lives are kept gap-only on expert-reviewed articles without range
        bounds so Piru's citation-integrity ratchet never gains uncited numbers, and
        substances adjudicated as having no honest single half-life are skipped.
        """
        unresolvable = getattr(self, "_half_life_unresolvable", None)
        if unresolvable is None:
            adj_path = CURATED_DIR.parent / "drugbank-adjudications.json"
            if adj_path.exists():
                unresolvable = {
                    (entry.get("substance") or "").lower()
                    for entry in json.loads(adj_path.read_text()).get("half_life_unresolvable", [])
                }
            else:
                unresolvable = set()
            self._half_life_unresolvable = unresolvable
        if canonical_name.lower() in unresolvable:
            self.stats["dosewiki_half_life_skipped"] += 1
            return

        pharmacology = rec.get("pharmacology") or {}
        route_notes = pharmacology.get("route_half_life_notes") or {}
        stated: list[tuple[str, str, str]] = [
            (str(route), str(text), str(route_notes.get(route) or ""))
            for route, text in (pharmacology.get("route_half_life") or {}).items()
            if text
        ]
        stated += [
            (
                str(entry.get("route") or ""),
                str(entry.get("half_life") or ""),
                str(entry.get("half_life_notes") or ""),
            )
            for entry in (rec.get("duration") or {}).get("routes") or []
            if entry.get("half_life")
        ]

        already = self.cur.execute(
            "SELECT EXISTS(SELECT 1 FROM half_lives WHERE substance_id = ?) "
            "    OR EXISTS(SELECT 1 FROM pk_routes "
            "               WHERE substance_id = ? AND half_life_min IS NOT NULL)",
            (sid, sid),
        ).fetchone()[0]

        for route, text, note_raw in sorted(stated):
            parsed = dosewiki_half_life_range(text)
            if parsed is None:
                continue
            low_min, high_min = parsed
            citation = dosewiki_row_reference({"affinity": text, "notes": note_raw}, references)
            if citation is None and (already or not rec.get("expert_reviewed")):
                self.stats["dosewiki_half_life_skipped"] += 1
                continue
            before = self.stats["half_lives"]
            note = f"{normalise_route(route) or route}: {dosewiki_clean(text)}"
            if citation is not None and high_min is not None:
                self.add_half_life(
                    sid,
                    slug,
                    None,
                    citation=citation,
                    notes=note,
                    minutes_min=low_min,
                    minutes_max=high_min,
                )
            else:
                midpoint = (low_min + high_min) / 2 if high_min is not None else low_min
                self.add_half_life(sid, slug, midpoint, citation=citation, notes=note)
            if self.stats["half_lives"] > before:
                self.stats["dosewiki_half_lives"] += 1
            return

    def ingest_pyrls(self, path: Path) -> None:
        """Prescription-drug clinical reference. Adds NEW medical substances
        (trackable, dose-suppressed by policy) plus regulatory status,
        regulatory status, categories and tags. No recreational dose.

        Pyrls's own mechanism prose is evidence only; what ships in its place is
        Piru's wording, applied later by ``ingest_mechanism_lines``."""
        if not path.exists():
            return
        slug = "pyrls"
        for rec in json.loads(path.read_text()):
            name = rec.get("name")
            if not name:
                continue
            reg = self._parse_regulatory(rec.get("x_regulatory_status"))
            sid = self.upsert_substance(
                name, aliases=rec.get("aliases") or [], regulatory_status=reg, source_slug=slug
            )
            if sid is None:
                continue
            self._pyrls_sids[name] = sid
            cat = rec.get("category")
            if cat and cat != "Other":
                self.add_category(sid, slug, cat)
            for t in rec.get("tags") or []:
                self.add_tag(sid, slug, t)
            for ind in self._as_text_list(rec.get("x_indications")):
                self.add_indication(sid, slug, ind)

    # Protein-target / non-drug junk rows in medtap (e.g. "Mu-type opioid
    # receptor", "5-hydroxytryptamine receptor 2A", "30S ribosomal protein S12",
    # "Sodium channel protein type 5 subunit alpha", "Penicillin-binding
    # protein 2", "Squalene monooxygenase" — terbinafine's label filed under its
    # target). The keyword can sit anywhere in the name, not just the end, so
    # match on word boundaries rather than endswith; an enzyme *drug* carries an
    # INN (Asparaginase, Pancrelipase) and never a bare enzyme-class word.
    _MEDTAP_JUNK_RE = re.compile(
        r"\b(receptor|transporter|channel|subunit|ribosomal|topoisomerase|atpase|"
        r"binding protein|reductase|synthase|kinase|polymerase|integrase|protease|"
        r"transferase|methyltransferase|dehydrogenase|hydroxylase|carboxylase|"
        r"transaminase|aminotransferase|lyase|ligase|isomerase|"
        r"monooxygenase|oxygenase|oxidase|anhydrase|lipase)\b",
        re.IGNORECASE,
    )

    def ingest_medtap(self, path: Path) -> None:
        """FDA structured product labels. Like pyrls but lower priority and with
        a junk/combo filter. Category intentionally NOT ingested (mostly 'Other',
        with mislabels). Supplies regulatory status and mechanism."""
        if not path.exists():
            return
        medtap_lines = (
            json.loads(MECHANISM_LINES.read_text()).get("medtap_lines", {})
            if MECHANISM_LINES.exists()
            else {}
        )
        slug = "medtap"
        for rec in json.loads(path.read_text()):
            name = (rec.get("name") or "").strip()
            if not name or rec.get("x_is_combination"):
                continue
            if self._MEDTAP_JUNK_RE.search(name):
                continue
            reg = self._parse_regulatory(rec.get("x_regulatory_status"))
            sid = self.upsert_substance(
                name, aliases=rec.get("aliases") or [], regulatory_status=reg, source_slug=slug
            )
            if sid is None:
                continue
            line = medtap_lines.get(name)
            if line is not None:
                self.add_mechanism_summary(sid, "piru-curated", line)
            elif name not in MEDTAP_MECHANISM_DROPS:
                moa = rec.get("mechanismOfAction") or {}
                if moa.get("summary"):
                    self.add_mechanism_summary(sid, slug, moa["summary"], moa.get("description"))
            for ind in self._as_text_list(rec.get("x_indications")):
                self.add_indication(sid, slug, ind)

    def _alias_index(self) -> dict[str, int]:
        """name/alias → sid index over everything already in the DB. Canonical
        names win over aliases (seeded first, aliases folded in with setdefault).
        Used by the enrichment ingesters, which match existing substances by
        name OR alias and never mint a new row. Aliases that are short codes
        (``is_short_code``) are left out: each names several drugs."""
        index: dict[str, int] = dict(self.substance_ids)
        for row in self.cur.execute("SELECT substance_id, alias_normalized FROM aliases"):
            if not is_short_code(row[1]):
                index.setdefault(row[1], row[0])
        return index

    @staticmethod
    def _resolve_by_name_alias(
        name: str | None, index: dict[str, int], aliases: list[str] | None = None
    ) -> int | None:
        """Resolve a record to an existing sid by normalised name, then aliases."""
        candidates = [normalise(name or "")] + [normalise(a) for a in (aliases or [])]
        return next((index[c] for c in candidates if c and c in index), None)

    def ingest_benzo_equivalents(self) -> dict[str, int]:
        """Fill `diazepam_equivalents` from the tracked Ashton Manual Table 1
        and primary-literature supplemental entries (`benzo-equivalence-ashton.json`)."""
        path = CURATED_DIR.parent / "benzo-equivalence-ashton.json"
        stats = {"inserted": 0, "unmatched": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        slug = "peer-review-primary"
        ashton_url = payload.get("citation")
        range_picks = payload.get("rangePicks") or {}

        def _fmt_mg(val: float) -> str:
            return f"{int(val)}" if float(val).is_integer() else f"{val:g}"

        for name, bounds in (payload.get("equivalentToTenMgDiazepam") or {}).items():
            sid = index.get(normalise(name))
            if sid is None:
                stats["unmatched"] += 1
                continue
            low, high = float(bounds[0]), float(bounds[1])
            dose_mg = float(range_picks.get(name, high))
            if abs(low - high) < 1e-9:
                display = f"{_fmt_mg(low)} mg ≈ 10 mg diazepam"
            else:
                display = f"{_fmt_mg(low)}–{_fmt_mg(high)} mg ≈ 10 mg diazepam"
            self.add_diazepam_equivalent(
                sid,
                slug,
                dose_mg=dose_mg,
                equivalent_diazepam_mg=10.0,
                display_text=display,
                citation=ashton_url,
            )
            stats["inserted"] += 1

        for entry in payload.get("supplementalEquivalents") or []:
            name = entry.get("substance")
            sid = index.get(normalise(name or ""))
            if sid is None:
                stats["unmatched"] += 1
                continue
            self.add_diazepam_equivalent(
                sid,
                slug,
                dose_mg=to_float(entry.get("doseMg")),
                equivalent_diazepam_mg=to_float(entry.get("equivalentDiazepamMg")),
                display_text=entry.get("displayText"),
                citation=entry.get("citation"),
            )
            stats["inserted"] += 1

        return stats

    def ingest_curated_pk_routes(self) -> dict[str, int]:
        """Fill `pk_routes` from `data/curated/pk-routes.json` under
        `peer-review-primary`, where every entry carries a primary-literature
        PMID/DOI or FDA DailyMed SPL reference."""
        path = CURATED_DIR.parent / "pk-routes.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        for entry in payload.get("entries") or []:
            sid = index.get(normalise(entry.get("substance") or ""))
            if sid is None:
                stats["unmatched"] += 1
                continue
            if not entry.get("reference") or not entry.get("route"):
                stats["rejected"] += 1
                continue
            self.add_pk_route(sid, "peer-review-primary", entry)
            stats["inserted"] += 1
        return stats

    def ingest_nps(self, path: Path) -> None:
        """IDENTIFIER + PHYSICOCHEMICAL backfill. Matches nps records to EXISTING
        Piru substances by normalized name/alias and donates chemical identifiers
        (CAS/InChIKey/SMILES/formula/MW) and forensic physicochemical properties
        (logP/logD/pKa/TPSA/HBA/HBD, rodent LD50, melting/boiling point) via
        COALESCE — never overwrites an existing value, never mints a new
        substance (avoids catalog pollution from thousands of forensic one-off names).

        These physicochemical values are predicted/forensic (logP is typically a
        computed estimate; LD50 is rodent, order-of-magnitude), not clinical —
        their provenance is the NPS-DataHub source attached to the substance. For
        InChIKey-verified CIDs, ``apply_pubchem_computed`` later supersedes
        logP/TPSA/HBA/HBD with PubChem's consistently-computed values."""
        if not path.exists():
            return
        # name/alias → sid index over what's already in the DB.
        name_to_sid = self._alias_index()
        matched = 0
        chem = 0
        for rec in json.loads(path.read_text()):
            sid = self._resolve_by_name_alias(rec.get("name"), name_to_sid, rec.get("aliases"))
            if sid is None:
                continue
            # An alias match is not an identity. NPS DataHub's "4-MA" is
            # 4-methylamphetamine, while Piru's 4-MA alias belongs to
            # 4-methoxyamphetamine (PiHKAL #97): a record that reached its row
            # through an alias and whose structure disagrees with the row's
            # donates nothing. (A canonical-name match stays trusted: NPS keys
            # are mostly salts, whose skeleton block differs from the base's.)
            row_key = self.cur.execute(
                "SELECT inchikey FROM substances WHERE id = ?", (sid,)
            ).fetchone()[0]
            rec_key = rec.get("x_inchikey") or ""
            by_alias = normalise(rec.get("name") or "") not in self.substance_ids
            if by_alias and row_key and rec_key and row_key[:14] != rec_key[:14]:
                self.stats["nps_structure_mismatch"] = (
                    self.stats.get("nps_structure_mismatch", 0) + 1
                )
                continue
            self.cur.execute(
                "UPDATE substances SET inchikey = COALESCE(inchikey, ?), cas = COALESCE(cas, ?), "
                "smiles = COALESCE(smiles, ?), iupac_name = COALESCE(iupac_name, ?), "
                "formula = COALESCE(formula, ?), molecular_weight = COALESCE(molecular_weight, ?), "
                "logp = COALESCE(logp, ?), "
                "tpsa = COALESCE(tpsa, ?), hba = COALESCE(hba, ?), hbd = COALESCE(hbd, ?), "
                "ld50_oral_mg_per_kg = COALESCE(ld50_oral_mg_per_kg, ?), "
                "ld50_dermal_mg_per_kg = COALESCE(ld50_dermal_mg_per_kg, ?), "
                "melting_point_c = COALESCE(melting_point_c, ?), "
                "boiling_point_c = COALESCE(boiling_point_c, ?) WHERE id = ?",
                (
                    rec.get("x_inchikey") or None,
                    rec.get("x_cas") or None,
                    rec.get("x_smiles") or None,
                    latin_iupac(rec.get("x_iupac") or None),
                    rec.get("x_chemical_formula") or None,
                    to_float(rec.get("x_mw")),
                    to_float(rec.get("x_logp")),
                    to_float(rec.get("x_tpsa")),
                    to_int(rec.get("x_hba")),
                    to_int(rec.get("x_hbd")),
                    to_float(rec.get("x_ld50_oral")),
                    to_float(rec.get("x_ld50_dermal")),
                    to_float(rec.get("x_melting_point_c")),
                    to_float(rec.get("x_boiling_point_c")),
                    sid,
                ),
            )
            matched += 1
            if any(
                rec.get(k) is not None
                for k in (
                    "x_logp",
                    "x_ld50_oral",
                    "x_ld50_dermal",
                    "x_melting_point_c",
                    "x_boiling_point_c",
                )
            ):
                chem += 1
        self.stats["nps_identifier_matches"] = matched
        self.stats["nps_physicochem_matches"] = chem

    def ingest_pharmacology_flagship(self, path: Path) -> None:
        """Flagship pharmacology seed: graded, citation-verified Vd / Kᵢ / EC₅₀ / IC₅₀ for the
        pharmacology-axis flagship substances, transcribed from the private evidence run into a
        committed curated file. Each value carries its own ``confidence`` (HIGH|MEDIUM|LOW) and a
        primary-literature ``reference`` (DOI/PMID), so the engine can prefer a graded number and the
        app can badge it.

        ENRICHMENT-ONLY: matches existing substances by name/alias and NEVER mints a new one — these
        are well-known drugs already in the catalog. Rows are ADDED (not overwritten), so a flagship
        value coexists with any pre-existing un-graded row; the app's resolver prefers the graded one.
        Uses the canonical ``peer-review-primary`` source tag (the values cite primary literature)."""
        if not path.exists():
            print(
                f"WARNING: {path} not found; flagship pharmacology seed skipped.", file=sys.stderr
            )
            return
        slug = "peer-review-primary"
        name_to_sid = self._alias_index()
        bindings_added = pk_added = pk_refs_added = 0
        unmatched: list[str] = []
        for rec in json.loads(path.read_text()):
            names = rec.get("names") or ([rec["name"]] if rec.get("name") else [])
            for name in names:
                sid = self._resolve_by_name_alias(name, name_to_sid, rec.get("aliases"))
                if sid is None:
                    unmatched.append(name)
                    continue
                for b in rec.get("bindings") or []:
                    self.add_binding(sid, slug, b)
                    bindings_added += 1
                for r in rec.get("pk_routes") or []:
                    self.add_pk_route(sid, slug, r)
                    pk_added += 1
                # Reference-substance PK pointer (the derivation layer). A substance
                # with no citeable PK of its own may borrow a structural-analogue
                # surrogate's PK (2-MMC → Mephedrone). Stored on the substances row
                # (COALESCE — first flagship writer wins, mirrors drug_community_slug).
                ref = rec.get("pk_reference")
                if isinstance(ref, dict) and ref.get("name"):
                    fields = ref.get("fields") or []
                    fields_csv = ",".join(str(f).strip().lower() for f in fields if str(f).strip())
                    self.cur.execute(
                        "UPDATE substances SET "
                        "pk_reference_name=COALESCE(pk_reference_name, ?), "
                        "pk_reference_fields=COALESCE(pk_reference_fields, ?), "
                        "pk_reference_confidence=COALESCE(pk_reference_confidence, ?) "
                        "WHERE id=?",
                        (
                            ref["name"],
                            fields_csv or None,
                            normalise_confidence(ref.get("confidence")),
                            sid,
                        ),
                    )
                    pk_refs_added += 1
        self.stats["flagship_bindings"] = bindings_added
        self.stats["flagship_pk_routes"] = pk_added
        self.stats["flagship_pk_references"] = pk_refs_added
        if unmatched:
            print(
                f"WARNING: flagship seed could not match: {', '.join(sorted(set(unmatched)))}",
                file=sys.stderr,
            )

    def ingest_molecule_shapes(self) -> None:
        """Compute 2D skeletal-diagram coordinates for every substance with a
        SMILES, offline via RDKit's canonical depiction — no network, fully
        deterministic. Powers the Chemistry card's molecule hero.

        Purely derived/additive — no source_id, keyed only on substance_id
        (re-pointed automatically on merge by ``_substance_tables()``). Must
        run after all substance ingest, dedup, and identifier reconciliation
        so `smiles` is final; a rerun after a later smiles correction just
        re-derives the shape (UNIQUE(substance_id) + INSERT OR REPLACE)."""
        rows = self.cur.execute(
            "SELECT id, smiles FROM substances WHERE smiles IS NOT NULL AND smiles != ''"
        ).fetchall()
        pairs = [(str(sid), smiles) for sid, smiles in rows]
        shapes, failed = generate_molecule_shapes(pairs)
        for sid_str, shape in shapes.items():
            self.cur.execute(
                "INSERT OR REPLACE INTO molecule_shapes(substance_id, atoms_json, bonds_json) "
                "VALUES (?, ?, ?)",
                (
                    int(sid_str),
                    json.dumps(shape["atoms"], ensure_ascii=False),
                    json.dumps(shape["bonds"], ensure_ascii=False),
                ),
            )
            self.stats["molecule_shapes"] += 1
        self.stats["molecule_shapes_failed"] += len(failed)

    def _substance_tables(self) -> list[str]:
        """Every table (besides ``substances``) that carries a substance_id.

        Materialised in full BEFORE any PRAGMA is issued on the cursor — reusing
        the cursor mid-iteration would truncate the outer query.
        """
        tnames = [
            r[0]
            for r in self.cur.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        ]
        out = []
        for tname in tnames:
            if tname == "substances":
                continue
            cols = [c[1] for c in self.cur.execute(f"PRAGMA table_info({tname})").fetchall()]
            if "substance_id" in cols:
                out.append(tname)
        return out

    def _merge_into(self, winner: int, loser: int, *, fold_aliases: bool = True) -> None:
        """Fold the ``loser`` substance into ``winner`` and delete it.

        COALESCEs the loser's chemical identifiers into the winner (winner wins),
        reassigns every child-table row, and removes the loser. When
        ``fold_aliases`` is true the loser's canonical name and aliases become
        winner aliases (the default — preserves searchability). Pass
        ``fold_aliases=False`` when the loser's name is wrong/misleading and must
        NOT attach to the winner (e.g. a mislabelled entry whose data is correct
        but whose name belongs to a different molecule).
        """
        if winner == loser:
            return
        cur = self.cur
        lname_row = cur.execute(
            "SELECT canonical_name FROM substances WHERE id=?", (loser,)
        ).fetchone()
        laliases = [
            r[0] for r in cur.execute("SELECT alias FROM aliases WHERE substance_id=?", (loser,))
        ]
        cur.execute("DELETE FROM aliases WHERE substance_id=?", (loser,))
        cur.execute(
            "UPDATE substances SET "
            "inchikey=COALESCE(inchikey,(SELECT inchikey FROM substances WHERE id=:l)), "
            "pubchem_cid=COALESCE(pubchem_cid,(SELECT pubchem_cid FROM substances WHERE id=:l)), "
            "cas=COALESCE(cas,(SELECT cas FROM substances WHERE id=:l)), "
            "smiles=COALESCE(smiles,(SELECT smiles FROM substances WHERE id=:l)), "
            "formula=COALESCE(formula,(SELECT formula FROM substances WHERE id=:l)), "
            "molecular_weight=COALESCE(molecular_weight,(SELECT molecular_weight FROM substances WHERE id=:l)), "
            "regulatory_status=COALESCE(regulatory_status,(SELECT regulatory_status FROM substances WHERE id=:l)), "
            "drug_community_slug=COALESCE(drug_community_slug,(SELECT drug_community_slug FROM substances WHERE id=:l)), "
            "freeodwiki_slug=COALESCE(freeodwiki_slug,(SELECT freeodwiki_slug FROM substances WHERE id=:l)), "
            "dosewiki_slug=COALESCE(dosewiki_slug,(SELECT dosewiki_slug FROM substances WHERE id=:l)), "
            "psychonautwiki_page=COALESCE(psychonautwiki_page,(SELECT psychonautwiki_page FROM substances WHERE id=:l)), "
            "pk_reference_name=COALESCE(pk_reference_name,(SELECT pk_reference_name FROM substances WHERE id=:l)), "
            "pk_reference_fields=COALESCE(pk_reference_fields,(SELECT pk_reference_fields FROM substances WHERE id=:l)), "
            "pk_reference_confidence=COALESCE(pk_reference_confidence,(SELECT pk_reference_confidence FROM substances WHERE id=:l)) "
            "WHERE id=:w",
            {"l": loser, "w": winner},
        )
        for t in self._substance_tables():
            if t == "aliases":
                continue
            cur.execute(
                f"UPDATE OR IGNORE {t} SET substance_id=? WHERE substance_id=?",
                (winner, loser),
            )
            cur.execute(f"DELETE FROM {t} WHERE substance_id=?", (loser,))
        cur.execute("DELETE FROM substances WHERE id=?", (loser,))
        if lname_row:
            self.substance_ids.pop(normalise(lname_row[0]), None)
        if fold_aliases:
            if lname_row:
                self._add_alias(winner, lname_row[0], "piru-curated")
            for a in laliases:
                self._add_alias(winner, a, None)

    def fold_greek_capital_display_names(self) -> int:
        """Catch-all for canonical names that reached the table without passing
        through upsert_substance's capital-Greek fold (some rows are seeded /
        renamed straight from source). Their normalized_name is already Latin —
        only the *display* kept the look-alike. Capital Greek is never valid in a
        chemical name; lowercase α/β locants are deliberately left untouched."""
        fixed = 0
        for sid, cname in self.cur.execute("SELECT id, canonical_name FROM substances").fetchall():
            folded = cname.translate(_GREEK_CAPS_TO_LATIN)
            if folded == cname:
                continue
            try:
                self.cur.execute(
                    "UPDATE substances SET canonical_name=?, normalized_name=? WHERE id=?",
                    (folded, normalise(folded), sid),
                )
                fixed += 1
            except sqlite3.IntegrityError:
                pass  # a Latin twin already owns this name; dedup folds the pair
        return fixed

    def apply_forced_merges(self) -> dict[str, int]:
        """Consolidate the verified same-compound clusters in _FORCE_MERGE that
        structural auto-dedup can't reach (different/absent InChIKeys). Resolves
        each pair by exact current canonical name and folds loser into winner.
        Runs after dedup."""
        merged, missing = 0, []
        for loser_name, winner_name, fold in _FORCE_MERGE:
            lr = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (loser_name,)
            ).fetchone()
            wr = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (winner_name,)
            ).fetchone()
            if not lr or not wr:
                missing.append(loser_name if not lr else winner_name)
                continue
            if lr[0] == wr[0]:
                continue
            self._merge_into(wr[0], lr[0], fold_aliases=fold)
            merged += 1
        if missing:
            print(f"  apply_forced_merges: targets not found: {missing}", file=sys.stderr)
        return {"merged": merged, "missing": len(missing)}

    def assign_substance_uids(self) -> dict[str, int]:
        """Assign every substance its PSID FAMILY (``substance_uid``) — the stable,
        rebuild-invariant identity key. Rules:

        * a substance whose InChIKey connectivity block (block 1) is UNIQUE in the
          catalog gets that block 1 as its FAMILY (cross-references PubChem);
        * a same-block-1 cluster classified ``fold`` (one stereoisomer family)
          shares block 1 as its FAMILY — the racemate and its enantiomers are one
          family, distinguished later by facets;
        * a ``distinct`` cluster (different drugs colliding on a block) and every
          structure-less row get a sentinel-digit name-hash FAMILY, so distinct
          drugs never share an identity;
        * an UNCLASSIFIED same-block-1 collision **fails the build** — a corrupt or
          un-triaged key must never silently merge two drugs into one identity.

        FAMILYs are pinned via ``data/curated/substance-ids.json`` (derive-once):
        a substance already in the registry keeps its frozen FAMILY (so an InChIKey
        correction, rename, or re-fold never moves an existing id); only
        genuinely-new substances mint, and the registry is rewritten with them
        appended. Must run AFTER all merges/corrections/renames settle."""
        pinned: dict[str, str] = {}
        if SUBSTANCE_IDS.exists():
            pinned = {
                k: v
                for k, v in json.loads(SUBSTANCE_IDS.read_text()).items()
                if not k.startswith("_")
            }

        by_block: dict[str, list[str]] = defaultdict(list)
        structureless: list[str] = []
        for name, ik in self.cur.execute("SELECT canonical_name, inchikey FROM substances"):
            block = ik[:14] if ik and len(ik) >= 14 else None
            if block:
                by_block[block].append(name)
            else:
                structureless.append(name)

        derived: dict[str, str] = {}
        unclassified: list[str] = []
        for block, names in by_block.items():
            if len(names) == 1:
                derived[names[0]] = block  # unique + trusted → the real block 1
                continue
            disposition = collision_registry.classify(names)
            if disposition == "fold":
                for name in names:
                    derived[name] = block  # family siblings share the FAMILY
            elif disposition in ("distinct", "merge"):
                # Distinct drugs → separate name-hash identities. (`merge` should
                # have collapsed pre-assignment; a residual member is safe to keep
                # separate rather than fuse.)
                for name in names:
                    derived[name] = psid.name_hash_family(normalise(name))
            else:
                unclassified.append(f"{block}: {sorted(names)}")
        for name in structureless:
            derived[name] = psid.name_hash_family(normalise(name))

        if unclassified:
            raise SystemExit(
                "PSID FAMILY assignment: unclassified same-block-1 collision(s). Add a "
                "disposition to data/curated/inchikey-collisions.json (or correct the "
                "identifier):\n  " + "\n  ".join(unclassified)
            )

        # Pin: registry FAMILY wins; genuinely-new substances mint.
        final: dict[str, str] = {}
        minted: dict[str, str] = {}
        for name, fam in derived.items():
            resolved = pinned.get(name, fam)
            final[name] = resolved
            if name not in pinned:
                minted[name] = resolved

        # Guard: every FAMILY well-formed; distinct drugs never share one (fold
        # siblings SHARE by design, so exclude block-1 FAMILYs held by a fold set).
        for name, fam in final.items():
            if not psid.is_wellformed_family(fam):
                raise SystemExit(f"PSID FAMILY malformed: {fam!r} for {name!r}")

        for name, fam in final.items():
            self.cur.execute(
                "UPDATE substances SET substance_uid=? WHERE canonical_name=?", (fam, name)
            )
        self.cur.connection.commit()

        if minted:
            merged = {**pinned, **minted}
            body = {k: merged[k] for k in sorted(merged)}
            out = {
                "_comment": (
                    "Pinned PSID FAMILY registry: canonical_name -> FAMILY. Derive once, pin forever: "
                    "assign_substance_uids() reads this first so an InChIKey correction, rename or re-fold "
                    "never moves an existing substance's identity; only new substances mint and are "
                    "appended. A 14-letter value is an InChIKey block 1; a leading-digit value is a name "
                    "hash (a structure-less row or a distinct-collision member). Generated by "
                    "pipeline/build/sqlite.py; edit only to re-pin on purpose. See pipeline/psid.py."
                ),
                **body,
            }
            SUBSTANCE_IDS.write_text(json.dumps(out, indent=2, ensure_ascii=False) + "\n")

        return {"assigned": len(final), "minted": len(minted), "reused": len(final) - len(minted)}

    def merge_self_flagged_duplicates(
        self, protect_norms: set[str] | None = None
    ) -> dict[str, int]:
        """Fold rows a prior enrichment pass already tagged `duplicate-of-<X>`
        into their target X. The structural dedup leaves these split because the
        stub carries no/clashing InChIKey, but the curators identified them by
        hand. Target is matched on normalise() so the tag suffix may be a slug
        ('chloral-hydrate') or a name ('2-MeO-Ketamine'). Honours _DO_NOT_MERGE.

        A loser that has its own curated file (``protect_norms``) is NEVER merged
        away — a hand-authored entry is deliberate; if it's truly a duplicate the
        curator deletes its file. Runs after apply_forced_merges (survivors)."""
        protect = protect_norms or set()
        by_norm: dict[str, int] = {}
        for sid, cname in self.cur.execute("SELECT id, canonical_name FROM substances").fetchall():
            by_norm.setdefault(normalise(cname), sid)
        prefix = "duplicate-of-"
        pairs: list[tuple[int, int, str]] = []
        for sid, tag in self.cur.execute(
            "SELECT substance_id, tag FROM tags WHERE tag LIKE 'duplicate-of-%'"
        ).fetchall():
            target_norm = normalise(tag[len(prefix) :])
            winner = by_norm.get(target_norm)
            if winner is None or winner == sid:
                continue
            lname = self.cur.execute(
                "SELECT canonical_name FROM substances WHERE id=?", (sid,)
            ).fetchone()
            if not lname:
                continue
            if normalise(lname[0]) in protect:
                continue
            if frozenset({normalise(lname[0]), target_norm}) in _DO_NOT_MERGE:
                continue
            pairs.append((winner, sid, tag))
        merged = 0
        for winner, loser, _tag in pairs:
            # Both may have been consumed by an earlier merge in this loop.
            if not self.cur.execute("SELECT 1 FROM substances WHERE id=?", (loser,)).fetchone():
                continue
            if not self.cur.execute("SELECT 1 FROM substances WHERE id=?", (winner,)).fetchone():
                continue
            self._merge_into(winner, loser, fold_aliases=True)
            merged += 1
        return {"merged": merged}

    # A route spelled into the canonical name as a suffix (`Fluticasone-nasal`,
    # `Hydrocortisone-topical`, `Beclomethasone-inhaled`) — the route belongs in
    # the `route` dimension, not the name. Maps each suffix to the enum case the
    # app decodes it to (`RouteOfAdministration.from(string:)`), so any
    # dose/duration rows the variant carries render identically once re-keyed.
    # The medtap stubs carry no dose rows; re-keying keeps the pass correct if
    # dose data lands on a nasal/topical entry.
    _ROUTE_SUFFIX_MAP = {
        "inhaled": "inhalation",
        "nasal": "insufflation",
        "topical": "topical",
        "ophthalmic": "other",
    }
    _ROUTE_SUFFIX_RE = re.compile(
        r"^(?P<base>.+)-(?P<suffix>topical|inhaled|nasal|ophthalmic)$", re.IGNORECASE
    )

    def collapse_route_suffixes(self) -> dict[str, int]:
        """Fold `<base>-<route>` canonicals into a single parent `<base>`, moving
        the route from the name into the `route` column.

        Each variant's dose/duration/duration-of-action/protocol rows are
        re-keyed to the mapped route *before* `_merge_into` folds the variant
        into its parent (created if absent). The variant's name and brand
        aliases survive as parent aliases, so `Flonase`/`Fluticasone-nasal`
        still resolve. Runs after dedup/forced-merges (operates on survivors)
        and before classify (the merged parent is reclassified from final
        signals)."""
        collapsed, parents_created, rerouted = 0, 0, 0
        rows = self.cur.execute("SELECT id, canonical_name FROM substances").fetchall()
        for vid, vname in rows:
            m = self._ROUTE_SUFFIX_RE.match(vname)
            if not m:
                continue
            base = m.group("base").strip()
            new_route = self._ROUTE_SUFFIX_MAP[m.group("suffix").lower()]
            parent_norm = normalise(base)
            existing_parent = self.substance_ids.get(parent_norm)
            parent_id = self.upsert_substance(base, source_slug="piru-curated")
            if parent_id is None or parent_id == vid:
                continue
            if existing_parent is None:
                parents_created += 1
            for table in ("dose_ranges", "durations", "durations_of_action", "protocol_dosing"):
                cur = self.cur.execute(
                    f"UPDATE OR IGNORE {table} SET route=? WHERE substance_id=?",
                    (new_route, vid),
                )
                rerouted += cur.rowcount
            self._merge_into(parent_id, vid, fold_aliases=True)
            collapsed += 1
        return {
            "collapsed": collapsed,
            "parents_created": parents_created,
            "rerouted_rows": rerouted,
        }

    # Curated salt families: a shared parent canonical → [(variant, salt label)].
    # The salt genuinely changes dosing (elemental fraction, indication), so each
    # variant keeps its own dose ladder under the parent, tagged by `salt_form`,
    # surfaced by the app's salt picker. Only families with ≥2 real ladders are
    # listed — single-salt supplements (Iron Bisglycinate, Zinc Picolinate) gain
    # nothing from a one-option picker and stay standalone. Antacid *combos*
    # (Magnesium/Magaldrate, Magnesium/Sodium) are mixtures, not salt forms, and
    # are deliberately excluded.
    _SALT_FAMILIES: dict[str, list[tuple[str, str]]] = {
        "Magnesium": [
            ("Magnesium Citrate", "Citrate"),
            ("Magnesium Glycinate", "Glycinate"),
            ("Magnesium Threonate", "L-Threonate"),
            ("Magnesium hydroxide", "Hydroxide"),
        ],
        "Lithium": [
            ("Lithium Carbonate", "Carbonate"),
            ("Lithium orotate", "Orotate"),
        ],
        # Drug salts (not mineral supplements). The variant rows are synonym+salt
        # names that normalise() couldn't merge onto their freebase because the
        # base name differs (3-Hydroxytyramine = Dopamine, Sodium oxybate = GHB).
        "GHB": [
            ("Sodium oxybate", "Sodium"),
        ],
        "Dopamine": [
            ("3-Hydroxytyramine hydrobromide", "Hydrobromide"),
        ],
        # Tianeptine arrives only as its two salts (no freebase row): the sulfate
        # holds the 'tianeptine' normalized slot, the sodium sits beside it. Both
        # carry real, distinct dose ladders, so fold them under one parent tagged
        # by salt form rather than dropping either ladder.
        "Tianeptine": [
            ("Tianeptine sodium", "Sodium"),
            ("Tianeptine sulfate", "Sulfate"),
        ],
    }

    # The salt that a family's unlabeled source records describe, with the
    # citation that says so. normalise() folds a stripped-suffix variant
    # ("Tianeptine sulfate" → "tianeptine") into the same row as every source's
    # bare-name record, so tagging that row with the variant's label would file the
    # sources' ladders and timelines under the wrong salt. Rows from any source
    # other than piru-curated on that row get this label instead. A curated file
    # named for the bare substance must therefore carry no doses or durations of
    # its own: they would land on the variant's label.
    #
    # Tianeptine: the community ladders (TripSit 12.5 mg, PsychonautWiki/dose.wiki
    # 12–35 mg) are built on the 12.5 mg Stablon tablet, which is tianeptine
    # sodium.
    _SALT_FAMILY_UNLABELED_FORM: dict[str, tuple[str, str]] = {
        "Tianeptine": (
            "Sodium",
            "https://base-donnees-publique.medicaments.gouv.fr/medicament/65411280/extrait",
        ),
    }

    # Per-salt curated metadata, keyed by (parent canonical, salt label). Salt
    # and mineral are DECOUPLED — a salt form is any counter-ion (sodium,
    # sulfate, hydrobromide, HCl, fumarate …), and only some happen to be mineral
    # supplements. Drives two dose_ranges columns the loader consumes later:
    #
    #   rank      Universal. 0 = the default the app should pre-select; 1, 2 … =
    #             the rest. Maintainer-approved leads: Magnesium Glycinate, Lithium
    #             Carbonate, Tianeptine Sodium (the Stablon pharma standard).
    #   elemental Mineral-only enrichment, else None. Mass fraction of the
    #             elemental metal so the app can show "≈ N mg elemental Mg/Li".
    #             Mg citrate 0.16, glycinate 0.141, L-threonate 0.083; Li
    #             carbonate 0.188, orotate 0.043. N/A (None) for drug salts whose
    #             dose differences are carried by their own per-salt ladders.
    #
    # The salt label here MUST match the (already-canonical) label set by
    # fold_salt_families(); apply_salt_metadata() asserts every salt-tagged dose
    # row got a rank, so a new family without metadata surfaces at build time.
    _SALT_METADATA: dict[str, dict[str, tuple[int, float | None]]] = {
        "Magnesium": {
            "Glycinate": (0, 0.141),
            "Citrate": (1, 0.16),
            "L-Threonate": (2, 0.083),
        },
        "Lithium": {
            "Carbonate": (0, 0.188),
            "Orotate": (1, 0.043),
        },
        # Drug salt: rank picks the default form to pre-select (sodium = the
        # Stablon pharma standard); elemental fraction is N/A for a non-mineral.
        "Tianeptine": {
            "Sodium": (0, None),
            "Sulfate": (1, None),
        },
        "2C-B": {
            "Hydrochloride": (0, None),
            "Hydrobromide": (1, None),
        },
        "Dextromethorphan": {
            "Hydrobromide": (0, None),
            "Freebase": (1, None),
        },
    }

    # ---- PSID facet code maps --------------------------------------------------
    # The PSID grammar's <stereo>/<salt>/<release> fields are radix-36 (0-9A-Z),
    # but the app stores facets as display strings. `substance_forms` bridges the
    # two: these maps turn a display facet into its stable, collision-free PSID
    # code. Isomer codes (D/S/L/R) are already radix-36 and ARE the stored value,
    # so they need no map — only salt (and, later, release) need one.
    #
    # Salt display label -> PSID <salt> code. Vocab pinned in the spec (open Q3):
    # CARB/CIT/GLY/THR/ORO/NA/SO4, extended for the two supplement salts that also
    # ship (Hydroxide, Hydrobromide). compose_form_psid() asserts every salt-tagged
    # form has a code, so a new salt without one fails the build loudly.
    _SALT_CODES: dict[str, str] = {
        "Carbonate": "CARB",
        "Citrate": "CIT",
        "Glycinate": "GLY",
        "L-Threonate": "THR",
        "Orotate": "ORO",
        "Sodium": "NA",
        "Sulfate": "SO4",
        "Hydroxide": "OH",
        "Hydrobromide": "HBR",
        "Hydrochloride": "HCL",
        "Freebase": "BASE",
    }

    @staticmethod
    def _isomer_code(isomer: str | None) -> str:
        """PSID <stereo> code for a stored isomer label. The stored code (D/S/L/R,
        or a diastereomer code like 1R2S) is already radix-36, so this only
        normalises case and maps NULL/'' to the unspecified sentinel."""
        return (isomer or "").strip().upper() or psid.UNSPECIFIED_FACET

    @staticmethod
    def _release_code(release_form: str | None) -> str:
        """PSID <release> code for a stored release label; unspecified sentinel for
        NULL. Like isomer (and unlike salt) the stored label IS the code — the
        curated vocabulary (IR/XR/DEP) is radix-36 by construction — so this only
        normalises case. `_release_registry()` validates the vocabulary at load, so
        an un-encodable code can never reach here."""
        return (release_form or "").strip().upper() or psid.UNSPECIFIED_FACET

    @functools.cached_property
    def _release_registry(self) -> dict:
        """The validated curated release registry (data/curated/release-families.json).

        Validates once, at first use, that every code is radix-36 (so it can ride
        the PSID <release> field) and is not the unspecified sentinel — a bad vocab
        fails the build loudly rather than shipping an un-encodable PSID.
        """
        reg = collision_registry.release_registry()
        for code in reg.get("codes", {}):
            if code == psid.UNSPECIFIED_FACET or not re.fullmatch(r"[0-9A-Z]+", code):
                raise SystemExit(
                    f"_release_registry: release code {code!r} is not a usable radix-36 "
                    f"PSID facet — fix data/curated/release-families.json"
                )
        return reg

    @functools.cached_property
    def _release_alias_re(self) -> re.Pattern:
        """One alternation over the curated tokens/phrases, capturing the code.

        Release form is spelled out in the product name itself ("Adderall XR",
        "Morphine Sulfate Extended-release"), so detection beats hand-listing the
        token-bearing brands: it is typo-proof and picks up new brands on a
        rescrape for free. Only *tokenless* brands (Concerta, Kapvay, the depots)
        need the curated `brands` map. Phrases match anywhere; bare abbreviations
        must be a trailing standalone token, so an "er"/"la" inside a word (or an
        ordinary name) can never fire. Checked against every catalog alias with
        zero false positives.
        """
        # Group names must be unique, so each alternative is suffixed with its index;
        # the code is recovered from the matched group name (codes are radix-36, so
        # they never contain the "_" separator). Phrases are matched before bare
        # tokens so "… extended-release" wins over a trailing token elsewhere.
        parts = []
        for code, spec in self._release_registry.get("codes", {}).items():
            for phrase in spec.get("phrases", []):
                parts.append((code, rf"\b{re.escape(phrase)}\b"))
            tokens = spec.get("tokens", [])
            if tokens:
                alt = "|".join(re.escape(t) for t in tokens)
                # Trailing token, optionally with an "-ODT"-style form suffix
                # ("Cotempla XR-ODT", "Adzenys XR-ODT").
                parts.append((code, rf"\b(?:{alt})\b(?:[-\s]?odt)?\s*$"))
        return re.compile(
            "|".join(f"(?P<g{i}_{code}>{pat})" for i, (code, pat) in enumerate(parts)),
            re.I,
        )

    def _detect_release(self, alias: str) -> str | None:
        """The release code an alias *names*, or None for an unmarked/standard form.

        Curated tokenless brands win over detection; the curated `exclude` list
        suppresses known-garbled aliases.
        """
        cleaned = (alias or "").strip()
        if not cleaned:
            return None
        if cleaned.casefold() in self._release_excludes:
            return None
        override = self._release_brand_overrides.get(normalise(cleaned))
        if override:
            return override
        match = self._release_alias_re.search(cleaned)
        if not match or not match.lastgroup:
            return None
        return match.lastgroup.split("_", 1)[1]

    def _release_title_suffix(self, code: str) -> str:
        """What a form title appends for a release code ("XR", "Depot"). Falls back
        to the code itself, which is already the suffix for the recognized
        abbreviations."""
        return self._release_registry["codes"].get(code, {}).get("titleSuffix") or code

    @functools.cached_property
    def _release_excludes(self) -> frozenset[str]:
        return frozenset(
            e["alias"].strip().casefold() for e in self._release_registry.get("exclude", [])
        )

    @functools.cached_property
    def _release_brand_overrides(self) -> dict[str, str]:
        """normalise(brand) -> code, for the tokenless brands the detector can't see
        (Concerta, Kapvay, Invega Sustenna, …). Keyed by normalised name, not by
        (parent, brand): a brand is a trademark for one product line, so the mapping
        is global, and keying it that way survives a parent being renamed or
        folded (Focalin's rows live under Methylphenidate). The `parent` field in
        the JSON is retained for review + the coverage gate below. A brand claiming
        two different codes is a curation bug, so fail rather than silently take one.
        """
        overrides: dict[str, str] = {}
        for brand in self._release_registry.get("brands", []):
            code = brand["release"].strip().upper()
            if code not in self._release_registry.get("codes", {}):
                raise SystemExit(
                    f"_release_brand_overrides: {brand['brand']!r} claims unknown release "
                    f"code {code!r} — add it to release-families.json `codes`"
                )
            key = normalise(brand["brand"])
            if overrides.get(key, code) != code:
                raise SystemExit(
                    f"_release_brand_overrides: {brand['brand']!r} mapped to both "
                    f"{overrides[key]!r} and {code!r} — resolve in release-families.json"
                )
            overrides[key] = code
        return overrides

    def _salt_code(self, salt_form: str | None) -> str:
        """PSID <salt> code for a stored salt label; unspecified sentinel for NULL.
        Raises for an unknown non-null salt so a new family can't ship an
        un-encodable PSID."""
        if not salt_form:
            return psid.UNSPECIFIED_FACET
        code = self._SALT_CODES.get(salt_form)
        if code is None:
            raise SystemExit(
                f"_salt_code: no PSID code for salt {salt_form!r} — add it to _SALT_CODES"
            )
        return code

    def fold_curated_brands(self) -> dict:
        """A curated brand that also exists as its own substance, folded in.

        `brands.json` says Librium IS chlordiazepoxide, and the brand seeding
        below uses that to mark an alias — but a source that lists the brand as
        a compound gives it a substance row of its own, and the two then compete
        in search, split their data, and both turn up in the benzodiazepine
        class list. Merging is what the declaration already means.

        `_merge_into` reassigns every substance-keyed row and folds the loser's
        aliases in, so the brand name stays searchable and its dose rows survive
        on the parent.
        """
        merged: list[str] = []
        for entry in collision_registry.brand_registry():
            brand, parent = entry.get("brand"), entry.get("parent")
            if not brand or not parent:
                continue
            loser = self.substance_ids.get(normalise(brand))
            winner = self.substance_ids.get(normalise(parent))
            if loser is None or winner is None or loser == winner:
                continue
            self._merge_into(winner, loser)
            merged.append(f"{brand} -> {parent}")
        return {"merged": len(merged), "names": merged}

    def fold_salt_families(self) -> dict[str, int]:
        """Fold curated salt variants into a shared parent, tagging each variant's
        dose/duration rows with its `salt_form` label.

        For each family: create the parent if absent, then for every variant
        rewrite its dose/duration/duration-of-action/protocol rows' `salt_form`
        to the label *before* `_merge_into` reassigns them to the parent. The
        variant canonical name survives as a parent alias (protected from the
        chemnoise purge) so "Magnesium Citrate" still searches. The parent
        inherits the max popularity of its variants. Runs after dedup/forced-
        merges/route-collapse and before classify (which sets the parent's final
        display_class)."""
        folded, families, parents_created = 0, 0, 0
        salt_tables = ("dose_ranges", "durations", "durations_of_action", "protocol_dosing")

        def tag_salt(sid: int, label: str) -> None:
            label = canonical_salt_form(label)
            for table in salt_tables:
                self.cur.execute(
                    f"UPDATE OR IGNORE {table} SET salt_form=? WHERE substance_id=?",
                    (label, sid),
                )

        for parent_name, variants in self._SALT_FAMILIES.items():
            present = {}  # variant id -> (canonical_name, salt label)
            for vname, label in variants:
                r = self.cur.execute(
                    "SELECT id FROM substances WHERE canonical_name=?", (vname,)
                ).fetchone()
                if r:
                    present[r[0]] = (vname, label)
            if not present:
                continue
            families += 1
            parent_norm = normalise(parent_name)

            # normalise() strips some salt suffixes (e.g. "Magnesium Citrate" →
            # "magnesium"), so the parent's normalized key may already be occupied
            # by a *variant* row. Promote that row into the parent rather than
            # creating a colliding duplicate.
            occupant = self.substance_ids.get(parent_norm)
            if occupant is not None:
                cur_name = self.cur.execute(
                    "SELECT canonical_name FROM substances WHERE id=?", (occupant,)
                ).fetchone()[0]
                if cur_name != parent_name and occupant not in present:
                    print(
                        f"  fold_salt_families: {parent_name!r} key occupied by "
                        f"unrelated {cur_name!r}; skipping family",
                        file=sys.stderr,
                    )
                    continue
                parent_id = occupant
                if cur_name != parent_name:
                    # The occupant is a variant — rename it to the bare parent and
                    # tag its own ladder with its salt label, keeping its old name
                    # searchable (protected from the chemnoise purge).
                    vname, label = present[parent_id]
                    self.cur.execute(
                        "UPDATE substances SET canonical_name=? WHERE id=?",
                        (parent_name, parent_id),
                    )
                    tag_salt(parent_id, label)
                    unlabeled = self._SALT_FAMILY_UNLABELED_FORM.get(parent_name)
                    if unlabeled:
                        bare = canonical_salt_form(unlabeled[0])
                        for table in salt_tables:
                            self.cur.execute(
                                f"UPDATE OR IGNORE {table} SET salt_form=? "
                                f"WHERE substance_id=? AND source_id != ?",
                                (bare, parent_id, self.source_ids["piru-curated"]),
                            )
                    self.salt_alias_protect.add(normalise(vname))
                    self._add_alias(parent_id, vname, "piru-curated")
            else:
                parent_id = self.upsert_substance(parent_name, source_slug="piru-curated")
                if parent_id is None:
                    continue
                parents_created += 1

            max_pop = self.cur.execute(
                "SELECT COALESCE(MAX(popularity), 0) FROM substances WHERE id=?", (parent_id,)
            ).fetchone()[0]
            for vid, (vname, label) in present.items():
                if vid == parent_id:
                    continue
                vpop = self.cur.execute(
                    "SELECT popularity FROM substances WHERE id=?", (vid,)
                ).fetchone()[0]
                max_pop = max(max_pop, vpop or 0)
                tag_salt(vid, label)
                self.salt_alias_protect.add(normalise(vname))
                self._merge_into(parent_id, vid, fold_aliases=True)
                folded += 1
            self.cur.execute("UPDATE substances SET popularity=? WHERE id=?", (max_pop, parent_id))
        return {"families": families, "folded": folded, "parents_created": parents_created}

    def apply_salt_metadata(self) -> dict[str, int]:
        """Stamp curated `salt_rank` + `elemental_fraction` onto the salt-tagged
        dose rows produced by fold_salt_families().

        Data-driven default-salt intent: rank 0 is the form the app should
        pre-select (Magnesium Glycinate, Lithium Carbonate). The loader still
        defaults alphabetically until WS-2b reads this column, so this is
        forward-looking metadata — it changes no current app behaviour or dose
        value. Asserts every salt-tagged dose row got metadata, so a new family
        without an entry fails the build loudly instead of silently shipping
        NULLs. Runs immediately after fold_salt_families()."""
        ranked, with_elemental = 0, 0
        for parent_name, by_salt in self._SALT_METADATA.items():
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (parent_name,)
            ).fetchone()
            if prow is None:
                continue
            pid = prow[0]
            for salt_form, (rank, elemental) in by_salt.items():
                cur = self.cur.execute(
                    "UPDATE dose_ranges SET salt_rank=?, elemental_fraction=? "
                    "WHERE substance_id=? AND salt_form=?",
                    (rank, elemental, pid, salt_form),
                )
                if cur.rowcount:
                    ranked += cur.rowcount
                    if elemental is not None:
                        with_elemental += cur.rowcount

        # Coverage gate: every salt-tagged dose row must have received a rank.
        uncovered = self.cur.execute(
            "SELECT s.canonical_name, d.salt_form FROM dose_ranges d "
            "JOIN substances s ON s.id=d.substance_id "
            "WHERE d.salt_form IS NOT NULL AND d.salt_rank IS NULL"
        ).fetchall()
        if uncovered:
            raise SystemExit(
                f"apply_salt_metadata: {len(uncovered)} salt-tagged dose rows have "
                f"no curated rank/elemental — add them to _SALT_METADATA: {uncovered}"
            )
        return {"ranked_rows": ranked, "elemental_rows": with_elemental}

    # Families that stay in isomer-families.json (so members share one FAMILY and
    # the same-block-1 collision stays classified as `fold`) but are NOT collapsed
    # to a single substance row. Etiracetam/Levetiracetam: the racemate is
    # unmarketed while Levetiracetam (Keppra) is a substantive tracked entry with
    # its own curated categories, and BOTH are dose-less — so folding would demote
    # the recognized drug to an alias of an obscure racemate (and orphan its curated
    # data) for zero dose-ladder benefit. Kept as distinct, co-familied rows.
    _ISOMER_FOLD_SKIP: frozenset[str] = frozenset({"Etiracetam"})

    # Tags that state one enantiomer's own standing, which the racemate does not
    # share: Arketamine is a research chemical, Ketamine an approved anesthetic that
    # the "Research Chemicals" browse group must not list. Dropped from a variant
    # before it folds into its parent.
    _ISOMER_VARIANT_ONLY_TAGS: tuple[str, ...] = ("research-chemical",)

    def fold_isomer_families(self) -> dict[str, int]:
        """Fold curated stereoisomer variants (Esketamine→Ketamine, Dexmethylphenidate
        →Methylphenidate, Armodafinil→Modafinil, …) into their racemic parent,
        tagging each variant's dose/duration rows with its `isomer` code +
        `isomer_display_name`.

        Mirrors fold_salt_families: the variant's dose ladder rides under the parent
        tagged by the facet (so a resolved enantiomer coexists with the racemate as
        a distinct, fully-labeled form), the variant name + brands survive as
        facet-annotated aliases, and the parent inherits max popularity. Reads the
        vetted data/curated/isomer-families.json via collision_registry.fold_families().
        All members already share one FAMILY (assign_substance_uids treats the cluster
        as a fold), so this adds the substance-level fold the identity layer assumes.
        Runs in the same post-dedup / pre-classify window as the salt fold."""
        folded, families, dropped_half_lives, orphaned = 0, 0, 0, []
        isomer_tables = ("dose_ranges", "durations", "durations_of_action", "protocol_dosing")

        def tag_isomer(sid: int, code: str, display: str) -> None:
            # dose_ranges carries the presentable name alongside the code; the other
            # tables only need the code to group/filter by isomer.
            self.cur.execute(
                "UPDATE OR IGNORE dose_ranges SET isomer=?, isomer_display_name=? "
                "WHERE substance_id=?",
                (code, display, sid),
            )
            for table in isomer_tables[1:]:
                self.cur.execute(
                    f"UPDATE OR IGNORE {table} SET isomer=? WHERE substance_id=?",
                    (code, sid),
                )

        for fam in collision_registry.fold_families():
            parent_name = fam["parent"]
            if parent_name in self._ISOMER_FOLD_SKIP:
                continue
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (parent_name,)
            ).fetchone()
            present = []  # (variant id, popularity, variant dict) for rows that exist
            for v in fam["variants"]:
                vr = self.cur.execute(
                    "SELECT id, popularity FROM substances WHERE canonical_name=?", (v["name"],)
                ).fetchone()
                if vr:
                    present.append((vr[0], vr[1] or 0.0, v))
            if not present:
                continue

            # Ensure the racemic parent exists so its enantiomer can fold under it —
            # some racemates (Etiracetam) have no marketed row of their own, exactly
            # the salt fold's Tianeptine case.
            if prow is None:
                parent_id = self.upsert_substance(parent_name, source_slug="piru-curated")
                if parent_id is None:
                    continue
            else:
                parent_id = prow[0]
            families += 1

            max_pop = (
                self.cur.execute(
                    "SELECT COALESCE(popularity, 0) FROM substances WHERE id=?", (parent_id,)
                ).fetchone()[0]
                or 0.0
            )
            for vid, vpop, v in present:
                if vid == parent_id:
                    continue
                code = self._isomer_code(v["isomer"])
                display = v.get("displayName") or v["name"]
                max_pop = max(max_pop, vpop)
                tag_isomer(vid, code, display)
                # Protect the variant name, brands and synonyms from the
                # strip_stereo drop and the chemnoise purge so they survive as
                # searchable parent aliases ("d-amphetamine" on Amphetamine).
                curated_names = [*(v.get("brands") or []), *(v.get("synonyms") or [])]
                for nm in (v["name"], *curated_names):
                    self.isomer_alias_protect.add(normalise(nm))
                dropped_half_lives += self._drop_variant_half_lives(vid)
                self._drop_variant_only_tags(vid)
                self._merge_into(parent_id, vid, fold_aliases=True)
                # Brands and synonyms may not already be aliases on the variant
                # row — add them.
                for nm in curated_names:
                    self._add_alias(parent_id, nm, "piru-curated")
                folded += 1
            self.cur.execute("UPDATE substances SET popularity=? WHERE id=?", (max_pop, parent_id))
            # pk_routes counts as cover: derive_half_lives_from_pk promotes it
            # later in the build, so a parent with only a PK row is not orphaned.
            if not self.cur.execute(
                "SELECT 1 FROM half_lives WHERE substance_id=? UNION ALL "
                "SELECT 1 FROM pk_routes WHERE substance_id=? AND half_life_min IS NOT NULL",
                (parent_id, parent_id),
            ).fetchone():
                orphaned.append(parent_name)
        if orphaned:
            print(
                "  fold_isomer_families: no half-life left on "
                + ", ".join(sorted(orphaned))
                + " — the racemate needs its own halfLifeMinutes in data/curated/",
                file=sys.stderr,
            )
        return {
            "families": families,
            "folded": folded,
            "half_lives_dropped": dropped_half_lives,
        }

    def _drop_variant_only_tags(self, variant_id: int) -> None:
        """Delete a stereoisomer variant's ``_ISOMER_VARIANT_ONLY_TAGS`` before it
        folds, so `_merge_into` does not hand them to the racemic parent. A parent
        that carries such a tag in its own right keeps it."""
        marks = ",".join("?" * len(self._ISOMER_VARIANT_ONLY_TAGS))
        self.cur.execute(
            f"DELETE FROM tags WHERE substance_id=? AND tag IN ({marks})",
            (variant_id, *self._ISOMER_VARIANT_ONLY_TAGS),
        )
        self.substance_tags[variant_id] -= set(self._ISOMER_VARIANT_ONLY_TAGS)

    def _drop_variant_half_lives(self, variant_id: int) -> int:
        """Discard a stereoisomer variant's half-life before it folds into its
        racemic parent.

        Neither `half_lives` nor `pk_routes` has an isomer facet — the app reads
        one half-life per substance — so `_merge_into`'s reassignment silently
        republishes an enantiomer's kinetics as the racemate's: Ketamine would
        carry Esketamine's 7 h (the Spravato terminal t½), outranking a peer-review-primary 150 min for a drug whose terminal t½ is
        2.5–3 h. Salt and release folds are exempt by construction: they share the
        active moiety, so the value transfers honestly.

        Both doors have to be shut, but only one of them by deletion.
        `derive_half_lives_from_pk` promotes a `pk_routes.half_life_min` into
        `half_lives` whenever a substance has none, so clearing only `half_lives`
        just moves the leak — Zopiclone would still end up with Eszopiclone's 6 h
        over its own measured 5 h. The variant's PK **rows** must survive intact
        though: `SubstanceStore+Pharmacology` resolves
        `PharmacologyParameters.halfLifeMinutes` from `pk_routes` alone, coupled to
        that same row's Vd and F, and for Amphetamine the coherent row is
        Dextroamphetamine's. Never null the column there: that sets
        `canComputeOccupancy` false.

        So the rows are left alone and their rowids are recorded in
        `self.isomer_pk_rowids`, which `derive_half_lives_from_pk` excludes when
        choosing what to promote. The enantiomer's t½ stays available to the
        engine that reads it as part of a coherent PK row, and stays out of the
        one-value-per-substance surface where it would masquerade as the
        racemate's.

        The parent keeps whatever half-life its own sources give it; when it has
        none, the caller reports it rather than borrowing the enantiomer's.
        """
        dropped = self.cur.execute(
            "SELECT COUNT(*) FROM half_lives WHERE substance_id=?", (variant_id,)
        ).fetchone()[0]
        self.cur.execute("DELETE FROM half_lives WHERE substance_id=?", (variant_id,))
        self.isomer_pk_rowids.update(
            r[0]
            for r in self.cur.execute(
                "SELECT rowid FROM pk_routes WHERE substance_id=? AND half_life_min IS NOT NULL",
                (variant_id,),
            )
        )
        return dropped

    def _release_stripped_norm(self, alias: str) -> str:
        """`normalise()` of an alias with its release token/phrase removed, so a
        release-bearing brand can be matched against the isomer map's base name
        ("Focalin XR" → "focalin"; "Dexmethylphenidate Hydrochloride
        Extended-release" → "dexmethylphenidate", since normalise() then strips the
        now-trailing salt)."""
        return normalise(self._release_alias_re.sub(" ", alias))

    def sweep_wrong_molecule_aliases(self) -> dict[str, int]:
        """Remove aliases that name something other than the substance they sit on.

        Driven by `data/curated/alias-kinds.json` rather than a hand-list, but NOT
        as a blanket sweep, which would be harmful: most aliases the classifier
        marks `distinct_substance` are **enantiomers the app already models**: Dexedrine and Dextroamphetamine on
        Amphetamine, Esketamine and Spravato on Ketamine, Focalin and
        Dexmethylphenidate on Methylphenidate. Those carry an `isomer` facet from
        `annotate_alias_facets`, which is precisely the machinery for "same family,
        different molecule", and they resolve correctly. Deleting them would
        mean someone searching Spravato or Focalin gets nothing.

        So the rule is narrow, and this pass runs *after* the facet annotation so it
        can see it:
          · `junk` — not the name of anything — always goes.
          · `distinct_substance` goes only when it carries **no isomer or release
            facet** AND the name resolves to some other substance, so search still
            lands somewhere. An entry's `belongsTo` names the substance it does
            name, which is given the alias first ("lysergic acid amide", on LSD
            from Wikidata, is LSA's).
        Anything else is reported, not deleted: those are the rows that need a real
        record of their own (Sodium Chloride under Sodium) or an isomer annotation
        the facet pass missed (Levmetamfetamine under Methamphetamine).
        """
        path = CURATED_DIR.parent / "alias-kinds.json"
        stats = {
            "dropped_junk": 0,
            "dropped_wrong_molecule": 0,
            "moved_to_owner": 0,
            "kept_faceted": 0,
            "kept_unresolvable": 0,
        }
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        for name, entries in payload.get("substances", {}).items():
            sid = self.substance_ids.get(normalise(name))
            if sid is None:
                continue
            for entry in entries:
                kind = entry.get("kind")
                if kind not in ("junk", "distinct_substance"):
                    continue
                norm = normalise(entry["alias"])
                row = self.cur.execute(
                    "SELECT rowid, isomer, release_form FROM aliases"
                    " WHERE substance_id = ? AND alias_normalized = ?",
                    (sid, norm),
                ).fetchone()
                if row is None:
                    continue
                rowid, isomer, release_form = row
                if kind == "junk":
                    self.cur.execute("DELETE FROM aliases WHERE rowid = ?", (rowid,))
                    stats["dropped_junk"] += 1
                    continue
                if isomer or release_form:
                    stats["kept_faceted"] += 1
                    continue
                owner = self.substance_ids.get(normalise(entry.get("belongsTo") or ""))
                if owner is not None and owner != sid:
                    self._add_alias(owner, entry["alias"], "piru-curated")
                    stats["moved_to_owner"] += 1
                elsewhere = self.cur.execute(
                    "SELECT 1 FROM aliases WHERE alias_normalized = ? AND substance_id != ?"
                    " UNION SELECT 1 FROM substances WHERE normalized_name = ? AND id != ?"
                    " LIMIT 1",
                    (norm, sid, norm, sid),
                ).fetchone()
                if elsewhere:
                    self.cur.execute("DELETE FROM aliases WHERE rowid = ?", (rowid,))
                    stats["dropped_wrong_molecule"] += 1
                else:
                    # Deleting would make the name unfindable anywhere. Keep it and
                    # let the coverage report carry it — the remedy is a record of
                    # its own or an isomer annotation, not a deletion.
                    stats["kept_unresolvable"] += 1
        return stats

    def apply_alias_kinds(self) -> dict[str, int]:
        """Fill `aliases.kind` (and `locale`) from data/curated/alias-kinds.json.

        Without it only `brand` is seeded, so the header has nothing to rank by and
        counts chemical synonyms, product names, junk and the names of *different
        molecules* as alternative names of this drug.
        """
        path = CURATED_DIR.parent / "alias-kinds.json"
        stats = {"kinds_set": 0, "locales_set": 0, "unmatched_substance": 0, "unmatched_alias": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        for name, entries in payload.get("substances", {}).items():
            sid = self.substance_ids.get(normalise(name))
            if sid is None:
                stats["unmatched_substance"] += 1
                continue
            for entry in entries:
                row = self.cur.execute(
                    "SELECT rowid FROM aliases WHERE substance_id = ? AND alias_normalized = ?",
                    (sid, normalise(entry["alias"])),
                ).fetchone()
                if row is None:
                    # Expected for the wrong-molecule aliases the blocklist drops
                    # before insert — the classification and the blocklist agree.
                    stats["unmatched_alias"] += 1
                    continue
                self.cur.execute(
                    "UPDATE aliases SET kind = ?, locale = ?, authority = ? WHERE rowid = ?",
                    (entry["kind"], entry.get("locale"), entry.get("authority"), row[0]),
                )
                stats["kinds_set"] += 1
                if entry.get("locale"):
                    stats["locales_set"] += 1
                if entry.get("authority"):
                    stats["authorities_set"] = stats.get("authorities_set", 0) + 1
        return stats

    _BRAND_FAMILY_BLOCKLIST = frozenset(
        {
            "Ritalin",
        }
    )

    def collapse_brand_families(self) -> dict[str, int]:
        """Group brand aliases sharing a prefix into families for header dedup.

        "Adderall", "Adderall IR", "Adderall XR" all get brand_family='Adderall'.
        A naive prefix rule would wrongly merge Ritalin/Riphenidate, so pairs in
        _BRAND_FAMILY_BLOCKLIST are excluded.
        """
        brands = self.cur.execute(
            "SELECT rowid, substance_id, alias FROM aliases WHERE kind = 'brand'"
        ).fetchall()
        by_substance: dict[int, list[tuple[int, str]]] = {}
        for rowid, sid, alias in brands:
            by_substance.setdefault(sid, []).append((rowid, alias))

        stats = {"families_set": 0}
        for _sid, members in by_substance.items():
            names = sorted(members, key=lambda m: len(m[1]))
            assigned: dict[int, str] = {}
            for rowid, alias in names:
                for _, shorter in names:
                    if shorter == alias:
                        continue
                    if len(shorter) >= len(alias):
                        continue
                    if (
                        alias.lower().startswith(shorter.lower())
                        and shorter not in self._BRAND_FAMILY_BLOCKLIST
                        and alias not in self._BRAND_FAMILY_BLOCKLIST
                    ):
                        assigned[rowid] = shorter
                        break
            for rowid, alias in names:
                if rowid not in assigned:
                    family_members = [r for r, _ in names if assigned.get(r) == alias]
                    if family_members:
                        assigned[rowid] = alias
            for rowid, family in assigned.items():
                self.cur.execute(
                    "UPDATE aliases SET brand_family = ? WHERE rowid = ?",
                    (family, rowid),
                )
                stats["families_set"] += 1
        return stats

    def apply_drug_classes(self) -> dict[str, int]:
        """Write the normalized therapeutic subclass onto `substances`.

        Reads `data/curated/drug-classes.json`: a controlled vocabulary plus one
        assignment per substance. EXCLUDE means "sits in the Antidepressant
        category but is not an antidepressant" — mostly PIHKAL phenethylamines
        whose `SNDRI` tag describes a transporter-affinity guess rather than a
        therapeutic class — and is written as NULL, not as a class.
        """
        path = CURATED_DIR.parent / "drug-classes.json"
        stats = {"assigned": 0, "ambiguous": 0, "excluded": 0, "unmatched": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        valid = {v["code"] for v in payload.get("vocabulary", [])}
        for entry in payload.get("assignments", []):
            code = entry.get("class")
            if code not in valid:
                stats["unmatched"] += 1
                continue
            sid = self.substance_ids.get(normalise(entry["substance"]))
            if sid is None:
                row = self.cur.execute(
                    "SELECT substance_id FROM aliases WHERE alias_normalized = ?",
                    (normalise(entry["substance"]),),
                ).fetchone()
                sid = row[0] if row else None
            if sid is None:
                stats["unmatched"] += 1
                continue
            if code == "EXCLUDE":
                stats["excluded"] += 1
                continue
            ambiguous = 1 if entry.get("ambiguous") else 0
            self.cur.execute(
                "UPDATE substances SET drug_class = ?, drug_class_ambiguous = ? WHERE id = ?",
                (code, ambiguous, sid),
            )
            stats["assigned"] += 1
            stats["ambiguous"] += ambiguous
        return stats

    def populate_class_reference_compounds(self) -> dict[str, int]:
        """Fill `class_reference_compounds` from curated JSON."""
        path = CURATED_DIR.parent / "class-reference-compounds.json"
        stats = {"inserted": 0, "unmatched": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        for family, entries in payload.get("families", {}).items():
            for entry in entries:
                sid = self.substance_ids.get(normalise(entry["name"]))
                if sid is None:
                    stats["unmatched"] += 1
                    continue
                try:
                    self.cur.execute(
                        "INSERT INTO class_reference_compounds(family, substance_id, rank)"
                        " VALUES (?, ?, ?)",
                        (family, sid, entry.get("rank", 0)),
                    )
                    stats["inserted"] += 1
                except sqlite3.IntegrityError:
                    pass
        return stats

    def populate_class_representatives(self) -> dict[str, int]:
        """Fill `class_representatives` from curated JSON — one PK-complete stand-in
        per tolerance mechanism class.

        Resolved by name OR alias, because the recognizable name is often not the
        canonical one (MDA's canonical row is "3,4-Methylenedioxyamphetamine"). An
        unmatched class is counted, never fatal: the app treats a missing
        representative as "this class has no fallback"."""
        path = CURATED_DIR.parent / "class-representatives.json"
        stats = {"inserted": 0, "unmatched": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        for receptor_class, name in payload.get("representatives", {}).items():
            sid = index.get(normalise(name))
            if sid is None:
                stats["unmatched"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO class_representatives(receptor_class, substance_id)"
                " VALUES (?, ?)",
                (receptor_class, sid),
            )
            stats["inserted"] += 1
        return stats

    def ingest_opioid_mme(self) -> dict[str, int]:
        """Fill `opioid_mme` from curated JSON. Resolved by name OR alias.

        A row whose `convertibility` is not 'linear' must carry no factor, and a
        'linear' one must carry a factor: the whole point of the table is that the
        un-convertible opioids stay un-convertible, so a malformed row is refused
        rather than written with a NULL that reads as merely missing."""
        path = CURATED_DIR.parent / "opioid-mme.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        citation_id = self.cite(payload.get("citation"))
        for rank, entry in enumerate(payload.get("opioids", [])):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            convertibility = entry["convertibility"]
            factor = entry.get("mmePerMg")
            if (convertibility == "linear") != (factor is not None):
                print(
                    f"  opioid_mme: refusing {entry['substance']!r} — convertibility "
                    f"{convertibility!r} with mmePerMg {factor!r}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO opioid_mme"
                "(substance_id, source_id, mme_per_mg, convertibility, rank, citation_id, notes)"
                " VALUES (?, ?, ?, ?, ?, ?, ?)",
                (sid, source_id, factor, convertibility, rank, citation_id, entry.get("notes")),
            )
            stats["inserted"] += 1
        return stats

    def ingest_intrinsic_efficacy(self) -> dict[str, int]:
        """Fill `intrinsic_efficacy` from curated JSON. Resolved by name OR alias.

        Refuses anything outside (0, 1]: the column is a fraction of a full
        agonist's maximal activation, so a value above 1 is a supra-efficacious
        claim this engine has no meaning for, and 0 is an antagonist, which is not
        a tolerance-drive scalar at all."""
        path = CURATED_DIR.parent / "intrinsic-efficacy.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        citation_id = self.cite(payload.get("citation"))
        for entry in payload.get("substances", []):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            efficacy = to_float(entry.get("efficacy"))
            if efficacy is None or not (0 < efficacy <= 1):
                print(
                    f"  intrinsic_efficacy: refusing {entry['substance']!r} — "
                    f"efficacy {entry.get('efficacy')!r} outside (0, 1]",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO intrinsic_efficacy"
                "(substance_id, source_id, efficacy, citation_id, notes) VALUES (?, ?, ?, ?, ?)",
                (sid, source_id, efficacy, citation_id, entry.get("notes")),
            )
            stats["inserted"] += 1
        return stats

    def ingest_curated_half_lives(self) -> dict[str, int]:
        """Fill `half_lives` from the primary papers `halflife_from_primary.py` verified.

        Every row carries the sentence its number came from, so the claim can be
        re-checked against the paper without re-deriving how it was found. A row
        needs a citation: the whole reason this file exists rather than a
        transcription of DrugBank is that the number is attached to something a
        reader can chase, and one without a citation would be a bare number
        wearing a sourced row's clothes.

        A substance adjudicated as having no honest single half-life is refused
        here too — the audit rejected exactly this number, and letting it back in
        through a second door is how an adjudication silently stops meaning
        anything."""
        path = CURATED_DIR.parent / "half-lives.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        adjudications = json.loads((REPO / "data/curated/drugbank-adjudications.json").read_text())
        unresolvable = {
            normalise(entry["substance"])
            for entry in adjudications.get("half_life_unresolvable", [])
        }
        for entry in payload.get("entries", []):
            name = normalise(entry["substance"])
            sid = index.get(name)
            if sid is None:
                stats["unmatched"] += 1
                continue
            citation_id = self.cite(entry.get("citation"))
            minutes = to_float(entry.get("half_life_minutes"))
            if citation_id is None or not minutes or minutes <= 0 or name in unresolvable:
                print(
                    f"  half_lives: refusing {entry['substance']!r} — "
                    f"minutes {entry.get('half_life_minutes')!r}, "
                    f"citation {entry.get('citation')!r}"
                    f"{', adjudicated unresolvable' if name in unresolvable else ''}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            try:
                self.cur.execute(
                    "INSERT INTO half_lives(substance_id, source_id, half_life_minutes, notes,"
                    " citation_id) VALUES (?, ?, ?, ?, ?)",
                    (
                        sid,
                        self.source_ids["peer-review-primary"],
                        minutes,
                        entry.get("quote"),
                        citation_id,
                    ),
                )
                stats["inserted"] += 1
            except sqlite3.IntegrityError:
                pass
        return stats

    def ingest_prodrug_effective_halflives(self) -> dict[str, int]:
        """Give a true prodrug the felt-duration half-life of its active metabolite.

        A prodrug's own plasma half-life is the wrong number for an effects
        curve: heroin's diamorphine clears in minutes while what a person feels
        is 6-MAM and morphine, and lisdexamfetamine's 25-minute figure is the
        intact prodrug, not the dextroamphetamine it liberates. This applies the
        correction the mechanistic engine (`SubstanceModelDatabase.swift`) makes to
        the classic timeline, in the data, where it is cited and applies to every
        substance uniformly.

        `data/curated/prodrugs.json` names, per prodrug, the active metabolite and
        the number to use — either an explicit `half_life_minutes` with its own
        citation (for a metabolite Piru has no standalone row for, e.g.
        dextroamphetamine, which is a stereoisomer facet of Amphetamine), or a
        `via_substance` naming a catalog substance whose already-cited half-life
        is borrowed (heroin → Morphine), so the number is never copied twice.
        Written as a `piru-curated` row, which wins the source order, so it
        resolves ahead of the parent's measured plasma value; the plasma value
        stays in the table under its own source for anyone who wants it.

        Refuses a row it cannot both value and cite — a felt-duration half-life
        with no source is a guess wearing a curated row's clothes."""
        path = CURATED_DIR.parent / "prodrugs.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        curated = self.source_ids["piru-curated"]
        for entry in payload.get("entries", []):
            sid = index.get(normalise(entry["prodrug"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            minutes = to_float(entry.get("half_life_minutes"))
            citation_id = self.cite(entry.get("citation"))
            # `via_substance`: borrow the metabolite's own resolved half-life and
            # the citation it already carries. The number is not a new claim —
            # it is the metabolite's own value, shown exactly as the metabolite's
            # own row shows it — and the curated claim is the prodrug→metabolite
            # link (recorded here and in `metabolism`), so a borrowed value needs
            # no citation of its own. An explicit `half_life_minutes` is a new
            # number and still does.
            borrowed = False
            if minutes is None and entry.get("via_substance"):
                via_sid = index.get(normalise(entry["via_substance"]))
                if via_sid is not None:
                    row = self.cur.execute(
                        "SELECT h.half_life_minutes, h.citation_id FROM half_lives h "
                        "  JOIN sources s ON s.id = h.source_id "
                        " WHERE h.substance_id = ? AND h.half_life_minutes > 0 "
                        " ORDER BY s.default_priority ASC LIMIT 1",
                        (via_sid,),
                    ).fetchone()
                    if row:
                        minutes = to_float(row[0])
                        citation_id = citation_id or row[1]
                        borrowed = True
            if not minutes or minutes <= 0 or (citation_id is None and not borrowed):
                print(
                    f"  prodrugs: refusing {entry['prodrug']!r} — "
                    f"minutes {minutes!r}, citation {entry.get('citation')!r}, "
                    f"via {entry.get('via_substance')!r}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            metabolite = (
                entry.get("active_metabolite")
                or entry.get("via_substance")
                or "its active metabolite"
            )
            note = (
                f"Felt-duration half-life — {metabolite}, the active metabolite; "
                f"the prodrug's own plasma value is shorter and stays under its source. "
                f"{entry.get('note', '')}"
            ).strip()
            try:
                self.cur.execute(
                    "INSERT INTO half_lives(substance_id, source_id, half_life_minutes, notes,"
                    " citation_id) VALUES (?, ?, ?, ?, ?)",
                    (sid, curated, minutes, note, citation_id),
                )
                stats["inserted"] += 1
            except sqlite3.IntegrityError:
                # A piru-curated half_lives row already exists for this prodrug.
                self.cur.execute(
                    "UPDATE half_lives SET half_life_minutes = ?, notes = ?, citation_id = ? "
                    " WHERE substance_id = ? AND source_id = ?",
                    (minutes, note, citation_id, sid, curated),
                )
                stats["inserted"] += 1
        return stats

    def ingest_by_volume_dosing(self) -> dict[str, int]:
        """Fill `by_volume_dosing` + `drink_presets` from curated JSON. Resolved by
        name OR alias.

        A non-positive density or standard-unit mass is refused rather than
        written: both are divisors or multipliers in a conversion the app presents
        as exact, so a zero would silently turn every measured drink into 0 g (or
        into an infinity of standard drinks) with nothing on screen to notice."""
        path = CURATED_DIR.parent / "by-volume-dosing.json"
        stats = {"inserted": 0, "presets": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        for entry in payload.get("substances", []):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            density = entry.get("densityGramsPerML")
            standard_mass = entry.get("standardUnitMass")
            bad = [
                label
                for label, value in (("density", density), ("standardUnitMass", standard_mass))
                if value is not None and not value > 0
            ]
            if entry["concentrationKind"] == "percent_by_volume" and density is None:
                bad.append("density (required for percent_by_volume)")
            if bad:
                print(
                    f"  by_volume_dosing: refusing {entry['substance']!r} — {', '.join(bad)}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO by_volume_dosing"
                "(substance_id, source_id, concentration_kind, canonical_unit, density_g_per_ml,"
                " standard_unit_mass, standard_unit_label, standard_unit_citation_id, notes)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    source_id,
                    entry["concentrationKind"],
                    entry["canonicalUnit"],
                    density,
                    standard_mass,
                    entry.get("standardUnitLabel"),
                    self.cite(entry.get("standardUnitSource")),
                    entry.get("notes"),
                ),
            )
            stats["inserted"] += 1
            for rank, preset in enumerate(entry.get("presets", [])):
                if not (preset["volumeML"] > 0 and preset["defaultStrength"] > 0):
                    print(
                        f"  drink_presets: refusing {entry['substance']!r}/{preset['kind']!r}"
                        " — non-positive volume or strength",
                        file=sys.stderr,
                    )
                    stats["rejected"] += 1
                    continue
                self.cur.execute(
                    "INSERT OR REPLACE INTO drink_presets"
                    "(substance_id, source_id, kind, volume_ml, default_strength, rank)"
                    " VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        sid,
                        source_id,
                        preset["kind"],
                        preset["volumeML"],
                        preset["defaultStrength"],
                        rank,
                    ),
                )
                stats["presets"] += 1
        return stats

    def ingest_zero_order_kinetics(self) -> dict[str, int]:
        """Fill `zero_order_kinetics` from curated JSON. Resolved by name OR alias.

        Every parameter must be strictly positive. A zero or negative Vmax, ka or
        reference weight would leave the substance declared zero-order with a body
        content that never peaks and never clears — a flat line where the app has
        already committed to drawing a dose-scaled curve, which is worse than
        having no row at all."""
        path = CURATED_DIR.parent / "zero-order-kinetics.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        for entry in payload.get("substances", []):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            fields = ("vmaxMgPerMin", "vmaxReferenceWeightKg", "kaPerMin")
            bad = [f for f in fields if not entry.get(f, 0) > 0]
            if bad:
                print(
                    f"  zero_order_kinetics: refusing {entry['substance']!r} — "
                    f"non-positive {', '.join(bad)}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO zero_order_kinetics"
                "(substance_id, source_id, vmax_mg_per_min, vmax_reference_weight_kg,"
                " ka_per_min, citation_id, notes) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    source_id,
                    entry["vmaxMgPerMin"],
                    entry["vmaxReferenceWeightKg"],
                    entry["kaPerMin"],
                    self.cite(entry.get("citation")),
                    entry.get("notes"),
                ),
            )
            stats["inserted"] += 1
        return stats

    def ingest_food_effects(self) -> dict[str, int]:
        """Fill `food_effects` from curated JSON. Resolved by name OR alias.

        Only rows with a measured delay are stored: a source that says only "food
        delays absorption" leaves the substance on the generic delay rather than
        having a number invented for it. A negative delay is refused, since a meal
        cannot make the stomach empty sooner, so a negative figure is a transcription
        error rather than a finding."""
        path = CURATED_DIR.parent / "food-effects.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0, "generic": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]

        def insert(sid: int | None, entry: dict) -> None:
            product = entry.get("product")
            self.cur.execute(
                "INSERT OR REPLACE INTO food_effects"
                "(substance_id, product, source_id, tmax_delay_min, tmax_fasted_min,"
                " tmax_fed_min, cmax_ratio, auc_ratio, meal, citation_id, notes)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    product.strip().lower() if product else None,
                    source_id,
                    entry["tmaxDelayMin"],
                    entry.get("tmaxFastedMin"),
                    entry.get("tmaxFedMin"),
                    entry.get("cmaxRatio"),
                    entry.get("aucRatio"),
                    entry.get("meal"),
                    self.cite(entry.get("citation")),
                    entry.get("notes"),
                ),
            )

        generic = payload.get("generic")
        if generic and generic.get("tmaxDelayMin", 0) > 0 and generic.get("citation"):
            insert(None, generic)
            stats["generic"] = 1
        for entry in payload.get("substances", []):
            delay = entry.get("tmaxDelayMin")
            if delay is None:
                continue
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                print(f"  food_effects: no substance {entry['substance']!r}", file=sys.stderr)
                continue
            if delay < 0 or not entry.get("citation"):
                print(
                    f"  food_effects: refusing {entry['substance']!r} — "
                    "negative delay or no citation",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            insert(sid, entry)
            stats["inserted"] += 1
        return stats

    def populate_regional_names(self) -> dict[str, int]:
        """Fill `regional_names` from curated JSON. `alternateRegions` is either a
        literal list of ISO region codes or the name of a group declared in
        `_region_groups`, so the shared sets (the USAN countries, the British-spelling
        ones) are stated once."""
        path = CURATED_DIR.parent / "regional-names.json"
        stats = {"inserted": 0, "unmatched": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        groups = payload.get("_region_groups", {})
        index = self._alias_index()
        for entry in payload.get("names", []):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            regions = entry["alternateRegions"]
            if isinstance(regions, str):
                regions = groups[regions]
            self.cur.execute(
                "INSERT OR REPLACE INTO regional_names"
                "(substance_id, base_name, alternate_name, alternate_regions) VALUES (?, ?, ?, ?)",
                (sid, entry["base"], entry["alternate"], ",".join(regions)),
            )
            stats["inserted"] += 1
        return stats

    LOCALIZED_NAME_LANGS = ("es", "fr", "ja", "ko", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant")

    def populate_localized_names(self) -> dict[str, int]:
        """Fill `localized_names` from curated JSON.

        A substance carrying a curated `display_name` is skipped: that title
        outranks a localized one in the app, so the row would never show. Two
        entries resolving to one substance, or a name that is already another
        substance's canonical name, stop the build — either would put two rows
        with one title in the Library."""
        path = CURATED_DIR.parent / "localized-names.json"
        stats = {"inserted": 0, "unmatched": 0, "titled": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        titled = {
            row[0]
            for row in self.cur.execute("SELECT id FROM substances WHERE display_name IS NOT NULL")
        }
        claimed: dict[int, str] = {}
        for entry in payload.get("names", []):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                print(f"  localized-names: no substance {entry['substance']!r}", file=sys.stderr)
                continue
            if sid in claimed:
                raise SystemExit(
                    f"localized-names: {entry['substance']!r} and {claimed[sid]!r} name the same substance"
                )
            claimed[sid] = entry["substance"]
            if sid in titled:
                stats["titled"] += 1
                continue
            for lang in self.LOCALIZED_NAME_LANGS:
                name = entry.get(lang)
                if not name:
                    continue
                # "İ" lowercases to "i" plus a combining dot, which a typed "i"
                # would not match.
                key = normalise(name).replace("i\u0307", "i")
                owner = self.substance_ids.get(key)
                if owner is not None and owner != sid:
                    raise SystemExit(
                        f"localized-names: {lang} {name!r} for {entry['substance']!r} "
                        "is another substance's canonical name"
                    )
                self.cur.execute(
                    "INSERT INTO localized_names(substance_id, lang, name, name_normalized) VALUES (?, ?, ?, ?)",
                    (sid, lang, name, key),
                )
                stats["inserted"] += 1
        return stats

    def ingest_interaction_rules(self) -> dict[str, int]:
        """Fill `interaction_rules` exclusively from curated JSON.

        Every class-pair rule carries an evidence-adjudicated verdict authored
        in `data/curated/interaction-rules.json`.

        A rule whose two classes are the same pair written twice is refused
        rather than silently overwriting — the read side is a dict keyed on the
        sorted pair, so a duplicate would discard one verdict invisibly.
        """
        path = CURATED_DIR.parent / "interaction-rules.json"
        stats = {"inserted": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        seen: set[tuple[str, str]] = set()
        for rule in payload.get("rules", []):
            key = tuple(sorted((rule["classA"], rule["classB"])))
            if key in seen:
                print(
                    f"  interaction_rules: refusing duplicate pair {key[0]}|{key[1]}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            if rule["severity"] not in ("caution", "unsafe", "dangerous"):
                print(
                    f"  interaction_rules: refusing {key[0]}|{key[1]} — "
                    f"severity {rule['severity']!r}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            seen.add(key)
            # Written in sorted order so UNIQUE(class_a, class_b) rejects any
            # reversed duplicate pair.
            self.cur.execute(
                "INSERT INTO interaction_rules"
                "(class_a, class_b, severity, note, status, source_id, citation_id)"
                " VALUES (?, ?, ?, ?, NULL, ?, ?)",
                (
                    key[0],
                    key[1],
                    rule["severity"],
                    rule["note"],
                    source_id,
                    self.cite(rule.get("citation")),
                ),
            )
            stats["inserted"] += 1
        return stats

    def ingest_substance_interaction_classes(self) -> dict[str, int]:
        """Fill `substance_interaction_classes` from curated JSON.

        Names resolve to a substance by canonical name OR alias; `unlinked`
        counts the ones the catalog carries no substance for. Those still write a
        row keyed by their literal spelling, because a person can log a name the
        library does not have and the safety-relevant overrides are exactly
        those — but the count is reported so the list stays a work item rather
        than a silence.
        """
        path = CURATED_DIR.parent / "substance-interaction-classes.json"
        stats = {"inserted": 0, "unlinked": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        unlinked_names: list[str] = []
        for group in payload.get("groups", []):
            note = group.get("why")
            for name in group["names"]:
                key = normalise(name)
                sid = index.get(key)
                if sid is None:
                    stats["unlinked"] += 1
                    unlinked_names.append(name)
                for rank, drug_class in enumerate(group["classes"]):
                    self.cur.execute(
                        "INSERT OR REPLACE INTO substance_interaction_classes"
                        "(substance_id, name, drug_class, rank, note, source_id)"
                        " VALUES (?, ?, ?, ?, ?, ?)",
                        (sid, key, drug_class, rank, note, source_id),
                    )
                    stats["inserted"] += 1
        if unlinked_names:
            print(
                "  substance_interaction_classes: no catalog substance for "
                + ", ".join(sorted(unlinked_names)),
                file=sys.stderr,
            )
        return stats

    def ingest_category_interaction_classes(self) -> dict[str, int]:
        """Fill `category_interaction_classes` from curated JSON."""
        path = CURATED_DIR.parent / "category-interaction-classes.json"
        stats = {"inserted": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        for entry in payload.get("categories", []):
            self.cur.execute(
                "INSERT OR REPLACE INTO category_interaction_classes"
                "(category, drug_class, note) VALUES (?, ?, ?)",
                (entry["category"], entry["drugClass"], entry.get("why")),
            )
            stats["inserted"] += 1
        return stats

    def ingest_tolerance_modulation(self) -> dict[str, int]:
        """Fill `tolerance_modulation` from curated JSON.

        An edge with `muFactor` of exactly 1 is refused: it claims a modulation
        that does nothing, which reads on every later inspection as a real edge
        whose magnitude someone forgot to fill in.
        """
        path = CURATED_DIR.parent / "tolerance-modulation.json"
        stats = {"inserted": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        for edge in payload.get("edges", []):
            if edge["muFactor"] <= 0 or edge["muFactor"] == 1:
                print(
                    f"  tolerance_modulation: refusing {edge['modulatorClass']}→"
                    f"{edge['affectedClass']} — muFactor {edge['muFactor']}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO tolerance_modulation"
                "(modulator_class, affected_class, mu_factor, confidence, note,"
                " source_id, citation_id) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (
                    edge["modulatorClass"],
                    edge["affectedClass"],
                    edge["muFactor"],
                    edge["confidence"],
                    edge.get("note"),
                    source_id,
                    self.cite(edge.get("citation")),
                ),
            )
            stats["inserted"] += 1
        return stats

    def ingest_substance_flags(self) -> dict[str, int]:
        """Fill `substance_flags` from curated JSON. Resolved by name OR alias.

        Each flag carries its own evidence for the substance it is on: a
        ``citation`` that lands in ``substance_flags.citation_id``, or a
        ``reason_only`` sentence for the rows where no substance-specific source
        exists. ``uncited`` counts the second kind, which the ratchet in
        ``pipeline/build/tests/test_exception_sourcing.py`` holds to a
        shrink-only list."""
        path = CURATED_DIR.parent / "substance-flags.json"
        stats = {"inserted": 0, "unmatched": 0, "uncited": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids["piru-curated"]
        for name, flags in payload.get("substances", {}).items():
            sid = index.get(normalise(name))
            if sid is None:
                stats["unmatched"] += 1
                continue
            for flag, evidence in flags.items():
                citation = evidence.get("citation")
                # A row may rest on more than one paper. The column takes the
                # first; the curated file keeps the whole list, which is what
                # the sourcing test reads.
                if isinstance(citation, list):
                    citation = citation[0] if citation else None
                if not citation:
                    stats["uncited"] += 1
                self.cur.execute(
                    "INSERT OR REPLACE INTO substance_flags"
                    "(substance_id, flag, source_id, citation_id, notes) VALUES (?, ?, ?, ?, ?)",
                    (
                        sid,
                        flag,
                        source_id,
                        self.cite(citation),
                        evidence.get("note") or evidence.get("reason_only"),
                    ),
                )
                stats["inserted"] += 1
        return stats

    def ingest_prodrug_flags(self) -> dict[str, int]:
        """Flag every true prodrug in ``data/curated/prodrugs.json`` as ``prodrug``.

        The app's metabolic-modulation readout follows a flagged substance to its
        linked active metabolites' clearance enzymes: an inhibitor that slows
        dextroamphetamine's clearance raises what a person on lisdexamfetamine is
        exposed to (Vyvanse label §7.1), though lisdexamfetamine's own hydrolysis
        names no CYP. The list is the one curated set of true prodrugs, so a drug
        whose active metabolites only extend its own action (codeine, tramadol,
        diazepam) carries no flag. Only an entry with its own citation is flagged,
        and the citation ships with the row."""
        path = CURATED_DIR.parent / "prodrugs.json"
        stats = {"inserted": 0, "unmatched": 0, "uncited": 0}
        if not path.exists():
            return stats
        index = self._alias_index()
        source_id = self.source_ids["piru-curated"]
        for entry in json.loads(path.read_text()).get("entries", []):
            if not entry.get("citation"):
                stats["uncited"] += 1
                continue
            sid = index.get(normalise(entry["prodrug"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            metabolite = entry.get("active_metabolite") or entry.get("via_substance")
            self.cur.execute(
                "INSERT OR REPLACE INTO substance_flags"
                "(substance_id, flag, source_id, citation_id, notes) VALUES (?, ?, ?, ?, ?)",
                (
                    sid,
                    "prodrug",
                    source_id,
                    self.cite(entry["citation"]),
                    f"True prodrug; the active metabolite is {metabolite} (prodrugs.json).",
                ),
            )
            stats["inserted"] += 1
        return stats

    def ingest_category_mechanisms(self, path: Path) -> dict[str, int]:
        """Fill ``category_mechanisms`` + ``category_mechanism_bindings`` from the
        curated category-floor file, relocated from the iOS
        ``MechanismOfActionDatabase`` ``categoryData`` literal. Prose per
        (category, language); bindings per (category, target, action). No
        substance resolution and no citation — a floor is a category
        generalization, and the app composes it at runtime (the language choice
        is the reader's, not the build's)."""
        stats = {"prose": 0, "bindings": 0}
        if not path.exists():
            return stats
        doc = json.loads(path.read_text())
        for rec in doc.get("categories", []):
            cat = rec["category"]
            for lang, prose in (rec.get("prose") or {}).items():
                summary = (prose or {}).get("summary")
                description = (prose or {}).get("description")
                if not summary or not description:
                    print(
                        f"  WARNING: category-mechanisms {cat}/{lang} missing prose",
                        file=sys.stderr,
                    )
                    continue
                self.cur.execute(
                    "INSERT OR REPLACE INTO category_mechanisms"
                    "(category, language, summary, description) VALUES (?, ?, ?, ?)",
                    (cat, lang, summary, description),
                )
                stats["prose"] += 1
            for b in rec.get("bindings") or []:
                self.cur.execute(
                    "INSERT OR REPLACE INTO category_mechanism_bindings"
                    "(category, target, action, affinity_tier) VALUES (?, ?, ?, ?)",
                    (cat, b["target"], b["action"], int(b["affinity_tier"])),
                )
                stats["bindings"] += 1
        return stats

    def ingest_model_overrides(self, path: Path) -> dict[str, int]:
        """Fill ``model_overrides`` + ``model_alias`` from the curated
        model-override file. Keys are the engine's own fold names; each override
        names its catalog ``substance`` for the id cross-reference (NULL for an
        engine key the catalog has no substance for, e.g. BPAP). An override's
        ``isomers`` block becomes one complete row per stereo code: the parent's
        fields with the isomer's own over them. The ``inherits`` map is the
        PD-inheritance relation, kept entirely apart from the naming ``aliases``
        table; a value is a canonical key, or ``{"key", "isomer"}`` for a name
        that is one enantiomer of it.

        An isomer code the substance's fold family does not declare, an
        ``isomers`` entry with a field the table has no column for or one that
        changes nothing, or an ``inherits`` edge to a row that does not exist,
        is a curation error and fails the build."""
        stats = {
            "overrides": 0,
            "isomer_overrides": 0,
            "orphan_overrides": 0,
            "aliases": 0,
            "unmatched_donor": 0,
        }
        if not path.exists():
            return stats
        doc = json.loads(path.read_text())
        index = self._alias_index()
        declared_isomers = {
            normalise(family["parent"]): {v.get("isomer") for v in family.get("variants", [])}
            for family in collision_registry.fold_families()
        }
        overrides = doc.get("overrides", {})
        rows: set[tuple[str, str]] = set()
        for key, ov in overrides.items():
            sub = ov.get("substance")
            sid = index.get(normalise(sub)) if sub else None
            if sub and sid is None:
                print(
                    f"  WARNING: model-overrides '{key}' names unknown substance {sub!r}",
                    file=sys.stderr,
                )
            if sid is None:
                stats["orphan_overrides"] += 1
            parent = {field: value for field, value in ov.items() if field != "isomers"}
            self._insert_model_override(key, "", sid, parent)
            rows.add((key, ""))
            stats["overrides"] += 1
            for isomer, own in (ov.get("isomers") or {}).items():
                if isomer not in declared_isomers.get(normalise(sub or ""), set()):
                    raise SystemExit(
                        f"model-overrides: '{key}' isomer {isomer!r} is not a variant of "
                        f"{sub!r} in isomer-families.json"
                    )
                unknown = set(own) - self._MODEL_OVERRIDE_FIELDS
                if unknown:
                    raise SystemExit(
                        f"model-overrides: '{key}' isomer {isomer!r} sets {sorted(unknown)}, "
                        "which are not override fields"
                    )
                merged = {**parent, **own}
                if "receptor_affinities" in own:
                    merged["receptor_affinities"] = {
                        **(parent.get("receptor_affinities") or {}),
                        **own["receptor_affinities"],
                    }
                if not any(
                    merged.get(field) != parent.get(field) for field in own if field != "note"
                ):
                    raise SystemExit(
                        f"model-overrides: '{key}' isomer {isomer!r} changes no field of its parent"
                    )
                self._insert_model_override(key, isomer, sid, merged)
                rows.add((key, isomer))
                stats["isomer_overrides"] += 1
        for alias_key, target in doc.get("inherits", {}).items():
            if isinstance(target, str):
                canonical_key, isomer = target, ""
            else:
                canonical_key, isomer = target["key"], target.get("isomer", "")
            if (canonical_key, isomer) not in rows:
                raise SystemExit(
                    f"model-overrides: inherits '{alias_key}' -> "
                    f"({canonical_key!r}, {isomer!r}) names no override row"
                )
            donor = overrides[canonical_key].get("substance")
            did = index.get(normalise(donor)) if donor else None
            if donor and did is None:
                stats["unmatched_donor"] += 1
            self.cur.execute(
                "INSERT OR REPLACE INTO model_alias"
                "(alias_key, canonical_key, canonical_isomer, canonical_substance_id)"
                " VALUES (?, ?, ?, ?)",
                (alias_key, canonical_key, isomer, did),
            )
            stats["aliases"] += 1
        return stats

    # The fields an `isomers` entry may set: every curated override field but the
    # catalog cross-reference, which an enantiomer shares with its parent.
    _MODEL_OVERRIDE_FIELDS = frozenset(
        {
            "felt_half_life_minutes",
            "ka_per_hour",
            "reference_dose_mg",
            "deplete",
            "deplete_sert",
            "koff",
            "mu",
            "mu_eff",
            "c50_mu_nm",
            "gaba",
            "c50_gaba_nm",
            "alcohol_da",
            "wake_drive",
            "c50_wake_nm",
            "cae",
            "resp",
            "receptor_affinities",
            "active_mw",
            "freebase_fraction",
            "fu",
            "vdf_l",
            "t_lag_hours",
            "meal_lag_scale",
            "is_prodrug",
            "prodrug_lag_hours",
            "k_conv_per_hour",
            "c50_da_nm",
            "c50_sert_nm",
            "c50_cyp_nm",
            "w_dat",
            "w_net",
            "w_sert",
            "releaser",
            "km_mg_per_l",
            "vmax_mg_per_hour",
            "cyp_roles",
            "omega_cl",
            "omega_lag",
            "omega_ec50",
            "note",
        }
    )

    def _insert_model_override(self, key: str, isomer: str, sid: int | None, ov: dict) -> None:
        """Write one complete ``model_overrides`` row for ``(key, isomer)``."""
        rec = ov.get("receptor_affinities") or {}
        is_prodrug = ov.get("is_prodrug")
        releaser = ov.get("releaser")
        cyp_roles = ov.get("cyp_roles")
        cyp_roles_json = json.dumps(cyp_roles, separators=(",", ":")) if cyp_roles else None
        self.cur.execute(
            "INSERT OR REPLACE INTO model_overrides"
            "(model_key, isomer, substance_id, felt_half_life_minutes, ka_per_hour,"
            " reference_dose_mg, deplete, deplete_sert, koff, mu, mu_eff, c50_mu_nm,"
            " gaba, c50_gaba_nm, alcohol_da, wake_drive, c50_wake_nm, cae, resp,"
            " rec_h1, rec_a2, rec_a2_ag, rec_beta1, rec_2c, rec_2a, rec_d2,"
            " rec_a1_aden, rec_a2a_aden, rec_nachr, rec_cb1, rec_mel,"
            " active_mw, freebase_fraction, fu, vdf_l, t_lag_hours, meal_lag_scale,"
            " is_prodrug, prodrug_lag_hours, k_conv_per_hour,"
            " c50_da_nm, c50_sert_nm, c50_cyp_nm,"
            " w_dat, w_net, w_sert, releaser, km_mg_per_l, vmax_mg_per_hour, cyp_roles_json,"
            " omega_cl, omega_lag, omega_ec50, note)"
            " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,"
            "         ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,"
            "         ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,"
            "         ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                key,
                isomer,
                sid,
                to_float(ov.get("felt_half_life_minutes")),
                to_float(ov.get("ka_per_hour")),
                to_float(ov.get("reference_dose_mg")),
                to_float(ov.get("deplete")),
                to_float(ov.get("deplete_sert")),
                to_float(ov.get("koff")),
                to_float(ov.get("mu")),
                to_float(ov.get("mu_eff")),
                to_float(ov.get("c50_mu_nm")),
                to_float(ov.get("gaba")),
                to_float(ov.get("c50_gaba_nm")),
                to_float(ov.get("alcohol_da")),
                to_float(ov.get("wake_drive")),
                to_float(ov.get("c50_wake_nm")),
                to_float(ov.get("cae")),
                to_float(ov.get("resp")),
                to_float(rec.get("h1")),
                to_float(rec.get("a2")),
                to_float(rec.get("a2Ag")),
                to_float(rec.get("beta1")),
                to_float(rec.get("c2C")),
                to_float(rec.get("c2A")),
                to_float(rec.get("d2")),
                to_float(rec.get("a1Aden")),
                to_float(rec.get("a2aAden")),
                to_float(rec.get("nachr")),
                to_float(rec.get("cb1")),
                to_float(rec.get("melatonin")),
                to_float(ov.get("active_mw")),
                to_float(ov.get("freebase_fraction")),
                to_float(ov.get("fu")),
                to_float(ov.get("vdf_l")),
                to_float(ov.get("t_lag_hours")),
                to_float(ov.get("meal_lag_scale")),
                None if is_prodrug is None else int(bool(is_prodrug)),
                to_float(ov.get("prodrug_lag_hours")),
                to_float(ov.get("k_conv_per_hour")),
                to_float(ov.get("c50_da_nm")),
                to_float(ov.get("c50_sert_nm")),
                to_float(ov.get("c50_cyp_nm")),
                to_float(ov.get("w_dat")),
                to_float(ov.get("w_net")),
                to_float(ov.get("w_sert")),
                None if releaser is None else int(bool(releaser)),
                to_float(ov.get("km_mg_per_l")),
                to_float(ov.get("vmax_mg_per_hour")),
                cyp_roles_json,
                to_float(ov.get("omega_cl")),
                to_float(ov.get("omega_lag")),
                to_float(ov.get("omega_ec50")),
                ov.get("note"),
            ),
        )

    def ingest_class_warnings(self) -> dict[str, int]:
        """Fill `class_warnings` and its citation / exclusion tables from
        data/curated/class-warnings.json.

        Runs after class memberships are pruned and substance ids are final, so an
        exclusion resolves against the membership that ships. A declaration naming
        a class the build does not carry, or one without a citation, stops the
        build: a warning that silently fails to land is the defect this table
        exists to close. An exclusion naming a substance that is no longer a
        member is counted as stale; the pipeline test fails on it.
        """
        path = CURATED_DIR.parent / "class-warnings.json"
        stats = {"warnings": 0, "citations": 0, "exclusions": 0, "stale_exclusions": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids["piru-curated"]
        for entry in payload.get("declared", []):
            slug, kind = entry["class"], entry["kind"]
            row = self.cur.execute(
                "SELECT id FROM class_contexts WHERE slug = ?", (slug,)
            ).fetchone()
            if row is None:
                raise SystemExit(f"class-warnings.json: no class context '{slug}'")
            citations = [
                cid for cid in (self.cite(ref) for ref in entry.get("citations") or []) if cid
            ]
            if not citations:
                raise SystemExit(
                    f"class-warnings.json: '{slug}' / {kind} has no resolvable citation"
                )
            self.cur.execute(
                "INSERT INTO class_warnings(class_context_id, kind, basis, source_id) VALUES (?, ?, ?, ?)",
                (row[0], kind, entry["basis"], source_id),
            )
            warning_id = self.cur.lastrowid
            stats["warnings"] += 1
            for cid in dict.fromkeys(citations):
                self.cur.execute(
                    "INSERT INTO class_warning_citations(class_warning_id, citation_id) VALUES (?, ?)",
                    (warning_id, cid),
                )
                stats["citations"] += 1
            for excluded in entry.get("exclude") or []:
                sid = index.get(normalise(excluded["substance"]))
                member = (
                    sid is not None
                    and self.cur.execute(
                        "SELECT 1 FROM substance_classes WHERE substance_id = ? AND class_context_id = ?",
                        (sid, row[0]),
                    ).fetchone()
                )
                if not member:
                    stats["stale_exclusions"] += 1
                    continue
                self.cur.execute(
                    "INSERT INTO class_warning_exclusions(class_warning_id, substance_id, reason) VALUES (?, ?, ?)",
                    (warning_id, sid, excluded["reason"]),
                )
                stats["exclusions"] += 1
        return stats

    def ingest_enzyme_modulators(self) -> dict[str, int]:
        """Fill `enzyme_modulators` + its matcher rows from curated JSON.

        A modulator is identified by its own id, not by a substance: four of them
        name no substances row, and armodafinil's names resolve to Modafinil's.
        `substance_id` is therefore best-effort provenance and `unlinked` counts
        how many rules ride on the id alone — a number that is expected to be
        non-zero, unlike `unmatched` elsewhere.

        A row whose direction or strength is outside the vocabulary is refused
        rather than written: the readout renders the direction as a sentence
        ("raises the levels of"), so an unrecognised one would silently drop the
        modulator at read time instead of failing where it can be seen."""
        path = CURATED_DIR.parent / "enzyme-modulators.json"
        stats = {"inserted": 0, "matchers": 0, "unlinked": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        # File-level fallback; a rule that has grounded its own grading carries its own.
        default_citation_id = self.cite(payload.get("citation"))
        for rank, entry in enumerate(payload.get("modulators", [])):
            if (
                entry["origin"] not in {"substance", "context", "self"}
                or entry["direction"] not in {"inhibits", "induces"}
                or entry["strength"] not in {"weak", "moderate", "strong"}
            ):
                print(
                    f"  enzyme_modulators: refusing {entry['id']!r} — origin/direction/"
                    f"strength outside the vocabulary",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            sid = index.get(normalise(entry["id"]))
            if sid is None:
                stats["unlinked"] += 1
            self.cur.execute(
                "INSERT OR REPLACE INTO enzyme_modulators"
                "(modulator_id, substance_id, source_id, origin, enzyme, direction,"
                " strength, confidence, rank, display_name, user_note, citation_id, notes)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    entry["id"],
                    sid,
                    source_id,
                    entry["origin"],
                    entry["enzyme"],
                    entry["direction"],
                    entry["strength"],
                    entry["confidence"],
                    rank,
                    entry.get("display_name"),
                    entry.get("user_note"),
                    self.cite(entry.get("citation")) or default_citation_id,
                    entry.get("notes"),
                ),
            )
            stats["inserted"] += 1
            stats["matchers"] += self._write_matchers(
                "enzyme-modulator", entry["id"], 0, entry.get("matchers", []), index
            )
        return stats

    def ingest_combination_metabolites(self) -> dict[str, int]:
        """Fill `combination_metabolites` + its precursor matchers from curated JSON,
        then mark the `metabolism` rows those combinations explain.

        The marking pass is what keeps a combination-only species off the parent's
        own page, and it runs from this table rather than a hardcoded name list so
        a row can only be flagged conditional by a combination that exists. A
        combination whose species no metabolism row names flags nothing and is
        reported, because that is a coverage gap rather than a build error.

        A combination with fewer than two precursor slots is refused: with one
        slot the species is an ordinary metabolite of that drug and belongs in
        `metabolism`, where it would be simulated instead of merely disclosed."""
        path = CURATED_DIR.parent / "combination-metabolites.json"
        stats = {"inserted": 0, "matchers": 0, "flagged_rows": 0, "unflagged": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        for entry in payload.get("combinations", []):
            precursors = entry.get("precursors", [])
            if len(precursors) < 2 or any(not slot for slot in precursors):
                print(
                    f"  combination_metabolites: refusing {entry['id']!r} — needs at "
                    f"least two non-empty precursor slots",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            name = entry["metaboliteName"]
            self.cur.execute(
                "INSERT OR REPLACE INTO combination_metabolites"
                "(combination_id, metabolite_name, source_id, confidence, citation_id, notes)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (
                    entry["id"],
                    name,
                    source_id,
                    entry["confidence"],
                    self.cite(entry.get("citation")),
                    entry.get("notes"),
                ),
            )
            stats["inserted"] += 1
            for slot, matchers in enumerate(precursors):
                stats["matchers"] += self._write_matchers(
                    "combination-precursor", entry["id"], slot, matchers, index
                )
            # Whole-name comparison, never a substring: "dexmethylphenidate"
            # contains "ethylphenidate", so a LIKE would mark serdexmethylphenidate's
            # ordinary metabolite as a species that needs alcohol to form. The
            # trailing parenthetical a curator adds ("MDA (3,4-methylene...)") is
            # the only suffix allowed.
            wanted = name.lower()
            hits = [
                row_id
                for row_id, raw in self.cur.execute(
                    "SELECT id, metabolite_name FROM metabolism WHERE metabolite_name IS NOT NULL"
                ).fetchall()
                if raw.lower().split("(")[0].strip() == wanted
            ]
            self.cur.executemany(
                "UPDATE metabolism SET conditional_combination_id = ? WHERE id = ?",
                [(entry["id"], row_id) for row_id in hits],
            )
            if hits:
                stats["flagged_rows"] += len(hits)
            else:
                stats["unflagged"] += 1
                print(
                    f"  combination_metabolites: no metabolism row names {name!r} — "
                    f"the {entry['id']!r} guard rests on the combination table alone",
                    file=sys.stderr,
                )
        return stats

    def _write_matchers(
        self, relation: str, owner_id: str, slot: int, matchers: list[str], index: dict[str, int]
    ) -> int:
        """Write one participant's identifying names into `pharmacology_matchers`.
        `substance_id` is a cross-check, not a key — a matcher naming no compound
        (a context flag, a compound we do not carry) is written all the same."""
        written = 0
        for matcher in matchers:
            self.cur.execute(
                "INSERT OR REPLACE INTO pharmacology_matchers"
                "(relation, owner_id, slot, matcher, substance_id) VALUES (?, ?, ?, ?, ?)",
                (relation, owner_id, slot, matcher.lower(), index.get(normalise(matcher))),
            )
            written += 1
        return written

    def materialize_enzyme_interactions(self) -> dict[str, int]:
        """Cross-join CYP inhibitor/inducer tags × CYP substrate/prodrug tags
        into ``tag_enzyme_interactions``.

        Excludes pairs where the perpetrator is already covered by a curated
        ``enzyme_modulators`` row for the same enzyme — those carry richer copy
        and the app should prefer them.

        Called AFTER all tag ingestion and enzyme_modulators ingestion."""
        _ENZYME_PREFIXES = [
            "CYP2D6",
            "CYP3A4",
            "CYP1A2",
            "CYP2C19",
            "CYP2B6",
            "CYP2C9",
            "CYP2A6",
            "CYP2E1",
        ]

        curated_perpetrators: dict[str, set[str]] = {}
        for row in self.cur.execute(
            "SELECT substance_id, enzyme FROM enzyme_modulators WHERE substance_id IS NOT NULL"
        ).fetchall():
            curated_perpetrators.setdefault(row[0], set()).add(row[1].upper())

        inhibitors: list[tuple[int, str, str | None, str]] = []
        inducers: list[tuple[int, str, str | None, str]] = []
        substrates: list[tuple[int, str, str]] = []

        for row in self.cur.execute("SELECT substance_id, tag FROM tags").fetchall():
            sid, tag = row
            upper = tag.upper()
            for pfx in _ENZYME_PREFIXES:
                if (
                    upper.startswith(pfx + "-INHIBITOR")
                    or upper == pfx + "-MBI"
                    or upper.startswith(pfx + "-MECHANISM-BASED")
                ):
                    strength = None
                    if (
                        upper.endswith("-STRONG")
                        or upper.endswith("-MBI")
                        or "MECHANISM-BASED" in upper
                    ):
                        strength = "strong"
                    elif upper.endswith("-MODERATE"):
                        strength = "moderate"
                    elif upper.endswith("-WEAK"):
                        strength = "weak"
                    inhibitors.append((sid, pfx, strength, "inhibits"))
                    break
                if upper.startswith(pfx + "-INDUCER"):
                    strength = None
                    if upper.endswith("-STRONG"):
                        strength = "strong"
                    elif upper.endswith("-MODERATE"):
                        strength = "moderate"
                    elif upper.endswith("-WEAK"):
                        strength = "weak"
                    inducers.append((sid, pfx, strength, "induces"))
                    break
                if (
                    upper.startswith(pfx + "-SUBSTRATE")
                    or upper.startswith(pfx + "-PRODRUG")
                    or upper.startswith(pfx + "-BIOACTIVATION")
                ):
                    vtype = (
                        "prodrug"
                        if ("PRODRUG" in upper or "BIOACTIVATION" in upper)
                        else "substrate"
                    )
                    substrates.append((sid, pfx, vtype))
                    break

        perp_best: dict[tuple[int, str], tuple[str | None, str]] = {}
        for sid, enzyme, strength, direction in inhibitors + inducers:
            key = (sid, enzyme)
            rank = {"strong": 3, "moderate": 2, "weak": 1}.get(strength, 0)  # type: ignore[arg-type]
            existing = perp_best.get(key)
            if existing is None or rank > {"strong": 3, "moderate": 2, "weak": 1}.get(
                existing[0], 0
            ):  # type: ignore[arg-type]
                perp_best[key] = (strength, direction)

        inserted = 0
        for (perp_sid, enzyme), (strength, direction) in perp_best.items():
            if enzyme in curated_perpetrators.get(perp_sid, set()):
                continue
            for victim_sid, victim_enzyme, victim_type in substrates:
                if victim_enzyme != enzyme or victim_sid == perp_sid:
                    continue
                try:
                    self.cur.execute(
                        "INSERT OR IGNORE INTO tag_enzyme_interactions"
                        "(perpetrator_id, victim_id, enzyme, direction, strength, victim_type)"
                        " VALUES (?, ?, ?, ?, ?, ?)",
                        (perp_sid, victim_sid, enzyme, direction, strength, victim_type),
                    )
                    inserted += 1
                except sqlite3.IntegrityError:
                    pass

        return {"pairs": inserted, "perpetrators": len(perp_best), "substrates": len(substrates)}

    def ingest_withdrawal_bands(self) -> dict[str, int]:
        """Fill `withdrawal_timing_bands` and `withdrawal_acting_class` from one
        curated file, because they are one fact split in half: an acting class names
        a band, and a band the other half does not define is a broken screen.

        Two rules are enforced here rather than left to a reviewer. The bands must
        tile the half-life line — sorted by lower bound, the first starts at 0, each
        max meets the next min, and the last is unbounded — so no drug can fall
        between two bands. And a row is refused the file's citation unless it opts
        in: `citation: false` means the cited review does not support the row, and
        then `notes` must say what the review states instead. A band that quietly
        borrowed the citation would read as sourced on screen."""
        path = CURATED_DIR.parent / "withdrawal-bands.json"
        stats = {"bands": 0, "classes": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        citation_id = self.cite(payload.get("citation"))

        def row_citation(entry: dict) -> int | None:
            if entry.get("citation", True):
                return citation_id
            if not entry.get("notes"):
                raise ValueError(
                    f"withdrawal-bands.json: {entry!r} declines the citation without notes"
                )
            return None

        bands = sorted(payload.get("bands", []), key=lambda b: b["minHalfLifeMinutes"])
        lower = 0.0
        for index, band in enumerate(bands):
            upper = band.get("maxHalfLifeMinutes")
            is_last = index == len(bands) - 1
            if band["minHalfLifeMinutes"] != lower or (upper is None) != is_last:
                print(
                    f"  withdrawal_timing_bands: refusing {band['band']!r} — intervals "
                    f"must tile from 0 with only the last unbounded",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            # A window with no source is absent, not zero: `null` here reaches the
            # screen as nothing shown rather than as a number nobody can chase.
            onset_min, onset_max = band.get("onsetHours") or (None, None)
            peak_min, peak_max = band.get("peakHours") or (None, None)
            self.cur.execute(
                "INSERT OR REPLACE INTO withdrawal_timing_bands"
                "(band, min_half_life_minutes, max_half_life_minutes,"
                " onset_min_hours, onset_max_hours, peak_min_hours, peak_max_hours,"
                " source_id, citation_id, notes)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    band["band"],
                    lower,
                    upper,
                    onset_min,
                    onset_max,
                    peak_min,
                    peak_max,
                    source_id,
                    row_citation(band),
                    band.get("notes"),
                ),
            )
            stats["bands"] += 1
            lower = upper if upper is not None else lower

        known = {band["band"] for band in bands}
        index = self._alias_index()
        for entry in payload.get("actingClasses", []):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            if entry["band"] not in known:
                print(
                    f"  withdrawal_acting_class: refusing {entry['substance']!r} — "
                    f"no band named {entry['band']!r}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO withdrawal_acting_class"
                "(substance_id, source_id, band, citation_id, notes)"
                " VALUES (?, ?, ?, ?, ?)",
                (sid, source_id, entry["band"], row_citation(entry), entry.get("notes")),
            )
            stats["classes"] += 1
        return stats

    def ingest_taper_interventions(self) -> dict[str, int]:
        """Fill `taper_interventions` from curated JSON, in file order — the file's
        order is the screen's order, and the two verdict sections read as one
        ranking so a row moved between them keeps its place."""
        path = CURATED_DIR.parent / "taper-interventions.json"
        stats = {"inserted": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        citation_id = self.cite(payload.get("citation"))
        for rank, entry in enumerate(payload.get("interventions", [])):
            if entry["verdict"] not in {"supported", "not-supported"}:
                print(
                    f"  taper_interventions: refusing {entry['intervention']!r} — "
                    f"verdict {entry['verdict']!r}",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO taper_interventions"
                "(intervention, verdict, rank, sample_size, trial_count,"
                " source_id, citation_id, notes) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    entry["intervention"],
                    entry["verdict"],
                    rank,
                    entry.get("sampleSize"),
                    entry.get("trialCount"),
                    source_id,
                    citation_id,
                    entry.get("notes"),
                ),
            )
            stats["inserted"] += 1
        return stats

    def ingest_saturable_kinetics(self) -> dict[str, int]:
        """Fill `saturable_kinetics` from curated JSON. Resolved by name OR alias.

        A profile is either fully quantitative or fully qualitative: Km and Vmax
        must arrive together, and a Vmax must name its basis. A row carrying one
        without the other is refused rather than written, because the app decides
        whether to *draw a curve* off exactly that pair — a half-filled row would
        put a curve on screen with a constant nobody supplied."""
        path = CURATED_DIR.parent / "saturable-kinetics.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        for rank, entry in enumerate(payload.get("profiles", [])):
            sid = index.get(normalise(entry["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            km, vmax, basis = entry.get("kmMgPerL"), entry.get("vmax"), entry.get("vmaxBasis")
            if (km is None) != (vmax is None) or (vmax is None) != (basis is None):
                print(
                    f"  saturable_kinetics: refusing {entry['substance']!r} — "
                    f"km {km!r} / vmax {vmax!r} / basis {basis!r} must be present or absent together",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO saturable_kinetics"
                "(substance_id, source_id, mechanism, confidence, km_mg_per_l, vmax, vmax_basis,"
                " vd_l_per_kg, ka_per_min, half_life_min, rank, citation_id,"
                " citation_text, notes)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    sid,
                    source_id,
                    entry["mechanism"],
                    entry["confidence"],
                    km,
                    vmax,
                    basis,
                    entry.get("vdLPerKg"),
                    entry.get("kaPerMin"),
                    entry.get("halfLifeMin"),
                    rank,
                    self.cite(entry.get("citation")),
                    entry["citationText"],
                    entry.get("notes"),
                ),
            )
            stats["inserted"] += 1
        return stats

    def ingest_bioavailability_by_dose(self) -> dict[str, int]:
        """Fill `bioavailability_by_dose` from curated JSON. Resolved by name OR
        alias. Points are written in the order given and must ascend by dose —
        the app interpolates between neighbours, so an out-of-order series would
        silently return a bioavailability from the wrong segment."""
        path = CURATED_DIR.parent / "bioavailability-by-dose.json"
        stats = {"inserted": 0, "unmatched": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        index = self._alias_index()
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        for series in payload.get("series", []):
            sid = index.get(normalise(series["substance"]))
            if sid is None:
                stats["unmatched"] += 1
                continue
            points = series.get("points", [])
            doses = [p["doseMg"] for p in points]
            if doses != sorted(doses):
                print(
                    f"  bioavailability_by_dose: refusing {series['substance']!r} — "
                    f"doses {doses} are not ascending",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            citation_id = self.cite(series.get("citation"))
            for point in points:
                self.cur.execute(
                    "INSERT OR REPLACE INTO bioavailability_by_dose"
                    "(substance_id, source_id, route, dose_mg, dose_basis,"
                    " bioavailability_pct, citation_id, citation_text, notes)"
                    " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        sid,
                        source_id,
                        series["route"],
                        point["doseMg"],
                        series["doseBasis"],
                        point["bioavailabilityPct"],
                        citation_id,
                        series["citationText"],
                        series.get("notes"),
                    ),
                )
                stats["inserted"] += 1
        return stats

    def ingest_attenuation_bands(self) -> dict[str, int]:
        """Fill `attenuation_bands` from curated JSON. Keyed by transporter, so
        there is no substance to resolve. A band whose low bound is not below its
        high bound is refused: the app renders it as "30–80%", and an inverted or
        collapsed pair would read as a precision the evidence does not have."""
        path = CURATED_DIR.parent / "attenuation-bands.json"
        stats = {"inserted": 0, "rejected": 0}
        if not path.exists():
            return stats
        payload = json.loads(path.read_text())
        source_id = self.source_ids[payload.get("source", "piru-curated")]
        for band in payload.get("bands", []):
            low, high = band["reductionLow"], band["reductionHigh"]
            if not 0 < low < high <= 1:
                print(
                    f"  attenuation_bands: refusing {band['transporter']!r} — "
                    f"band {low}–{high} is not an ordered fraction in (0, 1]",
                    file=sys.stderr,
                )
                stats["rejected"] += 1
                continue
            self.cur.execute(
                "INSERT OR REPLACE INTO attenuation_bands"
                "(transporter, source_id, reduction_low, reduction_high, confidence,"
                " citation_id, notes) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (
                    band["transporter"],
                    source_id,
                    low,
                    high,
                    band["confidence"],
                    self.cite(band.get("citation")),
                    band.get("notes"),
                ),
            )
            stats["inserted"] += 1
        return stats

    def populate_active_ingredients(self) -> dict[str, int]:
        """Point each preparation at the molecule its pharmacology is measured on,
        from the `activeIngredient` field of its curated file.

        A post-pass because both sides must already be rows: the ingredient is
        resolved by name OR alias against everything in the DB. A preparation that
        names an ingredient the library does not carry is counted, never written —
        a dangling id would send every pharmacology read to nothing at all, which
        is worse than the preparation speaking for itself."""
        stats = {"inserted": 0, "unmatched": 0}
        index = self._alias_index()
        for name, ingredient in self._active_ingredients.items():
            sid = self.substance_ids.get(name)
            target = index.get(normalise(ingredient))
            if sid is None or target is None or sid == target:
                stats["unmatched"] += 1
                continue
            self.cur.execute(
                "UPDATE substances SET active_ingredient_substance_id = ? WHERE id = ?",
                (target, sid),
            )
            stats["inserted"] += 1
        return stats

    def derive_half_lives_from_pk(self) -> dict[str, int]:
        """Give a substance a `half_lives` row when its only half-life is sitting in
        `pk_routes`.

        The app resolves `Substance.halfLifeMinutes` from `half_lives` alone — it is
        what the duration card, the Also Active comparison and the benzodiazepine
        duration ladder all read. But the enrichment layer files its half-lives under
        per-route pharmacokinetics, so without this a substance with a measured value
        in `pk_routes` returns nil to every one of those surfaces. Lorazepam, temazepam,
        oxazepam, zopiclone, eszopiclone and nordazepam are such cases: the
        benzodiazepine class, whose *whole* comparative axis is duration.

        Preference order is oral, then the substance's own most-common route, then
        whatever exists — a half-life is a property of the molecule, not the route, but
        routes differ in how well it was measured and oral is the best-studied. Rows are
        attributed to the source that supplied the PK row, not invented as curated.
        """
        stats = {"derived": 0, "skipped_have_row": 0, "no_source": 0}
        rows = self.cur.execute(
            """
            SELECT p.substance_id, p.route, p.half_life_min, p.source_id, p.citation_id, p.rowid
              FROM pk_routes p
             WHERE p.half_life_min IS NOT NULL
               AND p.substance_id NOT IN (SELECT substance_id FROM half_lives)
            """
        ).fetchall()
        best: dict[int, tuple[float, int, int | None]] = {}
        for sid, route, minutes, source_id, citation_id, rowid in rows:
            # An enantiomer's t½ folded onto its racemic parent — usable as part
            # of that PK row, never as the parent's one published half-life.
            if rowid in self.isomer_pk_rowids:
                stats["skipped_isomer_fold"] = stats.get("skipped_isomer_fold", 0) + 1
                continue
            rank = 0 if (route or "").lower() == "oral" else 1
            current = best.get(sid)
            if current is None or rank < current[0]:
                best[sid] = (rank, minutes, source_id, citation_id)  # type: ignore[assignment]
        for sid, packed in best.items():
            _rank, minutes, source_id, citation_id = packed  # type: ignore[misc]
            if source_id is None:
                stats["no_source"] += 1
                continue
            try:
                self.cur.execute(
                    "INSERT INTO half_lives(substance_id, source_id, half_life_minutes, citation_id)"
                    " VALUES (?, ?, ?, ?)",
                    (sid, source_id, minutes, citation_id),
                )
                stats["derived"] += 1
            except sqlite3.IntegrityError:
                stats["skipped_have_row"] += 1
        return stats

    def annotate_alias_facets(self) -> dict[str, int]:
        """Stamp the isomer + release form facets onto the alias rows that name a
        resolved enantiomer/brand, so a resolver — and the once-only DoseEntry
        backfill — can recover the form from a logged string ("Focalin" →
        isomer='D'; "Esketamine"/"Spravato" → isomer='S'; "Concerta"/"Adderall XR"
        → release='XR'). Runs after the fold + chemnoise purge (so it annotates
        surviving aliases) and after uid assignment.

        Release (Stage B) is annotation-only — there is no substance fold to mirror,
        because extended-release products exist in the catalog solely as brand
        aliases of their parent, never as rows of their own. It is also identity-only:
        no source carries a distinct extended-release dose or duration, so the facet
        labels a form rather than keying a ladder. See release-families.json.

        Salt is deliberately NOT annotated here: normalise() strips salt suffixes
        ("Magnesium Citrate" → "magnesium"), so a salt-variant alias shares the
        base's normalized key and can't be tagged unambiguously — and it isn't
        needed, since DoseEntry stores `saltForm` as a scalar directly. Release has
        no such problem: normalise() leaves "xr"/"extended-release" intact, so
        "adderall xr" stays distinct from the base "adderall"."""
        iso = 0
        # Isomer: exact variant/brand name → code. Also retained as a lookup so a
        # release-bearing spelling of the same brand can inherit it below.
        iso_by_alias: dict[tuple[int, str], str] = {}
        for fam in collision_registry.fold_families():
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (fam["parent"],)
            ).fetchone()
            if prow is None:
                continue
            for v in fam["variants"]:
                code = self._isomer_code(v["isomer"])
                # `synonyms` carries the non-brand spellings of the same enantiomer —
                # the INN ("Levmetamfetamine"), the chemical name ("S-(+)-amphetamine",
                # "d-threo-methylphenidate") and the odd historical one
                # ("l-desoxyephedrine"). They are annotated exactly like the variant
                # name but deliberately excluded from the brand-kind seeding below:
                # an INN is not a brand, and ranking it as one would let the subtitle
                # lead with a name nobody markets.
                for nm in (v["name"], *(v.get("synonyms") or []), *(v.get("brands") or [])):
                    iso_by_alias[(prow[0], normalise(nm))] = code
                    cur = self.cur.execute(
                        "UPDATE aliases SET isomer=? WHERE substance_id=? AND alias_normalized=?",
                        (code, prow[0], normalise(nm)),
                    )
                    iso += cur.rowcount

        rel, cross = 0, 0
        for rowid, sid, alias, alias_iso in self.cur.execute(
            "SELECT rowid, substance_id, alias, isomer FROM aliases"
        ).fetchall():
            code = self._detect_release(alias)
            if code is None:
                continue
            self.cur.execute("UPDATE aliases SET release_form=? WHERE rowid=?", (code, rowid))
            rel += 1
            # Cross-axis (the Focalin XR case). "Focalin XR" normalizes to
            # "focalin xr", which the isomer pass above never matched — so without
            # this it would be tagged release=XR but isomer NULL, asserting that
            # Focalin XR is *racemic* methylphenidate XR. It is the D-enantiomer.
            # Recover the isomer from the alias's release-stripped base name.
            if alias_iso is None:
                inherited = iso_by_alias.get((sid, self._release_stripped_norm(alias)))
                if inherited:
                    self.cur.execute(
                        "UPDATE aliases SET isomer=? WHERE rowid=?", (inherited, rowid)
                    )
                    iso += 1
                    cross += 1

        # Name provenance: tag the marketed brand names so display can lead
        # with the word people recognize instead of the alphabetically-first
        # synonym. Seeded from the brand lists the form axes already enumerate
        # (release XR brands, isomer-variant brands) plus curated flagship base
        # brands (brands.json) — every other alias stays NULL. `kind` drives no
        # fold, no facet, no dose: it is a display-ordering hint only.
        # Three tiers so the subtitle leads with the names people know. Form-map
        # brands (release/isomer products the pipeline already enumerates) rank 2;
        # the curated entries (brands.json) rank 0 for the flagship base brand and
        # 1 for a well-known second brand, seeded second so a brand in both ends
        # at its curated rank.
        form_brands: list[tuple[str, str]] = []
        for b in self._release_registry.get("brands", []):
            form_brands.append((b["parent"], b["brand"]))
        for fam in collision_registry.fold_families():
            for v in fam["variants"]:
                for nm in v.get("brands") or []:
                    form_brands.append((fam["parent"], nm))
        # A brands.json entry defaults to the flagship rank 0 but may opt down to 1
        # (Concerta — the second name people know for Methylphenidate, ahead of
        # the form-map crowd but never leading Ritalin).
        flagship_brands = [
            (b["parent"], b["brand"], b.get("rank", 0)) for b in collision_registry.brand_registry()
        ]

        brand = 0
        for parent, name in form_brands:
            brand += self.cur.execute(
                "UPDATE aliases SET kind='brand', brand_rank=2 WHERE alias_normalized=? AND substance_id="
                "(SELECT id FROM substances WHERE canonical_name=?)"
                " AND kind IS NOT 'distinct_substance'",
                (normalise(name), parent),
            ).rowcount
        brand_missing = []
        for parent, name, rank in flagship_brands:
            cur = self.cur.execute(
                "UPDATE aliases SET kind='brand', brand_rank=? WHERE alias_normalized=? AND substance_id="
                "(SELECT id FROM substances WHERE canonical_name=?)"
                " AND kind IS NOT 'distinct_substance'",
                (rank, normalise(name), parent),
            )
            if cur.rowcount:
                brand += cur.rowcount
            else:
                brand_missing.append(f"{name} ({parent})")
        if brand_missing:
            print(
                f"  brand-kind seeding: {len(brand_missing)} curated brand(s) matched no "
                f"alias of their parent: {', '.join(brand_missing)}",
                file=sys.stderr,
            )

        # A curated brand names one parent, so the same name as an alias of any
        # other substance is a second answer to "what is Adderall XR?" — the
        # Pyrls stub Dextroamphetamine-Amphetamine carried Adderall and Adderall
        # XR beside Amphetamine's own. Only the parent keeps it. A brand two
        # curated entries give different parents is left alone.
        parents_of: dict[str, set[str]] = defaultdict(set)
        for parent, name in form_brands:
            parents_of[normalise(name)].add(parent)
        for parent, name, _rank in flagship_brands:
            parents_of[normalise(name)].add(parent)
        stray_brand_aliases = 0
        for key, parents in parents_of.items():
            if len(parents) != 1:
                continue
            (parent,) = parents
            stray_brand_aliases += self.cur.execute(
                "DELETE FROM aliases WHERE alias_normalized=? AND substance_id IN "
                "(SELECT id FROM substances WHERE canonical_name != ?) "
                "AND EXISTS (SELECT 1 FROM aliases p JOIN substances s ON s.id=p.substance_id "
                "WHERE p.alias_normalized=? AND s.canonical_name=?)",
                (key, parent, key, parent),
            ).rowcount

        # Coverage gate: a curated tokenless brand that matches no alias of its
        # stated parent is drift (renamed/purged alias, or a typo) — the override
        # would silently never fire. Report rather than fail: the catalog legitimately
        # varies by which sources were available at build time.
        missing = []
        for brand_row in self._release_registry.get("brands", []):
            hit = self.cur.execute(
                "SELECT 1 FROM aliases a JOIN substances s ON s.id=a.substance_id "
                "WHERE a.alias_normalized=? AND s.canonical_name=? LIMIT 1",
                (normalise(brand_row["brand"]), brand_row["parent"]),
            ).fetchone()
            if not hit:
                missing.append(f"{brand_row['brand']} ({brand_row['parent']})")
        if missing:
            print(
                f"  release brand overrides: {len(missing)} curated brand(s) matched no "
                f"alias of their parent: {', '.join(missing)}",
                file=sys.stderr,
            )
        return {
            "isomer_aliases": iso,
            "release_aliases": rel,
            "cross_axis_isomer": cross,
            "release_brands_unmatched": len(missing),
            "brand_kind_aliases": brand,
            "brand_kind_unmatched": len(brand_missing),
            "stray_brand_aliases_removed": stray_brand_aliases,
        }

    def build_product_strengths(self) -> dict[str, int]:
        """Load per-product fixed strengths (product-strengths.json) into
        `product_strengths` — the strengths a branded medication ships in, so a
        logged brand can be logged as a *pill* (tap 36 mg) rather than typed mg.
        Display/entry only: it selects the dose amount, nothing else.

        Keyed by a plain lowercased product name, deliberately NOT normalise():
        normalise() strips release/salt suffixes, so it would collapse
        'Ritalin LA' onto 'Ritalin' — but those are different products with
        different strengths. The `substance_id` ties a product to its parent for
        the coverage gate (a product whose parent substance is absent is dead
        data — skipped and reported, not failed, since availability varies)."""
        inserted, missing_parent = 0, []
        for row in collision_registry.product_strengths_registry():
            parent, product = row["parent"], row["product"]
            form = row.get("form", "tablet")
            strengths = row.get("strengths_mg") or []
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (parent,)
            ).fetchone()
            if prow is None:
                missing_parent.append(f"{product} ({parent})")
                continue
            csv = ",".join(format(float(s), "g") for s in strengths)
            self.cur.execute(
                "INSERT OR REPLACE INTO product_strengths "
                "(product_normalized, product, substance_id, form, strengths_mg) "
                "VALUES (?,?,?,?,?)",
                (product.lower().strip(), product, prow[0], form, csv),
            )
            inserted += 1
        if missing_parent:
            print(
                f"  product strengths: {len(missing_parent)} product(s) whose parent "
                f"substance is absent, skipped: {', '.join(missing_parent)}",
                file=sys.stderr,
            )
        return {
            "product_strengths": inserted,
            "product_strengths_missing_parent": len(missing_parent),
        }

    def build_product_codes(self) -> dict[str, int]:
        """Load the barcode registry snapshots (PRODUCT_CODE_SNAPSHOTS) into
        `coded_products` + `product_codes`.

        Each registry product names its active ingredient in its own idiom
        ("Methylphenidate hydrochloride", "CHLORHYDRATE DE MÉTHYLPHÉNIDATE");
        both fold to the same key (product_codes.name_keys) and are resolved
        against the built catalog's canonical names first, then its aliases,
        preferring a non-stub owner — the fetcher's snapshot filter only kept
        the file small, this is the authoritative mapping. A product whose name
        no longer resolves is skipped and counted, never failed: registries and
        the catalog drift independently."""
        # Folded key → substance id. Canonical names win over aliases; among
        # alias owners a substance with data wins over a stub.
        by_key: dict[str, int] = {}
        stub_ids = {r[0] for r in self.cur.execute("SELECT id FROM substances WHERE is_stub = 1")}
        alias_rows = self.cur.execute("SELECT substance_id, alias FROM aliases").fetchall()
        for sid, alias in alias_rows:
            for key in product_code_keys.name_keys(alias):
                if len(key) < 4:
                    continue
                current = by_key.get(key)
                if current is None or (current in stub_ids and sid not in stub_ids):
                    by_key[key] = sid
        for sid, name in self.cur.execute("SELECT id, canonical_name FROM substances"):
            for key in product_code_keys.name_keys(name):
                if len(key) >= 4:
                    by_key[key] = sid
        # The default form's PSID, not FAMILY-alone: an enantiomer kept as its own
        # row (Levetiracetam, `-S-`) shares a FAMILY with its racemate.
        default_psids = dict(
            self.cur.execute(
                "SELECT substance_id, psid FROM substance_forms WHERE is_default = 1"
            ).fetchall()
        )

        def resolve(name: str) -> int | None:
            for key in product_code_keys.name_keys(name):
                sid = by_key.get(key)
                if sid is not None:
                    return sid
            return None

        products = codes = unresolved = duplicate_codes = 0
        unresolved_names: Counter[str] = Counter()
        # One row per distinct product: repackagers relist the same
        # brand/strength/form under their own NDCs, and their packages all join
        # the first row. This also keeps every row distinct, which the dedupe
        # pass requires — it would otherwise delete a twin from under its codes.
        product_ids: dict[tuple, int] = {}
        for source, country, path in PRODUCT_CODE_SNAPSHOTS:
            if not path.exists():
                print(
                    f"  product codes: {path.relative_to(REPO)} missing — {source} skipped",
                    file=sys.stderr,
                )
                continue
            for row in json.loads(path.read_text(encoding="utf-8")):
                if source == "openfda-ndc":
                    name = row["generic"]
                    packages = [
                        (product_code_keys.gtin14_from_ndc(ndc), "ndc", count, unit)
                        for ndc, count, unit in row["packages"]
                    ] + [(upc, "upc", None, None) for upc in row.get("upc", [])]
                else:
                    name = row["substance"]
                    packages = [
                        (product_code_keys.gtin14_from_ean(cip13), "cip13", count, unit)
                        for cip13, count, unit in row["presentations"]
                    ]
                    if not row.get("brand"):
                        # "RITALINE 10 mg, comprimé sécable" → "RITALINE"
                        row["brand"] = (
                            re.split(r"\s+\d|,", row["name"], maxsplit=1)[0].strip().title()
                        )
                sid = resolve(name)
                if sid is None:
                    unresolved += 1
                    unresolved_names[name] += 1
                    continue
                values = (
                    sid,
                    default_psids.get(sid),
                    row.get("brand"),
                    # BDPM composition cells carry stray HTML ("<p>5,45 mg").
                    re.sub(r"<[^>]+>", "", row.get("strength") or "").strip() or None,
                    row.get("form"),
                    row.get("route"),
                    country,
                    source,
                )
                product_id = product_ids.get(values)
                if product_id is None:
                    self.cur.execute(
                        "INSERT INTO coded_products "
                        "(substance_id, psid, brand, strength, form, route, country, source) "
                        "VALUES (?,?,?,?,?,?,?,?)",
                        values,
                    )
                    product_id = self.cur.lastrowid
                    product_ids[values] = product_id
                    products += 1
                for gtin, kind, count, unit in packages:
                    if not gtin or int(gtin) < 100000:
                        continue
                    inserted = self.cur.execute(
                        "INSERT OR IGNORE INTO product_codes (code, code_kind, product_id, pack_count, pack_unit) "
                        "VALUES (?,?,?,?,?)",
                        (int(gtin), kind, product_id, count, unit),
                    ).rowcount
                    codes += inserted
                    duplicate_codes += 1 - inserted
        if unresolved:
            top = ", ".join(f"{n} ×{c}" for n, c in unresolved_names.most_common(8))
            print(
                f"  product codes: {unresolved} product(s) whose active no longer resolves, skipped: {top}",
                file=sys.stderr,
            )
        return {
            "coded_products": products,
            "product_codes": codes,
            "product_codes_duplicate": duplicate_codes,
            "product_codes_unresolved": unresolved,
        }

    def build_product_durations(self) -> dict[str, int]:
        """Load per-product duration-of-effect envelopes (product-durations.json)
        into `product_durations`, so an extended-release brand draws a curve of the
        labeled length rather than its parent's IR curve.

        Same keying discipline as build_product_strengths(): a plain lowercased
        product name, deliberately NOT normalise() (so 'Ritalin LA' stays distinct
        from 'Ritalin'), with `substance_id` tying the product to its parent for the
        coverage gate (a product whose parent is absent is dead data — skipped and
        reported, not failed). Phases are read in minutes; an omitted phase is
        stored NULL and the app leaves it out of the profile."""
        phases = ["onset", "comeup", "peak", "offset", "afterglow", "total"]
        inserted, missing_parent = 0, []
        for row in collision_registry.product_durations_registry():
            parent, product = row["parent"], row["product"]
            route = row.get("route", "oral")
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (parent,)
            ).fetchone()
            if prow is None:
                missing_parent.append(f"{product} ({parent})")
                continue
            dur = row.get("duration", {})
            values = [product.lower().strip(), product, prow[0], route]
            for phase in phases:
                p = dur.get(phase) or {}
                values.append(p.get("min"))
                values.append(p.get("max"))
            cols = "product_normalized, product, substance_id, route, " + ", ".join(
                f"{phase}_min, {phase}_max" for phase in phases
            )
            placeholders = ",".join(["?"] * len(values))
            self.cur.execute(
                f"INSERT OR REPLACE INTO product_durations ({cols}) VALUES ({placeholders})",
                values,
            )
            inserted += 1
        if missing_parent:
            print(
                f"  product durations: {len(missing_parent)} product(s) whose parent "
                f"substance is absent, skipped: {', '.join(missing_parent)}",
                file=sys.stderr,
            )
        return {
            "product_durations": inserted,
            "product_durations_missing_parent": len(missing_parent),
        }

    def build_product_release(self) -> dict[str, int]:
        """Load per-product drug-release profiles (product-release.json) into
        `product_release`, one row per input, so an extended-release product's body
        load follows its real release (an immediate overcoat plus an osmotic core,
        two bead populations hours apart) rather than one absorption rate.

        Same keying and coverage discipline as build_product_durations(). A product
        whose fractions do not sum to 1 (within 0.01), an input lacking the field
        its kind needs, an `absorption_half_life_min` on anything but a
        first-order input without a Tmax, or a `relative_bioavailability` without
        its quoted source, is a curation error and fails the build."""
        inserted, missing_parent = 0, []
        for row in collision_registry.product_release_registry():
            parent, product = row["parent"], row["product"]
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (parent,)
            ).fetchone()
            if prow is None:
                missing_parent.append(f"{product} ({parent})")
                continue
            inputs = row.get("inputs", [])
            total = sum(i["fraction"] for i in inputs)
            if not inputs or abs(total - 1) > 0.01:
                raise ValueError(f"product-release.json: {product} fractions sum to {total}, not 1")
            bioavailability = row.get("relative_bioavailability", 1)
            if not 0 < bioavailability <= 1.5:
                raise ValueError(
                    f"product-release.json: {product} relative_bioavailability "
                    f"{bioavailability} is outside (0, 1.5]"
                )
            if "relative_bioavailability" in row and not (row.get("sources") or {}).get(
                "relative_bioavailability"
            ):
                raise ValueError(
                    f"product-release.json: {product} gives relative_bioavailability "
                    "without quoting its source in sources.relative_bioavailability"
                )
            for index, item in enumerate(inputs):
                kind = item["kind"]
                if kind not in ("first_order", "zero_order"):
                    raise ValueError(
                        f"product-release.json: {product} input {index} has unknown kind {kind!r}"
                    )
                if kind == "zero_order" and not item.get("duration_min"):
                    raise ValueError(
                        f"product-release.json: {product} input {index} is zero_order "
                        "without duration_min"
                    )
                absorption_half_life = item.get("absorption_half_life_min")
                if absorption_half_life is not None and (
                    kind != "first_order"
                    or item.get("tmax_min") is not None
                    or absorption_half_life <= 0
                ):
                    raise ValueError(
                        f"product-release.json: {product} input {index} gives "
                        "absorption_half_life_min, which needs a first_order input with "
                        "no tmax_min and a positive value"
                    )
                self.cur.execute(
                    "INSERT OR REPLACE INTO product_release (product_normalized, input_index, "
                    "product, substance_id, fraction, kind, lag_min, tmax_min, duration_min, "
                    "absorption_half_life_min, relative_bioavailability) "
                    "VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        product.lower().strip(),
                        index,
                        product,
                        prow[0],
                        item["fraction"],
                        kind,
                        item.get("lag_min") or 0,
                        item.get("tmax_min"),
                        item.get("duration_min"),
                        absorption_half_life,
                        bioavailability,
                    ),
                )
            inserted += 1
        if missing_parent:
            print(
                f"  product release: {len(missing_parent)} product(s) whose parent "
                f"substance is absent, skipped: {', '.join(missing_parent)}",
                file=sys.stderr,
            )
        return {
            "product_release": inserted,
            "product_release_missing_parent": len(missing_parent),
        }

    def build_product_effect_course(self) -> dict[str, int]:
        """Load per-product measured effect time courses (product-effect-course.json)
        into `product_effect_course`, one row per point, so a dose logged under the
        product draws the effect a classroom study measured hour by hour rather than
        the one-hump envelope of its labeled duration.

        Same keying and coverage discipline as build_product_durations(). A course
        whose points are out of order, lack the dose-time point of no effect, carry
        an effect outside 0–1, or never reach 1 at their peak is a curation error
        and fails the build, as is a course for a product with no duration envelope
        (the curve leaves along the envelope past the last point)."""
        enveloped = {
            row["product"].lower().strip()
            for row in collision_registry.product_durations_registry()
        }
        inserted, missing_parent = 0, []
        for row in collision_registry.product_effect_course_registry():
            parent, product = row["parent"], row["product"]
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (parent,)
            ).fetchone()
            if prow is None:
                missing_parent.append(f"{product} ({parent})")
                continue
            if product.lower().strip() not in enveloped:
                raise ValueError(
                    f"product-effect-course.json: {product} has no envelope in "
                    "product-durations.json"
                )
            points = row.get("points", [])
            hours = [p["hours"] for p in points]
            effects = [p["effect"] for p in points]
            if len(points) < 3 or hours[0] != 0 or effects[0] != 0:
                raise ValueError(
                    f"product-effect-course.json: {product} needs a point of no effect "
                    "at hour 0 and at least two measured points"
                )
            if any(b <= a for a, b in itertools.pairwise(hours)):
                raise ValueError(f"product-effect-course.json: {product} hours are not increasing")
            if any(not 0 <= e <= 1 for e in effects) or max(effects) != 1:
                raise ValueError(
                    f"product-effect-course.json: {product} effects must lie in 0–1 and peak at 1"
                )
            for index, (hour, effect) in enumerate(zip(hours, effects, strict=True)):
                self.cur.execute(
                    "INSERT OR REPLACE INTO product_effect_course (product_normalized, "
                    "point_index, product, substance_id, minutes, effect) VALUES (?,?,?,?,?,?)",
                    (product.lower().strip(), index, product, prow[0], hour * 60, effect),
                )
            inserted += 1
        if missing_parent:
            print(
                f"  product effect course: {len(missing_parent)} product(s) whose parent "
                f"substance is absent, skipped: {', '.join(missing_parent)}",
                file=sys.stderr,
            )
        return {
            "product_effect_course": inserted,
            "product_effect_course_missing_parent": len(missing_parent),
        }

    def build_ester_pk(self) -> dict[str, int]:
        """Load depot PK parameters for injectable hormone esters (ester_pk/*.json)
        into `ester_pk`, so the Injection Levels tool can draw a serum-level curve.

        Same coverage discipline as build_product_strengths(): each ester's `parent`
        must resolve to a substance (an ester whose parent is absent is dead data —
        skipped and reported, not failed). `parent_uid` is stored so a logged IM/SC
        dose can be matched to its ester family."""
        inserted, missing_parent = 0, []
        uids = dict(self.cur.execute("SELECT id, substance_uid FROM substances").fetchall())
        for row in collision_registry.ester_pk_registry():
            parent = row["parent"]
            prow = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name=?", (parent,)
            ).fetchone()
            if prow is None:
                missing_parent.append(f"{row['ester_id']} ({parent})")
                continue
            # A catalog-only ester (undecylate) ships without rate constants — real,
            # loggable, but with no validated curve to draw. `modelable` records that;
            # the four rates go in as NULL rather than a fabricated fit.
            modelable = row.get("modelable", True)
            rates = (
                (float(row["d"]), float(row["k1"]), float(row["k2"]), float(row["k3"]))
                if modelable
                else (None, None, None, None)
            )
            self.cur.execute(
                "INSERT OR REPLACE INTO ester_pk "
                "(ester_id, analyte, parent, substance_id, parent_uid, ester_label, "
                "modelable, d, k1, k2, k3, confidence, provenance, routes, caution) "
                "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (
                    row["ester_id"],
                    row["analyte"],
                    parent,
                    prow[0],
                    uids.get(prow[0]),
                    row["ester_label"],
                    1 if modelable else 0,
                    *rates,
                    row["confidence"],
                    row["provenance"],
                    json.dumps(row.get("routes", ["IM"])),
                    row.get("caution"),
                ),
            )
            inserted += 1
            # Make the ester searchable: "Estradiol Valerate" resolves to Estradiol
            # with the ester on the salt_form facet, so a search stages the dose with
            # the ester pre-selected — mirroring how a brand alias carries
            # release_form. Ester suffixes are not stripped by normalise(), so the
            # alias stays distinct from the base ("estradiol valerate" ≠ "estradiol").
            ester_alias = f"{parent} {row['ester_label']}"
            self._add_alias(prow[0], ester_alias, None)
            self.cur.execute(
                "UPDATE aliases SET salt_form=? WHERE substance_id=? AND lower(alias)=lower(?)",
                (row["ester_label"], prow[0], ester_alias),
            )
        if missing_parent:
            print(
                f"  ester pk: {len(missing_parent)} ester(s) whose parent substance "
                f"is absent, skipped: {', '.join(missing_parent)}",
                file=sys.stderr,
            )
        return {"ester_pk": inserted, "ester_pk_missing_parent": len(missing_parent)}

    def build_substance_forms(self) -> dict[str, int]:
        """Enumerate `substance_forms` — one row per distinct (uid, stereo, salt,
        release) the catalog knows, each with a composed check-valid PSID and a
        display title. Facet combos come from the union of the dose/duration facet
        tags AND the facet-annotated aliases, so a dose-less folded enantiomer
        (D-methamphetamine, Levetiracetam) still gets an identity + title. The
        default form is always emitted — unspecified on every facet, except that an
        enantiomer kept as its own row carries its own stereo. Runs
        after assign_substance_uids + annotate_alias_facets."""
        # Curated isomer display names keyed by (parent canonical_name, isomer code).
        iso_display: dict[tuple[str, str], str] = {}
        for fam in collision_registry.fold_families():
            for v in fam["variants"]:
                iso_display[(fam["parent"], self._isomer_code(v["isomer"]))] = (
                    v.get("displayName") or v["name"]
                )
        # An enantiomer kept as its own row (a family in _ISOMER_FOLD_SKIP) *is* that
        # stereo form, so its unspecified form carries the family's isomer code:
        # Levetiracetam is `-S-`, never the racemate's `-0-` that Etiracetam holds.
        own_row_isomer: dict[str, str] = {
            v["name"]: v["isomer"]
            for fam in collision_registry.fold_families()
            if fam["parent"] in self._ISOMER_FOLD_SKIP
            for v in fam["variants"]
        }

        self.cur.execute("DELETE FROM substance_forms")
        rows = 0
        subs = self.cur.execute(
            "SELECT id, canonical_name, display_name, substance_uid FROM substances "
            "WHERE substance_uid IS NOT NULL"
        ).fetchall()
        for sid, canonical, display, uid in subs:
            base_title = display or canonical
            combos: set[tuple[str | None, str | None, str | None]] = {(None, None, None)}
            for table in ("dose_ranges", "durations", "durations_of_action", "protocol_dosing"):
                for iso, salt in self.cur.execute(
                    f"SELECT DISTINCT isomer, salt_form FROM {table} WHERE substance_id=?", (sid,)
                ):
                    combos.add((iso, salt, None))
            for iso, salt, rel in self.cur.execute(
                "SELECT DISTINCT isomer, salt_form, release_form FROM aliases WHERE substance_id=?",
                (sid,),
            ):
                if iso or salt or rel:
                    combos.add((iso, salt, rel))

            if own_iso := own_row_isomer.get(canonical):
                combos = {(iso or own_iso, salt, rel) for iso, salt, rel in combos}
            default_iso = own_row_isomer.get(canonical)

            # Sorted, not set order: these tuples hold strings, so unsorted iteration
            # varies with PYTHONHASHSEED and two builds of identical inputs differ in
            # row order alone. The database is published under the checksum of the
            # committed manifest, so a build has to be byte-stable to be verifiable.
            for iso_label, salt_label, rel_label in sorted(
                combos, key=lambda combo: tuple(part or "" for part in combo)
            ):
                stereo = self._isomer_code(iso_label)
                salt_code = self._salt_code(salt_label)
                release_code = self._release_code(rel_label)
                psid_str = psid.compose(uid, stereo, salt_code, release_code)
                parsed = psid.parse(psid_str)  # round-trip self-check (Deferred #1)
                assert (
                    parsed
                    and parsed["stereo"] == stereo
                    and parsed["salt"] == salt_code
                    and parsed["release"] == release_code
                ), f"PSID round-trip failed for {canonical!r}: {psid_str}"
                iso_name = (
                    iso_display.get((canonical, stereo))
                    if stereo != psid.UNSPECIFIED_FACET
                    else None
                )
                head = iso_name or base_title
                title = f"{head} {salt_label}" if salt_label else head
                # "Methylphenidate XR", "Dexmethylphenidate XR" (Focalin XR — the
                # cross-axis form), "Naltrexone Depot".
                if release_code != psid.UNSPECIFIED_FACET:
                    title = f"{title} {self._release_title_suffix(release_code)}"
                is_default = (
                    1
                    if (iso_label == default_iso and salt_label is None and rel_label is None)
                    else 0
                )
                self.cur.execute(
                    "INSERT OR REPLACE INTO substance_forms "
                    "(substance_id, substance_uid, stereo, salt, release, psid, display_name, "
                    " isomer_label, salt_label, release_label, is_default) "
                    "VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        sid,
                        uid,
                        stereo,
                        salt_code,
                        release_code,
                        psid_str,
                        title,
                        iso_label,
                        salt_label,
                        rel_label,
                        is_default,
                    ),
                )
                rows += 1
        # A PSID names exactly one form; the PK can't enforce that across rows.
        shared = self.cur.execute(
            "SELECT psid, group_concat(substance_id) FROM substance_forms "
            "GROUP BY psid HAVING count(*) > 1"
        ).fetchall()
        assert not shared, f"PSIDs naming more than one form: {shared}"
        return {"forms": rows}

    def resolve_alias_owners(self, overrides: dict[str, str] | None = None) -> dict[str, int]:
        """Pick the one substance each contested alias key resolves to, and set
        `aliases.owns_key` = 0 on every other claimant's rows.

        Dozens of normalized aliases are claimed by more than one substance,
        mostly street slang that genuinely names several drugs ("k" is Ketamine
        on TripSit and Clonazepam on dose.wiki; "speed" is three stimulants).
        The app resolves a logged or typed name to exactly one substance, and an
        index that kept whichever claimant it met first would answer by table
        order or alphabet ("K" → Clonazepam). The claim stays on every row (the
        header lists it, search matches it); only which substance a lookup lands
        on is decided here, in this order:

        0. ``data/curated/alias-owners.json`` (``overrides``: normalized key →
           canonical name), for keys the ranking below gets wrong ("cesamet" is
           nabilone, which THC outranks on popularity). An owner that is not one
           of the key's claimants fails the build.
        1. The substance whose curated ``popularAliases`` names it. Those are
           hand-authored for recognition, so "K" goes to Ketamine and "E" to
           MDMA. Two curated claims on one key is a curation contradiction and
           fails the build.
        2. A substance with data over a dose-less stub (``is_stub``), so
           "Vicodin" lands on Hydrocodone rather than an empty combination row.
        3. Higher ``popularity``.
        4. Canonical name, so the answer never depends on insertion order.

        Runs after the final ``flag_dose_less_stubs`` so rule 2 reads the
        finished flag."""
        self.cur.execute("UPDATE aliases SET owns_key = 1")
        if overrides is None:
            path = CURATED_DIR.parent / "alias-owners.json"
            entries = json.loads(path.read_text())["owners"] if path.is_file() else {}
            overrides = {normalise(k): v["substance"] for k, v in entries.items()}
        curated: dict[str, set[int]] = {}
        for sid, raw in self.cur.execute(
            "SELECT id, popular_aliases FROM substances WHERE popular_aliases IS NOT NULL"
        ).fetchall():
            for name in json.loads(raw):
                curated.setdefault(normalise(name), set()).add(sid)
        contradictions = {k: v for k, v in curated.items() if len(v) > 1}
        assert not contradictions, (
            f"popularAliases claimed by more than one substance: {contradictions}"
        )

        contested = [
            r[0]
            for r in self.cur.execute(
                "SELECT alias_normalized FROM aliases GROUP BY alias_normalized "
                "HAVING COUNT(DISTINCT substance_id) > 1 ORDER BY alias_normalized"
            )
        ]
        reasons: dict[str, int] = {}
        for key in contested:
            claimants = self.cur.execute(
                "SELECT DISTINCT s.id, s.canonical_name, s.is_stub, COALESCE(s.popularity, 0) "
                "FROM aliases a JOIN substances s ON s.id = a.substance_id "
                "WHERE a.alias_normalized = ?",
                (key,),
            ).fetchall()
            claimed = curated.get(key, set())
            pinned = overrides.get(key)
            if pinned is not None:
                assert any(c[1] == pinned for c in claimants), (
                    f"alias-owners.json pins {key!r} to {pinned}, which does not claim it: "
                    f"{sorted(c[1] for c in claimants)}"
                )
            ranked = sorted(
                claimants,
                key=lambda c: (
                    c[1] != pinned,
                    c[0] not in claimed,
                    c[2] != 0,
                    -c[3],
                    c[1].lower(),
                ),
            )
            winner, runner_up = ranked[0], ranked[1]
            if winner[1] == pinned:
                reason = "pinned"
            elif winner[0] in claimed:
                reason = "curated"
            elif winner[2] != runner_up[2]:
                reason = "non-stub"
            elif winner[3] != runner_up[3]:
                reason = "popularity"
            else:
                reason = "name"
            reasons[reason] = reasons.get(reason, 0) + 1
            self.cur.execute(
                "UPDATE aliases SET owns_key = 0 WHERE alias_normalized = ? AND substance_id != ?",
                (key, winner[0]),
            )
            others = ", ".join(c[1] for c in ranked[1:])
            print(f"    {key!r} → {winner[1]} ({reason}) over {others}", file=sys.stderr)
        for key in sorted(set(overrides) - set(contested)):
            print(
                f"  WARNING: alias-owners.json pins {key!r}, which is no longer contested",
                file=sys.stderr,
            )
        print(
            f"  alias owners: {len(contested)} contested keys resolved {reasons}",
            file=sys.stderr,
        )
        return {"contested_aliases": len(contested), **reasons}

    def flag_dose_less_stubs(self) -> int:
        """Set `substances.is_stub = 1` for every substance with ZERO dose_ranges,
        ZERO durations, ZERO protocol_dosing, ZERO half_lives, AND ZERO bindings.

        These are bare catalog entries — a name/indication and nothing else. The
        flag says only how thin THIS catalog's row is; it is not a claim about how
        well the molecule is studied. Do not use it alone to drive a "Limited data"
        label: most rows it flags are approved or OTC drugs (calcium,
        omeprazole, testosterone, atorvastatin), and no row count can make that
        phrase true of them. The app gates the label on
        `CompoundDisplayClass.mayReportLimitedData` first, which is where the
        judgment belongs. Flagging (rather than dropping) lets the app demote the
        genuinely thin ones without losing the catalog. Distinct from
        drop_orphan_stubs(), which deletes truly content-less wikidata rows. Runs
        after all ingest + the therapeutic-dose strip, so a drug that lost its
        ladder is re-evaluated on what remains."""
        # CASE (not a one-way SET=1): this runs twice — once before and once after
        # the therapeutic-dose strip — and enrichment can ADD a half-life or binding
        # between the two calls. A one-way flag would leave a row that was bare at
        # the first call stuck at is_stub=1 after it gained pharmacology. Recompute
        # both directions so the flag always reflects the row's current data.
        self.cur.execute(
            "UPDATE substances SET is_stub = CASE WHEN id NOT IN ("
            "  SELECT substance_id FROM dose_ranges "
            "  UNION SELECT substance_id FROM durations "
            "  UNION SELECT substance_id FROM protocol_dosing "
            "  UNION SELECT substance_id FROM half_lives "
            "  UNION SELECT substance_id FROM bindings) THEN 1 ELSE 0 END"
        )
        return self.cur.execute("SELECT COUNT(*) FROM substances WHERE is_stub = 1").fetchone()[0]

    def apply_structural_duplicate_merges(self, path: Path) -> dict[str, int]:
        """Merge the adjudicated same-molecule pairs in
        ``data/curated/structural-duplicates.json``.

        Every other merge in this file keys on *text* — a canonical name, an
        alias, a ``duplicate-of-`` tag, or a curated registry. That misses rows
        that are the same molecule but share no name and whose identifiers don't
        line up, because one side has no InChIKey or is stored as the salt.
        ``pipeline/audit/structural_dupes.py`` finds them; this applies the ones
        a human adjudicated.

        **It merges only from the file, never from the computed key**, because a
        structural collision is ambiguous: it means either a genuine duplicate or
        a wrong SMILES, and those have opposite fixes. Merging on the key would
        fold Mephenmetrazine into 4-Methylphenmetrazine: they collide because
        Mephenmetrazine's row can store the wrong structure (PubChem CID 30487
        gives 3,4-dimethyl-2-phenylmorpholine), a real compound with a typo.

        Each pair is **re-verified at build time**: the two rows must still share
        the full InChIKey of their largest SMILES fragment. A pair that no longer
        collides is skipped with a warning rather than merged on faith — that is
        what catches an upstream structure change silently invalidating a
        recorded decision."""
        if not path.is_file():
            return {"merged": 0, "skipped": 0}
        try:
            from rdkit import Chem, RDLogger
        except ImportError:  # pragma: no cover - rdkit is a hard dep via molecule_shapes
            print("  structural merges: rdkit unavailable, skipped", file=sys.stderr)
            return {"merged": 0, "skipped": 0}
        RDLogger.DisableLog("rdApp.*")

        def key_of(smiles: str | None) -> str | None:
            if not smiles:
                return None
            best = None
            for frag in smiles.split("."):
                mol = Chem.MolFromSmiles(frag)
                if mol is None or mol.GetNumHeavyAtoms() == 0:
                    continue
                if best is None or mol.GetNumHeavyAtoms() > best.GetNumHeavyAtoms():
                    best = mol
            if best is None or best.GetNumHeavyAtoms() < 3:
                return None
            try:
                return Chem.MolToInchiKey(best) or None
            except Exception:
                return None

        payload = json.loads(path.read_text())
        merged = skipped = 0
        for entry in payload.get("duplicates", []):
            keep_row = self.cur.execute(
                "SELECT id, smiles FROM substances WHERE canonical_name = ? COLLATE NOCASE",
                (entry["keep"],),
            ).fetchone()
            merge_row = self.cur.execute(
                "SELECT id, smiles FROM substances WHERE canonical_name = ? COLLATE NOCASE",
                (entry["merge"],),
            ).fetchone()
            if not keep_row or not merge_row or keep_row[0] == merge_row[0]:
                # Already folded by an earlier pass, or renamed upstream.
                skipped += 1
                continue
            kk, mk = key_of(keep_row[1]), key_of(merge_row[1])
            if kk is None or mk is None or kk != mk:
                print(
                    f"  WARNING: structural pair {entry['merge']!r} → {entry['keep']!r} no "
                    f"longer shares a structural key ({mk} vs {kk}) — NOT merged. Re-adjudicate "
                    f"{path.name}; one of the two structures probably changed.",
                    file=sys.stderr,
                )
                skipped += 1
                continue
            self._merge_into(keep_row[0], merge_row[0], fold_aliases=True)
            merged += 1
        return {"merged": merged, "skipped": skipped}

    def repair_comma_split_aliases(self) -> dict[str, int]:
        """Rejoin systematic names that upstream split on their own commas.

        `N,N-dimethyltryptamine` arrives from several sources as two aliases,
        `N` and `N-dimethyltryptamine`, because something split the name on
        commas. That costs twice: searching `N` returns eight unrelated
        tryptamines, and the *full* name is unsearchable because only the pieces
        were ever stored. TripSit ships the halves pre-split, so this is not our
        splitter to fix — it has to be repaired on the way in.

        The repair is a join, not a delete: `X-N` + `N-Y` → `X,N-Y`, and the two
        fragments are dropped once consumed. The pairing rule is deliberately
        narrow, because the obvious version is wrong:

        - **The locant letters must match.** Pairing every left fragment with
          every right one turns `4-Acetoxy-N` + `O-Acetylpsilocin` into
          `4-Acetoxy-N,O-Acetylpsilocin`. `O-Acetylpsilocin` is a real
          standalone alias that merely starts with a locant letter.
        - **The pairing must be unambiguous.** Two candidates on either side and
          the pass reports instead of guessing. 4-HO-DPT
          carries *both* `N-dimethyltryptamine` and `n-dipropyltryptamine`, and
          it is a dipropyl compound — the dimethyl fragment is on the wrong row
          entirely. Guessing would write a name asserting the wrong
          molecule; reporting surfaces the real defect.
        """
        left_re = re.compile(r"^(?:[nos]|.+-[nos])$", re.I)
        right_re = re.compile(r"^([nos])-\w", re.I)
        rows: dict[int, list[tuple[int, str]]] = defaultdict(list)
        for rowid, sid, alias in self.cur.execute(
            "SELECT rowid, substance_id, alias FROM aliases"
        ).fetchall():
            rows[sid].append((rowid, alias))

        joined = dropped = ambiguous = 0
        for sid, entries in rows.items():
            lefts = [(r, a) for r, a in entries if left_re.match(a)]
            rights = [(r, a) for r, a in entries if right_re.match(a)]
            if not lefts or not rights:
                continue
            by_letter: dict[str, tuple[list, list]] = defaultdict(lambda: ([], []))
            for rowid, alias in lefts:
                by_letter[alias[-1].lower()][0].append((rowid, alias))
            for rowid, alias in rights:
                by_letter[alias[0].lower()][1].append((rowid, alias))
            for letter, (ls, rs) in sorted(by_letter.items()):
                if not ls or not rs:
                    continue
                if len(ls) > 1 or len(rs) > 1:
                    name = self.cur.execute(
                        "SELECT canonical_name FROM substances WHERE id=?", (sid,)
                    ).fetchone()
                    print(
                        f"  comma-split aliases on {name[0] if name else sid!r}: "
                        f"'{letter}' has {[a for _, a in ls]} / {[a for _, a in rs]} — "
                        f"ambiguous, left alone. One of these fragments is probably on the "
                        f"wrong substance.",
                        file=sys.stderr,
                    )
                    ambiguous += 1
                    continue
                (lrow, lalias), (rrow, ralias) = ls[0], rs[0]
                full = f"{lalias},{ralias}"
                self.cur.execute("DELETE FROM aliases WHERE rowid IN (?, ?)", (lrow, rrow))
                dropped += 2
                try:
                    # Attributed to the curated layer: the joined name is our
                    # reconstruction, not something any source actually shipped.
                    self._add_alias(sid, full, "piru-curated")
                    joined += 1
                except sqlite3.IntegrityError:
                    pass
        return {"joined": joined, "fragments_dropped": dropped, "ambiguous": ambiguous}

    def dedup_substances(self) -> dict[str, int]:
        """Merge substance records that are the SAME compound under different
        names — typically a brand and its generic that came from different
        sources and never matched (e.g. Vyvanse→Lisdexamfetamine,
        Focalin→Dexmethylphenidate).

        Detection: an edge links substance A and B when A's normalized canonical
        name equals one of B's normalized aliases (B names A explicitly). Linked
        substances form a group via union-find.

        Safety: within a group we only merge a member that is a DATA-POOR STUB
        (no dose/duration/binding/effect of its own — i.e. a brand entry, not an
        independently characterized compound). This prevents wrongly merging two
        real compounds that happen to share a slang alias (e.g. 'speed'). Stubs
        merge into the richest member; their aliases + clinical text + identifiers
        carry over. Non-stub collisions are logged for manual review, not merged.

        Runs after all ingest + promote_via_tags, before classify_compounds.
        """
        cur = self.cur
        canon_norm = {
            norm: sid for sid, norm in cur.execute("SELECT id, normalized_name FROM substances")
        }
        alias_owners: dict[str, set[int]] = defaultdict(set)
        for sid, anorm in cur.execute("SELECT substance_id, alias_normalized FROM aliases"):
            alias_owners[anorm].add(sid)

        parent: dict[int, int] = {}

        def find(x: int) -> int:
            parent.setdefault(x, x)
            root = x
            while parent[root] != root:
                root = parent[root]
            while parent[x] != root:
                parent[x], x = root, parent[x]
            return root

        def union(a: int, b: int) -> None:
            ra, rb = find(a), find(b)
            if ra != rb:
                parent[ra] = rb

        # Link a substance to another whose canonical name it lists as an alias.
        # Only via SPECIFIC names: if a name is an alias of >3 distinct compounds
        # it's ambiguous slang (e.g. "speed"), not a dup link — skip it so it
        # can't fuse distinct compounds into one mega-group.
        for anorm, owners in alias_owners.items():
            gen = canon_norm.get(anorm)  # substance whose canonical IS this name
            if gen is None or is_short_code(anorm):
                continue
            others = owners - {gen}
            if not others or len(others) > 3:
                continue
            for b in others:
                union(gen, b)

        groups: dict[int, set[int]] = defaultdict(set)
        for sid in canon_norm.values():
            if sid in parent:
                groups[find(sid)].add(sid)
        groups = {k: v for k, v in groups.items() if len(v) > 1}
        if not groups:
            return {"groups": 0, "merged": 0}

        # Richness picks the surviving record (the characterised compound); the
        # merged-in members contribute their unique aliases / clinical text /
        # identifiers, and any extra dose rows resolve by source priority later.
        def total_richness(sid: int) -> int:
            n = 0
            for t in (
                "dose_ranges",
                "durations",
                "bindings",
                "effects",
                "subjective_effects",
                "mechanisms_summary",
                "metabolism",
                "pk_routes",
            ):
                n += cur.execute(
                    f"SELECT COUNT(*) FROM {t} WHERE substance_id=?", (sid,)
                ).fetchone()[0]
            return n

        inchikey = dict(cur.execute("SELECT id, inchikey FROM substances"))

        # Stereoisomers (dexmethylphenidate≠methylphenidate, escitalopram≠
        # citalopram, armodafinil≠modafinil, dextroamphetamine≠amphetamine) are
        # distinct compounds that must never merge even though one lists the
        # other as an alias: names equal after stripping a chirality prefix but
        # different before it. Uses the module-level strip_stereo.
        def stereoisomer_pair(a_name: str, b_name: str) -> bool:
            na, nb = normalise(a_name), normalise(b_name)
            sa, sb = strip_stereo(na), strip_stereo(nb)
            return na != nb and sa == sb and bool(sa)

        def mergeable(w: int, o: int) -> bool:
            # SAFE BY DEFAULT: merge only with POSITIVE proof of same molecule —
            # an identical InChIKey connectivity block (first 14 chars: same
            # skeleton, salt/abbreviation-independent) AND not a stereoisomer
            # pair (those share a block but are distinct drugs). Without a
            # structural match we do NOT merge: two different compounds often
            # cross-list each other as aliases (loratadine↔fexofenadine), and a
            # wrong merge is worse than a leftover duplicate. Known brands that
            # lack an InChIKey are handled explicitly in _NAME_REMAP instead.
            if stereoisomer_pair(names[w], names[o]):
                return False
            # Curated do-not-merge guard (#8): distinct compounds whose source
            # InChIKeys collide on the connectivity block must never fuse.
            if frozenset({normalise(names[w]), normalise(names[o])}) in _DO_NOT_MERGE:
                return False
            iw, io = inchikey.get(w), inchikey.get(o)
            return bool(iw) and bool(io) and iw[:14] == io[:14]

        merged, review = 0, []
        for members in groups.values():
            # A very large cluster usually means a bad linking alias fused
            # distinct compounds — don't auto-merge it, surface for review.
            if len(members) > 6:
                names = [
                    cur.execute(
                        "SELECT canonical_name FROM substances WHERE id=?", (m,)
                    ).fetchone()[0]
                    for m in members
                ]
                review.append("cluster:" + "/".join(names))
                continue
            ranked = sorted(members, key=lambda s: (total_richness(s), -s), reverse=True)
            winner = ranked[0]
            names = {
                m: cur.execute("SELECT canonical_name FROM substances WHERE id=?", (m,)).fetchone()[
                    0
                ]
                for m in members
            }
            for loser in ranked[1:]:
                # Merge only with positive structural proof (see mergeable);
                # everything else is surfaced for review, never auto-merged.
                if not mergeable(winner, loser):
                    review.append(f"{names[loser]} ~ {names[winner]}")
                    continue
                self._merge_into(winner, loser)
                merged += 1
        if review:
            print(
                f"  dedup: {len(review)} non-stub collisions NOT merged (manual review): {review[:15]}",
                file=sys.stderr,
            )
        return {"groups": len(groups), "merged": merged, "needs_review": len(review)}

    def _delete_substance(self, sid: int) -> None:
        """Hard-delete a substance and every child row referencing it."""
        for t in self._substance_tables():
            self.cur.execute(f"DELETE FROM {t} WHERE substance_id=?", (sid,))
        row = self.cur.execute(
            "SELECT canonical_name FROM substances WHERE id=?", (sid,)
        ).fetchone()
        self.cur.execute("DELETE FROM substances WHERE id=?", (sid,))
        if row:
            self.substance_ids.pop(normalise(row[0]), None)

    def purge_overbroad_research_chemical_tag(self) -> int:
        """Strip the `research-chemical` tag from substances that are NOT novel/
        obscure research chemicals, so the tag-driven "Research Chemicals" browse
        group (and the detail-card tag label) stays genuine. Sources over-apply
        it: every peptide is sold "for research use" and well-studied classics
        (Psilocin, 5-MeO-DMT) and approved meds (Phenibut) get swept in.

        Remove it when the substance is:
          - a peptide (has a peptide_profile or a Peptide category — it lives in
            the Peptides family, never "RC"), or
          - well-established: curated popularity >= the threshold (the genuine
            obscure RCs all sit at popularity 0; only established compounds clear
            it — psilocin, 5-MeO-DMT, phenibut, the GLP-1/healing peptides).
        Runs after dedup + curated popularity are final."""
        RC_ESTABLISHED_POPULARITY = 0.3
        rows = self.cur.execute(
            """
            SELECT DISTINCT s.id FROM substances s
              JOIN tags t ON t.substance_id = s.id AND t.tag = 'research-chemical'
             WHERE s.popularity >= ?
                OR EXISTS(SELECT 1 FROM peptide_profiles p WHERE p.substance_id = s.id)
                OR EXISTS(SELECT 1 FROM categories c
                           WHERE c.substance_id = s.id AND c.category = 'Peptide')
            """,
            (RC_ESTABLISHED_POPULARITY,),
        ).fetchall()
        n = 0
        for (sid,) in rows:
            cur = self.cur.execute(
                "DELETE FROM tags WHERE substance_id=? AND tag='research-chemical'", (sid,)
            )
            n += cur.rowcount
        return n

    def drop_junk_and_inert(self, protect_norms: set[str] | None = None) -> dict[str, int]:
        """Remove rows that are not consumable substances: explicit non-drug
        entries (``_REMOVE_NAMES``: enzymes, lab reagents, hoaxes) and inert/fake
        compounds (``_INERT_TAGS`` with NO dose data and NO curated file). A dose
        ladder or a curated override always protects a row. Runs after dedup so a
        junk row that was an unmerged duplicate has already folded."""
        protect = protect_norms or set()
        removed_named = removed_inert = 0
        for sid, cname in self.cur.execute("SELECT id, canonical_name FROM substances").fetchall():
            if normalise(cname) in _REMOVE_NAMES and normalise(cname) not in protect:
                self._delete_substance(sid)
                removed_named += 1
        tag_csv = ",".join("?" * len(_INERT_TAGS))
        inert_rows = self.cur.execute(
            f"""
            SELECT s.id, s.canonical_name, s.normalized_name FROM substances s
             WHERE EXISTS(SELECT 1 FROM tags t WHERE t.substance_id=s.id AND t.tag IN ({tag_csv}))
               AND NOT EXISTS(SELECT 1 FROM dose_ranges d WHERE d.substance_id=s.id)
            """,
            tuple(_INERT_TAGS),
        ).fetchall()
        for sid, _cname, norm in inert_rows:
            if norm in protect:
                continue
            self._delete_substance(sid)
            removed_inert += 1
        return {"named": removed_named, "inert": removed_inert}

    def drop_removed_substances(self, path: Path) -> dict[str, int]:
        """Delete the adjudicated removals in ``data/curated/removed-substances.json``.

        Two distinct failure modes share one exit: entries that are not
        physiologically active substances anyone doses (diagnostic analytes,
        neurotoxin research tools, lab reagents, cosmetic-cream peptides,
        protonated-cation records, vendor SKUs, chemical-class names), and
        entries that carry no pharmacology whatsoever — a row whose only content
        is a banner saying there is no content.

        Unlike ``drop_junk_and_inert``/``drop_orphan_stubs``, this pass has **no
        protect list**: an explicit adjudicated removal outranks a curated file,
        because the curated file is usually the thing that kept the empty row
        alive. When a curated file for a removed name is still present the build
        says so loudly — the file should have been deleted alongside the entry,
        and leaving it means the next rebuild silently resurrects the row's
        aliases and category.

        Matches on ``normalise(canonical_name)`` only, never on aliases: aliases
        are frequently shared between a junk row and a legitimate one (``NMT``
        belongs to both N-methyltryptamine and N-methyltyramine), so alias
        matching would delete the survivor too. Runs after dedup/merges, so a
        removed row that was really an unmerged duplicate has already folded its
        data into the survivor named in the entry's ``supersededBy``."""
        if not path.is_file():
            return {"removed": 0, "unmatched": 0}
        payload = json.loads(path.read_text())
        entries = payload.get("removed", [])
        by_norm = {normalise(e["name"]): e for e in entries if e.get("name")}
        removed = 0
        for sid, cname in self.cur.execute("SELECT id, canonical_name FROM substances").fetchall():
            entry = by_norm.pop(normalise(cname), None)
            if entry is None:
                continue
            self._delete_substance(sid)
            removed += 1
        # A name that matched nothing is not an error — the upstream source may
        # simply have stopped carrying it — but it IS worth surfacing, because a
        # typo'd entry looks identical to a successful removal from the outside.
        for _norm, entry in sorted(by_norm.items()):
            print(
                f"  NOTE: removed-substances entry '{entry['name']}' matched no row "
                f"(already absent upstream?)",
                file=sys.stderr,
            )
        # Curated filenames are slugs, not names, so resolve by reading each
        # file's own `name` field rather than guessing the path.
        removed_norms = {normalise(e["name"]) for e in entries if e.get("name")}
        for fp in sorted(CURATED_DIR.glob("*.json")):
            try:
                curated_name = (json.loads(fp.read_text()) or {}).get("name")
            except ValueError, OSError:
                continue
            if curated_name and normalise(curated_name) in removed_norms:
                print(
                    f"  WARNING: '{curated_name}' is in removed-substances.json but "
                    f"{fp.name} still exists — delete the file too or the row comes back",
                    file=sys.stderr,
                )
        return {"removed": removed, "unmatched": len(by_norm)}

    def drop_orphan_stubs(self, protect_norms: set[str] | None = None) -> dict[str, int]:
        """Delete content-less wikidata long-tail stubs.

        Wikidata contributes hundreds of identifier-only rows for obscure chemistry —
        tryptophan/tryptamine biosynthesis intermediates, peptide-drug
        conjugates, plant alkaloids, even metabolites — that carry a name (and
        maybe a formula) but NOTHING a dose-tracking app can show: no dose,
        effect, mechanism, indication, binding, or duration from ANY source.
        They only pollute search and browse.

        A stub is KEPT when it carries recreational provenance — a category or
        tag asserted by a harm-reduction source (PsychonautWiki / TripSit /
        Erowid PIHKAL+TIHKAL) — OR when it has a hand-curated file
        (``protect_norms``, the normalised names from ingest_curated_substances).
        The latter preserves deliberate override-only records (a file that just
        sets a displayName or popularity for an otherwise content-less compound).
        That keeps recognizable name-only research chemicals (2C-H, DBT, NMT, the
        Shulgin compounds) and every curated entry, while dropping the wikidata
        biochemistry noise. Provenance, not the structural tag name ("tryptamine"
        also tags the junk), is the signal.

        Must run AFTER dedup (so a stub that was really an unmerged duplicate has
        already folded its aliases into the survivor) and AFTER external ingest
        (so pyrls/medtap indications etc. count as content).
        """
        rec_ids = [
            self.source_ids[s]
            for s in ("psychonautwiki", "dosewiki", "freeodwiki")
            if s in self.source_ids
        ]
        rec_csv = ",".join(str(i) for i in rec_ids) or "-1"
        # "Content" = any substance-referencing table that isn't pure metadata.
        # Computed from the live schema so new fact tables are covered without
        # editing this list. A substance with metabolism / pk_routes / half-life
        # / contraindication / tolerance etc. is NOT a stub even with no dose
        # curve — that's real, showable information (Serotonin, Dopamine,
        # Chloramphenicol, the meth enantiomers all land here).
        # `substance_classes` belongs here for the same reason `categories` does:
        # it says what a compound IS, not what is known about it. Counting it as
        # content would keep hundreds of wikidata biochemistry stubs alive, enough
        # tryptophan derivatives to break the PSID family assignment on
        # same-block-1 collisions.
        metadata_tables = {
            "aliases",
            "categories",
            "tags",
            "substance_citations",
            "substance_classes",
            "class_warning_exclusions",
            "substance_atc",
            "substance_regulatory",
            "pd_risk_profiles",
            "enzyme_transporter_roles",
            "common_medications_by_country",
        }
        all_tnames = [
            r[0]
            for r in self.cur.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        ]
        content_tables = []
        for tname in all_tnames:
            if tname in metadata_tables or tname == "substances":
                continue
            cols = [c[1] for c in self.cur.execute(f"PRAGMA table_info({tname})").fetchall()]
            if "substance_id" in cols:
                content_tables.append(tname)
        no_content = " AND ".join(
            f"NOT EXISTS(SELECT 1 FROM {t} x WHERE x.substance_id=s.id)" for t in content_tables
        )
        protect = protect_norms or set()
        drop_ids = [
            (r[0], r[1])
            for r in self.cur.execute(
                f"""
                SELECT s.id, s.canonical_name, s.normalized_name FROM substances s
                WHERE {no_content}
                  AND s.is_approved_medicine = 0
                  AND NOT EXISTS(
                      SELECT 1 FROM categories c
                      WHERE c.substance_id=s.id AND c.source_id IN ({rec_csv}))
                  AND NOT EXISTS(
                      SELECT 1 FROM tags t
                      WHERE t.substance_id=s.id AND t.source_id IN ({rec_csv}))
                """
            ).fetchall()
            if r[2] not in protect
        ]
        if not drop_ids:
            return {"dropped": 0}

        # Every substance-referencing table: content tables plus the metadata
        # ones we excluded from the stub test but must still clean up.
        sub_tables = content_tables + [t for t in metadata_tables if t in all_tnames]
        for sid, cname in drop_ids:
            for t in sub_tables:
                self.cur.execute(f"DELETE FROM {t} WHERE substance_id=?", (sid,))
            self.cur.execute("DELETE FROM substances WHERE id=?", (sid,))
            self.substance_ids.pop(normalise(cname), None)
        sample = sorted(c for _, c in drop_ids)[:12]
        print(f"  drop_orphan_stubs sample: {sample}", file=sys.stderr)
        return {"dropped": len(drop_ids)}

    # Per-substance category corrections for rows whose ONLY category came from a
    # source that miscategorized them, and which have no curated file to outrank
    # it. Keyed by canonical_name → correct category. Substances that DO have a
    # curated file should be fixed in the file, not here. Adds a piru-curated
    # category row (priority 1) so it wins resolution and drives display_class.
    _CATEGORY_OVERRIDES: dict[str, str] = {
        "Lys-MDA": "Empathogen",
        "Endomorphin-1": "Peptide",
        # --- Opioid ---
        "Acetorphine": "Opioid",
        "6-Monoacetylmorphine": "Opioid",
        "7-Hydroxymitragynine": "Opioid",
        "Acetyldihydrocodeine": "Opioid",
        "Alfentanil": "Opioid",
        "Beta-meprodine": "Opioid",
        "Bezitramide": "Opioid",
        "Butorphanol": "Opioid",
        "Carfentanil": "Opioid",
        "Lofentanil": "Opioid",
        "MGM-15": "Opioid",
        "Mitragynine": "Opioid",
        "N-Desethylprotonitazene": "Opioid",
        "Remifentanil": "Opioid",
        "SR-14968": "Opioid",
        "SR-17018": "Opioid",
        "Spirochlorphine": "Opioid",
        "4Cl-iBF": "Opioid",
        "Lean": "Opioid",
        # --- Stimulant ---
        "3,4-CFPP": "Stimulant",
        "3,4-DMMC": "Stimulant",
        "3,4-Dimethoxy-A-PHP": "Stimulant",
        "3,4-Methylenedioxyphenmetrazine": "Stimulant",
        "3,4-Trimethylenepentedrone": "Stimulant",
        "3-CAF": "Stimulant",
        "3-CEC": "Stimulant",
        "3-Chlorophenmetrazine": "Stimulant",
        "3-Methyl-4-fluoro-A-pyrrolidinovalerophenone": "Stimulant",
        "3-Methylaminorex": "Stimulant",
        "4'-Fluoro-4-methylaminorex": "Stimulant",
        "4-Bromoamphetamine": "Stimulant",
        "4-CEC": "Stimulant",
        "4-CL-PPP": "Stimulant",
        "4-Chloroamphetamine": "Stimulant",
        "4-Chlorobuphedrone": "Stimulant",
        "4-EEC": "Stimulant",
        "4-Fluoro-A-pyrrolidinopropiophenone": "Stimulant",
        "4-MBC": "Stimulant",
        "4-Me-NEB": "Stimulant",
        "4B-MAR": "Stimulant",
        "4F-MABP": "Stimulant",
        "4′-Chloro-4-methylaminorex": "Stimulant",
        "Amfepramone": "Stimulant",
        "Brephedrone": "Stimulant",
        "Clobenzorex": "Stimulant",
        "Cyputylone": "Stimulant",
        "DMHA": "Stimulant",
        "Dipentylone": "Stimulant",
        "EDMC": "Stimulant",
        "Fluminorex": "Stimulant",
        "Phendimetrazine": "Stimulant",
        "Phenylpropylaminopentane": "Stimulant",
        "Pipradrol": "Stimulant",
        "Pyrovalerone": "Stimulant",
        "Serdexmethylphenidate": "Stimulant",
        "Sibutramine": "Stimulant",
        "alpha-D2PV": "Stimulant",
        "α-PCYP": "Stimulant",
        "α-Pyrrolidinopropiophenone": "Stimulant",
        # --- Psychedelic ---
        "1S-LSD": "Psychedelic",
        "2-Bromo-4,5-MDMA": "Psychedelic",
        "25C-NB3OMe": "Psychedelic",
        "25CN-NBOH": "Psychedelic",
        "25T-NBOMe": "Psychedelic",
        "2C-T-7-NBOMe": "Psychedelic",
        "4-HO-PiPT": "Psychedelic",
        "4-PrO-DMT": "Psychedelic",
        "4-PrO-MET": "Psychedelic",
        # --- Dissociative ---
        "3,4-Methylenedioxy-phencyclidine": "Dissociative",
        "3-EtO-PCP": "Dissociative",
        "3-Me-PCPy": "Dissociative",
        "Canket": "Dissociative",
        "DXM Polistirex": "Dissociative",
        "Etoxadrol": "Dissociative",
        "Isophenidine": "Dissociative",
        "MXPCP": "Dissociative",
        "O-PCP": "Dissociative",
        "Tilmetamine": "Dissociative",
        # --- Cannabinoid ---
        "ADB-INACA": "Cannabinoid",
        "ADB-PINACA isomer 2": "Cannabinoid",
        "ADBICA": "Cannabinoid",
        "AKB-57": "Cannabinoid",
        "AM-1248": "Cannabinoid",
        "AMB-CHMICA": "Cannabinoid",
        "CB-13": "Cannabinoid",
        "CBNA": "Cannabinoid",
        "Cannabidiolic acid": "Cannabinoid",
        # --- Benzodiazepine ---
        "Avizafone": "Benzodiazepine",
        "Cinolazepam": "Benzodiazepine",
        "Clobromazolam": "Benzodiazepine",
        "Cloxazolam": "Benzodiazepine",
        "Flubrotizolam": "Benzodiazepine",
        "Fluetizolam": "Benzodiazepine",
        "Ketazolam": "Benzodiazepine",
        "Loprazolam": "Benzodiazepine",
        "Metaclazepam": "Benzodiazepine",
        "Metizolam": "Benzodiazepine",
        "Mexazolam": "Benzodiazepine",
        "Oxazolam": "Benzodiazepine",
        # --- GABAergic: the app's Gabapentinoid class, so α2δ ligands only ---
        "Mirogabalin": "GABAergic",
        # --- Depressant ---
        "1,4-BDO": "Depressant",
        "Aceburic acid": "Depressant",
        "Chloral Hydrate": "Depressant",
        "Nitromethaqualone": "Depressant",
        "SL-164": "Depressant",
        # --- Empathogen ---
        "Fenfluramine": "Empathogen",
        # --- Endocrine ---
        "Arimistane": "Endocrine",
        "Estradiol": "Endocrine",
        "Progesterone": "Endocrine",
    }

    def apply_category_overrides(self) -> int:
        """Force a curated category onto the _CATEGORY_OVERRIDES rows. Runs after
        all ingest/dedup, before classify_compounds so display_class sees the
        corrected category."""
        n = 0
        for name, category in self._CATEGORY_OVERRIDES.items():
            row = self.cur.execute(
                "SELECT id FROM substances WHERE canonical_name = ?", (name,)
            ).fetchone()
            if row:
                self.add_category(row[0], "piru-curated", category)
                n += 1
        return n

    # Categories whose prescription (medical_rx) members must carry NO dose /
    # duration data at all — a doctor's domain, shown via the app's Rx-medication
    # card, never a dose ladder. Deleting (not just hiding) keeps clinical doses
    # from polluting the DB or leaking into ingest/effect models. OTC members of
    # these categories (diphenhydramine, cetirizine, …) KEEP their on-package
    # dose; only display_class='medical_rx' rows are stripped.
    _RX_DOSELESS_CATEGORIES = frozenset({"Antihistamine", "Anticonvulsant", "Antidepressant"})

    def assign_dose_contexts(self) -> dict[str, int]:
        """Label every dose ladder's regime. Runs as a post-pass because the
        curated rule needs `regulatory_status` and `indications`, neither of
        which is final while rows are still being ingested.

        `piru-curated` is the only source that authors both regimes, so it gets a
        rule rather than a default: a curated ladder is therapeutic when the
        compound is a medicine (scheduled as Rx/OTC, or it has indications) and
        recreational otherwise. `display_class` is the tempting signal here and
        it is the wrong one — diphenhydramine, doxylamine, ramelteon, varenicline
        and eleven others are classed `recreational` while carrying a curated
        ladder that is plainly the product label. `regulatory_status`/`indications`
        catches all fifteen.
        """
        out: dict[str, int] = {}
        for slug, context in DOSE_CONTEXT_BY_SOURCE.items():
            out[context] = (
                out.get(context, 0)
                + self.cur.execute(
                    """UPDATE dose_ranges SET dose_context = ?
                    WHERE source_id = (SELECT id FROM sources WHERE slug = ?)""",
                    (context, slug),
                ).rowcount
            )
        out["curated_rule"] = self.cur.execute(
            """UPDATE dose_ranges
                  SET dose_context = CASE
                      WHEN EXISTS (SELECT 1 FROM substances s
                                    WHERE s.id = dose_ranges.substance_id
                                      AND (s.regulatory_status IN ('rx','otc','rx_otc_dependent')
                                           OR EXISTS (SELECT 1 FROM indications i
                                                       WHERE i.substance_id = s.id)))
                      THEN 'therapeutic' ELSE 'recreational' END
                WHERE source_id IN (
                    SELECT id FROM sources WHERE slug IN ('piru-curated', 'peer-review-primary')
                )"""
        ).rowcount
        # Row prose overrides the source, in the one direction that is unsafe to
        # get wrong: a community row whose notes quote label dosing IS a clinical
        # ladder ("Label dosing for depression is typically 15-45 mg nightly").
        markers = " OR ".join(["LOWER(IFNULL(notes,'')) LIKE ?"] * len(_THERAPEUTIC_NOTE_MARKERS))
        out["by_notes"] = self.cur.execute(
            f"UPDATE dose_ranges SET dose_context = 'therapeutic' WHERE {markers}",
            tuple(f"%{m}%" for m in _THERAPEUTIC_NOTE_MARKERS),
        ).rowcount
        # Every source that ships dose rows has a declared context, so `unknown`
        # can only mean a new ingester landed unclassified. That makes it a
        # tripwire rather than a bucket.
        out["unknown"] = self.cur.execute(
            "SELECT COUNT(*) FROM dose_ranges WHERE dose_context = 'unknown'"
        ).fetchone()[0]
        return out

    def suppress_therapeutic_doses(self) -> dict[str, int]:
        """Delete therapeutic dose ladders and titration schedules from
        prescription and dual-use substances.

        A dose range shown beside a user's logged dose reads as an instruction,
        and for a prescription medication that is medical advice — which this app
        does not give, and which App Store review treats as a category of its own.
        A titration schedule is the sharpest form of it, so `protocol_dosing`
        goes wholesale rather than by context.

        Dual-use compounds (quetiapine, mirtazapine, trazodone…) keep their
        RECREATIONAL ladder, which is what a person tracking a non-prescribed dose
        actually needs; the app labels it as such so the number is never mistaken
        for a clinical one. Verified at the time of writing: all 12 dual-use
        substances retain a community ladder after this runs.

        Deletes rather than hides, for the same reason as ``strip_medical_rx_doses``
        — data that never ships cannot leak into ingest or the effect models.
        Runs AFTER classify_compounds so display_class is final.
        """
        # Salt rows are NOT spared here, unlike in ``strip_medical_rx_doses``.
        # That exemption exists so a supplement salt keeps its ladder under an Rx
        # parent, but the only case it actually protects is lithium — and lithium
        # has no recreational or supplemental use worth dosing: carbonate is the
        # prescription form and orotate is the same ion at a lower dose. A
        # narrow-therapeutic-index drug is the last thing that should carry a
        # dose ladder here. Magnesium and the other salt families are OTC, so
        # this pass never reaches them.
        # A recreational-class substance can be a prescription or scheduled
        # medicine too — methylphenidate is schedule II and `recreational` — and
        # its therapeutic ladder is the same medical advice whatever class the
        # catalog files it under. OTC classes keep theirs: magnesium is
        # `rx_otc_dependent` because the IV sulfate is prescribed, and its
        # supplement salt ladders are the product a person buys.
        rows = self.cur.execute(
            """DELETE FROM dose_ranges
                WHERE dose_context = 'therapeutic'
                  AND substance_id IN (SELECT id FROM substances
                                        WHERE display_class IN ('medical_rx','dual_use')
                                           OR (display_class = 'recreational'
                                               AND (regulatory_status = 'rx'
                                                    OR regulatory_status LIKE 'controlled_schedule_%')))"""
        ).rowcount
        # Titration schedules go by REGULATORY STATUS, not display_class. A
        # prescriber's schedule for a scheduled medicine is the sharpest form of
        # medical advice; a research peptide's self-administration protocol is
        # not, and it is often the only dosing information that compound has.
        # BPC-157 is display_class='medical_rx' with no regulatory status at all
        # — using display_class here would delete its protocol and the feature with it.
        protocols = self.cur.execute(
            """DELETE FROM protocol_dosing
                WHERE salt_form IS NULL
                  AND substance_id IN (SELECT id FROM substances
                                        WHERE regulatory_status IN ('rx','rx_otc_dependent'))"""
        ).rowcount
        return {"dose_rows": rows, "protocol_rows": protocols}

    def strip_medical_rx_doses(self) -> dict[str, int]:
        """Delete dose/duration rows from prescription (medical_rx) substances in
        _RX_DOSELESS_CATEGORIES. Runs AFTER classify_compounds so display_class is
        final (and the delete can't perturb the classification, which reads dose
        provenance). The app already hides these, so this is invisible cleanup."""
        prim = """
            WITH prim AS (
              SELECT c.substance_id sid, c.category cat,
                     ROW_NUMBER() OVER (PARTITION BY c.substance_id
                                        ORDER BY s.default_priority) rn
                FROM categories c JOIN sources s ON s.id = c.source_id)
            SELECT sub.id FROM substances sub
              JOIN prim ON prim.sid = sub.id AND prim.rn = 1
             WHERE sub.display_class = 'medical_rx'
               AND prim.cat IN ({})
        """.format(",".join("?" * len(self._RX_DOSELESS_CATEGORIES)))
        sids = [r[0] for r in self.cur.execute(prim, tuple(self._RX_DOSELESS_CATEGORIES))]
        if not sids:
            return {"substances": 0, "rows": 0}
        ph = ",".join("?" * len(sids))
        rows = 0
        for table in ("dose_ranges", "durations", "durations_of_action", "protocol_dosing"):
            cur = self.cur.execute(f"DELETE FROM {table} WHERE substance_id IN ({ph})", sids)
            rows += cur.rowcount
        return {"substances": len(sids), "rows": rows}

    def classify_compounds(self) -> dict[str, int]:
        """Bake each substance's display_class + duration_implausible from the
        resolved signals. Runs AFTER all ingest + promote_via_tags so category
        and regulatory_status are final. See REC_SOURCE_SLUGS / *_CATEGORIES /
        REC_TAGS / OTC_ALLOWLIST for the vocab and docs/ for the policy."""
        cur = self.cur
        rec_slugs = tuple(REC_SOURCE_SLUGS)
        placeholders = ",".join("?" * len(rec_slugs))
        rec_dose = {
            r[0]
            for r in cur.execute(
                f"""
            SELECT DISTINCT d.substance_id FROM dose_ranges d
              JOIN sources s ON s.id = d.source_id
             WHERE s.slug IN ({placeholders})
               AND (d.threshold IS NOT NULL OR d.light_lower IS NOT NULL
                    OR d.common_lower IS NOT NULL OR d.strong_lower IS NOT NULL
                    OR d.heavy IS NOT NULL)
        """,
                rec_slugs,
            )
        }
        rec_dur = {
            r[0]
            for r in cur.execute(
                f"""
            SELECT DISTINCT du.substance_id FROM durations du
              JOIN sources s ON s.id = du.source_id
             WHERE s.slug IN ({placeholders})
               AND (du.min_minutes IS NOT NULL OR du.max_minutes IS NOT NULL)
        """,
                rec_slugs,
            )
        }
        # Weak signal (drug.community) — recreational only for non-medical compounds.
        weak_slugs = tuple(WEAK_REC_SOURCE_SLUGS)
        weak_ph = ",".join("?" * len(weak_slugs))
        weak_rec = {
            r[0]
            for r in cur.execute(
                f"""
            SELECT DISTINCT substance_id FROM (
                SELECT d.substance_id FROM dose_ranges d JOIN sources s ON s.id = d.source_id
                 WHERE s.slug IN ({weak_ph})
                   AND (d.threshold IS NOT NULL OR d.light_lower IS NOT NULL
                        OR d.common_lower IS NOT NULL OR d.strong_lower IS NOT NULL OR d.heavy IS NOT NULL)
                UNION
                SELECT du.substance_id FROM durations du JOIN sources s ON s.id = du.source_id
                 WHERE s.slug IN ({weak_ph})
                   AND (du.min_minutes IS NOT NULL OR du.max_minutes IS NOT NULL)
            )
        """,
                weak_slugs + weak_slugs,
            )
        }
        cat_by_sid: dict[int, str] = {}
        for r in cur.execute("""
            SELECT substance_id, category FROM (
              SELECT c.substance_id, c.category,
                     ROW_NUMBER() OVER (PARTITION BY c.substance_id
                                        ORDER BY s.default_priority ASC) AS rn
                FROM categories c JOIN sources s ON s.id = c.source_id
            ) WHERE rn = 1
        """):
            cat_by_sid[r[0]] = r[1]
        tags_by_sid: dict[int, set[str]] = defaultdict(set)
        for r in cur.execute("SELECT substance_id, tag FROM tags"):
            tags_by_sid[r[0]].add(r[1])
        total_by_sid: dict[int, float] = {}
        for r in cur.execute(
            "SELECT substance_id, MAX(max_minutes) FROM durations WHERE phase='total' GROUP BY substance_id"
        ):
            total_by_sid[r[0]] = r[1]

        counts: dict[str, int] = defaultdict(int)
        rows = cur.execute(
            "SELECT id, canonical_name, regulatory_status FROM substances"
        ).fetchall()
        for sid, canonical, reg_raw in rows:
            cat = cat_by_sid.get(sid)
            tags = tags_by_sid.get(sid, set())
            reg = (reg_raw or "").lower()
            name = (canonical or "").lower()
            rec_signal = sid in rec_dose or sid in rec_dur  # strong: harm-reduction wikis
            weak_signal = sid in weak_rec  # drug.community (non-medical only)
            is_medical_cat = cat in MEDICAL_CATEGORIES
            is_rec_cat = cat in RECREATIONAL_CATEGORIES
            rec_tag = bool(tags & REC_TAGS)
            is_antibiotic = (cat == "Antimicrobial") or bool(tags & ANTIBIOTIC_TAGS)
            is_supplement = cat == "Supplement"
            is_otc = reg in ("otc", "rx_otc_dependent") or name in OTC_ALLOWLIST

            if strip_stereo(name) in NON_RECREATIONAL_OTC or name in NON_RECREATIONAL_OTC:
                # Pure OTC analgesic/antipyretic: a wiki listing it for overdose
                # safety isn't a recreational signal. Force OTC and drop the
                # aggregator's "common" tag so it leaves the recreational browse.
                cls = "otc"
                cur.execute("DELETE FROM tags WHERE substance_id = ? AND tag = 'common'", (sid,))
            elif rec_signal:
                # Genuine harm-reduction-wiki dose/duration → show it. A medical
                # drug here is dual_use (the literal "if PW has the data" rule).
                cls = "dual_use" if is_medical_cat else "recreational"
            elif is_antibiotic:
                # Antimicrobials are never recreational without a wiki signal —
                # checked before the weak/medical branches so a drug.community
                # clinical dose can't leak an antibiotic into recreational browse.
                cls = "non_recreational"
            elif is_medical_cat:
                # Medical drug with no wiki signal: dose is a prescriber's domain,
                # so medical_rx — even if drug.community lists a clinical dose.
                # OTC drugs (ibuprofen, cetirizine, …) keep their on-package dose.
                cls = "otc" if is_otc else "medical_rx"
            elif weak_signal or is_rec_cat or (rec_tag and not is_supplement):
                # Non-medical: drug.community dose / recreational category / RC tag.
                # A tag alone never outranks a Supplement category: Wikidata tags
                # every tryptophan derivative "tryptamine", and L-tryptophan is
                # sold beside vitamins.
                cls = "recreational"
            elif is_otc or is_supplement:
                cls = "otc"
            else:
                cls = "medical_rx"

            total = total_by_sid.get(sid)
            implausible = 1 if (total is not None and total > 1440) else 0
            cur.execute(
                "UPDATE substances SET display_class = ?, duration_implausible = ? WHERE id = ?",
                (cls, implausible, sid),
            )
            counts[cls] += 1
        return dict(counts)

    def link_metabolite_substances(self) -> dict[str, int]:
        """Resolve `metabolism.metabolite_name` onto the metabolite's own row.

        Runs late, after every merge/dedup has settled, so the ids it stores are
        final. Matching goes through the same surface a user's search would —
        canonical name, normalized name, alias — plus the parenthetical forms
        researchers write ("O-desmethyltramadol (M1)", "nordazepam
        (desmethyldiazepam)"), trying both the outer name and the
        parenthetical, since either half can be the one we carry.

        A miss is expected and fine: norfluoxetine, cotinine and dextrorphan are
        real metabolites we do not stock as substances, and they keep using the
        scalar columns. Never self-links (a substance is not its own metabolite).
        """
        lookup: dict[str, int] = {}
        for sid, canonical, normalized in self.cur.execute(
            "SELECT id, canonical_name, normalized_name FROM substances"
        ):
            lookup.setdefault(canonical.lower(), sid)
            lookup.setdefault(normalized.lower(), sid)
        for sid, alias in self.cur.execute("SELECT substance_id, alias FROM aliases"):
            lookup.setdefault(alias.lower(), sid)

        # A parenthetical that is just a study code — "(M1)", "(M2)" — names no
        # molecule, and matching on it links to whatever unrelated substance
        # happens to carry that alias: "N-desmethyltramadol (M1)" would resolve to
        # 3,4-DMMC, and a MDMB-4en-PINACA metabolite to Methylone. Rejected by
        # shape rather than by length, so genuine short names survive (mCPP,
        # HNK, ODV, 6-MAM).
        code_like = re.compile(r"^[A-Za-z]{0,2}\d{1,2}$")

        def candidates(name: str) -> list[str]:
            raw = (name or "").strip()
            outer = re.sub(r"\s*\([^)]*\)\s*$", "", raw).strip()
            inner = ""
            match = re.search(r"\(([^)]*)\)\s*$", raw)
            if match and not code_like.match(match.group(1).strip()):
                inner = match.group(1).strip()
            # Drop qualifier tails researchers append to a real name:
            # "lorazepam (3-hydroxylation)" -> "lorazepam".
            stripped = re.sub(r"\s*\(.*?\)", "", raw).strip()
            return [c for c in (raw, outer, inner, stripped) if c]

        linked = 0
        updates: list[tuple[int, int]] = []
        for row_id, substance_id, name in self.cur.execute(
            "SELECT id, substance_id, metabolite_name FROM metabolism"
            " WHERE metabolite_name IS NOT NULL AND metabolite_substance_id IS NULL"
        ).fetchall():
            for candidate in candidates(name):
                target = lookup.get(candidate.lower())
                if target is not None and target != substance_id:
                    updates.append((target, row_id))
                    linked += 1
                    break
        if updates:
            self.cur.executemany(
                "UPDATE metabolism SET metabolite_substance_id = ? WHERE id = ?", updates
            )
        return {"metabolite_links": linked}

    def backfill_citation_metadata(self) -> dict[str, int]:
        """Fill `citations.title` / `.year` from the verify cache.

        Upstream citations arrive with almost no titles and no years, so a real,
        resolvable DOI cited for the wrong paper passes every check: nothing
        downstream can see that `10.1002/dta.1389` is a two-page editorial and
        not the benzofuran assay paper its binding rows claim.
        `verify_citations.py` proves an identifier resolves and
        `citation_topicality.py` asks whether the paper is about the right
        molecule, but both read the cache directly, so without this the *app*
        has nothing to render and no reviewer reading the DB can spot it.

        Reads the committed snapshot (`data/sources/citation-verify-cache.json`,
        written by verify_citations.py --fetch), so this stays offline and
        reproducible. Only fills NULLs: a title parsed from the reference string
        itself is more specific than the registry's and wins.
        """
        path = REPO / "data/sources/citation-verify-cache.json"
        stats = {"citation_titles": 0, "citation_years": 0, "citation_unresolved": 0}
        if not path.exists():
            return stats
        cache = json.loads(path.read_text())
        rows = self.cur.execute(
            "SELECT id, doi, pmid FROM citations WHERE title IS NULL OR year IS NULL"
        ).fetchall()
        for cid, doi, pmid in rows:
            meta = None
            for key in (f"doi:{doi}" if doi else None, f"pmid:{pmid}" if pmid else None):
                if key and cache.get(key):
                    meta = cache[key]
                    break
            if not meta:
                stats["citation_unresolved"] += 1
                continue
            if meta.get("title"):
                cur = self.cur.execute(
                    "UPDATE citations SET title = ? WHERE id = ? AND title IS NULL",
                    (meta["title"], cid),
                )
                stats["citation_titles"] += cur.rowcount
            if meta.get("year"):
                cur = self.cur.execute(
                    "UPDATE citations SET year = ? WHERE id = ? AND year IS NULL",
                    (to_int(meta["year"]), cid),
                )
                stats["citation_years"] += cur.rowcount
        return stats

    def dedupe_metabolism(self) -> dict[str, int]:
        """Drop metabolism rows that a better-specified row supersedes.

        The active-metabolite research layer names metabolites the class
        enrichment files already named, and both land under the same source — so
        without this the detail card lists a metabolite twice, once with a
        half-life and a stated potency basis and once bare.

        Superseded means strictly less informative: no metabolite half-life AND
        no usable potency basis, while a sibling row for the same metabolite has
        one. Rows that merely *disagree* are kept, because that is often
        deliberate — oxycodone -> oxymorphone carries a 40x `receptor_affinity`
        row and a 10x `clinical` row, and collapsing those to one number is the
        conflation this whole workstream exists to undo.

        Grouping is on a normalized metabolite name (case, spaces, hyphens and a
        trailing parenthetical stripped), so "nordazepam" and "nordazepam
        (desmethyldiazepam)" are one metabolite.
        """
        rows = self.cur.execute(
            "SELECT id, substance_id, metabolite_name, metabolite_half_life_min,"
            " metabolite_potency_basis, fraction_of_clearance_pct, route,"
            " metabolite_mechanism_vs_parent FROM metabolism"
            " WHERE metabolite_name IS NOT NULL"
        ).fetchall()

        def key(substance_id: int, name: str, route: str | None = None) -> tuple:
            base = re.sub(r"\s*\([^)]*\)\s*$", "", name or "").strip()
            return (substance_id, re.sub(r"[\s\-]+", "", base).lower(), route)

        groups: dict[tuple, list[tuple]] = {}
        for row in rows:
            groups.setdefault(key(row[1], row[2], row[6]), []).append(row)

        def is_rich(row: tuple) -> bool:
            # A clearance fraction counts. Triazolam's two α-hydroxytriazolam rows
            # are the case: one carries the half-life and potency, the other the
            # 90% of clearance that runs through this pathway, and neither is
            # "strictly less informative" than the other. Dropping the second lost
            # the 90% outright — and there is no need to drop it, because the card
            # groups rows by metabolite and merges them into one statement.
            #
            # A classified mechanism counts too, for the same reason the second
            # pass's `informativeness` weights it above raw field count: it is the
            # gate on whether a metabolite may be folded into the parent's curve,
            # so a row carrying only that says more than one carrying only a
            # number. Without this the active-metabolite research layer's rows,
            # which often bring the classification and nothing else, are deleted
            # here, *before* the second pass that knows how to value them.
            # Dextromethorphan → dextrorphan is the case: dropping its cited
            # `divergent` row leaves the bare `scaled` one, misstating a metabolite
            # whose whole point is that it acts on a different axis.
            return (
                row[3] is not None
                or (row[4] not in (None, "unknown"))
                or row[5] is not None
                or (row[7] not in (None, "unknown"))
            )

        doomed: list[int] = []
        for members in groups.values():
            if len(members) < 2 or not any(is_rich(m) for m in members):
                continue
            doomed += [m[0] for m in members if not is_rich(m)]

        # Second pass: true duplicates — same metabolite, same enzyme, same
        # potency basis — where neither row says anything the other doesn't.
        # Keyed on basis so oxycodone's two oxymorphone rows survive: they share
        # a metabolite and an enzyme but measure different things.
        exact = self.cur.execute(
            "SELECT id, substance_id, metabolite_name, enzyme, metabolite_potency_basis,"
            " metabolite_mechanism_vs_parent,"
            " metabolite_half_life_min, metabolite_potency_vs_parent_pct,"
            " formation_fraction_pct, citation_id, notes, route FROM metabolism"
            " WHERE metabolite_name IS NOT NULL"
        ).fetchall()
        exact_groups: dict[tuple, list[tuple]] = {}
        for row in exact:
            if row[0] in doomed:
                continue
            enzyme = re.sub(r"\s*\([^)]*\)", "", row[3] or "")
            enzyme = re.sub(r"[\s\-]+", "", enzyme).lower()
            basis = row[4] if row[4] not in (None, "unknown") else None
            exact_groups.setdefault(key(row[1], row[2], row[11]) + (enzyme, basis), []).append(row)

        def informativeness(row: tuple) -> int:
            # A classified mechanism outweighs raw field count: between a row
            # carrying `potency = 0.0` with mechanism `unknown` and one carrying
            # `divergent` with no potency, the second says more, and counting
            # non-null fields alone would pick the first.
            score = sum(1 for field in row[6:] if field is not None)
            if row[5] not in (None, "unknown"):
                score += 2
            if row[4] not in (None, "unknown"):
                score += 1
            return score

        for members in exact_groups.values():
            if len(members) < 2:
                continue
            members = sorted(members, key=informativeness, reverse=True)
            doomed += [m[0] for m in members[1:]]

        if doomed:
            self.cur.executemany("DELETE FROM metabolism WHERE id = ?", [(i,) for i in doomed])

        # What survives can still contradict itself, and that must not be silent:
        # the read path returns every row, so two rows classifying one metabolite
        # `scaled` and `divergent` render as two statements disagreeing about
        # whether it is the same drug at a different strength. `unknown` beside a
        # classification is not a contradiction — it is one row declining to say —
        # so only genuine opposites are counted. These cannot be resolved
        # mechanically: picking the survivor means checking whether each row's
        # citation actually supports the claim attached to it, and in the pairs
        # examined so far it often did not.
        surviving = self.cur.execute(
            "SELECT substance_id, metabolite_name, route, metabolite_mechanism_vs_parent"
            " FROM metabolism WHERE metabolite_name IS NOT NULL"
            " AND metabolite_mechanism_vs_parent IN ('scaled', 'divergent')"
        ).fetchall()
        claims: dict[tuple, set[str]] = {}
        for substance_id, name, route, mechanism in surviving:
            claims.setdefault(key(substance_id, name, route), set()).add(mechanism)
        contradictions = sum(1 for v in claims.values() if len(v) > 1)
        return {"metabolism_superseded": len(doomed), "metabolism_contradictions": contradictions}

    def curate_common_card(self) -> dict[str, int]:
        """Make the Library's "Common" card a curated set, not an aggregator dump.

        Drops every upstream `common` tag and re-asserts it (source = piru-curated)
        for exactly ``COMMON_CARD_ALLOWLIST``. Runs AFTER dedup + classification so
        it acts on the final survivors. Any allowlist name that resolves to no
        substance is returned in ``missing`` (no silent drops — a merge/rename that
        orphans an entry surfaces in the build report)."""
        cur = self.cur
        cur.execute("DELETE FROM tags WHERE tag = 'common'")
        added = 0
        missing: list[str] = []
        for name in sorted(COMMON_CARD_ALLOWLIST):
            sid = self.substance_ids.get(normalise(name))
            if sid is None:
                missing.append(name)
                continue
            self.add_tag(sid, "piru-curated", "common")
            added += 1
        if missing:
            print(f"  curate_common_card MISSING: {missing}", file=sys.stderr)
        return {"common_tagged": added, "missing": len(missing)}

    def ingest_enrichment(self, path: Path) -> None:
        """Deep-pharma enrichment from the agent swarm. source = peer-review-primary
        for per-compound records (they cite primary literature per fact). For PDSP-sourced
        binding rows specifically (heuristic: target listed without further detail), keep
        peer-review-primary — the canonical source-tag system uses the reference, not the
        upstream aggregator. PDSP as a separate source is reserved for direct PDSP-DB pulls."""
        if not path.exists():
            return
        # Loud, not lenient. These files are committed repo data, so a parse error is
        # a build error: swallowing one drops every substance in the file with no
        # output, and nobody notices the missing records.
        try:
            data = json.loads(path.read_text())
        except json.JSONDecodeError as error:
            raise SystemExit(f"{path}: malformed JSON — {error}") from error
        if not isinstance(data, list):
            raise SystemExit(f"{path}: expected a list of records, got {type(data).__name__}")
        class_ids: dict[str, int] = {}
        # Resolved after the loop, not inside it. Fifteen of the eighteen
        # enrichment files declare their class context in the LAST record, so a
        # link made while walking the file finds an empty `class_ids` and is
        # silently dropped — which is why only the three files that happen to
        # declare it first had any members at all. Deferring the resolution
        # rather than pre-scanning keeps insertion order byte-identical, which
        # the PSID family assignment depends on.
        pending_class_links: list[tuple[int, str]] = []
        slug = "peer-review-primary"
        for rec in data:
            if not isinstance(rec, dict):
                continue
            if rec.get("is_class_context"):
                cid = self.add_class_context(rec, source_slug=slug)
                if cid:
                    class_ids[rec.get("class_context_id") or rec.get("slug")] = cid
                continue
            name = rec.get("name")
            if not name:
                continue
            sid = self.upsert_substance(
                name,
                aliases=rec.get("aliases_added") or [],
                inchikey=rec.get("inchikey"),
                pubchem_cid=to_int(rec.get("pubchem_cid")),
                cas=rec.get("cas"),
                iupac=rec.get("iupac_name"),
                smiles=rec.get("smiles"),
                source_slug=slug,
            )
            if sid is None:
                continue
            for tag in rec.get("tags_to_add") or []:
                self.add_tag(sid, slug, tag, confidence=rec.get("confidence"))
            pharm = rec.get("pharmacology") or {}
            for b in pharm.get("binding") or []:
                self.add_binding(sid, slug, b)
            for f in pharm.get("functional") or []:
                self.add_functional(sid, slug, f)
            for b in pharm.get("biased_agonism") or []:
                self.add_biased(sid, slug, b)
            for o in pharm.get("receptor_oligomerisation") or []:
                self.add_oligomer(sid, slug, o)
            if pharm.get("downstream_signalling"):
                self.add_downstream(
                    sid,
                    slug,
                    pharm["downstream_signalling"],
                    citation=pharm.get("downstream_signalling_reference"),
                )
            for n in pharm.get("neuroimaging") or []:
                self.add_neuroimaging(sid, slug, n)
            human_pk = rec.get("human_pk") or {}
            for r in human_pk.get("routes") or []:
                self.add_pk_route(sid, slug, r)
            for c in human_pk.get("concentration_effect") or []:
                self.add_conc_effect(sid, slug, c)
            # The PARENT molecule's own elimination half-life, kept distinct from
            # the parent+metabolite washout that sources routinely quote as if it
            # were the parent's. Fluoxetine is the motivating case: "16 days" is
            # norfluoxetine-inclusive, while fluoxetine itself runs ~1-4 days
            # acute. The metabolite's half-life rides on the metabolism row.
            if rec.get("parent_half_life_min") is not None:
                self.add_half_life(
                    sid,
                    slug,
                    to_float(rec.get("parent_half_life_min")),
                    rec.get("parent_half_life_reference"),
                )
            for m in rec.get("metabolism") or []:
                self.add_metabolism(sid, slug, m)
            for d in rec.get("drug_interactions_pk") or []:
                self.add_ddi(sid, slug, d)
            for o in rec.get("off_targets") or []:
                self.add_off_target(sid, slug, o)
            pgx = rec.get("pharmacogenetics") or {}
            for gene in pgx.get("relevant_genes") or []:
                self.add_pgx(
                    sid,
                    slug,
                    gene,
                    pgx.get("phenotype_effects") or "",
                    citation=pgx.get("reference"),
                )
            if isinstance(rec.get("tolerance_and_dependence"), dict):
                # Prose only, and the tolerance table is read for its numbers;
                # see add_tolerance.
                self.stats["tolerance_unrenderable"] += 1
            cid_slug = rec.get("class_context_id")
            if cid_slug:
                pending_class_links.append((sid, cid_slug))

        for sid, cid_slug in pending_class_links:
            class_id = class_ids.get(cid_slug)
            if class_id is not None:
                self.link_substance_class(sid, class_id)

    # ---- manifest ----

    def finalise(
        self,
        content_version: str,
        generator_version: str,
        substance_count: int,
        sources_summary: dict,
    ) -> None:
        for k, v in [
            ("schema_version", "7"),
            ("content_version", content_version),
            ("generated_at", datetime.now(UTC).isoformat()),
            ("generator_version", generator_version),
            ("substance_count", str(substance_count)),
            ("bdpm_extract_date", BDPM_EXTRACT_DATE),
        ]:
            self.cur.execute("INSERT INTO manifest(key, value) VALUES (?, ?)", (k, v))
        self.cur.execute(
            "INSERT INTO manifest(key, value) VALUES (?, ?)",
            ("sources_summary", json.dumps(sources_summary, sort_keys=True)),
        )


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def main() -> int:
    check_external_sources()
    OUT_SQLITE.parent.mkdir(parents=True, exist_ok=True)
    if OUT_SQLITE.exists():
        OUT_SQLITE.unlink()

    db = sqlite3.connect(str(OUT_SQLITE))
    db.executescript(SCHEMA_SQL)
    build = Build(db)
    build.seed_sources()
    build.seed_effect_vocab()

    # Curated per-substance files first, so curated chemical identifiers win the
    # COALESCE in upsert_substance and curated names seed the wikidata allowlist.
    curated_names = set(build.ingest_curated_substances(CURATED_DIR))
    print(
        f"After curated ({build.stats.get('curated_files', 0)} files): {build.stats}",
        file=sys.stderr,
    )
    shulgin_names = build.ingest_shulgin_monographs_identity(SHULGIN_MONOGRAPHS)
    print(f"After Shulgin monograph identity: {len(shulgin_names)} compounds", file=sys.stderr)
    taxonomy_names = build.ingest_catalog_taxonomy_identity(CATALOG_TAXONOMY)
    print(f"After catalog taxonomy identity: {len(taxonomy_names)} seeded", file=sys.stderr)

    if SOURCED.exists():
        build.ingest_sourced_substances(
            SOURCED, known_names=curated_names | shulgin_names | taxonomy_names
        )
        print(f"After sourced (per-record attribution): {build.stats}", file=sys.stderr)
    else:
        print(
            f"WARNING: {SOURCED} not found; falling back to merged JSON with piru-curated attribution.",
            file=sys.stderr,
        )
        build.ingest_bundled_substances(BUNDLED)
        print(f"After bundled (fallback): {build.stats}", file=sys.stderr)

    build.ingest_psychonautwiki_snapshot(PSYCHONAUTWIKI)
    print(f"After psychonautwiki: {build.stats}", file=sys.stderr)

    build.ingest_drug_community(DRUG_COMMUNITY)
    build.ingest_drug_community_experiential(DRUG_COMMUNITY_SPECTRA, DRUG_COMMUNITY_EFFECTS)
    build.ingest_freeodwiki(FREEODWIKI)
    print(f"After drug.community: {build.stats}", file=sys.stderr)

    # Substance-independent: the session-note descriptor vocabulary.
    build.ingest_subfxonex(SUBFXONEX)
    print(f"After SubFxOnEx: {build.stats}", file=sys.stderr)

    for f in sorted(ENRICHMENT_DIR.glob("*.json")):
        before = dict(build.stats)
        build.ingest_enrichment(f)
        delta = {
            k: build.stats[k] - before.get(k, 0)
            for k in build.stats
            if build.stats[k] != before.get(k, 0)
        }
        print(f"  + {f.name}: {delta}", file=sys.stderr)

    # External datasource ingest (pyrls/medtap = medical catalog + regulatory +
    # indications/contraindications/mechanism; benzos = diazepam-equivalency;
    # nps = chemical identifiers only). Runs before promote_via_tags so pyrls
    # categories participate in tag-fallback, and before classify_compounds so
    # regulatory_status is final.
    build.ingest_pyrls(PYRLS_EXT)
    print(f"After pyrls: {build.stats}", file=sys.stderr)
    build.ingest_medtap(MEDTAP_EXT)
    print(f"After medtap: {build.stats}", file=sys.stderr)
    v7_cat = open_pharma_v7.ingest_catalog(build)
    print(f"After open-pharma v7 catalog: {v7_cat}", file=sys.stderr)
    build.ingest_nps(NPS_EXT)
    print(
        f"After nps (identifier backfill): {build.stats.get('nps_identifier_matches', 0)} matches",
        file=sys.stderr,
    )

    # Last of the sources that carry substance data. It joins by a hand-reviewed
    # slug -> name map and creates no substance, so it needs every source that
    # can add one to have run — a name resolved against a half-built catalog
    # would report as unmatched and drop the article. Still ahead of the
    # class-mechanism pass, whose "no measured row for this target" skip is what
    # keeps a class generalisation from sitting beside a measurement.
    build.ingest_dosewiki(DOSEWIKI)
    taxonomy_meta = build.ingest_catalog_taxonomy_metadata(CATALOG_TAXONOMY)
    print(f"Catalog taxonomy metadata: {taxonomy_meta}", file=sys.stderr)
    shulgin_dosing = build.ingest_shulgin_monographs_dosing(SHULGIN_MONOGRAPHS)
    print(f"Shulgin monograph dosing: {shulgin_dosing}", file=sys.stderr)

    # Every source that carries a dose or a timeline has spoken. The gates
    # judge each row on its own terms — a class ceiling, an absorption floor —
    # and delete what fails, so a claim no other source contests cannot ship on
    # the strength of being uncontested. Before dedup, so the survivors are
    # what merges.
    # The report is written at the end of the build, once the later gates
    # (cross-source outliers, foreign scripts) have added theirs.
    gate_result = dose_gates.run(build.cur)
    print(f"Dose gates: {len(gate_result.hits)} row(s) deleted", file=sys.stderr)

    # Curated MOA prose + bindings (relocated from the iOS Swift file). Runs
    # AFTER every substance exists so names resolve regardless of origin.
    build.ingest_curated_mechanisms(MECHANISMS)
    print(
        f"After curated mechanisms: {build.stats.get('curated_mechanisms', 0)} ingested",
        file=sys.stderr,
    )

    # Flagship pharmacology seed: graded Vd / Kᵢ / EC₅₀ with per-value confidence.
    # After curated mechanisms so its bindings union with measured rows on existing substances.
    build.ingest_pharmacology_flagship(FLAGSHIP_PHARMA)
    print(
        f"After flagship pharmacology: {build.stats.get('flagship_bindings', 0)} bindings, "
        f"{build.stats.get('flagship_pk_routes', 0)} pk_routes",
        file=sys.stderr,
    )

    # Class-level targets, fanned out per member. LAST of the binding passes on purpose: it
    # writes a row only where no source measured that target, so it must see the final panel.
    build.ingest_mechanism_lines(MECHANISM_LINES)
    print(
        f"After mechanism lines: {build.stats.get('mechanism_lines', 0)} written, "
        f"{build.stats.get('mechanism_lines_superseded', 0)} superseded by a curated record",
        file=sys.stderr,
    )
    build.ingest_class_mechanisms(CLASS_MECHANISMS)
    print(
        f"After class mechanisms: {build.stats.get('class_mechanism_prose', 0)} prose rows + "
        f"{build.stats.get('class_mechanism_bindings', 0)} bindings written; skipped "
        f"{build.stats.get('class_mechanism_prose_skipped', 0)} already-described languages and "
        f"{build.stats.get('class_mechanism_bindings_skipped', 0)} already-measured targets",
        file=sys.stderr,
    )

    # Tag-fallback pass: any substance currently in (or resolving to) "Other"
    # whose tags identify a specific class gets an additional piru-curated
    # category row so it leaves the Other bucket. Peptide is the main case
    # (entries tagged 'peptide' with category=Other).
    promoted = build.promote_via_tags()
    print(f"Tag-fallback promotion: {promoted}", file=sys.stderr)

    # Merge brand/generic duplicate records (Vyvanse→Lisdexamfetamine, …) that
    # arrived from different sources and never matched. Must run after all
    # ingest so both members exist, and before classify so the survivor is
    # classified once.
    # De-Greek any capital-Greek look-alike that slipped into a canonical_name
    # via a non-upsert path (ΑMT → AMT). Runs before dedup so a de-Greeked name
    # that now equals a Latin twin can merge.
    greeked = build.fold_greek_capital_display_names()
    print(f"Greek-capital display fold: {greeked}", file=sys.stderr)

    # Rejoin systematic names that upstream split on their own commas
    # ("N" + "N-dimethyltryptamine"). Runs BEFORE dedup_substances, which links
    # substances by alias — fragments make that linking noisy.
    alias_repair = build.repair_comma_split_aliases()
    print(f"Comma-split alias repair: {alias_repair}", file=sys.stderr)

    deduped = build.dedup_substances()
    print(f"Substance dedup: {deduped}", file=sys.stderr)

    # Consolidate verified same-compound clusters the structural dedup leaves
    # split (RC analogues under code names with no/clashing InChIKeys). Runs
    # after dedup so it operates on the survivors.
    forced = build.apply_forced_merges()
    print(f"Forced merges: {forced}", file=sys.stderr)

    # Fold rows hand-tagged `duplicate-of-<X>` by prior enrichment into their
    # target (the structural dedup misses them — stub/clashing InChIKey). Runs
    # after forced merges so it operates on survivors; honors _DO_NOT_MERGE.
    self_dups = build.merge_self_flagged_duplicates(
        protect_norms={normalise(n) for n in curated_names}
    )
    print(f"Self-flagged duplicate merges: {self_dups}", file=sys.stderr)

    # Fold `<base>-<route>` name-suffix variants (Fluticasone-nasal,
    # Hydrocortisone-topical, Beclomethasone-inhaled …) into a single parent
    # `<base>`, moving the route out of the name into the `route` column. Runs
    # after dedup/forced-merges so it operates on survivors, and before
    # classify so the merged parent is classified once from final signals.
    collapsed = build.collapse_route_suffixes()
    print(f"Route-suffix collapse: {collapsed}", file=sys.stderr)

    # Fold curated salt variants (Magnesium Citrate/Glycinate/…, Lithium
    # Carbonate/orotate) into a shared parent, tagging each variant's dose ladder
    # with its `salt_form`. Same placement rationale as route collapse: after
    # dedup (operate on survivors), before classify (parent classified once).
    brands = build.fold_curated_brands()
    if brands["merged"]:
        print(f"Curated brands folded into their parent: {brands['merged']}", file=sys.stderr)
        for name in brands["names"]:
            print(f"  {name}", file=sys.stderr)

    salts = build.fold_salt_families()
    print(f"Salt-family folding: {salts}", file=sys.stderr)

    # Stamp curated salt_rank (default-salt intent) + elemental_fraction onto the
    # salt-tagged dose rows. Must run right after folding (so the salt_form tags
    # exist) and asserts full coverage. The loader consumes salt_rank: it selects
    # and orders a substance's salt forms by it (see SubstanceStore.swift), for a
    # data-driven — not alphabetical — default salt.
    salt_meta = build.apply_salt_metadata()
    print(f"Salt metadata: {salt_meta}", file=sys.stderr)

    # Fold curated stereoisomer variants (Esketamine→Ketamine, Dexmethylphenidate→
    # Methylphenidate, Armodafinil→Modafinil, …) into their racemic parent, tagging
    # each variant's dose ladder with its `isomer` code. Same window as the salt
    # fold: after dedup (operate on survivors), before classify (parent classified
    # once). Must precede stub/junk drops so a dose-less enantiomer folds into its
    # parent as an alias instead of being dropped.
    isomers = build.fold_isomer_families()
    print(f"Isomer-family folding: {isomers}", file=sys.stderr)

    # Remove non-substance junk (enzyme/reagent names, hoaxes) and inert/fake
    # compounds (no dose data, no curated file). Runs after dedup/merges so a
    # junk row that was an unmerged duplicate has already folded.
    junk = build.drop_junk_and_inert(protect_norms={normalise(n) for n in curated_names})
    print(f"Junk/inert removal: {junk}", file=sys.stderr)

    # Adjudicated removals (data/curated/removed-substances.json): compounds that
    # are not physiologically active substances anyone doses, plus rows carrying
    # no pharmacology at all. Deliberately UNPROTECTED by the curated layer —
    # see drop_removed_substances. Same window as the junk drop: after dedup, so
    # a removal that was an unmerged duplicate has already folded into its
    # survivor, and before classify/stub-flagging so the counts reflect reality.
    adjudicated = build.drop_removed_substances(REMOVED_SUBSTANCES)
    print(f"Adjudicated removals: {adjudicated}", file=sys.stderr)

    # Drop content-less wikidata long-tail stubs (no dose/effect/mechanism/
    # indication/binding/duration and no recreational provenance). Runs after
    # dedup so unmerged-duplicate stubs have already folded into their survivor,
    # and after external ingest so pyrls/medtap data counts as content.
    dropped = build.drop_orphan_stubs(
        protect_norms={normalise(n) for n in curated_names | shulgin_names | taxonomy_names}
    )
    print(f"Orphan stub drop: {dropped}", file=sys.stderr)

    # Purge systematic/IUPAC/salt-form chemistry-noise aliases from the FINAL
    # table. Runs AFTER dedup so these still served as merge match keys
    # (e.g. "Lisdexamfetamine dimesylate" linking brand→generic) but never reach
    # the app as alias-subtitle clutter. Chemists get the IUPAC/CID via the
    # detail view's dedicated chemistry fields instead.
    purged = 0
    for rowid, alias in build.cur.execute("SELECT rowid, alias FROM aliases").fetchall():
        if (
            is_chemnoise_alias(alias)
            and normalise(alias) not in build.salt_alias_protect
            and normalise(alias) not in build.isomer_alias_protect
        ):
            build.cur.execute("DELETE FROM aliases WHERE rowid=?", (rowid,))
            purged += 1
    print(f"Chemnoise alias purge: {purged}", file=sys.stderr)

    # Capitalise chemical-code aliases for display the same way names are
    # (2cb→2CB, 4-ho-met→4-HO-MET) — chem_caps only touches digit-bearing codes.
    # The display column only; search uses alias_normalized, so findability is
    # untouched. The app further collapses casing/hyphen variants for display.
    capped = 0
    for rowid, alias in build.cur.execute("SELECT rowid, alias FROM aliases").fetchall():
        fixed = chem_caps(alias)
        if fixed != alias:
            build.cur.execute("UPDATE aliases SET alias = ? WHERE rowid = ?", (fixed, rowid))
            capped += 1
    print(f"Alias chem-caps: {capped}", file=sys.stderr)

    # Purge per-substance wrong tags inherited from sources / merged-in stubs
    # (see _TAG_BLOCKLIST). Runs after dedup so it catches tags carried over by
    # the merge, and before classify_compounds (the dropped tags are not the
    # ones establishing these substances' recreational lineage).
    tags_purged = 0
    for sid, cname in build.cur.execute("SELECT id, canonical_name FROM substances").fetchall():
        blocked = _TAG_BLOCKLIST.get(normalise(cname))
        if not blocked:
            continue
        for tag in blocked:
            cur = build.cur.execute("DELETE FROM tags WHERE substance_id=? AND tag=?", (sid, tag))
            tags_purged += cur.rowcount
    print(f"Tag blocklist purge: {tags_purged}", file=sys.stderr)

    # Keep the "Research Chemicals" group genuine: drop the over-applied
    # research-chemical tag from peptides (own family) and well-established
    # compounds (popularity >= 0.3 — psilocin, 5-MeO-DMT, phenibut, GLP-1/healing
    # peptides). Runs after dedup + popularity are final.
    rc_purged = build.purge_overbroad_research_chemical_tag()
    print(f"Research-chemical tag purge: {rc_purged}", file=sys.stderr)

    # Drop the generic PIHKAL/TIHKAL index link where the specific chapter is
    # also cited (the "TIHKAL referenced twice" case). Identifier/database-page
    # citations were already filtered at cite(); this is the per-substance dedup
    # that needs the full reference set.
    book_pruned = build.prune_generic_book_citations()
    print(f"Generic book-citation prune: {book_pruned}", file=sys.stderr)

    # Drop links the validator (pipeline/audit/validate_links.py) confirmed dead
    # so no 404 ships. The committed link-cache.json is the proof of what we
    # checked; rerun the validator after data changes to refresh it.
    dead_dropped = build.drop_dead_citations(LINK_CACHE)
    print(f"Dead-citation drop: {dead_dropped}", file=sys.stderr)

    # Dedup the categories table — upstream merges left duplicate
    # (substance_id, category) pairs (MDMA carried "Empathogen" ×3), which skews
    # any category-count / exemplar logic that joins it.
    cat_dupes = build.cur.execute(
        "DELETE FROM categories WHERE rowid NOT IN "
        "(SELECT MIN(rowid) FROM categories GROUP BY substance_id, category)"
    ).rowcount
    print(f"Duplicate category rows removed: {cat_dupes}", file=sys.stderr)

    _pubchem_props = (
        json.loads(PUBCHEM_PROPERTIES.read_text()) if PUBCHEM_PROPERTIES.exists() else {}
    )
    _pubchem_ik_props = (
        json.loads(PUBCHEM_PROPERTIES_BY_INCHIKEY.read_text())
        if PUBCHEM_PROPERTIES_BY_INCHIKEY.exists()
        else {}
    )

    # Reconcile chemical identifiers against PubChem (snapshot:
    # data/sources/identifier-corrections.json, refresh via
    # reconcile_identifiers_pubchem.py). The catalog's identifiers are corrupt in
    # both directions — LLM-fabricated InChIKeys (enrichment) and wrong-regioisomer
    # SMILES (NPS vendor dump) — so each correction names the field PubChem found
    # wrong. Runs before the CID fill so resolution keys off the corrected key.
    if IDENTIFIER_RECONCILE.exists():
        rec = apply_identifier_reconciliation(
            build.cur.connection, json.loads(IDENTIFIER_RECONCILE.read_text())
        )
        print(
            f"Identifier reconciliation (PubChem): inchikey={rec['inchikey']} smiles={rec['smiles']}",
            file=sys.stderr,
        )
    # Curated manual layer for substances the reconciler couldn't auto-resolve
    # (no PubChem/CAS corroboration). Applied after — manual wins. Keys starting
    # with "_" (e.g. _comment) are metadata, not corrections.
    if IDENTIFIER_RECONCILE_MANUAL.exists():
        manual = {
            k: v
            for k, v in json.loads(IDENTIFIER_RECONCILE_MANUAL.read_text()).items()
            if not k.startswith("_")
        }
        rec_m = apply_identifier_reconciliation(build.cur.connection, manual, set_cid=True)
        print(
            f"Identifier reconciliation (manual): inchikey={rec_m['inchikey']} "
            f"smiles={rec_m['smiles']} cas={rec_m['cas']} formula={rec_m['formula']} "
            f"cid={rec_m['cid']}",
            file=sys.stderr,
        )

    if unmatched := Build.unmatched_dose_exceptions():
        raise SystemExit(
            "dose-source-exceptions.json names records no source carries — delete or re-key:\n  "
            + "\n  ".join(unmatched)
        )

    corrected = build.apply_dosewiki_identity_corrections()
    print(
        f"dose.wiki identity corrections: {corrected} column(s) on self-contradicting rows, "
        f"{build.stats['dosewiki_stereo_conflict']} stereo conflict(s) left to a person",
        file=sys.stderr,
    )

    # Backstop for the correction files above: anything RDKit still can't parse
    # is not a structure, and every downstream consumer degrades silently on it.
    # Drop it and say so, before the structural pass tries to key off it.
    unparseable = reject_unparseable_smiles(build.cur.connection)
    print(f"Unparseable SMILES dropped: {len(unparseable)}", file=sys.stderr)
    for bad_name, bad_smiles in unparseable:
        print(f"  NOT A STRUCTURE, smiles nulled: {bad_name} — {bad_smiles}", file=sys.stderr)

    # Same molecule, two rows, no shared name — the class every text-keyed merge
    # misses. Must run AFTER identifier reconciliation: the pairs are verified by
    # recomputing a structural key from the SMILES, and a row whose structure was
    # only just corrected keys off its counterion until that correction lands
    # Still before PSID assignment, so merges don't churn identities.
    structural = build.apply_structural_duplicate_merges(STRUCTURAL_DUPLICATES)
    print(f"Structural duplicate merges: {structural}", file=sys.stderr)

    # Fill pubchem_cid for substances that have an InChIKey but no CID, keyed by
    # InChIKey (exact structural match → CID↔InChIKey-consistent by construction).
    # Lifts CID coverage so the free-base correction below — and the property
    # enrichment — reach far more of the catalog. Snapshot:
    # data/sources/pubchem-cids.json (refresh via fetch_pubchem_cids.py).
    if PUBCHEM_CIDS.exists():
        cid_res = apply_pubchem_cids(build.cur.connection, json.loads(PUBCHEM_CIDS.read_text()))
        print(
            f"PubChem CIDs filled from InChIKey: {cid_res['filled']} "
            f"(skipped-unverifiable={cid_res['skipped_unverifiable']}, "
            f"formula-rejected={len(cid_res['rejected'])})",
            file=sys.stderr,
        )
        for r in cid_res["rejected"]:
            print(f"  formula mismatch, CID not filled: {r}", file=sys.stderr)

    # Correct verified-wrong chemical identifiers (wrong PubChem CID / InChIKey)
    # before the free-base override, so the corrected CID drives that lookup.
    id_fixes = apply_identifier_corrections(build.cur.connection, _pubchem_props)
    print(f"Identifier corrections: {len(id_fixes)}", file=sys.stderr)
    for name, change in sorted(id_fixes.items()):
        print(f"  {name}: {change}", file=sys.stderr)

    # Replace salt-form formula/MW with the PubChem free base keyed by CID (the
    # stored CID *is* the free base — DMT 6089 = C12H16N2). Sources hand us salts
    # (DMT·HCl, MDMA·HCl, LSD tartrate, amphetamine sulfate); the displayed doses
    # are free-base-scale, so salt chemistry is inconsistent with them. Only verified
    # clean desalts are applied — wrong CIDs are skipped. Snapshot:
    # data/sources/pubchem-properties.json (refresh via fetch_pubchem_properties.py).
    if _pubchem_props:
        fb = apply_pubchem_freebase(build.cur.connection, _pubchem_props)
        print(
            f"PubChem formula: trusted={fb['trusted']} desalted={fb['desalted']} "
            f"unverified-skipped={len(fb['flagged'])} unverified-no-formula={fb['unverified_no_formula']}",
            file=sys.stderr,
        )
        for f in fb["flagged"]:
            print(f"  unverified CID, kept existing: {f}", file=sys.stderr)

        # Computed physicochemical descriptors (logP/TPSA/HBA/HBD) from the same
        # CID-keyed snapshot. Verified CIDs only — PubChem's consistent method
        # supersedes NPS-DataHub here; NPS keeps logD/pKa/LD50/mp/bp.
        pc = apply_pubchem_computed(build.cur.connection, _pubchem_props, _pubchem_ik_props)
        print(
            f"PubChem computed: logp={pc['logp']} tpsa={pc['tpsa']} "
            f"hba={pc['hba']} hbd={pc['hbd']} iupac={pc['iupac']}",
            file=sys.stderr,
        )

    # Re-seat bare-proton salts ("[Cl-].<base>.[H+]") onto a properly protonated
    # heteroatom. InChIKey-identical by construction, so nothing re-keys; it only
    # stops the Chemistry card drawing a free H+ beside the molecule.
    proton_fixes = normalize_protonation_smiles(build.cur.connection)
    print(f"Bare-proton SMILES normalized: {len(proton_fixes)}", file=sys.stderr)
    for pname, _old, _new in proton_fixes:
        print(f"  {pname}", file=sys.stderr)

    # The offline complement to apply_pubchem_freebase: where the SMILES and the
    # InChIKey agree and only the FORMULA dissents, the formula loses. This is
    # what keeps a hydrochloride mass off a free-base structure when the CID
    # isn't in the committed PubChem snapshot (theobromine would carry 216.63 for a
    # compound that weighs 180.16, and that mass feeds PKModel's molar math).
    formula_fixes = reconcile_formula_from_structure(build.cur.connection)
    print(
        f"Formula from structure: desalted={len(formula_fixes['desalted'])} "
        f"backfilled={len(formula_fixes['filled'])} "
        f"conflicts-left-alone={len(formula_fixes['conflicts'])}",
        file=sys.stderr,
    )
    for fname, old_f, new_f in formula_fixes["desalted"]:
        print(f"  desalted {fname}: {old_f} → {new_f}", file=sys.stderr)
    # A three-way disagreement between name, structure and formula is editorial —
    # printed so it stays visible instead of being silently resolved the wrong way.
    for fname, old_f, new_f in formula_fixes["conflicts"]:
        print(
            f"  CONFLICT, formula kept: {fname}: stored {old_f} vs structure {new_f}",
            file=sys.stderr,
        )

    # Recompute molecular_weight from the formula — backfill a missing mass
    # (Diazepam et al. arrived with a formula but null MW, breaking occupancy) and
    # correct a salt mass left on a free-base formula (amphetamine, MDMA). Runs
    # after all formula corrections so the formula is final. Source-independent.
    fm = reconcile_formula_mass(build.cur.connection)
    print(
        f"Formula↔mass reconciled: {fm['changed']} corrected, {fm['filled']} backfilled",
        file=sys.stderr,
    )
    for c in fm["names"] + fm["filled_names"]:
        print(f"  {c}", file=sys.stderr)

    # 2D skeletal-diagram coordinates for the Chemistry card's molecule hero
    # (offline, via OpenBabel). Runs after every smiles-mutating pass above
    # (identifier reconciliation, PubChem free-base correction) so it draws
    # the final structure, not a since-corrected one.
    build.ingest_molecule_shapes()
    print(
        f"Molecule shapes: {build.stats.get('molecule_shapes', 0)} generated, "
        f"{build.stats.get('molecule_shapes_failed', 0)} failed to parse",
        file=sys.stderr,
    )

    # Drop exact-duplicate pharmacokinetic rows (alprazolam's five identical
    # "oral F 85%" rows from repeated enrichment ingest).
    pkd = dedup_pk_routes(build.cur.connection)
    print(f"Duplicate pk_routes dropped: {pkd['dropped']}", file=sys.stderr)

    # Enforce the derivation layer's single-hop rule: drop any pk_reference whose
    # target itself carries a pk_reference (no transitive borrow). Runs after all
    # merges so a merge-created chain is caught too.
    ptx = reject_transitive_pk_references(build.cur.connection)
    if ptx["dropped"]:
        print(f"Transitive/unresolved pk_references dropped: {ptx['dropped']}", file=sys.stderr)
        for n in ptx["names"]:
            print(f"  {n}", file=sys.stderr)

    # A membership whose substance's own category contradicts the class is a
    # false claim; the enrichment files tag comparison compounds with the class
    # of the file they appear in. Runs after all merges.
    medtap_pk = ingest_medtap_pk(build, MEDTAP_PK)
    print(
        f"MedTAP label PK: {medtap_pk['half_lives']} half-lives, "
        f"{medtap_pk['pk_routes']} pk_routes "
        f"({medtap_pk['unresolved']} unresolved, "
        f"{medtap_pk['adjudicated_out']} adjudicated out, "
        f"{len(medtap_pk['isomer_labels'])} single-isomer labels dropped)",
        file=sys.stderr,
    )
    for line in medtap_pk["isomer_labels"]:
        print(f"  isomer label, not the racemate: {line}", file=sys.stderr)

    # Curated class-pair rules are the sole source of interaction_rules.
    # Never ingest TripSit's non-commercial combination matrix here.
    curated_rules = build.ingest_interaction_rules()
    print(f"Curated class-pair rules: {curated_rules}", file=sys.stderr)

    assert_binding_actions_are_decodable(build.cur.connection)

    pruned = prune_class_memberships(build.cur.connection)
    print(f"Class memberships pruned: {pruned['dropped']}", file=sys.stderr)
    for name in pruned["names"][:12]:
        print(f"  {name}", file=sys.stderr)

    voice = enforce_voice_rule(build.cur.connection)
    print(f"Voice-rule rewrites: {voice['rewritten']}", file=sys.stderr)

    spelling = enforce_us_english(build.cur.connection)
    print(f"US-English rewrites: {spelling['rewritten']}", file=sys.stderr)

    grades = grade_ordinal_only_bindings(build.cur.connection)
    print(
        f"Binding confidence: {grades['graded_low']} ordinal-only rows graded LOW "
        f"({grades['coverage_pct']}% of rows now carry a grade)",
        file=sys.stderr,
    )

    assert_preparations_borrow_their_pharmacology(build.cur.connection)

    # No substance may carry Chinese subjective effects with nothing an English
    # reader can be shown. Runs after every effect ingest.
    eff = assert_effects_are_readable_in_english(build.cur.connection)
    print(
        f"Subjective effects bridged to the vocabulary: {eff['bridged']}/{eff['rows']}",
        file=sys.stderr,
    )

    # Drop any boiling point below its melting point (a sublimation temperature
    # mislabeled as a BP — caffeine 178 < 234).
    mb = reconcile_mp_bp(build.cur.connection)
    print(f"Boiling-point<melting-point cleared: {mb['cleared']}", file=sys.stderr)
    for c in mb["names"]:
        print(f"  {c}", file=sys.stderr)

    # Per-compound curated data (display names, popularity, categories, CJK
    # aliases, dose overrides, peptide enrichment) lives in each compound's
    # data/curated/substances/ file and is ingested by ingest_curated_substances()
    # above. Curated runs first, so its category/identifiers win resolution and a
    # folded category override beats a later tag-promotion via the PRIMARY KEY
    # conflict.

    # Scrub chronic/therapeutic durations miscoded as acute curves, and migrate
    # real depot/long-acting windows into durations_of_action. Must run after all
    # ingest and before classify_compounds (which bakes duration_implausible from
    # the remaining durations).
    scrub = build.scrub_durations()
    print(f"Duration scrub: {scrub}", file=sys.stderr)

    # Flag dose-less catalog stubs (zero dose + duration + protocol rows from any
    # source). Runs after ALL dose/duration mutation (folding, audit, scrub) so
    # the count is final; the app can demote/badge these.
    stub_count = build.flag_dose_less_stubs()
    print(f"Dose-less stubs flagged: {stub_count}", file=sys.stderr)

    # Reproducible popularity from the committed Wikipedia-pageviews snapshot
    # (chemical-verified). Authoritative: outranks hand-set curated values.
    # Before classify (which reads popularity for the RC-established threshold)
    # and keyed by the now-final canonical_names. Refresh with
    # fetch_wikipedia_popularity.py (incremental; the build never fetches).
    if WIKIPEDIA_POPULARITY.exists():
        pop_n = apply_wikipedia_popularity(
            build.cur.connection, json.loads(WIKIPEDIA_POPULARITY.read_text())
        )
        print(f"Wikipedia popularity applied: {pop_n}", file=sys.stderr)

    # Per-substance category corrections (Wikidata-miscategorized rows with no
    # curated file). Runs before classify so display_class uses the fix.
    cat_overrides = build.apply_category_overrides()
    print(f"Category overrides: {cat_overrides}", file=sys.stderr)

    # Display-policy classification — bakes display_class + duration_implausible
    # from the now-final signals (recreational dose/duration provenance,
    # category, tags, regulatory status). Must run LAST.
    classified = build.classify_compounds()
    print(f"Display classification: {classified}", file=sys.stderr)

    # Prescription (medical_rx) antihistamines/anticonvulsants/antidepressants
    # carry no dose/duration data — deleted here (the app hides them anyway; this
    # keeps clinical doses out of the DB/ingest). OTC members keep their dose.
    rx_stripped = build.strip_medical_rx_doses()
    print(f"Medical-Rx dose strip: {rx_stripped}", file=sys.stderr)

    # Label each ladder's regime before anything acts on it. Post-pass because
    # the curated rule reads regulatory_status/indications, final only by now.
    contexts = build.assign_dose_contexts()
    print(f"Dose contexts: {contexts}", file=sys.stderr)
    if contexts.get("unknown"):
        print(
            f"WARNING: {contexts['unknown']} dose row(s) have no declared regime — "
            "a source was added without an entry in DOSE_CONTEXT_BY_SOURCE",
            file=sys.stderr,
        )

    # Broader than the category strip above: NO prescription or dual-use substance
    # ships a therapeutic ladder or a titration schedule, whatever its category.
    # Dual-use compounds keep their recreational ladder. Must follow classify.
    therapeutic_suppressed = build.suppress_therapeutic_doses()
    print(f"Therapeutic-dose suppression: {therapeutic_suppressed}", file=sys.stderr)

    # Now that every ladder has its regime and every substance its final name:
    # toxic floors, and the cross-source comparison (an uncited ladder 10× from
    # three other sources is a unit or identity slip).
    late = dose_gates.run_late(build.cur, gate_result)
    print(f"Toxic-floor and cross-source gates: {late} row(s) deleted", file=sys.stderr)

    # Re-flag dose-less stubs: the strip above just removed the last dose/duration
    # from the plain medical_rx rows, so `is_stub` must be recomputed to stay
    # consistent (it was baked before classify/strip).
    restub = build.flag_dose_less_stubs()
    print(f"Re-flagged dose-less stubs after Rx strip: {restub}", file=sys.stderr)

    # Curate the Library's "Common" card down to the hand-picked everyday set
    # (drops aggregator-flagged RCs/designer compounds). After classify
    # so it owns the final `common` tag; the tag only feeds the Common browse
    # card (not in REC_TAGS), so re-curating it changes no display class.
    common_card = build.curate_common_card()
    print(f"Common card curated: {common_card}", file=sys.stderr)

    # After every source has contributed metabolism rows, collapse the ones a
    # richer row supersedes (the research layer re-names metabolites the class
    # files already carried). See dedupe_metabolism.
    print(f"Metabolism dedupe: {build.dedupe_metabolism()}", file=sys.stderr)
    print(f"Citation metadata: {build.backfill_citation_metadata()}", file=sys.stderr)
    # After dedup, so we only resolve rows that survive, and late enough that
    # substance ids are final. See link_metabolite_substances.
    print(f"Metabolite links: {build.link_metabolite_substances()}", file=sys.stderr)

    # Re-stamp curated displayName overrides onto the final survivors (after all
    # merges/folds settle) so a merge that demoted the curated name to an alias
    # can't drop its display override. See reapply_curated_display_names.
    redisplay = build.reapply_curated_display_names(CURATED_DIR)
    print(f"Curated display_name re-applied: {redisplay}", file=sys.stderr)

    # Assign the PSID FAMILY (substance_uid) — the stable identity key — now that
    # all merges/corrections/renames have settled. Fails loudly on an unclassified
    # same-block-1 collision. Pins via data/curated/substance-ids.json.
    uids = build.assign_substance_uids()
    print(
        f"PSID FAMILY assignment: {uids['assigned']} substances "
        f"({uids['minted']} minted, {uids['reused']} pinned-reuse)",
        file=sys.stderr,
    )

    # Annotate the surviving aliases with the form facets they name, enumerate the
    # per-form PSID table, and surface cross-substance alias collisions.
    # Order matters: facets first (the resolver map), then substance_forms (which
    # reads those facets), then the collision audit.
    alias_kinds = build.apply_alias_kinds()
    print(f"Alias kinds: {alias_kinds}", file=sys.stderr)

    drug_classes = build.apply_drug_classes()
    print(f"Drug classes: {drug_classes}", file=sys.stderr)
    class_refs = build.populate_class_reference_compounds()
    print(f"Class reference compounds: {class_refs}", file=sys.stderr)

    class_reps = build.populate_class_representatives()
    print(f"Class representatives: {class_reps}", file=sys.stderr)

    substance_flags = build.ingest_substance_flags()
    print(f"Substance flags: {substance_flags}", file=sys.stderr)
    prodrug_flags = build.ingest_prodrug_flags()
    print(f"Prodrug flags: {prodrug_flags}", file=sys.stderr)

    category_mechanisms = build.ingest_category_mechanisms(CATEGORY_MECHANISMS)
    print(f"Category mechanism floor: {category_mechanisms}", file=sys.stderr)

    model_overrides = build.ingest_model_overrides(MODEL_OVERRIDES)
    print(f"Model overrides: {model_overrides}", file=sys.stderr)

    class_warnings = build.ingest_class_warnings()
    print(f"Class warnings: {class_warnings}", file=sys.stderr)

    regional_names = build.populate_regional_names()
    print(f"Regional names: {regional_names}", file=sys.stderr)

    localized_names = build.populate_localized_names()
    print(f"Localized names: {localized_names}", file=sys.stderr)

    # After the localized and regional names, which a display_name would hide,
    # and before substance_forms, which composes its titles from display_name.
    print(f"Display casing from sources: {build.display_casing_from_sources()}", file=sys.stderr)

    opioid_mme = build.ingest_opioid_mme()
    intrinsic_efficacy = build.ingest_intrinsic_efficacy()
    benzo_equiv = build.ingest_benzo_equivalents()
    curated_pk_routes = build.ingest_curated_pk_routes()
    print(f"Opioid MME: {opioid_mme}", file=sys.stderr)
    print(f"Intrinsic efficacy: {intrinsic_efficacy}", file=sys.stderr)
    print(f"Benzo equivalents: {benzo_equiv}", file=sys.stderr)
    print(f"Curated PK routes: {curated_pk_routes}", file=sys.stderr)

    curated_half_lives = build.ingest_curated_half_lives()
    print(f"Curated half-lives: {curated_half_lives}", file=sys.stderr)

    interaction_classes = build.ingest_substance_interaction_classes()
    print(f"Substance interaction classes: {interaction_classes}", file=sys.stderr)

    category_classes = build.ingest_category_interaction_classes()
    print(f"Category interaction classes: {category_classes}", file=sys.stderr)

    tolerance_edges = build.ingest_tolerance_modulation()
    print(f"Tolerance modulation edges: {tolerance_edges}", file=sys.stderr)
    enzyme_modulators = build.ingest_enzyme_modulators()
    print(f"Enzyme modulators: {enzyme_modulators}", file=sys.stderr)

    # After the modulators so both matcher relations land together, and after every
    # metabolism ingest so the conditional flag can reach the rows it explains.
    combination_metabolites = build.ingest_combination_metabolites()
    print(f"Combination metabolites: {combination_metabolites}", file=sys.stderr)

    enzyme_interactions = build.materialize_enzyme_interactions()
    print(f"Tag enzyme interactions: {enzyme_interactions}", file=sys.stderr)

    withdrawal_bands = build.ingest_withdrawal_bands()
    print(f"Withdrawal bands: {withdrawal_bands}", file=sys.stderr)

    taper_interventions = build.ingest_taper_interventions()
    print(f"Taper interventions: {taper_interventions}", file=sys.stderr)

    by_volume = build.ingest_by_volume_dosing()
    print(f"By-volume dosing: {by_volume}", file=sys.stderr)

    zero_order = build.ingest_zero_order_kinetics()
    print(f"Zero-order kinetics: {zero_order}", file=sys.stderr)

    food = build.ingest_food_effects()
    print(f"Food effects: {food}", file=sys.stderr)

    saturable = build.ingest_saturable_kinetics()
    print(f"Saturable kinetics: {saturable}", file=sys.stderr)

    f_by_dose = build.ingest_bioavailability_by_dose()
    print(f"Bioavailability by dose: {f_by_dose}", file=sys.stderr)

    attenuation = build.ingest_attenuation_bands()
    print(f"Attenuation bands: {attenuation}", file=sys.stderr)

    active_ingredients = build.populate_active_ingredients()
    print(f"Active ingredients: {active_ingredients}", file=sys.stderr)

    derived_half_lives = build.derive_half_lives_from_pk()
    print(f"Half-lives derived from PK: {derived_half_lives}", file=sys.stderr)
    # After every other half-life pass, so a prodrug can borrow its active
    # metabolite's value whether that came from a source, the curated file,
    # or the PK-derived promotion above.
    prodrug_half_lives = build.ingest_prodrug_effective_halflives()
    print(f"Prodrug felt-duration half-lives: {prodrug_half_lives}", file=sys.stderr)

    alias_facets = build.annotate_alias_facets()
    print(f"Alias facet annotation: {alias_facets}", file=sys.stderr)
    brand_families = build.collapse_brand_families()
    print(f"Brand families: {brand_families}", file=sys.stderr)
    alias_sweep = build.sweep_wrong_molecule_aliases()
    print(f"Wrong-molecule alias sweep: {alias_sweep}", file=sys.stderr)

    forms = build.build_substance_forms()
    print(f"Substance forms enumerated: {forms}", file=sys.stderr)
    strengths = build.build_product_strengths()
    print(f"Product strengths: {strengths}", file=sys.stderr)
    product_durations = build.build_product_durations()
    print(f"Product durations: {product_durations}", file=sys.stderr)
    product_release = build.build_product_release()
    print(f"Product release: {product_release}", file=sys.stderr)
    product_effect_course = build.build_product_effect_course()
    print(f"Product effect course: {product_effect_course}", file=sys.stderr)
    ester_pk = build.build_ester_pk()
    print(f"Ester PK: {ester_pk}", file=sys.stderr)
    coded = build.build_product_codes()
    print(f"Product codes: {coded}", file=sys.stderr)
    v7_post = open_pharma_v7.ingest_post_merge(
        build, normalise_fn=normalise, is_chemnoise_fn=is_chemnoise_alias
    )
    print(f"Open-pharma v7 post-merge: {v7_post}", file=sys.stderr)

    nw_stats = nervewing_ingest.ingest_nervewing(build, NERVEWING, normalise_fn=normalise)
    print(f"Nervewing reports & estimates: {nw_stats}", file=sys.stderr)

    if REJECT_LOG_PATH and build.rejects:
        with open(REJECT_LOG_PATH, "w") as fh:
            for bucket, rows in sorted(build.rejects.items()):
                for row in rows:
                    fh.write(json.dumps({"bucket": bucket, **row}, ensure_ascii=False) + "\n")
        total = sum(len(v) for v in build.rejects.values())
        print(f"Rejected inputs logged: {total} -> {REJECT_LOG_PATH}", file=sys.stderr)

    # Effect controlled-vocabulary coverage + curation candidates (no-silent-caps:
    # whitelisted effects with no vocab_id still ship via raw `text`, but surface
    # here so a future vocab entry can be added).
    vocab_linked, vocab_null = db.execute(
        "SELECT COUNT(vocab_id), COUNT(*) - COUNT(vocab_id) FROM effects"
    ).fetchone()
    print(
        f"Effect vocab: {build.stats.get('effect_vocab', 0)} entries; "
        f"{vocab_linked} effect rows linked, {vocab_null} unlinked (raw fallback)",
        file=sys.stderr,
    )
    if build.effect_vocab_unmatched:
        print(
            "  unmatched effect strings (curation candidates): "
            + ", ".join(f"{t!r}×{n}" for t, n in build.effect_vocab_unmatched.most_common(20)),
            file=sys.stderr,
        )

    # Final is_stub recompute — the LAST data-touching pass. Steps above
    # (derive_half_lives_from_pk, build_product_durations, forms/strengths) add
    # half-life and duration rows after the mid-build flag, so a row that was bare
    # then can carry data now. Recompute so the flag — and the "Limited data"
    # badge it drives — reflects the finished database.
    final_stubs = build.flag_dose_less_stubs()
    print(f"Final dose-less stub flag: {final_stubs}", file=sys.stderr)
    alias_owners = build.resolve_alias_owners()
    print(f"Alias owners: {alias_owners}", file=sys.stderr)

    # After every row exists and every merge has settled, so an entry names the
    # row a reader will see. See pipeline/build/row_citations.py.
    row_citation_counts, row_citation_failures = row_citations.apply(
        build.cur.connection, row_citations.load(), build.cite
    )
    print(f"Row citations: {dict(row_citation_counts)}", file=sys.stderr)
    for failure in row_citation_failures:
        print(f"  WARNING: row citation not applied — {failure}", file=sys.stderr)
    print(
        f"Citation metadata (row citations): {build.backfill_citation_metadata()}", file=sys.stderr
    )

    substance_count = db.execute("SELECT COUNT(*) FROM substances").fetchone()[0]
    content_version = next_content_version(datetime.now(UTC).strftime("%Y-%m-%d"))
    sources_summary = {
        slug: {
            "dose_ranges": db.execute(
                "SELECT COUNT(*) FROM dose_ranges WHERE source_id = (SELECT id FROM sources WHERE slug = ?)",
                (slug,),
            ).fetchone()[0],
            "bindings": db.execute(
                "SELECT COUNT(*) FROM bindings    WHERE source_id = (SELECT id FROM sources WHERE slug = ?)",
                (slug,),
            ).fetchone()[0],
            "categories": db.execute(
                "SELECT COUNT(*) FROM categories  WHERE source_id = (SELECT id FROM sources WHERE slug = ?)",
                (slug,),
            ).fetchone()[0],
        }
        for slug, *_ in SOURCES
    }
    build.finalise(content_version, "pipeline/build/sqlite.py", substance_count, sources_summary)
    db.commit()

    # Multi-source ingestion writes the same fact more than once — two sources
    # publishing one caffeine onset, an importer echoing prose into both
    # `summary` and `description`. Invisible here, but the app renders each copy,
    # so it surfaces as a card printed twice. Strip the mechanically-identical
    # ones before the file is sealed; value duplicates (same numbers, different
    # notes) are only reported — see pipeline/build/dedupe.py.
    # Derive is_review from PubMed publication types (the only honest source).
    _REVIEW_PUBTYPES = {
        "Review",
        "Systematic Review",
        "Meta-Analysis",
        "Scoping Review",
        "Practice Guideline",
        "Guideline",
    }
    _pubtypes = json.loads(PUBMED_PUBTYPES.read_text()) if PUBMED_PUBTYPES.exists() else {}
    review_pmids = {
        pmid for pmid, types in _pubtypes.items() if any(t in _REVIEW_PUBTYPES for t in types)
    }
    review_flagged = 0
    if review_pmids:
        for pmid in review_pmids:
            review_flagged += db.execute(
                "UPDATE citations SET is_review = 1 WHERE pmid = ? AND is_review = 0",
                (pmid,),
            ).rowcount
        db.execute(
            """UPDATE bindings SET is_review = 1
               WHERE citation_id IN (SELECT id FROM citations WHERE is_review = 1)
                 AND is_review = 0"""
        )
    print(
        f"is_review: {len(_pubtypes)} PMIDs cached, {len(review_pmids)} are reviews, "
        f"{review_flagged} citation(s) flagged",
        file=sys.stderr,
    )
    db.commit()

    dedupe = dedupe_database(db)
    print(
        f"Dedupe: removed {dedupe.total_removed} exact duplicate row(s), "
        f"nulled {dedupe.total_nulled} echoed prose column(s), "
        f"left {dedupe.total_value_duplicates} value duplicate(s) in place"
    )
    for line in dedupe.summary_lines():
        print(line)
    db.commit()

    build.apply_mechanism_overrides(MECHANISM_LINES)
    print(
        f"Mechanism overrides: {build.stats.get('mechanism_overrides', 0)} row(s) replaced",
        file=sys.stderr,
    )
    db.commit()

    # Last write to the content: a cell carrying characters from a script no
    # source text uses goes, whichever pass put it there.
    scripts = dose_gates.apply_script_gate(db.cursor(), gate_result)
    print(f"Foreign-script gate: {scripts} cell(s) dropped", file=sys.stderr)
    db.commit()
    # Refusals made at ingest join the gate report, so every row the build
    # declined to ship is listed in one place.
    gate_result.hits[:0] = build.ingest_gate_hits
    dose_gates.write_report(gate_result)
    for hit in gate_result.hits:
        print(
            f"  GATED {hit.substance} / {hit.source} / {hit.route}: {hit.detail}", file=sys.stderr
        )
    UPSTREAM_DROPS.write_text(
        json.dumps(
            sorted(
                build.upstream_drops,
                key=lambda d: (
                    d["source"],
                    d["substance"] or "",
                    d["route"] or "",
                    d["field"],
                    d["raw"],
                    d["reason"],
                ),
            ),
            indent=1,
            ensure_ascii=False,
        )
        + "\n"
    )

    # Build-only scaffolding, dropped before the file is sealed: indication
    # text is evidence for `assign_dose_contexts`, never something the app shows.
    db.execute("DROP TABLE IF EXISTS indications")
    db.commit()

    # Vacuum + analyze for deterministic, optimized output. The shipped file
    # must be self-contained: a WAL-mode DB opened read-only from the app
    # bundle fails with SQLITE_CANTOPEN unless its -shm/-wal sidecars ship
    # too (they're gitignored, so fresh checkouts would crash at launch).
    db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    db.execute("PRAGMA journal_mode = DELETE")
    db.execute("VACUUM")
    db.execute("ANALYZE")
    db.commit()
    db.close()

    # sha256
    h = hashlib.sha256()
    with OUT_SQLITE.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    sha = h.hexdigest()
    size = OUT_SQLITE.stat().st_size

    manifest = {
        "schema_version": 7,
        "content_version": content_version,
        "generated_at": datetime.now(UTC).isoformat(),
        "generator_version": "pipeline/build/sqlite.py",
        "substance_count": substance_count,
        "sources": sources_summary,
        "sqlite_path": "piru-substances.sqlite",
        "sqlite_sha256": sha,
        "sqlite_size_bytes": size,
    }
    OUT_MANIFEST.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")

    # Build report
    lines = [
        "# Piru SQLite build report",
        "",
        f"Built {content_version} → `{OUT_SQLITE.relative_to(REPO)}` ({size:,} bytes, sha256 `{sha}`)",
        "",
        "## Row counts",
        "",
        "| Table | Rows |",
        "|---|---|",
    ]
    tables = [
        "substances",
        "aliases",
        "sources",
        "source_field_priority",
        "citations",
        "categories",
        "tags",
        "dose_ranges",
        "durations",
        "drug_community_timelines",
        "drug_community_dose_references",
        "nervewing_articles",
        "nervewing_substance_reports",
        "nervewing_substance_estimates",
        "half_lives",
        "mechanisms_summary",
        "effects",
        "subjective_effects",
        "subjective_effect_concepts",
        "subjective_effect_concept_aliases",
        "tolerance",
        "diazepam_equivalents",
        "bindings",
        "functional_assays",
        "biased_agonism",
        "receptor_oligomers",
        "downstream_signalling",
        "neuroimaging",
        "pk_routes",
        "concentration_effects",
        "metabolism",
        "drug_interactions_pk",
        "pharmacogenetics",
        "off_targets",
        "class_contexts",
        "substance_classes",
        "class_warnings",
        "class_warning_exclusions",
        "molecule_shapes",
        "class_reference_compounds",
        "class_representatives",
        "substance_flags",
        "regional_names",
        "localized_names",
        "opioid_mme",
        "interaction_rules",
        "substance_interaction_classes",
        "category_interaction_classes",
        "category_mechanisms",
        "category_mechanism_bindings",
        "model_overrides",
        "model_alias",
        "tolerance_modulation",
        "enzyme_modulators",
        "combination_metabolites",
        "tag_enzyme_interactions",
        "pharmacology_matchers",
        "withdrawal_timing_bands",
        "withdrawal_acting_class",
        "taper_interventions",
        "by_volume_dosing",
        "drink_presets",
        "zero_order_kinetics",
        "food_effects",
        "saturable_kinetics",
        "bioavailability_by_dose",
        "attenuation_bands",
        "coded_products",
        "product_codes",
        "substance_atc",
        "substance_regulatory",
        "combination_products",
        "combination_components",
        "combination_product_aliases",
        "enzyme_transporter_roles",
        "pd_risk_profiles",
        "pd_interaction_rules",
        "pair_interaction_overrides",
        "common_medications_by_country",
    ]
    db = sqlite3.connect(str(OUT_SQLITE))
    for t in tables:
        n = db.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0]
        lines.append(f"| {t} | {n:,} |")
    lines.append("")
    if build.corrections:
        lines.append("## Identifier corrections")
        lines.append("")
        lines.append(
            "Identifier columns a source was allowed to overwrite because the stored row "
            "contradicted itself (`dosewiki_identity_corrections` in `pipeline/build/sqlite.py`)."
        )
        lines.append("")
        lines.append("| substance | column | rule | was | now |")
        lines.append("|---|---|---|---|---|")
        for fix in build.corrections:
            name = db.execute(
                "SELECT canonical_name FROM substances WHERE id = ?", (fix["substance_id"],)
            ).fetchone()
            lines.append(
                f"| {name[0] if name else fix['substance_id']} | {fix['column']} | {fix['rule']} "
                f"| `{fix['was'] or ''}` | `{fix['now'] or ''}` |"
            )
        lines.append("")
    lines.append("## Dose gates")
    lines.append("")
    lines.append(
        f"{len(gate_result.hits)} row(s) deleted by `pipeline/build/dose_gates.py`; "
        "the rows are in `data/snapshots/dose-gate-report.md`."
    )
    lines.append("")
    lines.append("## Row citations")
    lines.append("")
    lines.append(
        f"{row_citation_counts.get('applied', 0)} row(s) cited from "
        "`data/curated/row-citations.json`; "
        f"{len(row_citation_failures)} entr{'y' if len(row_citation_failures) == 1 else 'ies'} "
        "not applied."
    )
    for failure in row_citation_failures:
        lines.append(f"- {failure}")
    lines.append("")
    lines.append("## Upstream values the build could not read")
    lines.append("")
    lines.append(
        f"{len(build.upstream_drops)} dose or duration value(s) refused, or read only in part; "
        f"each is listed in `data/snapshots/{UPSTREAM_DROPS.name}` for reporting upstream "
        "(`pipeline/audit/upstream_report.py`)."
    )
    lines.append("")
    if build.upstream_drops:
        lines.append("| source | reason | values |")
        lines.append("|---|---|---|")
        for (src_slug, reason), n in sorted(
            Counter((d["source"], d["reason"]) for d in build.upstream_drops).items()
        ):
            lines.append(f"| {src_slug} | {reason} | {n:,} |")
        lines.append("")
    lines.append("## Per-source coverage")
    lines.append("")
    lines.append("| Source | Dose ranges | Bindings | Categories | Tags |")
    lines.append("|---|---|---|---|---|")
    coverage_rows = db.execute("""
        SELECT src.slug,
               (SELECT COUNT(*) FROM dose_ranges WHERE source_id = src.id) AS dose_ranges,
               (SELECT COUNT(*) FROM bindings    WHERE source_id = src.id) AS bindings,
               (SELECT COUNT(*) FROM categories  WHERE source_id = src.id) AS categories,
               (SELECT COUNT(*) FROM tags        WHERE source_id = src.id) AS tags
          FROM sources src
         ORDER BY src.default_priority
    """).fetchall()
    coverage_by_slug = {r[0]: r for r in coverage_rows}
    for slug, *_ in SOURCES:
        r = coverage_by_slug.get(slug, (slug, 0, 0, 0, 0))
        lines.append(f"| {slug} | {r[1]:,} | {r[2]:,} | {r[3]:,} | {r[4]:,} |")
    db.close()
    OUT_REPORT.write_text("\n".join(lines))

    print("\nDone:", file=sys.stderr)
    print(f"  {OUT_SQLITE}     ({size:,} bytes, sha256 {sha[:16]}...)", file=sys.stderr)
    print(f"  {OUT_MANIFEST}", file=sys.stderr)
    print(f"  {OUT_REPORT}", file=sys.stderr)
    print(f"  {substance_count:,} substances", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
