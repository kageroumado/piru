"""Tests for Nervewing data ingestion, schema validation, and calculator isolation.

python3 pipeline/build/tests/test_nervewing.py
"""

from __future__ import annotations

import json
import sqlite3
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import nervewing  # noqa: E402

REPO = HERE.parents[2]
SNAPSHOT = REPO / "data/sources/nervewing.json"
DB = REPO / "Piru/Data/piru-substances.sqlite"


class TestNervewingSnapshot(unittest.TestCase):
    def test_committed_snapshot_validates(self) -> None:
        self.assertTrue(SNAPSHOT.exists(), "data/sources/nervewing.json must exist")
        payload = json.loads(SNAPSHOT.read_text(encoding="utf-8"))
        validated = nervewing.validate_snapshot(payload)
        self.assertGreaterEqual(len(validated["articles"]), 200)
        self.assertGreaterEqual(len(validated["substances"]), 200)

    def test_rejects_unknown_article_reference(self) -> None:
        bad = {
            "schema_version": nervewing.NERVEWING_SCHEMA,
            "articles": [
                {
                    "slug": "a1",
                    "url": "https://nervewing.blogspot.com/2026/01/test.html",
                    "title": "Test",
                    "body_markdown": "Body",
                }
            ],
            "substances": [
                {
                    "canonical_name": "2-FXiPr",
                    "overview_action": "fill_missing_overview",
                    "reports": [{"article_slug": "missing-slug"}],
                }
            ],
        }
        with self.assertRaises(ValueError):
            nervewing.validate_snapshot(bad)


@unittest.skipUnless(DB.exists(), f"{DB} not built — run pipeline/build.sh fast")
class TestNervewingBuiltDatabase(unittest.TestCase):
    def setUp(self) -> None:
        self.conn = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)

    def tearDown(self) -> None:
        self.conn.close()

    def test_source_registered_and_tables_populated(self) -> None:
        row = self.conn.execute(
            "SELECT display_name, description FROM sources WHERE slug = 'nervewing'"
        ).fetchone()
        self.assertIsNotNone(row)
        self.assertEqual(row[0], "Nervewing")
        self.assertGreaterEqual(len(row[1]), 30)

        articles = self.conn.execute("SELECT COUNT(*) FROM nervewing_articles").fetchone()[0]
        reports = self.conn.execute("SELECT COUNT(*) FROM nervewing_substance_reports").fetchone()[
            0
        ]
        estimates = self.conn.execute(
            "SELECT COUNT(*) FROM nervewing_substance_estimates"
        ).fetchone()[0]
        self.assertGreaterEqual(articles, 200)
        self.assertGreaterEqual(reports, 500)
        self.assertGreaterEqual(estimates, 200)

    def test_anecdotal_estimates_never_enter_dose_ranges_or_durations(self) -> None:
        src_id = self.conn.execute("SELECT id FROM sources WHERE slug = 'nervewing'").fetchone()[0]
        dose_count = self.conn.execute(
            "SELECT COUNT(*) FROM dose_ranges WHERE source_id = ?", (src_id,)
        ).fetchone()[0]
        dur_count = self.conn.execute(
            "SELECT COUNT(*) FROM durations WHERE source_id = ?", (src_id,)
        ).fetchone()[0]
        self.assertEqual(dose_count, 0)
        self.assertEqual(dur_count, 0)

    def test_2fxipr_receives_overview_reports_and_fallback_estimate(self) -> None:
        sid = self.conn.execute(
            "SELECT id FROM substances WHERE lower(canonical_name) = '2-fxipr'"
        ).fetchone()
        self.assertIsNotNone(sid, "2-FXiPr must exist in bundled DB")
        sid = sid[0]

        rep_count = self.conn.execute(
            "SELECT COUNT(*) FROM nervewing_substance_reports WHERE substance_id = ?", (sid,)
        ).fetchone()[0]
        self.assertGreaterEqual(rep_count, 1)

        est = self.conn.execute(
            "SELECT fallback_dose_json, fallback_duration_json FROM nervewing_substance_estimates WHERE substance_id = ?",
            (sid,),
        ).fetchone()
        self.assertIsNotNone(est)
        self.assertIsNotNone(est[0])
        self.assertIsNotNone(est[1])

        desc = self.conn.execute(
            """
            SELECT d.text FROM descriptions d
            JOIN sources s ON s.id = d.source_id
            WHERE d.substance_id = ? AND s.slug = 'nervewing' AND d.language = 'en'
            """,
            (sid,),
        ).fetchone()
        self.assertIsNotNone(desc)
        self.assertNotIn("harm reduction", desc[0].lower())


if __name__ == "__main__":
    unittest.main(verbosity=2)
