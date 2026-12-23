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
the label a curator wrote beside it. So this compares BOTH the year AND the
author surname in a label like `"Wiehle 2013 BJU Int"` or
`"Brandt et al. 2012"` against the resolved metadata in
`data/sources/citation-verify-cache.json`.

Checks all curated JSON files (`data/curated/*.json`,
`data/curated/substances/*.json`) and enrichment inputs
(`data/enrichment/raw/*.json`).

Usage:
    python3 pipeline/audit/citation_labels.py
    python3 pipeline/audit/citation_labels.py --gate
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import unicodedata
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CURATED_ROOT = REPO / "data/curated"
CURATED_SUBS_DIR = REPO / "data/curated/substances"
ENRICHMENT_RAW_DIR = REPO / "data/enrichment/raw"
VERIFY_CACHE = REPO / "data/sources/citation-verify-cache.json"

#: Curated metadata/allowlist files that hold audit notes or historical
#: adjudication prose rather than active citations.
_SKIP_CURATED_FILES = {
    "citation-topicality-allowlist.json",
    "citation-topicality-backlog.json",
    "citation-topicality-no-subject-backlog.json",
    "drugbank-adjudications.json",
    "removed-substances.json",
    "structural-duplicates.json",
    "inchikey-collisions.json",
    "substance-ids.json",
}

#: A DOI or PMID appearing anywhere in a free-text source string.
_DOI = re.compile(r"10\.\d{4,}/[^\s,;\"')\]]+", re.I)
_PMID = re.compile(r"(?:pmid[:\s]*|pubmed\.ncbi\.nlm\.nih\.gov/)(\d{6,9})", re.I)
#: "Wiehle 2013", "Abelian 2024", "Brandt et al. 2012": a capitalized surname
#: followed (optionally via "et al.") by a 4-digit year (never an ISO date YYYY-MM-DD).
_LABEL = re.compile(
    r"\b([A-Z][a-zA-ZÀ-ɏ'-]{2,})\s+(?:et\s+al\.?,?\s*)?((?:1[89]|20)\d{2})(?!-\d{2})\b"
)

#: Capitalized words that routinely precede a year in citation strings without
#: naming an author (organizations, journals, months, document types, drugs).
NOT_AUTHOR_WORDS = {
    "jan",
    "feb",
    "mar",
    "apr",
    "may",
    "jun",
    "jul",
    "aug",
    "sep",
    "sept",
    "oct",
    "nov",
    "dec",
    "january",
    "february",
    "march",
    "april",
    "june",
    "july",
    "august",
    "september",
    "october",
    "november",
    "december",
    "spring",
    "summer",
    "fall",
    "autumn",
    "winter",
    "fda",
    "ema",
    "who",
    "dea",
    "cdc",
    "nih",
    "nhs",
    "nice",
    "cpic",
    "ich",
    "euda",
    "emcdda",
    "unodc",
    "nida",
    "samhsa",
    "mhra",
    "ansm",
    "pmda",
    "tga",
    "aemps",
    "tfda",
    "anvisa",
    "table",
    "figure",
    "fig",
    "section",
    "chapter",
    "part",
    "appendix",
    "study",
    "trial",
    "trials",
    "review",
    "meta",
    "analysis",
    "update",
    "updated",
    "revised",
    "revision",
    "corrected",
    "fixed",
    "verified",
    "checked",
    "approved",
    "approval",
    "label",
    "labeling",
    "dailymed",
    "statpearls",
    "wikipedia",
    "pubchem",
    "drugbank",
    "chembl",
    "erowid",
    "tripsit",
    "psychonautwiki",
    "pihkal",
    "tihkal",
    "report",
    "reports",
    "guideline",
    "guidelines",
    "guidance",
    "consensus",
    "statement",
    "position",
    "edition",
    "version",
    "supplement",
    "monograph",
    "bulletin",
    "proceedings",
    "conference",
    "congress",
    "symposium",
    "workshop",
    "meeting",
    "panel",
    "committee",
    "working",
    "group",
    "task",
    "force",
    "board",
    "council",
    "commission",
    "society",
    "association",
    "academy",
    "college",
    "institute",
    "national",
    "international",
    "american",
    "european",
    "british",
    "canadian",
    "japanese",
    "french",
    "german",
    "australian",
    "global",
    "world",
    "clinical",
    "pharmacology",
    "pharmacol",
    "toxicology",
    "toxicol",
    "psychiatry",
    "psychiatr",
    "neurology",
    "neurol",
    "cardiology",
    "medicine",
    "medical",
    "journal",
    "lancet",
    "nature",
    "science",
    "cell",
    "bmj",
    "jama",
    "nejm",
    "plos",
    "frontiers",
    "neuropsychopharmacology",
    "psychopharmacology",
    "addiction",
    "anesthesiology",
    "anesthesia",
    "analgesia",
    "pain",
    "brain",
    "sleep",
    "neuroscience",
    "therapeutics",
    "chem",
    "biol",
    "med",
    "sci",
    "res",
    "rev",
    "lett",
    "ann",
    "arch",
    "eur",
    "int",
    "mol",
    "clin",
    "exp",
    "ther",
    "pharm",
    "psych",
    "neuro",
    "nutr",
    "prev",
    "oncol",
    "pharmacokinet",
    "blood",
    "surg",
    "gastroenterol",
    "hepatol",
    "nephrol",
    "endocrinol",
    "immunol",
    "hematol",
    "haematol",
    "pediatr",
    "geriatr",
    "dermatol",
    "ophthalmol",
    "anesthesiol",
    "radiol",
    "pathol",
    "microbiol",
    "genet",
    "biochem",
    "physiol",
    "epidemiol",
    "biomarkers",
    "sports",
    "forensic",
    "anal",
    "chromatogr",
    "spectrom",
    "since",
    "from",
    "until",
    "through",
    "between",
    "during",
    "before",
    "after",
    "around",
    "about",
    "circa",
    "early",
    "late",
    "mid",
    "the",
    "this",
    "that",
    "and",
    "for",
    "with",
    "per",
    "see",
    "ref",
    "data",
    "human",
    "phase",
    "stage",
    "step",
    "tier",
    "grade",
    "class",
    "type",
    "form",
    "dose",
    "dosing",
    "oral",
    "intravenous",
    "patch",
    "tablet",
    "capsule",
    "injection",
    "solution",
    "extended",
    "release",
    "immediate",
    "controlled",
    "prescribing",
    "information",
    "package",
    "insert",
    "smpc",
    "epar",
    "nda",
    "anda",
    "bla",
    "beers",
    "criteria",
    "crediblemeds",
    "flockhart",
    "pharmgkb",
    "iuphar",
    "pdsp",
    "openfda",
    "gsrs",
    "medtap",
    "us",
    "uk",
    "eu",
}


def fold_surname(name: str) -> str:
    """Normalize a surname for diacritic- and punctuation-insensitive comparison."""
    decomposed = unicodedata.normalize("NFKD", name or "")
    stripped = "".join(c for c in decomposed if not unicodedata.combining(c))
    # Common German umlaut ASCII spellings: ü -> ue / u, ö -> oe / o, ä -> ae / a
    return re.sub(r"[^a-z]+", " ", stripped.lower()).strip()


def surname_matches(claimed: str, authors: list[str]) -> bool:
    """True when the claimed surname appears among the resolved record's authors."""
    want = fold_surname(claimed)
    if not want:
        return True
    want_variants = {want}
    for diag, plain in (("ae", "a"), ("oe", "o"), ("ue", "u")):
        if diag in want:
            want_variants.add(want.replace(diag, plain))
    for author in authors:
        folded = fold_surname(author)
        if not folded:
            continue
        tokens = set(folded.split())
        if want_variants & (tokens | {folded}):
            return True
        # Handle hyphenated/compound surnames written without space or vice versa
        compact = folded.replace(" ", "")
        if any(v.replace(" ", "") == compact for v in want_variants):
            return True
    return False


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


def extract_label(text: str) -> tuple[str, int] | None:
    """Return ``(surname, year)`` from the first author-year label in ``text``,
    skipping capitalized non-author tokens (journals, agencies, months)."""
    for match in _LABEL.finditer(text):
        word = match.group(1)
        year = int(match.group(2))
        if word.lower() in NOT_AUTHOR_WORDS:
            continue
        # Skip all-caps acronyms (3+ uppercase letters like "FDA", "SSRI", "CYP")
        if word.isupper() and len(word) >= 2:
            continue
        return word, year
    return None


def iter_input_files() -> list[Path]:
    """Every curated and raw-enrichment JSON file that can carry labeled citations."""
    files: list[Path] = []
    if CURATED_SUBS_DIR.exists():
        files.extend(sorted(CURATED_SUBS_DIR.glob("*.json")))
    if CURATED_ROOT.exists():
        for path in sorted(CURATED_ROOT.glob("*.json")):
            if path.name not in _SKIP_CURATED_FILES:
                files.append(path)
    if ENRICHMENT_RAW_DIR.exists():
        files.extend(sorted(ENRICHMENT_RAW_DIR.glob("*.json")))
    return files


def _iter_identifier_spans(text: str) -> list[tuple[int, int, str]]:
    """Every (start, end, normalized_id) for DOIs and PMIDs inside ``text``."""
    spans: list[tuple[int, int, str]] = []
    for m in _DOI.finditer(text):
        spans.append((m.start(), m.end(), f"doi:{m.group(0).rstrip('.').lower()}"))
    for m in _PMID.finditer(text):
        # Skip PMIDs that overlap an already matched DOI span
        if any(s <= m.start() < e for s, e, _ in spans):
            continue
        spans.append((m.start(), m.end(), f"pmid:{m.group(1)}"))
    spans.sort()
    return spans


def _adjacent_label_for(text: str, start: int, end: int) -> tuple[str | None, int] | None:
    """Find the closest author-year label in the same clause as the identifier at
    ``text[start:end]`` (≤ 90 chars away with no sentence break or semicolon
    separating a different paper's citation).

    This lets multi-paper prose paragraphs like
    ``"Fracasso et al 1991: ... Fukasawa et al 2005 (pmid:16261363)"``
    bind ``pmid:16261363`` to ``Fukasawa 2005`` instead of ``Fracasso 1991``.
    """
    candidates: list[tuple[int, str | None, int]] = []
    for m in _LABEL.finditer(text):
        word = m.group(1)
        year = int(m.group(2))
        if word.endswith("'s") or word.endswith("’s"):
            continue
        is_author = word.lower() not in NOT_AUTHOR_WORDS and not (word.isupper() and len(word) >= 2)
        if m.end() <= start:
            between = text[m.end() : start]
            dist = start - m.end()
        elif m.start() >= end:
            between = text[end : m.start()]
            dist = m.start() - end
        else:
            continue
        if dist > 90:
            continue
        # Stop across sentence or semicolon boundaries separating distinct citations
        if ";" in between:
            continue
        if len(text) > 140 and re.search(r"[.!?]\s+[A-Z]", between):
            continue
        # Do not jump across another identifier sitting in between
        if _DOI.search(between) or _PMID.search(between):
            continue
        candidates.append((dist, word if is_author else None, year))
    if not candidates:
        return None
    # Prefer closest valid author-year label; fall back to closest bare year match
    author_cands = [c for c in candidates if c[1] is not None]
    best = (
        min(author_cands, key=lambda c: c[0])
        if author_cands
        else min(candidates, key=lambda c: c[0])
    )
    return best[1], best[2]


def check_text_all(text: str, cache: dict[str, dict]) -> list[tuple[str, str, str]]:
    """Check every identifier inside ``text`` against its adjacent label.

    Returns a list of ``(status, ident, detail)`` tuples.
    """
    spans = _iter_identifier_spans(text)
    if not spans:
        return []
    out: list[tuple[str, str, str]] = []
    for start, end, ident in spans:
        adj = _adjacent_label_for(text, start, end)
        if not adj:
            continue
        claimed_author, claimed_year = adj
        record = cache.get(ident)
        if not record or not record.get("year"):
            out.append(("unresolved", ident, ""))
            continue
        actual_year = int(record["year"])
        if not -1 <= claimed_year - actual_year <= 2:
            out.append(
                (
                    "year_mismatch",
                    ident,
                    f"label says {claimed_year}, {ident} resolves to {actual_year}",
                )
            )
            continue
        if claimed_author:
            authors = record.get("authors") or []
            if authors and not surname_matches(claimed_author, authors):
                out.append(
                    (
                        "author_mismatch",
                        ident,
                        f"label says {claimed_author!r}, {ident} authors are {authors[:5]}",
                    )
                )
                continue
        out.append(("ok", ident, ""))
    return out


def check_text(text: str, cache: dict[str, dict]) -> tuple[str | None, str | None, str | None]:
    """Single-identifier convenience wrapper around ``check_text_all``."""
    results = check_text_all(text, cache)
    if not results:
        return None, None, None
    return results[0]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--gate", action="store_true", help="exit 1 on a year or author surname mismatch"
    )
    args = parser.parse_args()

    cache = {k.lower(): v for k, v in json.loads(VERIFY_CACHE.read_text()).items() if v}

    checked = 0
    authors_checked = 0
    year_mismatches: list[tuple[str, str, str, str]] = []
    author_mismatches: list[tuple[str, str, str, str]] = []
    unresolved: list[tuple[str, str]] = []

    for path in iter_input_files():
        try:
            payload = json.loads(path.read_text())
        except (ValueError, OSError):
            continue
        rel = str(path.relative_to(REPO))
        for text in _strings(payload):
            for status, ident, detail in check_text_all(text, cache):
                if status == "unresolved":
                    unresolved.append((rel, text.strip()[:110]))
                    continue
                checked += 1
                if cache.get(ident, {}).get("authors"):
                    authors_checked += 1
                if status == "year_mismatch":
                    year_mismatches.append((rel, text.strip()[:120], ident, detail))
                elif status == "author_mismatch":
                    author_mismatches.append((rel, text.strip()[:120], ident, detail))

    print("citation-labels:")
    print(
        f"  {checked} label(s) checked against resolved records ({authors_checked} with author surname verification)"
    )
    print(f"  {len(unresolved)} label(s) whose identifier has no cached year (skipped)")
    print(f"  {len(year_mismatches)} year mismatch(es)")
    print(f"  {len(author_mismatches)} author surname mismatch(es)")

    for rel, text, ident, detail in year_mismatches:
        print(f"\n  [YEAR] {rel}")
        print(f"    {detail}: {text!r}")
        print(f"    title: {cache[ident].get('title', '')[:100]!r}")

    for rel, text, ident, detail in author_mismatches:
        print(f"\n  [AUTHOR] {rel}")
        print(f"    {detail}: {text!r}")
        print(f"    title: {cache[ident].get('title', '')[:100]!r}")

    total_bad = len(year_mismatches) + len(author_mismatches)
    if args.gate and total_bad:
        print(
            f"\ncitation-labels: FAILED — {len(year_mismatches)} year mismatch(es) and "
            f"{len(author_mismatches)} author surname mismatch(es). Either the label or the "
            f"identifier is wrong; verify before shipping.",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
