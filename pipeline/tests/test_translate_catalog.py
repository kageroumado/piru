"""Tests for the forgotten-string check in translate_catalog.py: its reading of Swift
string literals, and that no string the tables translate and the code shows is
missing from its catalog. Xcode is not needed.

Run from the repo root:
    python3 pipeline/tests/test_translate_catalog.py
"""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

_spec = importlib.util.spec_from_file_location("translate_catalog", REPO / "translate_catalog.py")
tc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tc)

ARGUMENT = tc.key_shape("%@")


def literals(source: str) -> dict[str, bool]:
    """Each literal's text mapped to whether it is marked as localizing."""
    return {text: localizing for text, _, localizing in tc.swift_string_literals(source)}


class TestKeyShape(unittest.TestCase):
    def test_interpolations_match_format_specifiers(self):
        [(text, _, _)] = tc.swift_string_literals(r'Text("\(taken) of \(due) doses")')
        self.assertEqual(text, tc.key_shape("%lld of %lld doses"))

    def test_positional_and_intent_arguments(self):
        self.assertEqual(tc.key_shape("%1$@ after %2$lld h"), f"{ARGUMENT} after {ARGUMENT} h")
        self.assertEqual(
            tc.key_shape("Log ${amount} of ${substance}"), f"Log {ARGUMENT} of {ARGUMENT}"
        )

    def test_escaped_percent_is_a_percent_sign(self):
        [(text, _, _)] = tc.swift_string_literals(r'let label = "\(percent)% full"')
        self.assertEqual(text, tc.key_shape("%lld%% full"))


class TestSwiftStringLiterals(unittest.TestCase):
    def test_comments_hold_no_literals(self):
        source = '// "in a line comment"\n/* "in a block comment" */\nlet name = "kept"\n'
        self.assertEqual(list(literals(source)), ["kept"])

    def test_escapes_are_resolved(self):
        source = r'let text = "a \"quoted\" word\n\u{2014}"'
        self.assertEqual(list(literals(source)), ['a "quoted" word\n\u2014'])

    def test_a_literal_inside_an_interpolation_is_listed(self):
        source = r'let text = "\(String(localized: "Shifts from last dose")) · \(count)"'
        found = literals(source)
        self.assertTrue(found["Shifts from last dose"])
        self.assertIn(f"{ARGUMENT} · {ARGUMENT}", found)

    def test_multiline_literal_loses_its_indentation(self):
        source = 'let text = """\n    First line\n    Second line\n    """\n'
        self.assertEqual(list(literals(source)), ["First line\nSecond line"])

    def test_an_unclosed_quote_ends_at_its_line(self):
        source = 'let pattern = /a"b/\nText("After")\n'
        self.assertEqual(literals(source), {"After": True})

    def test_localizing_calls(self):
        source = "\n".join(
            [
                'Text("Journal")',
                'Text(verbatim: "Verbatim")',
                'Label("Library", systemImage: "books.vertical")',
                'let plain = "Plain"',
                'let title = String(localized: "Localized")',
                '.accessibilityLabel(isOn ? "Decrease" : "Increase")',
                '@Parameter(title: "Medication")',
            ]
        )
        self.assertEqual(
            literals(source),
            {
                "Journal": True,
                "Verbatim": False,
                "Library": True,
                "books.vertical": False,
                "Plain": False,
                "Localized": True,
                "Decrease": True,
                "Increase": True,
                "Medication": True,
            },
        )

    def test_a_localized_type_marks_its_scope_and_its_line(self):
        source = "\n".join(
            [
                "var title: LocalizedStringResource {",
                "    switch raw {",
                '    case "Analgesic": "Pain & Fever"',
                '    default: "Other Medicines"',
                "    }",
                "}",
                "static let labels: (LocalizedStringResource, LocalizedStringResource) =",
                '    ("unmarked", "unmarked too")',
                'static let mode: LocalizedStringResource = "By Volume"',
                "func mood() -> String {",
                '    return "Calm"',
                "}",
            ]
        )
        self.assertEqual(
            literals(source),
            {
                "Analgesic": False,
                "Pain & Fever": True,
                "Other Medicines": True,
                "unmarked": False,
                "unmarked too": False,
                "By Volume": True,
                "Calm": False,
            },
        )

    def test_a_declaration_inside_a_localized_scope_has_its_own_type(self):
        source = "\n".join(
            [
                "var title: LocalizedStringResource {",
                '    func symbol() -> String { "pills.fill" }',
                '    return "Shown"',
                "}",
            ]
        )
        self.assertEqual(literals(source), {"pills.fill": False, "Shown": True})


class TestCatalogSources(unittest.TestCase):
    def test_each_target_catalog_has_its_swift(self):
        sources = tc.catalog_sources(REPO)
        self.assertEqual(set(sources), set(tc.INSERT_LISTS))
        self.assertEqual(set(sources[tc.APP_CATALOG]), {REPO / "Piru", REPO / "Shared"})
        watch = sources["PiruWatch Watch App/Localizable.xcstrings"]
        self.assertIn(REPO / "PiruWatch Watch App", watch)
        self.assertNotIn(REPO / "Shared", watch)
        self.assertTrue(all(path.exists() for paths in sources.values() for path in paths))


class TestForgottenKeys(unittest.TestCase):
    KEY = "Zebra crossing ahead"

    def tree(self, root: Path, app_keys: list[str], widget_keys: list[str], swift: dict[str, str]):
        project = """{
          "files": [
            { "kind": "folder", "path": "Piru", "target-membership": [ "Piru", ], },
            { "kind": "folder", "path": "Shared", "target-membership": [ "Piru", "PiruWidget", ], },
            { "kind": "folder", "path": "PiruWidget", "target-membership": [ "PiruWidget", ], },
          ],
        }"""
        (root / "Piru.xcodeproj").mkdir()
        (root / "Piru.xcodeproj/project.xcproj").write_text(project, encoding="utf-8")
        for folder, keys in (("Piru", app_keys), ("PiruWidget", widget_keys), ("Shared", None)):
            (root / folder).mkdir()
            if keys is not None:
                catalog = {"sourceLanguage": "en", "strings": {key: {} for key in keys}}
                (root / folder / "Localizable.xcstrings").write_text(json.dumps(catalog))
        for name, source in swift.items():
            (root / name).write_text(source, encoding="utf-8")

    def forgotten(self, app_keys, widget_keys, swift):
        tc.T[self.KEY] = ("前方斑马线", "前方斑馬線")
        self.addCleanup(tc.T.pop, self.KEY, None)
        with tempfile.TemporaryDirectory() as folder:
            self.tree(Path(folder), app_keys, widget_keys, swift)
            return tc.forgotten_keys(Path(folder))

    def test_a_translated_literal_missing_from_the_app_catalog(self):
        found = self.forgotten([], [], {"Piru/Row.swift": f'\nRow(title: "{self.KEY}")\n'})
        self.assertEqual(found, [("Piru/Localizable.xcstrings", self.KEY, "Piru/Row.swift:2")])

    def test_a_key_the_catalog_holds_is_not_forgotten(self):
        found = self.forgotten([self.KEY], [], {"Piru/Row.swift": f'Row(title: "{self.KEY}")\n'})
        self.assertEqual(found, [])

    def test_a_key_held_under_another_argument_type_is_not_forgotten(self):
        tc.T["%lld zebras ahead"] = ("前方 %lld 匹斑马", "前方 %lld 匹斑馬")
        self.addCleanup(tc.T.pop, "%lld zebras ahead")
        swift = {"Piru/Row.swift": r'Text("\(count) zebras ahead")'}
        self.assertEqual(self.forgotten(["%@ zebras ahead"], [], swift), [])

    def test_shared_swift_counts_for_a_small_catalog_only_where_it_localizes(self):
        plain = {"Shared/Engine.swift": f'func mood() -> String {{ "{self.KEY}" }}\n'}
        self.assertEqual(self.forgotten([self.KEY], [], plain), [])
        localized = {"Shared/Engine.swift": f'let mood = String(localized: "{self.KEY}")\n'}
        self.assertEqual(
            self.forgotten([self.KEY], [], localized),
            [("PiruWidget/Localizable.xcstrings", self.KEY, "Shared/Engine.swift:1")],
        )

    def test_the_repo_has_no_forgotten_string(self):
        forgotten = tc.forgotten_keys(REPO)
        self.assertEqual(
            forgotten,
            [],
            "translated strings the code shows are missing from a catalog; "
            "run `python3 translate_catalog.py --check`",
        )


if __name__ == "__main__":
    unittest.main()
