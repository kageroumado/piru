#!/usr/bin/env python3
"""List the database's untranslated English in the Japanese tables, ready to be written in.

    python localization/ja_fill.py

Adds each text the app shows in English to `ja_overview_translations.py` (overviews),
`ja_moa_translations.py` (mechanisms) or `ja_name_translations.py` (substance names) with an
empty translation. Entries already there are
never touched, so it is safe to run again after the database changes. Then write the
Japanese and run `python translate_catalog.py`.

Needs Piru/Data/piru-substances.sqlite (pipeline/fetch-db.sh). Standard library only.
"""

import ast
import json
import re
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DB = ROOT / "Piru/Data/piru-substances.sqlite"
OVERVIEWS = ROOT / "localization/ja_overview_translations.py"
MECHANISMS = ROOT / "localization/ja_moa_translations.py"
NAMES = ROOT / "localization/ja_name_translations.py"

# The overview the app picks with every source at its default: SubstanceReadModel.fieldRankSQL.
OVERVIEW_SQL = """
SELECT name, ja, text, slug FROM (
    SELECT s.canonical_name AS name, n.name AS ja, d.text, src.slug, s.popularity,
           ROW_NUMBER() OVER (
               PARTITION BY d.substance_id
               ORDER BY COALESCE(f.priority, src.default_priority - 1), src.default_priority
           ) AS place
      FROM descriptions d
      JOIN substances s ON s.id = d.substance_id
      JOIN sources src ON src.id = d.source_id
      LEFT JOIN source_field_priority f ON f.source_id = d.source_id AND f.field = 'descriptions'
      LEFT JOIN localized_names n ON n.substance_id = s.id AND n.lang = 'ja'
     WHERE d.language IN ('en', 'und') AND src.default_enabled = 1
) WHERE place = 1 ORDER BY popularity DESC, name
"""

MECHANISM_SQL = """
SELECT s.canonical_name, n.name, m.summary, m.description
  FROM mechanisms_summary m
  JOIN substances s ON s.id = m.substance_id
  JOIN sources src ON src.id = m.source_id
  LEFT JOIN localized_names n ON n.substance_id = s.id AND n.lang = 'ja'
 WHERE m.language IN ('en', 'und')
 ORDER BY s.popularity DESC, s.canonical_name, src.default_priority
"""

# Names with no Japanese title. A curated display name outranks a localized one in the app
# (Substance.displayTitle), so a substance that has one is left out.
NAME_SQL = """
SELECT s.canonical_name,
       EXISTS (SELECT 1 FROM localized_names n WHERE n.substance_id = s.id)
           OR COALESCE(s.is_approved_medicine, 0)
  FROM substances s
 WHERE NOT EXISTS (SELECT 1 FROM localized_names n WHERE n.substance_id = s.id AND n.lang = 'ja')
   AND (s.display_name IS NULL OR s.display_name = s.canonical_name)
 ORDER BY s.popularity DESC, s.canonical_name
"""


# Titles the database already has, listed as comments so every substance can be found in the table.
TITLED_SQL = """
SELECT s.canonical_name, n.name
  FROM substances s
  JOIN localized_names n ON n.substance_id = s.id AND n.lang = 'ja'
 ORDER BY s.canonical_name COLLATE NOCASE
"""


def is_word(name: str) -> bool:
    """Whether a name reads as a word (Muscimol) and not as a code (5F-PB-22), which stays as is."""
    return not re.search(r"\d", name) and re.search(r"[a-z]{5}", name) is not None


def table_node(source: str) -> ast.Dict:
    for node in ast.parse(source).body:
        if isinstance(node, (ast.Assign, ast.AnnAssign)) and isinstance(node.value, ast.Dict):
            return node.value
    raise ValueError("no translation table found")


def label(name: str, japanese: str | None) -> str:
    return f"{name} / {japanese}" if japanese else name


def fill(path: Path, wanted: dict[str, list[str]]) -> tuple[int, int, int]:
    """Append the texts `path` lacks before its closing brace. Returns added, empty, unused."""
    source = path.read_bytes().decode("utf-8")
    node = table_node(source)
    table = ast.literal_eval(node)
    added = ""
    for text, users in wanted.items():
        if text in table:
            continue
        more = f" ほか{len(users) - 4}件" if len(users) > 4 else ""
        key = json.dumps(text, ensure_ascii=False)
        added += f'    # {"、".join(users[:4])}{more}\n    {key}:\n    "",\n'
    if added:
        lines = source.split("\n")
        # The closing brace stands alone on the table's last line.
        if lines[node.end_lineno - 1] != "}":
            raise ValueError(f"{path.name}: expected the table to close with a lone brace")
        lines.insert(node.end_lineno - 1, added.rstrip("\n"))
        path.write_bytes("\n".join(lines).encode("utf-8"))
    after = ast.literal_eval(table_node(path.read_bytes().decode("utf-8")))
    empty = sum(1 for text in after.values() if not text)
    return len(after) - len(table), empty, sum(1 for text in after if text not in wanted)


def fill_names(names: list[str], titled: list[tuple[str, str]]) -> tuple[int, int]:
    """Append the names the table lacks, one per line. Returns added and empty."""
    lines = NAMES.read_bytes().decode("utf-8").split("\n")
    node = table_node("\n".join(lines))
    table = ast.literal_eval(node)
    added = [name for name in names if name not in table]
    if lines[node.end_lineno - 1] != "}":
        raise ValueError(f"{NAMES.name}: expected the table to close with a lone brace")
    at = node.end_lineno - 1
    rows = [f'    {json.dumps(name, ensure_ascii=False)}: "",' for name in added]
    listed = set(lines)
    known = []
    for name, japanese in titled:
        key, text = (json.dumps(part, ensure_ascii=False) for part in (name, japanese))
        if name not in table and f"    # {key}: {text}," not in listed:
            known.append(f"    # {key}: {text},")
    if known:
        rows += [
            "",
            "    # データベースにある日本語名。直すときは行頭の「# 」を消して書き換える。",
            *known,
        ]
    lines[at:at] = rows
    if rows:
        NAMES.write_bytes("\n".join(lines).encode("utf-8"))
    return len(added), len(added) + sum(1 for text in table.values() if not text)


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    if not DB.exists():
        sys.exit(
            "Piru/Data/piru-substances.sqlite がありません。pipeline/fetch-db.sh を実行してください。"
        )
    db = sqlite3.connect(f"{DB.as_uri()}?mode=ro", uri=True)

    overviews: dict[str, list[str]] = {}
    for name, japanese, text, slug in db.execute(OVERVIEW_SQL):
        if text.strip():
            overviews.setdefault(text, []).append(f"{label(name, japanese)}（{slug}）")

    mechanisms: dict[str, list[str]] = {}
    for name, japanese, *texts in db.execute(MECHANISM_SQL):
        for text in texts:
            users = mechanisms.setdefault(text, []) if text and text.strip() else []
            if label(name, japanese) not in users:
                users.append(label(name, japanese))
    for category, *texts in db.execute(
        "SELECT category, summary, description FROM category_mechanisms WHERE language = 'en'"
    ):
        for text in texts:
            if text and text.strip():
                mechanisms.setdefault(text, []).append(f"分類 {category}")

    for title, path, wanted in (
        ("概要", OVERVIEWS, overviews),
        ("作用機序", MECHANISMS, mechanisms),
    ):
        added, empty, unused = fill(path, wanted)
        print(
            f"{title}: 追加{added}件、未翻訳{empty}件、今のDBで使われない英文{unused}件（{path.name}）"
        )

    added, empty = fill_names(
        [name for name, established in db.execute(NAME_SQL) if established or is_word(name)],
        db.execute(TITLED_SQL).fetchall(),
    )
    print(f"物質名: 追加{added}件、未翻訳{empty}件（{NAMES.name}）")
    canonical = {name.lower() for (name,) in db.execute("SELECT canonical_name FROM substances")}
    for name in ast.literal_eval(table_node(NAMES.read_bytes().decode("utf-8"))):
        if name.lower() not in canonical:
            print(f"  DBにない物質名です（表示されません）: {name}")


if __name__ == "__main__":
    main()
