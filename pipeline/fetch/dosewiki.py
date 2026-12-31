#!/usr/bin/env python3
"""Fetch dose.wiki's EN, Simplified Chinese, legality, and glossary snapshots.

dose.wiki (https://dose.wiki, CC0 1.0) is an encyclopedia compiled from ten
reference sites — PsychonautWiki, TripSit and Erowid among them — with an
editorial merge applied on top and expert review tracked per article as
``review_state`` (``completed``, ``in_progress``, ``needed``) and
``expert_reviewed``.

The fetch reads the public **API** (rather than `SubstanceIndex.json`) so every
article keeps ``publicRevision``, ``review_state``, ``expert_reviewed``, and
locale translation metadata. One filter runs here rather than at build time,
because committed snapshots in this public repo redistribute whatever they
contain: ``LICENSE_BLOCKED`` names the fields Piru may never redistribute
(TripSit interactions and ProtestKit reagent testing).

Usage:
    python3 pipeline/fetch/dosewiki.py
    python3 pipeline/fetch/dosewiki.py --force
    python3 pipeline/fetch/dosewiki.py --skip-zh --skip-glossary

Writes:
    data/sources/dosewiki.json              EN substance snapshot (slug-sorted)
    data/sources/dosewiki-zh.json           Simplified Chinese prose/tolerance snapshot
    data/sources/dosewiki-legality.json     ISO-3166 normalized country legality snapshot
    data/sources/dosewiki-glossary-zh.json  CC0 zh-Hans glossary entries
    data/sources/dosewiki.meta.json         provenance, schema version, and run counts
"""

import argparse
import json
import re
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import httpx

PIPELINE_DIR = Path(__file__).resolve().parents[1]
if str(PIPELINE_DIR) not in sys.path:
    sys.path.insert(0, str(PIPELINE_DIR))

import http_client  # noqa: E402

API = "https://dose.wiki/api/v1"
ROSTER = f"{API}/substances?limit=100"
RECORD = f"{API}/substances/{{slug}}"
GLOSSARY_URL = "https://dose.wiki/open-data/Glossary.json"
LICENSE_URL = "https://dose.wiki/docs/license"
LICENSE = (
    "CC0 1.0. The interaction and reagent fields are excluded: they carry "
    "TripSit's and ProtestKit's terms, not dose.wiki's."
)
GLOSSARY_LICENSE = "CC0 1.0 (dose.wiki approved translation glossary)."

#: Bump whenever the projected schema changes so incremental runs never reuse
#: stale projections whose upstream ``publicRevision`` stayed the same.
PROJECTION_VERSION = 2

#: Concurrent API record requests. Six keeps a full EN+ZH refresh polite while
#: finishing in under a minute over a pooled HTTP client.
CONCURRENCY = 6

#: Refuse to overwrite committed snapshots with a truncated run.
MIN_RECORDS = 200

SOURCES_DIR = Path(__file__).resolve().parents[2] / "data" / "sources"
OUTPUT = SOURCES_DIR / "dosewiki.json"
ZH_OUTPUT = SOURCES_DIR / "dosewiki-zh.json"
LEGALITY_OUTPUT = SOURCES_DIR / "dosewiki-legality.json"
GLOSSARY_ZH_OUTPUT = SOURCES_DIR / "dosewiki-glossary-zh.json"
META = OUTPUT.with_suffix(".meta.json")

#: Fields Piru may never redistribute. ``interactions`` is TripSit's combination
#: data under non-commercial terms and the reagent fields are ProtestKit's; Piru
#: ships on the App Store and this repo is public, so neither may reach
#: ``data/sources/``. Piru ingests TripSit's matrix from TripSit directly.
LICENSE_BLOCKED = ("interactions", "reagent_testing", "reagent_testing_normalized")

#: Fields dropped for content or size reasons, each with the reason it stays out.
DROPPED = {
    # AI-drafted narrative sections with no Piru surface to render them.
    "history_culture": "AI-drafted narrative, no surface",
    # Graded addiction/psychosis/seizure risk as AI prose plus level words with
    # no published rubric, and Piru has no table that could hold a risk grade.
    "harm_potential": "AI-graded risk with no rubric and no surface",
    # Landing pages — an EMCDDA index, a Bluelight thread, an archive.org
    # capture. Piru's `is_identifier_citation` already rejects that shape.
    "citations": "landing pages, not citeable works",
    "source_citations": "landing pages, not citeable works",
    # The key exists on every record and is empty on every record.
    "comparisons": "empty on every record",
    # Identical to `binding_sites` row-for-row with the affinity dropped, so
    # reading both doubles every binding.
    "pharmacology.receptor_profile": "a restatement of binding_sites",
    # Per-state US statutes add 12+ MB of verbose prose; country-level US status
    # is kept in `dosewiki-legality.json`.
    "legality.usStates": "US state-level prose (~12+ MB); country-level US kept",
    "legality.usStatesNote": "US state-level footnote paired with omitted usStates",
}

#: Top-level EN fields copied verbatim into `dosewiki.json`.
#: `subjective_effects`, `pharmacology`, and `references` are projected separately.
KEPT_TOP_LEVEL = (
    "slug",
    "title",
    "summary",
    "priority",
    "expert_reviewed",
    "review_state",
    "reviewed_revision",
    "publicRevision",
    "identification",
    "classification",
    "dosage",
    "duration",
    "tolerance",
)

#: Pharmacology sub-keys kept in `dosewiki.json`. `pharmacodynamics` and
#: `pharmacokinetics` are AI-drafted prose and stay out.
KEPT_PHARMACOLOGY = (
    "binding_sites",
    "metabolites",
    "route_half_life",
    "route_half_life_notes",
    "route_bioavailability",
)

#: Translation metadata sub-keys kept in `dosewiki-zh.json`.
KEPT_ZH_TRANSLATION = ("status", "segments", "reviewed_at", "url")

#: Valid canonical legality buckets defined by dose.wiki.
VALID_CANONICAL_STATUSES = frozenset(
    {
        "prohibited",
        "restricted_other",
        "analog_covered",
        "prescription_only",
        "unscheduled",
        "decriminalized",
        "precursor_controlled",
        "legal_regulated",
    }
)

#: Unrecognized joke micronations dropped from `dosewiki-legality.json`.
DROPPED_COUNTRIES = frozenset({"Republic of Molossia"})

#: When two upstream country keys map to the same ISO code on one substance,
#: prefer the canonical upstream spelling over the alias.
PREFERRED_COUNTRY_NAMES = {
    "RU": "Russia",
    "SK": "Slovakia",
}

#: Complete upstream country name -> ISO 3166-1 alpha-2 (plus `"EU"`).
COUNTRY_TO_ISO: dict[str, str] = {
    "Afghanistan": "AF",
    "Albania": "AL",
    "Algeria": "DZ",
    "Andorra": "AD",
    "Angola": "AO",
    "Antigua and Barbuda": "AG",
    "Argentina": "AR",
    "Armenia": "AM",
    "Australia": "AU",
    "Austria": "AT",
    "Azerbaijan": "AZ",
    "Bahamas": "BS",
    "Bahrain": "BH",
    "Bangladesh": "BD",
    "Barbados": "BB",
    "Belarus": "BY",
    "Belgium": "BE",
    "Belize": "BZ",
    "Benin": "BJ",
    "Bhutan": "BT",
    "Bolivia": "BO",
    "Bosnia and Herzegovina": "BA",
    "Botswana": "BW",
    "Brazil": "BR",
    "British Virgin Islands": "VG",
    "Brunei": "BN",
    "Bulgaria": "BG",
    "Burkina Faso": "BF",
    "Burundi": "BI",
    "Cabo Verde": "CV",
    "Cambodia": "KH",
    "Cameroon": "CM",
    "Canada": "CA",
    "Cape Verde": "CV",
    "Central African Republic": "CF",
    "Chad": "TD",
    "Chile": "CL",
    "China": "CN",
    "Colombia": "CO",
    "Comoros": "KM",
    "Costa Rica": "CR",
    "Côte d'Ivoire": "CI",
    "Croatia": "HR",
    "Cuba": "CU",
    "Cyprus": "CY",
    "Czech Republic": "CZ",
    "Czechia": "CZ",
    "Democratic Republic of the Congo": "CD",
    "Denmark": "DK",
    "Djibouti": "DJ",
    "Dominica": "DM",
    "Dominican Republic": "DO",
    "Ecuador": "EC",
    "Egypt": "EG",
    "El Salvador": "SV",
    "Equatorial Guinea": "GQ",
    "Eritrea": "ER",
    "Estonia": "EE",
    "Eswatini": "SZ",
    "Ethiopia": "ET",
    "European Union": "EU",
    "Fiji": "FJ",
    "Finland": "FI",
    "France": "FR",
    "Gabon": "GA",
    "Gambia": "GM",
    "Georgia": "GE",
    "Germany": "DE",
    "Ghana": "GH",
    "Greece": "GR",
    "Grenada": "GD",
    "Guatemala": "GT",
    "Guernsey": "GG",
    "Guinea": "GN",
    "Guinea-Bissau": "GW",
    "Guyana": "GY",
    "Haiti": "HT",
    "Honduras": "HN",
    "Hong Kong": "HK",
    "Hungary": "HU",
    "Iceland": "IS",
    "India": "IN",
    "Indonesia": "ID",
    "Iran": "IR",
    "Iraq": "IQ",
    "Ireland": "IE",
    "Isle of Man": "IM",
    "Israel": "IL",
    "Italy": "IT",
    "Ivory Coast": "CI",
    "Jamaica": "JM",
    "Japan": "JP",
    "Jersey": "JE",
    "Jordan": "JO",
    "Kazakhstan": "KZ",
    "Kenya": "KE",
    "Kiribati": "KI",
    "Kuwait": "KW",
    "Kyrgyzstan": "KG",
    "Laos": "LA",
    "Latvia": "LV",
    "Lebanon": "LB",
    "Lesotho": "LS",
    "Liberia": "LR",
    "Libya": "LY",
    "Liechtenstein": "LI",
    "Lithuania": "LT",
    "Luxembourg": "LU",
    "Macao": "MO",
    "Macau": "MO",
    "Madagascar": "MG",
    "Malawi": "MW",
    "Malaysia": "MY",
    "Maldives": "MV",
    "Mali": "ML",
    "Malta": "MT",
    "Marshall Islands": "MH",
    "Mauritania": "MR",
    "Mauritius": "MU",
    "Mexico": "MX",
    "Micronesia": "FM",
    "Moldova": "MD",
    "Monaco": "MC",
    "Mongolia": "MN",
    "Montenegro": "ME",
    "Morocco": "MA",
    "Mozambique": "MZ",
    "Myanmar": "MM",
    "Namibia": "NA",
    "Nauru": "NR",
    "Nepal": "NP",
    "Netherlands": "NL",
    "New Zealand": "NZ",
    "Nicaragua": "NI",
    "Niger": "NE",
    "Nigeria": "NG",
    "North Korea": "KP",
    "North Macedonia": "MK",
    "Norway": "NO",
    "Oman": "OM",
    "Pakistan": "PK",
    "Palau": "PW",
    "Palestine": "PS",
    "Panama": "PA",
    "Papua New Guinea": "PG",
    "Paraguay": "PY",
    "Peru": "PE",
    "Philippines": "PH",
    "Poland": "PL",
    "Portugal": "PT",
    "Puerto Rico": "PR",
    "Qatar": "QA",
    "Republic of the Congo": "CG",
    "Romania": "RO",
    "Russia": "RU",
    "Russian Federation": "RU",
    "Rwanda": "RW",
    "Saint Kitts and Nevis": "KN",
    "Saint Lucia": "LC",
    "Saint Vincent and the Grenadines": "VC",
    "Samoa": "WS",
    "San Marino": "SM",
    "Sao Tome and Principe": "ST",
    "Saudi Arabia": "SA",
    "Senegal": "SN",
    "Serbia": "RS",
    "Seychelles": "SC",
    "Sierra Leone": "SL",
    "Singapore": "SG",
    "Slovak Republic": "SK",
    "Slovakia": "SK",
    "Slovenia": "SI",
    "Solomon Islands": "SB",
    "Somalia": "SO",
    "South Africa": "ZA",
    "South Korea": "KR",
    "South Sudan": "SS",
    "Spain": "ES",
    "Sri Lanka": "LK",
    "Sudan": "SD",
    "Suriname": "SR",
    "Sweden": "SE",
    "Switzerland": "CH",
    "Syria": "SY",
    "Taiwan": "TW",
    "Tajikistan": "TJ",
    "Tanzania": "TZ",
    "Thailand": "TH",
    "Timor-Leste": "TL",
    "Togo": "TG",
    "Tonga": "TO",
    "Trinidad and Tobago": "TT",
    "Tunisia": "TN",
    "Turkey": "TR",
    "Türkiye": "TR",
    "Turkmenistan": "TM",
    "Tuvalu": "TV",
    "Uganda": "UG",
    "Ukraine": "UA",
    "United Arab Emirates": "AE",
    "United Kingdom": "GB",
    "United States": "US",
    "Uruguay": "UY",
    "Uzbekistan": "UZ",
    "Vanuatu": "VU",
    "Vatican City": "VA",
    "Venezuela": "VE",
    "Vietnam": "VN",
    "Yemen": "YE",
    "Zambia": "ZM",
    "Zimbabwe": "ZW",
}

_CITE_MARKER_RE = re.compile(r"\s*\[(?:cite:[^\]]+|citation-needed)\]")
_MULTI_SPACE_RE = re.compile(r"\s{2,}")
_CJK_RE = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]")
_SENTENCE_BREAK_RE = re.compile(
    r"(?<!\bNo)(?<!\bArt)(?<!\bSec)(?<!\bSt)(?<!\bss)(?<!\bs)"
    r"(?<!\bU\.S)(?<!\bDr)(?<!\bCh)(?<!\bPt)(?<!\bv)\.\s+(?=[A-Z0-9])"
)

#: Max length for concise legality notes kept in `dosewiki-legality.json`.
MAX_LEGALITY_NOTE_FULL = 180
MAX_LEGALITY_NOTE_SENTENCE = 240


def clean_cite_markers(value: str | None) -> str:
    """Strip dose.wiki inline `[cite:...]` and `[citation-needed]` markers."""
    if not value or not isinstance(value, str):
        return ""
    return _MULTI_SPACE_RE.sub(" ", _CITE_MARKER_RE.sub("", value)).strip()


def concise_legality_note(value: str | None) -> str:
    """Clean citation markers and keep a concise legal summary (<= 240 chars)."""
    text = clean_cite_markers(value)
    if not text or len(text) <= MAX_LEGALITY_NOTE_FULL:
        return text
    match = _SENTENCE_BREAK_RE.search(text)
    candidate = text[: match.start() + 1] if match and match.start() >= 20 else text
    if len(candidate) <= MAX_LEGALITY_NOTE_SENTENCE:
        return candidate
    cut = candidate[: MAX_LEGALITY_NOTE_SENTENCE - 1]
    if " " in cut:
        cut = cut.rsplit(" ", 1)[0]
    return cut.rstrip(" ,;:") + "…"


def infer_canonical_status(status: str) -> str:
    """Map an unnormalized upstream legal status string to dose.wiki's enum."""
    low = status.lower()
    if any(tok in low for tok in ("analogue", "analog", "psychoactive substances act")):
        return "analog_covered"
    if "decriminalized" in low or "decriminalised" in low:
        return "decriminalized"
    if "precursor" in low:
        return "precursor_controlled"
    if "prescription" in low or "approved pharmaceutical" in low:
        return "prescription_only"
    if "schedule iv" in low or "not approved" in low:
        return "restricted_other"
    if "unscheduled" in low:
        if re.search(r"\bschedule\b", low):
            return "restricted_other"
        return "unscheduled"
    if any(
        re.search(pat, low)
        for pat in (
            r"\bpharmacy only\b",
            r"\bover the counter\b",
            r"\botc\b",
            r"\bregulated\b",
            r"\blegal\b",
            r"\bnational treasure\b",
        )
    ):
        return "legal_regulated"
    if any(
        re.search(pat, low)
        for pat in (
            r"\billegal\b",
            r"\bprohibited\b",
            r"\bbanned\b",
            r"\bclass [abc]\b",
            r"\bschedule (?:i|ii|iii)\b",
            r"\bcontrolled\b",
        )
    ):
        return "prohibited"
    return "restricted_other"


def _extract_effect_names(container: Any) -> list[str]:
    """Pull deduplicated canonical effect names from a subcategory or list."""
    names: list[str] = []
    seen: set[str] = set()
    items = (
        container.get("effects")
        if isinstance(container, dict)
        else (container if isinstance(container, list) else [])
    )
    for item in items or []:
        raw = (
            item.get("name") if isinstance(item, dict) else (item if isinstance(item, str) else "")
        )
        name = clean_cite_markers(raw)
        if name and name not in seen:
            seen.add(name)
            names.append(name)
    return names


def project_subjective_effects(se: Any) -> dict[str, Any] | None:
    """Project `subjective_effects` to canonical effect names grouped by domain.

    Drops multi-megabyte narrative `description`/`note` prose while keeping every
    structured sensory, cognitive, and physical effect tag.
    """
    if not isinstance(se, dict):
        return None
    out: dict[str, Any] = {}
    sensory_out: dict[str, list[str]] = {}
    for sense, sdata in sorted((se.get("sensory") or {}).items()):
        if not isinstance(sdata, dict):
            continue
        names: list[str] = []
        seen: set[str] = set()
        for subval in (sdata.get("subcategories") or {}).values():
            for name in _extract_effect_names(subval):
                if name not in seen:
                    seen.add(name)
                    names.append(name)
        for name in _extract_effect_names(sdata.get("effects")):
            if name not in seen:
                seen.add(name)
                names.append(name)
        if names:
            sensory_out[sense] = names
    if sensory_out:
        out["sensory"] = sensory_out

    for domain in ("cognitive", "physical"):
        names = []
        seen = set()
        for cat_val in (se.get(domain) or {}).values():
            for name in _extract_effect_names(cat_val):
                if name not in seen:
                    seen.add(name)
                    names.append(name)
        if names:
            out[domain] = names

    return out or None


def project(record: dict[str, Any]) -> dict[str, Any]:
    """Project one EN API record to what Piru stores in `dosewiki.json`.

    Built by naming what is kept rather than deleting what is not, so upstream
    additions never land in the snapshot unnoticed.
    """
    out: dict[str, Any] = {key: record[key] for key in KEPT_TOP_LEVEL if key in record}
    subjective_effects = project_subjective_effects(record.get("subjective_effects"))
    if subjective_effects:
        out["subjective_effects"] = subjective_effects
    pharmacology = record.get("pharmacology") or {}
    kept_pharmacology = {key: pharmacology[key] for key in KEPT_PHARMACOLOGY if key in pharmacology}
    if kept_pharmacology:
        out["pharmacology"] = kept_pharmacology
    # Bibliographic identifiers are facts; keep only references naming a DOI or PMID.
    references = [
        ref for ref in (record.get("references") or []) if ref.get("doi") or ref.get("pmid")
    ]
    if references:
        out["references"] = references
    return out


def project_zh(record: dict[str, Any]) -> dict[str, Any]:
    """Project one `locale=zh-Hans` record for `dosewiki-zh.json`.

    Omits `legality` (~35 MB) because `dosewiki-legality.json` already provides
    `canonicalStatus` which the app localizes into Chinese directly.
    """
    trans = record.get("translation") or {}
    out: dict[str, Any] = {
        "slug": record["slug"],
        "publicRevision": record.get("publicRevision"),
        "review_state": record.get("review_state"),
        "translation": {key: trans.get(key) for key in KEPT_ZH_TRANSLATION if key in trans},
        "summary": clean_cite_markers(record.get("summary")),
    }
    raw_alts = (record.get("identification") or {}).get("alternative_names") or []
    cjk_alts: list[str] = []
    seen_alts: set[str] = set()
    for alt in raw_alts:
        cleaned = clean_cite_markers(alt)
        if cleaned and _CJK_RE.search(cleaned) and cleaned not in seen_alts:
            seen_alts.add(cleaned)
            cjk_alts.append(cleaned)
    if cjk_alts:
        out["alternative_names_zh"] = cjk_alts

    raw_tol = record.get("tolerance")
    if isinstance(raw_tol, dict):
        tol_out: dict[str, Any] = {}
        for key, value in raw_tol.items():
            if isinstance(value, str):
                cleaned = clean_cite_markers(value)
                if cleaned:
                    tol_out[key] = cleaned
            elif isinstance(value, list):
                items = [clean_cite_markers(x) for x in value if isinstance(x, str)]
                items = [x for x in items if x]
                if items:
                    tol_out[key] = items
        if tol_out:
            out["tolerance"] = tol_out
    return out


def project_legality(
    record: dict[str, Any],
    *,
    dropped_countries: Counter[str] | None = None,
    collapsed_aliases: Counter[str] | None = None,
    inferred_statuses: list[str] | None = None,
) -> dict[str, Any]:
    """Extract ISO-3166 normalized legality from one EN record."""
    legality = record.get("legality") or {}
    out: dict[str, Any] = {
        "slug": record["slug"],
        "publicRevision": record.get("publicRevision"),
    }
    international = [
        cleaned
        for item in (legality.get("international") or [])
        if (cleaned := clean_cite_markers(item))
    ]
    if international:
        out["international"] = international

    raw_countries = legality.get("countries") or {}
    countries: dict[str, dict[str, Any]] = {}
    chosen_source_name: dict[str, str] = {}

    for raw_name, entry in sorted(raw_countries.items()):
        if raw_name in DROPPED_COUNTRIES:
            if dropped_countries is not None:
                dropped_countries[raw_name] += 1
            continue
        iso = COUNTRY_TO_ISO.get(raw_name)
        if iso is None:
            raise ValueError(
                f"Unmapped legality country name: {raw_name!r} (slug={record['slug']})"
            )
        if not isinstance(entry, dict):
            continue

        if iso in countries:
            preferred = PREFERRED_COUNTRY_NAMES.get(iso)
            prev_name = chosen_source_name[iso]
            if preferred and raw_name == preferred:
                if collapsed_aliases is not None:
                    collapsed_aliases[f"{prev_name} -> {iso}"] += 1
            else:
                if collapsed_aliases is not None:
                    collapsed_aliases[f"{raw_name} -> {iso}"] += 1
                continue

        status = clean_cite_markers(entry.get("status"))
        canonical = entry.get("canonicalStatus")
        if canonical not in VALID_CANONICAL_STATUSES:
            canonical = infer_canonical_status(status)
            if inferred_statuses is not None:
                inferred_statuses.append(f"{record['slug']}:{iso}")

        projected_entry: dict[str, Any] = {"canonicalStatus": canonical}
        if status:
            projected_entry["status"] = status
        designation = clean_cite_markers(entry.get("designation"))
        if designation:
            projected_entry["designation"] = designation
        notes = concise_legality_note(entry.get("notes"))
        if notes:
            projected_entry["notes"] = notes
        if entry.get("citationNeeded") is True:
            projected_entry["citationNeeded"] = True

        countries[iso] = projected_entry
        chosen_source_name[iso] = raw_name

    if countries:
        out["countries"] = countries
    return out


def project_glossary_zh(payload: dict[str, Any]) -> list[dict[str, Any]]:
    """Extract all `zh-Hans` entries from `Glossary.json`, sorted deterministically."""
    items: list[dict[str, Any]] = []
    for raw in payload.get("items") or []:
        if raw.get("locale") != "zh-Hans":
            continue
        entry: dict[str, Any] = {
            "term": raw["term"],
            "kind": raw["kind"],
            "rendering": raw["rendering"],
            "provenance": raw.get("provenance") or "",
        }
        if raw.get("variants"):
            entry["variants"] = list(raw["variants"])
        if raw.get("aliases"):
            entry["aliases"] = list(raw["aliases"])
        if raw.get("updated_at"):
            entry["updated_at"] = raw["updated_at"]
        items.append(entry)
    items.sort(key=lambda item: (item["kind"], item["term"]))
    return items


def _zh_cache_key(record: dict[str, Any]) -> tuple[Any, Any, Any, Any]:
    trans = record.get("translation") or {}
    return (
        record.get("publicRevision"),
        trans.get("status"),
        trans.get("segments"),
        trans.get("reviewed_at"),
    )


def _walk_keys(node: Any):
    if isinstance(node, dict):
        for key, value in node.items():
            yield key
            yield from _walk_keys(value)
    elif isinstance(node, list):
        for item in node:
            yield from _walk_keys(item)


def assert_no_license_blocked(payload: Any, label: str) -> None:
    """Refuse to write any payload containing a `LICENSE_BLOCKED` key at any depth."""
    blocked = set(LICENSE_BLOCKED)
    found = set(_walk_keys(payload)) & blocked
    if found:
        raise RuntimeError(f"{label} contains license-blocked keys: {sorted(found)}")


def roster(client: httpx.Client) -> tuple[list[dict[str, Any]], int]:
    """Every substance preview the API lists, and the total it reports."""
    rows: list[dict[str, Any]] = []
    total = 0
    url: str | None = ROSTER
    while url:
        page = http_client.get_json(url, client=client)
        rows.extend(page.get("data") or [])
        total = (page.get("meta") or {}).get("total") or total
        cursor = (page.get("pagination") or {}).get("next_cursor")
        url = f"{ROSTER}&cursor={cursor}" if cursor else None
    return rows, total


def fetch_record(
    client: httpx.Client, slug: str, *, locale: str | None = None
) -> dict[str, Any] | None:
    params = {"locale": locale} if locale else None
    try:
        payload = http_client.get_json(RECORD.format(slug=slug), client=client, params=params)
        return (payload or {}).get("data")
    except (httpx.HTTPError, ValueError) as error:
        suffix = f" ({locale})" if locale else ""
        print(f"  ! {slug}{suffix}: {error}", file=sys.stderr)
        return None


def _load_meta_projection_version() -> int | None:
    if not META.exists():
        return None
    try:
        return json.loads(META.read_text()).get("projection_version")
    except ValueError:
        return None


def _load_previous_by_slug(path: Path) -> dict[str, dict[str, Any]]:
    if not path.exists():
        return {}
    try:
        payload = json.loads(path.read_text())
    except ValueError:
        return {}
    return {rec["slug"]: rec for rec in payload.get("records") or [] if rec.get("slug")}


def _write_json(path: Path, payload: dict[str, Any], label: str) -> None:
    assert_no_license_blocked(payload, label)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(payload, indent=2, ensure_ascii=False, sort_keys=True) + "\n",
        encoding="utf-8",
    )


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--force",
        action="store_true",
        help="Re-project all records even if publicRevision and projection version match.",
    )
    parser.add_argument(
        "--skip-zh",
        action="store_true",
        help="Skip fetching Simplified Chinese substance records (dosewiki-zh.json).",
    )
    parser.add_argument(
        "--skip-glossary",
        action="store_true",
        help="Skip fetching the CC0 glossary (dosewiki-glossary-zh.json).",
    )
    parser.add_argument(
        "--concurrency",
        type=int,
        default=CONCURRENCY,
        help=f"Concurrent HTTP worker count (default {CONCURRENCY}).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    prior_version = _load_meta_projection_version()
    can_reuse = (not args.force) and (prior_version == PROJECTION_VERSION)
    if not can_reuse:
        reason = (
            "--force"
            if args.force
            else f"projection_version {prior_version} -> {PROJECTION_VERSION}"
        )
        print(f"Re-projecting all records ({reason})")

    committed_en = _load_previous_by_slug(OUTPUT) if can_reuse else {}
    committed_leg = _load_previous_by_slug(LEGALITY_OUTPUT) if can_reuse else {}
    committed_zh = _load_previous_by_slug(ZH_OUTPUT) if can_reuse else {}

    with http_client.create_client(timeout=60.0) as client:
        previews, total = roster(client)
        listed = sorted({row["slug"] for row in previews if row.get("slug")})
        drafts = sum(1 for row in previews if row.get("slug") and row.get("priority") == "low")
        print(f"dose.wiki roster: {total} substances, {drafts} of them drafts")

        with ThreadPoolExecutor(max_workers=args.concurrency) as pool:
            fetched_en = list(pool.map(lambda s: fetch_record(client, s), listed))

        en_records: list[dict[str, Any]] = []
        legality_records: list[dict[str, Any]] = []
        en_unchanged = 0
        dropped_countries: Counter[str] = Counter()
        collapsed_aliases: Counter[str] = Counter()
        inferred_statuses: list[str] = []

        for slug, record in zip(listed, fetched_en, strict=True):
            prior_en = committed_en.get(slug)
            prior_leg = committed_leg.get(slug)
            if record is None:
                if prior_en:
                    en_records.append(prior_en)
                if prior_leg:
                    legality_records.append(prior_leg)
                continue
            if (
                can_reuse
                and prior_en is not None
                and prior_leg is not None
                and prior_en.get("publicRevision") == record.get("publicRevision")
            ):
                en_records.append(prior_en)
                legality_records.append(prior_leg)
                en_unchanged += 1
                continue
            en_records.append(project(record))
            legality_records.append(
                project_legality(
                    record,
                    dropped_countries=dropped_countries,
                    collapsed_aliases=collapsed_aliases,
                    inferred_statuses=inferred_statuses,
                )
            )

        if len(en_records) < MIN_RECORDS:
            print(
                f"only {len(en_records)} EN records came back (floor {MIN_RECORDS}) — "
                f"refusing to overwrite {OUTPUT}",
                file=sys.stderr,
            )
            return 1

        zh_records: list[dict[str, Any]] = []
        zh_unchanged = 0
        if not args.skip_zh:
            with ThreadPoolExecutor(max_workers=args.concurrency) as pool:
                fetched_zh = list(
                    pool.map(lambda s: fetch_record(client, s, locale="zh-Hans"), listed)
                )
            for slug, record in zip(listed, fetched_zh, strict=True):
                prior_zh = committed_zh.get(slug)
                if record is None:
                    if prior_zh:
                        zh_records.append(prior_zh)
                    continue
                if (
                    can_reuse
                    and prior_zh is not None
                    and _zh_cache_key(prior_zh) == _zh_cache_key(record)
                ):
                    zh_records.append(prior_zh)
                    zh_unchanged += 1
                    continue
                zh_records.append(project_zh(record))

            if len(zh_records) < MIN_RECORDS:
                print(
                    f"only {len(zh_records)} ZH records came back (floor {MIN_RECORDS}) — "
                    f"refusing to overwrite {ZH_OUTPUT}",
                    file=sys.stderr,
                )
                return 1

        glossary_items: list[dict[str, Any]] | None = None
        glossary_generated_at: str | None = None
        if not args.skip_glossary:
            raw_glossary = http_client.get_json(GLOSSARY_URL, client=client)
            glossary_generated_at = raw_glossary.get("generatedAt")
            glossary_items = project_glossary_zh(raw_glossary)

    en_records.sort(key=lambda rec: rec["slug"])
    legality_records.sort(key=lambda rec: rec["slug"])
    zh_records.sort(key=lambda rec: rec["slug"])
    fetched_at = datetime.now(UTC).isoformat(timespec="seconds")

    _write_json(
        OUTPUT,
        {
            "fetched_at": fetched_at,
            "license": LICENSE,
            "license_url": LICENSE_URL,
            "projection_version": PROJECTION_VERSION,
            "records": en_records,
        },
        str(OUTPUT),
    )

    _write_json(
        LEGALITY_OUTPUT,
        {
            "fetched_at": fetched_at,
            "license": LICENSE,
            "license_url": LICENSE_URL,
            "projection_version": PROJECTION_VERSION,
            "records": legality_records,
        },
        str(LEGALITY_OUTPUT),
    )

    if not args.skip_zh:
        _write_json(
            ZH_OUTPUT,
            {
                "fetched_at": fetched_at,
                "locale": "zh-Hans",
                "license": LICENSE,
                "license_url": LICENSE_URL,
                "projection_version": PROJECTION_VERSION,
                "records": zh_records,
            },
            str(ZH_OUTPUT),
        )

    if glossary_items is not None:
        _write_json(
            GLOSSARY_ZH_OUTPUT,
            {
                "fetched_at": fetched_at,
                "generated_at": glossary_generated_at,
                "locale": "zh-Hans",
                "license": GLOSSARY_LICENSE,
                "license_url": LICENSE_URL,
                "source_url": GLOSSARY_URL,
                "count": len(glossary_items),
                "items": glossary_items,
            },
            str(GLOSSARY_ZH_OUTPUT),
        )

    reviewed = sum(1 for rec in en_records if rec.get("expert_reviewed"))
    review_state_counts = Counter(rec.get("review_state") or "unknown" for rec in en_records)
    se_records = sum(1 for rec in en_records if rec.get("subjective_effects"))
    se_entries = sum(
        sum(len(v) for v in (se.get("sensory") or {}).values())
        + len(se.get("cognitive") or [])
        + len(se.get("physical") or [])
        for rec in en_records
        if (se := rec.get("subjective_effects"))
    )
    legality_country_rows = sum(len(rec.get("countries") or {}) for rec in legality_records)
    legality_isos = {iso for rec in legality_records for iso in (rec.get("countries") or {})}

    meta_payload: dict[str, Any] = {
        "source": "dose.wiki public API",
        "api": API,
        "glossary_url": GLOSSARY_URL,
        "human_url_pattern": "https://dose.wiki/{slug}",
        "zh_human_url_pattern": "https://zh.dose.wiki/{slug}",
        "license": LICENSE,
        "license_url": LICENSE_URL,
        "projection_version": PROJECTION_VERSION,
        "license_blocked_fields": list(LICENSE_BLOCKED),
        "dropped_fields": DROPPED,
        "fetched_at": fetched_at,
        "roster_total": total,
        "listed_count": len(listed),
        "draft_count": drafts,
        "records_written": len(en_records),
        "records_unchanged": en_unchanged,
        "expert_reviewed_count": reviewed,
        "review_state_counts": dict(sorted(review_state_counts.items())),
        "reference_count": sum(len(rec.get("references") or []) for rec in en_records),
        "subjective_effects_records": se_records,
        "subjective_effects_entries": se_entries,
        "legality_records_written": len(legality_records),
        "legality_country_rows": legality_country_rows,
        "legality_distinct_countries": len(legality_isos),
        "legality_dropped_countries": dict(sorted(dropped_countries.items())),
        "legality_collapsed_aliases": dict(sorted(collapsed_aliases.items())),
        "legality_inferred_canonical_status_count": len(inferred_statuses),
        "legality_omitted_fields": ["usStates", "usStatesNote"],
    }
    if not args.skip_zh:
        meta_payload["zh_records_written"] = len(zh_records)
        meta_payload["zh_records_unchanged"] = zh_unchanged
        meta_payload["zh_summaries_nonempty"] = sum(
            1 for rec in zh_records if (rec.get("summary") or "").strip()
        )
        meta_payload["zh_omitted_fields"] = ["legality"]
    if glossary_items is not None:
        meta_payload["glossary_zh_count"] = len(glossary_items)
        meta_payload["glossary_zh_human_reviewed"] = sum(
            1 for item in glossary_items if item.get("provenance") == "human_review"
        )
        meta_payload["glossary_zh_by_kind"] = dict(
            sorted(Counter(item["kind"] for item in glossary_items).items())
        )

    _write_json(META, meta_payload, str(META))

    print(
        f"Saved EN ({len(en_records)} records, {reviewed} expert-reviewed, {en_unchanged} unchanged) → {OUTPUT}\n"
        f"Saved Legality ({len(legality_records)} records, {legality_country_rows} country rows across "
        f"{len(legality_isos)} ISO codes) → {LEGALITY_OUTPUT}"
    )
    if not args.skip_zh:
        print(
            f"Saved ZH ({len(zh_records)} records, {meta_payload['zh_summaries_nonempty']} summaries, "
            f"{zh_unchanged} unchanged) → {ZH_OUTPUT}"
        )
    if glossary_items is not None:
        print(
            f"Saved Glossary ZH ({len(glossary_items)} entries, "
            f"{meta_payload['glossary_zh_human_reviewed']} human_review) → {GLOSSARY_ZH_OUTPUT}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
