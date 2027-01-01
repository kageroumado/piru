"""Regression tests for drug.community dose-string parser in pipeline/build/sqlite.py.

Covers the three bug classes fixed in the same file:
  1. Comma thousand-separators ("1,000 mg" → 1000.0, not 1.0)
  2. Space / non-breaking-space thousand-separators ("1 200 µg" → 1200.0)
  3. Inline unit mismatch in a range ("1.0–1.5 mg" with row_unit="µg" → 1000–1500)

Run from the repo root:
    python3 pipeline/build/tests/test_sqlite.py
"""

import importlib.util
import json
import re
import sqlite3
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location(
    "bsd", Path(__file__).resolve().parent.parent / "sqlite.py"
)
_mod = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_mod)
Builder = _mod.Build  # The class is named Build, not Builder
is_chemistry_noise = _mod.is_chemistry_noise
is_chemnoise_alias = _mod.is_chemnoise_alias
normalize_category = _mod.normalize_category
normalise = _mod.normalise
canonical_salt_form = _mod.canonical_salt_form
psid = _mod.psid
smart_title_case = _mod.smart_title_case
chem_caps = _mod.chem_caps
restores_acronym_casing = _mod.restores_acronym_casing
is_identifier_citation = _mod.is_identifier_citation
parse_reference = _mod.parse_reference
build_misconceptions_json = _mod.build_misconceptions_json
dc_slugify = _mod.dc_slugify
parse_formula = _mod.parse_formula
is_clean_desalt = _mod.is_clean_desalt
apply_pubchem_freebase = _mod.apply_pubchem_freebase
apply_pubchem_computed = _mod.apply_pubchem_computed
apply_identifier_corrections = _mod.apply_identifier_corrections
apply_wikipedia_popularity = _mod.apply_wikipedia_popularity
unit_to_mg_factor = _mod.unit_to_mg_factor
_CLASS_DOSE_CEILING_MG = _mod._CLASS_DOSE_CEILING_MG
is_dosage_form_tag = _mod.is_dosage_form_tag
_REPO = Path(__file__).resolve().parents[3]
#: Uncited numbers that shipped when their ratchet was introduced; may only shrink.
UNCITED_NUMBERS_BASELINE = Path(__file__).resolve().parent / "uncited-numbers-baseline.json"


def _load_curated(name: str) -> dict:
    """Load a data/curated/<name>.json override file (empty dict if absent)."""
    p = _REPO / "data/curated" / f"{name}.json"
    return __import__("json").loads(p.read_text()) if p.exists() else {}


class TestDcClean(unittest.TestCase):
    """_dc_clean normalises thousand-separators before further parsing."""

    def test_comma_separator(self):
        self.assertEqual(Builder._dc_clean("1,000 mg"), "1000 mg")

    def test_regular_space_separator(self):
        self.assertEqual(Builder._dc_clean("1 200 µg"), "1200 µg")

    def test_nbsp_separator(self):
        self.assertEqual(Builder._dc_clean("1\xa0500 µg"), "1500 µg")

    def test_plain_value_unchanged(self):
        self.assertEqual(Builder._dc_clean("500 mg"), "500 mg")


class TestParseDcScalar(unittest.TestCase):
    """_parse_dc_scalar extracts a single numeric value with unit conversion."""

    def test_simple(self):
        self.assertAlmostEqual(Builder._parse_dc_scalar("500 mg", "mg"), 500.0)

    def test_comma_thousand_separator(self):
        self.assertAlmostEqual(Builder._parse_dc_scalar("1,000 mg", "mg"), 1000.0)

    def test_comma_thousand_with_plus(self):
        self.assertAlmostEqual(Builder._parse_dc_scalar("2,000+ mg", "mg"), 2000.0)

    def test_regular_space_separator(self):
        self.assertAlmostEqual(Builder._parse_dc_scalar("1 200 µg", "µg"), 1200.0)

    def test_nbsp_separator(self):
        self.assertAlmostEqual(Builder._parse_dc_scalar("1\xa0500 µg", "µg"), 1500.0)

    def test_none_input(self):
        self.assertIsNone(Builder._parse_dc_scalar(None, "mg"))

    def test_em_dash_no_digits(self):
        self.assertIsNone(Builder._parse_dc_scalar("—", "mg"))

    def test_empty_string(self):
        self.assertIsNone(Builder._parse_dc_scalar("", "mg"))


class TestParseDcRange(unittest.TestCase):
    """_parse_dc_range extracts lower/upper bounds with unit conversion."""

    def test_simple_hyphen(self):
        result = Builder._parse_dc_range("5-10 mg", "mg")
        self.assertIsNotNone(result)
        self.assertAlmostEqual(result["lower"], 5.0)
        self.assertAlmostEqual(result["upper"], 10.0)

    def test_en_dash_with_comma_separator(self):
        result = Builder._parse_dc_range("500–1,000 mg", "mg")
        self.assertIsNotNone(result)
        self.assertAlmostEqual(result["lower"], 500.0)
        self.assertAlmostEqual(result["upper"], 1000.0)

    def test_space_separated_bounds_with_nbsp(self):
        result = Builder._parse_dc_range("800 – 1 200 µg", "µg")
        self.assertIsNotNone(result)
        self.assertAlmostEqual(result["lower"], 800.0)
        self.assertAlmostEqual(result["upper"], 1200.0)

    def test_inline_unit_between_bound_and_dash_strips_correctly(self):
        """drug.community writes "5 mg - 15 mg" with the unit repeated
        between the lower bound and the dash. Without stripping the inline
        unit ~100 ranges were silently returned as None."""
        self.assertEqual(Builder._parse_dc_range("5 mg - 15 mg"), {"lower": 5.0, "upper": 15.0})
        self.assertEqual(
            Builder._parse_dc_range("700 mg - 1,400 mg"), {"lower": 700.0, "upper": 1400.0}
        )
        # 0.5–1 g with default row_unit=mg should convert to 500–1000 mg.
        self.assertEqual(Builder._parse_dc_range("0.5 g - 1 g"), {"lower": 500.0, "upper": 1000.0})

    def test_inline_unit_conversion_mg_in_ug_row(self):
        """Inline mg unit in a µg row should be converted: 1.0–1.5 mg = 1000–1500 µg."""
        result = Builder._parse_dc_range("1.0–1.5 mg", "µg")
        self.assertIsNotNone(result)
        self.assertAlmostEqual(result["lower"], 1000.0)
        self.assertAlmostEqual(result["upper"], 1500.0)

    def test_none_input(self):
        self.assertIsNone(Builder._parse_dc_range(None, "mg"))

    def test_no_range_returns_none(self):
        self.assertIsNone(Builder._parse_dc_range("500 mg", "mg"))


class TestDcUnitFactor(unittest.TestCase):
    """_dc_unit_factor returns a scaling factor when inline unit != row unit."""

    def test_same_unit_returns_one(self):
        self.assertAlmostEqual(Builder._dc_unit_factor("5 mg", "mg"), 1.0)

    def test_mg_inline_ug_row_returns_1000(self):
        """Inline mg in a µg row → factor 1000 (multiply by 1000 to get µg)."""
        self.assertAlmostEqual(Builder._dc_unit_factor("1.0 mg", "µg"), 1000.0)

    def test_ug_inline_mg_row_returns_0_001(self):
        """Inline µg in a mg row → factor 0.001."""
        self.assertAlmostEqual(Builder._dc_unit_factor("500 µg", "mg"), 0.001)

    def test_no_unit_inline_returns_one(self):
        """No recognisable unit in the string → assume same as row unit."""
        self.assertAlmostEqual(Builder._dc_unit_factor("500", "mg"), 1.0)


class TestIsChemistryNoise(unittest.TestCase):
    """The Library tab should not surface IUPAC stereo-variants or square-bracket
    chemistry artefacts that arrived via Wikidata's SPARQL net."""

    def test_paren_stereo_prefixes_are_noise(self):
        for n in [
            "(+/-)-noradrenaline",
            "(+)-cathinone",
            "(-)-octopamine",
            "(R)-3-Chloromethcathinone",
            "(S)-3,4-Dimethoxyamphetamine",
            "(E)-N-feruloyltyramine",
            "(E,E)-bastadin 19",
            "(±)-adrenaline",
            "(−)-cathinone",  # U+2212 minus
            "(2E)-3-(4-Hydroxy-3-methoxyphenyl)-N-...",
            "(2R)-1-(3-Chlorophenyl)-2-(methylamino)-1-propanone",
        ]:
            with self.subTest(n=n):
                self.assertTrue(is_chemistry_noise(n), f"should flag: {n!r}")

    def test_real_substances_not_noise(self):
        for n in [
            "Caffeine",
            "LSD",
            "MDMA",
            "Risperidone",
            "Fluoxetine",
            "Delta-8-THC",
            "Magnesium Glycinate",
            "2C-B",
            "5-MeO-DMT",
            "Modafinil",
            "BPC-157",
            "Semaglutide",
        ]:
            with self.subTest(n=n):
                self.assertFalse(is_chemistry_noise(n), f"should NOT flag: {n!r}")

    def test_square_brackets_are_noise(self):
        self.assertTrue(is_chemistry_noise("N-[2-(4-hydroxyphenyl)ethyl]acrylamide"))

    def test_empty_is_noise(self):
        self.assertTrue(is_chemistry_noise(""))
        self.assertTrue(is_chemistry_noise(None))


class TestIsChemnoiseAlias(unittest.TestCase):
    """`is_chemnoise_alias` decides which aliases are systematic/IUPAC/salt-form
    chemistry clutter (purged from the alias subtitle) vs. names people actually
    search by (brands, short codes). Over-filtering would hide real names;
    under-filtering re-clutters the Library rows."""

    def test_salt_and_descriptor_suffixes_are_noise(self):
        for a in [
            "Lisdexamfetamine dimesylate",
            "1-(2,5-dimethoxybenzyl)piperazine freebase",
            "amphetamine hydrochloride",
            "ketamine HCl",
            "Dextroamphetamine prodrug",
            "morphine sulfate",
            "cocaine hydrochloride",
        ]:
            with self.subTest(a=a):
                self.assertTrue(is_chemnoise_alias(a), f"should purge: {a!r}")

    def test_iupac_and_systematic_names_are_noise(self):
        for a in [
            "1-(2,5-dimethoxybenzyl)piperazine",  # parenthetical locant
            "(R)-3-Chloromethcathinone",  # stereo prefix
            "N-[2-(4-hydroxyphenyl)ethyl]acetamide",  # bracketed body
            "L-lysine-d-amphetamine",  # long multi-locant systematic
        ]:
            with self.subTest(a=a):
                self.assertTrue(is_chemnoise_alias(a), f"should purge: {a!r}")

    def test_brands_and_short_codes_are_kept(self):
        for a in [
            "Vyvanse",
            "Elvanse",
            "LDX",
            "Xanax",
            "Adderall",
            "2,3-MDMA",
            "2,5-DMBZP",
            "MDPV",
            "2C-B",
            "5-MeO-DMT",
            "molly",
            "ecstasy",
            "AMT",
            "PMA",
            "freebase cocaine",  # trailing word is the drug, not a salt → keep
            "N-allyl-nor-LSD",  # 3 hyphens but short (≤16) recognizable code → keep
        ]:
            with self.subTest(a=a):
                self.assertFalse(is_chemnoise_alias(a), f"should keep: {a!r}")

    def test_empty_is_not_noise(self):
        # Empty/blank is dropped by upstream guards, not flagged as chemnoise.
        self.assertFalse(is_chemnoise_alias(""))
        self.assertFalse(is_chemnoise_alias(None))


class TestSmartTitleCase(unittest.TestCase):
    """drug.community ships many substance names lowercase; the build pass
    promotes them to title-case while preserving known acronyms."""

    def test_simple_words_capitalised(self):
        self.assertEqual(smart_title_case("indopan"), "Indopan")
        self.assertEqual(smart_title_case("dextroamphetamine"), "Dextroamphetamine")
        self.assertEqual(smart_title_case("bufotenine"), "Bufotenine")

    def test_acronyms_uppercased(self):
        self.assertEqual(smart_title_case("lsd"), "LSD")
        self.assertEqual(smart_title_case("mdma"), "MDMA")
        self.assertEqual(smart_title_case("dxm"), "DXM")
        self.assertEqual(smart_title_case("thc"), "THC")
        self.assertEqual(smart_title_case("cbd"), "CBD")

    def test_already_mixed_case_passes_through(self):
        # Source-provided casing is trusted.
        self.assertEqual(smart_title_case("Caffeine"), "Caffeine")
        self.assertEqual(smart_title_case("5-MeO-DMT"), "5-MeO-DMT")
        self.assertEqual(smart_title_case("BPC-157"), "BPC-157")

    def test_empty(self):
        self.assertEqual(smart_title_case(""), "")
        self.assertEqual(smart_title_case(None), None)


class TestRestoresAcronymCasing(unittest.TestCase):
    """A source's spelling titles a canonical name only when it puts back the
    capitals title-casing took out of a lowercase key."""

    def test_restores_acronyms(self):
        self.assertTrue(restores_acronym_casing("O-pce", "O-PCE", shouts=True))
        self.assertTrue(restores_acronym_casing("1Cp-LSD", "1cP-LSD", shouts=False))
        self.assertTrue(restores_acronym_casing("Bromo-dragonfly", "Bromo-DragonFLY", shouts=False))
        self.assertTrue(restores_acronym_casing("D2pm", "D2PM", shouts=True))

    def test_keeps_deliberate_casing(self):
        self.assertFalse(restores_acronym_casing("mCPP", "MCPP", shouts=False))
        self.assertFalse(restores_acronym_casing("DIPT", "DiPT", shouts=False))
        self.assertFalse(
            restores_acronym_casing("Methoxyacetyl-fentanyl", "Methoxyacetyl-Fentanyl", shouts=True)
        )
        self.assertFalse(restores_acronym_casing("MDMA", "MDMA", shouts=False))

    def test_refuses_shouted_words(self):
        self.assertFalse(restores_acronym_casing("Yopo", "YOPO", shouts=True))
        self.assertFalse(restores_acronym_casing("Yerba-mate", "YERBA-MATE", shouts=True))
        self.assertTrue(restores_acronym_casing("Ab-fubinaca", "AB-FUBINACA", shouts=False))


class TestChemCaps(unittest.TestCase):
    """chem_caps upper-cases acronym segments in chemical-code names but must
    PRESERVE intentionally mixed-case segments (PiHP, MeO) and alkyl morphemes
    (Me, Et) — the 2-Me-PiHP → 2-ME-PIHP regression."""

    def test_title_cased_acronyms_uppercased(self):
        self.assertEqual(chem_caps("2-Fma"), "2-FMA")
        self.assertEqual(chem_caps("4-Ho-Met"), "4-HO-MET")
        self.assertEqual(chem_caps("3-Mmc"), "3-MMC")

    def test_interior_caps_preserved(self):
        self.assertEqual(chem_caps("2-Me-PiHP"), "2-Me-PiHP")
        self.assertEqual(chem_caps("3F-PiHP"), "3F-PiHP")
        self.assertEqual(chem_caps("4-HO-PiPT"), "4-HO-PiPT")
        self.assertEqual(chem_caps("5-MeO-MiPT"), "5-MeO-MiPT")

    def test_alkyl_morphemes_title_cased(self):
        self.assertEqual(chem_caps("2-Me-PCP"), "2-Me-PCP")
        self.assertEqual(chem_caps("N-Et-2C-B"), "N-Et-2C-B")

    def test_camelcase_chemical_segments_restored(self):
        # All-lowercase-origin names: title-cased then camel-restored.
        self.assertEqual(chem_caps("4-Ho-Mipt"), "4-HO-MiPT")
        self.assertEqual(chem_caps("5-Meo-Mipt"), "5-MeO-MiPT")
        self.assertEqual(chem_caps("4-Aco-Dmt"), "4-AcO-DMT")

    def test_hydroxy_stays_upper(self):
        # HO (hydroxy) is an acronym, not camelCase.
        self.assertEqual(chem_caps("4-Ho-Met"), "4-HO-MET")

    def test_no_digit_untouched(self):
        self.assertEqual(chem_caps("MD-PiHP"), "MD-PiHP")
        self.assertEqual(chem_caps("Aminoindane"), "Aminoindane")


class TestUnitToMgFactor(unittest.TestCase):
    """`unit_to_mg_factor` is the mass-conversion lookup the class-dose
    ceiling consults. Unparseable units must return None so the gate
    skips them rather than misclassifying."""

    def test_milligrams_pass_through(self):
        self.assertEqual(unit_to_mg_factor("mg"), 1.0)
        self.assertEqual(unit_to_mg_factor("mgs"), 1.0)
        self.assertEqual(unit_to_mg_factor(None), 1.0)
        self.assertEqual(unit_to_mg_factor(""), 1.0)

    def test_micrograms_variants(self):
        for u in ("µg", "ug", "mcg", "μg", "micrograms"):
            with self.subTest(unit=u):
                self.assertEqual(unit_to_mg_factor(u), 0.001)

    def test_grams_variants(self):
        for u in ("g", "gram", "grams"):
            with self.subTest(unit=u):
                self.assertEqual(unit_to_mg_factor(u), 1000.0)

    def test_patch_per_hour_units(self):
        """`µg/hr` patch numerics ARE microgram quantities — treat as µg."""
        for u in ("µg/hr", "ug/hr", "mcg/hr", "mcg/hour", "mcg/hr (patch)"):
            with self.subTest(unit=u):
                self.assertEqual(unit_to_mg_factor(u), 0.001)

    def test_per_kg_and_per_day_return_none(self):
        """mg/kg and mg/day numerics aren't direct masses — skip the check."""
        self.assertIsNone(unit_to_mg_factor("mg/kg"))
        self.assertIsNone(unit_to_mg_factor("µg/kg"))
        self.assertIsNone(unit_to_mg_factor("mg/day"))
        self.assertIsNone(unit_to_mg_factor("mg/24h"))

    def test_non_mass_units_return_none(self):
        for u in ("seeds", "drops", "IU", "ml", "sprays", "%", "x", "units"):
            with self.subTest(unit=u):
                self.assertIsNone(unit_to_mg_factor(u))


class TestClassDoseCeilingGate(unittest.TestCase):
    """End-to-end: `add_dose` drops a row when any tier value (converted to
    mg) exceeds the strictest applicable class ceiling."""

    def _fresh_build(self):
        db = sqlite3.connect(":memory:")
        db.executescript(_mod.SCHEMA_SQL)
        build = Builder(db)
        build.seed_sources()
        sid = build.upsert_substance("Testfentanyl", source_slug="piru-curated")
        return build, sid

    def test_fentanyl_class_50mg_oral_dropped(self):
        """Valerylfentanyl-style bare 50 mg oral row gets rejected."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "fentanyl-class-potency")
        before = build.stats.get("dose_ranges", 0)
        build.add_dose(sid, "piru-curated", "oral", "mg", common={"lower": 50.0, "upper": None})
        self.assertEqual(
            build.stats.get("dose_ranges", 0), before, "row should have been dropped, not inserted"
        )
        self.assertEqual(build.stats.get("dropped_class_dose_ceiling"), 1)

    def test_fentanyl_class_under_ceiling_passes(self):
        """A 0.5 mg oral row sits well under the 2 mg ceiling — passes."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "fentanyl-class-potency")
        build.add_dose(
            sid,
            "piru-curated",
            "oral",
            "mg",
            light={"lower": 0.1, "upper": 0.25},
            common={"lower": 0.25, "upper": 0.5},
        )
        self.assertEqual(build.stats.get("dose_ranges", 0), 1)
        self.assertNotIn("dropped_class_dose_ceiling", build.stats)

    def test_fentanyl_class_patch_units_pass(self):
        """100 µg/hr fentanyl transdermal patch: numeric in µg → 0.1 mg, under ceiling."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "fentanyl-class-potency")
        build.add_dose(
            sid,
            "piru-curated",
            "transdermal",
            "µg/hr",
            light={"lower": 12.0, "upper": 25.0},
            common={"lower": 25.0, "upper": 50.0},
            strong={"lower": 50.0, "upper": 75.0},
            heavy=100.0,
        )
        self.assertEqual(build.stats.get("dose_ranges", 0), 1)

    def test_lysergamide_100mg_dropped(self):
        """A 100 mg LSD-class row is clearly unit-confused. Ceiling = 5 mg."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "class:lysergamides")
        build.add_dose(sid, "piru-curated", "oral", "mg", light={"lower": 50.0, "upper": 100.0})
        self.assertEqual(build.stats.get("dose_ranges", 0), 0)
        self.assertEqual(build.stats.get("dropped_class_dose_ceiling"), 1)

    def test_lysergamide_microgram_passes(self):
        """A normal LSD row in µg passes."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "class:lysergamides")
        build.add_dose(
            sid,
            "piru-curated",
            "oral",
            "µg",
            threshold=15.0,
            light={"lower": 25.0, "upper": 75.0},
            common={"lower": 75.0, "upper": 150.0},
            strong={"lower": 150.0, "upper": 300.0},
            heavy=300.0,
        )
        self.assertEqual(build.stats.get("dose_ranges", 0), 1)

    def test_untagged_substance_passes(self):
        """Without a relevant class tag, the gate doesn't apply."""
        build, sid = self._fresh_build()
        build.add_dose(sid, "piru-curated", "oral", "mg", common={"lower": 500.0, "upper": 1000.0})
        self.assertEqual(build.stats.get("dose_ranges", 0), 1)

    def test_unparseable_unit_skips_gate(self):
        """A row with an unrecognisable unit ('drops', 'seeds') passes the
        class-ceiling gate even when the magnitude looks suspicious — the
        numeric value isn't a mass we can validate."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "fentanyl-class-potency")
        build.add_dose(
            sid, "piru-curated", "oral", "drops", common={"lower": 100.0, "upper": 100.0}
        )
        self.assertEqual(build.stats.get("dose_ranges", 0), 1)

    def test_benzodiazepine_3600mg_dropped(self):
        """An obviously unit-confused 3600 mg benzo row (Halazepam-style)
        violates the 300 mg ceiling and gets dropped."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "benzodiazepine")
        build.add_dose(sid, "piru-curated", "oral", "mg", threshold=5.0, heavy=3600.0)
        self.assertEqual(build.stats.get("dose_ranges", 0), 0)
        self.assertEqual(build.stats.get("dropped_class_dose_ceiling"), 1)

    def test_benzodiazepine_legacy_200mg_passes(self):
        """Tetrazepam-style 50–200 mg dosing is legitimate and must survive."""
        build, sid = self._fresh_build()
        build.add_tag(sid, "piru-curated", "benzodiazepine")
        build.add_dose(
            sid,
            "piru-curated",
            "oral",
            "mg",
            light={"lower": 25.0, "upper": 50.0},
            common={"lower": 50.0, "upper": 100.0},
            strong={"lower": 100.0, "upper": 200.0},
        )
        self.assertEqual(build.stats.get("dose_ranges", 0), 1)


class TestNormalizeCategory(unittest.TestCase):
    """drug.community / enrichment supply long descriptive category strings
    that must collapse to one of the 25 SubstanceCategory enum values."""

    def test_canonical_passthrough(self):
        for cat in ["Stimulant", "Psychedelic", "Antidepressant", "Opioid", "Other"]:
            self.assertEqual(normalize_category(cat), cat)

    def test_long_descriptions_normalise(self):
        cases = [
            ("Antidepressant (NaSSA: noradrenergic and specific serotonergic)", "Antidepressant"),
            ("Antidepressant (irreversible, non-selective MAOI)", "Antidepressant"),
            ("µ-opioid receptor agonist (opioid analgesic)", "Opioid"),
            ("Atypical μ-opioid receptor agonist (G-protein-biased)", "Opioid"),
            ("Cannabinoid (full CB1/CB2 agonist)", "Cannabinoid"),
            ("Cannabinoid receptor agonist (synthetic cannabinoid)", "Cannabinoid"),
            ("Dissociative NMDA-receptor antagonist", "Dissociative"),
            ("Non-competitive NMDA receptor antagonist", "Dissociative"),
            ("Atypical psychedelic / sedative tryptamine", "Psychedelic"),
            ("5-HT2A psychedelic phenethylamine; mild stimulant", "Psychedelic"),
            ("Stimulant; serotonergic neurotoxin", "Stimulant"),
            (
                "Serotonergic entactogen / mild psychedelic",
                "Psychedelic",
            ),  # psychedelic wins over entactogen
            ("Sedative-hypnotic depressant", "Depressant"),
            ("Anticholinergic deliriant incapacitant", "Deliriant"),
            ("Hormone (Estrogen)", "Endocrine"),
            (
                "Mood stabiliser / anticonvulsant",
                "Anticonvulsant",
            ),  # mood-stab + antiepileptic both → Anticonvulsant
            ("GLP-1 agonist (peptide)", "Peptide"),
            ("Antiepileptic / antiseizure agent", "Anticonvulsant"),
        ]
        for raw, expected in cases:
            with self.subTest(raw=raw):
                self.assertEqual(normalize_category(raw), expected)

    def test_priority_dissociative_beats_psychedelic(self):
        # PCP/ketamine class: dissociative is the canonical bucket even if "psychedelic" appears.
        self.assertEqual(
            normalize_category("NMDA-receptor antagonist; psychotomimetic"), "Dissociative"
        )

    def test_priority_opioid_beats_stimulant(self):
        self.assertEqual(normalize_category("µ-opioid agonist with stimulant properties"), "Opioid")

    def test_priority_antipsychotic_beats_antidepressant(self):
        self.assertEqual(
            normalize_category("Atypical antipsychotic with antidepressant adjunct use"),
            "Antipsychotic",
        )

    def test_unknown_falls_back_to_other(self):
        self.assertEqual(normalize_category("foobar"), "Other")
        self.assertEqual(normalize_category(""), "Other")
        self.assertEqual(normalize_category(None), "Other")


class TestApplyPubchemComputed(unittest.TestCase):
    """`apply_pubchem_computed` sets logP/TPSA/HBA/HBD from PubChem on the trusted
    paths only: a CID that is also InChIKey-verified, or a CID-less row matched by
    InChIKey. An unverified CID (no InChIKey) is left to NPS's own value."""

    def _db(self):
        con = sqlite3.connect(":memory:")
        con.execute(
            "CREATE TABLE substances (id INTEGER PRIMARY KEY, pubchem_cid INTEGER, "
            "inchikey TEXT, logp REAL, tpsa REAL, hba INTEGER, hbd INTEGER)"
        )
        return con

    def test_verified_cid_applied(self):
        con = self._db()
        con.execute("INSERT INTO substances VALUES (1, 100, 'KEY-A', NULL, NULL, NULL, NULL)")
        apply_pubchem_computed(con, {"100": {"xlogp": 2.5, "tpsa": 30.0, "hba": 3, "hbd": 1}})
        row = con.execute("SELECT logp, tpsa, hba, hbd FROM substances WHERE id=1").fetchone()
        self.assertEqual(row, (2.5, 30.0, 3, 1))

    def test_unverified_cid_skipped(self):
        con = self._db()
        con.execute("INSERT INTO substances VALUES (1, 100, NULL, 9.9, NULL, NULL, NULL)")
        apply_pubchem_computed(con, {"100": {"xlogp": 2.5, "tpsa": 30.0}})
        self.assertEqual(
            con.execute("SELECT logp, tpsa FROM substances WHERE id=1").fetchone(), (9.9, None)
        )

    def test_inchikey_fallback_for_cidless(self):
        con = self._db()
        con.execute("INSERT INTO substances VALUES (1, NULL, 'KEY-B', NULL, NULL, NULL, NULL)")
        apply_pubchem_computed(con, {}, {"KEY-B": {"xlogp": 1.1, "tpsa": 41.9, "hba": 4, "hbd": 1}})
        self.assertEqual(
            con.execute("SELECT logp, tpsa, hba, hbd FROM substances WHERE id=1").fetchone(),
            (1.1, 41.9, 4, 1),
        )


class TestEffectVocabModule(unittest.TestCase):
    """Unit tests for the controlled effect vocabulary resolver (no DB)."""

    def test_vocab_id_for_is_deterministic_and_normalized(self):
        # Case / whitespace / trailing-period insensitive (PW whitelist already
        # normalizes, but the resolver must agree).
        self.assertEqual(_mod.vocab_id_for("Anxiety"), "anxiety")
        self.assertEqual(_mod.vocab_id_for("  anxiety. "), "anxiety")

    def test_orthography_variants_collapse_to_one_vocab(self):
        # American/British + singular/plural spellings the corpus mixes must
        # resolve to the SAME vocab_id (one translated label, unified grouping).
        self.assertEqual(
            _mod.vocab_id_for("Color enhancement"),
            _mod.vocab_id_for("Colour enhancement"),
        )
        self.assertEqual(_mod.vocab_id_for("Headache"), _mod.vocab_id_for("Headaches"))

    def test_unmatched_returns_none_for_raw_fallback(self):
        # A non-PW string resolves to None — caller keeps raw text (no fabricated
        # merge into an unrelated effect).
        self.assertIsNone(_mod.vocab_id_for("not a real effect xyzzy"))
        self.assertIsNone(_mod.vocab_id_for(""))

    def test_every_label_row_points_at_a_real_vocab_id(self):
        ids = set(_mod.EFFECT_VOCAB)
        for vid, _lang, _label, _mt in _mod.vocab_labels():
            self.assertIn(vid, ids)


class TestBuiltDatabaseInvariants(unittest.TestCase):
    """End-to-end checks against the bundled `piru-substances.sqlite`. These
    verify that the build pipeline as a whole produces a database the iOS app
    can consume correctly: every category is a valid enum value, no chemistry
    noise survived, and key substances land in the categories users expect."""

    @classmethod
    def setUpClass(cls):
        sqlite_path = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not sqlite_path.exists():
            raise unittest.SkipTest(
                "piru-substances.sqlite not built; run pipeline/build/sqlite.py first"
            )
        cls.db = sqlite3.connect(sqlite_path)
        cls.db.row_factory = sqlite3.Row
        cls.sources = {
            r["slug"]: r["default_priority"]
            for r in cls.db.execute("select slug, default_priority from sources")
        }

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, "db"):
            cls.db.close()

    def test_acronym_names_are_titled_in_capitals(self):
        """O-PCE's canonical name is the title-cased TripSit key "O-pce", kept
        for shipped journals; the title the app shows must read O-PCE."""
        titles = dict(
            self.db.execute(
                "select canonical_name, coalesce(display_name, canonical_name) from substances"
                " where canonical_name in ('O-pce', 'Th-pvp', 'Ab-chminaca')"
            ).fetchall()
        )
        self.assertEqual(
            titles, {"O-pce": "O-PCE", "Th-pvp": "TH-PVP", "Ab-chminaca": "AB-CHMINACA"}
        )

    def test_every_enrichment_file_parses(self):
        """A malformed enrichment file drops every substance in it. The build now
        refuses to continue past one, and this catches it before the build does —
        with the offending file named."""
        raw = Path(__file__).resolve().parents[3] / "data/enrichment/raw"
        broken = []
        for path in sorted(raw.glob("*.json")):
            try:
                records = json.loads(path.read_text())
            except json.JSONDecodeError as error:
                broken.append(f"{path.name}: {error}")
                continue
            if not isinstance(records, list):
                broken.append(f"{path.name}: not a list")
        self.assertEqual([], broken)

    def test_subfxonex_ontology_ships_whole(self):
        """A note stores concept ids, so the shipped vocabulary must be the whole
        release: every rollup, every atomic under a rollup, every alias resolving."""
        snapshot = json.loads(
            (Path(__file__).resolve().parents[3] / "data/sources/subfxonex.json").read_text()
        )
        concepts = snapshot["concepts"]
        rollups = self.db.execute(
            "select count(*) from subjective_effect_concepts where kind = 'rollup' and parent_id is null"
        ).fetchone()[0]
        atomics = self.db.execute(
            "select count(*) from subjective_effect_concepts c"
            " join subjective_effect_concepts p on p.id = c.parent_id and p.kind = 'rollup'"
            " where c.kind = 'atomic'"
        ).fetchone()[0]
        self.assertEqual(rollups, sum(1 for c in concepts if c["kind"] == "rollup"))
        self.assertEqual(atomics, sum(1 for c in concepts if c["kind"] == "atomic"))
        self.assertEqual(rollups + atomics, len(concepts))
        aliases = self.db.execute(
            "select count(*) from subjective_effect_concept_aliases"
        ).fetchone()[0]
        self.assertEqual(aliases, len(snapshot["aliases"]))
        orphans = self.db.execute(
            "select count(*) from subjective_effect_concept_aliases a"
            " left join subjective_effect_concepts c on c.id = a.effect_id where c.id is null"
        ).fetchone()[0]
        self.assertEqual(orphans, 0)

    def test_substance_forms_are_written_in_a_stable_order(self):
        """Insertion order within a substance must not depend on PYTHONHASHSEED — an
        unsorted `set` here made two builds of identical inputs differ in row order,
        and the database is published under the checksum of the committed manifest."""
        rows = self.db.execute(
            "select rowid, substance_id, isomer_label, salt_label, release_label"
            " from substance_forms order by rowid"
        ).fetchall()
        by_substance = {}
        for r in rows:
            by_substance.setdefault(r["substance_id"], []).append(
                tuple(r[c] or "" for c in ("isomer_label", "salt_label", "release_label"))
            )
        unstable = [sid for sid, keys in by_substance.items() if keys != sorted(keys)]
        self.assertEqual([], unstable)

    def test_no_mechanism_summary_is_a_document(self):
        """The mechanism summary is a headline slot, and a source that dumps a whole
        FDA label section into it renders as a wall of PK tables on the detail page.
        The bound is enforced at the single insertion point in `sqlite.py`; this
        asserts it survived the round trip, in every language."""
        over = self.db.execute(
            """
            select s.canonical_name, src.slug, m.language, length(m.summary) as n
            from mechanisms_summary m
            join substances s on s.id = m.substance_id
            join sources src on src.id = m.source_id
            where length(m.summary) > ?
            order by n desc
            """,
            (_mod.MAX_MECHANISM_SUMMARY_CHARS,),
        ).fetchall()
        self.assertEqual(
            [],
            [(r["canonical_name"], r["slug"], r["language"], r["n"]) for r in over],
        )

    def test_no_mechanism_summary_opens_with_a_label_header(self):
        """Medtap's Pharmacology section is a header/value table, and flattening it
        left the header inline — every summary began "Mechanism Of Action …" and ran
        on through absorption, protein binding and half-life."""
        headers = (
            "Mechanism Of Action",
            "Mechanism of Action",
            "Pharmacokinetics",
            "Pharmacodynamics",
            "Absorption",
            "Protein Binding",
            "Volume Of Distribution",
        )
        rows = self.db.execute(
            "select s.canonical_name, m.summary from mechanisms_summary m"
            " join substances s on s.id = m.substance_id"
        ).fetchall()
        offenders = [r["canonical_name"] for r in rows if r["summary"].startswith(headers)]
        self.assertEqual([], offenders)

    def _resolve_sid(self, name: str):
        """Find a substance id the way the build's upsert merges: canonical name,
        then alias, then the salt-stripped normalized name (so a curated
        'Tianeptine' file resolves to the merged 'Tianeptine sulfate' row)."""
        for sql, arg in (
            ("select id from substances where lower(canonical_name)=lower(?)", name),
            ("select substance_id as id from aliases where lower(alias)=lower(?) limit 1", name),
            ("select id from substances where normalized_name=? limit 1", normalise(name)),
        ):
            row = self.db.execute(sql, (arg,)).fetchone()
            if row:
                return row["id"]
        return None

    def _resolved_category(self, name: str) -> str | None:
        """Mirror the app's resolution: pick category from the highest-priority
        (lowest priority number) enabled source that has a row. Resolves the
        substance by canonical name OR alias — a curated file's `name` can become
        an alias after merging with a scraper entry under a different canonical
        (e.g. 'alpha-PVP' → 'α-PVP')."""
        sid = self._resolve_sid(name)
        if sid is None:
            return None
        cats = [
            (self.sources.get(r["slug"], 999), r["category"])
            for r in self.db.execute(
                "select src.slug, c.category from categories c "
                "join sources src on src.id=c.source_id where c.substance_id=?",
                (sid,),
            )
        ]
        if not cats:
            return None
        cats.sort()
        return cats[0][1]

    def test_every_category_row_is_canonical_enum(self):
        """No category in the table should be outside the 25-value enum."""
        canonical = _mod._CATEGORY_ENUM
        rows = self.db.execute("select distinct category from categories").fetchall()
        bad = [r["category"] for r in rows if r["category"] not in canonical]
        self.assertEqual(bad, [], f"non-canonical categories found in DB: {bad}")

    def test_no_chemistry_noise_substance_names(self):
        """The substances table should not contain IUPAC stereo-variants."""
        rows = self.db.execute("select canonical_name from substances").fetchall()
        noise = [r["canonical_name"] for r in rows if is_chemistry_noise(r["canonical_name"])]
        self.assertEqual(noise, [], f"chemistry-noise names slipped into DB: {noise[:10]}")

    def test_no_cjk_iupac_names(self):
        """iupac_name is Latin-only — FreeOD's Chinese 系统名称 must be gated and
        the English systematic name supplied by PubChem (Stage-4 data audit)."""
        rows = self.db.execute(
            "select canonical_name, iupac_name from substances where iupac_name glob '*[一-鿿]*'"
        ).fetchall()
        self.assertEqual(
            rows,
            [],
            f"Chinese IUPAC names leaked into DB: {[r['canonical_name'] for r in rows][:10]}",
        )

    def test_formula_matches_molecular_weight(self):
        """A stored molecular_weight must match the mass computed from its formula
        (no salt mass on a free-base formula — amphetamine, MDMA). Tolerance 2%."""
        bad = []
        for r in self.db.execute(
            "select canonical_name, formula, molecular_weight from substances "
            "where formula is not null and molecular_weight is not null"
        ).fetchall():
            computed = _mod.formula_mass(r["formula"])
            if computed and abs(r["molecular_weight"] - computed) / computed > 0.02:
                bad.append(
                    f"{r['canonical_name']}: {r['molecular_weight']} vs {computed} ({r['formula']})"
                )
        self.assertEqual(bad, [], f"formula↔mass mismatches: {bad[:10]}")

    def test_boiling_point_above_melting_point(self):
        """A boiling point below the melting point is impossible (sublimation
        mislabelled as a BP — caffeine)."""
        rows = self.db.execute(
            "select canonical_name from substances "
            "where melting_point_c is not null and boiling_point_c is not null "
            "and boiling_point_c < melting_point_c"
        ).fetchall()
        self.assertEqual(
            rows, [], f"boiling<melting point: {[r['canonical_name'] for r in rows][:10]}"
        )

    def test_no_all_lowercase_substance_names(self):
        """smart_title_case should have upgraded all all-lowercase names."""
        rows = self.db.execute(
            "select canonical_name from substances "
            "where canonical_name = lower(canonical_name) "
            "and canonical_name glob '*[a-z]*' "  # only Latin names have case; CJK-named FreeOD entries can't be title-cased
        ).fetchall()
        self.assertEqual(
            [r["canonical_name"] for r in rows], [], "lowercase substance names shipped"
        )

    def test_known_substance_categories(self):
        """Specific substances should land in the categories users expect after
        source-priority resolution. Catches regressions where category-mapping
        rules silently break."""
        expectations = {
            # Antipsychotics
            "Risperidone": "Antipsychotic",
            "Olanzapine": "Antipsychotic",
            "Quetiapine": "Antipsychotic",
            "Aripiprazole": "Antipsychotic",
            # Antidepressants
            "Fluoxetine": "Antidepressant",
            "Sertraline": "Antidepressant",
            "Venlafaxine": "Antidepressant",
            "Bupropion": "Antidepressant",  # piru-curated overrides tripsit's "Stimulant"
            # Antihistamines — pure peripheral H1 antagonists must NOT be pulled
            # into the Deliriant bucket (they aren't anticholinergic deliriants).
            "Cetirizine": "Antihistamine",
            "Loratadine": "Antihistamine",
            # Deliriants — anticholinergic/antimuscarinic + the deliriant first-gen
            # antihistamines, split out of Antihistamine via curated overrides.
            "Diphenhydramine": "Deliriant",
            "Doxylamine": "Deliriant",
            "Datura": "Deliriant",  # was Dysdelic; it's a deliriant, not a κ-hallucinogen
            "Scopolamine": "Deliriant",
            # Dysdelics — Salvia and selective κ-agonist RCs join the salvinorins
            "Salvia": "Dysdelic",  # curated override beats tripsit's "Dissociative"
            "Salvinorin A": "Dysdelic",
            "U-51754": "Dysdelic",
            # Cannabinoids
            "THC": "Cannabinoid",
            "CBD": "Cannabinoid",
            "Delta-8-THC": "Cannabinoid",
            # Cardiovascular
            "Propranolol": "Cardiovascular",
            # Stimulants
            "Caffeine": "Stimulant",
            # Psychedelics (reclassified from Other / Empathogen)
            "2C-B": "Psychedelic",
            # Opioids
            "Methadone": "Opioid",
            "Kratom": "Opioid",  # curated override beats PsychonautWiki's "Stimulant"
            # Benzo
            "Diazepam": "Benzodiazepine",
            # Peptides (new category)
            "Semaglutide": "Peptide",
            "BPC-157": "Peptide",
            "Tirzepatide": "Peptide",
            # Anticonvulsants (new category)
            "Lithium Carbonate": "Anticonvulsant",
            "Valproate": "Anticonvulsant",
            "Lamotrigine": "Anticonvulsant",
            # Classical psychedelics that source data gets wrong or omits.
            # Psilocybin only had a wikidata category ("Other"); Psilocin and
            # Ayahuasca had wrong TripSit categories ("Empathogen").
            "Psilocybin": "Psychedelic",
            "Psilocin": "Psychedelic",
            "Ayahuasca": "Psychedelic",
        }
        actual: dict[str, str | None] = {n: self._resolved_category(n) for n in expectations}
        wrong = {
            n: (actual[n], expected)
            for n, expected in expectations.items()
            if actual[n] != expected
        }
        self.assertEqual(wrong, {}, f"categorisation mismatches (got, expected): {wrong}")

    def test_cannabis_does_not_alias_distinct_molecules(self):
        """Cannabis (the plant) should not have THC, CBD, Cannabidiol,
        Dronabinol, etc. as aliases — those are distinct substances with
        their own entries. Sources occasionally provide these as aliases
        and the ingester's blocklist should drop them on insert."""
        rows = self.db.execute("""
            SELECT a.alias FROM aliases a
            JOIN substances s ON s.id = a.substance_id
            WHERE s.canonical_name = 'Cannabis'
        """).fetchall()
        bad_aliases = {
            "thc",
            "cbd",
            "cannabidiol",
            "dronabinol",
            "tetrahydrocannabinol",
            "delta-9-thc",
        }
        leaked = [r["alias"] for r in rows if r["alias"].lower() in bad_aliases]
        self.assertEqual(leaked, [], f"distinct-molecule aliases leaked onto Cannabis: {leaked}")

    def test_lysergic_acid_amide_names_lsa(self):
        """ "Lysergic acid amide" is LSA (ergine), a different molecule from LSD.
        Wikidata lists it on LSD; alias-kinds.json's `belongsTo` hands it to LSA,
        so the name resolves there and the wrong-molecule sweep drops it from LSD."""
        owners = [
            r["canonical_name"]
            for r in self.db.execute("""
                SELECT s.canonical_name FROM aliases a
                JOIN substances s ON s.id = a.substance_id
                WHERE lower(a.alias) = 'lysergic acid amide'
            """).fetchall()
        ]
        self.assertEqual(owners, ["LSA"])

    def test_cannabidiol_collapsed_to_cbd(self):
        """`Cannabidiol` as a separate substance entry should not exist —
        the name-remap collapses it into the canonical `CBD` row."""
        row = self.db.execute(
            "SELECT id FROM substances WHERE canonical_name = 'Cannabidiol'"
        ).fetchone()
        self.assertIsNone(
            row,
            "duplicate 'Cannabidiol' substance row exists; "
            "name-remap should have merged it into CBD",
        )
        # And CBD itself should still exist
        cbd = self.db.execute("SELECT id FROM substances WHERE canonical_name = 'CBD'").fetchone()
        self.assertIsNotNone(cbd, "CBD canonical row missing after remap")

    def test_fentanyl_class_dose_ceiling_holds(self):
        """No substance tagged `fentanyl-class-potency` or `fentanyl-analog`
        should retain a dose row whose any-tier value, converted to mg, is
        above 2 mg. The ingest gate should have dropped them."""
        rows = self.db.execute("""
            select s.canonical_name, dr.unit, dr.route, dr.threshold,
                   dr.light_lower, dr.light_upper, dr.common_lower, dr.common_upper,
                   dr.strong_lower, dr.strong_upper, dr.heavy
            from dose_ranges dr
            join substances s on s.id = dr.substance_id
            where dr.substance_id in (
                select substance_id from tags
                where tag in ('fentanyl-class-potency', 'fentanyl-analog')
            )
        """).fetchall()
        violations = []
        for r in rows:
            factor = unit_to_mg_factor(r["unit"])
            if factor is None:
                continue  # unparseable unit — gate doesn't apply
            tiers = [
                r[k]
                for k in (
                    "threshold",
                    "light_lower",
                    "light_upper",
                    "common_lower",
                    "common_upper",
                    "strong_lower",
                    "strong_upper",
                    "heavy",
                )
                if r[k] is not None
            ]
            mx = max((t * factor for t in tiers), default=0.0)
            if mx > 2.0:
                violations.append((r["canonical_name"], r["route"], r["unit"], mx))
        self.assertEqual(
            violations, [], f"fentanyl-class dose-ceiling violations survived: {violations}"
        )

    def test_dose_ladder_monotonicity_within_tolerance(self):
        """Most dose rows should be monotonic. Some legacy source-data noise
        is acceptable (overlapping ranges in drug.community/tripsit conventions)
        but the count should not balloon. Threshold: <120 violations across
        all sources."""
        rows = self.db.execute("""
            select count(*) c from dose_ranges
            where (threshold is not null and light_lower is not null and threshold > light_lower)
               or (light_upper is not null and common_lower is not null and light_upper > common_lower)
               or (common_upper is not null and strong_lower is not null and common_upper > strong_lower)
               or (strong_upper is not null and heavy is not null and strong_upper > heavy)
        """).fetchone()
        self.assertLess(
            rows["c"], 120, f"dose_ranges monotonicity regressions: {rows['c']} violations"
        )

    # ---- duplicate-substance / alias dedup invariants ----

    def _resolve_ids(self, name: str):
        """All substance ids a name resolves to (as canonical or alias)."""
        n = name.lower()
        return sorted(
            {
                r["id"]
                for r in self.db.execute(
                    "select s.id from substances s where lower(s.canonical_name)=? "
                    "union select a.substance_id from aliases a where lower(a.alias)=?",
                    (n, n),
                )
            }
        )

    def test_reported_brand_generic_pairs_merged(self):
        """Regression for the reported duplicates: a brand and its generic must
        resolve to ONE substance, and the brand must not survive as its own
        canonical record."""
        for brand, generic in [
            ("Vyvanse", "Lisdexamfetamine"),
            ("Focalin", "Dexmethylphenidate"),
            ("Adderall", "Amphetamine"),
        ]:
            gids = self._resolve_ids(generic)
            self.assertTrue(gids, f"{generic} missing from DB")
            self.assertIn(
                gids[0], self._resolve_ids(brand), f"{brand} does not resolve to {generic}"
            )
            self.assertIsNone(
                self.db.execute(
                    "select 1 from substances where lower(canonical_name)=lower(?)", (brand,)
                ).fetchone(),
                f"{brand} still exists as a separate substance — dedup regressed",
            )

    def test_no_exact_duplicate_canonical_names(self):
        """No two substances share a normalized canonical name."""
        dups = [
            r["normalized_name"]
            for r in self.db.execute(
                "select normalized_name, count(*) c from substances group by normalized_name having c>1"
            )
        ]
        self.assertEqual(dups, [], f"duplicate normalized canonical names: {dups}")

    def test_no_route_suffix_canonicals(self):
        """Route-suffix collapse (Part B) leaves no `<base>-<route>` canonical:
        the route belongs in the `route` column, not the name."""
        orphans = [
            r["canonical_name"]
            for r in self.db.execute(
                "select canonical_name from substances where "
                "canonical_name like '%-topical' or canonical_name like '%-inhaled' "
                "or canonical_name like '%-nasal' or canonical_name like '%-ophthalmic'"
            )
        ]
        self.assertEqual(orphans, [], f"un-collapsed route-suffix canonicals: {orphans}")

    def test_route_suffix_parents_present_and_searchable(self):
        """Folded variants survive as parent aliases (brand search still works)
        and their parent exists as a single canonical entry."""
        for parent, alias in (
            ("Fluticasone", "Flonase"),
            ("Beclomethasone", "QVAR RediHaler"),
            ("Hydrocortisone", "Cortaid"),
        ):
            prow = self.db.execute(
                "select id from substances where canonical_name=?", (parent,)
            ).fetchone()
            self.assertIsNotNone(prow, f"route-collapse parent {parent!r} missing")
            n = self.db.execute(
                "select count(*) c from aliases where substance_id=? and alias=?",
                (prow["id"], alias),
            ).fetchone()["c"]
            self.assertEqual(n, 1, f"{alias!r} did not fold onto {parent!r}")

    def test_salt_families_folded_with_per_salt_ladders(self):
        """Salt folding (Part A) collapses variants into a shared parent whose
        dose ladders are tagged by `salt_form`, and leaves no orphan variant."""
        # Lithium is deliberately absent: it folds like any salt family, but as a
        # prescription drug it ships no dose ladder at all, so there are no
        # salt-tagged dose rows to find. Its folding is covered by
        # ``test_salt_variant_orphans_absent``.
        for parent, salts in (("Magnesium", {"Citrate", "Glycinate", "L-Threonate"}),):
            prow = self.db.execute(
                "select id from substances where canonical_name=?", (parent,)
            ).fetchone()
            self.assertIsNotNone(prow, f"salt-family parent {parent!r} missing")
            got = {
                r["salt_form"]
                for r in self.db.execute(
                    "select distinct salt_form from dose_ranges where substance_id=? "
                    "and salt_form is not null",
                    (prow["id"],),
                )
            }
            self.assertTrue(salts <= got, f"{parent}: expected salt ladders {salts}, got {got}")

    def test_salt_variant_orphans_absent(self):
        """Folded salt variants exist only through their parent, never as standalone rows."""
        orphans = [
            r["canonical_name"]
            for r in self.db.execute(
                "select canonical_name from substances where canonical_name in "
                "('Magnesium Citrate','Magnesium Glycinate','Magnesium Threonate',"
                "'Lithium Carbonate','Lithium orotate')"
            )
        ]
        self.assertEqual(orphans, [], f"un-folded salt variants: {orphans}")

    def test_antacid_combos_not_treated_as_salts(self):
        """Combo products are mixtures, not salt forms — they stay standalone."""
        for combo in ("Magnesium/Magaldrate", "Magnesium/Sodium"):
            row = self.db.execute(
                "select 1 from substances where canonical_name=?", (combo,)
            ).fetchone()
            self.assertIsNotNone(row, f"combo {combo!r} should remain standalone")

    def test_schema_version_is_seven(self):
        """Schema v7 adds open-pharma dual framing (is_approved_medicine, medical_category,
        ATC, per-country regulatory), country-scoped brand aliases, structured multi-ingredient
        combination products, mechanistic PK/PD interaction tables, and F294 country rankings."""
        v = self.db.execute("select value from manifest where key='schema_version'").fetchone()
        self.assertEqual(v["value"], "7")

    def test_schema_v7_open_pharma_invariants(self):
        """Verify Schema v7 data integrity across combinations, dual framing, regional brands, and DDI."""
        # 1. Dual medical/recreational framing on benchmark substances
        ket = self.db.execute(
            "SELECT is_approved_medicine, medical_category, atc_primary, regulatory_status FROM substances WHERE canonical_name='Ketamine'"
        ).fetchone()
        self.assertEqual(ket["is_approved_medicine"], 1)
        self.assertEqual(ket["medical_category"], "Anesthetic")
        self.assertEqual(ket["atc_primary"], "N01AX03")
        self.assertIsNotNone(ket["regulatory_status"])

        her_gb = self.db.execute(
            "SELECT status, approved_generic_name FROM substance_regulatory r JOIN substances s ON s.id=r.substance_id "
            "WHERE s.canonical_name='Heroin' AND r.country_code='GB'"
        ).fetchone()
        self.assertEqual(her_gb["approved_generic_name"], "Diamorphine")
        her_us = self.db.execute(
            "SELECT status, legal_status, dispensing_status FROM substance_regulatory r "
            "JOIN substances s ON s.id=r.substance_id "
            "WHERE s.canonical_name='Heroin' AND r.country_code='US'"
        ).fetchone()
        self.assertEqual(her_us["status"], "prohibited")
        self.assertEqual(her_us["legal_status"], "prohibited")
        self.assertEqual(her_us["dispensing_status"], "none")

        # 2. Acetaminophen regional brand aliases populated (Tylenol US, Doliprane FR, Panadol GB, カロナール JP)
        apap_brands = {
            r["alias"]
            for r in self.db.execute(
                "SELECT a.alias FROM aliases a JOIN substances s ON s.id=a.substance_id "
                "WHERE s.canonical_name='Acetaminophen' AND a.kind='brand'"
            )
        }
        for expected in ("Tylenol", "Doliprane", "Panadol", "Dolo 650", "カロナール"):
            self.assertIn(expected, apap_brands, f"Missing Acetaminophen brand {expected}")

        # 3. Structured multi-ingredient combination products explode to real constituent substances
        for slug, expected_subs in [
            ("vicodin-5-300", {"Hydrocodone", "Acetaminophen"}),
            ("percocet-5-325", {"Oxycodone", "Acetaminophen"}),
            ("ultracet-37-5-325", {"Tramadol", "Acetaminophen"}),
            ("co-codamol-30-500", {"Codeine", "Acetaminophen"}),
            ("eve-a-jp", {"Ibuprofen", "Allylisopropylacetylurea", "Caffeine"}),
        ]:
            comps = {
                r["canonical_name"]
                for r in self.db.execute(
                    "SELECT s.canonical_name FROM combination_components cc "
                    "JOIN combination_products cp ON cp.id=cc.product_id "
                    "JOIN substances s ON s.id=cc.substance_id WHERE cp.slug=?",
                    (slug,),
                )
            }
            self.assertEqual(comps, expected_subs, f"Combination {slug} components mismatch")

        # 4. Mechanistic DDI prodrug activation polarity & false-tag fixes
        prodrugs = {
            r["canonical_name"]
            for r in self.db.execute(
                "SELECT s.canonical_name FROM enzyme_transporter_roles e JOIN substances s ON s.id=e.substance_id "
                "WHERE e.is_prodrug_activation = 1"
            )
        }
        self.assertTrue({"Codeine", "Tramadol", "Clopidogrel"}.issubset(prodrugs))
        bad_tags = self.db.execute(
            "SELECT s.canonical_name, t.tag FROM tags t JOIN substances s ON s.id=t.substance_id "
            "WHERE (s.canonical_name='Propranolol' AND t.tag='CYP2D6-MBI') "
            "   OR (s.canonical_name='Fluoxetine' AND t.tag='CYP3A4-inhibitor-moderate')"
        ).fetchall()
        self.assertEqual([], bad_tags, f"False CYP tags survived: {bad_tags}")

    def test_product_durations_seeded(self):
        """Extended-release brands carry a per-product duration-of-effect envelope
        (product-durations.json), keyed by the specific product so 'XR' resolves to
        the right formulation, with the parent resolved for the coverage gate."""
        rows = {
            r["product_normalized"]: r
            for r in self.db.execute(
                "select product_normalized, substance_id, total_min, total_max "
                "from product_durations"
            )
        }
        self.assertIn("concerta", rows)
        self.assertIn("adderall xr", rows)
        # Concerta's ~11–12 h envelope, far past methylphenidate IR's ~3–5 h.
        self.assertGreaterEqual(rows["concerta"]["total_max"], 660)
        # Every seeded product resolved its parent (else it's dead data).
        for r in rows.values():
            self.assertIsNotNone(r["substance_id"])

    def test_product_release_seeded(self):
        """Extended-release products carry their release inputs (product-release.json):
        Concerta's 22% overcoat plus 78% osmotic core, each product's fractions summing
        to 1, every row tied to its parent."""
        rows = list(
            self.db.execute(
                "select product_normalized, substance_id, fraction, kind, duration_min "
                "from product_release order by product_normalized, input_index"
            )
        )
        concerta = [r for r in rows if r["product_normalized"] == "concerta"]
        self.assertEqual([r["kind"] for r in concerta], ["first_order", "zero_order"])
        self.assertAlmostEqual(concerta[0]["fraction"], 0.22)
        self.assertGreater(concerta[1]["duration_min"], 0)
        totals: dict[str, float] = {}
        for r in rows:
            self.assertIsNotNone(r["substance_id"])
            totals[r["product_normalized"]] = totals.get(r["product_normalized"], 0) + r["fraction"]
        for product, total in totals.items():
            self.assertAlmostEqual(total, 1, delta=0.01, msg=product)

    def test_product_effect_course_seeded(self):
        """Extended-release products a classroom study measured carry their effect
        course (product-effect-course.json): Concerta ascends to its 6 h peak, every
        course starts at no effect at the dose and peaks at 1, every row tied to its
        parent and to a product with a duration envelope."""
        rows = list(
            self.db.execute(
                "select product_normalized, substance_id, minutes, effect "
                "from product_effect_course order by product_normalized, point_index"
            )
        )
        concerta = [r for r in rows if r["product_normalized"] == "concerta"]
        self.assertEqual(max(concerta, key=lambda r: r["effect"])["minutes"], 360)
        enveloped = {
            r[0] for r in self.db.execute("select product_normalized from product_durations")
        }
        courses: dict[str, list] = {}
        for r in rows:
            self.assertIsNotNone(r["substance_id"])
            courses.setdefault(r["product_normalized"], []).append(r)
        for product, points in courses.items():
            self.assertIn(product, enveloped)
            self.assertEqual((points[0]["minutes"], points[0]["effect"]), (0, 0), msg=product)
            self.assertEqual(max(p["effect"] for p in points), 1, msg=product)

    def test_physicochemical_columns_present(self):
        """Stage 0 adds the forensic chem columns (NULL until Stage 1 fills them)."""
        cols = {c["name"] for c in self.db.execute("PRAGMA table_info(substances)")}
        for col in (
            "logp",
            "tpsa",
            "hba",
            "hbd",
            "ld50_oral_mg_per_kg",
            "ld50_dermal_mg_per_kg",
            "melting_point_c",
            "boiling_point_c",
        ):
            self.assertIn(col, cols, f"substances.{col} should exist")

    def test_physicochemical_columns_populated(self):
        """Stage 1 fills the forensic chem columns from NPS-DataHub + PubChem.
        logP/TPSA/HBA/HBD come (mostly) from PubChem's computed descriptors;
        LD50/melting/boiling point come from NPS. logD/pKa have no source yet
        and stay NULL — an honest gap, not a failure."""
        counts = self.db.execute(
            "SELECT count(logp), count(tpsa), count(hba), count(hbd), "
            "count(ld50_oral_mg_per_kg), count(melting_point_c), count(boiling_point_c) "
            "FROM substances"
        ).fetchone()
        logp, tpsa, hba, hbd, ld50, mp, bp = counts
        has_nps = ld50 > 0 or mp > 0 or bp > 0
        pc_floor = 500 if has_nps else 250
        self.assertGreater(logp, pc_floor, "logP should be broadly populated")
        self.assertGreater(tpsa, pc_floor, "TPSA should be broadly populated")
        self.assertGreater(hba, pc_floor)
        self.assertGreater(hbd, pc_floor)
        if has_nps:
            self.assertGreater(ld50, 0, "at least some rodent LD50 from NPS")
            self.assertGreater(mp, 0, "at least some melting points from NPS")
            self.assertGreater(bp, 0, "at least some boiling points from NPS")

    def test_ceiling_spec_seeds_carry_chemistry(self):
        """The spec's spot-check: codeine + lisdexamfetamine (and a few common
        recreational seeds) carry logP/TPSA — verifying the InChIKey fallback
        reaches CID-less substances like codeine, not just CID-bearing ones."""
        for name in ("Codeine", "Lisdexamfetamine", "MDMA", "Alprazolam"):
            row = self.db.execute(
                "SELECT logp, tpsa FROM substances WHERE canonical_name=?", (name,)
            ).fetchone()
            self.assertIsNotNone(row, f"{name} missing from catalog")
            self.assertIsNotNone(row["logp"], f"{name} should carry logP")
            self.assertIsNotNone(row["tpsa"], f"{name} should carry TPSA")

    def test_class_mechanism_fills_english_beside_chinese_only_summary(self):
        """A FreeOD summary in Chinese leaves an English reader nothing, so the
        class paragraph still fills English there (4-AcO-DMT's FreeOD page)."""
        row = self.db.execute(
            "SELECT 1 FROM mechanisms_summary m JOIN substances s ON s.id = m.substance_id "
            "WHERE s.canonical_name = '4-AcO-DMT' AND m.language = 'en'"
        ).fetchone()
        self.assertIsNotNone(row, "4-AcO-DMT should carry an English mechanism summary")

    def test_effect_vocab_shape_present(self):
        """Stage 0 adds the controlled-vocabulary tables; Stage 2 seeds them."""
        tables = {
            r["name"] for r in self.db.execute("select name from sqlite_master where type='table'")
        }
        self.assertIn("effect_vocab", tables)
        self.assertIn("effect_vocab_labels", tables)
        effect_cols = {c["name"] for c in self.db.execute("PRAGMA table_info(effects)")}
        self.assertIn("vocab_id", effect_cols)

    def test_effect_vocab_seeded(self):
        """Stage 2 seeds the controlled vocabulary from the PW SEI whitelist."""
        n = self.db.execute("select count(*) from effect_vocab").fetchone()[0]
        self.assertGreater(n, 200, "effect_vocab not seeded")
        # Every vocab entry carries a category from the PW grouping.
        uncategorized = self.db.execute(
            "select count(*) from effect_vocab where category is null or category=''"
        ).fetchone()[0]
        self.assertEqual(uncategorized, 0)

    def test_effect_vocab_labels_trilingual(self):
        """Each vocab_id has an en label and curated zh-Hans/zh-Hant labels;
        zh-Hant is OpenCC-derived (machine_translated=1), zh-Hans curated (0)."""
        vocab_ids = {r[0] for r in self.db.execute("select vocab_id from effect_vocab")}
        for lang in ("en", "zh-Hans", "zh-Hant"):
            covered = {
                r[0]
                for r in self.db.execute(
                    "select vocab_id from effect_vocab_labels where language=?", (lang,)
                )
            }
            self.assertEqual(vocab_ids - covered, set(), f"{lang}: vocab_ids missing a label")
        # Honesty labeling: zh-Hant flagged machine, en/zh-Hans not.
        hant_mt = self.db.execute(
            "select min(machine_translated), max(machine_translated) "
            "from effect_vocab_labels where language='zh-Hant'"
        ).fetchone()
        self.assertEqual(tuple(hant_mt), (1, 1))
        hans_mt = self.db.execute(
            "select max(machine_translated) from effect_vocab_labels where language='zh-Hans'"
        ).fetchone()[0]
        self.assertEqual(hans_mt, 0)

    def test_effects_linked_to_vocab(self):
        """The build-time matcher stamps vocab_id on (almost) every whitelisted
        effect row; the few unmatched keep their raw text as the fallback."""
        linked, total = self.db.execute("select count(vocab_id), count(*) from effects").fetchone()
        # effects.text is already PW-whitelisted, so coverage is near-total.
        self.assertGreater(linked / total, 0.98)
        # FK integrity: every non-NULL vocab_id resolves to a real vocab entry.
        orphans = self.db.execute(
            "select count(*) from effects e "
            "left join effect_vocab v on v.vocab_id=e.vocab_id "
            "where e.vocab_id is not null and v.vocab_id is null"
        ).fetchone()[0]
        self.assertEqual(orphans, 0)

    def test_english_only_substance_gets_localized_effects(self):
        """The Stage 2 payoff: a substance whose effects came from English-only
        sources still resolves a zh-Hans label for each, via vocab_id — even
        though no zh effect row was ever ingested for it."""
        row = self.db.execute(
            "select id from substances where canonical_name='Scopolamine'"
        ).fetchone()
        self.assertIsNotNone(row)
        sid = row["id"]
        effects = self.db.execute(
            "select e.text, l.label zh from effects e "
            "join effect_vocab_labels l on l.vocab_id=e.vocab_id and l.language='zh-Hans' "
            "where e.substance_id=?",
            (sid,),
        ).fetchall()
        self.assertGreater(len(effects), 0, "Scopolamine has no vocab-linked effects")
        for r in effects:
            self.assertTrue(r["zh"], f"no zh-Hans label for {r['text']!r}")

    def test_journal_mode_is_delete(self):
        """The shipped DB must be DELETE-mode (self-contained, no -wal/-shm
        sidecars), or a read-only bundle open fails with SQLITE_CANTOPEN."""
        mode = self.db.execute("pragma journal_mode").fetchone()[0]
        self.assertEqual(mode.lower(), "delete")

    def test_salt_rank_default_intent(self):
        """salt_rank encodes the curated default (rank 0): Magnesium → Glycinate,
        Lithium → Carbonate. Loader reads this in WS-2b; the column is populated
        now so the intent ships with the DB."""
        # Lithium dropped: no dose rows survive for it to rank (see
        # ``suppress_therapeutic_doses``).
        for parent, expected_default in (("Magnesium", "Glycinate"),):
            row = self.db.execute(
                "select d.salt_form from dose_ranges d "
                "join substances s on s.id=d.substance_id "
                "where s.canonical_name=? and d.salt_rank=0",
                (parent,),
            ).fetchone()
            self.assertIsNotNone(row, f"{parent}: no rank-0 default salt row")
            self.assertEqual(row["salt_form"], expected_default)

    def test_every_salt_dose_row_has_rank(self):
        """Every salt-tagged dose row carries a non-null salt_rank — the universal
        default-form intent that applies to any salt (mineral or drug). The
        build's coverage gate guarantees it. `elemental_fraction` is a
        mineral-only enrichment, decoupled from the salt concept: it is
        legitimately NULL for drug salts (Tianeptine sulfate, future benzofuran
        HCl/fumarate variants) and is range-checked separately where present."""
        rows = self.db.execute(
            "select s.canonical_name, d.salt_form from dose_ranges d "
            "join substances s on s.id=d.substance_id "
            "where d.salt_form is not null and d.salt_rank is null"
        ).fetchall()
        self.assertEqual(
            [(r["canonical_name"], r["salt_form"]) for r in rows],
            [],
            "salt-tagged dose rows missing rank",
        )

    def test_elemental_fraction_in_expected_range(self):
        """Elemental fractions are physical mass ratios in (0, 1) — sanity-check a
        couple of known values so a typo (e.g. 16 for 0.16) is caught."""
        mg_citrate = self.db.execute(
            "select elemental_fraction f from dose_ranges d "
            "join substances s on s.id=d.substance_id "
            "where s.canonical_name='Magnesium' and d.salt_form='Citrate'"
        ).fetchone()["f"]
        self.assertAlmostEqual(mg_citrate, 0.16, places=2)
        # Lithium carbonate ships no dose row (prescription-only), so the range
        # invariant below carries the rest of the check.
        for r in self.db.execute(
            "select elemental_fraction f from dose_ranges where elemental_fraction is not null"
        ):
            self.assertTrue(0.0 < r["f"] < 1.0, f"elemental fraction out of range: {r['f']}")

    def test_salt_supplement_acute_durations_removed(self):
        """The audit drops the salt-tagged acute durations on Mg/Li supplements
        (imperceptible curves) — none survive."""
        n = self.db.execute(
            "select count(*) c from durations d "
            "join substances s on s.id=d.substance_id "
            "where s.canonical_name in ('Magnesium','Lithium') and d.salt_form is not null"
        ).fetchone()["c"]
        self.assertEqual(n, 0, "salt-tagged Mg/Li acute durations should have been removed")

    def test_lithium_ships_no_dose_ladder(self):
        """Lithium is prescription-only with a narrow therapeutic index; it must
        carry no dose ladder, salt-tagged or otherwise. The salt exemption would
        otherwise keep one, so this guards against it."""
        n = self.db.execute(
            "select count(*) from dose_ranges d join substances s on s.id=d.substance_id "
            "where s.canonical_name='Lithium'"
        ).fetchone()[0]
        self.assertEqual(n, 0, "Lithium must ship no dose ladder")

    def test_salt_dose_values_unchanged(self):
        """The metadata/audit passes must not perturb any salt dose value the app
        tests pin (SaltFormTests). Lock the common ranges here too."""
        expected = {
            ("Magnesium", "Citrate"): (400.0, 600.0),
            ("Magnesium", "Glycinate"): (200.0, 400.0),
            ("Magnesium", "L-Threonate"): (1500.0, 2000.0),
        }
        for (parent, salt), (lo, hi) in expected.items():
            row = self.db.execute(
                "select common_lower, common_upper from dose_ranges d "
                "join substances s on s.id=d.substance_id "
                "where s.canonical_name=? and d.salt_form=?",
                (parent, salt),
            ).fetchone()
            self.assertIsNotNone(row, f"{parent} {salt}: dose row missing")
            self.assertEqual((row["common_lower"], row["common_upper"]), (lo, hi))

    def test_dose_less_stubs_flagged_consistently(self):
        """is_stub == 1 exactly when a substance has zero dose, duration,
        protocol, half-life, AND binding rows — a genuinely bare catalog entry.
        Half-life and receptor pharmacology keep a prescription drug (whose
        therapeutic dose was correctly stripped) out of the stub set, so it does
        not read as 'Limited data'. There is at least one true stub."""
        # The five tables whose presence makes a substance NOT a stub — must match
        # flag_dose_less_stubs() in sqlite.py.
        has_data = (
            " exists(select 1 from dose_ranges where substance_id=s.id)"
            " or exists(select 1 from durations where substance_id=s.id)"
            " or exists(select 1 from protocol_dosing where substance_id=s.id)"
            " or exists(select 1 from half_lives where substance_id=s.id)"
            " or exists(select 1 from bindings where substance_id=s.id)"
        )
        flagged = self.db.execute("select count(*) c from substances where is_stub=1").fetchone()[
            "c"
        ]
        self.assertGreater(flagged, 0, "expected some bare catalog stubs")
        # Every flagged row genuinely has none of that data.
        leaks = self.db.execute(
            f"select count(*) c from substances s where s.is_stub=1 and ({has_data})"
        ).fetchone()["c"]
        self.assertEqual(leaks, 0, "is_stub set on a substance that carries real data")
        # And no unflagged row is genuinely bare.
        missed = self.db.execute(
            f"select count(*) c from substances s where s.is_stub=0 and not ({has_data})"
        ).fetchone()["c"]
        self.assertEqual(missed, 0, "bare substance not flagged is_stub")

    def test_inchikey_false_merges_stay_split(self):
        """The four known InChIKey-collision pairs (#8) must remain DISTINCT rows
        after the do-not-merge guard."""
        for a, b in (
            ("Methylone", "Cyclobenzaprine"),
            ("Cannabis", "THC"),
            ("CBC", "CBG"),
            ("3-MMC", "Myristicin"),
        ):
            ra = self.db.execute(
                "select id from substances where canonical_name=?", (a,)
            ).fetchone()
            rb = self.db.execute(
                "select id from substances where canonical_name=?", (b,)
            ).fetchone()
            self.assertIsNotNone(ra, f"{a} missing")
            self.assertIsNotNone(rb, f"{b} missing")
            self.assertNotEqual(ra["id"], rb["id"], f"{a} and {b} wrongly merged")

    def test_no_intra_substance_duplicate_aliases(self):
        """A substance must not carry the same alias twice (case/salt variants);
        the alias-level dedup collapses them."""
        n = self.db.execute(
            "select count(*) c from (select 1 from aliases group by substance_id, alias_normalized having count(*)>1)"
        ).fetchone()["c"]
        self.assertEqual(n, 0, f"{n} substances carry case/salt-duplicate aliases")

    def test_stereoisomers_folded_into_parent(self):
        """Curated enantiomers fold INTO their racemic parent as the isomer form.
        The variant survives as a searchable alias of the parent, and where it
        carried its own dose ladder the parent has isomer-tagged dose rows, so
        per-enantiomer dosing is preserved."""
        for parent, variant, code, has_dose in [
            ("Methylphenidate", "Dexmethylphenidate", "D", True),
            ("Amphetamine", "Dextroamphetamine", "D", True),
            ("Modafinil", "Armodafinil", "R", True),
            ("Citalopram", "Escitalopram", "S", False),  # no per-enantiomer ladder
        ]:
            pr = self.db.execute(
                "select id from substances where lower(canonical_name)=lower(?)", (parent,)
            ).fetchone()
            self.assertIsNotNone(pr, f"{parent} missing")
            vr = self.db.execute(
                "select id from substances where lower(canonical_name)=lower(?)", (variant,)
            ).fetchone()
            self.assertIsNone(vr, f"{variant} should be folded into {parent}, not standalone")
            al = self.db.execute(
                "select 1 from aliases where substance_id=? and lower(alias)=lower(?)",
                (pr["id"], variant),
            ).fetchone()
            self.assertIsNotNone(al, f"{variant} should survive as an alias of {parent}")
            if has_dose:
                n = self.db.execute(
                    "select count(*) c from dose_ranges where substance_id=? and isomer=?",
                    (pr["id"], code),
                ).fetchone()["c"]
                self.assertGreater(
                    n, 0, f"{parent} should carry isomer={code} dose rows from {variant}"
                )

    def test_substance_forms_enumerate_isomers(self):
        """substance_forms enumerates one row per known (uid, stereo, salt, release)
        with a composed PSID + display title. Methylphenidate → base + Focalin's
        D-form; Ketamine → base + Esketamine (S) + Arketamine (R). The base form is
        marked default. Even dose-less folded enantiomers (Dextromethamphetamine)
        get an identity + title row so a logged form can be displayed."""
        # Keyed by the table's full PK — (stereo, salt, release) — because release
        # is populated, so Methylphenidate has both a base and an XR form.
        forms = {
            (r["stereo"], r["salt"], r["release"]): dict(r)
            for r in self.db.execute(
                "SELECT f.stereo, f.salt, f.release, f.display_name, f.is_default, f.psid "
                "FROM substance_forms f JOIN substances s ON s.id=f.substance_id "
                "WHERE s.canonical_name='Methylphenidate'"
            )
        }
        self.assertEqual(forms[("0", "0", "0")]["display_name"], "Methylphenidate")
        self.assertEqual(forms[("0", "0", "0")]["is_default"], 1)
        self.assertEqual(forms[("D", "0", "0")]["display_name"], "Dexmethylphenidate")

        ket = {
            r["display_name"]
            for r in self.db.execute(
                "SELECT f.display_name FROM substance_forms f JOIN substances s "
                "ON s.id=f.substance_id WHERE s.canonical_name='Ketamine'"
            )
        }
        self.assertSetEqual(ket, {"Ketamine", "Esketamine", "Arketamine"})

        # Dose-less enantiomer still gets an identity + title (from annotated alias).
        meth = {
            r["display_name"]
            for r in self.db.execute(
                "SELECT f.display_name FROM substance_forms f JOIN substances s "
                "ON s.id=f.substance_id WHERE s.canonical_name='Methamphetamine'"
            )
        }
        self.assertIn("Dextromethamphetamine", meth)

    def test_every_substance_form_psid_is_check_valid(self):
        """Every substance_forms.psid round-trips: it parses, its check char
        verifies, and the parsed facets equal the stored codes — the guarantee that
        a facet-bearing PSID (deep link / export) fails fast if mistyped rather than
        resolving to a different valid form (closes spec Deferred #1)."""
        bad = []
        for r in self.db.execute("SELECT psid, stereo, salt, release FROM substance_forms"):
            parsed = psid.parse(r["psid"])
            if not parsed or (parsed["stereo"], parsed["salt"], parsed["release"]) != (
                r["stereo"],
                r["salt"],
                r["release"],
            ):
                bad.append(r["psid"])
        self.assertEqual(bad, [], f"{len(bad)} substance_forms PSIDs failed round-trip: {bad[:5]}")

    def test_every_substance_form_psid_is_unique(self):
        """A PSID names one form. Co-familied rows share a FAMILY, so the facets
        are what keep them apart — Etiracetam is `-0-0-0-`, Levetiracetam `-S-0-0-`."""
        shared = self.db.execute(
            "SELECT psid FROM substance_forms GROUP BY psid HAVING count(*) > 1"
        ).fetchall()
        self.assertEqual([r["psid"] for r in shared], [])
        forms = dict(
            self.db.execute(
                "SELECT s.canonical_name, sf.stereo FROM substance_forms sf "
                "JOIN substances s ON s.id = sf.substance_id "
                "WHERE sf.is_default = 1 AND s.canonical_name IN ('Etiracetam', 'Levetiracetam')"
            ).fetchall()
        )
        self.assertEqual(forms, {"Etiracetam": "0", "Levetiracetam": "S"})

    def test_one_row_per_source_and_form(self):
        """A source states one ladder, one window and one value per phase for each
        form of a route. NULL salt/isomer is the base form and counts as a value,
        or the resolvers' source ranking has nothing to break the tie with."""
        keys = {
            "dose_ranges": "substance_id, route, source_id",
            "durations": "substance_id, route, source_id, phase",
            "durations_of_action": "substance_id, route, source_id",
            "protocol_dosing": "substance_id, route, source_id",
        }
        for table, key in keys.items():
            groups = self.db.execute(
                f"SELECT count(*) FROM (SELECT 1 FROM {table} "
                f"GROUP BY {key}, ifnull(salt_form, ''), ifnull(isomer, '') "
                "HAVING count(*) > 1)"
            ).fetchone()[0]
            self.assertEqual(groups, 0, table)

    def test_isomer_brand_aliases_carry_facet(self):
        """The migration's name→form resolver: an enantiomer brand/name alias is
        annotated with its isomer facet on the parent, so a logged "Focalin" or
        "Spravato" recovers isomer='D'/'S' rather than resolving form-blind."""
        for alias, parent, code in [
            ("Focalin", "Methylphenidate", "D"),
            ("Spravato", "Ketamine", "S"),
            ("Armodafinil", "Modafinil", "R"),
            ("Dexmethylphenidate", "Methylphenidate", "D"),
        ]:
            rows = self.db.execute(
                "SELECT s.canonical_name, a.isomer FROM aliases a "
                "JOIN substances s ON s.id=a.substance_id WHERE lower(a.alias)=lower(?) "
                "ORDER BY a.rowid",
                (alias,),
            ).fetchall()
            self.assertTrue(rows, f"{alias} alias missing")
            self.assertEqual(
                [r["canonical_name"] for r in rows], [parent], f"{alias} resolves elsewhere too"
            )
            self.assertEqual(rows[0]["isomer"], code, f"{alias} missing isomer facet {code}")

    def test_release_brand_aliases_carry_facet(self):
        """Stage B's name→form resolver: a release-form brand is annotated with its
        release facet on the parent, so a logged "Concerta" recovers 'XR'. Covers
        both detection routes — the token-bearing names the regex reads
        ("Adderall XR") and the tokenless brands only curation knows ("Concerta")."""
        for alias, parent, code in [
            ("Concerta", "Methylphenidate", "XR"),  # curated: no token in the name
            ("Ritalin LA", "Methylphenidate", "XR"),  # detected: trailing token
            ("Adderall XR", "Amphetamine", "XR"),
            ("Adderall IR", "Amphetamine", "IR"),
            ("Morphine Sulfate Extended-release", "Morphine", "XR"),  # detected: phrase
            ("Kapvay", "Clonidine", "XR"),
            ("Vivitrol", "Naltrexone", "DEP"),
            ("Invega Sustenna", "Paliperidone", "DEP"),
            ("Invega", "Paliperidone", "XR"),  # oral ER, NOT the depot sibling
        ]:
            rows = self.db.execute(
                "SELECT s.canonical_name, a.release_form FROM aliases a "
                "JOIN substances s ON s.id=a.substance_id WHERE lower(a.alias)=lower(?) "
                "ORDER BY a.rowid",
                (alias,),
            ).fetchall()
            self.assertTrue(rows, f"{alias} alias missing")
            self.assertEqual(
                [r["canonical_name"] for r in rows], [parent], f"{alias} resolves elsewhere too"
            )
            self.assertEqual(rows[0]["release_form"], code, f"{alias} missing release facet {code}")

    def test_release_facet_not_claimed_for_non_release_forms(self):
        """The negative half — asserting a form the name never claimed is the way
        this feature does damage. A bare base brand is the unspecified form (not
        "IR"); a prodrug's long duration comes from metabolism, not a formulation;
        and a patch is the *route* axis, so tagging it here would conflate two
        orthogonal axes."""
        for alias in [
            "Adderall",  # base brand — the unspecified form, sibling of Adderall XR/IR
            "Ritalin",
            "Vyvanse",  # prodrug, not a release form
            "Daytrana",  # transdermal patch — route axis, not release
            "Suboxone",  # combination product
        ]:
            rows = self.db.execute(
                "SELECT a.release_form FROM aliases a WHERE lower(a.alias)=lower(?)", (alias,)
            ).fetchall()
            self.assertTrue(rows, f"{alias} alias missing")
            for r in rows:
                self.assertIsNone(r["release_form"], f"{alias} wrongly tagged {r['release_form']}")

    def test_cross_axis_alias_carries_both_facets(self):
        """Focalin XR is the D-enantiomer *and* extended-release. The isomer pass
        matches "focalin" exactly, so it never sees "focalin xr" — without the
        release-stripped fallback this alias would be tagged XR-but-racemic, which
        asserts the wrong drug. Both axes must land, and compose into one title."""
        for alias in ("Focalin XR", "Dexmethylphenidate Hydrochloride Extended-release"):
            r = self.db.execute(
                "SELECT s.canonical_name, a.isomer, a.release_form FROM aliases a "
                "JOIN substances s ON s.id=a.substance_id WHERE lower(a.alias)=lower(?)",
                (alias,),
            ).fetchone()
            self.assertIsNotNone(r, f"{alias} alias missing")
            self.assertEqual(r["canonical_name"], "Methylphenidate")
            self.assertEqual(r["isomer"], "D", f"{alias} lost its isomer facet")
            self.assertEqual(r["release_form"], "XR")

        title = self.db.execute(
            "SELECT f.display_name FROM substance_forms f JOIN substances s "
            "ON s.id=f.substance_id WHERE s.canonical_name='Methylphenidate' "
            "AND f.stereo='D' AND f.salt='0' AND f.release='XR'"
        ).fetchone()
        self.assertIsNotNone(title, "no (D, XR) form enumerated for Methylphenidate")
        self.assertEqual(title["display_name"], "Dexmethylphenidate XR")

    def test_substance_forms_enumerate_release_forms(self):
        """A release-bearing alias spawns its own identity + title row, so a logged
        brand can be titled from its resolved form. Release rows are never default —
        the unspecified form is."""
        forms = {
            (r["stereo"], r["release"]): dict(r)
            for r in self.db.execute(
                "SELECT f.stereo, f.release, f.display_name, f.is_default "
                "FROM substance_forms f JOIN substances s ON s.id=f.substance_id "
                "WHERE s.canonical_name='Methylphenidate' AND f.salt='0'"
            )
        }
        self.assertEqual(forms[("0", "XR")]["display_name"], "Methylphenidate XR")
        self.assertEqual(forms[("0", "XR")]["is_default"], 0)
        self.assertEqual(forms[("0", "0")]["is_default"], 1)
        # `titleSuffix` exists so a code that doesn't read as a suffix gets prose.
        depot = self.db.execute(
            "SELECT f.display_name FROM substance_forms f JOIN substances s "
            "ON s.id=f.substance_id WHERE s.canonical_name='Naltrexone' AND f.release='DEP'"
        ).fetchone()
        self.assertEqual(depot["display_name"], "Naltrexone Depot")

    def test_release_codes_are_psid_encodable(self):
        """Every stored release code must ride the PSID <release> field (radix-36,
        never the '0' unspecified sentinel) — otherwise a facet-bearing PSID can't
        be composed at all. Guards a new curated code from shipping un-encodable."""
        codes = {
            r["release_form"]
            for r in self.db.execute(
                "SELECT DISTINCT release_form FROM aliases WHERE release_form IS NOT NULL"
            )
        }
        self.assertTrue(codes, "no release facets annotated at all")
        for code in codes:
            self.assertRegex(code, r"^[0-9A-Z]+$", f"release code {code!r} is not radix-36")
            self.assertNotEqual(code, "0", "release code collides with the unspecified sentinel")

    def test_unmerged_duplicate_debt_bounded(self):
        """Tracks the safe-baseline duplicate debt: data-poor records whose
        canonical name is another substance's alias but which lack the InChIKey
        confirmation required to merge them safely (auto-merge needs positive
        structural proof, since distinct drugs sometimes cross-list each other —
        loratadine↔fexofenadine). Bounded so a real dedup REGRESSION (which would
        spike this into the hundreds) is caught; the residual ~50 are obscure RC
        abbreviation/salt variants awaiting InChIKey backfill or curated remap."""
        n = self.db.execute("""
            select count(*) c from substances s
            join aliases a on a.alias_normalized = s.normalized_name and a.substance_id != s.id
            where not exists (select 1 from dose_ranges  d where d.substance_id=s.id)
              and not exists (select 1 from durations    d where d.substance_id=s.id)
              and not exists (select 1 from bindings     d where d.substance_id=s.id)
              and not exists (select 1 from effects      d where d.substance_id=s.id)
        """).fetchone()["c"]
        self.assertLess(n, 75, f"unmerged duplicate debt spiked to {n} — dedup likely regressed")

    # ---- curated overrides folded into per-substance files ----
    #
    # display-name / popularity / category / CJK aliases / dose overrides live on
    # each compound's own data/curated/substances/<slug>.json. These
    # tests assert every folded override still resolves in the built DB — turning
    # a silent "override points at a renamed/merged canonical" rot into a failure.

    @staticmethod
    def _curated_entries():
        import json

        d = _REPO / "data/curated/substances"
        return [json.loads(fp.read_text()) for fp in sorted(d.glob("*.json"))]

    def test_curated_display_names_resolve(self):
        entries = [
            e
            for e in self._curated_entries()
            if e.get("displayName") and not is_chemistry_noise(e["name"])
        ]
        self.assertGreater(len(entries), 0, "no curated displayName overrides found")
        for e in entries:
            sid = self._resolve_sid(e["name"])
            self.assertIsNotNone(sid, f"displayName target {e['name']!r} no longer exists")
            row = self.db.execute(
                "select display_name from substances where id=?", (sid,)
            ).fetchone()
            self.assertEqual(
                row and row["display_name"],
                e["displayName"],
                f"display_name for {e['name']!r} not applied",
            )

    def test_popularity_from_wikipedia_snapshot(self):
        # Popularity comes from the reproducible Wikipedia-pageviews snapshot
        # (apply_wikipedia_popularity), which outranks hand-set curated values.
        snap_path = _REPO / "data/sources/wikipedia-popularity.json"
        if not snap_path.exists():
            self.skipTest("no wikipedia-popularity snapshot")
        snap = __import__("json").loads(snap_path.read_text())
        # every popularity is in range
        for row in self.db.execute("select popularity from substances"):
            self.assertTrue(
                0.0 <= row["popularity"] <= 1.0, f"popularity out of [0,1]: {row['popularity']}"
            )
        # a mapped substance carries its snapshot score
        sid = self._resolve_sid("MDMA")
        self.assertIsNotNone(sid)
        pop = self.db.execute("select popularity from substances where id=?", (sid,)).fetchone()[
            "popularity"
        ]
        self.assertAlmostEqual(pop, float(snap["MDMA"]["score"]), places=4)

    def test_recognizable_outranks_obscure_rc(self):
        # The regression that motivated the reproducible signal: a recognizable
        # benzofuran must sort above an obscure RC, not below it alphabetically.
        def pop(name):
            sid = self._resolve_sid(name)
            if sid is None:
                return None
            return self.db.execute(
                "select popularity from substances where id=?", (sid,)
            ).fetchone()["popularity"]

        apb, obscure = pop("6-APB"), pop("2-Bromo-4,5-MDMA")
        if apb is None or obscure is None:
            self.skipTest("benchmark substances absent")
        self.assertGreater(apb, obscure, "6-APB should outrank 2-Bromo-4,5-MDMA by popularity")

    def test_curated_categories_resolve_and_are_valid_enums(self):
        # Skip chemistry-noise names (intentionally never ingested as substances).
        entries = [
            e
            for e in self._curated_entries()
            if e.get("category") and not is_chemistry_noise(e["name"])
        ]
        bad = {
            e["name"]: e["category"] for e in entries if e["category"] not in _mod._CATEGORY_ENUM
        }
        self.assertEqual(bad, {}, f"curated categories use non-enum values: {bad}")
        # Every curated category must win source-priority resolution (piru-curated
        # is priority 1). A miss means a dedup merge or normalization regression.
        misses = {}
        for e in entries:
            resolved = self._resolved_category(e["name"])
            if resolved != e["category"]:
                misses[e["name"]] = (resolved, e["category"])
        self.assertEqual(
            misses, {}, f"curated categories did not resolve (got, expected): {misses}"
        )

    def test_no_chemnoise_aliases_survive(self):
        """The post-dedup purge should leave zero IUPAC/salt-form chemistry-noise
        aliases in the shipped table (the Library alias subtitle stays clean).

        Exception: a salt-form variant name like "Tianeptine sulfate" is a real,
        searchable name when the substance genuinely ships that salt — those are
        deliberately protected, not noise. Salt and mineral are decoupled, so a
        substance carrying a `sulfate`/`hydrobromide` form keeps its qualified
        alias even though the bare suffix reads as chemnoise in isolation."""
        salt_forms: dict[str, set[str]] = {}
        for r in self.db.execute(
            "select s.canonical_name c, lower(d.salt_form) sf from dose_ranges d "
            "join substances s on s.id=d.substance_id where d.salt_form is not null"
        ):
            salt_forms.setdefault(r["c"], set()).add(r["sf"])
        survivors = []
        for r in self.db.execute(
            "select s.canonical_name c, a.alias al from aliases a "
            "join substances s on s.id=a.substance_id"
        ):
            al = r["al"]
            if not is_chemnoise_alias(al):
                continue
            if any(al.lower().rstrip().endswith(sf) for sf in salt_forms.get(r["c"], ())):
                continue  # legitimate "<substance> <salt-form>" variant name
            survivors.append(al)
        self.assertEqual(survivors, [], f"chemnoise aliases survived the purge: {survivors[:10]}")

    def test_localized_names_are_unique_titles(self):
        """A localized name is a title, so two substances sharing one in a
        language are two indistinguishable Library rows — and one that equals
        another substance's canonical name collides with that row too."""
        shared = self.db.execute(
            "select lang, name_normalized from localized_names "
            "group by lang, name_normalized having count(*) > 1"
        ).fetchall()
        self.assertEqual([tuple(r) for r in shared], [], "substances sharing a localized name")
        clashes = self.db.execute(
            "select l.lang, l.name, s.canonical_name from localized_names l "
            "join substances s on lower(s.canonical_name) = lower(l.name) "
            "and s.id != l.substance_id"
        ).fetchall()
        self.assertEqual(
            [tuple(r) for r in clashes], [], "localized names equal to another canonical"
        )

    def test_every_shipped_smiles_parses(self):
        """A SMILES that RDKit cannot parse is not a weaker structure — it is no
        structure at all, and it fails silently everywhere: no molecule shape is
        drawn, the structural-duplicate pass can't key off it, and formula/mass
        reconciliation has nothing to check. Berberine shipped for months with
        the isoquinolinium nitrogen written as an aliphatic `[N+]` inside an
        aromatic ring system — 1 row out of 958, and every consumer degraded
        quietly rather than complaining. reject_unparseable_smiles() nulls these
        at build; this asserts none reached the artifact."""
        try:
            from rdkit import Chem, RDLogger
        except ImportError:
            self.skipTest("rdkit unavailable")
        RDLogger.DisableLog("rdApp.*")
        bad = []
        for r in self.db.execute(
            "select canonical_name c, smiles from substances "
            "where smiles is not null and smiles <> ''"
        ):
            try:
                mol = Chem.MolFromSmiles(r["smiles"])
            except Exception:
                mol = None
            if mol is None:
                bad.append((r["c"], r["smiles"]))
        self.assertEqual(bad, [], f"unparseable SMILES shipped: {bad}")


_vspec = importlib.util.spec_from_file_location(
    "validate_curated", Path(__file__).resolve().parent.parent / "validate_curated.py"
)
_vmod = importlib.util.module_from_spec(_vspec)
_vspec.loader.exec_module(_vmod)


class TestCuratedSlugify(unittest.TestCase):
    """slugify is the canonical filename ↔ name mapping. Drift here means files
    become unfindable by name and re-splitting silently creates duplicates."""

    def test_basic(self):
        self.assertEqual(_vmod.slugify("Semaglutide"), "semaglutide")
        self.assertEqual(_vmod.slugify("2C-B"), "2c-b")
        self.assertEqual(_vmod.slugify("BPC-157"), "bpc-157")
        self.assertEqual(_vmod.slugify("GHK-Cu"), "ghk-cu")

    def test_greek_and_symbols(self):
        self.assertEqual(_vmod.slugify("α-PiHP"), "alpha-pihp")
        self.assertEqual(_vmod.slugify("BPC-157 + TB-500"), "bpc-157-plus-tb-500")
        self.assertEqual(_vmod.slugify("μ-opioid"), "mu-opioid")

    def test_distinct_greek_no_collision(self):
        # The whole point: α-PVP and PVP must not collapse to the same slug.
        self.assertNotEqual(_vmod.slugify("α-PVP"), _vmod.slugify("PVP"))


class TestCuratedFilesValid(unittest.TestCase):
    """The shipped curated dir must pass the enforced validator with zero errors.
    This is the build/CI gate — a malformed file would otherwise only surface as
    missing/merged data after a full rebuild."""

    def test_no_validation_errors(self):
        errors, _warnings = _vmod.validate_dir()
        self.assertEqual(
            errors, [], "curated files have validation errors:\n  " + "\n  ".join(errors)
        )


class TestCuratedValidatorCatchesBadData(unittest.TestCase):
    """Synthetic edge cases — prove the validator actually flags each silent-
    failure mode (testing the safety net itself). Each writes one bad file to a
    temp dir and asserts a matching error is raised."""

    def _check(self, entry, fname="x.json"):
        import json
        import tempfile

        d = Path(tempfile.mkdtemp())
        (d / fname).write_text(json.dumps(entry))
        return _vmod.validate_dir(d)[0]

    _base = {
        "name": "Foo",
        "aliases": [],
        "category": "Stimulant",
        "defaultRoute": "oral",
        "routes": [{"route": "oral", "unit": "mg", "doses": {}}],
    }

    def test_bad_category(self):
        e = dict(self._base, category="Wonderdrug")
        self.assertTrue(any("bad category" in x for x in self._check(e, "foo.json")))

    def test_bad_route(self):
        e = dict(self._base, routes=[{"route": "telepathy", "unit": "mg", "doses": {}}])
        self.assertTrue(any("bad route" in x for x in self._check(e, "foo.json")))

    def test_inverted_dose_range(self):
        e = dict(
            self._base,
            routes=[
                {"route": "oral", "unit": "mg", "doses": {"common": {"lower": 50, "upper": 10}}}
            ],
        )
        self.assertTrue(any("lower > upper" in x for x in self._check(e, "foo.json")))

    def test_protocol_without_frequency(self):
        e = dict(
            self._base,
            routes=[
                {"route": "oral", "unit": "mg", "doses": {}, "protocolDosing": {"lowAmount": 10}}
            ],
        )
        self.assertTrue(any("no 'frequency'" in x for x in self._check(e, "foo.json")))

    def test_bad_binding_affinity(self):
        e = dict(
            self._base,
            mechanismOfAction={
                "summary": "s",
                "description": "d",
                "references": [],
                "bindings": [{"target": "DAT", "action": "reuptakeInhibitor", "affinity": 5}],
            },
        )
        self.assertTrue(any("affinity must be" in x for x in self._check(e, "foo.json")))

    def test_filename_slug_mismatch(self):
        # File named wrong.json but name "Foo" → slug "foo": must flag drift.
        self.assertTrue(
            any("does not match slugify" in x for x in self._check(self._base, "wrong.json"))
        )

    def test_invalid_json(self):
        import tempfile

        d = Path(tempfile.mkdtemp())
        (d / "broken.json").write_text("{not valid json")
        self.assertTrue(any("invalid JSON" in x for x in _vmod.validate_dir(d)[0]))

    def test_duplicate_compound_across_files(self):
        import json
        import tempfile

        d = Path(tempfile.mkdtemp())
        (d / "foo.json").write_text(json.dumps(self._base))
        # Same compound, different file (e.g. "Foo" vs "foo "): normalized collision.
        (d / "foo-2.json").write_text(json.dumps(dict(self._base, name="foo ")))
        errs = _vmod.validate_dir(d)[0]
        self.assertTrue(any("duplicate compound" in x for x in errs))

    def test_empty_route_source_rejected(self):
        e = dict(self._base, routes=[{"route": "oral", "unit": "mg", "doses": {}, "source": ""}])
        self.assertTrue(any("route 'source'" in x for x in self._check(e, "foo.json")))

    def test_empty_halflife_source_rejected(self):
        e = dict(self._base, halfLifeSource="")
        self.assertTrue(any("halfLifeSource" in x for x in self._check(e, "foo.json")))

    def test_description_references_need_references_and_a_description(self):
        empty = dict(self._base, description="Foo is a stimulant.", descriptionReferences=[])
        self.assertTrue(any("descriptionReferences" in x for x in self._check(empty, "foo.json")))
        orphan = dict(self._base, descriptionReferences=["doi:10.1000/foo"])
        self.assertTrue(any("no `description`" in x for x in self._check(orphan, "foo.json")))

    def test_missing_provenance_is_advisory_only(self):
        # A dosed compound with no references → warning, not error (norm-setting).
        e = dict(
            self._base,
            routes=[
                {"route": "oral", "unit": "mg", "doses": {"common": {"lower": 10, "upper": 20}}}
            ],
        )
        errs, warns = _vmod.validate_dir(self._mkdir(e, "foo.json"))
        self.assertEqual(errs, [])
        self.assertTrue(any("no references" in w for w in warns))

    def _mkdir(self, entry, fname):
        import json
        import tempfile

        d = Path(tempfile.mkdtemp())
        (d / fname).write_text(json.dumps(entry))
        return d

    def test_override_only_file_is_valid(self):
        # A scraped-substance override: just a name + popularity, no full definition.
        e = {"name": "Cocaine", "popularity": 0.95}
        self.assertEqual(self._check(e, "cocaine.json"), [])

    def test_display_name_only_override_valid(self):
        e = {"name": "AMT", "displayName": "AMT"}
        self.assertEqual(self._check(e, "amt.json"), [])

    def test_popularity_out_of_range_rejected(self):
        for bad in (1.5, -0.1, "high"):
            e = {"name": "Foo", "popularity": bad}
            self.assertTrue(
                any("popularity must be" in x for x in self._check(e, "foo.json")),
                f"should reject popularity={bad!r}",
            )

    def test_empty_display_name_rejected(self):
        e = {"name": "Foo", "displayName": "  "}
        self.assertTrue(any("displayName" in x for x in self._check(e, "foo.json")))


class TestCuratedDirIngest(unittest.TestCase):
    """The curated dir must be the single source of curated data in the built DB,
    and a known curated-only compound must be present (proves direct ingest ran)."""

    @classmethod
    def setUpClass(cls):
        p = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not p.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(p)
        cls.db.row_factory = sqlite3.Row

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, "db"):
            cls.db.close()

    def test_curated_only_compound_present(self):
        # Pynazolam exists only in the curated layer — its presence proves the
        # per-substance dir was ingested.
        row = self.db.execute(
            "select id from substances where canonical_name='Pynazolam'"
        ).fetchone()
        self.assertIsNotNone(row, "curated-only compound missing — curated dir not ingested")

    def test_deleted_obscure_entries_absent(self):
        for name in ("PiP-Tapentadol", "DPDMC", "DM-DED", "DMP"):
            row = self.db.execute(
                "select 1 from substances where canonical_name=?", (name,)
            ).fetchone()
            self.assertIsNone(row, f"{name} should have been removed from the curated set")

    def test_substance_level_references_ingested(self):
        """The curated `sources` array must land in substance_citations (it was
        silently dropped before Phase 2). A known curated compound carries refs."""
        n = self.db.execute("select count(*) c from substance_citations").fetchone()["c"]
        self.assertGreater(n, 0, "no substance-level references ingested")
        row = self.db.execute("""
            select count(*) c from substance_citations sc
            join substances s on s.id = sc.substance_id
            where s.canonical_name = 'Pynazolam'
        """).fetchone()
        self.assertGreater(row["c"], 0, "Pynazolam references not ingested")

    def test_free_text_reference_not_a_broken_url(self):
        """Free-text refs ('PubChem CID …') are stored in the url slot but must
        be distinguishable from real links — the app guards on the http scheme.
        Here we just assert such a row exists and is non-http (so the app renders
        it as text, not a dead link)."""
        rows = self.db.execute(
            "select url from citations where url like 'PubChem CID%' limit 1"
        ).fetchall()
        for r in rows:
            self.assertFalse(r["url"].startswith("http"))


class TestCanonicalSaltForm(unittest.TestCase):
    """The controlled salt-form vocabulary canonicaliser keeps the exact blessed
    spellings, trims/cases variants, and never drops an unknown tag."""

    def test_blessed_spellings_pass_through(self):
        for s in ("Citrate", "Glycinate", "L-Threonate", "Carbonate", "Orotate"):
            self.assertEqual(canonical_salt_form(s), s)

    def test_case_and_whitespace_canonicalised(self):
        self.assertEqual(canonical_salt_form("  glycinate "), "Glycinate")
        self.assertEqual(canonical_salt_form("CITRATE"), "Citrate")
        self.assertEqual(canonical_salt_form("threonate"), "L-Threonate")
        self.assertEqual(canonical_salt_form("bisglycinate"), "Glycinate")

    def test_idempotent(self):
        for s in ("glycinate", "L-Threonate", "  carbonate"):
            once = canonical_salt_form(s)
            self.assertEqual(canonical_salt_form(once), once)

    def test_unknown_passes_through_trimmed(self):
        self.assertEqual(canonical_salt_form("  Sulfate "), "Sulfate")

    def test_none_and_empty(self):
        self.assertIsNone(canonical_salt_form(None))
        self.assertIsNone(canonical_salt_form("   "))


class TestIsIdentifierCitation(unittest.TestCase):
    """The citation trim: identifiers and database landing pages are NOT
    literature and must be dropped; DOIs/PMIDs/real papers/Erowid books stay."""

    def _drop(self, ref: str) -> bool:
        return is_identifier_citation(*parse_reference(ref))

    def test_cas_label_dropped(self):
        self.assertTrue(self._drop("CAS 61-50-7"))

    def test_pubchem_cid_dropped(self):
        # parse_reference turns "PubChem CID 6089" into a pubchem URL.
        self.assertTrue(self._drop("PubChem CID 6089"))
        self.assertTrue(self._drop("https://pubchem.ncbi.nlm.nih.gov/compound/6089"))

    def test_wikidata_dropped(self):
        self.assertTrue(self._drop("Wikidata"))
        self.assertTrue(self._drop("https://www.wikidata.org/wiki/Q407217"))

    def test_database_landing_pages_dropped(self):
        self.assertTrue(self._drop("https://psychonautwiki.org/wiki/DMT"))
        self.assertTrue(self._drop("https://drugs.tripsit.me/DMT"))
        self.assertTrue(self._drop("https://github.com/TripSit/drugs"))
        self.assertTrue(self._drop("https://drug.community/drug/mdma"))

    def test_inchikey_unii_dropped(self):
        self.assertTrue(self._drop("InChIKey DMULVCHRPCFFGV-UHFFFAOYSA-N"))
        self.assertTrue(self._drop("UNII 9H762SAU03"))

    def test_doi_kept(self):
        self.assertFalse(self._drop("doi:10.1002/dta.1234"))
        self.assertFalse(self._drop("https://doi.org/10.1002/dta.1234"))

    def test_pmid_kept(self):
        self.assertFalse(self._drop("PMID 12345678"))

    def test_erowid_books_kept(self):
        self.assertFalse(
            self._drop("https://erowid.org/library/books_online/tihkal/tihkal06.shtml")
        )

    def test_real_paper_url_kept(self):
        self.assertFalse(self._drop("https://www.nature.com/articles/s41586-020-0000-0"))


class TestParseReferenceDOIExtraction(unittest.TestCase):
    """parse_reference must extract only the DOI token, never leak a trailing
    "(Author Year Journal)" label into the doi column — the bug that produced
    citations 1275/1289/1291 in the shipped DB (doi field containing a space
    and a parenthetical label)."""

    def test_doi_prefix_with_trailing_label_splits_doi_and_title(self):
        ref = (
            "doi:10.1016/j.phrs.2009.05.008 (Jo SH et al. — Promethazine "
            "directly blocks hERG K+ channel; Pharmacol Res 2009)"
        )
        doi, pmid, url, title = parse_reference(ref)
        self.assertEqual(doi, "10.1016/j.phrs.2009.05.008")
        self.assertIsNone(pmid)
        self.assertIsNone(url)
        self.assertEqual(
            title,
            "Jo SH et al. — Promethazine directly blocks hERG K+ channel; Pharmacol Res 2009",
        )
        self.assertNotIn(" ", doi)

    def test_bare_doi_with_trailing_label_splits_doi_and_title(self):
        ref = "10.1023/A:1015916423156 (Putcha L et al. — Pharm Res 1989)"
        doi, pmid, url, title = parse_reference(ref)
        self.assertEqual(doi, "10.1023/a:1015916423156")
        self.assertEqual(title, "Putcha L et al. — Pharm Res 1989")
        self.assertNotIn(" ", doi)
        self.assertNotIn("(", doi)

    def test_bare_doi_no_label(self):
        self.assertEqual(
            parse_reference("doi:10.1002/dta.1234"),
            ("10.1002/dta.1234", None, None, None),
        )

    def test_bare_doi_without_prefix_no_label(self):
        self.assertEqual(
            parse_reference("10.1016/s0014-2999(97)01116-3"),
            ("10.1016/s0014-2999(97)01116-3", None, None, None),
        )

    def test_doi_with_internal_parens_not_mistaken_for_a_label(self):
        # Elsevier/Wiley DOIs often contain balanced parens with no
        # whitespace before them — these must stay whole, not be truncated.
        ref = "10.1002/(sici)1099-081x(1998110)19:8<541::aid-bdd138>3.0.co;2-8"
        self.assertEqual(parse_reference(ref), (ref.lower(), None, None, None))

    def test_pmid_still_parses(self):
        self.assertEqual(parse_reference("PMID 12345678"), (None, 12345678, None, None))
        self.assertEqual(parse_reference("pmid:12345678"), (None, 12345678, None, None))

    def test_pmid_with_trailing_or_leading_prose_extracts_pmid(self):
        self.assertEqual(
            parse_reference("pmid:9482876 (Tagawa et al., 2001; J Clin Pharmacol)"),
            (None, 9482876, None, "Tagawa et al., 2001; J Clin Pharmacol"),
        )
        self.assertEqual(
            parse_reference("PMID 40992254 (Forensic Sci Int 2025)"),
            (None, 40992254, None, "Forensic Sci Int 2025"),
        )
        doi, pmid, url, title = parse_reference(
            "Kreider RB et al. ISSN position stand: creatine. J Int Soc Sports Nutr 2017. PMID: 28615996"
        )
        self.assertIsNone(doi)
        self.assertEqual(pmid, 28615996)
        self.assertIsNone(url)
        self.assertIn("Kreider", title)

    def test_pmc_nbk_dailymed_setid_and_nct_normalize_to_urls(self):
        self.assertEqual(
            parse_reference("PMC11051472"),
            (None, None, "https://pmc.ncbi.nlm.nih.gov/articles/PMC11051472/", None),
        )
        self.assertEqual(
            parse_reference("pmc:7415729"),
            (None, None, "https://pmc.ncbi.nlm.nih.gov/articles/PMC7415729/", None),
        )
        self.assertEqual(
            parse_reference("pmc:PMC10893209 (Case series)"),
            (None, None, "https://pmc.ncbi.nlm.nih.gov/articles/PMC10893209/", "Case series"),
        )
        self.assertEqual(
            parse_reference("ncbi:books/NBK534844 (StatPearls)"),
            (None, None, "https://www.ncbi.nlm.nih.gov/books/NBK534844/", "StatPearls"),
        )
        self.assertEqual(
            parse_reference(
                "Vyvanse FDA label, section 12.3; DailyMed setid 704e4378-ca83-445c-8b45-3cfa51c1ecad"
            ),
            (
                None,
                None,
                "https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid=704e4378-ca83-445c-8b45-3cfa51c1ecad",
                "Vyvanse FDA label, section 12.3; DailyMed",
            ),
        )
        self.assertEqual(
            parse_reference("NCT02735629"),
            (None, None, "https://clinicaltrials.gov/study/NCT02735629", None),
        )


class TestDcSlugify(unittest.TestCase):
    """drug.community page-slug parity — must match the site's Kt() so deep
    links resolve."""

    def test_simple(self):
        self.assertEqual(dc_slugify("MDMA"), "mdma")

    def test_parenthetical_and_unicode(self):
        self.assertEqual(dc_slugify("2-Aminoindane (2-AI)"), "2-aminoindane-2-ai")
        self.assertEqual(
            dc_slugify("α-Pyrrolidinopentiophenone (α-PVP)"),
            "pyrrolidinopentiophenone-pvp",
        )

    def test_trim_and_collapse(self):
        self.assertEqual(dc_slugify("  1,4-BDO  "), "1-4-bdo")


class TestParseFormula(unittest.TestCase):
    def test_basic(self):
        self.assertEqual(parse_formula("C12H16N2"), {"C": 12, "H": 16, "N": 2})

    def test_two_letter_and_implicit_one(self):
        self.assertEqual(parse_formula("C10H14BrNO2"), {"C": 10, "H": 14, "Br": 1, "N": 1, "O": 2})

    def test_empty(self):
        self.assertIsNone(parse_formula(None))
        self.assertIsNone(parse_formula(""))


class TestIsCleanDesalt(unittest.TestCase):
    """The free base must be the salt minus a nitrogen-free counter-ion."""

    def test_hydrochloride(self):  # DMT·HCl → DMT
        self.assertTrue(is_clean_desalt("C12H16N2", "C12H17ClN2"))

    def test_sulfate_2to1(self):  # amphetamine sulfate (2 base : 1 H2SO4)
        self.assertTrue(is_clean_desalt("C9H13N", "C18H28N2O4S"))

    def test_tartrate(self):  # LSD tartrate → LSD
        self.assertTrue(is_clean_desalt("C20H25N3O", "C24H31N3O7"))

    def test_structural_halogen_preserved(self):  # 2C-B·HCl → keeps Br, drops Cl
        self.assertTrue(is_clean_desalt("C10H14BrNO2", "C10H15BrClNO2"))

    def test_dual_chlorine(self):  # 2C-C: one ring Cl kept, salt Cl removed
        self.assertTrue(is_clean_desalt("C10H14ClNO2", "C10H15Cl2NO2"))

    def test_wrong_cid_nitrogen_loss(self):  # VIP CID → C32H44O7 (no N)
        self.assertFalse(is_clean_desalt("C32H44O7", "C147H237N43O43S"))

    def test_wrong_cid_foreign_element(self):  # methoxphenidine CID gains S, N
        self.assertFalse(is_clean_desalt("C13H11N5O4S", "C20H26ClNO"))

    def test_cation_not_desalt(self):  # synephrine(1+) gains an H, is a cation
        self.assertFalse(is_clean_desalt("C9H14NO2", "C9H13NO2"))

    def test_identical_is_not_a_change(self):
        self.assertFalse(is_clean_desalt("C10H15N", "C10H15N"))


class TestApplyPubchemFreebase(unittest.TestCase):
    def _db(self):
        con = sqlite3.connect(":memory:")
        con.execute(
            "CREATE TABLE substances(id INTEGER PRIMARY KEY, canonical_name TEXT, "
            "pubchem_cid INTEGER, formula TEXT, molecular_weight REAL, inchikey TEXT)"
        )
        con.executemany(
            "INSERT INTO substances(canonical_name, pubchem_cid, formula, molecular_weight, inchikey) VALUES (?,?,?,?,?)",
            [
                # InChIKey present → CID verified → PubChem authoritative:
                (
                    "DMT",
                    6089,
                    "C12H17ClN2",
                    224.73,
                    "DMULVCHRPCFFGV-UHFFFAOYSA-N",
                ),  # salt → free base
                (
                    "Ketamine",
                    3821,
                    "C13H16ClNO",
                    237.73,
                    "YQEZLKZALYSWHR-UHFFFAOYSA-N",
                ),  # same → untouched
                (
                    "Stale",
                    44349798,
                    "C14H21NO2S",
                    0.0,
                    "AAAAAAAAAAAAAA-UHFFFAOYSA-N",
                ),  # wrong stored → fixed
                ("Empty", 1614, None, None, "NGBBVGZWCFBOGO-UHFFFAOYSA-N"),  # null → filled
                # No InChIKey → unverifiable CID → conservative:
                ("SaltNoIK", 6090, "C12H17ClN2", 224.73, None),  # clean desalt → applied
                ("WrongNoIK", 6918155, "C147H237N43O43S", 3326.8, None),  # non-desalt → flagged
                ("EmptyNoIK", 999, None, None, None),  # null + no IK → left null
            ],
        )
        con.commit()
        return con

    def test_trusts_pubchem_when_inchikey_present(self):
        con = self._db()
        props = {
            "6089": {"formula": "C12H16N2", "molecular_weight": 188.27},
            "3821": {"formula": "C13H16ClNO", "molecular_weight": 237.73},
            "44349798": {"formula": "C14H23NO2S", "molecular_weight": 255.4},
            "1614": {"formula": "C10H13NO2", "molecular_weight": 179.22},
            "6090": {"formula": "C12H16N2", "molecular_weight": 188.27},
            "6918155": {"formula": "C32H44O7", "molecular_weight": 540.7},
            "999": {"formula": "C9H11NO2", "molecular_weight": 165.19},
        }
        stats = apply_pubchem_freebase(con, props)
        self.assertEqual(stats["trusted"], 3)  # DMT desalt, Stale fix, Empty fill
        self.assertEqual(stats["desalted"], 1)  # SaltNoIK
        self.assertEqual(len(stats["flagged"]), 1)  # WrongNoIK
        self.assertEqual(stats["unverified_no_formula"], 1)  # EmptyNoIK
        got = dict(con.execute("SELECT canonical_name, formula FROM substances").fetchall())
        self.assertEqual(got["DMT"], "C12H16N2")  # desalted (verified)
        self.assertEqual(got["Stale"], "C14H23NO2S")  # stale formula fixed (verified)
        self.assertEqual(got["Empty"], "C10H13NO2")  # filled (verified)
        self.assertEqual(got["SaltNoIK"], "C12H16N2")  # clean desalt (unverified path)
        self.assertEqual(got["WrongNoIK"], "C147H237N43O43S")  # kept (unverified non-desalt)
        self.assertIsNone(got["EmptyNoIK"])  # not filled (unverifiable)


class TestApplyWikipediaPopularity(unittest.TestCase):
    def test_sets_scores_and_leaves_unmapped(self):
        con = sqlite3.connect(":memory:")
        con.execute(
            "CREATE TABLE substances(id INTEGER PRIMARY KEY, canonical_name TEXT, popularity REAL DEFAULT 0)"
        )
        con.executemany(
            "INSERT INTO substances(canonical_name, popularity) VALUES (?,?)",
            [("MDMA", 0.5), ("6-APB", 0.0), ("ObscureRC", 0.0)],
        )
        con.commit()
        data = {"MDMA": {"score": 0.99}, "6-APB": {"score": 0.69}}  # ObscureRC absent
        n = apply_wikipedia_popularity(con, data)
        self.assertEqual(n, 2)
        got = dict(con.execute("SELECT canonical_name, popularity FROM substances").fetchall())
        self.assertAlmostEqual(got["MDMA"], 0.99)  # the snapshot outranks the hand value
        self.assertAlmostEqual(got["6-APB"], 0.69)  # benzofuran outranks the RC
        self.assertAlmostEqual(got["ObscureRC"], 0.0)  # unmapped stays 0


class TestDosageFormTag(unittest.TestCase):
    """is_dosage_form_tag drops FDA dosageForm strings dumped into tags while
    keeping real drug-class labels that happen to be comma-lists."""

    def test_drops_pure_form_lists(self):
        for tag in [
            "tablet",
            "capsule, tablet, solution",
            "tablet, chewable tablet, extended release tablet, capsule, solution, syrup",
            "cream, lotion, ointment",
            "injection pen, pre-filled syringe, cartridge for infusor",
            "dry powder inhaler (diskus, inhub, respiclick), metered dose inhaler (hfa)",
            "tablet, chewable tablet, orally disintegrating, capsule, solution, elixir",
        ]:
            self.assertTrue(is_dosage_form_tag(tag), tag)

    def test_keeps_drug_class_labels(self):
        for tag in [
            "calcium channel blocker, dihydropyridine",
            "stimulant",
            "ssri",
            "class:Pyrrolidinophenone cathinone stimulant",
            "FDA-black-box-pediatric-respiratory-depression",
        ]:
            self.assertFalse(is_dosage_form_tag(tag), tag)


class TestAliasCasingDeterminism(unittest.TestCase):
    """Two spellings that normalise identically but differ only in case must
    resolve to the same stored spelling regardless of insertion order. Set/dict
    iteration is hash-randomized per process, so a first-write-wins rule shipped
    nondeterministic casing ("Alpha-O" vs "alpha-O") across builds. The tiebreak
    keeps the lexicographically smaller (capitalised) form."""

    def _stored_aliases(self, order):
        db = sqlite3.connect(":memory:")
        db.executescript(_mod.SCHEMA_SQL)
        build = Builder(db)
        build.seed_sources()
        sid = build.upsert_substance("Mephedrone", source_slug="piru-curated")
        for a in order:
            build._add_alias(sid, a, "piru-curated")
        return [
            r[0]
            for r in db.execute("SELECT alias FROM aliases WHERE substance_id=?", (sid,)).fetchall()
        ]

    def test_winner_independent_of_insertion_order(self):
        forward = self._stored_aliases(["alpha-O", "Alpha-O"])
        reverse = self._stored_aliases(["Alpha-O", "alpha-O"])
        self.assertEqual(forward, reverse)
        self.assertEqual(forward, ["Alpha-O"])  # ASCII upper < lower

    def test_capitalised_form_preferred(self):
        self.assertEqual(self._stored_aliases(["indian pipe", "Indian Pipe"]), ["Indian Pipe"])
        self.assertEqual(self._stored_aliases(["Indian Pipe", "indian pipe"]), ["Indian Pipe"])


class TestProductReleaseAbsorptionHalfLife(unittest.TestCase):
    """A first-order release input may carry `absorption_half_life_min` in place of
    a Tmax, for an input slower than the parent's elimination (Azstarys's
    serdexmethylphenidate, converted in the gut). The build stores it and refuses it
    anywhere it cannot mean that."""

    def _build(self, products=None):
        db = sqlite3.connect(":memory:")
        db.row_factory = sqlite3.Row
        db.executescript(_mod.SCHEMA_SQL)
        build = Builder(db)
        build.seed_sources()
        build.upsert_substance("Methylphenidate", source_slug="piru-curated")
        if products is None:
            build.build_product_release()
        else:
            original = _mod.collision_registry.product_release_registry
            _mod.collision_registry.product_release_registry = lambda: products
            try:
                build.build_product_release()
            finally:
                _mod.collision_registry.product_release_registry = original
        return db

    @staticmethod
    def _product(*inputs):
        return [{"parent": "Methylphenidate", "product": "Test XR", "inputs": list(inputs)}]

    def test_curated_azstarys_is_thirty_immediate_seventy_slow(self):
        rows = list(
            self._build().execute(
                "select fraction, kind, tmax_min, absorption_half_life_min from product_release "
                "where product_normalized = 'azstarys' order by input_index"
            )
        )
        self.assertEqual([r["kind"] for r in rows], ["first_order", "first_order"])
        self.assertAlmostEqual(rows[0]["fraction"], 0.3)
        self.assertIsNone(rows[0]["tmax_min"])
        self.assertIsNone(rows[0]["absorption_half_life_min"])
        self.assertAlmostEqual(rows[1]["fraction"], 0.7)
        # Slower than methylphenidate's own ~3.5 h elimination: the flip-flop the
        # field exists for.
        self.assertGreater(rows[1]["absorption_half_life_min"], 210)

    def test_rejected_on_a_zero_order_input(self):
        with self.assertRaises(ValueError):
            self._build(
                self._product(
                    {
                        "fraction": 1,
                        "kind": "zero_order",
                        "duration_min": 420,
                        "absorption_half_life_min": 600,
                    }
                )
            )

    def test_rejected_beside_a_tmax(self):
        with self.assertRaises(ValueError):
            self._build(
                self._product(
                    {
                        "fraction": 1,
                        "kind": "first_order",
                        "tmax_min": 240,
                        "absorption_half_life_min": 600,
                    }
                )
            )

    def test_rejected_when_not_positive(self):
        with self.assertRaises(ValueError):
            self._build(
                self._product({"fraction": 1, "kind": "first_order", "absorption_half_life_min": 0})
            )


class TestProductRelativeBioavailability(unittest.TestCase):
    """A product may state how much of its labeled dose reaches plasma relative to
    the parent's plain oral form. The build stores it on each of the product's rows,
    defaults it to 1, and refuses a value with no quoted source."""

    _input = {"fraction": 1, "kind": "first_order", "tmax_min": None}

    def _build(self, products=None):
        db = sqlite3.connect(":memory:")
        db.row_factory = sqlite3.Row
        db.executescript(_mod.SCHEMA_SQL)
        build = Builder(db)
        build.seed_sources()
        build.upsert_substance("Methylphenidate", source_slug="piru-curated")
        original = _mod.collision_registry.product_release_registry
        if products is not None:
            _mod.collision_registry.product_release_registry = lambda: products
        try:
            build.build_product_release()
        finally:
            _mod.collision_registry.product_release_registry = original
        return db

    def _product(self, **fields):
        return [{"parent": "Methylphenidate", "product": "Test", "inputs": [self._input], **fields}]

    def _stored(self, db, product):
        return [
            r["relative_bioavailability"]
            for r in db.execute(
                "select relative_bioavailability from product_release where product_normalized = ?",
                (product,),
            )
        ]

    def test_curated_azstarys_reaches_plasma_at_three_quarters(self):
        self.assertEqual(self._stored(self._build(), "azstarys"), [0.75, 0.75])

    def test_a_product_without_one_is_stored_as_one(self):
        self.assertEqual(self._stored(self._build(), "concerta"), [1, 1])
        self.assertEqual(self._stored(self._build(self._product()), "test"), [1])

    def test_every_curated_value_quotes_its_source(self):
        for row in _mod.collision_registry.product_release_registry():
            if "relative_bioavailability" in row:
                self.assertTrue(row["sources"].get("relative_bioavailability"), row["product"])

    def test_rejected_without_a_quoted_source(self):
        with self.assertRaises(ValueError):
            self._build(self._product(relative_bioavailability=0.8))
        with self.assertRaises(ValueError):
            self._build(self._product(relative_bioavailability=0.8, sources={"fractions": "x"}))

    def test_rejected_outside_its_range(self):
        for value in (0, -0.2, 1.6):
            with self.assertRaises(ValueError):
                self._build(
                    self._product(
                        relative_bioavailability=value,
                        sources={"relative_bioavailability": "x"},
                    )
                )


class TestModelOverrideIsomerIngestion(unittest.TestCase):
    """`ingest_model_overrides` on a hand-built file: the isomers block, the alias
    targets, and the curation errors that stop the build."""

    def _ingest(self, doc):
        import tempfile

        db = sqlite3.connect(":memory:")
        db.row_factory = sqlite3.Row
        db.executescript(_mod.SCHEMA_SQL)
        build = Builder(db)
        build.seed_sources()
        build.upsert_substance("Methylphenidate", source_slug="piru-curated")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "model-overrides.json"
            path.write_text(json.dumps(doc))
            stats = build.ingest_model_overrides(path)
        return db, stats

    @staticmethod
    def _doc(isomers=None, inherits=None):
        override = {
            "substance": "Methylphenidate",
            "reference_dose_mg": 20,
            "freebase_fraction": 0.4,
            "vdf_l": 700,
            "koff": 8,
            "receptor_affinities": {"h1": 2.0},
        }
        if isomers is not None:
            override["isomers"] = isomers
        return {"overrides": {"methylphenidate": override}, "inherits": inherits or {}}

    def test_an_isomer_row_takes_the_parents_unset_columns(self):
        db, stats = self._ingest(self._doc(isomers={"D": {"freebase_fraction": 0.8}}))
        self.assertEqual(stats["overrides"], 1)
        self.assertEqual(stats["isomer_overrides"], 1)
        rows = {
            r["isomer"]: r
            for r in db.execute("SELECT * FROM model_overrides WHERE model_key = 'methylphenidate'")
        }
        self.assertEqual(set(rows), {"", "D"})
        self.assertAlmostEqual(rows[""]["freebase_fraction"], 0.4)
        self.assertAlmostEqual(rows["D"]["freebase_fraction"], 0.8)
        for column in ("reference_dose_mg", "vdf_l", "koff", "rec_h1", "substance_id"):
            self.assertEqual(rows["D"][column], rows[""][column], column)
        self.assertIsNone(rows["D"]["felt_half_life_minutes"])

    def test_an_alias_reaches_the_isomer_row_or_the_default(self):
        db, _stats = self._ingest(
            self._doc(
                isomers={"D": {"freebase_fraction": 0.8}},
                inherits={
                    "focalin": {"key": "methylphenidate", "isomer": "D"},
                    "ritalin": "methylphenidate",
                    "medikinet": {"key": "methylphenidate"},
                },
            )
        )
        edges = {
            r["alias_key"]: (r["canonical_key"], r["canonical_isomer"])
            for r in db.execute("SELECT * FROM model_alias")
        }
        self.assertEqual(
            edges,
            {
                "focalin": ("methylphenidate", "D"),
                "ritalin": ("methylphenidate", ""),
                "medikinet": ("methylphenidate", ""),
            },
        )

    def test_an_isomer_the_fold_family_lacks_stops_the_build(self):
        with self.assertRaises(SystemExit):
            self._ingest(self._doc(isomers={"L": {"freebase_fraction": 0.8}}))

    def test_an_isomer_field_the_table_lacks_stops_the_build(self):
        for own in ({"freebase_fractoin": 0.8}, {"substance": "Dexmethylphenidate"}):
            with self.assertRaises(SystemExit):
                self._ingest(self._doc(isomers={"D": own}))

    def test_an_isomer_code_in_another_case_stops_the_build(self):
        with self.assertRaises(SystemExit):
            self._ingest(self._doc(isomers={"d": {"freebase_fraction": 0.8}}))

    def test_an_isomers_receptor_constants_lie_over_the_parents(self):
        doc = self._doc(isomers={"D": {"receptor_affinities": {"a2": 5.0}}})
        db, _stats = self._ingest(doc)
        row = db.execute("SELECT rec_h1, rec_a2 FROM model_overrides WHERE isomer = 'D'").fetchone()
        self.assertEqual((row["rec_h1"], row["rec_a2"]), (2.0, 5.0))
        with self.assertRaises(SystemExit):
            self._ingest(self._doc(isomers={"D": {"receptor_affinities": {"h1": 2.0}}}))

    def test_an_isomer_that_changes_nothing_stops_the_build(self):
        with self.assertRaises(SystemExit):
            self._ingest(self._doc(isomers={"D": {"freebase_fraction": 0.4, "note": "same"}}))

    def test_an_alias_to_a_missing_isomer_row_stops_the_build(self):
        with self.assertRaises(SystemExit):
            self._ingest(self._doc(inherits={"focalin": {"key": "methylphenidate", "isomer": "D"}}))
        with self.assertRaises(SystemExit):
            self._ingest(self._doc(inherits={"focalin": "dexmethylphenidate"}))


class TestIsomerFoldVariantOnlyTags(unittest.TestCase):
    """A folded enantiomer's own standing stays off its racemic parent: Arketamine is
    a research chemical, so folding it must not list Ketamine under Research Chemicals.
    Tags that describe the shared molecule still move."""

    def _tags_after_drop(self, parent_tags, variant_tags):
        db = sqlite3.connect(":memory:")
        db.executescript(_mod.SCHEMA_SQL)
        build = Builder(db)
        build.seed_sources()
        parent = build.upsert_substance("Ketamine", source_slug="piru-curated")
        variant = build.upsert_substance("Arketamine", source_slug="piru-curated")
        for tag in parent_tags:
            build.add_tag(parent, "psychonautwiki", tag)
        for tag in variant_tags:
            build.add_tag(variant, "piru-curated", tag)
        build._drop_variant_only_tags(variant)
        build._merge_into(parent, variant, fold_aliases=True)
        return {
            r[0]
            for r in db.execute("SELECT tag FROM tags WHERE substance_id=?", (parent,)).fetchall()
        }

    def test_variant_standing_stays_off_the_parent(self):
        tags = self._tags_after_drop(
            ["NMDA-antagonist"],
            ["research-chemical", "arylcyclohexylamine"],
        )
        self.assertNotIn("research-chemical", tags)
        self.assertIn("arylcyclohexylamine", tags)

    def test_parent_keeps_its_own_research_chemical_tag(self):
        tags = self._tags_after_drop(["research-chemical"], ["research-chemical"])
        self.assertIn("research-chemical", tags)


class TestBuildMisconceptionsJSON(unittest.TestCase):
    """build_misconceptions_json transforms author-shape misconceptions into the
    iOS [MythBust] Codable JSON, parsing citation ref-strings via parse_reference."""

    def _one(self, raw):
        out = build_misconceptions_json(raw)
        return __import__("json").loads(out) if out else out

    def test_none_and_empty(self):
        self.assertIsNone(build_misconceptions_json(None))
        self.assertIsNone(build_misconceptions_json([]))
        self.assertIsNone(build_misconceptions_json("not a list"))

    def test_parses_citation_identifiers(self):
        raw = [
            {
                "claim": "C",
                "correction": "K",
                "citations": [
                    {"ref": "pmid:26073279", "role": "refutes", "note": "n"},
                    {"ref": "doi:10.1126/science.1074501", "role": "retractedSource"},
                    {"ref": "A free-text label"},
                ],
            }
        ]
        out = self._one(raw)
        cites = out[0]["citations"]
        self.assertEqual(cites[0]["citation"], {"pmid": 26073279})
        self.assertEqual(cites[0]["role"], "refutes")
        self.assertEqual(cites[0]["note"], "n")
        self.assertEqual(cites[1]["citation"], {"doi": "10.1126/science.1074501"})
        self.assertEqual(cites[1]["role"], "retractedSource")
        # A bare label with no id is kept in `url` (renders as non-tappable text).
        self.assertEqual(cites[2]["citation"], {"url": "A free-text label"})
        # Absent role defaults to refutes.
        self.assertEqual(cites[2]["role"], "refutes")

    def test_bad_role_falls_back_to_refutes(self):
        raw = [{"claim": "C", "correction": "K", "citations": [{"ref": "pmid:1", "role": "bogus"}]}]
        self.assertEqual(self._one(raw)[0]["citations"][0]["role"], "refutes")

    def test_uncited_myth_is_dropped(self):
        raw = [
            {"claim": "kept", "correction": "K", "citations": [{"ref": "pmid:1"}]},
            {"claim": "dropped", "correction": "K", "citations": []},
            {"claim": "also dropped", "correction": "K"},
        ]
        claims = [m["claim"] for m in self._one(raw)]
        self.assertEqual(claims, ["kept"])

    def test_myth_without_claim_or_correction_dropped(self):
        raw = [
            {"claim": "", "correction": "K", "citations": [{"ref": "pmid:1"}]},
            {"claim": "C", "correction": "  ", "citations": [{"ref": "pmid:1"}]},
        ]
        self.assertIsNone(build_misconceptions_json(raw))

    def test_pullquote_requires_text_and_attribution(self):
        good = [
            {
                "claim": "C",
                "correction": "K",
                "citations": [{"ref": "pmid:1"}],
                "pullQuote": {"text": "t", "attribution": "a"},
            }
        ]
        self.assertIn("pullQuote", self._one(good)[0])
        partial = [
            {
                "claim": "C",
                "correction": "K",
                "citations": [{"ref": "pmid:1"}],
                "pullQuote": {"text": "t", "attribution": ""},
            }
        ]
        self.assertNotIn("pullQuote", self._one(partial)[0])


class TestMisconceptionValidator(unittest.TestCase):
    """The curated validator enforces the authoring contract: every myth cites
    at least one source, roles are valid, and popularAliases are well-formed."""

    def _check(self, entry, fname="foo.json"):
        import json
        import tempfile

        d = Path(tempfile.mkdtemp())
        (d / fname).write_text(json.dumps(entry))
        return _vmod.validate_dir(d)[0]

    _base = {"name": "Foo", "aliases": [], "category": "Stimulant"}

    def test_uncited_myth_errors(self):
        e = dict(self._base, misconceptions=[{"claim": "c", "correction": "k", "citations": []}])
        self.assertTrue(any("at least one citation" in x for x in self._check(e)))

    def test_missing_citations_key_errors(self):
        e = dict(self._base, misconceptions=[{"claim": "c", "correction": "k"}])
        self.assertTrue(any("at least one citation" in x for x in self._check(e)))

    def test_bad_role_errors(self):
        e = dict(
            self._base,
            misconceptions=[
                {"claim": "c", "correction": "k", "citations": [{"ref": "pmid:1", "role": "nope"}]}
            ],
        )
        self.assertTrue(any("bad role" in x for x in self._check(e)))

    def test_empty_ref_errors(self):
        e = dict(
            self._base,
            misconceptions=[{"claim": "c", "correction": "k", "citations": [{"ref": "  "}]}],
        )
        self.assertTrue(any("non-empty 'ref'" in x for x in self._check(e)))

    def test_missing_claim_errors(self):
        e = dict(
            self._base,
            misconceptions=[{"correction": "k", "citations": [{"ref": "pmid:1"}]}],
        )
        self.assertTrue(any("non-empty 'claim'" in x for x in self._check(e)))

    def test_pullquote_needs_both_fields(self):
        e = dict(
            self._base,
            misconceptions=[
                {
                    "claim": "c",
                    "correction": "k",
                    "citations": [{"ref": "pmid:1"}],
                    "pullQuote": {"text": "t"},
                }
            ],
        )
        self.assertTrue(any("pullQuote needs" in x for x in self._check(e)))

    def test_popular_aliases_must_be_strings(self):
        e = dict(self._base, popularAliases=["ok", 42])
        self.assertTrue(any("popularAliases entries must be" in x for x in self._check(e)))

    def test_valid_misconception_passes(self):
        e = dict(
            self._base,
            popularAliases=["Ecstasy", "Molly"],
            misconceptions=[
                {
                    "claim": "c",
                    "correction": "k",
                    "citations": [{"ref": "pmid:1", "role": "refutes", "note": "n"}],
                    "pullQuote": {"text": "t", "attribution": "a"},
                }
            ],
        )
        self.assertEqual(self._check(e), [])


class TestMDMACuratedContent(unittest.TestCase):
    """The shipped mdma.json is the reference author — guard its curated content."""

    def test_mdma_has_valid_popular_aliases_and_cited_myths(self):
        import json

        mdma = json.loads((_REPO / "data/curated/substances/mdma.json").read_text())
        self.assertEqual(mdma.get("popularAliases"), ["Ecstasy", "Molly", "E"])
        myths = mdma.get("misconceptions") or []
        self.assertGreaterEqual(len(myths), 3)
        for m in myths:
            self.assertTrue(m.get("claim") and m.get("correction"))
            self.assertTrue(m.get("citations"), "every myth must cite")
        # Exactly one retracted-source citation (the Ricaurte retraction story).
        roles = [c.get("role") for m in myths for c in m["citations"]]
        self.assertEqual(roles.count("retractedSource"), 1)
        # It round-trips through the pipeline transform into a decodable blob.
        out = build_misconceptions_json(myths)
        self.assertIsNotNone(out)
        decoded = json.loads(out)
        self.assertEqual(len(decoded), len(myths))


class TestAliasBlocklistIntegrity(unittest.TestCase):
    """The blocklist is a dict *literal*, so a repeated key is silently dropped —
    Python keeps the last one and says nothing.

    That is exactly what happened to the `tenamfetamine` entry when it was added:
    it was written, it parsed, it ran, and it did nothing, because an
    `"mdma": {"ma"}` key fifty lines below overrode it. The rebuilt DB still
    shipped the wrong-molecule alias and the only symptom was its absence.
    Parse the source and refuse duplicates.
    """

    def test_no_duplicate_keys(self):
        import ast

        src = (Path(__file__).resolve().parent.parent / "sqlite.py").read_text()
        literals = [
            node.value
            for node in ast.walk(ast.parse(src))
            if isinstance(node, ast.AnnAssign)
            and isinstance(node.target, ast.Name)
            and node.target.id == "_ALIAS_BLOCKLIST"
        ]
        self.assertEqual(len(literals), 1, "expected exactly one _ALIAS_BLOCKLIST assignment")
        keys = [k.value for k in literals[0].keys if isinstance(k, ast.Constant)]
        dupes = sorted({k for k in keys if keys.count(k) > 1})
        self.assertEqual(dupes, [], f"duplicate _ALIAS_BLOCKLIST keys silently override: {dupes}")

    def test_confirmed_wrong_molecule_aliases_stay_blocked(self):
        """GBL/1,4-BD are GHB's prodrugs — separate substances, dosed in mL where
        GHB is dosed in grams. Tenamfetamine is MDA's INN, not MDMA's."""
        blocklist = _mod._ALIAS_BLOCKLIST
        self.assertIn("tenamfetamine", blocklist["mdma"])
        self.assertIn("gbl", blocklist["ghb"])
        self.assertIn("1,4-bd", blocklist["ghb"])
        # 内酯 = lactone: every 内酯 name is GBL, not GHB.
        self.assertIn("γ-丁内酯", blocklist["ghb"])
        # Generic chemical-class names and wrong-family codes never alias one member.
        self.assertIn("nbome", blocklist["2c-p-nbome"])
        self.assertIn("nitazene", blocklist["n-desethylprotonitazene"])
        self.assertIn("25i", blocklist["2c-i"])


class TestIsomerSynonymCoverage(unittest.TestCase):
    """Every `synonyms`/`brands` entry in isomer-families.json must land on an
    alias of its parent in the built DB.

    These names exist for one reason: to lift an enantiomer spelling out of the
    wrong-molecule sweep's `kept_unresolvable` bucket by giving it the isomer
    facet. A typo, or an upstream rename of the alias, silently un-lifts it —
    the entry parses, the build runs, and Levmetamfetamine quietly goes back to
    claiming it is racemic methamphetamine. Unlike the brand registry there is no
    build-time report for synonyms, so the gate lives here.
    """

    @classmethod
    def setUpClass(cls):
        p = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not p.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(p)

    @classmethod
    def tearDownClass(cls):
        cls.db.close()

    def test_every_synonym_and_brand_annotates_its_parent(self):
        families = json.loads(
            (Path(__file__).resolve().parents[3] / "data/curated/isomer-families.json").read_text()
        )["families"]
        unmatched, unfaceted = [], []
        for fam in families:
            # A family in the fold-skip list is never merged (Levetiracetam stays a
            # substance of its own rather than being buried under racemic
            # Etiracetam), so its brands stay on the *variant* and there is no fold
            # to hang an isomer facet from. Check coverage against the variant.
            skipped = fam["parent"] in _mod.Build._ISOMER_FOLD_SKIP
            for variant in fam["variants"]:
                holder = variant["name"] if skipped else fam["parent"]
                names = [*(variant.get("synonyms") or []), *(variant.get("brands") or [])]
                for name in names:
                    row = self.db.execute(
                        "SELECT a.isomer FROM aliases a JOIN substances s ON s.id = a.substance_id"
                        " WHERE a.alias_normalized = ? AND s.canonical_name = ?",
                        (_mod.normalise(name), holder),
                    ).fetchone()
                    if row is None:
                        unmatched.append(f"{name} ({holder})")
                    elif not skipped and row[0] != variant["isomer"].strip().upper():
                        unfaceted.append(f"{name} ({holder}): isomer={row[0]!r}")
        self.assertEqual(unmatched, [], f"isomer synonym/brand matched no alias: {unmatched}")
        self.assertEqual(unfaceted, [], f"alias carries the wrong isomer: {unfaceted}")

    def test_levmetamfetamine_is_the_l_enantiomer(self):
        """PubChem resolves Levmetamfetamine and l-desoxyephedrine to one CID
        (36604, the 2R/levo isomer) — the Vicks inhaler decongestant, not the
        stimulant. Without the facet a search for either lands on racemic
        Methamphetamine and inherits its dose ladder."""
        for alias in ("levmetamfetamine", "l-desoxyephedrine", "l-metamphetamine"):
            row = self.db.execute(
                "SELECT a.isomer FROM aliases a JOIN substances s ON s.id = a.substance_id"
                " WHERE a.alias_normalized = ? AND s.canonical_name = 'Methamphetamine'",
                (alias,),
            ).fetchone()
            self.assertIsNotNone(row, f"{alias} is not an alias of Methamphetamine")
            self.assertEqual(row[0], "L", f"{alias} should be the L enantiomer")


class TestCanonicalMassUnit(unittest.TestCase):
    """One spelling per mass unit, or the app's exact-match conversion fails."""

    def test_micro_spellings_fold_onto_one(self):
        for spelled in ("µg", "μg", "ug", "mcg", "micrograms", "MCG", " ug "):
            self.assertEqual(_mod.canonical_mass_unit(spelled), "µg", repr(spelled))
        # The canonical micro sign is U+00B5, not U+03BC.
        self.assertEqual(ord(_mod.canonical_mass_unit("μg")[0]), 0x00B5)

    def test_milli_and_gram_spellings(self):
        for spelled in ("mg", "mgs", "milligrams"):
            self.assertEqual(_mod.canonical_mass_unit(spelled), "mg")
        for spelled in ("g", "grams", "gm"):
            self.assertEqual(_mod.canonical_mass_unit(spelled), "g")

    def test_qualified_and_rate_units_pass_through_untouched(self):
        """A qualifier states a basis and a rate is not a mass. Folding either
        onto plain mg would let a freebase amount be compared with a salt one,
        or a 100 µg/hr patch read as a 100 µg dose."""
        for untouched in (
            "mg (freebase)",
            "mg (salt)",
            "mg THC",
            "µg/kg",
            "ug/hr",
            "mcg/hr (patch)",
            "mg/day",
            "mg/kg",
            "mL",
            "IU",
            "seeds",
            "%",
        ):
            self.assertEqual(_mod.canonical_mass_unit(untouched), untouched)
        self.assertIsNone(_mod.canonical_mass_unit(None))


class TestShippedDoseUnitsAreCanonical(unittest.TestCase):
    """The Swift side converts on an exact string match against 'µg'/'mg'/'g',
    so a stray spelling in the shipped DB is a silently unconvertible dose —
    no precision warning, no tolerance contribution, no depression term."""

    @classmethod
    def setUpClass(cls):
        p = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not p.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(p)

    @classmethod
    def tearDownClass(cls):
        cls.db.close()

    def test_no_uncanonical_bare_mass_units_ship(self):
        rows = self.db.execute(
            "SELECT DISTINCT unit FROM dose_ranges WHERE unit IS NOT NULL"
        ).fetchall()
        offenders = [unit for (unit,) in rows if _mod.canonical_mass_unit(unit) != unit]
        self.assertEqual(offenders, [], f"dose units the app cannot convert: {offenders}")


class TestLocusPrefixNormalisation(unittest.TestCase):
    """One molecule, one spelling, one card."""

    def test_spelled_prefixes_fold_onto_the_letter(self):
        for spelled, expected in (
            ("alpha-hydroxyalprazolam", "α-hydroxyalprazolam"),
            ("alpha-hydroxyetizolam", "α-hydroxyetizolam"),
            ("beta-OH-THC", "β-OH-THC"),
            ("omega-OH-JWH-018", "ω-OH-JWH-018"),
            (
                "1-hydroxymidazolam (alpha-hydroxymidazolam)",
                "1-hydroxymidazolam (α-hydroxymidazolam)",
            ),
        ):
            self.assertEqual(_mod.normalise_locus_prefix(spelled), expected)

    def test_alphaprodine_is_not_a_locus_prefix(self):
        """The hyphen is the whole guard: alphaprodine is an opioid, not an
        alpha-substituted anything, and mangling it to 'αprodine' would make the
        name unfindable."""
        for untouched in ("alphaprodine", "Alphaprodine", "betaine", "gammabutyrolactone"):
            self.assertEqual(_mod.normalise_locus_prefix(untouched), untouched)

    def test_none_and_empty_pass_through(self):
        self.assertIsNone(_mod.normalise_locus_prefix(None))
        self.assertEqual(_mod.normalise_locus_prefix(""), "")


class TestMetaboliteNameCollisions(unittest.TestCase):
    """The app groups metabolite rows by `metaboliteName.lowercased()`, so two
    spellings of one name are two metabolites to it — alprazolam, etizolam and
    triazolam each rendered two cards for one molecule."""

    @classmethod
    def setUpClass(cls):
        p = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not p.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(p)

    @classmethod
    def tearDownClass(cls):
        cls.db.close()

    def test_no_substance_names_one_metabolite_two_ways(self):
        rows = self.db.execute(
            "SELECT s.canonical_name, m.metabolite_name FROM metabolism m"
            "  JOIN substances s ON s.id = m.substance_id"
            " WHERE m.metabolite_name IS NOT NULL"
        ).fetchall()
        seen: dict[tuple[str, str], set[str]] = {}
        for substance, metabolite in rows:
            key = (substance, _mod.normalise_locus_prefix(metabolite).lower())
            seen.setdefault(key, set()).add(metabolite.lower())
        clashes = {k: sorted(v) for k, v in seen.items() if len(v) > 1}
        self.assertEqual(clashes, {}, f"one metabolite spelled two ways: {clashes}")

    def test_clearance_fractions_do_not_exceed_one(self):
        over = self.db.execute(
            "SELECT s.canonical_name, m.citation_id,"
            "       ROUND(SUM(m.fraction_of_clearance_pct)) AS total, COUNT(*) AS n"
            "  FROM metabolism m JOIN substances s ON s.id = m.substance_id"
            " WHERE m.fraction_of_clearance_pct IS NOT NULL AND m.citation_id IS NOT NULL"
            " GROUP BY m.substance_id, m.citation_id"
            " HAVING total > 100"
        ).fetchall()
        self.assertEqual(over, [], f"clearance fractions exceed 100%: {over}")


class TestComparableSetIntegrity(unittest.TestCase):
    """A pharmacology number means nothing without the basis it was measured on.

    The failure this guards is not hypothetical: MDMA once mixed a binding Ki
    (DAT 22000) with a release EC50 (NET 77.4) and rendered 95% noradrenergic
    off a 284x ratio that was an artifact of comparing two different
    measurements. `comparable_set` is the fix — rows may be ranked only against
    rows sharing one — so the set has to actually mean one experiment.
    """

    @classmethod
    def setUpClass(cls):
        p = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not p.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(p)

    @classmethod
    def tearDownClass(cls):
        cls.db.close()

    def test_tau_rows_carry_a_reference_agonist_and_a_set(self):
        """Operational tau is a RATIO to a reference agonist measured in the same
        experiment. Without naming that agonist the number is unanchored, and
        without a comparable_set it will eventually be ranked against one from a
        different assay system."""
        orphans = self.db.execute(
            "SELECT s.canonical_name, b.target, b.relative_tau, b.reference_agonist,"
            "       b.comparable_set"
            "  FROM bindings b JOIN substances s ON s.id = b.substance_id"
            " WHERE b.relative_tau IS NOT NULL"
            "   AND (b.reference_agonist IS NULL OR b.comparable_set IS NULL)"
        ).fetchall()
        self.assertEqual(orphans, [], f"tau rows with no basis: {orphans}")

    def test_a_comparable_set_is_one_species(self):
        """One experiment is run in one system. A set spanning rat and human is
        two experiments wearing one label, and ranking across it reintroduces
        exactly the error the field exists to prevent."""
        mixed = self.db.execute(
            "SELECT comparable_set, COUNT(DISTINCT species)"
            "  FROM bindings WHERE comparable_set IS NOT NULL AND species IS NOT NULL"
            " GROUP BY comparable_set HAVING COUNT(DISTINCT species) > 1"
        ).fetchall()
        self.assertEqual(mixed, [], f"comparable_set spans multiple species: {mixed}")

    def test_a_binding_only_panel_reports_no_efficacy(self):
        """Volpe 2011 is a uniform radioligand BINDING panel — it measures what
        sticks, not what it does. An Emax attached to one of its rows is a value
        no one measured, and morphine carried exactly that (100% of DAMGO), which
        contradicts both functional panels (93%, 94%) and its own tau of 0.18."""
        rows = self.db.execute(
            "SELECT s.canonical_name, b.intrinsic_activity_pct, b.emax_pct"
            "  FROM bindings b JOIN substances s ON s.id = b.substance_id"
            " WHERE b.comparable_set = 'volpe-2011-human-mor-ki'"
            "   AND (b.intrinsic_activity_pct IS NOT NULL OR b.emax_pct IS NOT NULL)"
        ).fetchall()
        self.assertEqual(rows, [], f"efficacy attributed to a binding-only panel: {rows}")

    def test_dihydromorphine_did_not_land_on_hydromorphone(self):
        """The single likeliest silent corruption in this class. Dihydromorphine
        (Emax 109% of DAMGO, Ki 1.7 nM) and hydromorphone sit one letter apart in
        adjacent rows of Toll 1998's table, and they are different molecules —
        hydromorphone is the 6-ketone. Dihydromorphine is not in the catalog, so
        no Toll row may appear on hydromorphone at all."""
        rows = self.db.execute(
            "SELECT b.ki_nm, b.intrinsic_activity_pct"
            "  FROM bindings b JOIN substances s ON s.id = b.substance_id"
            " WHERE s.canonical_name = 'Hydromorphone'"
            "   AND b.comparable_set = 'toll-1998-human-mor'"
        ).fetchall()
        self.assertEqual(rows, [], f"Toll's dihydromorphine row landed on Hydromorphone: {rows}")

    def test_buprenorphine_is_high_affinity_low_efficacy(self):
        """The profile that explains the drug: it binds tighter than morphine and
        does less once bound. If a future ingest ever flips either half, the
        ceiling effect stops being derivable from the data."""
        tau = self.db.execute(
            "SELECT MAX(b.relative_tau) FROM bindings b JOIN substances s ON s.id = b.substance_id"
            " WHERE s.canonical_name = 'Buprenorphine' AND b.relative_tau IS NOT NULL"
        ).fetchone()[0]
        self.assertIsNotNone(tau, "buprenorphine has no operational efficacy")
        self.assertLess(tau, 0.1, "buprenorphine should be a low-efficacy partial agonist")
        bup, morph = (
            self.db.execute(
                "SELECT b.ki_nm FROM bindings b JOIN substances s ON s.id = b.substance_id"
                " WHERE s.canonical_name = ? AND b.comparable_set = 'volpe-2011-human-mor-ki'",
                (name,),
            ).fetchone()[0]
            for name in ("Buprenorphine", "Morphine")
        )
        self.assertLess(bup, morph, "buprenorphine should bind tighter than morphine")


_SIGNATURE_TARGET_SQL = (
    "(b.target IN ('SERT','DAT','NET','5-HTT')"
    " OR b.target LIKE '5-HT2A%' OR b.target LIKE '5-HT1A%'"
    " OR b.target LIKE 'MOR%' OR b.target LIKE '\μ-opioid%' OR b.target LIKE 'mu-opioid%'"
    " OR b.target LIKE 'CB1%' OR b.target LIKE 'NMDA%')"
)


class TestCuratedBrandsAreFolded(unittest.TestCase):
    """A brand declared in brands.json is its parent, in one row.

    Librium shipped as a substance of its own alongside Chlordiazepoxide: the
    brand declaration only marked an alias, so a source that listed the brand
    as a compound still minted a row. The two then split their dose and
    duration data and both appeared in the benzodiazepine class list.
    """

    @classmethod
    def setUpClass(cls):
        path = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not path.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(path)
        registry = Path(__file__).resolve().parents[3] / "data/curated/brands.json"
        raw = json.loads(registry.read_text())
        cls.brands = raw if isinstance(raw, list) else raw.get("brands", [])

    @classmethod
    def tearDownClass(cls):
        cls.db.close()

    def test_no_declared_brand_also_exists_as_its_own_substance(self):
        names = {
            normalise(r[0]): r[0] for r in self.db.execute("SELECT canonical_name FROM substances")
        }
        offenders = [
            f"{b['brand']} (parent {b['parent']})"
            for b in self.brands
            if normalise(b["brand"]) in names
            and normalise(b["parent"]) in names
            and names[normalise(b["brand"])] != b["parent"]
        ]
        self.assertEqual(offenders, [], "a curated brand kept a substance row of its own")

    def test_a_folded_brand_is_still_findable_by_its_brand_name(self):
        # Merging must not cost searchability — the whole point of the brand
        # registry is that people look the product up by the name on the box.
        row = self.db.execute(
            "SELECT s.canonical_name FROM aliases a JOIN substances s ON s.id = a.substance_id "
            "WHERE a.alias_normalized = ?",
            (normalise("Librium"),),
        ).fetchone()
        self.assertEqual(row and row[0], "Chlordiazepoxide")


class TestGradeOrdinalOnlyBindings(unittest.TestCase):
    """LOW is read off the row; HIGH and MEDIUM are never invented."""

    def _db(self, rows):
        con = sqlite3.connect(":memory:")
        con.execute(
            "CREATE TABLE bindings(id INTEGER PRIMARY KEY, affinity_tier TEXT, "
            "ki_nm REAL, kd_nm REAL, ec50_nm REAL, ic50_nm REAL, confidence TEXT)"
        )
        con.executemany(
            "INSERT INTO bindings(affinity_tier, ki_nm, kd_nm, ec50_nm, ic50_nm, confidence) "
            "VALUES (?,?,?,?,?,?)",
            rows,
        )
        return con

    def _grades(self, con):
        return [r[0] for r in con.execute("SELECT confidence FROM bindings ORDER BY id")]

    def test_an_ordinal_only_row_is_graded_low(self):
        con = self._db([("high", None, None, None, None, None)])
        _mod.grade_ordinal_only_bindings(con)
        self.assertEqual(self._grades(con), ["LOW"])

    def test_any_absolute_number_leaves_the_row_ungraded(self):
        # One row per affinity column: a measured value means the grade turns on
        # evidence the row does not carry, so it stays NULL rather than being
        # guessed at.
        con = self._db(
            [
                ("high", 4.2, None, None, None, None),
                ("high", None, 4.2, None, None, None),
                ("high", None, None, 4.2, None, None),
                ("high", None, None, None, 4.2, None),
            ]
        )
        _mod.grade_ordinal_only_bindings(con)
        self.assertEqual(self._grades(con), [None, None, None, None])

    def test_a_row_with_neither_stays_ungraded(self):
        con = self._db([(None, None, None, None, None, None)])
        _mod.grade_ordinal_only_bindings(con)
        self.assertEqual(self._grades(con), [None])

    def test_a_hand_authored_grade_is_never_overwritten(self):
        con = self._db([("high", None, None, None, None, "MEDIUM")])
        _mod.grade_ordinal_only_bindings(con)
        self.assertEqual(self._grades(con), ["MEDIUM"])

    def test_the_shipped_database_leaves_no_ordinal_only_row_ungraded(self):
        # The derivation's own postcondition. Asserted this way round on
        # purpose: the converse ("a LOW row has no number") is false, because
        # the curator also writes LOW for a measured value from weak evidence —
        # a single rat-tissue AC50, say — which is a looser reading than
        # `ConfidenceTier.low`'s "ordinal affinity only". Those rows carry no
        # `affinity_tier`, so the derivation never sees them.
        path = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not path.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        db = sqlite3.connect(path)
        try:
            (ungraded,) = db.execute(
                "SELECT COUNT(*) FROM bindings WHERE confidence IS NULL "
                "AND affinity_tier IS NOT NULL "
                "AND COALESCE(ki_nm, kd_nm, ec50_nm, ic50_nm) IS NULL"
            ).fetchone()
        finally:
            db.close()
        self.assertEqual(ungraded, 0, "grade_ordinal_only_bindings did not run")


class TestSignatureGates(unittest.TestCase):
    """Build-time invariants for the class-signature pipeline.

    These lock the properties that Swift's ComparabilityKey and SignatureBasis
    already enforce at runtime — if a row breaks them, the build fails before
    it ships.
    """

    @classmethod
    def setUpClass(cls):
        p = Path(__file__).resolve().parents[3] / "Piru/Data/piru-substances.sqlite"
        if not p.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(p)

    @classmethod
    def tearDownClass(cls):
        cls.db.close()

    def test_a_comparable_set_is_one_study(self):
        split = self.db.execute(
            "SELECT comparable_set, COUNT(DISTINCT citation_id), COUNT(*)"
            "  FROM bindings"
            " WHERE comparable_set IS NOT NULL AND citation_id IS NOT NULL"
            " GROUP BY comparable_set HAVING COUNT(DISTINCT citation_id) > 1"
        ).fetchall()
        self.assertEqual(split, [], f"comparable_set spans multiple citations: {split}")

    def test_a_declared_panel_row_is_cited(self):
        uncited = self.db.execute(
            "SELECT s.canonical_name, b.target, b.comparable_set"
            "  FROM bindings b JOIN substances s ON s.id = b.substance_id"
            " WHERE b.comparable_set IS NOT NULL AND b.citation_id IS NULL"
        ).fetchall()
        self.assertEqual(uncited, [], f"panel rows with no citation: {uncited}")

    def test_release_and_reuptake_never_share_a_column(self):
        bad = self.db.execute(
            "SELECT s.canonical_name, b.target, b.action, b.ki_nm, b.ec50_nm, b.ic50_nm"
            "  FROM bindings b JOIN substances s ON s.id = b.substance_id"
            " WHERE b.target IN ('SERT', 'DAT', 'NET', '5-HTT')"
            "   AND ("
            "        (b.action LIKE 'releasingAgent%' AND (b.ki_nm IS NOT NULL OR b.ic50_nm IS NOT NULL))"
            "     OR (b.action LIKE 'reuptakeInhibitor%' AND b.ec50_nm IS NOT NULL)"
            "   )"
        ).fetchall()
        self.assertEqual(bad, [], f"transporter row mixes release and reuptake basis: {bad}")

    def test_a_plottable_group_is_one_species(self):
        mixed = self.db.execute(
            "SELECT COALESCE(b.comparable_set, 'c:' || b.citation_id) AS grp,"
            "       GROUP_CONCAT(DISTINCT b.species)"
            "  FROM bindings b"
            " WHERE (b.comparable_set IS NOT NULL OR b.citation_id IS NOT NULL)"
            "   AND b.species IS NOT NULL"
            f"  AND {_SIGNATURE_TARGET_SQL}"
            " GROUP BY grp HAVING COUNT(DISTINCT b.species) > 1"
        ).fetchall()
        mixed = [row for row in mixed if "not-comparable" not in row[0]]
        self.assertEqual(mixed, [], f"plottable group spans multiple species: {mixed}")

    def test_class_mechanism_bindings_never_outrank_a_measurement(self):
        """A class-level target may not sit beside a measured row for the same target.

        The app resolves a displayed tier as COALESCE(MAX(curated_tier), MAX(derived_tier), 1)
        per (target, action), so a generic class tier written next to a measured row would
        override the measurement — the inversion the mechanism card was fixed to stop. The
        ingester enforces this by skipping; this checks the shipped result, because a skip that
        silently stops working looks exactly like a skip that worked.
        """
        path = _REPO / "data/curated/class-mechanisms.json"
        if not path.exists():
            self.skipTest("class-mechanisms.json absent")
        doc = json.loads(path.read_text())

        def fold(target):
            t = target.strip()
            if not t.startswith("("):
                t = re.sub(r"\s*\([^)]*\)\s*$", "", t).strip()
            return re.sub(r"\s+receptors?$", "", t, flags=re.IGNORECASE).strip().casefold()

        offenders = []
        uncited = []
        for rec in doc.get("classes", []):
            wanted = {fold(b["target"]) for b in rec.get("bindings", []) if b.get("target")}
            for name in rec.get("substances", []):
                row = self.db.execute(
                    "SELECT id FROM substances WHERE lower(canonical_name) = ?"
                    " UNION SELECT substance_id FROM aliases WHERE lower(alias) = ? LIMIT 1",
                    (name.lower(), name.lower()),
                ).fetchone()
                if row is None:
                    continue
                sid = row[0]
                measured, class_level, cited_class = set(), set(), set()
                for target, tier, ki, kd, ec, ic, cid, notes in self.db.execute(
                    "SELECT target, affinity_tier, ki_nm, kd_nm, ec50_nm, ic50_nm, citation_id, notes"
                    "  FROM bindings WHERE substance_id = ?",
                    (sid,),
                ):
                    key = fold(target)
                    if any(v is not None for v in (ki, kd, ec, ic)):
                        measured.add(key)
                        continue
                    # Scoped by the ingester's marker: a per-substance curated row from
                    # mechanisms.json may legitimately sit beside a measurement (a curator graded
                    # that target on purpose); a class generalization may not.
                    if tier is not None and (notes or "").startswith("class-level generalization"):
                        class_level.add(key)
                        if cid is not None:
                            cited_class.add(key)
                for key in wanted & measured & class_level:
                    offenders.append(f"{name}|{key}")
                # A value-less row carrying a citation joins that citation's comparability group
                # and, having no value on any basis, makes the group unplottable — it would
                # silently delete a signature chart rather than add to one.
                for key in wanted & cited_class:
                    uncited.append(f"{name}|{key}")

        self.assertEqual(
            offenders, [], f"class-level tier written beside a measured row: {offenders[:10]}"
        )
        self.assertEqual(uncited, [], f"class-level binding carries a citation_id: {uncited[:10]}")

    def test_bindings_carry_a_folded_target_base(self):
        # The engine collapses a substance's rows to one per receptor on this
        # column, so every row has one and the spellings of one receptor agree.
        missing = self.db.execute(
            "SELECT COUNT(*) FROM bindings WHERE target_base IS NULL OR target_base = ''"
        ).fetchone()[0]
        self.assertEqual(missing, 0)
        bases = {
            r[0]
            for r in self.db.execute(
                "SELECT DISTINCT b.target_base FROM bindings b"
                "  JOIN substances s ON s.id = b.substance_id"
                " WHERE s.canonical_name = 'Pregabalin'"
                "   AND COALESCE(b.ki_nm, b.ec50_nm, b.ic50_nm) IS NOT NULL"
            ).fetchall()
        }
        self.assertEqual(bases, {"alpha-2-delta-1"})
        spellings = self.db.execute(
            "SELECT COUNT(DISTINCT b.target) FROM bindings b"
            "  JOIN substances s ON s.id = b.substance_id"
            " WHERE s.canonical_name = 'Pregabalin' AND b.target_base = 'alpha-2-delta-1'"
        ).fetchone()[0]
        self.assertGreater(
            spellings, 1, "the test needs two spellings of one receptor to mean anything"
        )

    def test_therapeutic_range_rows_are_kinded_and_cited(self):
        # The tolerance engine reads a `therapeutic_range` row as the occupancy
        # half-max for the gabapentinoid class, so both members must carry one,
        # in a mass/volume unit the app converts, with a citation. Any other kind
        # value is dropped to NULL by the builder, never stored.
        rows = self.db.execute(
            "SELECT s.canonical_name, c.concentration_unit, c.threshold, c.peak_effect, c.citation_id"
            "  FROM concentration_effects c JOIN substances s ON s.id = c.substance_id"
            " WHERE c.kind = 'therapeutic_range'"
            " ORDER BY s.canonical_name"
        ).fetchall()
        by_name = {r[0]: r for r in rows}
        for name in ("Gabapentin", "Pregabalin"):
            self.assertIn(name, by_name, f"{name} lacks a therapeutic_range row")
            _, unit, threshold, peak, citation_id = by_name[name]
            self.assertEqual(unit, "\u00b5g/mL")
            self.assertEqual(threshold, 2.0)
            self.assertIsNotNone(peak)
            self.assertIsNotNone(citation_id, f"{name} therapeutic_range row is uncited")
        kinds = {
            r[0]
            for r in self.db.execute(
                "SELECT DISTINCT kind FROM concentration_effects WHERE kind IS NOT NULL"
            ).fetchall()
        }
        self.assertTrue(kinds <= Builder.CONC_EFFECT_KINDS, f"unknown kinds stored: {kinds}")

    def test_no_uncited_numeric_values(self):
        rows = self.db.execute(
            "SELECT s.canonical_name || '|bindings|' || b.target || '|' || b.action"
            "  FROM bindings b JOIN substances s ON s.id = b.substance_id"
            " WHERE b.citation_id IS NULL"
            "   AND COALESCE(b.ki_nm, b.kd_nm, b.ec50_nm, b.ic50_nm) IS NOT NULL"
            " UNION ALL "
            "SELECT s.canonical_name || '|functional|' || f.target || '|' || f.readout"
            "  FROM functional_assays f JOIN substances s ON s.id = f.substance_id"
            " WHERE f.citation_id IS NULL"
            "   AND COALESCE(f.ec50_nm, f.ic50_nm, f.emax_pct) IS NOT NULL"
            " UNION ALL "
            "SELECT s.canonical_name || '|metabolism|' || m.enzyme"
            "  FROM metabolism m JOIN substances s ON s.id = m.substance_id"
            " WHERE m.citation_id IS NULL"
            "   AND COALESCE(m.fraction_of_clearance_pct, m.metabolite_half_life_min,"
            "                m.metabolite_potency_vs_parent_pct, m.formation_fraction_pct) IS NOT NULL"
            " UNION ALL "
            "SELECT s.canonical_name || '|pk_routes|' || p.route"
            "  FROM pk_routes p JOIN substances s ON s.id = p.substance_id"
            " WHERE p.citation_id IS NULL"
            "   AND COALESCE(p.bioavailability_pct, p.cmax_ng_per_ml, p.tmax_min,"
            "                p.half_life_min, p.vd_l_per_kg, p.clearance_ml_per_min_per_kg,"
            "                p.protein_binding_pct) IS NOT NULL"
            " UNION ALL "
            "SELECT s.canonical_name || '|conc_effects|' || c.effect"
            "  FROM concentration_effects c JOIN substances s ON s.id = c.substance_id"
            " WHERE c.citation_id IS NULL"
            "   AND COALESCE(c.threshold, c.peak_effect) IS NOT NULL"
            " UNION ALL "
            "SELECT s.canonical_name || '|ddi|' || d.with_substance"
            "  FROM drug_interactions_pk d JOIN substances s ON s.id = d.substance_id"
            " WHERE d.citation_id IS NULL"
            "   AND d.ki_um IS NOT NULL"
            " UNION ALL "
            "SELECT s.canonical_name || '|off_targets|' || o.target"
            "  FROM off_targets o JOIN substances s ON s.id = o.substance_id"
            " WHERE o.citation_id IS NULL"
            "   AND o.ki_or_ic50_nm IS NOT NULL"
        ).fetchall()
        self.assertEqual(rows, [], f"uncited numeric rows: {[r[0] for r in rows]}")

    def test_half_life_ranges_are_well_formed_and_cited(self):
        """A stated half-life range is both ends, in order, around the one number the
        engines run on — and cited, because the whole point of keeping the range is that
        it is what a source says."""
        broken = self.db.execute(
            "SELECT s.canonical_name, h.half_life_minutes,"
            "       h.half_life_min_minutes, h.half_life_max_minutes"
            "  FROM half_lives h JOIN substances s ON s.id = h.substance_id"
            " WHERE (h.half_life_min_minutes IS NULL) != (h.half_life_max_minutes IS NULL)"
            "    OR (h.half_life_min_minutes IS NOT NULL"
            "        AND (h.half_life_min_minutes <= 0"
            "             OR h.half_life_min_minutes >= h.half_life_max_minutes"
            "             OR h.half_life_minutes < h.half_life_min_minutes"
            "             OR h.half_life_minutes > h.half_life_max_minutes))"
        ).fetchall()
        self.assertEqual(broken, [], f"malformed half-life range: {broken}")

        uncited = self.db.execute(
            "SELECT s.canonical_name FROM half_lives h"
            "  JOIN substances s ON s.id = h.substance_id"
            " WHERE h.half_life_min_minutes IS NOT NULL AND h.citation_id IS NULL"
        ).fetchall()
        self.assertEqual(uncited, [], f"uncited half-life range: {[r[0] for r in uncited]}")

    def test_a_range_only_half_life_carries_its_geometric_mean(self):
        """A source that states only a range leaves the single column to the build, which
        derives sqrt(min*max) — the same number Swift's `HalfLife.representative` uses, so
        the column and the app can never disagree. A source that also states a mean keeps
        it, which is why this only checks that the value sits inside the range."""
        import math

        rows = self.db.execute(
            "SELECT s.canonical_name, h.half_life_minutes,"
            "       h.half_life_min_minutes, h.half_life_max_minutes"
            "  FROM half_lives h JOIN substances s ON s.id = h.substance_id"
            " WHERE h.half_life_min_minutes IS NOT NULL"
        ).fetchall()
        self.assertTrue(rows, "no half-life ranges in the database")
        for name, point, lo, hi in rows:
            with self.subTest(name):
                self.assertTrue(lo <= point <= hi)
        derived = [
            name
            for name, point, lo, hi in rows
            if math.isclose(point, math.sqrt(lo * hi), rel_tol=1e-6)
        ]
        self.assertTrue(derived, "no range had its point value derived by the build")

    def test_uncited_numbers_outside_the_check_above_only_shrink(self):
        """Half-lives, protocol doses, durations of action and confidence-interval-
        only Kᵢ rows carry numbers the check above never asked about. Many ship
        uncited, so they are ratcheted rather than refused: a row missing from
        UNCITED_NUMBERS_BASELINE fails (no new uncited number), and so does a
        baseline entry that matches no row (the list shrinks as rows are sourced)."""
        rows = {
            r[0]
            for r in self.db.execute(
                "SELECT s.canonical_name || ' | half_lives | ' || so.slug"
                "  FROM half_lives h JOIN substances s ON s.id = h.substance_id"
                "  JOIN sources so ON so.id = h.source_id"
                " WHERE h.citation_id IS NULL"
                " UNION "
                "SELECT s.canonical_name || ' | protocol_dosing | ' || so.slug || ' | ' || p.route"
                "       || ' | ' || p.frequency"
                "  FROM protocol_dosing p JOIN substances s ON s.id = p.substance_id"
                "  JOIN sources so ON so.id = p.source_id"
                " WHERE p.citation_id IS NULL AND COALESCE(p.low_amount, p.high_amount) IS NOT NULL"
                " UNION "
                "SELECT s.canonical_name || ' | durations_of_action | ' || so.slug || ' | ' || d.route"
                "  FROM durations_of_action d JOIN substances s ON s.id = d.substance_id"
                "  JOIN sources so ON so.id = d.source_id"
                " WHERE d.citation_id IS NULL"
                " UNION "
                "SELECT s.canonical_name || ' | bindings (Ki CI only) | ' || b.target"
                "  FROM bindings b JOIN substances s ON s.id = b.substance_id"
                " WHERE b.citation_id IS NULL"
                "   AND COALESCE(b.ki_nm, b.kd_nm, b.ec50_nm, b.ic50_nm) IS NULL"
                "   AND COALESCE(b.ki_ci_lower_nm, b.ki_ci_upper_nm) IS NOT NULL"
            )
        }
        baseline = set(json.loads(UNCITED_NUMBERS_BASELINE.read_text()))
        self.assertEqual(
            sorted(rows - baseline),
            [],
            "new uncited numbers — cite them; never add them to the baseline",
        )
        self.assertEqual(
            sorted(baseline - rows),
            [],
            f"sourced or gone — delete these lines from {UNCITED_NUMBERS_BASELINE.name}",
        )

    def test_opioid_mme_convertibility_matches_the_factor(self):
        """A factor and a non-linear convertibility must never coexist.

        This is the table's safety property rather than a schema nicety: a factor on
        methadone or transdermal fentanyl would let the converter produce a confident
        number for exactly the opioids where being wrong is most dangerous, and a
        missing factor on a linear opioid silently drops it out of the tool.
        """
        bad = self.db.execute(
            "SELECT s.canonical_name, o.convertibility, o.mme_per_mg"
            "  FROM opioid_mme o JOIN substances s ON s.id = o.substance_id"
            " WHERE (o.convertibility = 'linear') != (o.mme_per_mg IS NOT NULL)"
        ).fetchall()
        self.assertEqual(bad, [], f"opioid_mme rows disagree with their factor: {bad}")

    def test_opioid_mme_is_anchored_on_morphine(self):
        """Morphine is the reference standard, so its factor is 1.0 by definition —
        the one row whose correct value needs no source, and the anchor every other
        factor is expressed against."""
        rows = self.db.execute(
            "SELECT o.mme_per_mg FROM opioid_mme o JOIN substances s ON s.id = o.substance_id"
            " WHERE lower(s.canonical_name) = 'morphine'"
        ).fetchall()
        self.assertTrue(rows, "opioid_mme carries no morphine row")
        for (factor,) in rows:
            self.assertEqual(factor, 1.0, "morphine must be 1.0 MME per mg")

    def test_opioid_mme_rows_are_cited(self):
        """Every row states which guideline it came from. These are conversion factors
        a reader may act on, and an uncited one cannot be checked against the source."""
        uncited = self.db.execute(
            "SELECT s.canonical_name FROM opioid_mme o JOIN substances s ON s.id = o.substance_id"
            " WHERE o.citation_id IS NULL"
        ).fetchall()
        self.assertEqual(uncited, [], f"uncited opioid_mme rows: {[r[0] for r in uncited]}")

    # ── Interaction tables ────────────────────────────────────────────────

    def test_every_class_pair_appears_once(self):
        """UNIQUE(class_a, class_b) is on the ORDERED tuple, so the same pair
        written back-to-front by two ingesters satisfies it and then decides by
        row order in the app. Only the sorted pair is the rule's identity."""
        seen, duplicates = set(), []
        for class_a, class_b in self.db.execute("SELECT class_a, class_b FROM interaction_rules"):
            key = tuple(sorted((class_a, class_b)))
            if key in seen:
                duplicates.append("|".join(key))
            seen.add(key)
        self.assertEqual([], duplicates, f"class pairs declared twice: {duplicates}")

    def test_interaction_rules_contain_zero_tripsit_rows(self):
        """Every row in interaction_rules comes exclusively from piru-curated;
        TripSit's non-commercial combination matrix must never be ingested."""
        curated = {
            tuple(sorted((r["classA"], r["classB"]))): r["severity"]
            for r in _load_curated("interaction-rules")["rules"]
        }
        self.assertFalse(
            (_REPO / "data/curated/tripsit-combo-classes.json").exists(),
            "retired tripsit-combo-classes.json must stay deleted",
        )
        non_curated = []
        wrong = []
        for class_a, class_b, severity, slug in self.db.execute(
            "SELECT r.class_a, r.class_b, r.severity, s.slug FROM interaction_rules r"
            "  JOIN sources s ON s.id = r.source_id"
        ):
            key = tuple(sorted((class_a, class_b)))
            if slug != "piru-curated":
                non_curated.append(f"{'|'.join(key)} from {slug}")
                continue
            if key not in curated or severity != curated[key]:
                wrong.append(f"{'|'.join(key)} is {severity} (expected {curated.get(key)})")
        self.assertEqual([], non_curated, f"non-curated interaction_rules rows: {non_curated}")
        self.assertEqual([], wrong, f"curated rules mismatch: {wrong}")

    def test_serotonergic_and_maoi_class_coverage(self):
        """High-risk MAOIs (linezolid, rasagiline, harmala alkaloids) and
        serotonergic MAO-A inhibiting releasers (AMT, PMMA, 4-MTA, 5-IT) must
        carry explicit interaction classes, and dissociative + gabapentinoid
        must carry a curated rule."""
        by_name: dict[str, set[str]] = {}
        for name, drug_class in self.db.execute(
            "SELECT lower(name), drug_class FROM substance_interaction_classes"
        ):
            by_name.setdefault(name, set()).add(drug_class)
        for maoi_name in ("linezolid", "rasagiline", "harmine", "harmaline", "ayahuasca"):
            self.assertIn("maoi", by_name.get(maoi_name, set()), f"{maoi_name} missing maoi class")
        for ser_name in ("amt", "5-meo-amt", "pmma", "4-mta", "5-it"):
            self.assertIn(
                "serotonergic",
                by_name.get(ser_name, set()),
                f"{ser_name} missing serotonergic class",
            )
        dg = self.db.execute(
            "SELECT severity FROM interaction_rules"
            " WHERE class_a = 'dissociative' AND class_b = 'gabapentinoid'"
        ).fetchone()
        self.assertEqual(("caution",), dg)

    def test_the_serotonergic_ordering_is_by_evidence_not_reputation(self):
        """MDMA + an antidepressant SERT blocker is *blockade*, not danger: the
        replicated human finding is 30–80% effect reduction, and no serotonin
        syndrome case has MDMA as sole agent. The lethal serotonergic edge is the
        MAOI. Any rebuild that reverses this ordering has adopted folk ranking."""
        rank = {"caution": 0, "unsafe": 1, "dangerous": 2}
        severities = {
            tuple(sorted((a, b))): sev
            for a, b, sev in self.db.execute(
                "SELECT class_a, class_b, severity FROM interaction_rules"
            )
        }
        for blocker in ("ssri", "snri", "tca"):
            pair = tuple(sorted((blocker, "empathogen")))
            self.assertEqual(
                "caution",
                severities.get(pair),
                f"{blocker} + empathogen must be caution (blunting), not a danger tier",
            )
        maoi = tuple(sorted(("maoi", "empathogen")))
        self.assertEqual("dangerous", severities.get(maoi))
        self.assertGreater(
            rank[severities[maoi]],
            rank[severities[tuple(sorted(("ssri", "empathogen")))]],
            "the MAOI edge must outrank the SSRI one",
        )

    def test_a_barbiturate_outranks_a_benzodiazepine_on_every_shared_partner(self):
        """A barbiturate opens the GABA-A chloride channel directly rather than
        modulating it, so its respiratory depression has no ceiling where a
        benzodiazepine's plateaus. Wherever both classes have a rule against the
        same partner, the barbiturate one must be at least as severe."""
        rank = {"caution": 0, "unsafe": 1, "dangerous": 2}
        by_class = {}
        for class_a, class_b, severity in self.db.execute(
            "SELECT class_a, class_b, severity FROM interaction_rules"
        ):
            by_class.setdefault(class_a, {})[class_b] = severity
            by_class.setdefault(class_b, {})[class_a] = severity
        barbiturate = by_class.get("barbiturate", {})
        benzo = by_class.get("benzodiazepine", {})
        self.assertTrue(barbiturate, "no barbiturate rules at all")
        inverted = [
            f"{partner}: barbiturate {barbiturate[partner]} < benzodiazepine {sev}"
            for partner, sev in benzo.items()
            if partner in barbiturate and rank[barbiturate[partner]] < rank[sev]
        ]
        self.assertEqual([], inverted, f"barbiturate ranked below benzodiazepine: {inverted}")

    def test_the_respiratory_depression_anchors_are_dangerous(self):
        """The pairs that actually kill people. Every one of these is `dangerous`
        by adjudication, and a rebuild that demotes one is the single worst thing
        this table can do."""
        severities = {
            tuple(sorted((a, b))): sev
            for a, b, sev in self.db.execute(
                "SELECT class_a, class_b, severity FROM interaction_rules"
            )
        }
        for pair in (
            ("opioid", "benzodiazepine"),
            ("opioid", "alcohol"),
            ("barbiturate", "opioid"),
            ("barbiturate", "benzodiazepine"),
            ("barbiturate", "alcohol"),
            ("ghb", "alcohol"),
            ("alpha2Agonist", "opioid"),
        ):
            key = tuple(sorted(pair))
            self.assertEqual("dangerous", severities.get(key), f"{'|'.join(key)} is not dangerous")
        # Alcohol + benzodiazepine is base `unsafe` (GABA-A PAM ceiling; Koski 2002);
        # the app escalates it to `dangerous` when concurrent doses are heavy or stacked.
        self.assertEqual("unsafe", severities.get(("alcohol", "benzodiazepine")))

    def test_every_rule_note_says_something(self):
        """A severity word with no explanation is what the glance card was fixed to
        stop showing, and the app's compact surfaces render only the clause before
        the em dash — so a note has to carry a mechanism, not a label."""
        thin = self.db.execute(
            "SELECT class_a, class_b, note FROM interaction_rules WHERE length(trim(note)) < 20"
        ).fetchall()
        self.assertEqual(thin, [], f"rules with no real note: {thin}")

    def test_orexin_antagonists_never_reach_the_respiratory_danger_tier(self):
        """DORAs block OX1R/OX2R rather than enhancing GABA: they add next-day
        sedation and fall risk but not brainstem respiratory depression. Ranking one
        with benzo+opioid would tell a reader the two are the same hazard."""
        over = self.db.execute(
            "SELECT class_a, class_b, severity FROM interaction_rules"
            " WHERE (class_a = 'orexinAntagonist' OR class_b = 'orexinAntagonist')"
            "   AND severity != 'caution'"
        ).fetchall()
        self.assertEqual(over, [], f"orexin antagonist rules above caution: {over}")

    def test_substance_interaction_classes_cover_the_named_overrides(self):
        """Every name in the curated file writes a row, linked or not. An unlinked
        name still answers under its own spelling — a person can log a name the
        catalog does not carry, and those are the ones that most need a class."""
        names = {
            normalise(name)
            for group in _load_curated("substance-interaction-classes")["groups"]
            for name in group["names"]
        }
        written = {
            r[0] for r in self.db.execute("SELECT DISTINCT name FROM substance_interaction_classes")
        }
        self.assertEqual(set(), names - written, f"override names with no row: {names - written}")

    def test_the_safety_critical_overrides_are_present(self):
        """Each of these was added because its category left it interaction-invisible:
        a barbiturate reads as `Depressant`, methylene blue as `Nootropic`, xylazine
        as nothing at all — and `other` participates in no rule."""
        rows = {
            (name, drug_class)
            for name, drug_class in self.db.execute(
                "SELECT name, drug_class FROM substance_interaction_classes"
            )
        }
        for name, drug_class in (
            ("phenobarbital", "barbiturate"),
            ("primidone", "barbiturate"),
            ("methylene blue", "maoi"),
            ("xylazine", "alpha2Agonist"),
            ("clonidine", "alpha2Agonist"),
            ("tramadol", "serotonergic"),
            ("zolpidem", "benzodiazepine"),
            ("sildenafil", "pde5Inhibitor"),
            ("tadalafil", "pde5Inhibitor"),
            ("nitroglycerin", "nitricOxideDonor"),
            ("poppers", "nitricOxideDonor"),
            ("buspirone", "buspirone"),
        ):
            self.assertIn((name, drug_class), rows, f"{name} is not classed {drug_class}")

    def test_buspirone_has_its_own_5ht1a_class_and_rules(self):
        """Buspirone is a 5-HT1A partial agonist, not an SSRI and not a generic
        serotonin adder (F224): it carries the FDA DailyMed MAOI contraindication
        and serotonergic/alcohol cautions without MDMA-dangerous or SSRI copy."""
        classes = [
            r[0]
            for r in self.db.execute(
                "SELECT drug_class FROM substance_interaction_classes WHERE name = 'buspirone'"
            ).fetchall()
        ]
        self.assertEqual(["buspirone"], classes)
        rules = {
            tuple(sorted((a, b))): sev
            for a, b, sev in self.db.execute(
                "SELECT class_a, class_b, severity FROM interaction_rules"
                " WHERE class_a = 'buspirone' OR class_b = 'buspirone'"
            ).fetchall()
        }
        self.assertEqual("dangerous", rules.get(("buspirone", "maoi")))
        self.assertEqual("caution", rules.get(("buspirone", "serotonergic")))
        self.assertEqual("caution", rules.get(("buspirone", "ssri")))
        self.assertEqual("caution", rules.get(("buspirone", "snri")))
        self.assertEqual("caution", rules.get(("alcohol", "buspirone")))
        self.assertNotIn(("buspirone", "empathogen"), rules)
        self.assertNotIn(("buspirone", "stimulant"), rules)

    def test_bdpm_extract_date_matches_snapshot_metadata(self):
        """Etalab Licence Ouverte v2.0 requires crediting the ANSM BDPM extract
        date; manifest and sources must match the committed snapshot metadata."""
        meta = json.loads((_REPO / "data/sources/product-codes-bdpm.meta.json").read_text())
        expected = meta["fetched_at"][:10]
        manifest_date = self.db.execute(
            "SELECT value FROM manifest WHERE key = 'bdpm_extract_date'"
        ).fetchone()
        self.assertEqual((expected,), manifest_date)
        source_desc = self.db.execute(
            "SELECT description FROM sources WHERE slug = 'ansm-bdpm'"
        ).fetchone()
        self.assertIsNotNone(source_desc)
        self.assertIn(expected, source_desc[0])

    def test_pde5_inhibitors_with_nitrates_are_dangerous(self):
        """Contraindicated on every PDE5 inhibitor label (sildenafil, tadalafil,
        vardenafil, avanafil §4.1): the two together can drop blood pressure to
        fainting or myocardial ischemia."""
        severity = self.db.execute(
            "SELECT severity FROM interaction_rules"
            " WHERE (class_a = 'pde5Inhibitor' AND class_b = 'nitricOxideDonor')"
            "    OR (class_a = 'nitricOxideDonor' AND class_b = 'pde5Inhibitor')"
        ).fetchall()
        self.assertEqual([("dangerous",)], severity)

    def test_pyrrolidinophenones_never_ride_the_empathogen_bucket(self):
        """MDPV and the α-PVP family are pure reuptake blockers, SERT-sparing. Class
        them as empathogens and they inherit the MDMA rules — the SSRI blunting
        readout and the MAOI serotonin-toxicity danger — for a serotonergic action
        they do not have. Naphyrone is the measured exception and is not a template."""
        wrong = self.db.execute(
            "SELECT name, drug_class FROM substance_interaction_classes"
            " WHERE name IN ('mdpv', 'alpha-pvp', 'alpha-php', 'alpha-pihp', 'mdpbp', 'mdppp')"
            "   AND drug_class IN ('empathogen', 'serotonergic')"
        ).fetchall()
        self.assertEqual(wrong, [], f"pyrrolidinophenones classed serotonergically: {wrong}")

    def test_every_substance_category_has_an_interaction_class(self):
        """A category with no row falls back to `other`, which participates in no
        rule — so a missing row makes every substance under it invisible to the
        checker with nothing on screen to say so."""
        categories = {r[0] for r in self.db.execute("SELECT DISTINCT category FROM categories")}
        mapped = {
            r[0] for r in self.db.execute("SELECT category FROM category_interaction_classes")
        }
        self.assertEqual(set(), categories - mapped, f"unmapped categories: {categories - mapped}")

    def test_tolerance_modulation_edges_attenuate(self):
        """`mu_factor` scales tolerance DEVELOPMENT: below 1 attenuates, above 1
        accelerates, and exactly 1 is an edge that claims a modulation and does
        nothing.

        The table is empty today, and that is a result rather than a gap — see
        `tolerance-modulation.json`'s `withdrawn`. An edge scales an engine output
        by a number no reader ever sees, which is why the gate here is on the
        citation rather than on the row count: an uncited edge is invisible in a
        way an uncited displayed value is not."""
        edges = self.db.execute(
            "SELECT modulator_class, affected_class, mu_factor, confidence, citation_id"
            "  FROM tolerance_modulation"
        ).fetchall()
        for modulator, affected, mu, confidence, citation in edges:
            self.assertGreater(mu, 0, f"{modulator}->{affected} has a non-positive mu")
            self.assertNotEqual(1.0, mu, f"{modulator}->{affected} modulates by nothing")
            self.assertIn(confidence, ("low", "moderate", "high"))
            self.assertIsNotNone(citation, f"{modulator}->{affected} scales the engine uncited")

    def test_enzyme_modulator_vocabulary_is_closed(self):
        """Origin, direction and strength each become a word in a rendered sentence,
        so a value outside the vocabulary would drop the whole rule at read time
        rather than fail where anyone can see it."""
        bad = self.db.execute(
            "SELECT modulator_id, origin, direction, strength FROM enzyme_modulators"
            " WHERE origin NOT IN ('substance', 'context', 'self')"
            "    OR direction NOT IN ('inhibits', 'induces')"
            "    OR strength NOT IN ('weak', 'moderate', 'strong')"
        ).fetchall()
        self.assertEqual(bad, [], f"enzyme_modulators rows outside the vocabulary: {bad}")

    def test_enzyme_modulator_enzymes_are_cleared_by_something(self):
        """The substrate side is derived from `metabolism`, never curated. A rule
        naming an enzyme no metabolism row mentions can never fire, so it would ship
        as invisible dead data instead of a readout."""
        for modulator_id, enzyme in self.db.execute(
            "SELECT modulator_id, enzyme FROM enzyme_modulators"
        ).fetchall():
            (count,) = self.db.execute(
                "SELECT COUNT(*) FROM metabolism WHERE upper(enzyme) LIKE ?",
                (f"%{enzyme.upper()}%",),
            ).fetchone()
            self.assertGreater(count, 0, f"{modulator_id}: nothing is cleared by {enzyme}")

    def test_enzyme_modulator_matchers_track_origin(self):
        """A context flag (grapefruit, tobacco smoke) is never logged as a dose and
        must carry no matchers; a drug or self rule is unreachable without them."""
        rows = self.db.execute(
            "SELECT m.modulator_id, m.origin, COUNT(p.matcher)"
            "  FROM enzyme_modulators m"
            "  LEFT JOIN pharmacology_matchers p"
            "    ON p.relation = 'enzyme-modulator' AND p.owner_id = m.modulator_id"
            " GROUP BY m.modulator_id, m.origin"
        ).fetchall()
        self.assertTrue(rows, "enzyme_modulators is empty")
        for modulator_id, origin, matchers in rows:
            if origin == "context":
                self.assertEqual(matchers, 0, f"{modulator_id} is a context flag with matchers")
            else:
                self.assertGreater(
                    matchers, 0, f"{modulator_id} has no matchers to recognize it by"
                )

    def test_armodafinil_and_modafinil_stay_separate_rules(self):
        """Armodafinil is an *alias row* on Modafinil in `substances`, so a modulator
        table keyed on substance_id would merge two rules that carry different names
        and different copy. Identity is the curated id; this is the row pair that
        proves it, and the reason `substance_id` here is provenance rather than a key."""
        rows = dict(
            self.db.execute(
                "SELECT modulator_id, substance_id FROM enzyme_modulators"
                " WHERE modulator_id IN ('modafinil', 'armodafinil')"
            ).fetchall()
        )
        self.assertEqual(set(rows), {"modafinil", "armodafinil"})
        self.assertEqual(rows["modafinil"], rows["armodafinil"])

    def test_combination_metabolites_are_pairs(self):
        """Two non-empty precursor slots minimum. With one slot the species is an
        ordinary metabolite of that drug and belongs in `metabolism`, where it would
        be modeled rather than merely disclosed."""
        for (combination_id,) in self.db.execute(
            "SELECT combination_id FROM combination_metabolites"
        ).fetchall():
            slots = self.db.execute(
                "SELECT slot, COUNT(*) FROM pharmacology_matchers"
                " WHERE relation = 'combination-precursor' AND owner_id = ?"
                " GROUP BY slot",
                (combination_id,),
            ).fetchall()
            self.assertGreaterEqual(
                len(slots), 2, f"{combination_id} has fewer than two precursor slots"
            )
            for slot, count in slots:
                self.assertGreater(count, 0, f"{combination_id} slot {slot} is empty")

    def test_conditional_metabolism_rows_name_a_declared_combination(self):
        """A metabolite that forms only alongside a second drug is kept off the
        parent's own page by this flag, so a flag pointing at nothing would put
        cocaethylene back on cocaine's page as an unconditional metabolite."""
        orphans = self.db.execute(
            "SELECT m.id, m.metabolite_name, m.conditional_combination_id"
            "  FROM metabolism m"
            "  LEFT JOIN combination_metabolites c"
            "    ON c.combination_id = m.conditional_combination_id"
            " WHERE m.conditional_combination_id IS NOT NULL AND c.combination_id IS NULL"
        ).fetchall()
        self.assertEqual(orphans, [], f"conditional rows with no combination: {orphans}")

    def test_conditional_flag_marks_the_named_species_only(self):
        """Whole-name comparison, never a substring: "dexmethylphenidate" contains
        "ethylphenidate", and a LIKE would mark serdexmethylphenidate's ordinary
        metabolite as one that needs alcohol to form."""
        rows = self.db.execute(
            "SELECT m.metabolite_name, c.metabolite_name"
            "  FROM metabolism m"
            "  JOIN combination_metabolites c ON c.combination_id = m.conditional_combination_id"
        ).fetchall()
        for flagged, species in rows:
            self.assertEqual(
                flagged.lower().split("(")[0].strip(),
                species.lower(),
                f"{flagged!r} was flagged as {species!r}",
            )
        (cocaethylene,) = self.db.execute(
            "SELECT COUNT(*) FROM metabolism WHERE conditional_combination_id = 'cocaethylene'"
        ).fetchone()
        self.assertGreater(cocaethylene, 0, "cocaine's cocaethylene row lost its conditional flag")

    def test_pharmacology_matchers_keep_their_relations_apart(self):
        """One table, one discriminator. The relations answer different questions —
        which drug is this rule about, versus which slot of a reaction this name
        fills — and merging them is the correctness bug the column exists to prevent."""
        unknown = self.db.execute(
            "SELECT DISTINCT relation FROM pharmacology_matchers"
            " WHERE relation NOT IN ('enzyme-modulator', 'combination-precursor')"
        ).fetchall()
        self.assertEqual(unknown, [], f"undeclared matcher relations: {unknown}")
        uncased = self.db.execute(
            "SELECT relation, owner_id, matcher FROM pharmacology_matchers WHERE matcher != lower(matcher)"
        ).fetchall()
        self.assertEqual(uncased, [], f"matchers must be lowercased: {uncased}")
        orphans = self.db.execute(
            "SELECT p.relation, p.owner_id FROM pharmacology_matchers p"
            "  LEFT JOIN enzyme_modulators m ON m.modulator_id = p.owner_id"
            "  LEFT JOIN combination_metabolites c ON c.combination_id = p.owner_id"
            " WHERE m.modulator_id IS NULL AND c.combination_id IS NULL"
        ).fetchall()
        self.assertEqual(orphans, [], f"matchers with no owner: {orphans}")

    # ---- withdrawal_timing_bands / withdrawal_acting_class ----------------
    #
    # Source throughout: Navarrete F, Garcia-Gutierrez MS, Gasparyan A, Manzanares J.
    # Benzodiazepine Dependence: Clinical and Molecular Aspects, Preventive Strategies
    # and Therapeutic Approaches. Int J Mol Sci. 2026;27(3):1430 (doi:10.3390/ijms27031430),
    # read in full. Table 2 is the half-life classification of BZDs; Sec. 5.4 is the
    # withdrawal syndrome.

    def test_withdrawal_bands_tile_the_half_life_line(self):
        """Sorted by lower bound the intervals must start at zero, meet edge to edge,
        and end unbounded. A gap leaves a half-life that belongs to no band and a drug
        that renders under nothing; an overlap makes the answer depend on row order."""
        rows = self.db.execute(
            "SELECT band, min_half_life_minutes, max_half_life_minutes"
            "  FROM withdrawal_timing_bands ORDER BY min_half_life_minutes"
        ).fetchall()
        self.assertTrue(rows, "withdrawal_timing_bands is empty")
        self.assertEqual(rows[0][1], 0.0, "the shortest band must start at zero")
        self.assertIsNone(rows[-1][2], "the longest-acting band must be unbounded")
        for (lower_band, _, lower_max), (upper_band, upper_min, _) in zip(
            rows, rows[1:], strict=False
        ):
            self.assertEqual(lower_max, upper_min, f"{lower_band} does not meet {upper_band}")

    def test_withdrawal_band_windows_are_cited_and_lengthen(self):
        """A timing window ships only with a citation stating it, and across bands a longer
        half-life must peak later. The screen's own footer makes that second claim, so a row
        order breaking it would put the table and the sentence beneath it in contradiction.

        A band may carry no window at all — the intermediate one does, because Rickels 1990
        measured a short and a long arm and there is no middle one to take a peak from. That
        is the whole point of the columns being nullable: interpolating between two measured
        arms would invent a third."""
        rows = self.db.execute(
            "SELECT band, peak_min_hours, peak_max_hours, citation_id"
            "  FROM withdrawal_timing_bands ORDER BY min_half_life_minutes"
        ).fetchall()
        self.assertTrue(rows, "withdrawal_timing_bands is empty")
        windowed = []
        for band, peak_lo, peak_hi, citation in rows:
            if peak_lo is None and peak_hi is None:
                self.assertIsNone(citation, f"{band} cites a source for a window it does not have")
                continue
            self.assertIsNotNone(peak_lo, f"{band} has half a window")
            self.assertIsNotNone(peak_hi, f"{band} has half a window")
            self.assertLessEqual(peak_lo, peak_hi, f"{band} peak window runs backwards")
            self.assertIsNotNone(citation, f"{band} shows a peak window with no source")
            windowed.append((band, peak_lo))
        self.assertGreaterEqual(len(windowed), 2, "no band carries a sourced peak window")
        for (shorter, lo), (longer, hi) in zip(windowed, windowed[1:], strict=False):
            self.assertLess(lo, hi, f"{longer} peaks no later than {shorter}")

    def test_withdrawal_rows_are_cited_or_say_why_not(self):
        """A row may decline the citation, and several here do — the intermediate band has
        no measured arm to take a window from, and NAV26 Table 2 places oxazepam in a
        different band than the app shows. What it may not do is decline silently: an
        uncited row with no note reads on screen exactly like a sourced one."""
        for table in ("withdrawal_timing_bands", "withdrawal_acting_class"):
            silent = self.db.execute(
                f"SELECT band FROM {table}"
                "  WHERE citation_id IS NULL AND (notes IS NULL OR notes = '')"
            ).fetchall()
            self.assertEqual(silent, [], f"{table} rows uncited with no note: {silent}")

    def test_withdrawal_acting_class_names_a_defined_band(self):
        """A floor pointing at a band the other table does not define renders as a drug
        classified into nothing."""
        orphans = self.db.execute(
            "SELECT s.canonical_name, w.band"
            "  FROM withdrawal_acting_class w JOIN substances s ON s.id = w.substance_id"
            " WHERE w.band NOT IN (SELECT band FROM withdrawal_timing_bands)"
        ).fetchall()
        self.assertEqual(orphans, [], f"acting classes naming no band: {orphans}")

    def test_withdrawal_acting_class_matches_table_2(self):
        """The floors the review's Table 2 does support, checked against it by name.
        Table 2 groups: Ultra-Short (triazolam, t-half 1.5-5.5 h), Short (alprazolam
        12-15 h, lorazepam 10-20 h), Intermediate (bromazepam 11-22 h), Long
        (chlordiazepoxide 40-100 h, diazepam 40-200 h, clonazepam 18-50 h).

        Temazepam and oxazepam are deliberately absent from this check: the review does
        not list temazepam at all, and it lists oxazepam under Short Acting while the app
        shows intermediate. Both rows decline the citation and record the gap in `notes`
        — see test_withdrawal_rows_are_cited_or_say_why_not."""
        expected = {
            "triazolam": "short",
            "alprazolam": "short",
            "lorazepam": "short",
            "bromazepam": "intermediate",
            "diazepam": "long",
            "chlordiazepoxide": "long",
            "clonazepam": "long",
        }
        rows = dict(
            self.db.execute(
                "SELECT lower(s.canonical_name), w.band"
                "  FROM withdrawal_acting_class w JOIN substances s ON s.id = w.substance_id"
            ).fetchall()
        )
        for name, band in expected.items():
            self.assertEqual(rows.get(name), band, f"{name} is not in the {band} band")

    def test_withdrawal_floor_carries_chlordiazepoxide(self):
        """The row the whole floor mechanism exists for. Chlordiazepoxide's own half-life
        in this database is ~10 h, which the band boundaries read as short; the review's
        Table 2 puts it at 40-100 h with active metabolites, and the nordazepam tail is
        why its withdrawal behaves long. Lose this row and the misclassification is
        invisible on screen."""
        band, parent = self.db.execute(
            "SELECT w.band, ("
            "  SELECT MIN(h.half_life_minutes) FROM half_lives h"
            "   WHERE h.substance_id = w.substance_id)"
            "  FROM withdrawal_acting_class w JOIN substances s ON s.id = w.substance_id"
            " WHERE lower(s.canonical_name) = 'chlordiazepoxide'"
        ).fetchone()
        self.assertEqual(band, "long")
        boundary = self.db.execute(
            "SELECT min_half_life_minutes FROM withdrawal_timing_bands WHERE band = 'long'"
        ).fetchone()[0]
        self.assertLess(
            parent, boundary, "chlordiazepoxide no longer needs a floor — re-derive this test"
        )

    # ---- taper_interventions ----------------------------------------------

    def test_taper_interventions_have_a_known_verdict(self):
        """The verdict decides which half of the screen a row lands in, and the ledger's
        point is that the half where nothing worked is listed as prominently as the half
        where something did. An unknown verdict drops the row off both."""
        bad = self.db.execute(
            "SELECT intervention, verdict FROM taper_interventions"
            " WHERE verdict NOT IN ('supported', 'not-supported')"
        ).fetchall()
        self.assertEqual(bad, [], f"taper_interventions with an unknown verdict: {bad}")
        for verdict in ("supported", "not-supported"):
            count = self.db.execute(
                "SELECT COUNT(*) FROM taper_interventions WHERE verdict = ?", (verdict,)
            ).fetchone()[0]
            self.assertGreater(count, 0, f"no {verdict} interventions")

    def test_taper_interventions_are_cited(self):
        """Every row is a claim about what a clinical trial found. An uncited one cannot
        be checked, and the reader has no way to tell it apart from a sourced row."""
        uncited = self.db.execute(
            "SELECT intervention FROM taper_interventions WHERE citation_id IS NULL"
        ).fetchall()
        self.assertEqual(uncited, [], f"uncited taper_interventions: {[r[0] for r in uncited]}")

    def test_taper_intervention_trial_arithmetic(self):
        """Values read out of the review, section by section. Sec. 8.3.2 imipramine
        n = 107; Sec. 8.3.1 valproate n = 78, pregabalin n = 106 (the one controlled
        trial) and carbamazepine three trials, gabapentin n = 19; Sec. 8.3.3 melatonin
        three trials; Sec. 8.3.4 buspirone four trials, propranolol n = 40; Sec. 8.3.5
        flumazenil two trials, lithium n = 244, progesterone n = 40, magnesium aspartate
        n = 144, ondansetron n = 108."""
        expected = {
            "imipramine": (107, None),
            "valproate": (78, None),
            "pregabalin": (106, 1),
            "carbamazepine": (None, 3),
            "gabapentin": (19, None),
            "melatonin": (None, 3),
            "buspirone": (None, 4),
            "propranolol": (40, 1),
            "flumazenil": (None, 2),
            "lithium": (244, None),
            "progesterone": (40, None),
            "magnesium-aspartate": (144, None),
            "ondansetron": (108, None),
        }
        rows = {
            name: (n, k)
            for name, n, k in self.db.execute(
                "SELECT intervention, sample_size, trial_count FROM taper_interventions"
            )
        }
        for name, values in expected.items():
            self.assertEqual(rows.get(name), values, f"{name} trial arithmetic")

    def test_taper_interventions_that_rest_on_synthesis_carry_no_n(self):
        """CBT and the taper itself are the review's syntheses, not single studies, and
        the long-acting switch is the one strategy it reports NO trial of. An n on any of
        them would present a synthesis as a trial."""
        for name in ("cbt-plus-taper", "gradual-taper", "long-acting-switch"):
            row = self.db.execute(
                "SELECT sample_size, trial_count FROM taper_interventions WHERE intervention = ?",
                (name,),
            ).fetchone()
            self.assertIsNotNone(row, f"{name} is missing")
            self.assertEqual(row, (None, None), f"{name} claims trial arithmetic it has none of")

    def test_by_volume_dosing_ships_alcohol_with_a_usable_conversion(self):
        """The by-volume panel presents `grams = volume x (ABV/100) x density` as exact
        arithmetic, so a missing or non-positive density is not a degraded reading — it
        turns every measured drink into 0 g with nothing on screen to notice.

        Density: 0.789 g/mL is the reference-table value for anhydrous ethanol at 20 C
        (CRC Handbook, Physical Constants of Organic Compounds), which is also what the
        OIML R 22 alcoholometric tables the %ABV convention rests on assume.
        """
        rows = self.db.execute(
            "SELECT s.canonical_name, b.concentration_kind, b.canonical_unit,"
            "       b.density_g_per_ml, b.standard_unit_mass, b.standard_unit_label"
            "  FROM by_volume_dosing b JOIN substances s ON s.id = b.substance_id"
        ).fetchall()
        self.assertTrue(rows, "by_volume_dosing is empty — the By-Drink panel has no adopter")
        names = {r[0] for r in rows}
        self.assertIn("Alcohol", names, f"no by-volume row for Alcohol: {sorted(names)}")
        for name, kind, unit, density, mass, label in rows:
            self.assertIn(
                kind,
                ("percent_by_volume", "mass_per_volume"),
                f"{name}: unrenderable concentration kind",
            )
            self.assertTrue(unit, f"{name}: no canonical unit to store the converted mass in")
            if kind == "percent_by_volume":
                # grams = volume x (ABV/100) x density — undefined without density.
                self.assertIsNotNone(density, f"{name}: percent-by-volume with no density")
                self.assertGreater(density, 0, f"{name}: non-positive density")
            else:
                # mass = volume x concentration(mg/mL) — no density term; the
                # concentration is user-entered, so no shipped default belongs here.
                self.assertIsNone(density, f"{name}: mass-per-volume must not ship a density")
            if name == "Alcohol":
                self.assertEqual(kind, "percent_by_volume")
                self.assertAlmostEqual(density, 0.789, places=3)
                self.assertEqual(mass, 14, "a US standard drink is 14 g of ethanol (NIAAA)")
                self.assertEqual(label, "drink")

    def test_by_volume_standard_unit_is_cited(self):
        """The standard-drink mass is a convention a reader may compare their own
        country's unit against (UK 8 g, Australia 10 g), so it names its source. The
        density deliberately carries none — a reference-table physical constant has no
        paper behind it, and its provenance is stated in the row's notes instead."""
        rows = self.db.execute(
            "SELECT s.canonical_name, b.standard_unit_mass, b.standard_unit_citation_id, b.notes"
            "  FROM by_volume_dosing b JOIN substances s ON s.id = b.substance_id"
        ).fetchall()
        for name, mass, citation_id, notes in rows:
            if mass is not None:
                self.assertIsNotNone(citation_id, f"{name}: uncited standard-unit mass")
            self.assertTrue(notes, f"{name}: no notes stating where the density comes from")

    def test_drink_presets_are_orderable_and_positive(self):
        """Presets are the chips the By-Drink panel and the watch both log from. A
        non-positive volume or strength would log a zero-gram drink from a normal tap."""
        rows = self.db.execute(
            "SELECT s.canonical_name, p.kind, p.volume_ml, p.default_strength, p.rank"
            "  FROM drink_presets p JOIN substances s ON s.id = p.substance_id"
            " ORDER BY p.substance_id, p.rank"
        ).fetchall()
        self.assertTrue(rows, "drink_presets is empty — the By-Drink panel has no chips")
        for name, kind, volume, strength, _rank in rows:
            self.assertGreater(volume, 0, f"{name}/{kind}: non-positive volume")
            self.assertGreater(strength, 0, f"{name}/{kind}: non-positive strength")
        parents = {
            r[0]
            for r in self.db.execute(
                "SELECT s.canonical_name FROM by_volume_dosing b"
                "  JOIN substances s ON s.id = b.substance_id"
            ).fetchall()
        }
        orphans = {name for name, *_ in rows} - parents
        self.assertEqual(orphans, set(), f"drink presets with no by-volume parent: {orphans}")

    def test_zero_order_kinetics_are_positive_and_cited(self):
        """A row here is what switches a substance onto the dose-scaled linear-decline
        curve, so every parameter must be able to draw one. A zero or negative Vmax, ka
        or reference weight leaves the substance declared zero-order with a body content
        that never peaks and never clears — a flat line where the app has already
        committed to a curve.

        Ethanol: Vmax 95 +/- 25 mg/min (Norberg, Gabrielsson, Jones & Hahn 2000,
        Br J Clin Pharmacol 49(5):399-408, PMID 10792196 — a population mean over 16
        subjects, quoted whole-body). The 60 kg anchor is the app's default profile
        weight, not the paper's; the paper dosed intravenously and reports no oral ka.
        """
        rows = self.db.execute(
            "SELECT s.canonical_name, z.vmax_mg_per_min, z.vmax_reference_weight_kg,"
            "       z.ka_per_min, z.citation_id, z.notes"
            "  FROM zero_order_kinetics z JOIN substances s ON s.id = z.substance_id"
        ).fetchall()
        self.assertTrue(rows, "zero_order_kinetics is empty — no substance draws the alcohol curve")
        names = {r[0] for r in rows}
        self.assertIn("Alcohol", names, f"no zero-order row for Alcohol: {sorted(names)}")
        for name, vmax, reference_weight, ka, citation_id, notes in rows:
            self.assertGreater(vmax, 0, f"{name}: non-positive Vmax")
            self.assertGreater(reference_weight, 0, f"{name}: non-positive reference weight")
            self.assertGreater(ka, 0, f"{name}: non-positive ka")
            self.assertIsNotNone(citation_id, f"{name}: uncited zero-order kinetics")
            self.assertTrue(
                notes, f"{name}: no notes saying what the paper does and does not cover"
            )
            if name == "Alcohol":
                self.assertEqual(vmax, 95)
                self.assertEqual(reference_weight, 60)

    def test_food_effects_are_cited_and_carry_one_generic(self):
        """Every row moves a curve the user sees, so every row is cited and none is
        negative (a meal cannot empty the stomach sooner). Exactly one generic row
        (NULL substance) stands in for everything unstudied.

        Adderall XR: Tmax 5.2 h fasted -> 7.7 h after a high-fat meal for
        d-amphetamine (Adderall XR label 12.3, DailyMed setid
        aff45863-ffe1-4d4f-8acf-c7081512a6c0). Methylphenidate IR: median Tmax
        2.0 h fed and fasted (Katzman 2020, doi:10.1097/JCP.0000000000001277), the
        row that proves a 0 overrides the generic delay.
        """
        rows = self.db.execute(
            "SELECT s.canonical_name, f.product, f.tmax_delay_min, f.citation_id"
            "  FROM food_effects f LEFT JOIN substances s ON s.id = f.substance_id"
        ).fetchall()
        generic = [r for r in rows if r[0] is None]
        self.assertEqual(len(generic), 1, f"expected one generic food-effect row: {generic}")
        for name, product, delay, citation_id in rows:
            label = f"{name or 'generic'}/{product or 'base'}"
            self.assertGreaterEqual(delay, 0, f"{label}: negative delay")
            self.assertIsNotNone(citation_id, f"{label}: uncited food effect")
        by_key = {(r[0], r[1]): r[2] for r in rows}
        self.assertEqual(by_key.get(("Amphetamine", "adderall xr")), 150)
        self.assertEqual(by_key.get(("Methylphenidate", None)), 0)
        self.assertNotIn(
            ("Alcohol", None), by_key, "alcohol's curve is zero-order and takes no onset delay"
        )

    def test_zero_order_bioavailability_is_not_duplicated(self):
        """F lives in `pk_routes` like every other PK field, and the app pairs it with
        these rows at read time. A bioavailability column here would be a second answer
        to a question the database already answers, which is the fork this table was
        added to end."""
        columns = {
            r[1] for r in self.db.execute("PRAGMA table_info(zero_order_kinetics)").fetchall()
        }
        self.assertNotIn("bioavailability", columns)
        self.assertNotIn("bioavailability_pct", columns)
        rows = self.db.execute(
            "SELECT s.canonical_name FROM zero_order_kinetics z"
            "  JOIN substances s ON s.id = z.substance_id"
            " WHERE NOT EXISTS ("
            "   SELECT 1 FROM pk_routes p"
            "    WHERE p.substance_id = z.substance_id AND p.route = 'oral'"
            "      AND p.bioavailability_pct IS NOT NULL)"
        ).fetchall()
        self.assertEqual(
            rows,
            [],
            "zero-order substances with no oral bioavailability to pair with "
            f"(their curves fall back to F = 1): {[r[0] for r in rows]}",
        )

    def test_saturable_kinetics_is_quantitative_or_qualitative_but_never_half(self):
        """Km, Vmax and its basis arrive together or not at all.

        The app decides whether to *draw a curve* off exactly that trio. A row with a
        Km and no Vmax would either drop silently out of the tool or, worse, reach the
        integrator with a rate nobody supplied.
        """
        bad = self.db.execute(
            "SELECT s.canonical_name, k.km_mg_per_l, k.vmax, k.vmax_basis"
            "  FROM saturable_kinetics k JOIN substances s ON s.id = k.substance_id"
            " WHERE (k.km_mg_per_l IS NULL) != (k.vmax IS NULL)"
            "    OR (k.vmax IS NULL) != (k.vmax_basis IS NULL)"
        ).fetchall()
        self.assertEqual(bad, [], f"half-filled saturable_kinetics rows: {bad}")

    def test_saturable_kinetics_values_match_their_sources(self):
        """The shipped constants, each against the paper the row cites.

        Ethanol Vmax 95 mg/min and Km 27 mg/L are Norberg 2000's IV-primary values
        (PMID 10792196). The 90 mg/L Km that circulates in teaching material is stated
        by none of the primaries and must never appear here. Phenytoin's Km ~5.7 mg/L
        and Vmax ~7 mg/kg/day are the adult population means (Ludden 1977, PMID 837647;
        Ismail 1990, PMID 2089048), and the clinical hallmark is that Km sits BELOW the
        10-20 mg/L therapeutic range.
        """
        rows = {
            name.lower(): (km, vmax, basis)
            for name, km, vmax, basis in self.db.execute(
                "SELECT s.canonical_name, k.km_mg_per_l, k.vmax, k.vmax_basis"
                "  FROM saturable_kinetics k JOIN substances s ON s.id = k.substance_id"
            )
        }
        self.assertEqual(rows["alcohol"], (27.0, 95.0, "whole_body_mg_per_min"))
        self.assertEqual(rows["phenytoin"], (5.7, 7.0, "mg_per_kg_per_day"))
        self.assertLess(
            rows["phenytoin"][0], 10, "phenytoin Km must sit below the therapeutic range"
        )
        # GHB's only published constants are rat and in-vitro (grade D). Shipping one
        # would draw a human curve from an animal number.
        self.assertEqual(rows["ghb"], (None, None, None))

    def test_saturable_kinetics_never_grows_a_bioavailability_column(self):
        """Oral F has one home, `pk_routes`, and this table must not fork it.

        Vd is carried here because it is genuinely a different quantity under the same
        name (total body water against the forensic Widmark volume). F is not: a copy
        here would go stale the moment someone corrects a substance's bioavailability
        where it actually lives.
        """
        columns = {row[1] for row in self.db.execute("PRAGMA table_info(saturable_kinetics)")}
        self.assertNotIn("bioavailability", columns)
        self.assertNotIn("bioavailability_pct", columns)
        self.assertIn("vd_l_per_kg", columns)

    def test_saturable_kinetics_rows_are_cited(self):
        """Every profile names its source, quantitative or not — the qualitative rows
        make a mechanism claim ("this saturates, in this direction") that a reader has
        the same right to check as a number."""
        uncited = self.db.execute(
            "SELECT s.canonical_name"
            "  FROM saturable_kinetics k JOIN substances s ON s.id = k.substance_id"
            " WHERE k.citation_id IS NULL OR TRIM(k.citation_text) = ''"
        ).fetchall()
        self.assertEqual(uncited, [], f"uncited saturable_kinetics rows: {[r[0] for r in uncited]}")

    def test_gabapentin_bioavailability_falls_with_dose(self):
        """The FDA NEURONTIN label's F-vs-dose table (PMID 9714500 for the carrier
        mechanism): ~60% at 900 mg/day down to ~27% at 4800 mg/day.

        The direction is the whole claim. An inversion would turn the benign
        sub-proportional ceiling into a supralinear one and reverse what the tool says
        about taking more.
        """
        points = self.db.execute(
            "SELECT b.dose_mg, b.bioavailability_pct"
            "  FROM bioavailability_by_dose b JOIN substances s ON s.id = b.substance_id"
            " WHERE lower(s.canonical_name) = 'gabapentin' AND b.dose_basis = 'per_day'"
            " ORDER BY b.dose_mg ASC"
        ).fetchall()
        self.assertEqual(
            points,
            [(900.0, 60.0), (1200.0, 47.0), (2400.0, 34.0), (3600.0, 33.0), (4800.0, 27.0)],
        )
        f_values = [f for _, f in points]
        self.assertEqual(
            f_values, sorted(f_values, reverse=True), "gabapentin F must not rise with dose"
        )

    def test_pregabalin_bioavailability_is_flat(self):
        """The teaching counterpoint (Bockbrader 2010, PMID 20818832): the same drug
        class stays ~90% absorbed at any dose. A sloped pregabalin line would erase the
        contrast the chart exists to make."""
        f_values = [
            f
            for (f,) in self.db.execute(
                "SELECT b.bioavailability_pct"
                "  FROM bioavailability_by_dose b JOIN substances s ON s.id = b.substance_id"
                " WHERE lower(s.canonical_name) = 'pregabalin'"
            )
        ]
        self.assertTrue(f_values, "pregabalin carries no bioavailability_by_dose rows")
        self.assertEqual(set(f_values), {90.0})

    def test_bioavailability_by_dose_is_bounded_and_cited(self):
        bad = self.db.execute(
            "SELECT s.canonical_name, b.dose_mg, b.bioavailability_pct"
            "  FROM bioavailability_by_dose b JOIN substances s ON s.id = b.substance_id"
            " WHERE b.bioavailability_pct <= 0 OR b.bioavailability_pct > 100"
            "    OR b.dose_mg <= 0 OR b.citation_id IS NULL OR TRIM(b.citation_text) = ''"
        ).fetchall()
        self.assertEqual(bad, [], f"out-of-range or uncited bioavailability rows: {bad}")

    def test_sert_attenuation_band_matches_the_systematic_review(self):
        """SSRI pretreatment attenuates MDMA's subjective effects ~30-80%, pooled across
        the controlled human studies by Sarparast 2022 (doi:10.1007/s00213-022-06083-y).

        A range and not a point: the relation between transporter occupancy and
        subjective blunting is not 1:1. Widening or collapsing it would claim a
        precision the evidence does not have, and inverting it would render backwards.
        """
        row = self.db.execute(
            "SELECT a.reduction_low, a.reduction_high, a.confidence, c.doi"
            "  FROM attenuation_bands a LEFT JOIN citations c ON c.id = a.citation_id"
            " WHERE a.transporter = 'sert'"
        ).fetchone()
        self.assertIsNotNone(row, "attenuation_bands carries no SERT row")
        low, high, confidence, doi = row
        self.assertEqual((low, high), (0.30, 0.80))
        self.assertEqual(confidence, "high")
        self.assertEqual(doi, "10.1007/s00213-022-06083-y")

    def test_attenuation_bands_are_ordered_fractions(self):
        bad = self.db.execute(
            "SELECT transporter, reduction_low, reduction_high FROM attenuation_bands"
            " WHERE NOT (reduction_low > 0 AND reduction_low < reduction_high"
            "            AND reduction_high <= 1)"
        ).fetchall()
        self.assertEqual(bad, [], f"malformed attenuation bands: {bad}")

    def test_model_calibrated_flag_names_the_five_calibrated_stimulants(self):
        """The engine's anchor set. It gates whether Effect Estimates surfaces at all,
        so a substance appearing here that nobody calibrated would let the app present
        a modeled curve as if it had been validated."""
        names = {
            name.lower()
            for (name,) in self.db.execute(
                "SELECT s.canonical_name FROM substance_flags f"
                "  JOIN substances s ON s.id = f.substance_id"
                " WHERE f.flag = 'model-calibrated'"
            )
        }
        self.assertEqual(
            names,
            {"amphetamine", "lisdexamfetamine", "methylphenidate", "2-mmc", "3-mmc", "mephedrone"},
        )

    def test_active_ingredient_points_at_a_real_substance_and_never_at_itself(self):
        """A preparation borrows its molecule's pharmacology. A self-reference would
        loop the resolve, and a dangling id would send every pharmacology read to
        nothing at all — worse than the preparation speaking for itself."""
        rows = self.db.execute(
            "SELECT s.canonical_name, i.canonical_name"
            "  FROM substances s LEFT JOIN substances i"
            "    ON i.id = s.active_ingredient_substance_id"
            " WHERE s.active_ingredient_substance_id IS NOT NULL"
        ).fetchall()
        self.assertTrue(rows, "no substance carries an active ingredient")
        for preparation, ingredient in rows:
            self.assertIsNotNone(ingredient, f"{preparation} points at a missing substance")
            self.assertNotEqual(preparation, ingredient, f"{preparation} points at itself")
        self.assertIn(("Cannabis", "THC"), rows)

    def test_class_reference_compounds_populated(self):
        families = self.db.execute(
            "SELECT family, COUNT(*) FROM class_reference_compounds GROUP BY family"
        ).fetchall()
        self.assertGreater(
            len(families),
            0,
            "class_reference_compounds table is empty",
        )
        for family, count in families:
            self.assertGreaterEqual(
                count,
                3,
                f"family {family!r} has fewer than 3 reference compounds",
            )

    def test_diazepam_equivalents_are_cited_or_inert(self):
        """A cited row raises the tolerance engine's confidence floor from
        `.unverified` to `.low` — an upgrade only a validated clinical
        equivalence earns. Every numeric row must carry a citation, and every
        Ashton-cited row must stay inside Ashton Table 1's bounds."""
        ashton = json.loads((_REPO / "data/curated/benzo-equivalence-ashton.json").read_text())
        table = {k.lower(): v for k, v in ashton["equivalentToTenMgDiazepam"].items()}
        supplemental = {
            e["substance"].lower(): e
            for e in ashton.get("supplementalEquivalents", [])
            if e.get("doseMg") is not None
        }
        rows = self.db.execute(
            "SELECT s.canonical_name, d.dose_mg, d.equivalent_diazepam_mg, d.citation_id, c.url"
            "  FROM diazepam_equivalents d"
            "  JOIN substances s ON s.id = d.substance_id"
            "  LEFT JOIN citations c ON c.id = d.citation_id"
            " WHERE d.dose_mg > 0"
        ).fetchall()
        self.assertTrue(rows, "diazepam_equivalents has no numeric rows")
        cited = 0
        for name, dose, equivalent, citation, url in rows:
            with self.subTest(name):
                self.assertIsNotNone(citation, f"{name} shipped uncited")
                cited += 1
                self.assertAlmostEqual(equivalent, 10.0, msg=f"{name} is not stated against 10 mg")
                if url == ashton["citation"]:
                    bounds = table.get(name.lower())
                    self.assertIsNotNone(bounds, f"{name} cites Ashton but is not in Table 1")
                    low, high = bounds
                    self.assertGreaterEqual(
                        dose, low - 1e-9, f"{name} {dose} below Ashton {low}-{high}"
                    )
                    self.assertLessEqual(
                        dose, high + 1e-9, f"{name} {dose} above Ashton {low}-{high}"
                    )
                else:
                    self.assertIn(
                        name.lower(),
                        supplemental,
                        f"{name} has non-Ashton citation outside supplementalEquivalents",
                    )
        self.assertGreater(cited, 20, "the Ashton citations stopped attaching")

    def test_benzodiazepine_ladder_rungs_ascend(self):
        """The duration ladder is drawn in curated rank order, so a rank that
        disagrees with the half-lives draws the ladder upside down — and every
        rung has to have a half-life at all, or the ladder loses a step
        silently."""
        rungs = self.db.execute(
            "SELECT s.canonical_name, MIN(h.half_life_minutes)"
            "  FROM class_reference_compounds r"
            "  JOIN substances s ON s.id = r.substance_id"
            "  LEFT JOIN half_lives h ON h.substance_id = s.id"
            " WHERE r.family = 'benzodiazepine'"
            " GROUP BY r.rank, s.canonical_name ORDER BY r.rank"
        ).fetchall()
        self.assertEqual(len(rungs), 6)
        for name, minutes in rungs:
            self.assertIsNotNone(minutes, f"ladder rung {name} has no half-life")
        for (earlier, low), (later, high) in zip(rungs, rungs[1:], strict=False):
            self.assertLessEqual(low, high, f"{earlier} ranks before {later} but outlasts it")

    def test_curated_half_lives_are_cited(self):
        """`half-lives.json` exists to hold numbers taken FROM a paper. A row
        without a citation is a bare number wearing a sourced row's clothes, and
        a row for a substance the DrugBank audit adjudicated as having no honest
        single value is that adjudication being quietly reversed."""
        path = _REPO / "data/curated/half-lives.json"
        if not path.exists():
            self.skipTest("no curated half-lives file")
        entries = json.loads(path.read_text()).get("entries", [])
        unresolvable = {
            entry["substance"].lower()
            for entry in json.loads(
                (_REPO / "data/curated/drugbank-adjudications.json").read_text()
            ).get("half_life_unresolvable", [])
        }
        for entry in entries:
            with self.subTest(entry["substance"]):
                self.assertTrue(entry.get("citation"), "no citation")
                self.assertTrue(entry.get("quote"), "no quoted sentence")
                self.assertGreater(entry["half_life_minutes"], 0)
                self.assertNotIn(entry["substance"].lower(), unresolvable)
        written = self.db.execute(
            "SELECT COUNT(*) FROM half_lives h"
            "  JOIN sources src ON src.id = h.source_id"
            " WHERE src.slug = 'peer-review-primary' AND h.citation_id IS NULL"
        ).fetchone()[0]
        self.assertEqual(written, 0, "a peer-review-primary half-life shipped without a citation")

    def test_clearance_fractions_do_not_exceed_100(self):
        over = self.db.execute(
            "SELECT s.canonical_name, m.citation_id, SUM(m.fraction_of_clearance_pct)"
            "  FROM metabolism m JOIN substances s ON s.id = m.substance_id"
            " WHERE m.fraction_of_clearance_pct IS NOT NULL"
            " GROUP BY m.substance_id, m.citation_id"
            " HAVING SUM(m.fraction_of_clearance_pct) > 100"
        ).fetchall()
        self.assertEqual(
            over,
            [],
            f"clearance fractions exceed 100% per (substance, citation): {over}",
        )

    def test_is_review_derived_from_pubmed_pubtype(self):
        pubtypes_path = Path(__file__).resolve().parents[3] / "data/sources/pubmed-pubtypes.json"
        if not pubtypes_path.exists():
            self.skipTest("pubmed-pubtypes.json not fetched")
        pubtypes = json.loads(pubtypes_path.read_text())
        review_types = {
            "Review",
            "Systematic Review",
            "Meta-Analysis",
            "Scoping Review",
            "Practice Guideline",
            "Guideline",
        }
        review_pmids = {
            pmid for pmid, types in pubtypes.items() if any(t in review_types for t in types)
        }
        if not review_pmids:
            return
        flagged = self.db.execute("SELECT COUNT(*) FROM citations WHERE is_review = 1").fetchone()[
            0
        ]
        self.assertGreater(
            flagged,
            0,
            "pubmed-pubtypes.json has reviews but no citation is flagged is_review=1",
        )


class TestClassWarnings(unittest.TestCase):
    """`class_warnings` against `data/curated/class-warnings.json` and the class
    write-ups. The class declaration is what puts the 5-HT2B warning on members
    whose bindings engage the receptor but who carry no warning row of their own."""

    KIND = "valvulopathy-5ht2b"

    @classmethod
    def setUpClass(cls):
        p = _REPO / "Piru/Data/piru-substances.sqlite"
        if not p.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(p)
        cls.curated = _load_curated("class-warnings")

    @classmethod
    def tearDownClass(cls):
        cls.db.close()

    def _decided(self) -> set[str]:
        lists = self.curated.get("declared", []) + self.curated.get("not_declared", [])
        return {e["class"] for e in lists if e["kind"] == self.KIND}

    def test_every_class_whose_safety_names_5ht2b_has_a_decision(self):
        """A class write-up that raises the valve concern either declares the
        warning or says why not — never silence."""
        naming = {
            slug
            for (slug, safety) in self.db.execute(
                "SELECT slug, shared_safety FROM class_contexts WHERE shared_safety IS NOT NULL"
            )
            if re.search(r"5-?HT\(?2B", safety, re.IGNORECASE)
        }
        self.assertTrue(naming, "no class write-up names 5-HT2B; the check is reading nothing")
        undecided = sorted(naming - self._decided())
        self.assertEqual(
            undecided, [], f"declare or list under not_declared in class-warnings.json: {undecided}"
        )

    def test_every_declaration_landed_with_a_citation(self):
        declared = {e["class"] for e in self.curated["declared"] if e["kind"] == self.KIND}
        rows = dict(
            self.db.execute(
                "SELECT cc.slug, (SELECT COUNT(*) FROM class_warning_citations c"
                "                  WHERE c.class_warning_id = w.id)"
                "  FROM class_warnings w JOIN class_contexts cc ON cc.id = w.class_context_id"
                " WHERE w.kind = ?",
                (self.KIND,),
            ).fetchall()
        )
        self.assertEqual(set(rows), declared)
        uncited = sorted(slug for slug, n in rows.items() if n == 0)
        self.assertEqual(uncited, [], f"class warnings without a citation: {uncited}")

    def test_not_declared_classes_carry_no_warning_and_give_a_reason(self):
        for entry in self.curated["not_declared"]:
            self.assertTrue(entry.get("reason", "").strip(), f"{entry['class']} gives no reason")
            row = self.db.execute(
                "SELECT 1 FROM class_warnings w JOIN class_contexts cc ON cc.id = w.class_context_id"
                " WHERE cc.slug = ? AND w.kind = ?",
                (entry["class"], entry["kind"]),
            ).fetchone()
            self.assertIsNone(
                row, f"{entry['class']} is listed as not declared but carries the warning"
            )

    def test_every_curated_exclusion_resolves_to_a_member(self):
        """An exclusion naming a substance that left the class is stale: the
        build counts it and skips it, and this keeps the file from rotting."""
        expected = sum(len(e.get("exclude") or []) for e in self.curated["declared"])
        landed = self.db.execute("SELECT COUNT(*) FROM class_warning_exclusions").fetchone()[0]
        self.assertEqual(
            landed, expected, "a class-warnings.json exclusion is not a member any more"
        )
        for excluded in self.curated["declared"]:
            for item in excluded.get("exclude") or []:
                self.assertTrue(
                    item.get("reason", "").strip(), f"{item['substance']} gives no reason"
                )

    def test_kinds_are_a_closed_vocabulary(self):
        known = set(self.curated["_meta"]["kinds"])
        kinds = {k for (k,) in self.db.execute("SELECT DISTINCT kind FROM class_warnings")}
        self.assertLessEqual(kinds, known)

    def test_the_lysergamides_and_phenethylamines_reach_their_unmeasured_members(self):
        """The audit's examples: LSD-family and NBOMe/DOx members with no 5-HT2B
        row of their own now carry the warning through their class."""
        rows = {
            name
            for (name,) in self.db.execute(
                "SELECT s.canonical_name FROM class_warnings w"
                "  JOIN substance_classes sc ON sc.class_context_id = w.class_context_id"
                "  JOIN substances s ON s.id = sc.substance_id"
                " WHERE w.kind = ? AND NOT EXISTS ("
                "   SELECT 1 FROM class_warning_exclusions x"
                "    WHERE x.class_warning_id = w.id AND x.substance_id = s.id)",
                (self.KIND,),
            )
        }
        for name in (
            "1P-LSD",
            "ALD-52",
            "25B-NBOH",
            "25G-NBOMe",
            "2C-D",
            "4-AcO-DMT",
            "MDMA",
            "5-MAPB",
        ):
            self.assertIn(name, rows)
        for name in ("Escaline", "Endomorphin-1", "Myristicin", "Amphetamine", "Phentermine"):
            self.assertNotIn(name, rows)


class TestNextContentVersion(unittest.TestCase):
    """Same-day rebuilds must mint distinct versions: the app keeps an opt-in
    downloaded copy over the bundle while the version string is not older."""

    def test_first_build_of_the_day(self):
        self.assertEqual(_mod.next_content_version("2026-09-01", "2026-08-31.2"), "2026-09-01.0")
        self.assertEqual(_mod.next_content_version("2026-09-01", None), "2026-09-01.0")

    def test_same_day_increments(self):
        self.assertEqual(_mod.next_content_version("2026-09-01", "2026-09-01.0"), "2026-09-01.1")
        self.assertEqual(_mod.next_content_version("2026-09-01", "2026-09-01.7"), "2026-09-01.8")

    def test_garbled_suffix_restarts(self):
        self.assertEqual(_mod.next_content_version("2026-09-01", "2026-09-01.x"), "2026-09-01.0")


class TestAliasOwners(unittest.TestCase):
    """A normalized alias several substances claim resolves to exactly one of
    them: a curated popularAliases claim, then data over a stub, then
    popularity, then name. The app's name index reads only `owns_key = 1`."""

    def _build(self):
        db = sqlite3.connect(":memory:")
        db.executescript(_mod.SCHEMA_SQL)
        build = Builder(db)
        build.seed_sources()
        return db, build

    def _sub(self, build, name, popularity, stub=0, popular_aliases=None):
        sid = build.upsert_substance(name, source_slug="piru-curated")
        build.cur.execute(
            "UPDATE substances SET popularity=?, is_stub=?, popular_aliases=? WHERE id=?",
            (popularity, stub, json.dumps(popular_aliases) if popular_aliases else None, sid),
        )
        return sid

    def _owner(self, db, key):
        rows = db.execute(
            "SELECT DISTINCT s.canonical_name FROM aliases a JOIN substances s ON s.id=a.substance_id "
            "WHERE a.alias_normalized=? AND a.owns_key=1",
            (key,),
        ).fetchall()
        return [r[0] for r in rows]

    def test_curated_claim_outranks_popularity_and_alphabet(self):
        db, build = self._build()
        ket = self._sub(build, "Ketamine", 0.5, popular_aliases=["Ket", "K"])
        clon = self._sub(build, "Clonazepam", 0.9)
        build._add_alias(clon, "K", "dosewiki")
        build._add_alias(ket, "K", "psychonautwiki")
        build.resolve_alias_owners(overrides={})
        self.assertEqual(self._owner(db, "k"), ["Ketamine"])
        # The losing claim stays on its row for display and search.
        self.assertEqual(
            db.execute(
                "SELECT owns_key FROM aliases WHERE substance_id=? AND alias_normalized='k'",
                (clon,),
            ).fetchone(),
            (0,),
        )

    def test_data_outranks_a_stub_then_popularity_then_name(self):
        db, build = self._build()
        hydro = self._sub(build, "Hydrocodone", 0.5)
        combo = self._sub(build, "Hydrocodone-Acetaminophen", 0.9, stub=1)
        for sid in (combo, hydro):
            build._add_alias(sid, "Vicodin", "pyrls")
        amph = self._sub(build, "Amphetamine", 0.8)
        meth = self._sub(build, "Methamphetamine", 0.9)
        for sid in (amph, meth):
            build._add_alias(sid, "Whiz", "drug.community")
        a = self._sub(build, "Alpha", 0.5)
        b = self._sub(build, "Beta", 0.5)
        for sid in (b, a):
            build._add_alias(sid, "Shared", "drug.community")
        build.resolve_alias_owners(overrides={})
        self.assertEqual(self._owner(db, "vicodin"), ["Hydrocodone"])
        self.assertEqual(self._owner(db, "whiz"), ["Methamphetamine"])
        self.assertEqual(self._owner(db, "shared"), ["Alpha"])

    def test_a_pinned_owner_outranks_every_other_rule(self):
        db, build = self._build()
        nab = self._sub(build, "Nabilone", 0.6)
        thc = self._sub(build, "THC", 0.9, popular_aliases=["Cesamet"])
        for sid in (thc, nab):
            build._add_alias(sid, "Cesamet", "drug.community")
        build.resolve_alias_owners(overrides={"cesamet": "Nabilone"})
        self.assertEqual(self._owner(db, "cesamet"), ["Nabilone"])

    def test_a_pin_naming_a_non_claimant_fails_the_build(self):
        _db, build = self._build()
        for name in ("Amphetamine", "Methamphetamine"):
            build._add_alias(self._sub(build, name, 0.5), "Whiz", "drug.community")
        with self.assertRaises(AssertionError):
            build.resolve_alias_owners(overrides={"whiz": "Cocaine"})

    def test_two_curated_claims_on_one_key_fail_the_build(self):
        _db, build = self._build()
        self._sub(build, "Amphetamine", 0.8, popular_aliases=["Speed"])
        self._sub(build, "Methamphetamine", 0.9, popular_aliases=["Speed"])
        with self.assertRaises(AssertionError):
            build.resolve_alias_owners(overrides={})


class TestModelOverridesAndFloor(unittest.TestCase):
    """The effect-engine override layer, its PD-inheritance relation, and the
    mechanism category floor, all relocated out of iOS Swift literals into the
    bundled DB. These gate that the move did not silently drop a row or let a
    floor headline assert what a floor may never assert."""

    @classmethod
    def setUpClass(cls):
        root = Path(__file__).resolve().parents[3]
        sqlite_path = root / "Piru/Data/piru-substances.sqlite"
        if not sqlite_path.exists():
            raise unittest.SkipTest("piru-substances.sqlite not built")
        cls.db = sqlite3.connect(sqlite_path)
        cls.db.row_factory = sqlite3.Row
        cls.curated = json.loads((root / "data/curated/model-overrides.json").read_text())
        cls.floor = json.loads((root / "data/curated/category-mechanisms.json").read_text())

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, "db"):
            cls.db.close()

    def test_every_override_key_ships(self):
        """Every key in the curated override file reaches the DB — a silent drop
        would quietly return a substance to the classic timeline."""
        want = set(self.curated["overrides"])
        got = {r["model_key"] for r in self.db.execute("SELECT model_key FROM model_overrides")}
        self.assertEqual(want, got)

    def test_every_override_resolves_a_substance_except_the_catalog_absent_one(self):
        """Each override cross-references a real catalog substance, except the
        handful whose curated `substance` is null (BPAP), which the engine knows
        but the catalog has no row for — those carry a NULL substance_id."""
        null_subs = {k for k, v in self.curated["overrides"].items() if v.get("substance") is None}
        for row in self.db.execute("SELECT model_key, substance_id FROM model_overrides"):
            if row["model_key"] in null_subs:
                self.assertIsNone(row["substance_id"], row["model_key"])
            else:
                self.assertIsNotNone(row["substance_id"], row["model_key"])

    def test_felt_half_life_is_stored_in_minutes(self):
        """The felt-effect half-life ships per MINUTE (heroin ~150), killing the
        per-hour-beside-per-minute trap the Swift literal carried. 150 min is a
        2.5 h felt curve; a value near 2.5 would mean minutes were read as hours."""
        row = self.db.execute(
            "SELECT felt_half_life_minutes FROM model_overrides WHERE model_key = 'heroin'"
        ).fetchone()
        self.assertIsNotNone(row["felt_half_life_minutes"])
        self.assertGreater(row["felt_half_life_minutes"], 60)

    def test_every_inheritance_edge_points_at_an_override(self):
        """A model_alias edge must name a real (key, isomer) override row; otherwise
        a name inherits nothing and silently falls off the engine."""
        rows = {
            (r["model_key"], r["isomer"])
            for r in self.db.execute("SELECT model_key, isomer FROM model_overrides")
        }
        for row in self.db.execute(
            "SELECT alias_key, canonical_key, canonical_isomer FROM model_alias"
        ):
            self.assertIn((row["canonical_key"], row["canonical_isomer"]), rows, row["alias_key"])

    def test_every_curated_isomer_ships_as_a_complete_row(self):
        """Each `isomers` entry reaches the DB as its own row: the isomer's fields
        as curated, every other column equal to the parent's."""
        columns = [r[1] for r in self.db.execute("PRAGMA table_info(model_overrides)")]
        inherited = [c for c in columns if c not in ("isomer", "note")]
        seen = 0
        for key, override in self.curated["overrides"].items():
            for isomer, own in (override.get("isomers") or {}).items():
                seen += 1
                parent = self.db.execute(
                    "SELECT * FROM model_overrides WHERE model_key = ? AND isomer = ''", (key,)
                ).fetchone()
                row = self.db.execute(
                    "SELECT * FROM model_overrides WHERE model_key = ? AND isomer = ?",
                    (key, isomer),
                ).fetchone()
                self.assertIsNotNone(row, f"{key}/{isomer}")
                for column in inherited:
                    if column in own:
                        self.assertAlmostEqual(row[column], own[column], msg=f"{key}/{isomer}")
                    else:
                        self.assertEqual(row[column], parent[column], f"{key}/{isomer}.{column}")
        self.assertGreater(seen, 0, "the curated file declares no isomer row")

    def test_dexmethylphenidate_carries_twice_the_racemates_active_moiety(self):
        """The D row differs from racemic methylphenidate by its active mass fraction
        alone: twice the plasma concentration per milligram, in the same volume, at a
        reference dose of half."""
        parent, d = (
            self.db.execute(
                "SELECT freebase_fraction, vdf_l, reference_dose_mg, c50_da_nm, felt_half_life_minutes"
                " FROM model_overrides WHERE model_key = 'methylphenidate' AND isomer = ?",
                (isomer,),
            ).fetchone()
            for isomer in ("", "D")
        )
        self.assertAlmostEqual(
            (d["freebase_fraction"] / d["vdf_l"]) / (parent["freebase_fraction"] / parent["vdf_l"]),
            2.0,
        )
        self.assertAlmostEqual(d["reference_dose_mg"] * 2, parent["reference_dose_mg"])
        self.assertEqual(d["c50_da_nm"], parent["c50_da_nm"])
        self.assertEqual(d["felt_half_life_minutes"], parent["felt_half_life_minutes"])

    def test_racemic_methylphenidate_keeps_its_calibrated_concentration(self):
        """The racemic row states its active moiety (the d-enantiomer, half the
        base) and the volume that moiety distributes in. Their ratio is the
        concentration per milligram the COMACS validation fixed: 0.865 / 1500 L."""
        row = self.db.execute(
            "SELECT freebase_fraction, vdf_l FROM model_overrides"
            " WHERE model_key = 'methylphenidate' AND isomer = ''"
        ).fetchone()
        self.assertAlmostEqual(row["freebase_fraction"] / row["vdf_l"], 0.865 / 1500.0, places=12)

    def test_names_of_one_enantiomer_inherit_its_isomer_row(self):
        edges = {
            r["alias_key"]: (r["canonical_key"], r["canonical_isomer"])
            for r in self.db.execute(
                "SELECT alias_key, canonical_key, canonical_isomer FROM model_alias"
            )
        }
        self.assertEqual(edges["dexmethylphenidate"], ("methylphenidate", "D"))
        self.assertEqual(edges["focalin"], ("methylphenidate", "D"))
        self.assertEqual(edges["ritalin"], ("methylphenidate", ""))

    def test_inheritance_is_not_the_naming_relation(self):
        """Cross-substance edges are why this relation cannot be folded into naming
        `aliases`: the alias resolves to one substance for naming and another for
        the model (mitragynine names itself, models kratom)."""
        edges = {
            r["alias_key"]: r["canonical_substance_id"]
            for r in self.db.execute("SELECT alias_key, canonical_substance_id FROM model_alias")
        }
        for alias in ("mitragynine", "4-fea"):
            self.assertIn(alias, edges)
            naming = self.db.execute(
                "SELECT substance_id FROM aliases WHERE lower(alias) = ? LIMIT 1", (alias,)
            ).fetchone()
            if naming is not None:
                self.assertNotEqual(
                    naming["substance_id"],
                    edges[alias],
                    f"{alias}: naming and model resolve to the same substance — the edge is redundant",
                )

    def test_lisdexamfetamine_carries_prodrug_override(self):
        """Lisdexamfetamine carries its own enzymatic prodrug override row rather
        than aliasing amphetamine, preserving its 0.296 freebase fraction and
        conversion kinetics."""
        row = self.db.execute(
            "SELECT is_prodrug, freebase_fraction, prodrug_lag_hours, k_conv_per_hour, c50_da_nm "
            "FROM model_overrides WHERE model_key = 'lisdexamfetamine'"
        ).fetchone()
        self.assertIsNotNone(row)
        self.assertEqual(row["is_prodrug"], 1)
        self.assertAlmostEqual(row["freebase_fraction"], 0.296, places=3)
        self.assertGreater(row["k_conv_per_hour"], 0.5)
        self.assertAlmostEqual(row["c50_da_nm"], 520.0, places=1)

    def test_floor_prose_covers_every_language(self):
        """Each floored category ships en/zh-Hans/zh-Hant/es — a Chinese or
        Spanish reader must get the localized floor, never English by omission."""
        want_langs = {"en", "zh-Hans", "zh-Hant", "es"}
        by_cat = {}
        for row in self.db.execute("SELECT category, language FROM category_mechanisms"):
            by_cat.setdefault(row["category"], set()).add(row["language"])
        self.assertTrue(by_cat, "category floor shipped no prose")
        for category, langs in by_cat.items():
            self.assertEqual(want_langs, langs, f"{category} is missing {want_langs - langs}")

    def test_floor_headline_never_asserts_where_in_a_class_a_member_sits(self):
        """A floor describes a substance nothing else has; it may name what the
        class does but never where in it a member sits. 'Full Agonist' over every
        opioid is how partial agonists came to read as full ones."""
        forbidden = ("full agonist", "first-generation", "second-generation")
        for row in self.db.execute("SELECT category, language, summary FROM category_mechanisms"):
            low = row["summary"].lower()
            for phrase in forbidden:
                self.assertNotIn(phrase, low, f"{row['category']}/{row['language']}")

    def test_floor_bindings_name_targets_not_systems(self):
        """A floor binding renders as a graded chip claiming a measured affinity,
        so it must name a receptor, never a system, a pathway or 'Various'."""
        for row in self.db.execute("SELECT category, target FROM category_mechanism_bindings"):
            self.assertNotIn(" system", row["target"], row["category"])
            self.assertNotEqual("Various", row["target"], row["category"])

    def test_part2_data_pass_fixes_present(self):
        """Regression guard for the 2026-12 Part 2 data-pass fixes: oral opioid
        Tmax, weekly GLP-1 SC PK, Toprol-XL/Daytrana/Xelstrym release & duration
        rows, 2C-B/DXM salt ladders, Amantadine half-life, F259 categories and
        sGC rules, F070 cation chelation rules, and Methoxyflurane/Saffron/Creatine."""
        # Oral opioid Tmax (F286)
        for name, expected_tmax in (
            ("Oxycodone", 84.0),
            ("Hydromorphone", 44.0),
            ("Codeine", 60.0),
        ):
            row = self.db.execute(
                "SELECT pk.tmax_min FROM pk_routes pk JOIN substances s ON s.id = pk.substance_id "
                "WHERE s.canonical_name = ? AND pk.route = 'oral' AND pk.tmax_min IS NOT NULL",
                (name,),
            ).fetchone()
            self.assertIsNotNone(row, f"{name}: missing oral tmax_min")
            self.assertAlmostEqual(row["tmax_min"], expected_tmax, places=1)

        # Weekly GLP-1 SC PK (F298)
        for name, min_hl in (
            ("Semaglutide", 9000.0),
            ("Tirzepatide", 7000.0),
            ("Retatrutide", 8000.0),
        ):
            row = self.db.execute(
                "SELECT pk.tmax_min, pk.half_life_min FROM pk_routes pk "
                "JOIN substances s ON s.id = pk.substance_id "
                "WHERE s.canonical_name = ? AND pk.route = 'subcutaneous'",
                (name,),
            ).fetchone()
            self.assertIsNotNone(row, f"{name}: missing SC pk_routes row")
            self.assertGreaterEqual(row["tmax_min"], 1440.0)
            self.assertGreaterEqual(row["half_life_min"], min_hl)

        # Toprol-XL (F009) and transdermal patches Daytrana/Xelstrym (F029)
        for prod in ("toprol-xl", "daytrana", "xelstrym"):
            rel = self.db.execute(
                "SELECT kind, duration_min FROM product_release WHERE product_normalized = ?",
                (prod,),
            ).fetchone()
            self.assertIsNotNone(rel, f"{prod}: missing product_release row")
            self.assertEqual(rel["kind"], "zero_order")
            dur = self.db.execute(
                "SELECT total_max FROM product_durations WHERE product_normalized = ?",
                (prod,),
            ).fetchone()
            self.assertIsNotNone(dur, f"{prod}: missing product_durations row")

        # 2C-B and DXM molar-mass salt ladders (F014)
        for name, salts in (
            ("2C-B", {"Hydrochloride", "Hydrobromide"}),
            ("Dextromethorphan", {"Hydrobromide", "Freebase"}),
        ):
            found = {
                r["salt_form"]
                for r in self.db.execute(
                    "SELECT DISTINCT d.salt_form FROM dose_ranges d "
                    "JOIN substances s ON s.id = d.substance_id "
                    "WHERE s.canonical_name = ? AND d.salt_form IS NOT NULL",
                    (name,),
                )
            }
            self.assertEqual(found, salts, f"{name}: expected salt ladders {salts}, got {found}")

        # Amantadine half-life (F096)
        am_hl = self.db.execute(
            "SELECT h.half_life_minutes FROM half_lives h "
            "JOIN substances s ON s.id = h.substance_id WHERE s.canonical_name = 'Amantadine'"
        ).fetchone()
        self.assertIsNotNone(am_hl, "Amantadine missing half_lives row")
        self.assertAlmostEqual(am_hl["half_life_minutes"], 1020.0, places=0)

        # F259 top category for 2C-T / ALEPH / HOT-7
        for name in ("2C-T", "ALEPH", "HOT-7"):
            top_cat = self.db.execute(
                "SELECT c.category FROM categories c JOIN sources src ON src.id = c.source_id "
                "JOIN substances s ON s.id = c.substance_id "
                "WHERE s.canonical_name = ? ORDER BY src.default_priority ASC LIMIT 1",
                (name,),
            ).fetchone()
            self.assertIsNotNone(top_cat)
            self.assertEqual(top_cat["category"], "Psychedelic", name)

        # F259 sGC rules & F070 cation chelation rule + Doxycycline/Zinc suppression
        rules = {
            r["rule_key"] for r in self.db.execute("SELECT rule_key FROM pd_interaction_rules")
        }
        for key in ("pd_sgc_nitrate", "pd_sgc_pde5", "pd_cation_chelation"):
            self.assertIn(key, rules)
        suppressed = self.db.execute(
            "SELECT o.verdict FROM pair_interaction_overrides o "
            "JOIN substances a ON a.id = o.substance_id_a "
            "JOIN substances b ON b.id = o.substance_id_b "
            "WHERE (a.canonical_name = 'Doxycycline' AND b.canonical_name = 'Zinc Picolinate') "
            "   OR (b.canonical_name = 'Doxycycline' AND a.canonical_name = 'Zinc Picolinate')"
        ).fetchone()
        self.assertIsNotNone(suppressed)
        self.assertEqual(suppressed["verdict"], "suppress")

        # F233 Methoxyflurane, F185 Saffron, F200 Creatine protocol dosing
        for name in ("Methoxyflurane", "Saffron", "Creatine Monohydrate"):
            row = self.db.execute(
                "SELECT p.citation_id FROM protocol_dosing p "
                "JOIN substances s ON s.id = p.substance_id WHERE s.canonical_name = ?",
                (name,),
            ).fetchone()
            self.assertIsNotNone(row, f"{name}: missing protocol_dosing row")
            self.assertIsNotNone(row["citation_id"], f"{name}: uncited protocol_dosing row")

        # Barcode refresh expanded openFDA + BDPM product codes
        n_codes = self.db.execute("SELECT count(*) FROM product_codes").fetchone()[0]
        self.assertGreater(
            n_codes, 40000, f"expected >40k product codes after refresh, got {n_codes}"
        )

    def test_f253_ht2b_valvular_agonists_and_antagonists(self):
        """F253: classic 5-HT2B agonists carry primary-cited binding rows, while
        Trazodone carries its 5-HT2B antagonist row (blocking mCPP inheritance)."""
        expected = {
            "Cabergoline": ("agonist", "10.1124/mol.109.058057"),
            "Ergotamine": ("partialAgonist", "10.1161/01.cir.102.23.2836"),
            "Dihydroergotamine": ("partialAgonist", "10.1124/mol.63.6.1223"),
            "3,4-Methylenedioxyamphetamine": ("agonist", "10.1124/mol.63.6.1223"),
            "mCPP": ("partialAgonist", "10.1517/14740330902931524"),
            "Trazodone": ("antagonist", "10.1517/14740330902931524"),
        }
        for name, (want_action, want_doi) in expected.items():
            row = self.db.execute(
                """SELECT b.action, c.doi
                   FROM bindings b
                   JOIN substances s ON s.id = b.substance_id
                   LEFT JOIN citations c ON c.id = b.citation_id
                   WHERE s.canonical_name = ? AND b.target = '5-HT2B'""",
                (name,),
            ).fetchone()
            self.assertIsNotNone(row, f"{name}: missing 5-HT2B binding row")
            self.assertEqual(row["action"], want_action, f"{name}: wrong 5-HT2B action")
            self.assertEqual(row["doi"], want_doi, f"{name}: wrong 5-HT2B citation DOI")

    def test_f312_nicotine_transdermal_patch_zero_order_release(self):
        """F312: 24h (NiQuitin Clear, Nicoderm CQ) and 16h (Nicorette Invisipatch)
        nicotine patches ship zero-order continuous release profiles and durations."""
        for prod, want_dur in (
            ("niquitin clear", 1440.0),
            ("nicoderm cq", 1440.0),
            ("nicorette invisipatch", 960.0),
            ("nicorette invisi", 960.0),
        ):
            rel = self.db.execute(
                "SELECT kind, duration_min FROM product_release WHERE product_normalized = ?",
                (prod,),
            ).fetchone()
            self.assertIsNotNone(rel, f"{prod}: missing product_release row")
            self.assertEqual(rel["kind"], "zero_order", prod)
            self.assertAlmostEqual(rel["duration_min"], want_dur, places=1)
            dur = self.db.execute(
                "SELECT total_min, total_max FROM product_durations WHERE product_normalized = ?",
                (prod,),
            ).fetchone()
            self.assertIsNotNone(dur, f"{prod}: missing product_durations row")
            self.assertGreaterEqual(dur["total_max"], want_dur)

    def test_f297_caffeine_by_volume_and_drink_presets(self):
        """F297: Caffeine ships mass_per_volume by-volume dosing and 7 coffee/tea presets."""
        bvd = self.db.execute(
            """SELECT b.concentration_kind, b.canonical_unit
               FROM by_volume_dosing b
               JOIN substances s ON s.id = b.substance_id
               WHERE s.canonical_name = 'Caffeine'"""
        ).fetchone()
        self.assertIsNotNone(bvd, "Caffeine missing from by_volume_dosing")
        self.assertEqual(bvd["concentration_kind"], "mass_per_volume")
        self.assertEqual(bvd["canonical_unit"], "mg")

        presets = {
            r["kind"]: (r["volume_ml"], r["default_strength"])
            for r in self.db.execute(
                """SELECT p.kind, p.volume_ml, p.default_strength
                   FROM drink_presets p
                   JOIN substances s ON s.id = p.substance_id
                   WHERE s.canonical_name = 'Caffeine'"""
            )
        }
        self.assertEqual(
            set(presets.keys()),
            {
                "espresso",
                "filter_coffee",
                "latte",
                "cold_brew",
                "black_tea",
                "green_tea",
                "matcha",
            },
        )
        self.assertAlmostEqual(presets["espresso"][0], 30.0, places=1)
        self.assertAlmostEqual(presets["espresso"][1], 2.12, places=2)
        self.assertAlmostEqual(presets["cold_brew"][1], 1.0, places=2)

    def test_f255_oral_duration_profile_coherence(self):
        """F255: phase-length drug.community profiles and curated oral durations stay
        coherent with their stated total (no fabricated comeup or orphan peak)."""
        # Unit check on _dc_duration_profile for phase-length encoding (2-MAPB shape).
        prof = Builder._dc_duration_profile(
            {
                "units": "hours",
                "onset": {"start": 0.5, "end": 1.0},
                "peak": {"start": 1.5, "end": 3.0},
                "offset": {"start": 2.0, "end": 3.0},
                "total_duration": {"min": 5.0, "max": 8.0},
            }
        )
        self.assertNotIn("comeup", prof)
        self.assertEqual(prof["peak"], {"min": 90.0, "max": 180.0})
        self.assertEqual(prof["offset"], {"min": 120.0, "max": 180.0})

        # Check key remediated oral substances have total_mid within 15% of phase-sum mid.
        for name in (
            "Diazepam",
            "Alprazolam",
            "Zolpidem",
            "Cetirizine",
            "Zaleplon",
            "Ayahuasca",
            "Baclofen",
            "DOET",
        ):
            rows = {
                r["phase"]: (r["min_minutes"], r["max_minutes"])
                for r in self.db.execute(
                    """SELECT d.phase, d.min_minutes, d.max_minutes
                       FROM durations d
                       JOIN substances s ON s.id = d.substance_id
                       JOIN sources src ON src.id = d.source_id
                       WHERE s.canonical_name = ? AND d.route = 'oral'
                         AND d.salt_form IS NULL AND d.isomer IS NULL
                       ORDER BY src.default_priority DESC""",
                    (name,),
                )
            }
            self.assertIn("total", rows, f"{name}: missing oral total")
            total_mid = sum(rows["total"]) / 2.0
            curve_mid = sum(
                sum(rows[p]) / 2.0 for p in ("onset", "comeup", "peak", "offset") if p in rows
            )
            self.assertGreater(curve_mid, 0, f"{name}: missing curve phases")
            ratio = (total_mid - curve_mid) / curve_mid
            self.assertLessEqual(
                ratio,
                0.15,
                f"{name}: stated oral total ({total_mid:.1f}m) exceeds curve ({curve_mid:.1f}m) by {ratio:.1%}",
            )


if __name__ == "__main__":
    unittest.main(verbosity=2)
