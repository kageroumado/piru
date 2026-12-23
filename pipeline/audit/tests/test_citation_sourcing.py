"""Tests for the pure logic in pipeline/audit/citation_sourcing.py and the
target expansion in citation_topicality.py. No network is touched.

These pin the two halves that decide whether a citation check is deterministic
or merely plausible: how a number in a paper is turned into a comparable
quantity, and how much a match on that number is allowed to prove.

Run from the repo root:
    python3 pipeline/audit/tests/test_citation_sourcing.py
"""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from audit.citation_sourcing import (  # noqa: E402
    corroboration_strength,
    dailymed_setid,
    extract_quantities,
    extract_ranges,
    extract_spl_sections,
    extract_table_quantities,
    match_strength,
    parse_prose_citation,
    pmc_id,
    target_agrees,
    value_matches,
)
from audit.citation_topicality import PHARMACOLOGICAL_QUALIFIERS, target_keys  # noqa: E402
from audit.europepmc import _record_from  # noqa: E402


def canonical(text, unit_class):
    return [q.value for q in extract_quantities(text) if q.unit_class == unit_class]


class TestUnitCanonicalisation(unittest.TestCase):
    """A row stores nM; a paper may write any scale. Both sides must land on one
    number or the check silently reports absence for every converted value."""

    def test_concentration_scales_fold_to_nanomolar(self):
        self.assertEqual(canonical("Ki 66.4 nM", "concentration"), [66.4])
        self.assertEqual(canonical("IC50 0.0664 µM", "concentration"), [66.4])
        self.assertEqual(canonical("IC50 0.0664 uM", "concentration"), [66.4])
        self.assertEqual(canonical("Kd 66400 pM", "concentration"), [66.4])

    def test_time_scales_fold_to_minutes(self):
        self.assertEqual(canonical("t1/2 3.5 h", "time"), [210.0])
        self.assertEqual(canonical("t1/2 210 min", "time"), [210.0])
        self.assertEqual(
            canonical("elimination half-life of approximately 1 week", "time"), [10080.0]
        )

    def test_range_matching_accepts_midpoint_inside_tight_interval(self):
        text = "The biological half-life of 2 to 3 h and oral bioavailability of 60–87%."
        quantities = extract_quantities(text)
        ranges = extract_ranges(text)
        hit = value_matches(150.0, "time", quantities, ranges)
        self.assertIsNotNone(hit)
        self.assertTrue(hit.is_range)
        self.assertEqual(corroboration_strength(150.0, "time", hit), "high")
        pct_hit = value_matches(75.0, "percent", quantities, ranges)
        self.assertIsNotNone(pct_hit)
        self.assertEqual(corroboration_strength(75.0, "percent", pct_hit), "low")

    def test_dailymed_setid_and_spl_section_extraction(self):
        url = "https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid=5A8157D3-BA20-4ABF-B0D4-6AD141B31D63"
        self.assertEqual(dailymed_setid(url), "5a8157d3-ba20-4abf-b0d4-6ad141b31d63")
        self.assertIsNone(dailymed_setid("https://dailymed.nlm.nih.gov/dailymed/"))
        xml = (
            b'<document xmlns="urn:hl7-org:v3"><component><structuredBody>'
            b'<component><section><code code="43682-4"/>'
            b"<text>Mean elimination half-life is 3.5 hours.</text></section></component>"
            b'<component><section><code code="99999-9"/>'
            b"<text>Packaging boilerplate 99 hours.</text></section></component>"
            b"</structuredBody></component></document>"
        )
        extracted = extract_spl_sections(xml)
        self.assertIn("3.5 hours", extracted)
        self.assertNotIn("Packaging boilerplate", extracted)

    def test_error_term_does_not_capture_the_unit(self):
        # "66.4 ± 3.7 nM" states one measurement, not two; reading 3.7 as the
        # nanomolar value would make the tool match the wrong number.
        self.assertEqual(canonical("Ki was 66.4 ± 3.7 nM", "concentration"), [66.4])
        self.assertEqual(canonical("mean (SD) half-life was 24 (6) hours", "time"), [1440.0])
        self.assertEqual(canonical("terminal half-life is 22 (4 to 48) hours", "time"), [1320.0])

    def test_fractions_and_scientific_notation_and_between_ranges(self):
        self.assertEqual(canonical("half-life is 1½ hours", "time"), [90.0])
        self.assertEqual(canonical("half-life is 2 1/2 h", "time"), [150.0])
        self.assertEqual(
            canonical("terminal half-life is approximately seven hours", "time"), [420.0]
        )
        self.assertIn(
            300.0,
            canonical("elimination half-life is 5 ± 2 and 11 ± 2 hours, respectively", "time"),
        )
        self.assertAlmostEqual(canonical("Ki of 3.7 × 10−7 M", "concentration")[0], 370.0, places=1)
        ranges = extract_ranges("elimination half-life is between 2 and 3 hours")
        self.assertEqual(len(ranges), 1)
        self.assertEqual((ranges[0].low, ranges[0].high), (120.0, 180.0))

    def test_spl_priority_keeps_pk_before_long_warnings(self):
        long_warning = ("Serious warning text. " * 1000).encode()
        xml = (
            b'<document xmlns="urn:hl7-org:v3"><component><structuredBody>'
            b'<component><section><code code="43685-7"/><text>'
            + long_warning
            + b"</text></section></component>"
            b'<component><section><code code="43682-4"/>'
            b"<text>Mean elimination half-life is 14.5 hours.</text></section></component>"
            b"</structuredBody></component></document>"
        )
        extracted = extract_spl_sections(xml, max_chars=2500)
        self.assertIn("14.5 hours", extracted)

    def test_pmc_id_extraction(self):
        self.assertEqual(pmc_id("https://pmc.ncbi.nlm.nih.gov/articles/PMC3560937/"), "PMC3560937")
        self.assertEqual(
            pmc_id("https://www.ncbi.nlm.nih.gov/pmc/articles/PMC4115524/"), "PMC4115524"
        )
        self.assertIsNone(pmc_id("https://pubmed.ncbi.nlm.nih.gov/123456/"))

    def test_scoped_table_extraction_reads_only_citing_substance_with_unit_header(self):
        roth_table = (
            "Representative pKi values for ketamine, PCP and analogues.\n"
            "| Compound | NMDA pKi +/− SD(Ki, nM) | SERT pKi +/− SD(Ki, nM) |\n"
            "|---|---|---|\n"
            "| Ketamine | 6.18±0.07 (659) | − |\n"
            "| Methoxetamine | 6.59±0.06 (259) | 6.32±0.05 (481) |\n"
        )
        mxe_vals = [
            q.value for q in extract_table_quantities(roth_table, {"Methoxetamine"}, "NMDA")
        ]
        self.assertIn(259.0, mxe_vals)
        self.assertIn(481.0, mxe_vals)
        self.assertNotIn(659.0, mxe_vals)

        ray_table = (
            "Receptor affinity data for morphine.\n"
            "| Receptors | Hot Ligand | Ki(nM) |\n"
            "|---|---|---|\n"
            "| KOR | 3H-U69,593 | 217±49 |\n"
            "| MOR | 3H-DAMGO | 1.8±0.2 |\n"
        )
        kor_vals = [q.value for q in extract_table_quantities(ray_table, {"Morphine"}, "KOR")]
        self.assertEqual(kor_vals, [217.0])

        unitless_table = "| Compound | Score |\n|---|---|\n| Ketamine | 659 |\n"
        self.assertEqual(extract_table_quantities(unitless_table, {"Ketamine"}, "NMDA"), [])

    def test_log_affinity_is_converted(self):
        values = canonical("pKi 7.18 at the receptor", "concentration")
        self.assertEqual(len(values), 1)
        self.assertAlmostEqual(values[0], 66.07, places=1)

    def test_a_bare_number_is_never_a_quantity(self):
        # Every full text contains "14". Admitting unitless numbers would let any
        # row match any paper, which is the failure this whole check exists to
        # avoid.
        self.assertEqual(extract_quantities("we studied 14 subjects over 3"), [])


class TestValueMatching(unittest.TestCase):
    def test_tolerance_follows_stated_precision(self):
        quantities = extract_quantities("values of 66 nM and 66.4 nM and 398 nM")
        # Three significant figures claims precision, so 66 must not satisfy 66.4.
        self.assertEqual(value_matches(66.4, "concentration", quantities).raw, "66.4 nM")
        # Two significant figures does not, so a rounded restatement still counts.
        self.assertIsNotNone(value_matches(400, "concentration", quantities))

    def test_absent_value_returns_none(self):
        quantities = extract_quantities("Ki 66.4 nM")
        self.assertIsNone(value_matches(999, "concentration", quantities))

    def test_unit_class_must_agree(self):
        quantities = extract_quantities("half-life 45 min")
        self.assertIsNone(value_matches(45, "concentration", quantities))


class TestMatchStrength(unittest.TestCase):
    """Presence and absence are not symmetric evidence. An early run of this tool
    "confirmed" nine citations on matches like "50%" and "75%", every one a
    coincidence in an unrelated abstract."""

    def test_round_percentages_prove_nothing(self):
        self.assertEqual(match_strength(50, "percent"), "low")
        self.assertEqual(match_strength(75, "percent"), "low")

    def test_an_odd_precise_percentage_discriminates(self):
        self.assertEqual(match_strength(54.5, "percent"), "high")

    def test_a_precise_affinity_discriminates(self):
        self.assertEqual(match_strength(66.4, "concentration"), "high")

    def test_a_round_order_of_magnitude_does_not(self):
        self.assertEqual(match_strength(100, "concentration"), "low")
        self.assertEqual(match_strength(1, "concentration"), "low")


class TestProseCitation(unittest.TestCase):
    def test_author_year_is_recovered(self):
        prose = parse_prose_citation("Kang et al. 2017 (Neuropharmacology 112:144-149).")
        self.assertEqual((prose.authors, prose.year), (("Kang",), "2017"))

    def test_ampersand_pair(self):
        prose = parse_prose_citation("Setola & Roth 2003. 5-HT2B agonism is…")
        self.assertEqual(prose.authors, ("Setola", "Roth"))

    def test_every_named_surname_is_captured(self):
        # Parsed to its last surname alone, "Wallner, Hanchar, Olsen 2003"
        # resolved to a Danish cancer cohort — which really does have an author
        # named Olsen. All three are needed to check the answer.
        prose = parse_prose_citation("Wallner, Hanchar, Olsen 2003. Sensitivity at δ…")
        self.assertEqual(prose.authors, ("Wallner", "Hanchar", "Olsen"))

    def test_table_reference_is_not_an_author(self):
        self.assertIsNone(parse_prose_citation("Table 1 of the 2019 panel"))

    def test_notes_without_a_reference(self):
        self.assertIsNone(parse_prose_citation("Negligible serotonin activity."))


class TestTargetKeys(unittest.TestCase):
    """Subunit stoichiometry appears in the data and in no paper title, so it has
    to be stripped before a target can be looked for at all."""

    def test_subunit_stoichiometry_reduces_to_the_family(self):
        grams, phrases = target_keys("GABA-A α1β2γ2")
        self.assertIn("gabaa", grams)
        self.assertIn("benzodiazepine site", phrases)

    def test_greek_and_latin_spellings_agree(self):
        self.assertEqual(target_keys("σ1"), target_keys("sigma-1"))

    def test_opioid_receptor_type_maps_to_its_abbreviation(self):
        grams, _ = target_keys("μ-opioid")
        self.assertIn("mor", grams)

    def test_enzymes_need_no_table_entry(self):
        grams, _ = target_keys("CYP2D6")
        self.assertIn("cyp2d6", grams)

    def test_filler_words_never_become_a_key(self):
        grams, phrases = target_keys("receptor site")
        self.assertEqual(grams | phrases, set())


class TestTargetAgreement(unittest.TestCase):
    """Two failure modes pull in opposite directions, and a foreign target name
    has to survive both: an abbreviation shares no word with its spelled-out
    form, and a receptor subtype shares every word with its siblings."""

    def test_an_abbreviation_matches_its_spelled_out_protein(self):
        self.assertTrue(target_agrees("KOR", "Kappa-type opioid receptor"))
        self.assertTrue(target_agrees("μ-opioid (MOR)", "Mu opioid receptor"))

    def test_a_disagreeing_subtype_is_vetoed(self):
        # A CB2 Ki of 39.3 nM was offered as the source of THC's CB1 row (41 nM):
        # right compound, right journal, wrong protein, near-enough number.
        self.assertTrue(target_agrees("CB1", "Cannabinoid receptor 1"))
        self.assertFalse(target_agrees("CB1", "Cannabinoid receptor 2"))
        self.assertFalse(target_agrees("5-HT2A", "Serotonin 2c (5-HT2c) receptor"))

    def test_a_shared_filler_word_is_not_agreement(self):
        # "transporter" alone made NET agree with the DOPAMINE transporter.
        self.assertFalse(target_agrees("NET", "Sodium-dependent dopamine transporter"))
        self.assertTrue(target_agrees("NET", "Sodium-dependent noradrenaline transporter"))

    def test_unrelated_proteins_share_nothing(self):
        self.assertFalse(
            target_agrees("hERG (Kv11.1)", "Sigma non-opioid intracellular receptor 1")
        )


class TestMeshDomain(unittest.TestCase):
    """The domain check reads MEDLINE's own indexing, so it works with no
    abstract and no full text. Both halves of the parse are load-bearing: a
    missing qualifier list must not crash, and an unindexed paper must stay
    silent rather than be accused."""

    def test_qualifiers_are_flattened_across_headings(self):
        record = _record_from(
            {
                "meshHeadingList": {
                    "meshHeading": [
                        {
                            "descriptorName": "Ketamine",
                            "meshQualifierList": {
                                "meshQualifier": [
                                    {"qualifierName": "pharmacokinetics"},
                                    {"qualifierName": "pharmacology"},
                                ]
                            },
                        },
                        {"descriptorName": "Animals"},
                    ]
                }
            }
        )
        self.assertEqual(record.mesh_qualifiers, {"pharmacokinetics", "pharmacology"})
        self.assertEqual(record.mesh_descriptors, {"ketamine", "animals"})
        self.assertTrue(record.mesh_qualifiers & PHARMACOLOGICAL_QUALIFIERS)

    def test_a_paper_about_no_substance_has_no_pharmacological_qualifier(self):
        # "ASA Award. Kai Rehder", cited as the source of ketamine's half-life.
        record = _record_from(
            {
                "meshHeadingList": {
                    "meshHeading": [
                        {"descriptorName": "Anesthesiology"},
                        {"descriptorName": "Awards and Prizes"},
                        {"descriptorName": "History, 20th Century"},
                    ]
                }
            }
        )
        self.assertFalse(record.mesh_qualifiers & PHARMACOLOGICAL_QUALIFIERS)

    def test_an_unindexed_paper_yields_no_mesh_at_all(self):
        # Distinct from "indexed under nothing relevant" — the domain check must
        # stay silent here, because the absence is about the journal, not the
        # paper.
        self.assertEqual(_record_from({"title": "A preprint"}).mesh, ())


if __name__ == "__main__":
    unittest.main(verbosity=2)
