"""Validate and ingest bundled Nervewing reports and anecdotal n=1 estimates.

Nervewing (https://nervewing.blogspot.com/) granted explicit written permission
on 2026-12-24 to scrape, summarize, and bundle all posts with attribution and
source links.

Design invariants:
- Full article bodies live once in `nervewing_articles` (verbatim prose — never
  rewritten by americanize/voice passes) and are referenced by substance rows in
  `nervewing_substance_reports`.
- Single-author anecdotal dose/duration estimates live in
  `nervewing_substance_estimates` ONLY. They NEVER enter `dose_ranges`,
  `durations`, `half_lives`, or PK/calculator inputs.
- Synthesized English overviews for rare compounds lacking a non-MT English
  overview are written into `descriptions` under source `nervewing`, passing
  through `clean_wiki_prose`, `americanize`, and `enforce_voice_rule`.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

NERVEWING_SCHEMA = "nervewing/1"
OVERVIEW_ACTIONS = frozenset(
    {"keep_existing_overview", "fill_missing_overview", "replace_mt_overview"}
)


def validate_snapshot(payload: Any) -> dict[str, Any]:
    """Validate the committed `data/sources/nervewing.json` contract."""
    if not isinstance(payload, dict):
        raise ValueError("nervewing snapshot must be a JSON object")
    if payload.get("schema_version") != NERVEWING_SCHEMA:
        raise ValueError(f"unsupported nervewing schema_version: {payload.get('schema_version')!r}")
    articles = payload.get("articles")
    substances = payload.get("substances")
    if not isinstance(articles, list) or not articles:
        raise ValueError("nervewing snapshot must carry a non-empty articles array")
    if not isinstance(substances, list) or not substances:
        raise ValueError("nervewing snapshot must carry a non-empty substances array")

    slugs: set[str] = set()
    for art in articles:
        if not isinstance(art, dict):
            raise ValueError("nervewing article entry must be an object")
        slug = (art.get("slug") or "").strip()
        url = (art.get("url") or "").strip()
        title = (art.get("title") or "").strip()
        body = (art.get("body_markdown") or "").strip()
        if not slug or slug in slugs:
            raise ValueError(f"invalid or duplicate nervewing article slug: {slug!r}")
        if not url.startswith("https://nervewing.blogspot.com/"):
            raise ValueError(f"unexpected nervewing article URL: {url!r}")
        if not title or not body:
            raise ValueError(f"nervewing article missing title or body: {slug!r}")
        slugs.add(slug)

    for sub in substances:
        if not isinstance(sub, dict):
            raise ValueError("nervewing substance entry must be an object")
        name = (sub.get("canonical_name") or "").strip()
        if not name:
            raise ValueError("nervewing substance entry missing canonical_name")
        action = sub.get("overview_action")
        if action not in OVERVIEW_ACTIONS:
            raise ValueError(f"invalid overview_action {action!r} for {name!r}")
        for rep in sub.get("reports") or []:
            rep_slug = (rep.get("article_slug") or "").strip()
            if rep_slug not in slugs:
                raise ValueError(
                    f"nervewing report for {name!r} references unknown article_slug {rep_slug!r}"
                )

    return payload


def ingest_nervewing(
    build: Any,
    path: Path,
    *,
    normalise_fn: Any,
) -> dict[str, int]:
    """Ingest `data/sources/nervewing.json` after substance dedup and UID assignment."""
    if not path.exists():
        return {"articles": 0, "substances": 0, "reports": 0, "estimates": 0, "descriptions": 0}

    payload = validate_snapshot(json.loads(path.read_text(encoding="utf-8")))
    src_id = build.source_ids["nervewing"]
    cur = build.cur

    # 1. Insert deduplicated articles verbatim
    article_ids: dict[str, int] = {}
    article_urls: dict[str, str] = {}
    for art in payload["articles"]:
        cur.execute(
            """
            INSERT INTO nervewing_articles (
                source_id, slug, url, title, published_date, post_kind,
                word_count, body_sha256, body_markdown
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                src_id,
                art["slug"],
                art["url"],
                art["title"],
                art.get("published") or "",
                art.get("post_kind") or "report",
                int(art.get("word_count") or 0),
                art.get("body_sha256") or "",
                art["body_markdown"],
            ),
        )
        article_ids[art["slug"]] = cur.lastrowid
        article_urls[art["slug"]] = art["url"]

    # Build lookup indexes across final post-merge substances (UID, canonical name, alias)
    uid_to_sid: dict[str, int] = {}
    name_to_sid: dict[str, int] = {}
    for sid, cname, uid in cur.execute(
        "SELECT id, canonical_name, substance_uid FROM substances"
    ).fetchall():
        name_to_sid[normalise_fn(cname)] = sid
        if uid:
            uid_to_sid[uid] = sid
    alias_to_sid: dict[str, int] = {}
    for sid, alias in cur.execute("SELECT substance_id, alias FROM aliases").fetchall():
        norm = normalise_fn(alias)
        alias_to_sid.setdefault(norm, sid)

    matched_substances = 0
    unmatched = 0
    reports_inserted = 0
    estimates_inserted = 0
    descriptions_inserted = 0

    for sub in payload["substances"]:
        uid = sub.get("substance_uid")
        cname = sub["canonical_name"]
        sid = (
            (uid_to_sid.get(uid) if uid else None)
            or name_to_sid.get(normalise_fn(cname))
            or alias_to_sid.get(normalise_fn(cname))
        )
        if sid is None:
            unmatched += 1
            continue
        matched_substances += 1

        lead_slug = sub.get("lead_article_slug")
        lead_art_id = article_ids.get(lead_slug) if lead_slug else None
        lead_url = article_urls.get(lead_slug) if lead_slug else None

        # 2. Insert substance-report links
        for pos, rep in enumerate(sub.get("reports") or []):
            art_id = article_ids[rep["article_slug"]]
            cur.execute(
                """
                INSERT OR IGNORE INTO nervewing_substance_reports (
                    substance_id, article_id, source_id, display_order, report_index,
                    is_series_excerpt, one_liner, card_summary, dose_tags_json,
                    has_high_tolerance, is_combination_confounded, chemistry_notes, caveats_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    sid,
                    art_id,
                    src_id,
                    pos,
                    int(rep.get("index") or 0),
                    1 if rep.get("is_series_excerpt") else 0,
                    rep.get("one_liner") or "",
                    rep.get("card_summary") or "",
                    json.dumps(rep.get("dose_tags") or [], ensure_ascii=False),
                    1 if rep.get("has_high_tolerance") else 0,
                    1 if rep.get("is_combination_confounded") else 0,
                    rep.get("chemistry_notes"),
                    json.dumps(rep.get("caveats") or [], ensure_ascii=False),
                ),
            )
            reports_inserted += cur.rowcount

        # 3. Insert isolated n=1 anecdotal dose/duration fallback estimates (never dose_ranges!)
        fallback_dose = sub.get("fallback_dose")
        fallback_duration = sub.get("fallback_duration")
        if fallback_dose is not None or fallback_duration is not None or lead_art_id is not None:
            cur.execute(
                """
                INSERT OR REPLACE INTO nervewing_substance_estimates (
                    substance_id, source_id, overview_action, lead_article_id,
                    rolled_up_one_liner, fallback_dose_json, fallback_duration_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    sid,
                    src_id,
                    sub["overview_action"],
                    lead_art_id,
                    sub.get("rolled_up_one_liner"),
                    json.dumps(fallback_dose, ensure_ascii=False)
                    if fallback_dose is not None
                    else None,
                    json.dumps(fallback_duration, ensure_ascii=False)
                    if fallback_duration is not None
                    else None,
                ),
            )
            estimates_inserted += 1

        # 4. Write overview summary into `descriptions` for rare compounds lacking non-MT English
        if sub["overview_action"] in ("fill_missing_overview", "replace_mt_overview"):
            summary = (sub.get("rolled_up_summary") or "").strip()
            if summary:
                before = build.stats.get("descriptions", 0)
                build.add_description(
                    sid,
                    "nervewing",
                    summary,
                    language="en",
                    machine_translated=False,
                    citation=lead_url,
                )
                if build.stats.get("descriptions", 0) > before:
                    descriptions_inserted += 1

    return {
        "articles": len(article_ids),
        "substances": matched_substances,
        "unmatched": unmatched,
        "reports": reports_inserted,
        "estimates": estimates_inserted,
        "descriptions": descriptions_inserted,
    }
