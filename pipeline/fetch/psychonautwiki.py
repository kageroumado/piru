#!/usr/bin/env python3
"""Fetch every substance from PsychonautWiki's GraphQL endpoint and save a
bundled snapshot the SQLite build can ingest as the `psychonautwiki` source.

PsychonautWiki was the main provider of full per-route duration profiles
(onset / comeup / peak / offset / total / afterglow) in older versions of the
app, but the runtime integration was removed in commit 76d9e6f because the
API was "consistently down" at that point. The source slug was kept in the
sources table as a placeholder, with no ingest function — leaving ~46% of
substances in the bundled DB with no duration data at all, even when PW had
it. This script restores that data as a versioned snapshot the bundled SQLite
ships, dropping the runtime API dependency.

The output JSON matches the shape `_ingest_substance_record` expects via
`ingest_psychonautwiki_snapshot` in `pipeline/build/sqlite.py` — same
schema as `data/intermediate/sourced-substances.json`, with
`provenance = "psychonautwiki"`.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path
from typing import Any

import httpx

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "pipeline"))
from http_client import create_client, post_json  # noqa: E402

ENDPOINT = "https://api.psychonautwiki.org/"
OUTPUT = REPO / "data" / "sources" / "psychonautwiki.json"
PAGE_SIZE = 100
#: Minimum usable records required before overwriting the committed snapshot.
MIN_RECORDS = 200
TIMEOUT = 30.0
RETRIES = 4
SPACING = 0.25

PAGE_QUERY_TEMPLATE = """
{
  substances(limit: %d, offset: %d) {
    name
    url
    commonNames
    class { chemical psychoactive }
    tolerance { full half zero }
    addictionPotential
    summary
    roas {
      name
      dose {
        units
        threshold
        light { min max }
        common { min max }
        strong { min max }
        heavy
      }
      duration {
        onset     { min max units }
        comeup    { min max units }
        peak      { min max units }
        offset    { min max units }
        total     { min max units }
        afterglow { min max units }
      }
    }
  }
}
""".strip()


def fetch_page(client: httpx.Client, *, limit: int, offset: int) -> list[dict[str, Any]] | None:
    query = PAGE_QUERY_TEMPLATE % (limit, offset)
    try:
        payload = post_json(
            ENDPOINT,
            {"query": query},
            client=client,
            retries=RETRIES,
        )
    except (httpx.HTTPError, ValueError) as exc:
        print(f"  page offset={offset} failed: {exc}", file=sys.stderr)
        return None
    if not isinstance(payload, dict):
        print(f"  page offset={offset}: unexpected payload type", file=sys.stderr)
        return None
    if "errors" in payload:
        print(f"  GraphQL errors at offset={offset}: {payload['errors']}", file=sys.stderr)
        return None
    substances = (payload.get("data") or {}).get("substances")
    if not isinstance(substances, list):
        print(f"  page offset={offset}: missing substances list", file=sys.stderr)
        return None
    return [s for s in substances if isinstance(s, dict)]


# ---------------------------------------------------------------------------
# Normalisation
# ---------------------------------------------------------------------------


def to_minutes(amount: float | None, units: str | None) -> float | None:
    if amount is None or units is None:
        return None
    units = units.lower()
    if units in ("minute", "minutes", "min"):
        return float(amount)
    if units in ("hour", "hours", "h"):
        return float(amount) * 60.0
    if units in ("second", "seconds", "sec", "s"):
        return float(amount) / 60.0
    if units in ("day", "days", "d"):
        return float(amount) * 60.0 * 24.0
    # Unknown unit — drop rather than guess.
    return None


def normalise_duration(d: dict | None) -> dict[str, dict[str, float]]:
    if not d:
        return {}
    out: dict[str, dict[str, float]] = {}
    for phase in ("onset", "comeup", "peak", "offset", "total", "afterglow"):
        phase_value = d.get(phase)
        if not isinstance(phase_value, dict):
            continue
        units = phase_value.get("units")
        mn = to_minutes(phase_value.get("min"), units)
        mx = to_minutes(phase_value.get("max"), units)
        if mn is None or mx is None:
            continue
        out[phase] = {"min": mn, "max": mx}
    return out


def normalise_dose(d: dict | None) -> dict[str, Any]:
    """Convert PW's dose shape ({light: {min, max}, ...}) into the
    sourced-substances format ({light: {lower, upper}, ...})."""
    if not d:
        return {}
    out: dict[str, Any] = {}
    for key in ("light", "common", "strong"):
        r = d.get(key)
        if isinstance(r, dict) and r.get("min") is not None and r.get("max") is not None:
            out[key] = {"lower": float(r["min"]), "upper": float(r["max"])}
    if d.get("threshold") is not None:
        out["threshold"] = float(d["threshold"])
    if d.get("heavy") is not None:
        out["heavy"] = float(d["heavy"])
    return out


# Chemical-class strings → the app's SubstanceCategory raw values.
# Checked first because chemical class is usually more specific than the
# psychoactive class. Without this, PW's "Depressant" psychoactive label
# (priority 3) overrides TripSit's "Benzodiazepine" label (priority 4) for
# every benzo in the catalogue, breaking class-based interaction rules.
_CHEMICAL_CATEGORY_MAP = {
    "benzodiazepines": "Benzodiazepine",
    "cannabinoids": "Cannabinoid",
    "cannabinoid": "Cannabinoid",
    "phytocannabinoids": "Cannabinoid",
    "antipsychotics": "Antipsychotic",
}

# Psychoactive class strings → SubstanceCategory raw values. Mapped
# conservatively; unknown classes drop to nil so other sources can win the
# category resolution rather than getting saddled with "Other".
_PSYCHOACTIVE_CATEGORY_MAP = {
    "stimulants": "Stimulant",
    "stimulant": "Stimulant",
    "psychedelics": "Psychedelic",
    "psychedelic": "Psychedelic",
    "dissociatives": "Dissociative",
    "dissociative": "Dissociative",
    "depressants": "Depressant",
    "depressant": "Depressant",
    "opioids": "Opioid",
    "opioid": "Opioid",
    "cannabinoids": "Cannabinoid",
    "cannabinoid": "Cannabinoid",
    "entactogens": "Empathogen",
    "entactogen": "Empathogen",
    "empathogens": "Empathogen",
    "empathogen": "Empathogen",
    "deliriants": "Dysdelic",
    "deliriant": "Dysdelic",
    "benzodiazepines": "Benzodiazepine",
    "benzodiazepine": "Benzodiazepine",
    "gabaergics": "GABAergic",
    "gabaergic": "GABAergic",
    "nootropics": "Nootropic",
    "nootropic": "Nootropic",
    "eugeroics": "Eugeroic",
    "eugeroic": "Eugeroic",
    "antidepressants": "Antidepressant",
    "antidepressant": "Antidepressant",
    "antipsychotics": "Antipsychotic",
    "antipsychotic": "Antipsychotic",
}


def pick_category(class_obj: dict | None) -> str | None:
    if not isinstance(class_obj, dict):
        return None
    chem = class_obj.get("chemical") or []
    for entry in chem:
        if not isinstance(entry, str):
            continue
        cat = _CHEMICAL_CATEGORY_MAP.get(entry.strip().lower())
        if cat:
            return cat
    psy = class_obj.get("psychoactive") or []
    for entry in psy:
        if not isinstance(entry, str):
            continue
        cat = _PSYCHOACTIVE_CATEGORY_MAP.get(entry.strip().lower())
        if cat:
            return cat
    return None


def pick_default_route(roas: list[dict]) -> str:
    """First with full duration → first with any dose → first → 'oral'."""
    for r in roas:
        if isinstance(r, dict) and r.get("duration") and r.get("dose"):
            return r.get("name") or "oral"
    for r in roas:
        if isinstance(r, dict) and r.get("dose"):
            return r.get("name") or "oral"
    if roas and isinstance(roas[0], dict):
        return roas[0].get("name") or "oral"
    return "oral"


def to_record(substance: dict) -> dict | None:
    name = (substance.get("name") or "").strip()
    if not name:
        return None
    roas = substance.get("roas") or []
    routes: list[dict] = []
    for r in roas:
        if not isinstance(r, dict):
            continue
        route_name = (r.get("name") or "").strip()
        if not route_name:
            continue
        dose = normalise_dose(r.get("dose"))
        duration = normalise_duration(r.get("duration"))
        # Skip route rows that contribute nothing — keeps the snapshot small.
        if not dose and not duration:
            continue
        unit = ((r.get("dose") or {}).get("units") or "mg") or "mg"
        entry: dict[str, Any] = {"route": route_name, "unit": unit}
        if dose:
            entry["doses"] = dose
        if duration:
            entry["duration"] = duration
        routes.append(entry)

    if not routes:
        # No usable route data — skip the record. The substance might still
        # be added by another source, so just don't claim PW data for it.
        return None

    aliases = []
    for alias in substance.get("commonNames") or []:
        if isinstance(alias, str) and alias.strip() and alias.strip().lower() != name.lower():
            aliases.append(alias.strip())

    tags: list[str] = []
    chem_classes = (substance.get("class") or {}).get("chemical") or []
    for chem in chem_classes:
        if isinstance(chem, str) and chem.strip():
            tags.append(f"class:{chem.strip().lower()}")

    record: dict[str, Any] = {
        "name": name,
        "aliases": aliases,
        "defaultRoute": pick_default_route(roas),
        "routes": routes,
        "effects": [],
        "sources": [substance.get("url")] if substance.get("url") else [],
        "tags": tags,
    }
    category = pick_category(substance.get("class"))
    if category:
        record["category"] = category

    summary = (substance.get("summary") or "").strip()
    if summary:
        # PW summaries are usually short; not currently consumed by the app
        # but keep them so the snapshot stays self-describing.
        record["psychonautWikiSummary"] = summary

    return record


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="fetch and validate without writing the snapshot",
    )
    args = parser.parse_args()

    target = OUTPUT.relative_to(Path.cwd()) if OUTPUT.is_relative_to(Path.cwd()) else OUTPUT
    print(f"Fetching PsychonautWiki snapshot → {target}", file=sys.stderr)

    by_name: dict[str, dict[str, Any]] = {}
    total_fetched = 0
    offset = 0

    with create_client(timeout=TIMEOUT) as client:
        while True:
            page = fetch_page(client, limit=PAGE_SIZE, offset=offset)
            if page is None:
                print(
                    f"Aborting: failed to fetch page at offset={offset}; snapshot left untouched.",
                    file=sys.stderr,
                )
                return 1
            if not page:
                break
            total_fetched += len(page)
            for substance in page:
                record = to_record(substance)
                if record:
                    by_name[record["name"].lower()] = {
                        "provenance": "psychonautwiki",
                        "substance": record,
                    }
            print(
                f"  offset={offset}: +{len(page)} raw ({len(by_name)} usable records)",
                file=sys.stderr,
            )
            if len(page) < PAGE_SIZE:
                break
            offset += len(page)
            time.sleep(SPACING)

    records = sorted(by_name.values(), key=lambda r: r["substance"]["name"].lower())
    if len(records) < MIN_RECORDS:
        print(
            f"Aborting: only {len(records)} usable records (minimum {MIN_RECORDS}); "
            "refusing to overwrite snapshot.",
            file=sys.stderr,
        )
        return 1

    if args.dry_run:
        print(
            f"\n✓ Dry run OK: {len(records)} usable records from {total_fetched} substances",
            file=sys.stderr,
        )
        return 0

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(records, indent=2, ensure_ascii=False) + "\n")
    print(
        f"\n✓ Wrote {len(records)} records (from {total_fetched} substances) to {OUTPUT}",
        file=sys.stderr,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
