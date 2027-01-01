#!/usr/bin/env python3
"""Refresh the PsychonautWiki half of data/sources/freeodwiki-en.json.

FreeOD's substance prose is Chinese, and most of it was itself translated *from*
PsychonautWiki. So rather than machine-translating Chinese back into English (a
lossy round-trip), the English layer has two parts:

  This script: for every FreeOD page that has a PsychonautWiki page, pull the real
  PW lead prose via the MediaWiki extracts API (exintro+explaintext, redirects on)
  and store it as that page's English description, attributed to PsychonautWiki.

  Machine translations: the pages PW does not cover are translated from FreeOD's
  Chinese in PsychonautWiki's register, with effect names mapped to canonical PW
  Subjective Effect Index names. Each records the hash of the Chinese it was made
  from, and `freeodwiki_extract.py` lists any whose Chinese has since changed.

`freeodwiki_extract.py` merges the store onto each record, and ingest_freeodwiki()
in sqlite.py honours the source + flag so PW prose is attributed to
`psychonautwiki` and the translations to `freeodwiki`.

Usage:
    python3 pipeline/fetch/brushers/freeodwiki_translate.py
"""

from __future__ import annotations

import json
import re
import sqlite3
import sys
import time
from pathlib import Path

import httpx

REPO = Path(__file__).resolve().parents[3]
_PIPELINE_DIR = str(REPO / "pipeline")
if _PIPELINE_DIR not in sys.path:
    sys.path.insert(0, _PIPELINE_DIR)

import http_client  # noqa: E402
import local_paths  # noqa: E402

API = "https://psychonautwiki.org/w/api.php"
# Include CJK Unified Ideographs Extension A (\u3400-\u4dbf, e.g. 䓬 in
# benzodiazepines) as well as the main CJK block and Compatibility Ideographs.
CJK = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]")

_ABBREV_WORDS = frozenset(
    {
        "al",
        "approx",
        "ca",
        "cf",
        "dr",
        "etc",
        "fig",
        "jr",
        "mr",
        "mrs",
        "ms",
        "no",
        "prof",
        "sp",
        "spp",
        "sr",
        "ssp",
        "st",
        "subsp",
        "var",
        "vol",
        "vs",
    }
)
_INITIAL_RE = re.compile(r"(?:^|[\s(\[\"'])([A-Za-z])$")
_MULTI_DOT_ABBREV_RE = re.compile(r"(?:^|[\s(\[\"'])(?:[A-Za-z]\.){1,3}[A-Za-z]$")
_WORD_BEFORE_DOT_RE = re.compile(r"([A-Za-z]+)$")


def load_canonical_by_slug(db_path: Path) -> dict[str, str]:
    """Read freeodwiki_slug -> canonical_name from a built SQLite DB without
    creating or writing to the file when absent."""
    if not db_path.exists():
        return {}
    canon_by_slug: dict[str, str] = {}
    uri = f"{db_path.resolve().as_uri()}?mode=ro"
    conn: sqlite3.Connection | None = None
    try:
        conn = sqlite3.connect(uri, uri=True)
        for slug, name in conn.execute(
            "SELECT freeodwiki_slug, canonical_name FROM substances "
            "WHERE freeodwiki_slug IS NOT NULL"
        ):
            canon_by_slug[slug] = name
    except sqlite3.Error:
        return {}
    finally:
        if conn is not None:
            conn.close()
    return canon_by_slug


def candidates(rec: dict, canon_by_slug: dict[str, str] | None = None) -> list[str]:
    """English name candidates for a PW title lookup, best first."""
    out: list[str] = []
    # Resolved canonical name first — it's the same English title PW indexes under.
    canon = (canon_by_slug or {}).get(rec.get("page_slug", ""))
    if canon and not CJK.search(canon):
        out.append(canon)
    t = (rec.get("title") or "").strip()
    if t and not CJK.search(t) and t not in out:
        out.append(t)
    for n in rec.get("names") or []:
        n = (n or "").strip()
        # drop parenthetical, keep latin-only, length>=2
        n = re.sub(r"[（(].*?[)）]", "", n).strip()
        if n and not CJK.search(n) and len(n) >= 2 and n not in out:
            out.append(n)
    return out[:4]


def _first_sentence(extract: str) -> str:
    """Return the first sentence of a lead paragraph without splitting on
    abbreviations (St., Dr., e.g., i.e., var., spp., P. cubensis, et al.)."""
    para = extract.split("\n", 1)[0]
    for m in re.finditer(r"\.(?=\s|$)", para):
        before = para[: m.start()]
        if _INITIAL_RE.search(before) or _MULTI_DOT_ABBREV_RE.search(before):
            continue
        word_m = _WORD_BEFORE_DOT_RE.search(before)
        if word_m and word_m.group(1).lower() in _ABBREV_WORDS:
            continue
        return para[: m.end()]
    return para


def names_itself(query: str, resolved: str, extract: str) -> bool:
    """False when a redirect landed on another compound's article or a
    disambiguation page: PsychonautWiki sends Dimenhydrinate to Diphenhydramine
    and Tobacco to Nicotine, and MDMC lands on a disambiguation stub. A redirect
    is kept only when the lead's first sentence names what was asked for."""
    first = _first_sentence(extract).casefold()
    if "may refer to:" in first:
        return False
    if query.casefold() == resolved.casefold():
        return True
    return query.casefold() in first


def fetch_titles(titles: list[str], client: httpx.Client) -> dict[str, str | None]:
    """Return {query_title: extract} for a batch of <=20 titles."""
    params = {
        "action": "query",
        "prop": "extracts",
        "exintro": "1",
        "explaintext": "1",
        "redirects": "1",
        "format": "json",
        "titles": "|".join(titles),
    }
    d = http_client.get_json(API, client=client, params=params, retries=4)
    q = d.get("query", {})
    # Map requested title -> resolved title via normalized + redirects.
    alias: dict[str, str] = {}
    for n in q.get("normalized", []):
        alias[n["from"]] = n["to"]
    for r in q.get("redirects", []):
        alias[r["from"]] = r["to"]

    def resolve(t: str) -> str:
        seen: set[str] = set()
        while t in alias and t not in seen:
            seen.add(t)
            t = alias[t]
        return t

    title_extract: dict[str, str] = {}
    for p in q.get("pages", {}).values():
        if "missing" in p:
            continue
        ex = (p.get("extract") or "").strip()
        if ex:
            title_extract[p["title"]] = ex
    # Map each requested title to an extract through the alias chain.
    res: dict[str, str | None] = {}
    for t in titles:
        resolved = resolve(t)
        ex = title_extract.get(resolved)
        res[t] = ex if ex and names_itself(t, resolved, ex) else None
    return res


def main() -> int:
    source_path = REPO / "data/sources/freeodwiki.json"
    store_path = REPO / "data/sources/freeodwiki-en.json"
    db_path = REPO / "Piru/Data/piru-substances.sqlite"
    if not db_path.exists():
        db_path = local_paths.main_checkout_root() / "Piru/Data/piru-substances.sqlite"

    recs = json.loads(source_path.read_text(encoding="utf-8"))
    canon_by_slug = load_canonical_by_slug(db_path)

    # Build a query plan: map each candidate title -> list of page_slugs wanting it.
    # Query in batches; redirects=1 resolves aliases (Molly -> MDMA).
    slug_cands = {r["page_slug"]: candidates(r, canon_by_slug) for r in recs}
    # Round 1 uses the first candidate for each record; later rounds retry the next.
    leads: dict[str, dict[str, str]] = {}  # page_slug -> {title, extract, query}

    remaining = list(slug_cands.keys())
    with http_client.create_client(timeout=30.0) as client:
        for round_i in range(4):
            want: dict[str, list[str]] = {}  # title -> [slugs]
            for s in remaining:
                if s in leads:
                    continue
                cands = slug_cands[s]
                if round_i < len(cands):
                    want.setdefault(cands[round_i], []).append(s)
            if not want:
                break
            titles = list(want.keys())
            print(f"round {round_i}: querying {len(titles)} titles", file=sys.stderr)
            for i in range(0, len(titles), 20):
                batch = titles[i : i + 20]
                res = fetch_titles(batch, client=client)
                for t, ex in res.items():
                    if ex:
                        for s in want[t]:
                            if s not in leads:
                                leads[s] = {"title": t, "extract": ex, "query": t}
                time.sleep(0.5)

    store = json.loads(store_path.read_text(encoding="utf-8"))
    entries = store.setdefault("records", {})
    for slug, lead in leads.items():
        entry = entries.setdefault(slug, {})
        entry["description"] = {
            "text": lead["extract"],
            "source": "psychonautwiki",
            "pw_title": lead["title"],
        }
    store["records"] = dict(sorted(entries.items()))
    store_path.write_text(json.dumps(store, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    missing = [r["page_slug"] for r in recs if r["page_slug"] not in leads]
    print(f"\nPW leads matched: {len(leads)} / {len(recs)}")
    print(f"no PW page (need a machine translation): {len(missing)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
