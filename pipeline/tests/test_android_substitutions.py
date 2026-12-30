"""Tests for android/substitutions.txt: that every rule compiles, and that the semantic
rules rewrite what they claim to and leave the rest of the tree alone. A rule is a regex
run over every staged Swift file, so a pattern that is too greedy is a silent miscompile.

Run from the repo root:
    python3 pipeline/tests/test_android_substitutions.py
"""

import sys
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "android/tools"))

import stage  # noqa: E402


def substitute(source: str) -> str:
    """The staged form of `source`: every rule, in file order, as staging applies them."""
    for pattern, replacement in stage.substitution_rules():
        source = pattern.sub(replacement, source)
    return source


class TestRuleFile(unittest.TestCase):
    def test_every_rule_compiles(self):
        self.assertGreater(len(stage.substitution_rules()), 0)

    def test_a_rule_without_a_tab_deletes_what_it_matches(self):
        """A line with no tab replaces its match with nothing, which is how an import of a
        module the Android build has no stand-in for is dropped."""
        self.assertEqual(substitute("import CoreLocation\n"), "\n")


class TestPresentationDetents(unittest.TestCase):
    """SkipUI draws a sheet at its smallest detent and cannot drag it taller, so a sheet
    that offers half height opens at full height on Android instead."""

    def test_medium_and_large_becomes_large(self):
        self.assertEqual(
            substitute("            .presentationDetents([.medium, .large])\n"),
            "            .presentationDetents([.large])\n",
        )

    def test_a_size_decided_smallest_detent_is_left_alone(self):
        for detents in (
            ".presentationDetents([.height(fittedHeight), .large])",
            ".presentationDetents([.medium])",
            ".presentationDetents([.large])",
        ):
            self.assertEqual(substitute(detents), detents)

    def test_a_selection_binding_keeps_its_own_rule(self):
        self.assertEqual(
            substitute(".presentationDetents([.medium, .large], selection: $detent)"),
            ".androidPresentationDetents([.medium, .large], selection: $detent)",
        )


class TestNamespace(unittest.TestCase):
    """SkipFuseUI's Namespace cannot be created, so a declaration becomes a stable id."""

    def test_declaration_becomes_an_id(self):
        # An earlier rule takes `private` off an attributed declaration, so the staged form
        # of a private namespace is internal.
        self.assertEqual(
            substitute("    @Namespace private var glass\n"),
            "    let glass = AndroidNamespaceID()\n",
        )

    def test_a_namespace_argument_is_left_alone(self):
        source = "        .matchedGeometryEffect(id: row.id, in: glass)\n"
        self.assertEqual(substitute(source), source)


if __name__ == "__main__":
    unittest.main()
