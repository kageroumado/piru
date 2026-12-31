"""Deterministic Schema v7, Swift-parity, and executable DDI verification suite.

Pins objective, machine-checkable invariants across all Schema v7 tables and
high-risk data surfaces so regressions fail Python CI in < 1 second instead of
waiting for a manual audit or a 5-minute iOS Simulator run:

  1. Localized names hygiene (mirrors Swift LocalizedSubstanceNameTests + blocks
     periodic-table element collisions, Wikipedia disambiguators, QIDs, identity
     translations, ASCII fallbacks in non-Latin locales, and alias overlap).
  2. Flagship `brand_rank = 0` protection & regional brand hygiene (mirrors Swift
     SubstanceSecondaryLineTests + ProductNameCaptureTests and blocks generic +
     manufacturer pseudo-brands, dosage prose, glued TFDA strengths, and bad parens).
  3. False pharmaceutical enrichment guard (research chemicals outside an explicit
     approved allowlist never receive `is_approved_medicine = 1` or Rx records).
  4. Combination products canonical deduplication, component integrity, and
     flagship combo resolution (`Vicodin`, `Percocet`, `Ultracet`, `Augmentin`,
     `Pan-D`, `Combiflam`, `イブ`, `バファリン`, etc.).
  5. Product codes (`product_codes` / `coded_products`) format, referential
     integrity, volume floor, and short-name collision guards (`GHB`/`THC`/`CBD`).
  6. RDKit SMILES ↔ molecular_weight physical consistency across shipped molecules.
  7. Executable mechanistic DDI clinical gold-standard harness: evaluates 35
     FDA/CPIC positive & negative clinical pairs directly against the shipped
     `enzyme_transporter_roles`, `pd_risk_profiles`, `pd_interaction_rules`, and
     `pair_interaction_overrides` tables (including prodrug bioactivation polarity
     and explicit clinical suppress overrides).

Run from the repo root:
    python3 pipeline/build/tests/test_open_pharma_v7.py
"""

from __future__ import annotations

import json
import re
import sqlite3
import sys
import unittest
from pathlib import Path

from rdkit import Chem
from rdkit.Chem import Descriptors

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / "pipeline"))
sys.path.insert(0, str(REPO / "pipeline/build"))
import open_pharma_v7
from product_codes import gtin14_from_ean

DB = REPO / "Piru/Data/piru-substances.sqlite"
BRANDS_JSON = REPO / "data/curated/brands.json"


class _DBTestCase(unittest.TestCase):
    conn: sqlite3.Connection

    @classmethod
    def setUpClass(cls) -> None:
        if not DB.exists():
            raise unittest.SkipTest(f"{DB} not built — run pipeline/build.sh fast")
        cls.conn = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)

    @classmethod
    def tearDownClass(cls) -> None:
        if hasattr(cls, "conn") and cls.conn is not None:
            cls.conn.close()


def _db() -> sqlite3.Connection:
    if not DB.exists():
        raise unittest.SkipTest(f"{DB} not built — run pipeline/build.sh fast")
    return sqlite3.connect(f"file:{DB}?mode=ro", uri=True)


# ---------------------------------------------------------------------------
# Reference mechanistic DDI evaluator (reads directly from built SQLite)
# ---------------------------------------------------------------------------

_SEVERITY_ORDER = {"none": 0, "caution": 1, "unsafe": 2, "dangerous": 3}


def evaluate_ddi_pair(conn: sqlite3.Connection, name_a: str, name_b: str) -> dict:
    """Deterministic clinical interaction evaluator mirroring Piru's v7 tables.

    Returns ``{"severity": ..., "mechanisms": [...], "suppressed": bool, "findings": [...]}``.
    """

    def resolve(name: str) -> int:
        row = conn.execute(
            "SELECT id FROM substances WHERE LOWER(canonical_name) = LOWER(?)", (name,)
        ).fetchone()
        if row:
            return row[0]
        row = conn.execute(
            "SELECT substance_id FROM aliases WHERE LOWER(alias) = LOWER(?) LIMIT 1", (name,)
        ).fetchone()
        if row:
            return row[0]
        raise AssertionError(f"Substance not found in DB: {name!r}")

    sid_a = resolve(name_a)
    sid_b = resolve(name_b)
    lo, hi = (sid_a, sid_b) if sid_a < sid_b else (sid_b, sid_a)

    # 1. Explicit pair override wins (either suppress or elevated verdict)
    ov = conn.execute(
        "SELECT verdict, mechanism, note FROM pair_interaction_overrides "
        "WHERE substance_id_a = ? AND substance_id_b = ?",
        (lo, hi),
    ).fetchone()
    if ov:
        verdict, mechanism, note = ov
        if verdict == "suppress":
            return {
                "severity": "none",
                "mechanisms": [],
                "suppressed": True,
                "findings": [f"override:suppress ({note})"],
            }
        return {
            "severity": verdict,
            "mechanisms": [mechanism],
            "suppressed": False,
            "findings": [f"override:{verdict}:{mechanism} ({note})"],
        }

    findings: list[str] = []
    mechanisms: set[str] = set()
    best = "none"

    def bump(sev: str, mech: str, desc: str) -> None:
        nonlocal best
        if _SEVERITY_ORDER[sev] > _SEVERITY_ORDER[best]:
            best = sev
        mechanisms.add(mech)
        findings.append(desc)

    # 2. Mechanistic PK evaluation (both directions: A perpetrator -> B victim, B -> A)
    roles_a = conn.execute(
        "SELECT pathway, role, tier, is_prodrug_activation FROM enzyme_transporter_roles "
        "WHERE substance_id = ?",
        (sid_a,),
    ).fetchall()
    roles_b = conn.execute(
        "SELECT pathway, role, tier, is_prodrug_activation FROM enzyme_transporter_roles "
        "WHERE substance_id = ?",
        (sid_b,),
    ).fetchall()

    for perp_roles, vic_roles, label in (
        (roles_a, roles_b, f"{name_a}->{name_b}"),
        (roles_b, roles_a, f"{name_b}->{name_a}"),
    ):
        for p_path, p_role, p_tier, _ in perp_roles:
            if p_role not in ("inhibitor", "inducer"):
                continue
            for v_path, v_role, v_tier, is_prodrug in vic_roles:
                if v_role != "substrate" or v_path != p_path:
                    continue
                if p_tier == "strong" and v_tier in ("sensitive", "narrow_ti"):
                    sev = "dangerous" if v_tier == "narrow_ti" else "unsafe"
                elif p_tier == "strong" and v_tier in ("moderate_sensitive", "substrate"):
                    sev = "unsafe"
                elif p_tier == "moderate" and v_tier in ("sensitive", "narrow_ti"):
                    sev = "unsafe" if v_tier == "narrow_ti" else "caution"
                elif p_tier == "moderate" and v_tier in ("moderate_sensitive", "substrate"):
                    sev = "caution"
                else:
                    continue
                if is_prodrug:
                    mech = "efficacyLoss" if p_role == "inhibitor" else "toxicity"
                else:
                    mech = "toxicity" if p_role == "inhibitor" else "efficacyLoss"
                bump(
                    sev,
                    mech,
                    f"pk:{label}:{p_path}:{p_role}({p_tier})->{v_tier}:prodrug={is_prodrug}",
                )

    # 3. Mechanistic PD evaluation
    traits_a = dict(
        conn.execute(
            "SELECT trait, grade FROM pd_risk_profiles WHERE substance_id = ?", (sid_a,)
        ).fetchall()
    )
    traits_b = dict(
        conn.execute(
            "SELECT trait, grade FROM pd_risk_profiles WHERE substance_id = ?", (sid_b,)
        ).fetchall()
    )
    for rkey, ta, mga, tb, mgb, sev, mech in conn.execute(
        "SELECT rule_key, trait_a, min_grade_a, trait_b, min_grade_b, severity, mechanism "
        "FROM pd_interaction_rules"
    ).fetchall():
        hit_fwd = traits_a.get(ta, 0) >= mga and traits_b.get(tb, 0) >= mgb
        hit_rev = traits_b.get(ta, 0) >= mga and traits_a.get(tb, 0) >= mgb
        if hit_fwd or hit_rev:
            bump(sev, mech, f"pd:{rkey}:{sev}:{mech}")

    return {
        "severity": best,
        "mechanisms": sorted(mechanisms),
        "suppressed": False,
        "findings": findings,
    }


# ---------------------------------------------------------------------------
# 1. Localized names hygiene (Swift LocalizedSubstanceNameTests parity)
# ---------------------------------------------------------------------------


class TestLocalizedNamesHygiene(unittest.TestCase):
    #: Chemical element names in non-English locales that previously attached to
    #: short-code drugs via Wikidata Q-ID collisions (B→Boron, SB→Antimony, etc.).
    ELEMENT_COLLISION_WORDS = {
        "bor",
        "bore",
        "boro",
        "boron",
        "бор",
        "ホウ素",
        "붕소",
        "antimon",
        "antimoine",
        "antimonio",
        "antimônio",
        "сурьма",
        "アンチモン",
        "안티모니",
        "tantal",
        "tantale",
        "tantalio",
        "tântalo",
        "тантал",
        "タンタル",
        "탄탈럼",
        "terbium",
        "terbio",
        "térbio",
        "тербий",
        "テルビウム",
        "터븀",
        "tellur",
        "tellure",
        "telurio",
        "telúrio",
        "теллур",
        "テルル",
        "텔루륨",
        "thulium",
        "tulio",
        "túlio",
        "тулий",
        "ツリウム",
        "툴륨",
    }
    NON_LATIN_LOCALES = {"ja", "zh-Hans", "zh-Hant", "ru", "ko"}

    def test_no_identity_translations(self) -> None:
        bad = [
            f"{canon} [{lang}] = {loc!r}"
            for canon, lang, loc in _db().execute(
                "SELECT s.canonical_name, l.lang, l.name "
                "FROM localized_names l JOIN substances s ON s.id = l.substance_id"
            )
            if canon.strip().casefold() == loc.strip().casefold()
        ]
        self.assertEqual(bad, [], "identity translations in localized_names")

    def test_no_disambiguators_racemate_prefixes_or_qids(self) -> None:
        bad = []
        for canon, lang, loc in _db().execute(
            "SELECT s.canonical_name, l.lang, l.name "
            "FROM localized_names l JOIN substances s ON s.id = l.substance_id"
        ):
            if re.search(r"^(?:Q\d+|\(RS\)-|\(±\)-|\(\+/-\)-)", loc) or re.search(
                r"\s*[(\uff08](?:drug|medication|medicine|compound|chemical|substance|pharmaceutical|"
                r"arzneistoff|médicament|fármaco|薬|薬物|药物|藥物|вещество|약물)[)\uff09]\s*$",
                loc,
                re.I,
            ):
                bad.append(f"{canon} [{lang}] = {loc!r}")
        self.assertEqual(bad, [], "dirty Wikidata/Wikipedia suffixes in localized_names")

    def test_no_pure_ascii_fallbacks_in_non_latin_locales(self) -> None:
        bad = []
        for canon, lang, loc in _db().execute(
            "SELECT s.canonical_name, l.lang, l.name "
            "FROM localized_names l JOIN substances s ON s.id = l.substance_id"
        ):
            if lang in self.NON_LATIN_LOCALES and loc.isascii():
                bad.append(f"{canon} [{lang}] = {loc!r}")
        self.assertEqual(bad, [], "pure-ASCII strings in CJK/Cyrillic/Hangul localized_names")

    def test_no_periodic_table_element_collisions_on_non_elements(self) -> None:
        element_substances = {"boron", "antimony", "tantalum", "terbium", "tellurium", "thulium"}
        bad = []
        for canon, lang, loc in _db().execute(
            "SELECT s.canonical_name, l.lang, l.name "
            "FROM localized_names l JOIN substances s ON s.id = l.substance_id"
        ):
            if canon.lower() in element_substances:
                continue
            if loc.strip().lower() in self.ELEMENT_COLLISION_WORDS:
                bad.append(f"{canon} [{lang}] = {loc!r}")
        self.assertEqual(bad, [], "periodic-table element names attached to non-element drugs")

    def test_no_localized_name_duplicates_same_substance_alias(self) -> None:
        """Mirrors Swift LocalizedSubstanceNameTests: a translated generic name
        must not also appear in aliases for the same substance."""
        db = _db()
        # Only check new Wikidata / v7 regional sources + global invariant on exact casefold overlap
        # (existing curated/freeodwiki aliases are allowed only if Swift tests allow them; check exact parity).
        bad = [
            f"{canon} [{lang}]: {loc!r} (alias source={slug})"
            for canon, lang, loc, slug in db.execute(
                """
                SELECT s.canonical_name, l.lang, l.name, src.slug
                FROM localized_names l
                JOIN substances s ON s.id = l.substance_id
                JOIN aliases a ON a.substance_id = l.substance_id AND LOWER(a.alias) = LOWER(l.name)
                JOIN sources src ON src.id = a.source_id
                WHERE src.slug IN (
                    'juriscription', 'openfda-ndc', 'fda-gsrs', 'ansm-bdpm',
                    'health-canada-dpd', 'aemps-cima', 'anvisa', 'tfda', 'mhlw-nhi'
                )
                """
            )
        ]
        self.assertEqual(bad, [], "v7 regional aliases overlapping localized_names")


# ---------------------------------------------------------------------------
# 2. Flagship brand_rank = 0 protection & regional brand hygiene
# ---------------------------------------------------------------------------


class TestBrandHygiene(unittest.TestCase):
    MANUFACTURER_GENERIC_RE = re.compile(
        r"\b(?:TEVA|SANDOZ|BIOGARAN|ARROW\s+LAB|EUROGENERICS|VIATRIS|EG\s+LABO|"
        r"MYLAN|AUROBINDO|ZENTIVA|KRKA|STADA|RATIOPHARM|HEXAL|ACCORD|"
        r"CRISTERS|ALTER|EVOLUGEN|RANBAXY|SUN\s+PHARMA|CIPLA|LUPIN)\b",
        re.I,
    )
    DOSAGE_PROSE_RE = re.compile(
        r"(?:\bPOUR\s+CENT\b|\bcrème\b|\bpommade\b|\bcomprimé\b|\bgélule\b|"
        r"\b\d+(?:\.\d+)?\s*(?:mg|mcg|µg|ml|mL|g/%|UI|IU)\b|[毫微][克公]|膜衣錠|膠囊|注射液)",
        re.I,
    )

    def test_flagship_rank_zero_matches_curated_brands_only(self) -> None:
        """Mirrors Swift SubstanceSecondaryLineTests: Vyvanse, Ritalin, Adderall,
        Xanax, Prozac stay at rank 0 and regional brands never steal rank 0."""
        db = _db()
        curated = {
            (entry["parent"].lower(), entry["brand"].lower())
            for entry in json.loads(BRANDS_JSON.read_text())["brands"]
            if entry.get("rank", 0) == 0
        }
        rogue = [
            f"{canon}: {alias!r} (source={slug})"
            for canon, alias, slug in db.execute(
                """
                SELECT s.canonical_name, a.alias, src.slug
                FROM aliases a
                JOIN substances s ON s.id = a.substance_id
                JOIN sources src ON src.id = a.source_id
                WHERE a.brand_rank = 0
                """
            )
            if (canon.lower(), alias.lower()) not in curated
        ]
        self.assertEqual(rogue, [], "non-curated alias holding brand_rank = 0")

        for sub, brand in (
            ("Lisdexamfetamine", "Vyvanse"),
            ("Methylphenidate", "Ritalin"),
            ("Amphetamine", "Adderall"),
            ("Alprazolam", "Xanax"),
            ("Fluoxetine", "Prozac"),
        ):
            row = db.execute(
                "SELECT a.brand_rank FROM aliases a JOIN substances s ON s.id = a.substance_id "
                "WHERE s.canonical_name = ? AND LOWER(a.alias) = LOWER(?)",
                (sub, brand),
            ).fetchone()
            self.assertIsNotNone(row, f"missing flagship brand {brand} on {sub}")
            self.assertEqual(row[0], 0, f"{brand} on {sub} lost brand_rank = 0")

    def test_regional_brands_are_clean_proprietary_names(self) -> None:
        db = _db()
        bad_mfr = []
        bad_prose = []
        bad_parens = []
        bad_short = []
        for canon, alias, cc in db.execute(
            """
            SELECT s.canonical_name, a.alias, a.country_codes
            FROM aliases a
            JOIN substances s ON s.id = a.substance_id
            WHERE a.country_codes IS NOT NULL AND a.country_codes != ''
              AND a.brand_rank = 3
            """
        ):
            if alias.count("(") != alias.count(")"):
                bad_parens.append(f"{canon} [{cc}]: {alias!r}")
            if alias.isascii() and len(alias.strip()) <= 2:
                bad_short.append(f"{canon} [{cc}]: {alias!r}")
            # Generic + manufacturer pseudo-brand (e.g. "IBUPROFENE TEVA")
            if (
                self.MANUFACTURER_GENERIC_RE.search(alias)
                and canon.split()[0].lower()[:5] in alias.lower()
            ):
                bad_mfr.append(f"{canon} [{cc}]: {alias!r}")
            if self.DOSAGE_PROSE_RE.search(alias):
                bad_prose.append(f"{canon} [{cc}]: {alias!r}")

        self.assertEqual(bad_parens, [], "unbalanced parentheses in regional brands")
        self.assertEqual(bad_short, [], "<=2-char ASCII regional brands")
        self.assertEqual(
            bad_mfr[:20], [], f"{len(bad_mfr)} generic+manufacturer regional pseudo-brands"
        )
        self.assertEqual(bad_prose[:20], [], f"{len(bad_prose)} dosage-prose regional brands")


# ---------------------------------------------------------------------------
# 3. False pharmaceutical enrichment guard
# ---------------------------------------------------------------------------


class TestFalsePharmaEnrichmentGuard(unittest.TestCase):
    #: Research-chemical-tagged rows that legitimately have regulatory approvals
    #: or clinical medicinal status.
    APPROVED_RC_ALLOWLIST = {
        "Ketamine",
        "MDMA",
        "Psilocybin",
        "Efavirenz",
        "Fenfluramine",
        "Ibogaine",
        "Modafinil",
        "Armodafinil",
        "Fladrafinil",
        "Phenibut",
        "Tianeptine",
        "Bromantane",
        "Semax",
        "Selank",
        "Piracetam",
        "Phenylpiracetam",
        "Aniracetam",
        "Oxiracetam",
        "Pramiracetam",
        "Noopept",
        "BPC-157",
        "TB-500",
        "Melanotan II",
        "PT-141",
        "Bremelanotide",
        "DNP",
        "2C-B",
        "Tofisopam",
        "Etifoxine",
        "Fabomotizole",
        "Picamilon",
        "Memantine",
        "Amantadine",
        "Selegiline",
        "Rasagiline",
        "Riluzole",
        "Methylene blue",
        "N-Acetylcysteine",
        "Agmatine",
        "Adrafinil",
        "Clomethiazole",
        "Etizolam",
        "Prolintane",
    }

    def test_research_chemicals_are_not_falsely_marked_approved_medicines(self) -> None:
        bad = [
            name
            for (name,) in _db().execute(
                """
                SELECT DISTINCT s.canonical_name
                FROM substances s
                JOIN tags t ON t.substance_id = s.id
                WHERE t.tag = 'research-chemical'
                  AND s.is_approved_medicine = 1
                """
            )
            if name not in self.APPROVED_RC_ALLOWLIST
        ]
        self.assertEqual(
            bad,
            [],
            "research-chemical substances falsely flagged is_approved_medicine = 1",
        )


# ---------------------------------------------------------------------------
# 4. Combination products integrity & canonical deduplication
# ---------------------------------------------------------------------------


class TestCombinationProducts(unittest.TestCase):
    def test_every_combo_has_at_least_two_distinct_valid_components(self) -> None:
        db = _db()
        total = db.execute("SELECT COUNT(*) FROM combination_products").fetchone()[0]
        self.assertGreaterEqual(total, 500, "unexpectedly few combination_products")
        bad = db.execute(
            """
            SELECT p.slug, COUNT(DISTINCT c.substance_id) AS n
            FROM combination_products p
            LEFT JOIN combination_components c ON c.product_id = p.id
            GROUP BY p.id
            HAVING n < 2
            """
        ).fetchall()
        self.assertEqual(bad, [], "combination_products with < 2 distinct components")

    def test_no_duplicate_canonical_component_signatures(self) -> None:
        """No two combination_products may represent the exact same sorted set
        of (substance_id, mg-normalized amount, unit)."""
        db = _db()
        by_prod: dict[int, list[tuple[int, float | None, str]]] = {}
        slugs = dict(db.execute("SELECT id, slug FROM combination_products").fetchall())
        for pid, sid, amt, unit in db.execute(
            "SELECT product_id, substance_id, amount_per_unit, unit FROM combination_components"
        ):
            u = (unit or "mg").lower().strip()
            norm_amt = amt
            if amt is not None and u == "g":
                norm_amt = round(amt * 1000.0, 4)
                u = "mg"
            elif amt is not None and u in ("mcg", "µg", "ug"):
                norm_amt = round(amt / 1000.0, 6)
                u = "mg"
            elif amt is not None:
                norm_amt = round(amt, 4)
            by_prod.setdefault(pid, []).append((sid, norm_amt, u))

        seen: dict[tuple, str] = {}
        dupes = []
        for pid, comps in by_prod.items():
            sig = tuple(sorted(comps, key=lambda x: (x[0], -1.0 if x[1] is None else x[1], x[2])))
            if sig in seen:
                dupes.append(f"{slugs[pid]} duplicates {seen[sig]}")
            else:
                seen[sig] = slugs[pid]
        self.assertEqual(dupes[:20], [], f"{len(dupes)} duplicate canonical combination signatures")

    def test_no_sub_2g_gram_units(self) -> None:
        bad = (
            _db()
            .execute(
                """
            SELECT p.slug, s.canonical_name, c.amount_per_unit, c.unit
            FROM combination_components c
            JOIN combination_products p ON p.id = c.product_id
            JOIN substances s ON s.id = c.substance_id
            WHERE LOWER(c.unit) = 'g' AND c.amount_per_unit IS NOT NULL AND c.amount_per_unit < 2.0
            """
            )
            .fetchall()
        )
        self.assertEqual(bad, [], "combination components using <2 g instead of mg")

    def test_flagship_combos_and_github_issue_stragglers_resolve(self) -> None:
        db = _db()
        expected_combos = {
            "Vicodin": 2,
            "Percocet": 2,
            "Norco": 2,
            "Ultracet": 2,
            "Augmentin": 2,
            "Bactrim": 2,
            "Excedrin": 3,
            "Suboxone": 2,
            "Co-codamol": 2,
            "Combiflam": 2,
            "Pan-D": 2,
            "イブA": 2,
            "バファリンルナ": 2,
        }
        for name, min_comps in expected_combos.items():
            row = db.execute(
                """
                SELECT p.id, COUNT(DISTINCT c.substance_id)
                FROM combination_products p
                JOIN combination_components c ON c.product_id = p.id
                LEFT JOIN combination_product_aliases a ON a.product_id = p.id
                WHERE LOWER(p.brand_family) = LOWER(?)
                   OR LOWER(a.alias) = LOWER(?)
                   OR LOWER(p.canonical_name) LIKE LOWER(?)
                GROUP BY p.id
                LIMIT 1
                """,
                (name, name, f"%{name}%"),
            ).fetchone()
            self.assertIsNotNone(row, f"flagship combination missing: {name}")
            self.assertGreaterEqual(
                row[1], min_comps, f"{name} has fewer than {min_comps} components"
            )

        # Verify #80 / #82 / #83 stragglers folded into the DB
        for generic in ("Formoterol", "Sodium Bicarbonate"):
            row = db.execute(
                "SELECT id FROM substances WHERE LOWER(canonical_name) = LOWER(?)", (generic,)
            ).fetchone()
            self.assertIsNotNone(row, f"missing #82 generic: {generic}")

        for alias, target in (
            ("Simethicone", "Dimethicone"),
            ("Thyroxine sodium", "Levothyroxine"),
            ("Pyridoxal 5'-phosphate", "Vitamin B6"),
            ("Riboflavin", "Vitamin B2"),
            ("Pantothenate", "Pantothenic Acid"),
            ("Ethinylestradiol", "Ethinyl Estradiol"),
            ("Foracort", "Budesonide-Formoterol"),
            ("Sodium citrate", "Sodium"),
        ):
            row = db.execute(
                "SELECT s.canonical_name FROM aliases a JOIN substances s ON s.id = a.substance_id "
                "WHERE LOWER(a.alias) = LOWER(?)",
                (alias,),
            ).fetchone()
            self.assertIsNotNone(row, f"missing #80/#82/#83 alias: {alias}")
            self.assertEqual(row[0], target, f"alias {alias} mapped to {row[0]}, expected {target}")


# ---------------------------------------------------------------------------
# 5. Product codes integrity
# ---------------------------------------------------------------------------


class TestProductCodesIntegrity(unittest.TestCase):
    def test_gtin14_rejects_all_zero_placeholder_upcs(self) -> None:
        self.assertIsNone(gtin14_from_ean("000000000000"))
        self.assertIsNone(gtin14_from_ean("00000000"))
        self.assertEqual(gtin14_from_ean("030045044912"), "00030045044912")

    def test_counts_referential_integrity_and_code_shapes(self) -> None:
        db = _db()
        total = db.execute("SELECT COUNT(*) FROM product_codes").fetchone()[0]
        self.assertGreater(total, 40000, f"product_codes regressed to {total}")

        orphan_codes = db.execute(
            "SELECT COUNT(*) FROM product_codes pc "
            "LEFT JOIN coded_products cp ON cp.id = pc.product_id "
            "WHERE cp.id IS NULL"
        ).fetchone()[0]
        self.assertEqual(orphan_codes, 0, "orphan product_codes rows")

        orphan_products = db.execute(
            "SELECT COUNT(*) FROM coded_products cp "
            "LEFT JOIN substances s ON s.id = cp.substance_id "
            "WHERE cp.substance_id IS NOT NULL AND s.id IS NULL"
        ).fetchone()[0]
        self.assertEqual(orphan_products, 0, "coded_products pointing at missing substance")

        bad_formats = db.execute(
            """
            SELECT code, code_kind FROM product_codes
            WHERE code IS NULL
               OR CAST(code AS INTEGER) < 100000
               OR (code_kind = 'cip13' AND LENGTH(CAST(code AS TEXT)) != 13)
               OR (code_kind = 'ndc' AND LENGTH(CAST(code AS TEXT)) NOT IN (11, 12))
            LIMIT 20
            """
        ).fetchall()
        self.assertEqual(bad_formats, [], "malformed product_codes rows")

    def test_short_name_substances_have_no_false_barcode_matches(self) -> None:
        """GHB/THC/CBD coded products must correspond to genuine approved formulations
        (Xyrem/Xywav/Lumryz, Marinol/Syndros, Epidiolex) rather than random acronym hits."""
        db = _db()
        allowed_keywords = {
            "GHB": ("oxybate", "xyrem", "xywav", "lumryz"),
            "THC": ("dronabinol", "marinol", "syndros", "nabiximols", "sativex"),
            "CBD": ("cannabidiol", "epidiolex", "epidyolex"),
        }
        bad = []
        for sub, kws in allowed_keywords.items():
            rows = db.execute(
                """
                SELECT cp.brand, cp.strength
                FROM coded_products cp
                JOIN substances s ON s.id = cp.substance_id
                WHERE s.canonical_name = ?
                """,
                (sub,),
            ).fetchall()
            for brand, strength in rows:
                joined = f"{brand or ''} {strength or ''}".lower()
                if not any(kw in joined for kw in kws):
                    bad.append(f"{sub}: brand={brand!r} strength={strength!r}")
        self.assertEqual(bad[:15], [], f"{len(bad)} suspect short-name barcode mappings")


# ---------------------------------------------------------------------------
# 6. RDKit SMILES ↔ molecular_weight consistency
# ---------------------------------------------------------------------------


class TestMolecularWeightConsistency(unittest.TestCase):
    def test_smiles_and_stored_molecular_weight_agree(self) -> None:
        """For every shipped single-component SMILES with a stored molecular_weight,
        RDKit's MolWt must agree within max(2.0 Da, 2%). Catches ligand-only SMILES
        and wrong-molecule substitutions deterministically."""
        bad = []
        for name, smiles, mw in _db().execute(
            "SELECT canonical_name, smiles, molecular_weight FROM substances "
            "WHERE smiles IS NOT NULL AND molecular_weight IS NOT NULL"
        ):
            if "." in smiles:
                continue  # multi-component salt/mixture handled by TestWrongKindRows
            mol = Chem.MolFromSmiles(smiles)
            if mol is None:
                bad.append(f"{name}: unparseable SMILES {smiles!r}")
                continue
            calc = Descriptors.MolWt(mol)
            tol = max(2.0, calc * 0.02)
            if abs(calc - mw) > tol:
                bad.append(f"{name}: stored mw={mw:.2f} vs RDKit={calc:.2f}")
        self.assertEqual(bad[:20], [], f"{len(bad)} SMILES vs molecular_weight mismatches")


# ---------------------------------------------------------------------------
# 7. Executable Mechanistic DDI Clinical Gold-Standard Harness
# ---------------------------------------------------------------------------


class TestMechanisticDDIEngine(unittest.TestCase):
    VALID_ROLES = {"substrate", "inhibitor", "inducer"}
    VALID_TIERS = {
        "strong",
        "moderate",
        "weak",
        "sensitive",
        "moderate_sensitive",
        "narrow_ti",
        "substrate",
    }
    VALID_CONF = {"high", "medium", "low"}
    VALID_SEV = {"caution", "unsafe", "dangerous"}
    VALID_OVERRIDE_VERDICTS = {"suppress", "caution", "unsafe", "dangerous"}

    def test_ddi_tables_obey_closed_vocabularies_and_citations(self) -> None:
        db = _db()
        # 1. enzyme_transporter_roles
        etr_rows = db.execute(
            "SELECT id, substance_id, entity_key, pathway, role, tier, confidence, citation_id "
            "FROM enzyme_transporter_roles"
        ).fetchall()
        self.assertGreaterEqual(len(etr_rows), 350)
        bad_etr = []
        for rid, sid, ekey, path, role, tier, conf, cid in etr_rows:
            if sid is None:
                bad_etr.append(f"etr#{rid} ({ekey}): NULL substance_id")
            if role not in self.VALID_ROLES:
                bad_etr.append(f"etr#{rid}: invalid role {role!r}")
            if tier not in self.VALID_TIERS:
                bad_etr.append(f"etr#{rid}: invalid tier {tier!r}")
            if conf not in self.VALID_CONF:
                bad_etr.append(f"etr#{rid}: invalid confidence {conf!r}")
            if cid is None:
                bad_etr.append(f"etr#{rid} ({ekey} {path}): uncited")
        self.assertEqual(bad_etr[:20], [], f"{len(bad_etr)} invalid enzyme_transporter_roles rows")

        # 2. pd_risk_profiles
        pdr_uncited = db.execute(
            "SELECT COUNT(*) FROM pd_risk_profiles WHERE citation_id IS NULL"
        ).fetchone()[0]
        self.assertEqual(pdr_uncited, 0, "uncited pd_risk_profiles rows")

        # 3. pd_interaction_rules
        rules = db.execute(
            "SELECT rule_key, severity, citation_id FROM pd_interaction_rules"
        ).fetchall()
        self.assertGreaterEqual(len(rules), 18)
        bad_rules = [
            f"{rk}: sev={sev!r} cid={cid}"
            for rk, sev, cid in rules
            if sev not in self.VALID_SEV or cid is None
        ]
        self.assertEqual(bad_rules, [], "invalid or uncited pd_interaction_rules")

        # 4. pair_interaction_overrides
        ovs = db.execute(
            "SELECT substance_id_a, substance_id_b, verdict, citation_id "
            "FROM pair_interaction_overrides"
        ).fetchall()
        self.assertGreaterEqual(len(ovs), 10)
        bad_ovs = [
            f"{a}/{b}: verdict={v!r} cid={cid}"
            for a, b, v, cid in ovs
            if v not in self.VALID_OVERRIDE_VERDICTS or cid is None
        ]
        self.assertEqual(bad_ovs, [], "invalid or uncited pair_interaction_overrides")

    def test_clinical_gold_standard_positive_negative_and_polarity_controls(self) -> None:
        """35 FDA/CPIC clinical gold-standard pairs executed against the shipped SQLite."""
        db = _db()

        # (drug_a, drug_b, allowed_severities, required_mechanism_or_None)
        cases: list[tuple[str, str, set[str], str | None]] = [
            # --- Fatal / Dangerous PD Contraindications ---
            ("Sildenafil", "Nitroglycerin", {"dangerous"}, "cardiovascular"),
            ("Tadalafil", "Nitroglycerin", {"dangerous"}, "cardiovascular"),
            ("Riociguat", "Nitroglycerin", {"dangerous"}, "cardiovascular"),
            ("Riociguat", "Sildenafil", {"dangerous"}, "cardiovascular"),
            ("Warfarin", "Ibuprofen", {"dangerous"}, "bleeding"),
            ("Warfarin", "Naproxen", {"dangerous"}, "bleeding"),
            ("Apixaban", "Ibuprofen", {"dangerous"}, "bleeding"),
            ("Warfarin", "Clopidogrel", {"dangerous"}, "bleeding"),
            ("Lithium", "Ibuprofen", {"dangerous"}, "renal"),
            ("Lithium", "Indomethacin", {"dangerous"}, "renal"),
            ("Phenelzine", "Fluoxetine", {"dangerous"}, "serotoninToxicity"),
            ("Phenelzine", "Sumatriptan", {"dangerous"}, "serotoninToxicity"),
            ("Amiodarone", "Haloperidol", {"unsafe", "dangerous"}, "cardiovascular"),
            # --- Unsafe PD / Pair Overrides ---
            ("Allopurinol", "Azathioprine", {"dangerous"}, "toxicity"),
            ("Simvastatin", "Amiodarone", {"unsafe", "dangerous"}, "myopathy"),
            ("Methotrexate", "Ibuprofen", {"unsafe", "dangerous"}, "renal"),
            ("Methotrexate", "Naproxen", {"unsafe", "dangerous"}, "renal"),
            ("Metronidazole", "Alcohol", {"unsafe", "dangerous"}, "toxicity"),
            ("Lisinopril", "Spironolactone", {"unsafe", "dangerous"}, "cardiovascular"),
            ("Lisinopril", "Losartan", {"unsafe", "dangerous"}, "renal"),
            ("Metoprolol", "Verapamil", {"unsafe", "dangerous"}, "cardiovascular"),
            # --- Chelation & Caution PD / Overrides ---
            ("Ciprofloxacin", "Zinc Picolinate", {"caution", "unsafe"}, "absorption"),
            ("Doxycycline", "Calcium", {"caution", "unsafe"}, "absorption"),
            ("Levothyroxine", "Calcium", {"caution"}, "absorption"),
            ("Fluoxetine", "Ibuprofen", {"caution"}, "bleeding"),
            ("Tamsulosin", "Sildenafil", {"caution"}, "cardiovascular"),
            # --- CYP PK Inhibition / Induction ---
            ("Simvastatin", "Clarithromycin", {"unsafe", "dangerous"}, "toxicity"),
            ("Midazolam", "Ketoconazole", {"unsafe", "dangerous"}, "toxicity"),
            ("Warfarin", "Fluconazole", {"unsafe", "dangerous"}, "toxicity"),
            ("St. John's Wort", "Cyclosporine", {"unsafe", "dangerous"}, "efficacyLoss"),
            # --- Prodrug Bioactivation Polarity (MUST be efficacyLoss, NOT toxicity!) ---
            ("Codeine", "Fluoxetine", {"caution", "unsafe", "dangerous"}, "efficacyLoss"),
            ("Clopidogrel", "Omeprazole", {"unsafe", "dangerous"}, "efficacyLoss"),
            # --- Explicit Clinical Suppress Overrides (MUST NOT alert!) ---
            ("Clopidogrel", "Pantoprazole", {"none"}, None),
            ("Doxycycline", "Zinc Picolinate", {"none"}, None),
            # --- Clinical Negative Controls (safe everyday pairs) ---
            ("Pravastatin", "Clarithromycin", {"none"}, None),
            ("Acetaminophen", "Ibuprofen", {"none"}, None),
            ("Metformin", "Omeprazole", {"none"}, None),
        ]

        failures = []
        for a, b, want_sevs, want_mech in cases:
            res = evaluate_ddi_pair(db, a, b)
            if res["severity"] not in want_sevs:
                failures.append(
                    f"{a} + {b}: got severity={res['severity']!r}, expected one of {sorted(want_sevs)} "
                    f"(findings={res['findings']})"
                )
            elif want_mech and want_mech not in res["mechanisms"]:
                failures.append(
                    f"{a} + {b}: got mechanisms={res['mechanisms']}, expected {want_mech!r} "
                    f"(findings={res['findings']})"
                )
            # Explicitly guard prodrug polarity: Codeine+Fluoxetine must never report toxicity
            if (a, b) == ("Codeine", "Fluoxetine") and "toxicity" in res["mechanisms"]:
                failures.append(f"{a} + {b}: inverted prodrug polarity (reported toxicity!)")

        self.assertEqual(
            failures, [], "clinical DDI gold-standard failures:\n" + "\n".join(failures)
        )


# ---------------------------------------------------------------------------
# 7. Systemic ATC primary ranking & Medical Library framing invariants
# ---------------------------------------------------------------------------


class TestMedicalFramingAndATCRanking(unittest.TestCase):
    def test_benchmark_drugs_pick_systemic_atc_and_clinical_category(self) -> None:
        """Systemic therapeutic ATC codes must outrank dental, topical, neonatal-PDA, and
        combination ATC codes, and benchmark medicines must land in their clinical family."""
        db = _db()
        expected = {
            "Ibuprofen": ("M01AE01", "Analgesic"),
            "Naproxen": ("M01AE02", "Analgesic"),
            "Acetaminophen": ("N02BE01", "Analgesic"),
            "Aspirin": ("N02BA01", "Analgesic"),
            "Celecoxib": ("M01AH01", "Analgesic"),
            "Amoxicillin": ("J01CA04", "Antimicrobial"),
            "Metronidazole": ("J01XD01", "Antimicrobial"),
            "Clindamycin": ("J01FF01", "Antimicrobial"),
            "Erythromycin": ("J01FA01", "Antimicrobial"),
            "Doxycycline": ("J01AA02", "Antimicrobial"),
            "Prednisone": ("H02AB07", "Endocrine"),
            "Dexamethasone": ("H02AB02", "Endocrine"),
            "Methylprednisolone": ("H02AB04", "Endocrine"),
            "Rosuvastatin": ("C10AA07", "Cardiovascular"),
            "Amlodipine": ("C08CA01", "Cardiovascular"),
            "Epinephrine": ("C01CA24", "Cardiovascular"),
            "Fluticasone": ("R03BA05", "Respiratory"),
            "Budesonide": ("R03BA02", "Respiratory"),
            "Ketamine": ("N01AX03", "Anesthetic"),
            "Methylphenidate": ("N06BA04", "ADHD & CNS Stimulant"),
            "Naloxone": ("V03AB15", "Addiction Medicine"),
            "Naltrexone": ("N07BB04", "Addiction Medicine"),
            "Magnesium": ("A12CC01", "Supplement"),
            "Potassium": ("A12BA01", "Supplement"),
            "Vitamin B12": ("B03BA01", "Supplement"),
            "Caffeine": ("N06BC01", "Supplement"),
        }
        failures = []
        for cname, (want_atc, want_cat) in expected.items():
            row = db.execute(
                "SELECT is_approved_medicine, atc_primary, medical_category FROM substances WHERE canonical_name = ?",
                (cname,),
            ).fetchone()
            if row is None:
                failures.append(f"{cname}: missing")
                continue
            is_app, got_atc, got_cat = row
            if is_app != 1:
                failures.append(f"{cname}: is_approved_medicine={is_app}, expected 1")
            if got_atc != want_atc:
                failures.append(f"{cname}: atc_primary={got_atc!r}, expected {want_atc!r}")
            if got_cat != want_cat:
                failures.append(f"{cname}: medical_category={got_cat!r}, expected {want_cat!r}")
        self.assertEqual(failures, [], "medical framing regressions:\n" + "\n".join(failures))

    def test_no_withdrawn_or_recreational_browse_polluters_in_medical_library(self) -> None:
        db = _db()
        excluded = (
            "Alcohol",
            "Cocaine",
            "Chloroform",
            "Methaqualone",
            "Opium",
            "Heroin",
            "MDMA",
            "LSD",
            "THC",
            "Fenethylline",
            "Pemoline",
        )
        placeholders = ",".join("?" for _ in excluded)
        bad = [
            r[0]
            for r in db.execute(
                f"SELECT canonical_name FROM substances WHERE is_approved_medicine = 1 AND canonical_name IN ({placeholders})",
                excluded,
            )
        ]
        self.assertEqual(bad, [], "recreational/withdrawn drugs flagged is_approved_medicine = 1")

    def test_every_approved_medicine_has_non_null_medical_category(self) -> None:
        bad = [
            r[0]
            for r in _db().execute(
                "SELECT canonical_name FROM substances WHERE is_approved_medicine = 1 AND (medical_category IS NULL OR medical_category = '')"
            )
        ]
        self.assertEqual(bad, [], "approved medicines missing medical_category")

    def test_common_medications_by_country_covers_fr_gb_us_jp(self) -> None:
        db = _db()
        for cc, expected_top in (
            ("FR", "Acetaminophen"),
            ("GB", "Atorvastatin"),
            ("US", "Atorvastatin"),
            ("JP", "Magnesium Oxide"),
        ):
            rows = db.execute(
                """SELECT cm.rank, s.canonical_name, cm.volume
                   FROM common_medications_by_country cm
                   JOIN substances s ON s.id = cm.substance_id
                   WHERE cm.country_code = ?
                   ORDER BY cm.rank""",
                (cc,),
            ).fetchall()
            self.assertGreaterEqual(
                len(rows), 80, f"{cc}: too few common medications ({len(rows)})"
            )
            self.assertEqual(rows[0][0], 1, f"{cc}: rank 1 missing")
            self.assertEqual(
                rows[0][1], expected_top, f"{cc}: unexpected #1 medication {rows[0][1]!r}"
            )
            self.assertGreater(rows[0][2], 0, f"{cc}: rank 1 volume must be positive")


# ---------------------------------------------------------------------------
# 8. Two-axis legality + Rx/OTC dispensing merge invariants
# ---------------------------------------------------------------------------


class TestUnifiedRegulatoryMerge(unittest.TestCase):
    def test_merge_matrix_preserves_licensed_controlled_rx(self) -> None:
        # Licensed Rx medicine marked prohibited for unauthorized possession on dose.wiki
        # must resolve as controlled + rx (never prohibited + none).
        self.assertEqual(
            open_pharma_v7.merge_regulatory_axes(
                pharma_status="controlled_rx",
                dw_canonical="prohibited",
                dw_designation="Category 1",
            ),
            ("controlled", "rx"),
        )
        self.assertEqual(
            open_pharma_v7.merge_regulatory_axes(
                pharma_status="rx",
                dw_canonical="prohibited",
                dw_designation="Narcotic",
            ),
            ("controlled", "rx"),
        )

    def test_merge_matrix_upgrades_eea_approved_unspecified_to_rx(self) -> None:
        legal, disp = open_pharma_v7.merge_regulatory_axes(
            pharma_status="approved_unspecified",
            dw_canonical="prescription_only",
            dw_designation="Tabella dei Medicinali Sezione E",
        )
        self.assertEqual((legal, disp), ("controlled", "rx"))
        self.assertEqual(open_pharma_v7.derive_summary_status(legal, disp), "controlled_rx")

    def test_merge_matrix_handles_controlled_otc_and_prohibited_non_medical(self) -> None:
        # Controlled OTC/pharmacy-only exception (e.g. Codeine GB)
        self.assertEqual(
            open_pharma_v7.merge_regulatory_axes(
                pharma_status="rx_otc_dependent",
                dw_canonical="restricted_other",
                dw_designation="Class B",
            ),
            ("controlled", "rx_otc_dependent"),
        )
        # Unscheduled OTC (e.g. Dextromethorphan US)
        self.assertEqual(
            open_pharma_v7.merge_regulatory_axes(
                pharma_status="otc",
                dw_canonical="unscheduled",
            ),
            ("legal", "otc"),
        )
        # Non-medical prohibited drug (e.g. LSD US)
        self.assertEqual(
            open_pharma_v7.merge_regulatory_axes(
                pharma_status=None,
                dw_canonical="prohibited",
                dw_designation="Schedule I",
            ),
            ("prohibited", "none"),
        )

    def test_clean_schedule_label_caps_prose_paragraphs(self) -> None:
        self.assertEqual(open_pharma_v7.clean_schedule_label("Schedule II"), "Schedule II")
        self.assertIsNone(open_pharma_v7.clean_schedule_label("A" * 80))
        self.assertIsNone(
            open_pharma_v7.clean_schedule_label(
                "Controlled under Act 1971. Unauthorized possession carries penalties."
            )
        )

    def test_built_db_answers_legality_and_rx_otc_jointly(self) -> None:
        db = _db()
        self.addCleanup(db.close)

        def lookup(sub: str, cc: str):
            return db.execute(
                """SELECT r.legal_status, r.dispensing_status, r.status, r.schedule
                   FROM substance_regulatory r
                   JOIN substances s ON s.id = r.substance_id
                   WHERE s.canonical_name = ? AND r.country_code = ?""",
                (sub, cc),
            ).fetchone()

        # Controlled Rx drugs keep rx dispensing + controlled legal status
        morphine_tw = lookup("Morphine", "TW")
        self.assertIsNotNone(morphine_tw)
        self.assertEqual((morphine_tw[0], morphine_tw[1]), ("controlled", "rx"))

        ketamine_jp = lookup("Ketamine", "JP")
        self.assertIsNotNone(ketamine_jp)
        self.assertEqual((ketamine_jp[0], ketamine_jp[1]), ("controlled", "rx"))

        # Unscheduled OTC
        dxm_us = lookup("Dextromethorphan", "US")
        self.assertIsNotNone(dxm_us)
        self.assertEqual((dxm_us[0], dxm_us[1]), ("legal", "otc"))

        # Prohibited non-medical substance (dose.wiki)
        lsd_us = lookup("LSD", "US")
        self.assertIsNotNone(lsd_us)
        self.assertEqual((lsd_us[0], lsd_us[1]), ("prohibited", "none"))

        # Curated country distinction preserved (Heroin: prohibited US vs controlled_rx GB)
        heroin_us = lookup("Heroin", "US")
        heroin_gb = lookup("Heroin", "GB")
        self.assertEqual((heroin_us[0], heroin_us[1]), ("prohibited", "none"))
        self.assertEqual((heroin_gb[0], heroin_gb[1]), ("controlled", "rx"))

        # Schedule labels stay concise (<= 64 chars)
        long_scheds = db.execute(
            "SELECT COUNT(*) FROM substance_regulatory WHERE LENGTH(schedule) > 64"
        ).fetchone()[0]
        self.assertEqual(long_scheds, 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
