"""Regression tests for FreeOD Wiki extract, translate, and zh-vocab scripts.

Covers dose/duration parsing, mixed-unit route normalization, interaction table
resets, metadata extraction, Markdown/LaTeX/caption/disclaimer cleaning,
translator import/CJK/redirect safety, and vocab generator key preservation.

Run from the repo root:
    python3 pipeline/fetch/brushers/test_freeodwiki_extract.py
"""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path


def _load(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


_BRUSHERS = Path(__file__).resolve().parent
_mod = _load("fow", _BRUSHERS / "freeodwiki_extract.py")
_translate = _load("fow_translate", _BRUSHERS / "freeodwiki_translate.py")
_vocab_gen = _load("gen_effect_vocab_zh", _BRUSHERS.parents[1] / "build" / "gen_effect_vocab_zh.py")

parse = _mod.parse_dose_value
parse_dur = _mod.parse_duration_value
parse_page = _mod.parse_page


def _parse_md(text: str) -> dict:
    """Run parse_page over an in-memory markdown fixture."""
    with tempfile.NamedTemporaryFile("w", suffix=".md", encoding="utf-8", delete=False) as fh:
        fh.write(text)
        path = Path(fh.name)
    try:
        return parse_page(path) or {}
    finally:
        path.unlink()


class TestMicrogramMuVariants(unittest.TestCase):
    def test_greek_mu_is_micrograms_not_grams(self):
        # Clonidine's "25 μg" with a Greek mu must not fall through to unit "g".
        self.assertEqual(parse("25 μg"), ("scalar", 25.0, "µg"))
        self.assertEqual(parse("50 - 75 μg"), ("range", {"min": 50.0, "max": 75.0}, "µg"))

    def test_micro_sign_is_micrograms(self):
        self.assertEqual(parse("50 µg"), ("scalar", 50.0, "µg"))

    def test_greek_mu_without_space(self):
        # Sufentanil writes "0.1μg" / "25μg+" with no separating space.
        self.assertEqual(parse("0.1μg"), ("scalar", 0.1, "µg"))
        self.assertEqual(parse("25μg+"), ("scalar", 25.0, "µg"))

    def test_mixed_within_one_page_range(self):
        # 25N-NBOMe mixes micro-sign and Greek-mu rows; the strong row is Greek.
        self.assertEqual(parse("800 - 1300 μg"), ("range", {"min": 800.0, "max": 1300.0}, "µg"))


class TestChineseUnitsAndWeightRejection(unittest.TestCase):
    def test_chinese_micrograms(self):
        self.assertEqual(parse("50 微克"), ("scalar", 50.0, "µg"))

    def test_chinese_grams(self):
        self.assertEqual(parse("0.25 - 0.5克"), ("range", {"min": 0.25, "max": 0.5}, "g"))

    def test_chinese_milligrams(self):
        self.assertEqual(parse("2 毫克"), ("scalar", 2.0, "mg"))

    def test_chinese_millilitres(self):
        self.assertEqual(parse("0.3 毫升"), ("scalar", 0.3, "ml"))

    def test_chinese_suffix_after_latin_unit(self):
        # RTI-111 / Oxiracetam write "50mg以上" / "2400mg以上".
        self.assertEqual(parse("50mg以上"), ("scalar", 50.0, "mg"))
        self.assertEqual(parse("2400mg以上"), ("scalar", 2400.0, "mg"))

    def test_weight_based_doses_are_rejected(self):
        # Weight-based doses must return None rather than dropping /kg and
        # emitting a ~70×-wrong absolute dose (Ibogaine, 1,3-butanediol).
        self.assertIsNone(parse("15 - 22 毫克/千克体重"))
        self.assertIsNone(parse("< 0.1 g/kg"))
        self.assertIsNone(parse("0.1\u2009~\u20090.3 g/kg"))
        self.assertIsNone(parse("0.7+ g/kg"))
        self.assertIsNone(parse("5 mg/kg"))


class TestDoseValueFixes(unittest.TestCase):
    def test_grams_and_milligrams(self):
        self.assertEqual(parse("10 - 20 g"), ("range", {"min": 10.0, "max": 20.0}, "g"))
        self.assertEqual(parse("0.5 - 1 g"), ("range", {"min": 0.5, "max": 1.0}, "g"))
        self.assertEqual(parse("300 mg +"), ("scalar", 300.0, "mg"))

    def test_plus_between_digit_and_unit(self):
        self.assertEqual(parse("80+ mg"), ("scalar", 80.0, "mg"))
        self.assertEqual(parse("100+ mg"), ("scalar", 100.0, "mg"))
        self.assertEqual(parse("700+ µg"), ("scalar", 700.0, "µg"))
        self.assertEqual(parse("3+ 毫升"), ("scalar", 3.0, "ml"))

    def test_fullwidth_tilde_and_wave_dash(self):
        self.assertEqual(parse("10～20 mg"), ("range", {"min": 10.0, "max": 20.0}, "mg"))
        self.assertEqual(parse("5〜15 mg"), ("range", {"min": 5.0, "max": 15.0}, "mg"))

    def test_warning_clauses_and_br_truncated(self):
        # 1,4-butanediol heavy cell has a second number ("6 mL") after <br>.
        self.assertEqual(
            parse(
                "4 mL + <br>**警告：4 mL 以上的剂量可诱发深度睡眠，6 mL 以上的剂量可导致中毒**[^2]"
            ),
            ("scalar", 4.0, "ml"),
        )
        # Baclofen heavy cell has "125mg" inside the warning clause.
        self.assertEqual(
            parse("100 mg +     **警告：超过125mg有断片风险**"),
            ("scalar", 100.0, "mg"),
        )
        # 3-MeO-PCP / PCP heavy cells have escaped footnote \[4\].
        self.assertEqual(
            parse(r"25 mg + **严重剂量可能导致精神病和躁狂。**\[4\]"),
            ("scalar", 25.0, "mg"),
        )
        self.assertEqual(
            parse(r"15mg\+ **严重剂量可能会导致精神病发作和躁狂哦。**\[4\]"),
            ("scalar", 15.0, "mg"),
        )
        # Morphine heavy cell has escaped footnotes \[2\] \[3\] \[4\] \[5\].
        self.assertEqual(parse(r"10 mg + \[2\] \[3\] \[4\] \[5\]"), ("scalar", 10.0, "mg"))

    def test_nbome_nboh_prose_digits_do_not_parse_as_doses(self):
        self.assertIsNone(parse("**25B-NBOMe 在严重剂量下可能会致命哦！**"))
        self.assertIsNone(parse("**25C-NBOMe在严重剂量下可能致命。**"))
        self.assertIsNone(parse(r"**25I-NBOMe在严重剂量下可能是致命的。\[1\]**"))
        self.assertIsNone(parse("**25C-NBOH 在严重剂量下可能是致命的。**"))
        self.assertIsNone(parse("**在严重剂量下，25I-NBOH 可能是致命的哦。**"))
        self.assertIsNone(parse("**NBOMe系列在严重剂量下可能致死喵。**"))

    def test_question_mark_placeholders_rejected(self):
        # Tianeptine uncertain column, 2C-EF, DPD, MPT placeholders.
        self.assertIsNone(parse("150 mg ?"))
        self.assertIsNone(parse("350+ mg ?"))
        self.assertIsNone(parse("12 - ? mg"))
        self.assertIsNone(parse("? - 20 mg"))
        self.assertIsNone(parse("??? - ??? mg"))

    def test_robustness_guards(self):
        _, _, unit = parse("300 µg + 在严重剂量下可能是致命的")
        self.assertEqual(unit, "µg")
        self.assertIsNone(parse("（待测定）mg"))
        self.assertEqual(parse("< 100 µg"), ("scalar", 100.0, "µg"))
        self.assertIsNone(parse("25 - 2"))
        self.assertIsNone(parse("（待测定）"))


class TestMixedUnitNormalization(unittest.TestCase):
    def test_mk801_ug_and_mg_normalized_to_ug(self):
        md = (
            "---\ntitle: MK-801\n---\n\n"
            "| 口服 | |\n| --- | --- |\n"
            "| 阈值 | 200 μg |\n"
            "| 轻微 | 200 - 300 μg |\n"
            "| 中等 | 300 - 700 μg |\n"
            "| 强烈 | 700 - 1500 μg |\n"
            "| 严重 | 1.5 mg + |\n"
        )
        d = _parse_md(md)["doses"]["oral"]
        self.assertEqual(d["unit"], "µg")
        self.assertEqual(d["threshold"], 200.0)
        self.assertEqual(d["heavy"], 1500.0)

    def test_tizanidine_ug_threshold_normalized_to_mg(self):
        md = (
            "---\ntitle: 替扎尼定\n---\n\n"
            "| 口服 | |\n| --- | --- |\n"
            "| 阈值 | 25 μg |\n"
            "| 轻微 | 2 - 3 mg |\n"
            "| 中等 | 4 - 5 mg |\n"
            "| 强烈 | 6 - 8 mg |\n"
            "| 严重 | 8 mg + |\n"
        )
        d = _parse_md(md)["doses"]["oral"]
        self.assertEqual(d["unit"], "mg")
        self.assertEqual(d["threshold"], 0.025)
        self.assertEqual(d["light"], {"min": 2.0, "max": 3.0})
        self.assertEqual(d["heavy"], 8.0)

    def test_incompatible_unit_tier_dropped_not_corrupted(self):
        norm = _mod.normalize_route_doses(
            {
                "light": ({"min": 10.0, "max": 20.0}, "mg"),
                "common": ({"min": 20.0, "max": 40.0}, "mg"),
                "heavy": (5.0, "ml"),
            }
        )
        self.assertEqual(
            norm,
            {
                "unit": "mg",
                "light": {"min": 10.0, "max": 20.0},
                "common": {"min": 20.0, "max": 40.0},
            },
        )


class TestDurationValueFixes(unittest.TestCase):
    def test_mixed_unit_bounds(self):
        self.assertEqual(parse_dur("45m ~ 1.5h"), {"min": 45.0, "max": 90.0})
        self.assertEqual(parse_dur("30min-1h"), {"min": 30.0, "max": 60.0})
        self.assertEqual(parse_dur("20m ~ 40m"), {"min": 20.0, "max": 40.0})
        self.assertEqual(parse_dur("2h ~ 4h"), {"min": 120.0, "max": 240.0})
        self.assertEqual(parse_dur("1d ~ 2d"), {"min": 1440.0, "max": 2880.0})
        self.assertAlmostEqual(parse_dur("30s - 2m")["min"], 0.5)
        self.assertEqual(parse_dur("30s - 2m")["max"], 2.0)

    def test_parenthetical_hours_stripped(self):
        # 3-F-PCP: parenthetical "2 - 3 小时" must not hijack "30 - 90 分钟".
        self.assertEqual(
            parse_dur("30 - 90 分钟（部分口服报告可达 2 - 3 小时，切勿过早补量）"),
            {"min": 30.0, "max": 90.0},
        )
        self.assertEqual(
            parse_dur("2～6 小时<br>（不常使用者可达 12h）"),
            {"min": 120.0, "max": 360.0},
        )

    def test_fullwidth_tildes_and_descending_rejected(self):
        self.assertEqual(parse_dur("0.5～1 h"), {"min": 30.0, "max": 60.0})
        self.assertEqual(parse_dur("1〜2 小时"), {"min": 60.0, "max": 120.0})
        self.assertIsNone(parse_dur("2h - 30m"))
        self.assertIsNone(parse_dur("3～? h"))


class TestInteractionTableReset(unittest.TestCase):
    def test_interaction_table_resets_before_route_dose_tables(self):
        # 3C-E / PCPy / Semax / Carisoprodol / LAE-52 place the interactions
        # table above the dosing sections.
        md = (
            "# 3C-E\n\n"
            "| 相互作用 | |\n"
            "| --- | --- |\n"
            "| 大麻 | |\n"
            "| 锂 | |\n\n"
            "#### ⇣ [口服](/x.md)\n\n"
            "| 阈值 | 20 mg |\n"
            "| 严重 | 80 mg+ |\n\n"
            "| 总时长 | 10 - 16 小时 |\n"
        )
        rec = _parse_md(md)
        self.assertEqual(rec["doses"]["oral"]["threshold"], 20.0)
        self.assertEqual(rec["doses"]["oral"]["heavy"], 80.0)
        self.assertEqual(rec["durations"]["oral"]["total"], {"min": 600.0, "max": 960.0})

    def test_bold_route_marker_resets_interaction_table(self):
        # PCPy puts "**抽吸**" directly after the card table ending in 相互作用.
        md = (
            "# PCPy\n\n"
            "| 相互作用 | MXE、酒精 |\n\n"
            "**抽吸**\n\n"
            "| 阈值 | 1 mg |\n"
            "| 总时长 | 4-6 小时 |\n"
        )
        rec = _parse_md(md)
        self.assertEqual(rec["doses"]["inhalation"]["threshold"], 1.0)
        self.assertEqual(rec["durations"]["inhalation"]["total"], {"min": 240.0, "max": 360.0})


class TestPerRouteSectionHeaders(unittest.TestCase):
    def test_plain_route_header_rows_split_routes(self):
        md = (
            "| [口服](/x.md) | |\n"
            "| --- | --- |\n"
            "| **[剂量](/x.md)** | |\n"
            "| [阈值](/x.md) | < 10 mg |\n"
            "| [严重](/x.md) | 30 mg + |\n"
            "\n"
            "| [静脉注射](/x.md) | |\n"
            "| --- | --- |\n"
            "| **[剂量](/x.md)** | |\n"
            "| [阈值](/x.md) | < 3.33 mg |\n"
            "| [严重](/x.md) | 10 mg + |\n"
        )
        doses = _parse_md(md)["doses"]
        self.assertEqual(set(doses), {"oral", "intravenous"})
        self.assertEqual(doses["oral"]["threshold"], 10.0)
        self.assertEqual(doses["intravenous"]["threshold"], 3.33)

    def test_route_header_with_dose_column_label_splits_routes(self):
        # 3-MeO-PCP / DMT use "| **[抽吸]** | **剂量** |".
        md = (
            "| **[抽吸](/x.md)** | **剂量** |\n"
            "| --- | --- |\n"
            "| 阈值 | 2 mg |\n"
            "| **[静脉注射](/x.md)** | **剂量** |\n"
            "| --- | --- |\n"
            "| 阈值 | 4 mg |\n"
        )
        doses = _parse_md(md)["doses"]
        self.assertEqual(set(doses), {"inhalation", "intravenous"})
        self.assertEqual(doses["inhalation"]["threshold"], 2.0)
        self.assertEqual(doses["intravenous"]["threshold"], 4.0)

    def test_arrow_bold_route_headers_split_routes(self):
        md = (
            "| **⬇ [舌下含服](/x.md)** | |\n"
            "| [阈值](/x.md) | 50 µg |\n"
            "| [中等](/x.md) | 500 - 700 µg |\n"
            "| **⬇ [鼻吸](/x.md#鼻吸)** | |\n"
            "| [阈值](/x.md) | 40 µg |\n"
            "| [中等](/x.md) | 400 - 600 µg |\n"
        )
        doses = _parse_md(md)["doses"]
        self.assertEqual(set(doses), {"sublingual", "insufflation"})
        self.assertEqual(doses["sublingual"]["threshold"], 50.0)
        self.assertEqual(doses["insufflation"]["threshold"], 40.0)

    def test_bold_section_headers_are_not_mistaken_for_routes(self):
        md = (
            "| **[剂量](/x.md)** | |\n"
            "| [阈值](/x.md) | 100 mg |\n"
            "| **持续时间** | |\n"
            "| [总时长](/x.md) | 4 - 6 小时 |\n"
        )
        doses = _parse_md(md)["doses"]
        self.assertEqual(set(doses), {"oral"})

    def test_muscle_relaxation_effect_not_matched_as_im_route(self):
        self.assertIsNone(_mod.match_route("肌肉松弛"))
        self.assertEqual(_mod.match_route("肌肉注射"), "intramuscular")
        self.assertEqual(_mod.match_route("肛注"), "rectal")
        self.assertEqual(_mod.match_route("口含"), "sublingual")


class TestStripMdAndProseExtraction(unittest.TestCase):
    def test_clickable_image_and_plain_image_stripped(self):
        self.assertEqual(_mod.strip_md("[![Thujone](/文件/Thujone.png)](/文件/Thujone.png)"), "")
        self.assertEqual(_mod.strip_md("![](../文件/Ephedrine.svg){.dark-adapt width=300}"), "")

    def test_escaped_footnotes_stripped(self):
        self.assertEqual(_mod.strip_md(r"吗啡提取自罂粟。\[6\]"), "吗啡提取自罂粟。")
        self.assertEqual(_mod.strip_md(r"10 mg + \[2\] \[3\]"), "10 mg +")

    def test_latex_and_italics_cleaned(self):
        self.assertEqual(_mod.strip_md(r"含有 $\alpha_{2}\delta$ 亚基"), "含有 α2δ 亚基")
        self.assertEqual(_mod.strip_md(r"约为 $\frac{2}{7}$"), "约为 2/7")
        self.assertEqual(_mod.strip_md("属于 _抑制剂_ 类别"), "属于 抑制剂 类别")

    def test_meow_particle_cleaned_without_breaking_4mmc_nickname(self):
        self.assertEqual(
            _mod.clean_prose("这是一种新型迷幻剂喵。"),
            "这是一种新型迷幻剂。",
        )
        self.assertEqual(
            _mod.clean_prose("4-MMC（俗称喵喵）是一种卡西酮类兴奋剂喵。"),
            "4-MMC（俗称喵喵）是一种卡西酮类兴奋剂。",
        )

    def test_caption_and_disclaimer_filtered_from_description(self):
        md = (
            "---\ntitle: 阿普唑仑\n---\n\n"
            '!!! danger "联用危险"\n\n'
            "    **当苯二氮䓬类物质联用其他抑制剂时，可能导致致命的药物过量。**[^1]\n\n"
            "    强烈建议不要联用这些物质，尤其是在中等到严重剂量下。\n\n"
            "由于个体体重、耐受性、新陈代谢和个人敏感度的差异，请务必从低剂量开始。\n\n"
            "**免责声明：** 本站的给药剂量信息收集自用户和相关资源，仅供教育目的使用。\n\n"
            "/// caption\n结构示意图\n///\n\n"
            "**阿普唑仑**（Alprazolam）是一种苯二氮䓬类抑制剂，具有显著的抗焦虑与镇静效应。\n\n"
            "## 药理学\n\n"
            "/// caption\n机制示意图\n///\n\n"
            "阿普唑仑作为 GABAA 受体的正变构调节剂发挥作用喵。\n"
        )
        rec = _parse_md(md)
        self.assertEqual(
            rec["description"],
            "阿普唑仑（Alprazolam）是一种苯二氮䓬类抑制剂，具有显著的抗焦虑与镇静效应。",
        )
        self.assertEqual(
            rec["mechanism"],
            "阿普唑仑作为 GABAA 受体的正变构调节剂发挥作用。",
        )


class TestMetadataExtraction(unittest.TestCase):
    def test_lowercase_cas_and_endash_cas(self):
        self.assertEqual(_mod.pick_cas("77872–41–4"), "77872-41-4")
        rec = _parse_md(
            "---\ntitle: PCA\n---\n\n"
            "| cas | 2201-24-3 |\n"
            "| 活性分类 | 解离剂 |\n"
            "| 分子式 | C12H17N |\n\n"
            "PCA（研究代号 8）是一种芳基环己胺类（Arylcyclohexylamine，ACH）化合物，"
            "属于 PCA（1-苯基环己胺）衍生物，主要作为非竞争性 NMDA 受体 PCP 结合位点拮抗剂发挥作用。\n"
        )
        self.assertEqual(rec["cas"], "2201-24-3")
        self.assertEqual(rec["categories"], ["解离剂"])
        self.assertEqual(rec["formula"], "C12H17N")

    def test_expanded_metadata_labels_and_freebase_formula(self):
        md = (
            "---\ntitle: 美洛加巴林\n---\n\n"
            "| 分子式 | 游离碱：C<sub>12</sub>H<sub>19</sub>NO<sub>2</sub><br>"
            "苯磺酸盐：C<sub>12</sub>H<sub>19</sub>NO<sub>2</sub>·C<sub>6</sub>H<sub>6</sub>O<sub>3</sub>S |\n"
            "| 通用名称 | Mirogabalin／DS-5565 |\n"
            "| 俗名 | Tarlige |\n"
            "| 系统名 | mirogabalin-iupac |\n"
            "| 精神药理分类 | 抑制剂 |\n"
            "| 精神药效 | 加巴喷丁类 |\n\n"
            "**美洛加巴林**（Mirogabalin）是一种加巴喷丁类镇痛药，对电压门控钙通道 α2δ 亚基具高亲和力。\n"
        )
        rec = _parse_md(md)
        self.assertEqual(rec["formula"], "C12H19NO2")
        self.assertEqual(rec["iupac"], "mirogabalin-iupac")
        self.assertIn("Mirogabalin", rec["names"])
        self.assertIn("DS-5565", rec["names"])
        self.assertIn("Tarlige", rec["names"])
        self.assertEqual(rec["categories"], ["抑制剂", "加巴喷丁类"])


class TestRejoinLocantSplits(unittest.TestCase):
    def test_single_locant_comma_is_rejoined(self):
        self.assertEqual(
            _mod.rejoin_locant_splits(["4-Bromo-2", "5-dimethoxyphenethylamine"]),
            ["4-Bromo-2,5-dimethoxyphenethylamine"],
        )

    def test_prime_locant_is_rejoined(self):
        self.assertEqual(
            _mod.split_names("3,4-MD-PCPy、3′,4′-MD-PCPy、MDPCPy"),
            ["3,4-MD-PCPy", "3′,4′-MD-PCPy", "MDPCPy"],
        )

    def test_nn_locant_is_rejoined(self):
        self.assertEqual(
            _mod.split_names("DMT, N,N-DMT, Dmitry"),
            ["DMT", "N,N-DMT", "Dmitry"],
        )

    def test_fullwidth_slash_splits_names(self):
        self.assertEqual(_mod.split_names("甲／乙"), ["甲", "乙"])

    def test_cjk_name_is_rejoined(self):
        self.assertEqual(
            _mod.rejoin_locant_splits(["4-氯-2", "5-二甲氧基苯乙胺"]),
            ["4-氯-2,5-二甲氧基苯乙胺"],
        )

    def test_locant_chain_collapses_to_one_name(self):
        self.assertEqual(
            _mod.rejoin_locant_splits(
                ["8-bromo-2", "3", "6", "7-benzo-dihydro-difuran-ethylamine"]
            ),
            ["8-bromo-2,3,6,7-benzo-dihydro-difuran-ethylamine"],
        )

    def test_leading_locant_keeps_preceding_acronym_separate(self):
        self.assertEqual(
            _mod.rejoin_locant_splits(["DMPEA", "2", "5-二甲氧基苯乙胺"]),
            ["DMPEA", "2,5-二甲氧基苯乙胺"],
        )

    def test_genuinely_separate_names_are_untouched(self):
        self.assertEqual(
            _mod.rejoin_locant_splits(["Mephedrone", "4-MMC", "Meow"]),
            ["Mephedrone", "4-MMC", "Meow"],
        )

    def test_trailing_digit_without_a_locant_follower_is_untouched(self):
        self.assertEqual(_mod.rejoin_locant_splits(["JWH-018", "AM-2201"]), ["JWH-018", "AM-2201"])


class TestSplitNamesKeepsSystematicNamesWhole(unittest.TestCase):
    def test_stereo_descriptor_comma_does_not_split(self):
        self.assertEqual(
            _mod.split_names("(1S,2S)-2-(methylamino)-1-phenylpropan-1-ol"),
            ["(1S,2S)-2-(methylamino)-1-phenylpropan-1-ol"],
        )

    def test_separators_outside_brackets_still_split(self):
        self.assertEqual(
            _mod.split_names("伪麻黄碱（Pseudoephedrine）、Sudafed, pseudo"),
            ["伪麻黄碱（Pseudoephedrine）", "Sudafed", "pseudo"],
        )

    def test_substituent_is_not_mined_as_an_english_name(self):
        self.assertIsNone(_mod._PAREN_EN_RE.search("2S)-2-(methylamino)-1-phenylpropan-1-ol"))
        self.assertEqual(
            _mod._PAREN_EN_RE.search("哌甲酯（Methylphenidate）").group(1), "Methylphenidate"
        )


class TestPageLayouts(unittest.TestCase):
    def test_heading_route_sections_keep_their_own_ladders(self):
        rec = _parse_md(
            "---\ntitle: X\n---\n\n#### **口服**\n\n| 剂量 | |\n|---|---|\n"
            "| 阈值 | 5 mg |\n| 中等 | 10 ~ 25 mg |\n\n#### **静脉注射**\n\n"
            "| 剂量 | |\n|---|---|\n| 阈值 | 2 mg |\n| 中等 | 7.5 ~ 10 mg |\n\nprose.\n"
        )
        self.assertEqual(rec["doses"]["oral"]["common"], {"min": 10.0, "max": 25.0})
        self.assertEqual(rec["doses"]["intravenous"]["common"], {"min": 7.5, "max": 10.0})

    def test_every_route_column_reads_into_its_own_route(self):
        rec = _parse_md(
            "---\ntitle: X\n---\n\n- | 给药途径 | 🔽 抽吸 | 🔽 口服 | 🔽 颊部给药 |\n"
            "  | --- | --- | --- | --- |\n  | 阈值 | 0.1 mg | 1 mg | 0.5 mg |\n\nprose.\n"
        )
        self.assertEqual(rec["doses"]["inhalation"]["threshold"], 0.1)
        self.assertEqual(rec["doses"]["oral"]["threshold"], 1.0)
        self.assertEqual(rec["doses"]["buccal"]["threshold"], 0.5)

    def test_cas_cell_keeps_the_first_number(self):
        rec = _parse_md(
            "---\ntitle: X\n---\n\n| CAS 号 | 113-45-1<br>298-59-9（盐酸盐） |\n"
            "| 阈值 | 5 mg |\n\nprose.\n"
        )
        self.assertEqual(rec["cas"], "113-45-1")

    def test_cas_prefers_the_racemate_over_a_leading_enantiomer(self):
        pick = _mod.pick_cas
        self.assertEqual(pick("537-46-2（右旋）<br>7632-10-2（消旋）"), "7632-10-2")
        self.assertEqual(pick("300-62-9<br>2706-50-5（消旋盐酸盐）"), "300-62-9")


class TestTranslateAndVocabFixes(unittest.TestCase):
    def test_cjk_regex_covers_extension_a(self):
        # 䓬 (U+44EC) sits in CJK Unified Ideographs Extension A.
        self.assertIsNotNone(_translate.CJK.search("苯二氮䓬"))
        self.assertIsNone(_translate.CJK.search("Alprazolam"))

    def test_load_canonical_by_slug_never_creates_missing_db(self):
        with tempfile.TemporaryDirectory() as tmp:
            missing_db = Path(tmp) / "does-not-exist.sqlite"
            self.assertEqual(_translate.load_canonical_by_slug(missing_db), {})
            self.assertFalse(missing_db.exists())

    def test_names_itself_handles_abbreviations(self):
        # "P. cubensis" and "var. caerulea" must not split the first sentence.
        extract = (
            "Psilocybe cubensis (commonly known as P. cubensis or magic mushrooms) "
            "is a psychedelic mushroom. It grows worldwide."
        )
        self.assertTrue(_translate.names_itself("magic mushrooms", "Psilocybe cubensis", extract))
        extract_var = (
            "Nymphaea nouchali var. caerulea (also known as Blue Lotus) is a water lily. "
            "It contains aporphine."
        )
        self.assertTrue(_translate.names_itself("Blue Lotus", "Blue lily", extract_var))
        self.assertFalse(
            _translate.names_itself(
                "Dimenhydrinate",
                "Diphenhydramine",
                "Diphenhydramine is a first-generation antihistamine. Dimenhydrinate is a salt.",
            )
        )
        self.assertFalse(
            _translate.names_itself(
                "MDMC",
                "MDMC",
                "MDMC may refer to:\n\nEDMA, a psychedelic substance.",
            )
        )

    def test_gen_effect_vocab_zh_preserves_aliases_and_non_effects(self):
        with tempfile.TemporaryDirectory() as tmp:
            out_copy = Path(tmp) / "effect_vocab_zh.json"
            original = json.loads(_vocab_gen.OUT.read_text(encoding="utf-8"))
            out_copy.write_text(json.dumps(original, ensure_ascii=False), encoding="utf-8")
            old_out = _vocab_gen.OUT
            try:
                _vocab_gen.OUT = out_copy
                import sys as _sys

                old_argv = _sys.argv
                try:
                    _sys.argv = ["gen_effect_vocab_zh.py", "--write"]
                    rc = _vocab_gen.main()
                finally:
                    _sys.argv = old_argv
                self.assertEqual(rc, 0)
                rewritten = json.loads(out_copy.read_text(encoding="utf-8"))
                self.assertEqual(rewritten["aliases"], original["aliases"])
                self.assertEqual(rewritten["non_effects"], original["non_effects"])
                self.assertIn("aliases", rewritten["_meta"])
                self.assertIn("non_effects", rewritten["_meta"])
                self.assertEqual(len(rewritten["labels"]), len(original["labels"]))
            finally:
                _vocab_gen.OUT = old_out


if __name__ == "__main__":
    unittest.main(verbosity=2)
