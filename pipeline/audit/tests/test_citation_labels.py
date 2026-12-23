"""Tests for pipeline/audit/citation_labels.py (year + author surname checks).
No network or database is touched.

Run from the repo root:
    python3 pipeline/audit/tests/test_citation_labels.py
"""

import importlib.util
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location(
    "cl", Path(__file__).resolve().parent.parent / "citation_labels.py"
)
_mod = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_mod)

check_text = _mod.check_text
extract_label = _mod.extract_label
surname_matches = _mod.surname_matches


class TestAuthorSurnameMatching(unittest.TestCase):
    def test_exact_and_diacritic_folded_surnames_match(self):
        self.assertTrue(surname_matches("Wiehle", ["Wiehle", "Fontenot"]))
        self.assertTrue(surname_matches("Muller", ["Müller", "Schmidt"]))
        self.assertTrue(surname_matches("Mueller", ["Müller", "Schmidt"]))
        self.assertTrue(surname_matches("Brink", ["van den Brink", "Katz"]))

    def test_wrong_surname_is_rejected(self):
        self.assertFalse(surname_matches("Abelian", ["Wade", "Gibbons"]))


class TestCheckText(unittest.TestCase):
    def test_abelian_2024_same_year_wrong_author_is_caught(self):
        # The exact failure mode documented in citation_labels.py: a real 2024
        # PMID that passes year checking but belongs to a completely different author.
        cache = {
            "pmid:38301014": {
                "title": "Ancient stone tools found in archaeology dig",
                "year": "2024",
                "authors": ["Wade", "Gibbons"],
            }
        }
        status, ident, _ = check_text("Abelian 2024 SAR paper (PMID 38301014)", cache)
        self.assertEqual(status, "author_mismatch")
        self.assertEqual(ident, "pmid:38301014")

    def test_matching_author_and_year_passes(self):
        cache = {
            "doi:10.1002/dta.1234": {
                "title": "Pharmacology of test compound",
                "year": 2012,
                "authors": ["Brandt", "Kavanagh"],
            }
        }
        status, _, _ = check_text("Brandt et al. 2012 (doi:10.1002/dta.1234)", cache)
        self.assertEqual(status, "ok")

    def test_year_mismatch_still_fails(self):
        cache = {
            "pmid:12345678": {
                "title": "Some study",
                "year": 2019,
                "authors": ["Wiehle"],
            }
        }
        status, _, _ = check_text("Wiehle 2013 BJU Int (pmid:12345678)", cache)
        self.assertEqual(status, "year_mismatch")

    def test_non_author_agency_or_month_words_do_not_false_positive(self):
        self.assertIsNone(extract_label("FDA 2024 label update (pmid:12345678)"))
        self.assertIsNone(extract_label("March 2024 clinical review (pmid:12345678)"))
        self.assertEqual(extract_label("FDA 2024; Kang et al. 2017"), ("Kang", 2017))


if __name__ == "__main__":
    unittest.main(verbosity=2)
