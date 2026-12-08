#!/usr/bin/env python3
"""Check that a citation's human-readable LABEL describes the paper it points at.

One of three citation gates:

1. Fabricated identifiers (DOIs that resolve to nothing): `verify_citations.py`.
2. Topical misattribution (a real DOI cited for the wrong molecule):
   `citation_topicality.py`.
3. A mislabeled identifier (this one): a real, resolvable, on-topic-looking
   identifier whose human label names a different document.

The other two gates pass a mislabeled identifier: it resolves, and the
topicality checker compares the paper against a substance name, never against
the label a curator wrote beside it. So this compares the year in a label like
`"Wiehle 2013 BJU Int"` against the year of the record the identifier resolves
to. A label is a curator's claim about what they read; when it disagrees with
the record, one of the two is wrong.

It cannot catch a label whose year is right and whose surname is wrong (an
"Abelian 2024" label on PMID 38301014, a 2024 archaeology news piece). That
needs the author list, and `data/sources/citation-verify-cache.json` stores
only `{journal, subjects, title, year}`; carrying authors in the cache and
gating on surname is the fix for that class.

It fires only on a year, because a year is unambiguous and cheap to compare. A
one-year gap is tolerated: online-first and issue dates routinely differ.

Usage:
    python3 pipeline/audit/citation_labels.py
    python3 pipeline/audit/citation_labels.py --gate
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CURATED_DIR = REPO / "data/curated/substances"
VERIFY_CACHE = REPO / "data/sources/citation-verify-cache.json"
DB = REPO / "Piru/Data/piru-substances.sqlite"

#: A DOI or PMID appearing anywhere in a free-text source string.
_DOI = re.compile(r"10\.\d{4,}/[^\s,;\"')\]]+", re.I)
_PMID = re.compile(r"(?:pmid[:\s]*|pubmed\.ncbi\.nlm\.nih\.gov/)(\d{6,9})", re.I)
#: "Wiehle 2013", "Abelian 2024", "Brandt et al. 2012": a capitalized surname
#: followed (optionally via "et al.") by a 4-digit year.
_LABEL = re.compile(r"\b([A-Z][a-zA-ZÀ-ɏ]{2,})\s+(?:et\s+al\.?,?\s*)?((?:1[89]|20)\d{2})\b")


def _strings(obj):
    if isinstance(obj, dict):
        for value in obj.values():
            yield from _strings(value)
    elif isinstance(obj, list):
        for value in obj:
            yield from _strings(value)
    elif isinstance(obj, str):
        yield obj


def _identifier(text: str) -> str | None:
    doi = _DOI.search(text)
    if doi:
        return f"doi:{doi.group(0).rstrip('.').lower()}"
    pmid = _PMID.search(text)
    if pmid:
        return f"pmid:{pmid.group(1)}"
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gate", action="store_true", help="exit 1 on a year mismatch")
    args = parser.parse_args()

    cache = {k.lower(): v for k, v in json.loads(VERIFY_CACHE.read_text()).items() if v}

    checked = 0
    mismatches: list[tuple[str, str, str, int, int]] = []
    unresolved: list[tuple[str, str]] = []
    for path in sorted(CURATED_DIR.glob("*.json")):
        try:
            payload = json.loads(path.read_text())
        except (ValueError, OSError):
            continue
        for text in _strings(payload):
            ident = _identifier(text)
            label = _LABEL.search(text)
            if not ident or not label:
                continue
            record = cache.get(ident)
            if not record or not record.get("year"):
                unresolved.append((path.name, text.strip()[:110]))
                continue
            checked += 1
            claimed = int(label.group(2))
            actual = int(record["year"])
            # The cached year is the record's earliest (online-first); an issue
            # can follow it by more than a year (Koehler 2009, online 2007),
            # never precede it. So a label may run up to two years later, one
            # earlier.
            if not -1 <= claimed - actual <= 2:
                mismatches.append((path.name, text.strip()[:110], ident, claimed, actual))

    print("citation-labels:")
    print(f"  {checked} label(s) with a year checked against the resolved record")
    print(f"  {len(unresolved)} label(s) whose identifier has no cached year (skipped)")
    print(f"  {len(mismatches)} year mismatch(es)")
    for name, text, ident, claimed, actual in mismatches:
        print(f"\n  {name}")
        print(f"    label says {claimed}: {text!r}")
        print(f"    {ident} resolves to {actual}: {cache[ident].get('title', '')[:100]!r}")

    if args.gate and mismatches:
        print(
            f"\ncitation-labels: FAILED — {len(mismatches)} citation label(s) name a different "
            f"year than the identifier beside them resolves to. Either the label or the "
            f"identifier is wrong; check which before shipping.",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
