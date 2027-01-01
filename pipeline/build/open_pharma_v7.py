"""
Schema v7 open-pharma ingestion passes for Piru's SQLite database build.

Ingests verified commercial-safe (CC0 / Public Domain / OGL / Etalab / PDL 1.0 / CC BY 4.0)
datasets compiled by the 2026-12 data pass:
  - Approved Rx/OTC medicines & ATC / WHO-EML / dual-mode medical framing (`open-pharma-catalog.json`)
  - Per-country regulatory & Rx/OTC status (`regional-regulatory.json`)
  - Country-scoped proprietary brands (`regional-brands.json`)
  - Wikidata CC0 multilingual generic labels (`localized-names-wikidata.json`)
  - Structured multi-ingredient combination products (`combination-products.json`)
  - Commercial-safe mechanistic PK/PD interaction tables (`enzyme-transporter-roles.json`,
    `pd-risk-profiles.json`, `pd-interaction-rules.json`, `pair-interaction-overrides.json`,
    `clinical-ddi-flags.json`)
  - Per-country most-used medications (`common-medications-by-country.json`, board F294)
"""

from __future__ import annotations

import json
import re
import unicodedata
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SOURCES_DIR = REPO / "data" / "sources"
CURATED_DIR = REPO / "data" / "curated"

OPEN_PHARMA_CATALOG = SOURCES_DIR / "open-pharma-catalog.json"
REGIONAL_REGULATORY = SOURCES_DIR / "regional-regulatory.json"
DOSEWIKI_LEGALITY = SOURCES_DIR / "dosewiki-legality.json"
DOSEWIKI_EN = SOURCES_DIR / "dosewiki.json"
DOSEWIKI_IDS = CURATED_DIR / "dosewiki-ids.json"
REGULATORY_OVERRIDES = CURATED_DIR / "regulatory-overrides.json"
REGIONAL_BRANDS = SOURCES_DIR / "regional-brands.json"
COMBINATION_PRODUCTS = SOURCES_DIR / "combination-products.json"
WIKIDATA_LOCALIZED = SOURCES_DIR / "localized-names-wikidata.json"

ENZYME_TRANSPORTER_ROLES = CURATED_DIR / "enzyme-transporter-roles.json"
PD_RISK_PROFILES = CURATED_DIR / "pd-risk-profiles.json"
PD_INTERACTION_RULES = CURATED_DIR / "pd-interaction-rules.json"
PAIR_INTERACTION_OVERRIDES = CURATED_DIR / "pair-interaction-overrides.json"
CLINICAL_DDI_FLAGS = CURATED_DIR / "clinical-ddi-flags.json"
COMMON_MEDICATIONS = CURATED_DIR / "common-medications-by-country.json"

SCHEMA_V7_TABLES_SQL = r"""
-- WHO ATC codes per substance (factual code links from FDA GSRS CC0 + national registries).
CREATE TABLE substance_atc (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    atc_code     TEXT NOT NULL,
    is_primary   INTEGER NOT NULL DEFAULT 0,
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    PRIMARY KEY (substance_id, atc_code)
);
CREATE INDEX idx_substance_atc_code ON substance_atc(atc_code);

-- Per-country legal control + Rx/OTC dispensing status (Schema v7, amended pre-release).
-- Answers both whether a substance is legal at all (`legal_status`) and, when medically
-- authorized, whether dispensing is OTC / pharmacy-only / Rx (`dispensing_status`), with
-- independent provenance for pharmaceutical regulators and drug-control legality sources.
CREATE TABLE substance_regulatory (
    substance_id          INTEGER NOT NULL REFERENCES substances(id),
    country_code          TEXT NOT NULL,
    legal_status          TEXT,
    dispensing_status     TEXT,
    status                TEXT NOT NULL,
    schedule              TEXT,
    approved_generic_name TEXT,
    legal_note            TEXT,
    source_id             INTEGER NOT NULL REFERENCES sources(id),
    dispensing_source_id  INTEGER REFERENCES sources(id),
    legal_source_id       INTEGER REFERENCES sources(id),
    PRIMARY KEY (substance_id, country_code)
);
CREATE INDEX idx_substance_regulatory_country ON substance_regulatory(country_code, status);
CREATE INDEX idx_substance_regulatory_axes ON substance_regulatory(country_code, legal_status, dispensing_status);

-- Bundled multi-ingredient combination medications (Vicodin, Percocet, Ultracet, Co-codamol,
-- Augmentin, Excedrin, Pan-D, イブA錠, etc.). Maps 1:1 onto Swift's CombinationComponent model.
CREATE TABLE combination_products (
    id                INTEGER PRIMARY KEY,
    slug              TEXT NOT NULL UNIQUE,
    canonical_name    TEXT NOT NULL,
    display_name      TEXT,
    brand_family      TEXT,
    strength_label    TEXT,
    category          TEXT NOT NULL,
    unit_word         TEXT NOT NULL DEFAULT 'tablet',
    serving_size      REAL,
    default_route     TEXT NOT NULL DEFAULT 'oral',
    country_codes     TEXT,
    regulatory_status TEXT,
    display_class     TEXT NOT NULL DEFAULT 'medical_rx',
    release_form      TEXT,
    atc_code          TEXT,
    popularity        REAL NOT NULL DEFAULT 0,
    source_id         INTEGER NOT NULL REFERENCES sources(id)
);
CREATE INDEX idx_combo_brand_family ON combination_products(brand_family);

CREATE TABLE combination_components (
    product_id        INTEGER NOT NULL REFERENCES combination_products(id) ON DELETE CASCADE,
    position          INTEGER NOT NULL,
    substance_id      INTEGER NOT NULL REFERENCES substances(id),
    amount_per_unit   REAL,
    unit              TEXT NOT NULL,
    route             TEXT NOT NULL DEFAULT 'oral',
    release_form      TEXT,
    is_active_primary INTEGER NOT NULL DEFAULT 1,
    PRIMARY KEY (product_id, position)
);
CREATE INDEX idx_combo_components_sub ON combination_components(substance_id);

CREATE TABLE combination_product_aliases (
    product_id        INTEGER NOT NULL REFERENCES combination_products(id) ON DELETE CASCADE,
    alias             TEXT NOT NULL,
    alias_normalized  TEXT NOT NULL,
    country_codes     TEXT,
    locale            TEXT,
    kind              TEXT NOT NULL DEFAULT 'brand',
    exact_match_only  INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (product_id, alias)
);
CREATE INDEX idx_combo_aliases_norm ON combination_product_aliases(alias_normalized);

-- Mechanistic PK perpetrator/substrate roles across CYP enzymes, UGTs, MAO, and transporters
-- (FDA Clinical DDI Table ICH M12 + CPIC CC0 + openFDA MoA), with explicit FDA strength/sensitivity
-- tiers and prodrug bioactivation polarity to prevent alert fatigue and inverted harm warnings.
CREATE TABLE enzyme_transporter_roles (
    id                      INTEGER PRIMARY KEY,
    substance_id            INTEGER REFERENCES substances(id),
    entity_key              TEXT NOT NULL,
    origin                  TEXT NOT NULL DEFAULT 'substance',
    pathway                 TEXT NOT NULL,
    role                    TEXT NOT NULL,
    tier                    TEXT NOT NULL,
    is_prodrug_activation   INTEGER NOT NULL DEFAULT 0,
    fm                      REAL,
    kinetics                TEXT,
    washout_hours           REAL,
    confidence              TEXT NOT NULL DEFAULT 'medium',
    source_id               INTEGER NOT NULL REFERENCES sources(id),
    citation_id             INTEGER REFERENCES citations(id),
    notes                   TEXT,
    UNIQUE (entity_key, pathway, role)
);
CREATE INDEX idx_etr_substance ON enzyme_transporter_roles(substance_id);
CREATE INDEX idx_etr_pathway_role ON enzyme_transporter_roles(pathway, role);

-- Orthogonal pharmacodynamic risk traits (bleeding, QT prolongation, lithium renal clearance,
-- hyperkalemia, AV block, anticholinergic burden, seizure threshold, serotonergic).
CREATE TABLE pd_risk_profiles (
    substance_id INTEGER NOT NULL REFERENCES substances(id),
    trait        TEXT NOT NULL,
    grade        INTEGER NOT NULL DEFAULT 2,
    source_id    INTEGER NOT NULL REFERENCES sources(id),
    citation_id  INTEGER REFERENCES citations(id),
    notes        TEXT,
    PRIMARY KEY (substance_id, trait)
);
CREATE INDEX idx_pd_risk_trait ON pd_risk_profiles(trait);

CREATE TABLE pd_interaction_rules (
    id            INTEGER PRIMARY KEY,
    trait_a       TEXT NOT NULL,
    min_grade_a   INTEGER NOT NULL DEFAULT 1,
    trait_b       TEXT NOT NULL,
    min_grade_b   INTEGER NOT NULL DEFAULT 1,
    severity      TEXT NOT NULL,
    mechanism     TEXT NOT NULL,
    is_persistent INTEGER NOT NULL DEFAULT 0,
    rule_key      TEXT NOT NULL UNIQUE,
    note          TEXT NOT NULL,
    source_id     INTEGER NOT NULL REFERENCES sources(id),
    citation_id   INTEGER REFERENCES citations(id)
);

-- Curated clinical exceptions overriding mechanistic PK/PD rules (e.g. Simvastatin + Amiodarone,
-- Clopidogrel + Pantoprazole suppress, Allopurinol + Azathioprine, Levothyroxine + Calcium/Iron).
CREATE TABLE pair_interaction_overrides (
    substance_id_a INTEGER NOT NULL REFERENCES substances(id),
    substance_id_b INTEGER NOT NULL REFERENCES substances(id),
    verdict        TEXT NOT NULL,
    mechanism      TEXT NOT NULL,
    note           TEXT NOT NULL,
    source_id      INTEGER NOT NULL REFERENCES sources(id),
    citation_id    INTEGER REFERENCES citations(id),
    PRIMARY KEY (substance_id_a, substance_id_b),
    CHECK (substance_id_a < substance_id_b)
);

-- Per-country most-used medications for first-run pickers (board F294: FR Open Medic, UK NHSBSA PCA).
CREATE TABLE common_medications_by_country (
    country_code  TEXT NOT NULL,
    rank          INTEGER NOT NULL,
    substance_id  INTEGER NOT NULL REFERENCES substances(id),
    metric_source TEXT NOT NULL,
    volume        INTEGER,
    PRIMARY KEY (country_code, rank)
);
CREATE INDEX idx_common_meds_sub ON common_medications_by_country(substance_id);
"""


def _norm_key(s: str) -> str:
    if not s:
        return ""
    out = "".join(c for c in unicodedata.normalize("NFKD", s) if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", " ", out.lower()).strip()


def _norm_alias_search(s: str) -> str:
    s = unicodedata.normalize("NFKC", s or "").strip()
    if any("a" <= ch.lower() <= "z" for ch in s):
        out = "".join(c for c in unicodedata.normalize("NFKD", s) if not unicodedata.combining(c))
        return re.sub(r"[^a-z0-9]+", " ", out.lower()).strip()
    return re.sub(r"\s+", " ", s.lower()).strip()


def _build_substance_resolver(cur) -> dict[str, int]:
    """Build normalized-name + non-street alias -> substance_id map against final substances."""
    lookup: dict[str, int] = {}
    for sid, cname, dname, nname in cur.execute(
        "SELECT id, canonical_name, display_name, normalized_name FROM substances"
    ).fetchall():
        for v in (cname, dname, nname):
            if v:
                lookup.setdefault(v.lower().strip(), sid)
                nk = _norm_key(v)
                if nk:
                    lookup.setdefault(nk, sid)
    for sid, alias, anorm, kind in cur.execute(
        "SELECT substance_id, alias, alias_normalized, kind FROM aliases"
    ).fetchall():
        if kind in {"street", "combination", "malformed"}:
            continue
        for v in (alias, anorm):
            if v:
                nk = _norm_key(v)
                if nk:
                    lookup.setdefault(nk, sid)
    return lookup


def _resolve(name: str | None, lookup: dict[str, int]) -> int | None:
    if not name:
        return None
    low = name.lower().strip()
    if low in lookup:
        return lookup[low]
    nk = _norm_key(name)
    return lookup.get(nk)


def _src_id(build, slug: str) -> int:
    return build.source_ids.get(slug) or build.source_ids["piru-curated"]


def ingest_catalog(build) -> dict[str, int]:
    """
    Runs before dedup/classify/PSID assignment:
    1. Inserts net-new approved Rx/OTC medicines from data/sources/open-pharma-catalog.json.
    2. Applies ATC / WHO-EML / is_approved_medicine / medical_category / missing-category backfill
       onto existing substances.
    """
    if not OPEN_PHARMA_CATALOG.exists():
        return {"new_added": 0, "existing_enriched": 0, "atc_rows": 0}

    data = json.loads(OPEN_PHARMA_CATALOG.read_text())
    new_added = 0
    existing_enriched = 0
    atc_rows = 0
    cat_backfilled = 0

    existing_canons = {
        r[0].lower() for r in build.cur.execute("SELECT canonical_name FROM substances").fetchall()
    } | {item["canonical_name"].lower() for item in (data.get("new_substances") or [])}

    for item in data.get("new_substances") or []:
        cname = item["canonical_name"]
        src_slug = item.get("source_slug") or "fda-gsrs"
        safe_synonyms = [
            syn
            for syn in (item.get("synonyms") or [])
            if syn and syn.strip().lower() not in existing_canons
        ]
        sid = build.upsert_substance(
            cname,
            aliases=safe_synonyms or None,
            inchikey=item.get("inchikey"),
            pubchem_cid=item.get("pubchem_cid"),
            cas=item.get("cas"),
            smiles=item.get("smiles"),
            formula=item.get("formula"),
            molecular_weight=item.get("molecular_weight"),
            regulatory_status=item.get("regulatory_status"),
            source_slug=src_slug,
        )
        if not sid:
            continue
        new_added += 1
        build.cur.execute(
            """UPDATE substances
                  SET is_approved_medicine = 1,
                      medical_category = COALESCE(medical_category, ?),
                      atc_primary = COALESCE(atc_primary, ?),
                      who_essential = MAX(who_essential, ?),
                      default_route = COALESCE(default_route, ?)
                WHERE id = ?""",
            (
                item.get("medical_category"),
                item.get("atc_primary"),
                1 if item.get("who_essential") else 0,
                item.get("default_route") or "oral",
                sid,
            ),
        )
        cat = item.get("category") or "Other"
        build.cur.execute(
            "INSERT OR IGNORE INTO categories(substance_id, source_id, category) VALUES (?, ?, ?)",
            (sid, _src_id(build, src_slug), cat),
        )
        for idx, atc in enumerate(item.get("atc_codes") or []):
            build.cur.execute(
                "INSERT OR IGNORE INTO substance_atc(substance_id, atc_code, is_primary, source_id) VALUES (?, ?, ?, ?)",
                (sid, atc, 1 if idx == 0 else 0, _src_id(build, "fda-gsrs")),
            )
            atc_rows += build.cur.rowcount

    # Enrich existing substances (also runs cleanly again after dedup via enrich_post_merge)
    lookup = _build_substance_resolver(build.cur)
    for cname, enr in (data.get("existing_enrichment") or {}).items():
        sid = _resolve(cname, lookup)
        if not sid:
            continue
        existing_enriched += 1
        build.cur.execute(
            """UPDATE substances
                  SET is_approved_medicine = ?,
                      medical_category = COALESCE(?, medical_category),
                      atc_primary = COALESCE(?, atc_primary),
                      who_essential = MAX(who_essential, ?)
                WHERE id = ?""",
            (
                1 if enr.get("is_approved_medicine") else 0,
                enr.get("medical_category"),
                enr.get("atc_primary"),
                1 if enr.get("who_essential") else 0,
                sid,
            ),
        )
        for idx, atc in enumerate(enr.get("atc_codes") or []):
            build.cur.execute(
                "INSERT OR IGNORE INTO substance_atc(substance_id, atc_code, is_primary, source_id) VALUES (?, ?, ?, ?)",
                (sid, atc, 1 if idx == 0 else 0, _src_id(build, "fda-gsrs")),
            )
            atc_rows += build.cur.rowcount
        # Backfill missing categories for uncategorized Rx rows (never overwrite curated categories)
        bf_cat = enr.get("backfill_category")
        if bf_cat:
            has_cat = build.cur.execute(
                "SELECT 1 FROM categories WHERE substance_id = ? AND category != 'Other' LIMIT 1",
                (sid,),
            ).fetchone()
            if not has_cat:
                build.cur.execute(
                    "INSERT OR IGNORE INTO categories(substance_id, source_id, category) VALUES (?, ?, ?)",
                    (sid, _src_id(build, "openfda-ndc"), bf_cat),
                )
                cat_backfilled += build.cur.rowcount

    # Ensure Ketamine has US C-III regulatory_status populated when NULL
    ket_sid = _resolve("Ketamine", lookup)
    if ket_sid:
        build.cur.execute(
            "UPDATE substances SET regulatory_status = COALESCE(regulatory_status, 'controlled_schedule_3') WHERE id = ?",
            (ket_sid,),
        )

    return {
        "new_added": new_added,
        "existing_enriched": existing_enriched,
        "atc_rows": atc_rows,
        "categories_backfilled": cat_backfilled,
    }


_SCHEDULE_CONTROLLED_RE = re.compile(
    r"\b(?:schedule\s*(?:[ivx]+|\d)|class\s*[abc]\b|stup[eé]fiant|psychotrop|narcotic|"
    r"controlled|anlage\s*[ivx]+|tabella|category\s*[1-4]|liste\s*(?:i|1)\b|"
    r"btmg|cdsa|opium|misuse\s+of\s+drugs|cd\s*benz|cd\s*\d|s[489]\b)\b|"
    r"麻薬|向精神薬|第一类|第二类|管制|毒品",
    re.I,
)
_OTC_HINT_RE = re.compile(
    r"\b(?:over[- ]the[- ]counter|otc|general\s+sales\s+list|gsl|non[- ]prescription)\b",
    re.I,
)
_PHARMACY_ONLY_HINT_RE = re.compile(r"\b(?:pharmacy[- ]only|pharmacist[- ]only)\b", re.I)
_DEA_SCHEDULE_ROMAN = {"1": "I", "2": "II", "3": "III", "4": "IV", "5": "V"}
_MAX_SCHEDULE_LEN = 64


def clean_schedule_label(raw: str | None) -> str | None:
    """Keep concise statutory schedule/class labels (<= 64 chars); drop paragraph prose."""
    if not raw:
        return None
    text = re.sub(r"\s+", " ", raw).strip(" ;,.")
    if not text or len(text) > _MAX_SCHEDULE_LEN:
        return None
    # Drop full sentences stuffed into dose.wiki's designation column.
    if ". " in text and len(text) > 36:
        return None
    return text


def derive_summary_status(legal_status: str | None, dispensing_status: str | None) -> str:
    """Deterministic backward-compatible summary status derived from the two orthogonal axes."""
    if dispensing_status == "otc":
        return "otc"
    if dispensing_status == "pharmacy_only":
        return "pharmacy_only"
    if dispensing_status == "rx_otc_dependent":
        return "rx_otc_dependent"
    if dispensing_status == "rx":
        return "controlled_rx" if legal_status == "controlled" else "rx"
    if dispensing_status == "approved_unspecified":
        return "approved_unspecified"
    if legal_status == "prohibited":
        return "prohibited"
    if legal_status == "analog_covered":
        return "analog_covered"
    if legal_status == "decriminalized":
        return "decriminalized"
    if legal_status == "precursor_controlled":
        return "precursor_controlled"
    if legal_status == "restricted":
        return "restricted"
    if legal_status == "controlled":
        return "controlled"
    return "unscheduled"


def _dosewiki_is_controlled_schedule(
    designation: str | None, status: str | None, notes: str | None
) -> bool:
    for text in (designation, status, notes):
        if text and _SCHEDULE_CONTROLLED_RE.search(text):
            return True
    return False


def merge_regulatory_axes(
    *,
    pharma_status: str | None,
    dw_canonical: str | None,
    dw_status: str | None = None,
    dw_designation: str | None = None,
    dw_notes: str | None = None,
) -> tuple[str | None, str | None]:
    """Merge pharmaceutical dispensing status with dose.wiki criminal-control status.

    Returns ``(legal_status, dispensing_status)``. Pharmaceutical registries are authoritative
    for whether a licensed Rx/OTC medicine exists; dose.wiki is authoritative for drug-control
    scheduling/prohibition and upgrades ``approved_unspecified`` to concrete ``rx`` when
    ``canonicalStatus == 'prescription_only'``.
    """
    # Normalize pharma status into (dispensing, pharma_controlled_flag)
    pharma_controlled = pharma_status == "controlled_rx"
    if pharma_status in ("otc", "pharmacy_only", "rx_otc_dependent", "rx", "approved_unspecified"):
        dispensing: str | None = pharma_status
    elif pharma_status == "controlled_rx":
        dispensing = "rx"
    else:
        dispensing = None

    if dw_canonical is None:
        if dispensing is None:
            return (None, None)
        return ("controlled" if pharma_controlled else "legal", dispensing)

    is_sched = pharma_controlled or _dosewiki_is_controlled_schedule(
        dw_designation, dw_status, dw_notes
    )

    if dispensing in ("otc", "pharmacy_only", "rx_otc_dependent"):
        if dw_canonical in ("unscheduled", "legal_regulated"):
            return ("legal", dispensing)
        if dw_canonical == "precursor_controlled":
            return ("precursor_controlled", dispensing)
        if dw_canonical == "decriminalized":
            return ("decriminalized", dispensing)
        return ("controlled", dispensing)

    if dispensing == "rx":
        if dw_canonical in ("prohibited", "restricted_other", "analog_covered"):
            # Licensed prescription medicine in this country: illegal without authorization,
            # lawful by prescription -> controlled + rx (never prohibited + none).
            return ("controlled", "rx")
        if dw_canonical == "precursor_controlled":
            return ("precursor_controlled", "rx")
        if dw_canonical == "decriminalized":
            return ("decriminalized", "rx")
        if dw_canonical == "prescription_only":
            return ("controlled" if is_sched else "legal", "rx")
        # unscheduled / legal_regulated alongside an Rx registry entry (e.g. Bupropion US)
        return ("controlled" if pharma_controlled else "legal", "rx")

    if dispensing == "approved_unspecified":
        if dw_canonical == "prescription_only":
            return ("controlled" if is_sched else "legal", "rx")
        if dw_canonical in ("prohibited", "restricted_other", "analog_covered"):
            return ("controlled", "approved_unspecified")
        if dw_canonical == "precursor_controlled":
            return ("precursor_controlled", "approved_unspecified")
        if dw_canonical == "decriminalized":
            return ("decriminalized", "approved_unspecified")
        if dw_status and _OTC_HINT_RE.search(dw_status):
            return ("legal", "otc")
        if dw_status and _PHARMACY_ONLY_HINT_RE.search(dw_status):
            return ("legal", "pharmacy_only")
        return ("legal", "approved_unspecified")

    # No pharmaceutical registry entry in this country: dose.wiki supplies legal status
    # (and concrete rx/otc when stated).
    if dw_canonical == "prohibited":
        return ("prohibited", "none")
    if dw_canonical == "analog_covered":
        return ("analog_covered", "none")
    if dw_canonical == "decriminalized":
        return ("decriminalized", "none")
    if dw_canonical == "restricted_other":
        return ("restricted", "none")
    if dw_canonical == "precursor_controlled":
        return ("precursor_controlled", "none")
    if dw_canonical == "prescription_only":
        return ("controlled" if is_sched else "legal", "rx")
    if dw_canonical == "legal_regulated":
        if dw_status and _OTC_HINT_RE.search(dw_status):
            return ("legal", "otc")
        if dw_status and _PHARMACY_ONLY_HINT_RE.search(dw_status):
            return ("legal", "pharmacy_only")
        return ("legal", None)
    if dw_canonical == "unscheduled":
        if dw_status and _OTC_HINT_RE.search(dw_status):
            return ("legal", "otc")
        return ("legal", None)
    return ("restricted", None)


def _select_canonical_dosewiki_legality_slugs(
    build,
    lookup: dict[str, int],
) -> dict[int, str]:
    """Choose one deterministic dose.wiki slug per Piru substance for legality ingestion.

    Handles the 7 multi-slug fan-ins (e.g. amphetamine+dextroamphetamine, modafinil+armodafinil)
    by preferring the slug matching the canonical name, then `substances.dosewiki_slug`, then
    completed review_state, then priority (`high` > `normal` > `low`), then slug order.
    """
    if not DOSEWIKI_IDS.exists():
        return {}
    id_map = json.loads(DOSEWIKI_IDS.read_text())
    meta_by_slug: dict[str, tuple[str, str]] = {}
    if DOSEWIKI_EN.exists():
        for rec in json.loads(DOSEWIKI_EN.read_text()).get("records") or []:
            meta_by_slug[rec["slug"]] = (
                rec.get("review_state")
                or ("completed" if rec.get("expert_reviewed") else "needed"),
                rec.get("priority") or "low",
            )

    sub_info: dict[int, tuple[str, str | None]] = {
        sid: (cname, dw_slug)
        for sid, cname, dw_slug in build.cur.execute(
            "SELECT id, canonical_name, dosewiki_slug FROM substances"
        ).fetchall()
    }
    prio_rank = {"high": 0, "normal": 1, "low": 2}
    rev_rank = {"completed": 0, "in_progress": 1, "needed": 2, "stale": 3}

    candidates: dict[int, list[tuple[tuple, str]]] = {}
    for slug, entry in id_map.items():
        if slug.startswith("_") or not isinstance(entry, dict) or not entry.get("substance_uid"):
            continue
        name = entry.get("name")
        sid = _resolve(name, lookup)
        if sid is None or sid not in sub_info:
            continue
        cname, primary_dw = sub_info[sid]
        rev, prio = meta_by_slug.get(slug, ("needed", "low"))
        slug_norm = _norm_key(slug.replace("-", " "))
        cname_norm = _norm_key(cname)
        score = (
            0 if slug_norm == cname_norm else 1,
            0 if slug == primary_dw else 1,
            rev_rank.get(rev, 9),
            prio_rank.get(prio, 9),
            slug,
        )
        candidates.setdefault(sid, []).append((score, slug))

    return {sid: min(cands)[1] for sid, cands in candidates.items()}


def _ingest_unified_regulatory(build, lookup: dict[str, int]) -> dict[str, int]:
    """Reconcile national pharma registries, dose.wiki legality, US DEA schedules, and curated
    overrides into `substance_regulatory`."""
    # Working state per (substance_id, country_code)
    merged: dict[tuple[int, str], dict] = {}

    # 1. National pharmaceutical registries (authoritative for Rx/OTC dispensing)
    pharma_rows = 0
    if REGIONAL_REGULATORY.exists():
        reg_data = json.loads(REGIONAL_REGULATORY.read_text())
        for row in reg_data.get("rows") or []:
            src_slug = row.get("source_slug") or "juriscription"
            # Curated overrides live in data/curated/regulatory-overrides.json and apply last.
            if src_slug == "piru-curated" and REGULATORY_OVERRIDES.exists():
                continue
            sid = _resolve(row.get("substance"), lookup)
            if not sid:
                continue
            cc = (row.get("country_code") or "").strip().upper()
            if not cc:
                continue
            src_id = _src_id(build, src_slug)
            pharma_status = row.get("status")
            legal_s, disp_s = merge_regulatory_axes(pharma_status=pharma_status, dw_canonical=None)
            merged[(sid, cc)] = {
                "pharma_status": pharma_status,
                "legal_status": legal_s,
                "dispensing_status": disp_s,
                "schedule": clean_schedule_label(row.get("schedule")),
                "approved_generic_name": row.get("approved_generic_name"),
                "legal_note": None,
                "dispensing_source_id": src_id,
                "legal_source_id": src_id if pharma_status == "controlled_rx" else None,
            }
            pharma_rows += 1

    # 2. dose.wiki global legality (authoritative for drug-control law, schedules & EEA rx upgrades)
    dw_rows = 0
    dw_merged_overlap = 0
    dw_upgraded_rx = 0
    dw_src_id = build.source_ids.get("dosewiki")
    if DOSEWIKI_LEGALITY.exists() and dw_src_id is not None:
        canonical_slug_by_sid = _select_canonical_dosewiki_legality_slugs(build, lookup)
        sids_by_slug: dict[str, list[int]] = {}
        for sid, slug in canonical_slug_by_sid.items():
            sids_by_slug.setdefault(slug, []).append(sid)

        leg_data = json.loads(DOSEWIKI_LEGALITY.read_text())
        for rec in leg_data.get("records") or []:
            slug = rec.get("slug")
            sids = sids_by_slug.get(slug)
            if not sids:
                continue
            countries = rec.get("countries") or {}
            for cc, entry in countries.items():
                if not isinstance(entry, dict):
                    continue
                if entry.get("citationNeeded"):
                    continue
                dw_canon = entry.get("canonicalStatus")
                if not dw_canon:
                    continue
                dw_status = entry.get("status")
                dw_desig = entry.get("designation")
                dw_note = (entry.get("notes") or "").strip() or None
                clean_sched = clean_schedule_label(dw_desig)
                for sid in sids:
                    key = (sid, cc)
                    existing = merged.get(key)
                    if existing is not None:
                        prev_disp = existing["dispensing_status"]
                        legal_s, disp_s = merge_regulatory_axes(
                            pharma_status=existing["pharma_status"],
                            dw_canonical=dw_canon,
                            dw_status=dw_status,
                            dw_designation=dw_desig,
                            dw_notes=dw_note,
                        )
                        existing["legal_status"] = legal_s
                        existing["dispensing_status"] = disp_s
                        if not existing["schedule"] and clean_sched:
                            existing["schedule"] = clean_sched
                        if dw_note and not existing["legal_note"]:
                            existing["legal_note"] = dw_note
                        existing["legal_source_id"] = dw_src_id
                        dw_merged_overlap += 1
                        if prev_disp == "approved_unspecified" and disp_s == "rx":
                            dw_upgraded_rx += 1
                    else:
                        legal_s, disp_s = merge_regulatory_axes(
                            pharma_status=None,
                            dw_canonical=dw_canon,
                            dw_status=dw_status,
                            dw_designation=dw_desig,
                            dw_notes=dw_note,
                        )
                        merged[key] = {
                            "pharma_status": None,
                            "legal_status": legal_s,
                            "dispensing_status": disp_s,
                            "schedule": clean_sched,
                            "approved_generic_name": None,
                            "legal_note": dw_note,
                            "dispensing_source_id": None,
                            "legal_source_id": dw_src_id,
                        }
                    dw_rows += 1

    # 3. Backfill US DEA schedules from `substances.regulatory_status` (controlled_schedule_2..5)
    dea_backfilled = 0
    dea_src_id = build.source_ids.get("dea-orange-book") or build.source_ids["piru-curated"]
    for sid, reg_status in build.cur.execute(
        "SELECT id, regulatory_status FROM substances WHERE regulatory_status LIKE 'controlled_schedule_%'"
    ).fetchall():
        num = reg_status.rsplit("_", 1)[-1]
        roman = _DEA_SCHEDULE_ROMAN.get(num)
        if not roman:
            continue
        sched_label = f"Schedule {roman}"
        key = (sid, "US")
        existing = merged.get(key)
        if existing is not None:
            changed = False
            if existing["legal_status"] in (None, "legal"):
                existing["legal_status"] = "controlled"
                changed = True
            if not existing["schedule"]:
                existing["schedule"] = sched_label
                changed = True
            if existing["legal_source_id"] is None:
                existing["legal_source_id"] = dea_src_id
            if changed:
                dea_backfilled += 1
        else:
            merged[key] = {
                "pharma_status": "controlled_rx",
                "legal_status": "controlled",
                "dispensing_status": "rx",
                "schedule": sched_label,
                "approved_generic_name": None,
                "legal_note": None,
                "dispensing_source_id": dea_src_id,
                "legal_source_id": dea_src_id,
            }
            dea_backfilled += 1

    # 4. Curated overrides always win last
    curated_applied = 0
    curated_src_id = build.source_ids["piru-curated"]
    if REGULATORY_OVERRIDES.exists():
        ov_data = json.loads(REGULATORY_OVERRIDES.read_text())
        for row in ov_data.get("rows") or []:
            sid = _resolve(row.get("substance"), lookup)
            if not sid:
                continue
            cc = (row.get("country_code") or "").strip().upper()
            if not cc:
                continue
            key = (sid, cc)
            existing = merged.get(key) or {}
            src_id = _src_id(build, row.get("source_slug") or "piru-curated")
            legal_s = row.get("legal_status")
            disp_s = row.get("dispensing_status")
            merged[key] = {
                "pharma_status": existing.get("pharma_status"),
                "legal_status": legal_s,
                "dispensing_status": disp_s,
                "schedule": row.get("schedule")
                if row.get("schedule") is not None
                else existing.get("schedule"),
                "approved_generic_name": (
                    row.get("approved_generic_name")
                    if row.get("approved_generic_name") is not None
                    else existing.get("approved_generic_name")
                ),
                "legal_note": row.get("legal_note") or existing.get("legal_note"),
                "dispensing_source_id": (
                    existing.get("dispensing_source_id")
                    or (src_id if disp_s not in (None, "none") else None)
                ),
                "legal_source_id": curated_src_id,
                "override_status": row.get("status"),
            }
            curated_applied += 1

    # Write final reconciled rows
    for (sid, cc), entry in sorted(merged.items()):
        summary_status = entry.get("override_status") or derive_summary_status(
            entry["legal_status"], entry["dispensing_status"]
        )
        primary_source = entry["dispensing_source_id"] or entry["legal_source_id"] or curated_src_id
        build.cur.execute(
            """INSERT OR REPLACE INTO substance_regulatory
               (substance_id, country_code, legal_status, dispensing_status, status,
                schedule, approved_generic_name, legal_note,
                source_id, dispensing_source_id, legal_source_id)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
            (
                sid,
                cc,
                entry["legal_status"],
                entry["dispensing_status"],
                summary_status,
                entry["schedule"],
                entry["approved_generic_name"],
                entry["legal_note"],
                primary_source,
                entry["dispensing_source_id"],
                entry["legal_source_id"],
            ),
        )

    return {
        "substance_regulatory": len(merged),
        "regulatory_pharma_rows": pharma_rows,
        "regulatory_dosewiki_rows": dw_rows,
        "regulatory_overlaps_merged": dw_merged_overlap,
        "regulatory_eea_upgraded_rx": dw_upgraded_rx,
        "regulatory_dea_backfilled": dea_backfilled,
        "regulatory_curated_overrides": curated_applied,
    }


def ingest_post_merge(build, *, normalise_fn=None, is_chemnoise_fn=None) -> dict[str, int]:
    """
    Runs after dedup/folds/PSIDs settle and before final resolve_alias_owners():
    1. Per-country regulatory status -> substance_regulatory
    2. Regional proprietary brands -> aliases (country_codes, rx_otc_status, exact_match_only, brand_rank)
    3. Wikidata CC0 localized names -> localized_names (INSERT OR IGNORE; curated always wins)
    4. Multi-ingredient combination products -> combination_products / combination_components / combination_product_aliases
    5. Mechanistic DDI tables -> enzyme_transporter_roles, pd_risk_profiles, pd_interaction_rules,
       pair_interaction_overrides, clinical substance_flags
    6. F294 most-used medications -> common_medications_by_country
    """
    lookup = _build_substance_resolver(build.cur)
    stats: dict[str, int] = {}

    # 1. Re-apply existing_enrichment metadata for any merged survivors
    if OPEN_PHARMA_CATALOG.exists():
        cat_data = json.loads(OPEN_PHARMA_CATALOG.read_text())
        for cname, enr in (cat_data.get("existing_enrichment") or {}).items():
            sid = _resolve(cname, lookup)
            if not sid:
                continue
            build.cur.execute(
                """UPDATE substances
                      SET is_approved_medicine = ?,
                          medical_category = COALESCE(?, medical_category),
                          atc_primary = COALESCE(?, atc_primary),
                          who_essential = MAX(who_essential, ?)
                    WHERE id = ?""",
                (
                    1 if enr.get("is_approved_medicine") else 0,
                    enr.get("medical_category"),
                    enr.get("atc_primary"),
                    1 if enr.get("who_essential") else 0,
                    sid,
                ),
            )

    # 2. Unified per-country legal control + Rx/OTC dispensing merge
    reg_stats = _ingest_unified_regulatory(build, lookup)
    stats.update(reg_stats)

    # 3. Wikidata CC0 localized names FIRST (curated always wins; enforce unique titles per language
    # and skip identity translations where localized title == canonical_name).
    wd_added = 0
    canon_by_sid: dict[int, str] = {}
    canon_owner: dict[str, int] = {}
    for row_id, row_cname in build.cur.execute(
        "SELECT id, canonical_name FROM substances"
    ).fetchall():
        canon_by_sid[row_id] = row_cname
        canon_owner[row_cname.lower()] = row_id

    # Purge any open-pharma synonym inserted before salt/isomer folding that now
    # collides with another substance's canonical_name (e.g. MAGNESIUM on Magnesium Oxide).
    v7_src_ids = tuple(
        sid_v
        for slug_v in (
            "fda-gsrs",
            "openfda-ndc",
            "juriscription",
            "health-canada-dpd",
            "aemps-cima",
            "anvisa",
            "tfda",
            "mhlw-nhi",
            "ansm-bdpm",
            "medtap",
        )
        if (sid_v := build.source_ids.get(slug_v)) is not None
    )
    if v7_src_ids:
        placeholders = ",".join("?" for _ in v7_src_ids)
        colliding = [
            (a_sid, a_text)
            for a_sid, a_text in build.cur.execute(
                f"SELECT substance_id, alias FROM aliases WHERE source_id IN ({placeholders})",
                v7_src_ids,
            ).fetchall()
            if (owner := canon_owner.get(a_text.lower())) is not None and owner != a_sid
        ]
        for a_sid, a_text in colliding:
            build.cur.execute(
                "DELETE FROM aliases WHERE substance_id = ? AND alias = ?",
                (a_sid, a_text),
            )

    if WIKIDATA_LOCALIZED.exists():
        wdata = json.loads(WIKIDATA_LOCALIZED.read_text())
        claimed_titles: set[tuple[str, str]] = {
            (r[0], r[1])
            for r in build.cur.execute(
                "SELECT lang, name_normalized FROM localized_names"
            ).fetchall()
        }
        for cname, lmap in sorted((wdata.get("names") or {}).items()):
            sid = _resolve(cname, lookup)
            if not sid:
                continue
            own_canon_cf = canon_by_sid.get(sid, "").casefold()
            for lang, lbl in lmap.items():
                if not lbl:
                    continue
                if lbl.strip().casefold() == own_canon_cf:
                    continue
                lnorm = _norm_alias_search(lbl)
                if not lnorm or (lang, lnorm) in claimed_titles:
                    continue
                # Never assign another substance's canonical_name as a localized title
                if lbl.lower() in canon_owner and canon_owner[lbl.lower()] != sid:
                    continue
                build.cur.execute(
                    """INSERT OR IGNORE INTO localized_names(substance_id, lang, name, name_normalized)
                       VALUES (?, ?, ?, ?)""",
                    (sid, lang, lbl, lnorm),
                )
                if build.cur.rowcount:
                    claimed_titles.add((lang, lnorm))
                    wd_added += 1
    stats["wikidata_localized_added"] = wd_added

    # Build localized-name exclusion sets so translated generics (e.g. Amitriptilina) never leak into aliases
    loc_by_sid: dict[int, set[str]] = {}
    for loc_sid, loc_name in build.cur.execute(
        "SELECT substance_id, name FROM localized_names"
    ).fetchall():
        loc_by_sid.setdefault(loc_sid, set()).add(loc_name.casefold())

    # Also purge any v7 open-pharma synonym inserted during ingest_catalog that collides with
    # a localized generic name on the same substance.
    if v7_src_ids:
        placeholders = ",".join("?" for _ in v7_src_ids)
        loc_dupes = [
            (a_sid, a_text)
            for a_sid, a_text in build.cur.execute(
                f"SELECT substance_id, alias FROM aliases WHERE source_id IN ({placeholders})",
                v7_src_ids,
            ).fetchall()
            if a_text.casefold() in loc_by_sid.get(a_sid, ())
        ]
        for a_sid, a_text in loc_dupes:
            build.cur.execute(
                "DELETE FROM aliases WHERE substance_id = ? AND alias = ?",
                (a_sid, a_text),
            )

    # 4. Regional proprietary brands -> aliases
    # Preserve existing flagship/form brand_rank (0/1/2) untouched; regional brands use rank 3
    # so they remain searchable without displacing flagship curatedBrands (brand_rank = 0).
    brands_added = 0
    brands_updated = 0
    if REGIONAL_BRANDS.exists():
        bdata = json.loads(REGIONAL_BRANDS.read_text())
        for b in bdata.get("brands") or []:
            sid = _resolve(b.get("substance"), lookup)
            if not sid:
                continue
            alias = (b.get("alias") or "").strip()
            if not alias:
                continue
            # Never duplicate another substance's canonical_name as an alias (SubstanceDuplicateTests)
            owner = canon_owner.get(alias.lower())
            if owner is not None and owner != sid:
                continue
            # Never duplicate a localized generic name into aliases (LocalizedSubstanceNameTests)
            if alias.casefold() in loc_by_sid.get(sid, ()):
                continue
            # Never insert chemistry/salt-noise strings into aliases (test_no_chemnoise_aliases_survive)
            if is_chemnoise_fn and is_chemnoise_fn(alias):
                continue
            anorm = (
                normalise_fn(alias)
                if (normalise_fn and any("a" <= ch.lower() <= "z" for ch in alias))
                else _norm_alias_search(alias)
            )
            if len(anorm) < 2:
                continue
            # Normalize release_form to uppercase radix-36 PSID-safe codes (test_release_codes_are_psid_encodable)
            rel_raw = b.get("release_form")
            rel = re.sub(r"[^0-9A-Z]", "", rel_raw.upper()) if rel_raw else None
            if rel == "":
                rel = None
            existing = build.cur.execute(
                "SELECT alias, kind, brand_rank, country_codes FROM aliases WHERE substance_id = ? AND alias_normalized = ? LIMIT 1",
                (sid, anorm),
            ).fetchone()
            if existing:
                old_alias, old_kind, _old_rank, old_cc = existing
                # Curated generic/international names stay non-brand synonyms
                # even when a regional registry lists them as a product title.
                if old_kind == "generic":
                    continue
                new_cc_set = {c for c in (old_cc or "").split(",") if c} | {
                    c for c in (b.get("country_codes") or "").split(",") if c
                }
                new_cc = ",".join(sorted(new_cc_set)) or None
                build.cur.execute(
                    """UPDATE aliases
                          SET kind = COALESCE(kind, 'brand'),
                              country_codes = ?,
                              locale = COALESCE(locale, ?),
                              rx_otc_status = COALESCE(rx_otc_status, ?),
                              release_form = COALESCE(release_form, ?),
                              exact_match_only = MAX(exact_match_only, ?)
                        WHERE substance_id = ? AND alias = ?""",
                    (
                        new_cc,
                        b.get("locale"),
                        b.get("rx_otc_status"),
                        rel,
                        1 if b.get("exact_match_only") else 0,
                        sid,
                        old_alias,
                    ),
                )
                brands_updated += 1
            else:
                build.cur.execute(
                    """INSERT OR IGNORE INTO aliases
                       (substance_id, alias, alias_normalized, locale, source_id, release_form,
                        kind, brand_rank, owns_key, country_codes, rx_otc_status, exact_match_only)
                       VALUES (?, ?, ?, ?, ?, ?, 'brand', 3, 1, ?, ?, ?)""",
                    (
                        sid,
                        alias,
                        anorm,
                        b.get("locale"),
                        _src_id(build, b.get("source_slug") or "juriscription"),
                        rel,
                        b.get("country_codes") or None,
                        b.get("rx_otc_status"),
                        1 if b.get("exact_match_only") else 0,
                    ),
                )
                brands_added += build.cur.rowcount
    stats["regional_brands_added"] = brands_added
    stats["regional_brands_updated"] = brands_updated

    # Curated #80 / #82 / #83 generic & regional aliases (inserted post-merge so
    # biochemical names like "Pyridoxal 5'-phosphate" are preserved intact).
    curated_aliases = (
        ("Dimethicone", "Simethicone", "generic", None),
        ("Levothyroxine", "Thyroxine sodium", "generic", None),
        ("Vitamin B6", "Pyridoxal 5'-phosphate", "generic", None),
        ("Vitamin B2", "Riboflavin", "generic", None),
        ("Pantothenic Acid", "Pantothenate", "generic", None),
        ("Ethinyl Estradiol", "Ethinylestradiol", "generic", None),
        ("Budesonide-Formoterol", "Foracort", "brand", "IN"),
        ("Sodium", "Sodium citrate", "generic", None),
    )
    for target_name, alias_text, kind, cc in curated_aliases:
        tsid = _resolve(target_name, lookup)
        if not tsid:
            continue
        anorm = _norm_alias_search(alias_text)
        build.cur.execute(
            """INSERT OR IGNORE INTO aliases
               (substance_id, alias, alias_normalized, kind, source_id, owns_key, country_codes)
               VALUES (?, ?, ?, ?, ?, 1, ?)""",
            (tsid, alias_text, anorm, kind, _src_id(build, "piru-curated"), cc),
        )

    # 5. Combination products
    combo_n = 0
    comp_n = 0
    combo_alias_n = 0
    if COMBINATION_PRODUCTS.exists():
        cdata = json.loads(COMBINATION_PRODUCTS.read_text())
        for c in cdata.get("combinations") or []:
            resolved_comps = []
            ok = True
            for comp in c.get("components") or []:
                csid = _resolve(comp.get("substance"), lookup)
                if not csid:
                    ok = False
                    break
                resolved_comps.append((comp, csid))
            if not ok or len(resolved_comps) < 2:
                continue
            cc_str = ",".join(c.get("country_codes") or []) or None
            build.cur.execute(
                """INSERT OR IGNORE INTO combination_products
                   (slug, canonical_name, display_name, brand_family, strength_label, category,
                    unit_word, serving_size, default_route, country_codes, regulatory_status,
                    display_class, release_form, atc_code, popularity, source_id)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    c["slug"],
                    c["canonical_name"],
                    c.get("display_name"),
                    c.get("brand_family"),
                    c.get("strength_label"),
                    c.get("category") or "Other",
                    c.get("unit_word") or "tablet",
                    c.get("serving_size"),
                    c.get("default_route") or "oral",
                    cc_str,
                    c.get("regulatory_status") or "rx",
                    c.get("display_class") or "medical_rx",
                    c.get("release_form"),
                    c.get("atc_code"),
                    float(c.get("popularity") or 0),
                    _src_id(build, c.get("source_slug") or "piru-curated"),
                ),
            )
            if build.cur.rowcount == 0:
                continue
            pid = build.cur.lastrowid
            combo_n += 1
            for pos, (comp, csid) in enumerate(resolved_comps):
                build.cur.execute(
                    """INSERT INTO combination_components
                       (product_id, position, substance_id, amount_per_unit, unit, route, release_form, is_active_primary)
                       VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                    (
                        pid,
                        pos,
                        csid,
                        comp.get("amount_per_unit"),
                        comp.get("unit") or "mg",
                        comp.get("route") or c.get("default_route") or "oral",
                        comp.get("release_form"),
                        int(comp.get("is_active_primary", 1)),
                    ),
                )
                comp_n += 1
            for al in c.get("aliases") or [c.get("brand_family")]:
                if not al:
                    continue
                build.cur.execute(
                    """INSERT OR IGNORE INTO combination_product_aliases
                       (product_id, alias, alias_normalized, country_codes, locale, kind, exact_match_only)
                       VALUES (?, ?, ?, ?, NULL, 'brand', ?)""",
                    (pid, al, _norm_alias_search(al), cc_str, int(c.get("exact_match_only", 0))),
                )
                combo_alias_n += build.cur.rowcount
    stats["combination_products"] = combo_n
    stats["combination_components"] = comp_n
    stats["combination_product_aliases"] = combo_alias_n

    # 6. Mechanistic DDI tables
    etr_n = 0
    if ENZYME_TRANSPORTER_ROLES.exists():
        for r in json.loads(ENZYME_TRANSPORTER_ROLES.read_text()):
            sid = _resolve(r.get("canonical_name"), lookup)
            cit_id = build.cite(r.get("citation_url")) if r.get("citation_url") else None
            build.cur.execute(
                """INSERT OR REPLACE INTO enzyme_transporter_roles
                   (substance_id, entity_key, origin, pathway, role, tier, is_prodrug_activation,
                    fm, kinetics, washout_hours, confidence, source_id, citation_id, notes)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    sid,
                    r["entity_key"],
                    r.get("origin") or "substance",
                    r["pathway"],
                    r["role"],
                    r["tier"],
                    int(r.get("is_prodrug_activation", 0)),
                    r.get("fm"),
                    r.get("kinetics"),
                    r.get("washout_hours"),
                    r.get("confidence") or "medium",
                    _src_id(build, r.get("source_slug") or "fda-ddi-table"),
                    cit_id,
                    r.get("notes"),
                ),
            )
            etr_n += 1
    stats["enzyme_transporter_roles"] = etr_n

    pd_prof_n = 0
    if PD_RISK_PROFILES.exists():
        for r in json.loads(PD_RISK_PROFILES.read_text()):
            sid = _resolve(r.get("canonical_name"), lookup)
            if not sid:
                continue
            cit_id = build.cite(r.get("citation_url")) if r.get("citation_url") else None
            build.cur.execute(
                """INSERT OR REPLACE INTO pd_risk_profiles
                   (substance_id, trait, grade, source_id, citation_id, notes)
                   VALUES (?, ?, ?, ?, ?, ?)""",
                (
                    sid,
                    r["trait"],
                    int(r.get("grade", 2)),
                    _src_id(build, r.get("source_slug") or "openfda-moa"),
                    cit_id,
                    r.get("notes"),
                ),
            )
            pd_prof_n += 1
    stats["pd_risk_profiles"] = pd_prof_n

    pd_rule_n = 0
    if PD_INTERACTION_RULES.exists():
        for r in json.loads(PD_INTERACTION_RULES.read_text()):
            build.cur.execute(
                """INSERT OR REPLACE INTO pd_interaction_rules
                   (trait_a, min_grade_a, trait_b, min_grade_b, severity, mechanism,
                    is_persistent, rule_key, note, source_id, citation_id)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    r["trait_a"],
                    int(r.get("min_grade_a", 1)),
                    r["trait_b"],
                    int(r.get("min_grade_b", 1)),
                    r["severity"],
                    r["mechanism"],
                    int(r.get("is_persistent", 0)),
                    r["rule_key"],
                    r["note"],
                    _src_id(build, "piru-curated"),
                    build.cite(r.get("citation_url")),
                ),
            )
            pd_rule_n += 1
    stats["pd_interaction_rules"] = pd_rule_n

    ov_n = 0
    if PAIR_INTERACTION_OVERRIDES.exists():
        for r in json.loads(PAIR_INTERACTION_OVERRIDES.read_text()):
            sa = _resolve(r.get("substance_a"), lookup)
            sb = _resolve(r.get("substance_b"), lookup)
            if not sa or not sb or sa == sb:
                continue
            a, b = (sa, sb) if sa < sb else (sb, sa)
            cit_id = build.cite(r.get("citation_url")) if r.get("citation_url") else None
            build.cur.execute(
                """INSERT OR REPLACE INTO pair_interaction_overrides
                   (substance_id_a, substance_id_b, verdict, mechanism, note, source_id, citation_id)
                   VALUES (?, ?, ?, ?, ?, ?, ?)""",
                (
                    a,
                    b,
                    r["verdict"],
                    r["mechanism"],
                    r["note"],
                    _src_id(build, "piru-curated"),
                    cit_id,
                ),
            )
            ov_n += 1
    stats["pair_interaction_overrides"] = ov_n

    flag_n = 0
    if CLINICAL_DDI_FLAGS.exists():
        for flag_name, subs in json.loads(CLINICAL_DDI_FLAGS.read_text()).items():
            for sname in subs:
                sid = _resolve(sname, lookup)
                if not sid:
                    continue
                build.cur.execute(
                    """INSERT OR IGNORE INTO substance_flags(substance_id, flag, source_id, citation_id, notes)
                       VALUES (?, ?, ?, NULL, 'FDA / CPIC clinical DDI risk flag')""",
                    (sid, flag_name, _src_id(build, "fda-ddi-table")),
                )
                flag_n += build.cur.rowcount
    stats["clinical_ddi_flags_added"] = flag_n

    # 7. F294 Common medications by country
    cm_n = 0
    if COMMON_MEDICATIONS.exists():
        cm_data = json.loads(COMMON_MEDICATIONS.read_text())
        for cc in ("FR", "GB", "US", "JP"):
            block = cm_data.get(cc) or {}
            src_label = block.get("source") or cc
            rank = 0
            seen_sids: set[int] = set()
            for item in block.get("top") or []:
                sid = _resolve(item.get("canonical_name"), lookup)
                if not sid or sid in seen_sids:
                    continue
                seen_sids.add(sid)
                rank += 1
                vol = (
                    item.get("boxes_2025")
                    or item.get("items_2025_2026")
                    or item.get("weighted_fills_2023")
                    or item.get("units_fy2023")
                )
                build.cur.execute(
                    """INSERT OR REPLACE INTO common_medications_by_country
                       (country_code, rank, substance_id, metric_source, volume)
                       VALUES (?, ?, ?, ?, ?)""",
                    (cc, rank, sid, src_label, vol),
                )
                cm_n += 1
    stats["common_medications_by_country"] = cm_n

    # 8. Systemic ATC prioritization, medical_category alignment, and approved-medicine cleanup
    stats.update(reconcile_medical_framing(build))

    return stats


_COMBO_ATC_PREFIXES_5 = frozenset(
    {
        "A02BD",  # H. pylori eradication combinations
        "A10BD",  # Oral blood-glucose-lowering combinations
        "B03AE",  # Iron + multivitamin combinations
        "C03AB",
        "C03EA",
        "C07FB",
        "C07FX",
        "C08GA",
        "C09BA",
        "C09BB",
        "C09BX",
        "C09DA",
        "C09DB",
        "C09DX",
        "C10BA",
        "C10BX",
        "D07CA",
        "D07CB",
        "D07XB",
        "D07XC",
        "J01CR",
        "J01RA",
        "M05BB",
        "N02AJ",  # Opioid + non-opioid analgesic combinations
        "N05CX",
        "N06CA",
        "R03AK",
        "R03AL",
        "R05FA",
        "S01CA",
        "S01CB",
        "S01CC",
        "S02CA",
        "S03CA",
    }
)

_SYSTEMIC_ATC_TIERS: tuple[tuple[str, ...], ...] = (
    ("J01", "J02", "J04", "J05", "P01", "P02"),  # systemic antimicrobials / antiparasitics
    ("M01A",),  # systemic NSAIDs (beats L01XX33 for celecoxib, C01EB16 for ibuprofen)
    ("N02B",),  # non-opioid analgesics / antipyretics (beats A01AD05, N02AJ combos)
    ("N02A",),  # systemic opioids
    ("N01", "N03", "N04", "N05", "N06A", "N06BA", "N07B"),  # CNS / psych / anesthesia / addiction
    ("H02",),  # systemic corticosteroids (beats A07EA, C05AA, D07, R01AD)
    ("A11", "A12", "B03BA", "B03BB"),  # vitamins & minerals (beats A06AD, C03, B05XA)
    (
        "C01",
        "C02",
        "C03",
        "C07",
        "C08",
        "C09",
        "C10",
    ),  # systemic cardiovascular (beats R03AA for epinephrine)
    ("R03", "R06"),  # asthma/COPD & systemic antihistamines (beats D04, D07)
    ("B01",),  # antithrombotics
    ("A10", "H01", "H03", "G03"),  # endocrine & hormones
    ("A02B", "A03", "A04", "A06"),  # systemic GI
    ("M03", "G04"),  # muscle relaxants & urologicals
    ("V03AB",),  # clinical antidotes (naloxone, flumazenil, NAC)
)

# Withdrawn, obsolete, or recreational-only compounds that remain in the standard catalog and
# interaction engine while staying out of the Medical Library browse categories.
_EXCLUDED_FROM_MEDICAL_BROWSE = frozenset(
    {
        "Adrafinil",
        "Afloqualone",
        "Alcohol",
        "Aniracetam",
        "Cathine",
        "Chloroform",
        "Cocaine",
        "DMAE",
        "Fenethylline",
        "Mazindol",
        "Methaqualone",
        "Nimetazepam",
        "Nitrous",
        "Opium",
        "Pemoline",
        "Phenibut",
        "Propylhexedrine",
        "Sibutramine",
        "THC",
        "Vinpocetine",
    }
)

# Substance-level medical_category overrides where WHO ATC is absent or reflects a secondary use.
_MEDICAL_CATEGORY_OVERRIDES: dict[str, str] = {
    "Acetyl-L-Carnitine": "Supplement",
    "Berberine": "Supplement",
    "Beta-Alanine": "Supplement",
    "Bismuth": "Gastrointestinal",
    "Bismuth subsalicylate": "Gastrointestinal",
    "Buprenorphine": "Addiction Medicine",
    "CBD": "Anticonvulsant",
    "CDP-Choline": "Supplement",
    "Caffeine": "Supplement",
    "Calcium": "Supplement",
    "Chamomile": "Supplement",
    "Chlorhexidine": "Dermatological",
    "Citric Acid": "Supplement",
    "Clonazepam": "Anxiolytic & Sedative",
    "Codeine": "Opioid Analgesic",
    "Cortisone acetate": "Endocrine",
    "Dabigatran": "Anticoagulant & Hematologic",
    "Daridorexant": "Anxiolytic & Sedative",
    "Delorazepam": "Anxiolytic & Sedative",
    "Epidiolex": "Anticonvulsant",
    "Erenumab": "Analgesic",
    "Fluticasone propionate": "Respiratory",
    "Folate": "Supplement",
    "Fremanezumab": "Analgesic",
    "GABA": "Supplement",
    "Galcanezumab": "Analgesic",
    "Glutathione": "Supplement",
    "Glycine": "Supplement",
    "Green Tea Extract": "Supplement",
    "Iodine": "Supplement",
    "Iron Bisglycinate": "Supplement",
    "L-Citrulline": "Supplement",
    "Lemborexant": "Anxiolytic & Sedative",
    "Menthol": "Respiratory",
    "Metaxalone": "Muscle Relaxant",
    "Mexazolam": "Anxiolytic & Sedative",
    "Mirogabalin": "Anticonvulsant",
    "Mupirocin": "Antimicrobial",
    "Naloxone": "Addiction Medicine",
    "Naltrexone": "Addiction Medicine",
    "Oxazolam": "Anxiolytic & Sedative",
    "Penicillin V Potassium": "Antimicrobial",
    "Phenol": "Dermatological",
    "Polycarbophil": "Gastrointestinal",
    "Psyllium": "Gastrointestinal",
    "Psyllium Husk": "Gastrointestinal",
    "Rhodiola Rosea": "Supplement",
    "Rimegepant": "Analgesic",
    "SAM-e": "Supplement",
    "Scopolamine": "Gastrointestinal",
    "Selenium": "Supplement",
    "Suvorexant": "Anxiolytic & Sedative",
    "Taurine": "Supplement",
    "Tretinoin": "Dermatological",
    "Ubrogepant": "Analgesic",
    "Vitamin A": "Supplement",
    "Vornorexant": "Anxiolytic & Sedative",
}


def _is_combo_atc(code: str) -> bool:
    if len(code) >= 5 and code[:5] in _COMBO_ATC_PREFIXES_5:
        return True
    return len(code) == 7 and code[5:7].isdigit() and int(code[5:7]) >= 50


def _atc_priority_key(code: str) -> tuple[int, int, str]:
    c = code.upper().strip()
    if _is_combo_atc(c):
        return (5, 0, c)
    if c == "C01EB16" or c.startswith(
        ("A01", "A06AH", "A07DA", "A07EA", "D08", "D09", "V01", "V04", "V08", "V09", "V10")
    ):
        return (4, 0, c)
    for rank, prefixes in enumerate(_SYSTEMIC_ATC_TIERS):
        if c.startswith(prefixes):
            return (0, rank, c)
    if c.startswith(
        (
            "L01",
            "L02",
            "L03",
            "L04",
            "M01",
            "M04",
            "M05",
            "M09",
            "N02C",
            "N06B",
            "N06D",
            "N07",
            "R05",
            "R07",
            "B02",
            "B03",
            "B05",
            "A02",
            "A05",
            "A07",
            "A08",
            "A09",
            "A16",
            "H04",
            "H05",
            "J06",
            "J07",
            "V03",
        )
    ):
        return (1, 0, c)
    if c.startswith(
        (
            "D01",
            "D02",
            "D03",
            "D04",
            "D05",
            "D06",
            "D07",
            "D10",
            "D11",
            "R01",
            "R02",
            "S01",
            "S02",
            "S03",
            "G01",
            "G02",
            "C04",
            "C05",
            "M02",
        )
    ):
        return (2, 0, c)
    return (3, 0, c)


def _atc_to_medical_category(atc: str | None) -> str | None:
    if not atc:
        return None
    c = atc.upper().strip()
    if c.startswith(("N02BF", "N03")):
        return "Anticonvulsant"
    if c.startswith("N02A"):
        return "Opioid Analgesic"
    if c.startswith(("N02B", "N02C", "M01", "M02")):
        return "Analgesic"
    if c.startswith("N01"):
        return "Anesthetic"
    if c.startswith(("N04", "N06D", "N07A", "N07C", "N07X")):
        return "Neurological"
    if c.startswith("N05A"):
        return "Antipsychotic"
    if c.startswith(("N05B", "N05C")):
        return "Anxiolytic & Sedative"
    if c.startswith("N06A"):
        return "Antidepressant"
    if c.startswith("N06BA"):
        return "ADHD & CNS Stimulant"
    if c.startswith("N06BC"):
        return "Supplement"
    if c.startswith("N07B"):
        return "Addiction Medicine"
    if c.startswith(("J01", "J02", "J04", "J05", "P01", "P02")):
        return "Antimicrobial"
    if c.startswith(("B03BA", "B03BB", "A11", "A12", "A16")):
        return "Supplement"
    if c.startswith(("C01", "C02", "C03", "C04", "C05", "C07", "C08", "C09", "C10")):
        return "Cardiovascular"
    if c.startswith("B01AC"):
        return "Antiplatelet"
    if c.startswith(("B01", "B02", "B03")):
        return "Anticoagulant & Hematologic"
    if c.startswith(("A10", "H01", "H02", "H03", "H04", "H05", "G03")):
        return "Endocrine"
    if c.startswith(("A02", "A03", "A04", "A05", "A06", "A07", "A09")):
        return "Gastrointestinal"
    if c.startswith("R06"):
        return "Antihistamine"
    if c.startswith(("R01", "R02", "R03", "R05", "R07")):
        return "Respiratory"
    if c.startswith(("L01", "L02", "L03", "L04")):
        return "Immunological"
    if c.startswith("M03"):
        return "Muscle Relaxant"
    if c.startswith("G04"):
        return "Urological"
    if c.startswith(("S01", "S02", "S03")):
        return "Ophthalmic"
    if c.startswith(("D01", "D02", "D03", "D04", "D05", "D06", "D07", "D08", "D09", "D10", "D11")):
        return "Dermatological"
    return None


def reconcile_medical_framing(build) -> dict[str, int]:
    """Re-rank `atc_primary` by systemic clinical priority, align `medical_category`, and
    exclude withdrawn or recreational-only rows from approved-medicine browse lists."""
    atc_by_sid: dict[int, list[str]] = {}
    for sid, code in build.cur.execute(
        "SELECT substance_id, atc_code FROM substance_atc"
    ).fetchall():
        atc_by_sid.setdefault(sid, []).append(code)

    atc_reranked = 0
    cat_updated = 0
    excluded = 0

    rows = build.cur.execute(
        "SELECT id, canonical_name, is_approved_medicine, medical_category, atc_primary FROM substances"
    ).fetchall()

    for sid, cname, is_app, old_mcat, old_atc in rows:
        codes = atc_by_sid.get(sid)
        new_atc = min(codes, key=_atc_priority_key) if codes else old_atc

        if new_atc and new_atc != old_atc:
            build.cur.execute("UPDATE substances SET atc_primary = ? WHERE id = ?", (new_atc, sid))
            atc_reranked += 1
        if codes and new_atc:
            build.cur.execute(
                "UPDATE substance_atc SET is_primary = 0 WHERE substance_id = ?", (sid,)
            )
            build.cur.execute(
                "UPDATE substance_atc SET is_primary = 1 WHERE substance_id = ? AND atc_code = ?",
                (sid, new_atc),
            )

        if cname in _EXCLUDED_FROM_MEDICAL_BROWSE:
            if is_app:
                build.cur.execute(
                    "UPDATE substances SET is_approved_medicine = 0 WHERE id = ?", (sid,)
                )
                excluded += 1
            continue

        if not is_app:
            continue

        new_mcat = (
            _MEDICAL_CATEGORY_OVERRIDES.get(cname)
            or _atc_to_medical_category(new_atc)
            or old_mcat
            or "Other"
        )
        if new_mcat != old_mcat:
            build.cur.execute(
                "UPDATE substances SET medical_category = ? WHERE id = ?", (new_mcat, sid)
            )
            cat_updated += 1

    return {
        "atc_primary_reranked": atc_reranked,
        "medical_category_updated": cat_updated,
        "medical_browse_excluded": excluded,
    }
