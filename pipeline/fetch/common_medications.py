#!/usr/bin/env python3
"""Build or refresh US and JP blocks in data/curated/common-medications-by-country.json.

Sources (both open government data, zero proprietary or third-party-scraped inputs):
  - US: AHRQ Medical Expenditure Panel Survey (MEPS) 2023 Prescribed Medicines PUF
        (HC-248A, US Public Domain — 17 U.S.C. § 105).
        https://meps.ahrq.gov/mepsweb/data_files/pufs/h248a/h248adta.zip
  - JP: MHLW 10th NDB Open Data (FY2023: 2023-04 to 2024-03), Outpatient Oral
        Pharmacy Dispensing (内服薬 外来 (院外)), Japan Public Data License 1.0
        (CC BY 4.0 compatible).
        https://www.mhlw.go.jp/content/12400000/001495390.xlsx

Usage (from repo root):
  python3 pipeline/fetch/common_medications.py \\
      [--meps-zip path/to/h248adta.zip] \\
      [--ndb-xlsx path/to/001495390.xlsx] \\
      [--top 150]
"""

from __future__ import annotations

import argparse
import io
import json
import re
import sqlite3
import unicodedata
import urllib.request
import zipfile
from collections import defaultdict
from datetime import UTC, datetime
from pathlib import Path

import openpyxl
import pandas as pd

REPO = Path(__file__).resolve().parents[2]
DEFAULT_DB = REPO / "Piru/Data/piru-substances.sqlite"
DEFAULT_OUT = REPO / "data/curated/common-medications-by-country.json"

MEPS_2023_URL = "https://meps.ahrq.gov/mepsweb/data_files/pufs/h248a/h248adta.zip"
MHLW_NDB10_ORAL_URL = "https://www.mhlw.go.jp/content/12400000/001495390.xlsx"

US_SOURCE_LABEL = "AHRQ MEPS 2023 Prescribed Medicines PUF (HC-248A, US Public Domain)"
JP_SOURCE_LABEL = "MHLW 10th NDB Open Data FY2023 (Outpatient Oral Tablets/Capsules, Japan PDL 1.0)"

# Discrete solid oral unit labels in MHLW NDB Open Data (excludes bulk liquid mL
# enteral nutrition and bulk powder grams that would distort tablet-count ranking).
_JP_DISCRETE_UNITS = frozenset({"錠", "カプセル", "丸"})

_EN_ROUTE_SUFFIXES = (
    " nasal",
    " topical",
    " ophthalmic",
    " otic",
    " oral",
    " inhaled",
    " rectal",
    " vaginal",
    " systemic",
    " transdermal",
    " hfa",
    " er",
    " xr",
    " sr",
    " cr",
    " dr",
    " odt",
)

_EN_SALT_SUFFIXES = (
    " sodium",
    " potassium",
    " hydrochloride",
    " hcl",
    " sulfate",
    " maleate",
    " tartrate",
    " succinate",
    " mesylate",
    " besylate",
    " calcium",
    " magnesium",
    " fumarate",
    " citrate",
    " acetate",
    " propionate",
    " dipropionate",
    " furoate",
    " monohydrate",
    " trihydrate",
)

# Verified MEPS RXDRGNAM -> Piru canonical_name mappings where the INN synonym
# is stored under its vitamin/nutrient canonical name.
_US_OVERRIDES: dict[str, str] = {
    "ergocalciferol": "Vitamin D2",
    "cholecalciferol": "Vitamin D3",
}

_JP_FORM_RE = re.compile(
    r"(?:OD|D|XR|ER|SR|CR|L|R|DS|LA)?"
    r"(?:配合錠|配合散|配合顆粒|配合カプセル|口腔崩壊錠|徐放錠|腸溶錠|軟カプセル|"
    r"ドライシロップ|シロップ|内用液|内服液|経口ゼリー|チュアブル|トローチ|フィルム|"
    r"カプセル|ゼリー|錠|細粒|散|顆粒|液|丸|末).*"
)

_JP_SALT_SUFFIXES = (
    "臭化水素酸塩",
    "塩酸塩水和物",
    "ナトリウム水和物",
    "カルシウム水和物",
    "マグネシウム水和物",
    "トシル酸塩水和物",
    "塩酸塩",
    "ナトリウム",
    "カリウム",
    "カルシウム",
    "マグネシウム",
    "マレイン酸塩",
    "フマル酸塩",
    "酒石酸塩",
    "コハク酸塩",
    "メシル酸塩",
    "ベシル酸塩",
    "トシル酸塩",
    "水和物",
    "酸塩",
    "臭化物",
    "硫酸塩",
    "酢酸塩",
    "クエン酸塩",
    "リン酸塩",
    "エステル",
)

# Verified MHLW NHI 7-char active-ingredient code (YJ7) -> Piru canonical_name
# for top-150 Japan medicines whose Piru row lacks a Japanese brand/generic name
# in localized_names (e.g., originator-only products or katakana variants).
_JP_YJ7_OVERRIDES: dict[str, str] = {
    "1149117": "Tramadol",  # トアラセット / トラムセット (tramadol + acetaminophen)
    "1169101": "Carbidopa-Levodopa",  # ドパコール / メネシット
    "1190026": "Mirogabalin",  # タリージェ
    "2149040": "Candesartan",  # カンデサルタン
    "2149042": "Telmisartan",  # テルミサルタン
    "2183006": "Fenofibrate",  # フェノフィブラート
    "2190041": "Sacubitril",  # エンレスト (sacubitril/valsartan)
    "2251001": "Theophylline",  # テオフィリン
    "2318001": "Dimethicone",  # ジメチコン / ガスコン
    "2354003": "Sennosides",  # センノシド
    "2590017": "Vibegron",  # ベオーバ
    "3136004": "Vitamin B12",  # メコバラミン / メチコバール
    "3150002": "Vitamin E",  # トコフェロール酢酸エステル / ユベラ
    "3339002": "Edoxaban",  # リクシアナ
    "3969010": "Sitagliptin",  # ジャヌビア / グラクティブ
    "3969019": "Dapagliflozin",  # フォシーガ
    "3969104": "Vildagliptin",  # エクメット (vildagliptin/metformin)
    "4490032": "Desloratadine",  # デザレックス
}


class _SubstanceResolver:
    def __init__(self, db_path: Path) -> None:
        conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
        try:
            self.canon_lower: dict[str, str] = {
                cname.lower(): cname
                for (cname,) in conn.execute("SELECT canonical_name FROM substances")
            }
            self.alias_lower: dict[str, str] = {}
            for cname, alias in conn.execute(
                "SELECT s.canonical_name, a.alias FROM aliases a "
                "JOIN substances s ON s.id = a.substance_id"
            ):
                self.alias_lower.setdefault(alias.lower(), cname)

            self.ja_map: dict[str, str] = {}
            for cname, jname in conn.execute(
                "SELECT s.canonical_name, l.name FROM localized_names l "
                "JOIN substances s ON s.id = l.substance_id WHERE l.lang = 'ja'"
            ):
                key = unicodedata.normalize("NFKC", jname).strip().lower()
                if key:
                    self.ja_map[key] = cname
            for cname, alias in conn.execute(
                "SELECT s.canonical_name, a.alias FROM aliases a "
                "JOIN substances s ON s.id = a.substance_id"
            ):
                key = unicodedata.normalize("NFKC", alias).strip().lower()
                if any("\u3040" <= ch <= "\u30ff" or "\u4e00" <= ch <= "\u9fff" for ch in key):
                    self.ja_map.setdefault(key, cname)
        finally:
            conn.close()

    def resolve_en(self, raw: str) -> str | None:
        if not raw or raw.startswith("-"):
            return None
        s = raw.strip().lower()
        if s in _US_OVERRIDES:
            cand = _US_OVERRIDES[s]
            return self.canon_lower.get(cand.lower())
        if s in self.canon_lower:
            return self.canon_lower[s]
        if s in self.alias_lower:
            return self.alias_lower[s]
        for suf in _EN_ROUTE_SUFFIXES:
            if s.endswith(suf):
                t = s[: -len(suf)].strip()
                if t in self.canon_lower:
                    return self.canon_lower[t]
                if t in self.alias_lower:
                    return self.alias_lower[t]
        for suf in _EN_SALT_SUFFIXES:
            if s.endswith(suf):
                t = s[: -len(suf)].strip()
                if t in self.canon_lower:
                    return self.canon_lower[t]
                if t in self.alias_lower:
                    return self.alias_lower[t]
        for sep in ("/", "-"):
            if sep in s:
                parts = [p.strip() for p in s.split(sep) if p.strip()]
                for part in parts:
                    if part == "acetaminophen" and len(parts) > 1:
                        continue
                    resolved = self.resolve_en(part)
                    if resolved:
                        return resolved
        return None

    def resolve_jp(self, yj7: str, names_list: list[tuple[float, str, int | None]]) -> str | None:
        if yj7 in _JP_YJ7_OVERRIDES:
            cand = _JP_YJ7_OVERRIDES[yj7]
            resolved = self.canon_lower.get(cand.lower())
            if resolved:
                return resolved
        ordered = sorted(names_list, key=lambda x: (0 if x[2] == 1 else 1, -x[0]))
        for _, nm, _ in ordered:
            stem = jp_stem(nm).lower()
            if not stem:
                continue
            if stem in self.ja_map:
                return self.ja_map[stem]
            for suf in _JP_SALT_SUFFIXES:
                if stem.endswith(suf):
                    t = stem[: -len(suf)].strip()
                    if t in self.ja_map:
                        return self.ja_map[t]
        return None


def jp_stem(raw: str) -> str:
    s = unicodedata.normalize("NFKC", raw).strip()
    s = re.sub(r"「[^」]*」", "", s)
    s = _JP_FORM_RE.sub("", s)
    s = re.sub(r"[0-9.]+(?:mg|μg|ug|g|mL|ml|%|単位|万単位).*$", "", s, flags=re.IGNORECASE)
    return s.strip()


def _download_bytes(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "Piru-DataPipeline/1.0"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        return resp.read()


def build_us_block(
    resolver: _SubstanceResolver,
    meps_zip_path: Path | None,
    top_n: int,
) -> dict:
    raw = meps_zip_path.read_bytes() if meps_zip_path else _download_bytes(MEPS_2023_URL)
    with zipfile.ZipFile(io.BytesIO(raw)) as zf:
        dta_members = [n for n in zf.namelist() if n.lower().endswith(".dta")]
        if not dta_members:
            raise RuntimeError("No .dta file found inside MEPS zip archive")
        with zf.open(dta_members[0]) as fh:
            df = pd.read_stata(io.BytesIO(fh.read()), columns=["RXDRGNAM", "RXNDC", "PERWT23F"])

    # MEPS masks rare/sensitive drugs into broad therapeutic-class strings (e.g.
    # "CENTRAL NERVOUS SYSTEM AGENTS") whose RXNDC is uniformly "-15". Retain
    # only drug names with at least one real non-negative NDC code.
    df["valid_ndc"] = ~df["RXNDC"].astype(str).str.startswith("-")
    has_valid = df.groupby("RXDRGNAM", observed=True)["valid_ndc"].any()
    valid_names = set(has_valid[has_valid].index)
    df_clean = df[
        df["RXDRGNAM"].isin(valid_names) & ~df["RXDRGNAM"].astype(str).str.startswith("-")
    ]

    agg = df_clean.groupby("RXDRGNAM", observed=True)["PERWT23F"].sum().sort_values(ascending=False)
    top_rows = []
    for name, fills in agg.head(top_n).items():
        drug_str = str(name).strip()
        top_rows.append(
            {
                "rxdrgnam": drug_str,
                "canonical_name": resolver.resolve_en(drug_str),
                "weighted_fills_2023": int(round(float(fills))),
            }
        )
    return {"source": US_SOURCE_LABEL, "top": top_rows}


def build_jp_block(
    resolver: _SubstanceResolver,
    ndb_xlsx_path: Path | None,
    top_n: int,
) -> dict:
    if ndb_xlsx_path:
        wb = openpyxl.load_workbook(ndb_xlsx_path, read_only=True, data_only=True)
    else:
        raw = _download_bytes(MHLW_NDB10_ORAL_URL)
        wb = openpyxl.load_workbook(io.BytesIO(raw), read_only=True, data_only=True)

    yj7_vol: dict[str, float] = defaultdict(float)
    yj7_names: dict[str, list[tuple[float, str, int | None]]] = defaultdict(list)
    yj7_class: dict[str, str] = {}
    cur_class = ""
    try:
        ws = wb.active
        for idx, row in enumerate(ws.iter_rows(values_only=True)):
            if idx < 4:
                continue
            if row[1]:
                cur_class = str(row[1]).strip()
            name, unit, yj, gen, total = row[3], row[4], row[5], row[7], row[8]
            if not yj or not name or not isinstance(total, (int, float)):
                continue
            if str(unit or "").strip() not in _JP_DISCRETE_UNITS:
                continue
            yj7 = str(yj).strip()[:7]
            vol = float(total)
            yj7_vol[yj7] += vol
            gen_int = int(gen) if isinstance(gen, (int, float)) else None
            yj7_names[yj7].append((vol, str(name).strip(), gen_int))
            yj7_class.setdefault(yj7, cur_class)
    finally:
        wb.close()

    ranked = sorted(yj7_vol.items(), key=lambda kv: -kv[1])
    top_rows = []
    for yj7, vol in ranked[:top_n]:
        names_list = yj7_names[yj7]
        # Prefer the highest-volume generic stem (後発品区分 == 1) for INN-style label_ja.
        ordered = sorted(names_list, key=lambda x: (0 if x[2] == 1 else 1, -x[0]))
        label_ja = jp_stem(ordered[0][1]) if ordered else yj7
        top_rows.append(
            {
                "yj7": yj7,
                "label_ja": label_ja,
                "therapeutic_class_ja": yj7_class.get(yj7, ""),
                "canonical_name": resolver.resolve_jp(yj7, names_list),
                "units_fy2023": int(round(vol)),
            }
        )
    return {"source": JP_SOURCE_LABEL, "top": top_rows}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--meps-zip", type=Path, default=None, help="Local MEPS h248adta.zip path")
    parser.add_argument(
        "--ndb-xlsx", type=Path, default=None, help="Local MHLW 001495390.xlsx path"
    )
    parser.add_argument("--db", type=Path, default=DEFAULT_DB, help="Piru SQLite database path")
    parser.add_argument(
        "--out",
        type=Path,
        default=DEFAULT_OUT,
        help="Target common-medications-by-country.json path",
    )
    parser.add_argument("--top", type=int, default=150, help="Top entries per country")
    args = parser.parse_args()

    resolver = _SubstanceResolver(args.db)
    existing = json.loads(args.out.read_text(encoding="utf-8")) if args.out.exists() else {}

    us_block = build_us_block(resolver, args.meps_zip, args.top)
    jp_block = build_jp_block(resolver, args.ndb_xlsx, args.top)

    existing["generated_at_utc"] = datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    existing["US"] = us_block
    existing["JP"] = jp_block

    args.out.write_text(json.dumps(existing, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    us_matched = sum(1 for r in us_block["top"] if r["canonical_name"])
    jp_matched = sum(1 for r in jp_block["top"] if r["canonical_name"])
    print(f"Wrote {args.out}:")
    print(f"  US: {len(us_block['top'])} entries ({us_matched} matched to Piru canonical_name)")
    print(f"  JP: {len(jp_block['top'])} entries ({jp_matched} matched to Piru canonical_name)")


if __name__ == "__main__":
    main()
