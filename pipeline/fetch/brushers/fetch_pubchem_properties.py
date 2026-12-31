#!/usr/bin/env python3
"""Fetch the canonical (free-base) molecular formula + weight and the computed
physicochemical descriptors from PubChem for every ``pubchem_cid`` in the bundled
database, and snapshot them into the repo.

Why: the upstream chemistry sources hand us **salt** formulae/weights for most
compounds (DMT·HCl, MDMA·HCl, LSD tartrate, amphetamine sulfate…), while the
displayed doses are free-base-scale and the stored ``pubchem_cid`` / InChIKey
already point at the **free base** (e.g. DMT = CID 6089 = C12H16N2, 188.27).
PubChem's record for that CID is therefore the correct free-base formula/weight.
Fetching by CID is safe where a naive "strip the halide" heuristic is not —
ketamine's Cl and 2C-B's Br are structural, and PubChem keeps them.

PubChem also computes a consistent set of physicochemical descriptors — XLogP3
(logP), topological polar surface area, and H-bond donor/acceptor counts — by a
single method across every CID. We snapshot those too: where a CID is
InChIKey-verified the build prefers them over NPS-DataHub's mixed-provenance
values (one computational method beats scraped per-compound estimates). These
are predicted/computed, not measured — surfaced as forensic in the app.

The build (``pipeline/build/sqlite.py``) consumes this snapshot to overwrite the
salt formula/weight with the free base (``apply_pubchem_freebase``) and to set
logP/TPSA/HBA/HBD (``apply_pubchem_computed``). Committing the raw PubChem
response means a re-fetch surfaces any change as a reviewable git diff.

Usage:
    python3 pipeline/fetch/brushers/fetch_pubchem_properties.py

Writes:
    data/sources/pubchem-properties.json       — {cid: {formula, molecular_weight,
                                                  xlogp, tpsa, hbd, hba, complexity}}
    data/sources/pubchem-properties.meta.json   — fetch provenance
"""

from __future__ import annotations

import json
import sqlite3
import sys
import time
import urllib.parse
from contextlib import closing
from datetime import UTC, datetime
from pathlib import Path

import httpx

REPO = Path(__file__).resolve().parents[3]
DB = REPO / "Piru/Data/piru-substances.sqlite"
OUT = REPO / "data/sources/pubchem-properties.json"
META = REPO / "data/sources/pubchem-properties.meta.json"
OUT_IK = REPO / "data/sources/pubchem-properties-by-inchikey.json"

sys.path.insert(0, str(REPO / "pipeline"))
from http_client import create_client, get_json  # noqa: E402

BASE = "https://pubchem.ncbi.nlm.nih.gov/rest/pug/compound/cid"
BASE_IK = "https://pubchem.ncbi.nlm.nih.gov/rest/pug/compound/inchikey"
PROPS = "MolecularFormula,MolecularWeight,XLogP,TPSA,HBondDonorCount,HBondAcceptorCount,Complexity,IUPACName"
TIMEOUT = 30.0
RETRIES = 4
BATCH = 100  # CIDs per request — keeps the URL well under PubChem's length cap
SPACING = 0.25  # polite gap between requests (PubChem allows <=5 req/s)


def merged(path: Path, fresh: dict) -> dict:
    """The earlier snapshot with ``fresh`` laid over it, sorted by key.

    Each run only sees what the DB it reads still lacks, and that DB was built
    from the earlier snapshot, so writing ``fresh`` alone would drop every entry
    the earlier run supplied. Keys are structures or CIDs, so an entry no
    substance uses any more stays inert."""
    earlier = json.loads(path.read_text()) if path.exists() else {}
    earlier.update(fresh)
    return {k: earlier[k] for k in sorted(earlier)}


def cids_from_db() -> list[int]:
    with closing(sqlite3.connect(f"file:{DB}?mode=ro", uri=True)) as con:
        rows = con.execute(
            "SELECT DISTINCT pubchem_cid FROM substances WHERE pubchem_cid IS NOT NULL ORDER BY pubchem_cid"
        ).fetchall()
    return [int(r[0]) for r in rows]


def _num(v, places: int) -> float | None:
    try:
        return round(float(v), places) if v is not None else None
    except TypeError, ValueError:
        return None


def _int(v) -> int | None:
    try:
        return int(v) if v is not None else None
    except TypeError, ValueError:
        return None


def _row_props(row: dict) -> dict:
    return {
        "formula": row.get("MolecularFormula"),
        "molecular_weight": _num(row.get("MolecularWeight"), 2),
        "xlogp": _num(row.get("XLogP"), 2),
        "tpsa": _num(row.get("TPSA"), 2),
        "hbd": _int(row.get("HBondDonorCount")),
        "hba": _int(row.get("HBondAcceptorCount")),
        "complexity": _num(row.get("Complexity"), 1),
        # English systematic name — supersedes FreeOD's Chinese 系统名称 (the
        # iupac_name column otherwise leaks CJK into a Latin-only field).
        "iupac": row.get("IUPACName"),
    }


def fetch_batch(cids: list[int], *, client: httpx.Client | None = None) -> dict[int, dict]:
    joined = ",".join(str(c) for c in cids)
    url = f"{BASE}/{joined}/property/{PROPS}/JSON"
    payload = get_json(
        url,
        client=client,
        headers={"Accept": "application/json"},
        timeout=TIMEOUT,
        retries=RETRIES,
    )
    out: dict[int, dict] = {}
    for row in payload.get("PropertyTable", {}).get("Properties", []):
        cid = row.get("CID")
        if cid is None:
            continue
        out[int(cid)] = _row_props(row)
    return out


def inchikeys_without_cid() -> list[str]:
    with closing(sqlite3.connect(f"file:{DB}?mode=ro", uri=True)) as con:
        rows = con.execute(
            "SELECT DISTINCT inchikey FROM substances "
            "WHERE inchikey IS NOT NULL AND pubchem_cid IS NULL ORDER BY inchikey"
        ).fetchall()
    return [r[0] for r in rows]


def fetch_by_inchikey(ik: str, *, client: httpx.Client | None = None) -> dict | None:
    """Resolve computed descriptors for one InChIKey. Returns None when PubChem
    has no record for it (404). The InChIKey is the structure itself, so the
    record is unambiguously the right molecule — also captures the CID it maps to
    for provenance (the build does not currently backfill it)."""
    url = f"{BASE_IK}/{urllib.parse.quote(ik, safe='')}/property/{PROPS}/JSON"
    try:
        payload = get_json(
            url,
            client=client,
            headers={"Accept": "application/json"},
            timeout=TIMEOUT,
            retries=RETRIES,
        )
    except httpx.HTTPStatusError as exc:  # pragma: no cover - network
        if exc.response.status_code == 404:
            return None
        raise
    rows = payload.get("PropertyTable", {}).get("Properties", [])
    if not rows:
        return None
    out = _row_props(rows[0])
    cid = rows[0].get("CID")
    out["cid"] = int(cid) if cid is not None else None
    return out


def main() -> int:
    fetched_at = datetime.now(UTC).isoformat(timespec="seconds")
    cids = cids_from_db()
    if not cids:
        raise SystemExit("no pubchem_cid values in the database")

    props: dict[int, dict] = {}
    with create_client(timeout=TIMEOUT, headers={"Accept": "application/json"}) as client:
        for i in range(0, len(cids), BATCH):
            chunk = cids[i : i + BATCH]
            props.update(fetch_batch(chunk, client=client))
            if i + BATCH < len(cids):
                time.sleep(SPACING)

        # Sort by CID for a stable, reviewable diff; keys as strings (JSON object keys).
        ordered = merged(OUT, {str(cid): props[cid] for cid in sorted(props)})
        ordered = {k: ordered[k] for k in sorted(ordered, key=int)}
        OUT.write_text(json.dumps(ordered, indent=2, ensure_ascii=False) + "\n")
        META.write_text(
            json.dumps(
                {
                    "source": "PubChem PUG REST — formula/weight + computed physicochemical descriptors by CID",
                    "url_pattern": f"{BASE}/{{cids}}/property/{PROPS}/JSON",
                    "fetched_at": fetched_at,
                    "cid_count": len(ordered),
                    "note": (
                        "Free-base formula/weight (the stored CID is the free base) overrides salt-form "
                        "values at build time. XLogP/TPSA/HBA/HBD are PubChem-computed descriptors; the "
                        "build prefers them over NPS-DataHub where the CID is InChIKey-verified."
                    ),
                },
                indent=2,
                ensure_ascii=False,
            )
            + "\n"
        )

        missing = sorted(set(cids) - set(props))
        print(f"wrote {len(ordered)} CIDs → {OUT.relative_to(REPO)}")
        if missing:
            print(f"  no PubChem property for {len(missing)} CID(s): {missing[:20]}")

        # CID-less but structurally-known substances (codeine, many NPS analogues):
        # resolve computed descriptors directly by InChIKey — the structure gate
        # itself — so they aren't left blank. Keyed by InChIKey; applied separately.
        iks = inchikeys_without_cid()
        ik_props: dict[str, dict] = {}
        for i, ik in enumerate(iks):
            rec = fetch_by_inchikey(ik, client=client)
            if rec is not None:
                ik_props[ik] = rec
            if i + 1 < len(iks):
                time.sleep(SPACING)
        ordered_ik = merged(OUT_IK, ik_props)
        OUT_IK.write_text(json.dumps(ordered_ik, indent=2, ensure_ascii=False) + "\n")
        print(
            f"wrote {len(ordered_ik)} InChIKeys → {OUT_IK.relative_to(REPO)} "
            f"({len(iks) - len(ik_props)} of {len(iks)} CID-less had no PubChem record)"
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
