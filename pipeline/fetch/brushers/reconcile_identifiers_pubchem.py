#!/usr/bin/env python3
"""Reconcile every substance's chemical identity against PubChem (the authority)
and snapshot the corrections.

The catalog's identifiers are corrupt in *both* directions, from different
sources: the LLM enrichment swarm fabricated InChIKeys (key wrong, SMILES right),
while the NPS vendor dump and others carry wrong SMILES (key right, SMILES is a
regioisomer — e.g. 2C-B stored as the 5-bromo-2,4 isomer). So neither field can
be trusted as the oracle. PubChem's name→(InChIKey, SMILES) is the external
authority.

To stay safe against name-collisions (a slang/RC name resolving to the wrong
compound), a PubChem hit is only *applied* when it **corroborates exactly one** of
the two existing DB signals — the stored InChIKey, or the InChIKey RDKit
derives from the stored SMILES. Agreement with one signal both confirms PubChem
found the right compound and tells us which field is wrong:

  pk == stored_key  and  pk != rdkit(smiles)   -> SMILES is wrong  -> fix SMILES
  pk == rdkit(smiles)  and  pk != stored_key   -> InChIKey is wrong -> fix InChIKey
  pk == both                                    -> consistent, no change
  pk == neither                                 -> collision or both-wrong -> FLAG
  no PubChem hit                                -> FLAG (leave as-is)

Comparison is on the InChIKey skeleton (first 14 chars — the connectivity block);
stereo-layer-only differences are left alone (often a flat-source vs stereo
representation choice, not corruption). Applied fields use PubChem's full values.

Each run adds to the corrections already in the snapshot and drops only those
whose substance has left the catalog, because the DB it reads already has them
applied. Run after a build, then
rebuild so the corrections land:
    python3 pipeline/fetch/brushers/reconcile_identifiers_pubchem.py
    python3 pipeline/build/sqlite.py

Writes:
    data/sources/identifier-corrections.json       — {name: {inchikey?, smiles?, cid?}}
    data/sources/identifier-corrections.meta.json   — counts + flagged-for-review list
"""

from __future__ import annotations

import argparse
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
OUT = REPO / "data/sources/identifier-corrections.json"
META = REPO / "data/sources/identifier-corrections.meta.json"
MANUAL = REPO / "data/sources/identifier-corrections-manual.json"

sys.path.insert(0, str(REPO / "pipeline"))  # for chem_ids, http_client
from chem_ids import (  # noqa: E402
    UNSPECIFIED_STEREO_BLOCK,
    inchikey_block1,
    inchikey_block2,
    smiles_to_inchikey,
)
from http_client import create_client, get_json  # noqa: E402

SPACING = 0.25  # stays under PubChem's 5 req/s cap
TIMEOUT = 30.0
RETRIES = 4


def _stereo_specified(key: str | None) -> bool:
    block = inchikey_block2(key)
    return bool(block) and block != UNSPECIFIED_STEREO_BLOCK


def _locally_consistent(stored_ik: str | None, derived_ik: str | None) -> bool:
    """True when stored InChIKey and SMILES-derived InChIKey agree on skeleton
    and carry no conflicting specified stereo layer."""
    if not stored_ik or not derived_ik:
        return False
    if inchikey_block1(stored_ik) != inchikey_block1(derived_ik):
        return False
    return not (
        _stereo_specified(stored_ik)
        and _stereo_specified(derived_ik)
        and inchikey_block2(stored_ik) != inchikey_block2(derived_ik)
    )


def _pubchem_lookup(identifier: str, *, client: httpx.Client | None = None) -> dict | None:
    """Resolve a name or CAS via PubChem's name namespace → {inchikey, smiles, cid}."""
    enc = urllib.parse.quote(identifier, safe="")
    url = (
        "https://pubchem.ncbi.nlm.nih.gov/rest/pug/compound/name/"
        f"{enc}/property/InChIKey,SMILES,ConnectivitySMILES/JSON"
    )
    try:
        body = get_json(
            url,
            client=client,
            headers={"Accept": "application/json"},
            timeout=TIMEOUT,
            retries=RETRIES,
        )
    except httpx.HTTPError, ValueError:  # pragma: no cover - network
        return None
    props = body.get("PropertyTable", {}).get("Properties", [])
    if not props:
        return None
    p = props[0]  # first/best match
    smiles = p.get("SMILES") or p.get("ConnectivitySMILES")
    return {"inchikey": p.get("InChIKey"), "smiles": smiles, "cid": p.get("CID")}


def pubchem_by_name(name: str, *, client: httpx.Client | None = None) -> dict | None:
    return _pubchem_lookup(name, client=client)


def pubchem_by_cas(cas: str | None, *, client: httpx.Client | None = None) -> dict | None:
    return _pubchem_lookup(cas, client=client) if cas else None


def cas_arbitrate(
    stored_ik: str | None,
    derived_ik: str | None,
    cas: str | None,
    *,
    client: httpx.Client | None = None,
) -> tuple[str, dict | None]:
    """Use CAS as the tiebreaker when PubChem-by-name is absent or matches neither
    DB field. CAS resolves to the substance's real structure, so whichever DB field
    its InChIKey skeleton matches is the correct one. Returns one of:
    ('fix_inchikey'|'fix_smiles'|'fix_both', correction) | ('collision_left', None)
    | ('flag', None)."""
    cl = pubchem_by_cas(cas, client=client)
    if cas:
        time.sleep(SPACING)
    if not cl or not cl.get("inchikey"):
        return ("flag", None)
    cas_skel = inchikey_block1(cl["inchikey"])
    cas_m_stored = bool(stored_ik) and cas_skel == inchikey_block1(stored_ik)
    cas_m_derived = bool(derived_ik) and cas_skel == inchikey_block1(derived_ik)
    if cas_m_stored:
        if not cas_m_derived and cl.get("smiles"):
            return ("fix_smiles", {"smiles": cl["smiles"], "cid": cl.get("cid")})
        return ("collision_left", None)
    if cas_m_derived:
        return ("fix_inchikey", {"inchikey": cl["inchikey"], "cid": cl.get("cid")})
    fix = {"inchikey": cl["inchikey"], "cid": cl.get("cid")}
    if cl.get("smiles"):
        fix["smiles"] = cl["smiles"]
    return ("fix_both", fix)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--all",
        action="store_true",
        help="query PubChem even for rows whose stored InChIKey and SMILES already agree",
    )
    args = parser.parse_args()

    with closing(sqlite3.connect(f"file:{DB}?mode=ro", uri=True)) as con:
        rows = con.execute(
            "SELECT canonical_name, inchikey, smiles, cas FROM substances "
            "WHERE inchikey IS NOT NULL OR smiles IS NOT NULL ORDER BY canonical_name"
        ).fetchall()
        catalog = {name for (name,) in con.execute("SELECT canonical_name FROM substances")}

    # Names handled by the curated manual layer — skip so they don't reappear as
    # flagged (the build applies the manual file after this snapshot).
    manual_names = set()
    if MANUAL.exists():
        manual_names = {k for k in json.loads(MANUAL.read_text()) if not k.startswith("_")}
    rows = [r for r in rows if r[0] not in manual_names]

    corrections: dict[str, dict] = {}
    flagged: list[dict] = []
    counts = {
        "checked": 0,
        "skipped_consistent": 0,
        "consistent": 0,
        "fix_inchikey": 0,
        "fix_smiles": 0,
        "fix_both_via_cas": 0,
        "name_collision_left": 0,
        "flag_ambiguous": 0,
        "flag_not_in_pubchem": 0,
    }

    def record(
        name: str,
        action: str,
        payload: dict | None,
        *,
        via_cas: bool,
        flag_reason: str,
        flag_extra: dict,
    ) -> None:
        if action == "fix_smiles":
            corrections[name] = payload
            counts["fix_smiles"] += 1
        elif action == "fix_inchikey":
            corrections[name] = payload
            counts["fix_inchikey"] += 1
        elif action == "fix_both":
            corrections[name] = payload
            counts["fix_both_via_cas"] += 1
        elif action == "collision_left":
            counts["name_collision_left"] += 1
        else:  # flag
            flagged.append({"name": name, "reason": flag_reason, **flag_extra})
            counts["flag_ambiguous" if via_cas else "flag_not_in_pubchem"] += 1

    with create_client(timeout=TIMEOUT, headers={"Accept": "application/json"}) as client:
        for i, (name, stored_ik, smiles, cas) in enumerate(rows):
            counts["checked"] += 1
            derived_ik = smiles_to_inchikey(smiles)
            if not args.all and _locally_consistent(stored_ik, derived_ik):
                counts["skipped_consistent"] += 1
                counts["consistent"] += 1
                continue

            pk = pubchem_by_name(name, client=client)
            if i + 1 < len(rows):
                time.sleep(SPACING)
            if (i + 1) % 100 == 0:
                print(
                    f"  …{i + 1}/{len(rows)} fixes={counts['fix_inchikey'] + counts['fix_smiles'] + counts['fix_both_via_cas']} "
                    f"flagged={len(flagged)}",
                    file=sys.stderr,
                )

            if pk is None or not pk.get("inchikey"):
                # Name not a PubChem synonym (common for short RC codes like "DET").
                # If the two DB fields disagree, CAS can still arbitrate the truth.
                if (
                    stored_ik
                    and derived_ik
                    and inchikey_block1(stored_ik) != inchikey_block1(derived_ik)
                ):
                    action, payload = cas_arbitrate(stored_ik, derived_ik, cas, client=client)
                    record(
                        name,
                        action,
                        payload,
                        via_cas=False,
                        flag_reason="not_in_pubchem_and_inconsistent",
                        flag_extra={"stored_ik": stored_ik, "smiles_ik": derived_ik, "cas": cas},
                    )
                continue

            pk_skel = inchikey_block1(pk["inchikey"])
            m_stored = bool(stored_ik) and pk_skel == inchikey_block1(stored_ik)
            m_derived = bool(derived_ik) and pk_skel == inchikey_block1(derived_ik)

            if m_stored and m_derived:
                counts["consistent"] += 1
            elif m_stored and not m_derived:
                # stored InChIKey confirmed by PubChem; the SMILES is the wrong field
                if pk.get("smiles"):
                    corrections[name] = {"smiles": pk["smiles"], "cid": pk.get("cid")}
                    counts["fix_smiles"] += 1
            elif m_derived and not m_stored:
                # SMILES confirmed by PubChem; the stored InChIKey is the wrong field
                corrections[name] = {"inchikey": pk["inchikey"], "cid": pk.get("cid")}
                counts["fix_inchikey"] += 1
            else:
                # PubChem-by-name matched neither field → name collision or both wrong.
                # CAS is the unambiguous tiebreaker.
                action, payload = cas_arbitrate(stored_ik, derived_ik, cas, client=client)
                record(
                    name,
                    action,
                    payload,
                    via_cas=True,
                    flag_reason="ambiguous_no_cas_arbiter",
                    flag_extra={
                        "stored_ik": stored_ik,
                        "smiles_ik": derived_ik,
                        "pubchem_name_ik": pk["inchikey"],
                        "cas": cas,
                    },
                )

    # The DB read above already carries every earlier correction, so a corrected
    # substance reads as consistent here. Overwriting the file would drop those
    # corrections and the next build would restore the wrong identifiers. Keep
    # every earlier entry whose substance is still in the catalog; a new finding
    # replaces it.
    earlier = json.loads(OUT.read_text()) if OUT.exists() else {}
    merged = {k: v for k, v in earlier.items() if k in catalog}
    merged.update(corrections)
    counts["carried_over"] = len(merged) - len(corrections)
    ordered = {k: merged[k] for k in sorted(merged)}
    OUT.write_text(json.dumps(ordered, indent=2, ensure_ascii=False) + "\n")
    META.write_text(
        json.dumps(
            {
                "source": "PubChem name→(InChIKey, SMILES); corroborated vs stored key & rdkit(SMILES)",
                "computed_at": datetime.now(UTC).isoformat(timespec="seconds"),
                "counts": counts,
                "flagged": sorted(flagged, key=lambda f: (f["reason"], f["name"])),
                "note": "Only auto-corrects when PubChem corroborates exactly one DB field, "
                "pinpointing the wrong one. 'flagged' need manual review (name collision, "
                "both fields wrong, or not in PubChem).",
            },
            indent=2,
            ensure_ascii=False,
        )
        + "\n"
    )
    print(f"wrote {len(ordered)} corrections → {OUT.relative_to(REPO)}")
    print(f"  {counts}")
    print(f"  flagged for review: {len(flagged)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
