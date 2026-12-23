#!/usr/bin/env python3
"""Verify mechanistic DDI citations against cached FDA DailyMed SPL primary text.

For every row in ``enzyme_transporter_roles``, ``pd_risk_profiles``,
``pd_interaction_rules``, and ``pair_interaction_overrides`` that cites a
DailyMed SPL (`setid=`), checks offline against
``data/sources/dailymed-spl-cache.json`` that:

  1. The SPL exists in the committed cache with non-empty clinical text.
  2. For per-substance rows (``enzyme_transporter_roles``, ``pd_risk_profiles``),
     the cited FDA label actually names the substance (or a synonym stem).
  3. For ``enzyme_transporter_roles``, the cited FDA label mentions the enzyme
     or transporter pathway (e.g. ``CYP3A4``/``CYP3A``, ``P-gp``/``P-glycoprotein``).

Usage:
    python3 pipeline/audit/verify_ddi_labels.py
    python3 pipeline/audit/verify_ddi_labels.py --gate
"""

from __future__ import annotations

import argparse
import re
import sqlite3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from audit.citation_sourcing import DailyMedCache, dailymed_setid  # noqa: E402

REPO = Path(__file__).resolve().parents[2]
DEFAULT_DB = REPO / "Piru/Data/piru-substances.sqlite"

#: Map canonical pathway names to patterns that appear in FDA SPL §7 / §12.3 prose.
PATHWAY_PATTERNS: dict[str, re.Pattern[str]] = {
    "CYP1A2": re.compile(r"\b(?:cyp\s*1a2|1a2)\b", re.I),
    "CYP2B6": re.compile(r"\b(?:cyp\s*2b6|2b6)\b", re.I),
    "CYP2C8": re.compile(r"\b(?:cyp\s*2c8|2c8)\b", re.I),
    "CYP2C9": re.compile(r"\b(?:cyp\s*2c9|2c9)\b", re.I),
    "CYP2C19": re.compile(r"\b(?:cyp\s*2c19|2c19)\b", re.I),
    "CYP2D6": re.compile(r"\b(?:cyp\s*2d6|2d6)\b", re.I),
    "CYP3A4": re.compile(r"\b(?:cyp\s*3a4?|cytochrome\s+p450\s+3a|3a4|3a5)\b", re.I),
    "P-gp": re.compile(r"\b(?:p-?gp|p-?glycoprotein|mdr1|abcb1)\b", re.I),
    "BCRP": re.compile(r"\b(?:bcrp|abcg2|breast\s+cancer\s+resistance)\b", re.I),
    "OATP1B1": re.compile(r"\b(?:oatp\s*1b1|oatp1b|slco1b1)\b", re.I),
    "OATP1B3": re.compile(r"\b(?:oatp\s*1b3|oatp1b|slco1b3)\b", re.I),
    "OAT1": re.compile(r"\b(?:oat\s*1|oat1/3|organic\s+anion\s+transporter)\b", re.I),
    "OAT3": re.compile(r"\b(?:oat\s*3|oat1/3|organic\s+anion\s+transporter)\b", re.I),
    "OCT2": re.compile(r"\b(?:oct\s*2|organic\s+cation\s+transporter)\b", re.I),
    "MATE1": re.compile(r"\b(?:mate\s*1|mate1|multidrug\s+and\s+toxin)\b", re.I),
    "UGT1A1": re.compile(r"\b(?:ugt\s*1a1|ugt|glucuronid)\b", re.I),
    "UGT2B7": re.compile(r"\b(?:ugt\s*2b7|ugt|glucuronid)\b", re.I),
    "MAO-A": re.compile(r"\b(?:mao-?a|monoamine\s+oxidase|maoi)\b", re.I),
    "MAO-B": re.compile(r"\b(?:mao-?b|monoamine\s+oxidase|maoi)\b", re.I),
}

#: US/INN spelling pairs where FDA labels print the USAN spelling.
_DRUG_STEM_ALIASES: dict[str, tuple[str, ...]] = {
    "pethidine": ("meperidine", "demerol"),
    "salbutamol": ("albuterol",),
    "paracetamol": ("acetaminophen",),
    "epinephrine": ("epinephrine", "adrenaline"),
    "nitroglycerin": ("nitroglycerin", "glyceryl trinitrate"),
    "lithium": ("lithium",),
    "aspirin": ("aspirin", "acetylsalicylic"),
    "calcium": ("calcium",),
    "potassium chloride": ("potassium",),
    "iron bisglycinate": ("iron", "ferrous"),
}


def drug_mentioned(substance_name: str, aliases: set[str], text: str) -> bool:
    low = text.lower()
    candidates = {substance_name.lower()} | {a.lower() for a in aliases if len(a) >= 4}
    for extra in _DRUG_STEM_ALIASES.get(substance_name.lower(), ()):
        candidates.add(extra)
    # Also try first word stem for multi-word salts like "Potassium Chloride"
    first_word = substance_name.lower().split()[0]
    if len(first_word) >= 5:
        candidates.add(first_word)
    return any(cand in low for cand in candidates)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=DEFAULT_DB)
    parser.add_argument(
        "--gate",
        action="store_true",
        help="exit 1 if any DailyMed-cited DDI row has an uncached/empty SPL or wrong-drug SPL",
    )
    args = parser.parse_args()

    conn = sqlite3.connect(f"file:{args.db}?mode=ro", uri=True)
    dm = DailyMedCache(offline=True)

    aliases_by_sid: dict[int, set[str]] = {}
    for sid, alias in conn.execute("SELECT substance_id, alias FROM aliases"):
        aliases_by_sid.setdefault(sid, set()).add(alias)

    missing_spl: list[str] = []
    wrong_drug: list[str] = []
    pathway_hit = 0
    pathway_checked = 0
    checked_rows = 0

    # 1. enzyme_transporter_roles
    for sid, name, pathway, role, url in conn.execute(
        """
        SELECT e.substance_id, s.canonical_name, e.pathway, e.role, c.url
        FROM enzyme_transporter_roles e
        JOIN substances s ON s.id = e.substance_id
        JOIN citations c ON c.id = e.citation_id
        WHERE c.url LIKE '%dailymed.nlm.nih.gov%setid=%'
        """
    ):
        setid = dailymed_setid(url)
        if not setid:
            continue
        checked_rows += 1
        text = dm.text(setid)
        if not text:
            missing_spl.append(f"etr {name} ({pathway} {role}) -> {setid}")
            continue
        if not drug_mentioned(name, aliases_by_sid.get(sid, set()), text):
            wrong_drug.append(f"etr {name} ({pathway} {role}) -> {setid}")
        pat = PATHWAY_PATTERNS.get(pathway)
        if pat:
            pathway_checked += 1
            if pat.search(text):
                pathway_hit += 1

    # 2. pd_risk_profiles
    for sid, name, trait, url in conn.execute(
        """
        SELECT p.substance_id, s.canonical_name, p.trait, c.url
        FROM pd_risk_profiles p
        JOIN substances s ON s.id = p.substance_id
        JOIN citations c ON c.id = p.citation_id
        WHERE c.url LIKE '%dailymed.nlm.nih.gov%setid=%'
        """
    ):
        setid = dailymed_setid(url)
        if not setid:
            continue
        checked_rows += 1
        text = dm.text(setid)
        if not text:
            missing_spl.append(f"pdr {name} ({trait}) -> {setid}")
            continue
        if not drug_mentioned(name, aliases_by_sid.get(sid, set()), text):
            wrong_drug.append(f"pdr {name} ({trait}) -> {setid}")

    # 3. pd_interaction_rules & pair_interaction_overrides (verify SPL cached & non-empty)
    for rkey, url in conn.execute(
        """
        SELECT r.rule_key, c.url
        FROM pd_interaction_rules r
        JOIN citations c ON c.id = r.citation_id
        WHERE c.url LIKE '%dailymed.nlm.nih.gov%setid=%'
        """
    ):
        setid = dailymed_setid(url)
        if not setid:
            continue
        checked_rows += 1
        if not dm.text(setid):
            missing_spl.append(f"pd_rule {rkey} -> {setid}")

    for name_a, name_b, url in conn.execute(
        """
        SELECT sa.canonical_name, sb.canonical_name, c.url
        FROM pair_interaction_overrides o
        JOIN substances sa ON sa.id = o.substance_id_a
        JOIN substances sb ON sb.id = o.substance_id_b
        JOIN citations c ON c.id = o.citation_id
        WHERE c.url LIKE '%dailymed.nlm.nih.gov%setid=%'
        """
    ):
        setid = dailymed_setid(url)
        if not setid:
            continue
        checked_rows += 1
        text = dm.text(setid)
        if not text:
            missing_spl.append(f"override {name_a}+{name_b} -> {setid}")
        elif not (drug_mentioned(name_a, set(), text) or drug_mentioned(name_b, set(), text)):
            wrong_drug.append(f"override {name_a}+{name_b} -> {setid}")

    conn.close()

    pct = (100.0 * pathway_hit / pathway_checked) if pathway_checked else 100.0
    print(f"verify-ddi-labels: {checked_rows} DailyMed-cited DDI row(s) checked offline")
    print(f"  uncached/empty SPL: {len(missing_spl)}")
    print(f"  wrong-drug SPL:     {len(wrong_drug)}")
    print(
        f"  ETR pathway text corroborated in FDA SPL: {pathway_hit}/{pathway_checked} ({pct:.1f}%)"
    )

    if missing_spl:
        print("\nUncached/empty SPLs:")
        for line in missing_spl[:25]:
            print(f"  {line}")
    if wrong_drug:
        print("\nWrong-drug SPLs:")
        for line in wrong_drug[:25]:
            print(f"  {line}")

    if args.gate and (missing_spl or wrong_drug):
        print(
            f"\nverify-ddi-labels: FAILED — {len(missing_spl)} uncached SPL(s), "
            f"{len(wrong_drug)} wrong-drug SPL(s).",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
