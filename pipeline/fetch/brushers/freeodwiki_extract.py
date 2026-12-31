#!/usr/bin/env python3
"""Extract structured substance data from a FreeOD Wiki (SalviaSWC/FreeODwiki) clone.

FreeOD Wiki is a CC BY-SA 4.0 Chinese harm-reduction wiki. Substance pages are
MkDocs Markdown: a chem-info card, dose/duration tables, an interactions table,
and long-form zh prose. This brusher parses the *regular* tables (dose tiers and
duration phases are label-driven, so the same scanner handles both the older
single-grid-card layout and the newer per-route `**[route]** (Bioavailability)`
layout) plus identifiers, categories, the lead description, and the linked
subjective-effects, emitting `data/sources/freeodwiki.json` for `ingest_freeodwiki`.

Raw clone stays out-of-repo (e.g. ~/Developer/piru-data/freeodwiki); only the
derived JSON is committed, mirroring drug-community.json.

Usage:
    python3 freeodwiki_extract.py [freeod-repo] [--out data/sources/freeodwiki.json]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from collections import Counter
from decimal import Decimal
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
_PIPELINE_DIR = str(REPO / "pipeline")
if _PIPELINE_DIR not in sys.path:
    sys.path.insert(0, _PIPELINE_DIR)

import local_paths  # noqa: E402

# --- Chinese label maps -----------------------------------------------------

# Dose intensity tiers: zh label -> add_dose keyword.
DOSE_TIERS = {
    "阈值": "threshold",
    "轻微": "light",
    "中等": "common",
    "强烈": "strong",
    "严重": "heavy",
}

# Duration phases: zh label -> DurationProfile key (minutes).
DURATION_PHASES = {
    "总时长": "total",
    "药效发作": "onset",
    "药效上升": "comeup",
    "药效达峰": "peak",
    "药效褪去": "offset",
    "药效残余": "afterglow",
}

# Route keywords, longest-first so "舌下含服" wins over "舌下" and "静脉注射"
# over "静脉". Mapped onto Piru's RouteOfAdministration raw values.
ROUTE_KEYWORDS = [
    ("颊部给药", "buccal"),
    ("颊", "buccal"),
    ("舌下含服", "sublingual"),
    ("舌下", "sublingual"),
    ("含服", "sublingual"),
    ("口含", "sublingual"),
    ("静脉注射", "intravenous"),
    ("静脉", "intravenous"),
    ("肌肉注射", "intramuscular"),
    ("肌肉给药", "intramuscular"),
    ("皮下注射", "subcutaneous"),
    ("皮下", "subcutaneous"),
    ("透皮", "transdermal"),
    ("直肠给药", "rectal"),
    ("直肠", "rectal"),
    ("肛注", "rectal"),
    ("鼻吸", "insufflation"),
    ("鼻腔", "insufflation"),
    ("鼻", "insufflation"),
    ("口服", "oral"),
    ("抽吸", "inhalation"),
    ("吸入", "inhalation"),
    ("汽化", "inhalation"),
    ("蒸发", "inhalation"),
]

_CAS_RE = re.compile(r"\d{2,7}-\d{2}-\d")
_FORMULA_TOKEN_RE = re.compile(r"^(?:[A-Z][a-z]?\d*)+$")

# Chem-info card labels.
CHEM_FORMULA = "分子式"
# Each label set lists every spelling the wiki's pages use for that row.
CHEM_IUPAC = ("系统名称", "系统命名", "系统名", "系统命名法", "系统命名法名称")
CHEM_NAMES = (
    "常用名称",
    "常见名称",
    "常用名",
    "取代名称",
    "通用名称",
    "俗名",
    "通用名",
    "常用命名",
    "常见命名",
    "通用命名",
    "通俗名称",
    "同义词",
)
# The card's header cell, "可卡因（Cocaine）": the English name in the paren.
CHEM_HEADER = "化学信息"
CAT_PSYCHOACTIVE = (
    "精神活性分类",
    "精神活性类别",
    "精神活性类",
    "精神药效分类",
    "精神药效类别",
    "精神药效类",
    "精神药效",
    "精神药理分类",
    "精神药理类别",
    "精神作用分类",
    "活性分类",
    "物质分类",
)
CAT_CHEMICAL = ("化学分类", "化学类别")
ROUTE_HEADERS = ("给药途径", "途径", "剂量分类")
ROUTE_SECTION_VALUES = frozenset({"", "剂量", "给药剂量", "时长", "药效时长"})

# Duration unit -> minutes multiplier.
_DURATION_UNIT_MULT = {
    "小时": 60.0,
    "时": 60.0,
    "hours": 60.0,
    "hour": 60.0,
    "hrs": 60.0,
    "hr": 60.0,
    "h": 60.0,
    "分钟": 1.0,
    "分": 1.0,
    "minutes": 1.0,
    "minute": 1.0,
    "mins": 1.0,
    "min": 1.0,
    "m": 1.0,
    "天": 1440.0,
    "日": 1440.0,
    "days": 1440.0,
    "day": 1440.0,
    "d": 1440.0,
    "周": 10080.0,
    "weeks": 10080.0,
    "week": 10080.0,
    "w": 10080.0,
    "秒": 1.0 / 60.0,
    "seconds": 1.0 / 60.0,
    "second": 1.0 / 60.0,
    "secs": 1.0 / 60.0,
    "sec": 1.0 / 60.0,
    "s": 1.0 / 60.0,
}

# Match each duration bound together with its own immediately attached unit so
# mixed-unit ranges like "45m ~ 1.5h" or "30min-1h" convert each bound cleanly.
_DUR_TOKEN_RE = re.compile(
    r"(\d+(?:\.\d+)?)\+?\s*"
    r"(小时|时|分钟|分|天|日|周|秒|"
    r"(?:hours|hour|hrs|hr|h|minutes|minute|mins|min|m|days|day|d|"
    r"weeks|week|w|seconds|second|secs|sec|s)\b)?",
    re.IGNORECASE,
)
_PAREN_NOTE_RE = re.compile(r"（[^）]*）|\([^)]*\)")

# Micrograms are written with both the Greek small mu (μ, U+03BC) and the micro
# sign (µ, U+00B5) across FreeOD Wiki pages — sometimes within a single page
# (e.g. 25N-NBOMe mixes both). Fold every mu variant to the micro sign before
# unit detection so "μg" reads as micrograms instead of falling through to a
# bare "g" substring match, which would relabel microgram doses (clonidine,
# fentanyl, sufentanil, NBOMes) as grams. See parse_dose_value.
# Greek small mu (U+03BC), micro sign (U+00B5), math italic small mu (U+1D707).
_MU_VARIANTS = "μµ\U0001d707"
_MU_TABLE = {ord(c): "µ" for c in _MU_VARIANTS}

# Canonical unit per recognized token. The source uses latin (µg/mg/g/ml…) AND
# native Chinese units (微克/毫克/克/毫升…); two-character Chinese units
# (微克/毫克) precede one-character ones (克) so the longer token wins.
_UNIT_CANON = {
    "µg": "µg",
    "ug": "µg",
    "mcg": "µg",
    "微克": "µg",
    "mg": "mg",
    "毫克": "mg",
    "ng": "ng",
    "纳克": "ng",
    "kg": "kg",
    "千克": "kg",
    "µl": "µl",
    "微升": "µl",
    "ml": "ml",
    "毫升": "ml",
    "g": "g",
    "克": "g",
    "l": "l",
    "升": "l",
}

# Compatible unit scales for normalizing mixed-unit dose routes (e.g. MK-801
# mixes µg tiers with a 1.5 mg heavy tier; Tizanidine mixes a 25 µg threshold
# with mg tiers). Decimal factors avoid binary float rounding noise.
_MASS_SCALE = {
    "ng": Decimal("1e-6"),
    "µg": Decimal("1e-3"),
    "mg": Decimal("1"),
    "g": Decimal("1e3"),
    "kg": Decimal("1e6"),
}
_VOL_SCALE = {
    "µl": Decimal("1e-3"),
    "ml": Decimal("1"),
    "l": Decimal("1e3"),
}
_UNIT_TIEBREAK = ("mg", "µg", "g", "ml", "µl", "l", "ng", "kg")

# A unit only counts when it is attached to a number (with optional "+" between
# digit and unit, as in "80+ mg" or "100+ mg"), longest/most-specific match
# first. Latin units forbid a trailing Latin letter (rather than \b) so Chinese
# suffixes like "50mg以上" still match while stray letters inside English words
# do not.
_UNIT_RE = re.compile(
    r"\d\+?\s*(?:(µg|mcg|ug|mg|ng|kg|ml|µl|g|l)(?![A-Za-z])|(微克|毫克|纳克|千克|毫升|微升|克|升))"
)
_WEIGHT_DOSE_RE = re.compile(r"/\s*kg\b|/\s*千克|/\s*公斤|每千克|每公斤|千克体重|体重", re.I)
_BR_RE = re.compile(r"<br\s*/?>", re.I)
_DOSE_WARNING_RE = re.compile(
    r"(?:警告|注意|在?严重剂量|强烈剂量|鼻吸.*可能致死|可能(?:会)?致[命死])"
)
# Standalone dose number: consume the complete digit run without backtracking,
# and reject digits embedded in chemical identifiers like "25B-NBOMe",
# "25I-NBOH", or "2C-B" while allowing unit-attached forms like "50mg以上" or
# "0.1µg".
_DOSE_NUM_RE = re.compile(
    r"(?<![A-Za-z0-9.])(\d+(?:\.\d+)?)(?![\d.])"
    r"(?=(?:$|[^A-Za-z]|(?:mcg|ug|mg|ng|kg|ml|g|l)(?![A-Za-z])))",
    re.IGNORECASE,
)

_CLICKABLE_IMG_RE = re.compile(r"\[!\[[^\]]*\]\([^)]*\)\]\([^)]*\)")
_IMG_RE = re.compile(r"!\[[^\]]*\]\([^)]*\)(?:\{[^}]*\})?")
_LINK_RE = re.compile(r"\[([^\]]*)\]\([^)]*\)(?:\{[^}]*\})?")
_FOOTNOTE_RE = re.compile(r"\\?\[\^?\d+\\?\]")
_HTML_RE = re.compile(r"<[^>]+>")
_LATEX_RE = re.compile(r"\$([^$\n]+)\$")
_ITALIC_UNDERSCORE_RE = re.compile(r"(?<![A-Za-z0-9])_([^_\n]+)_(?![A-Za-z0-9])")
# Single catgirl sentence-ending "喵" right before punctuation (never "喵喵",
# which is 4-MMC's nickname, and never leaving an orphaned leading punctuation
# mark like "！..." after stripping a sentence-initial "喵！").
_MEOW_PUNCT_RE = re.compile(r"(?<=[^\s，。！？；喵])喵(?!喵)(?=[，。！？；])")
_MEOW_LEAD_RE = re.compile(r"^喵[！!，,。]\s*")

_LATEX_GREEK = {
    "alpha": "α",
    "beta": "β",
    "gamma": "γ",
    "delta": "δ",
    "epsilon": "ε",
    "kappa": "κ",
    "lambda": "λ",
    "mu": "μ",
    "pi": "π",
    "sigma": "σ",
    "omega": "ω",
}


def _clean_latex_expr(expr: str) -> str:
    """Convert an inline $...$ LaTeX fragment into readable plain text."""
    t = expr.strip()
    t = re.sub(r"\\frac\{([^{}]+)\}\{([^{}]+)\}", r"\1/\2", t)
    for name, sym in _LATEX_GREEK.items():
        t = re.sub(rf"\\{name}(?![A-Za-z])", sym, t)
    t = t.replace(r"\%", "%").replace(r"\times", "×").replace(r"\pm", "±")
    t = t.replace(r"\ ", " ")
    # Subscripts drop the underscore and braces (C_{12} -> C12, α_{2}δ -> α2δ);
    # superscripts drop braces while keeping "^" for exponents like 10^-4.07.
    t = re.sub(r"_\{([^{}]+)\}", r"\1", t)
    t = re.sub(r"_([A-Za-z0-9])", r"\1", t)
    t = re.sub(r"\^\{([^{}]+)\}", r"^\1", t)
    t = t.replace("{", "").replace("}", "")
    return re.sub(r"\s+", " ", t).strip()


def strip_md(s: str) -> str:
    """Reduce inline Markdown/HTML to plain text for label/value matching."""
    s = _CLICKABLE_IMG_RE.sub("", s)
    s = _IMG_RE.sub("", s)
    s = _LINK_RE.sub(lambda m: m.group(1), s)
    s = _FOOTNOTE_RE.sub("", s)
    s = _LATEX_RE.sub(lambda m: _clean_latex_expr(m.group(1)), s)
    s = _HTML_RE.sub("", s)
    s = s.replace("**", "").replace("*", "").replace("`", "")
    s = _ITALIC_UNDERSCORE_RE.sub(r"\1", s)
    s = s.replace("\\~", "~").replace("\\+", "+").replace("\\-", "-").replace("\\", "")
    s = s.replace("\u00a0", " ").replace("\u2009", " ").replace("\u200b", "")
    return s.strip()


def clean_prose(s: str) -> str:
    """Strip Markdown and unambiguous trailing catgirl '喵' filler in prose."""
    t = _MEOW_PUNCT_RE.sub("", strip_md(s))
    return _MEOW_LEAD_RE.sub("", t).strip()


def clean_cell(s: str) -> str:
    # ⇣ (U+21E3) and ⬇ (U+2B07) are both decorative "route below" arrows the wiki
    # prefixes onto per-route section headers; strip them so the route name matches.
    return strip_md(s).strip(" |：:⇣⬇🔽").strip()


def match_route(text: str) -> str | None:
    """Return a route raw value if `text` begins with / contains a route keyword."""
    t = clean_cell(text)
    if t == "肌肉":
        return "intramuscular"
    for kw, route in ROUTE_KEYWORDS:
        if t.startswith(kw):
            return route
    for kw, route in ROUTE_KEYWORDS:
        if kw in t:
            return route
    return None


def _normalize_range_dashes(s: str) -> str:
    return (
        s.replace("~", "-")
        .replace("～", "-")
        .replace("〜", "-")
        .replace("–", "-")
        .replace("—", "-")
    )


def parse_dose_value(raw: str) -> tuple[str, object, str | None] | None:
    """Parse a dose cell. Returns (kind, value, unit) where kind is 'scalar' or
    'range', value is float or {'min','max'}, and unit is the detected unit or
    None when the cell carries no recognizable number-attached unit (the caller
    then resolves the route's unit across sibling tiers)."""
    # Drop trailing <br> warning notes before markdown stripping removes <br>.
    head = _BR_RE.split(raw, maxsplit=1)[0]
    s = strip_md(head).translate(_MU_TABLE)
    if not s or "?" in s or "？" in s:
        return None
    if _WEIGHT_DOSE_RE.search(s):
        return None
    # Stop at inline warning/fatality clauses so numbers inside notes
    # ("100 mg + 警告：超过125mg有断片风险" or "25B-NBOMe在严重剂量下可能致命")
    # never bleed into the dose bounds.
    warn = _DOSE_WARNING_RE.search(s)
    if warn:
        s = s[: warn.start()].strip()
        if not s:
            return None
    s = _normalize_range_dashes(s)
    s = re.sub(r"(?<=\d),(?=\d)", "", s)  # 1,000 -> 1000
    m = _UNIT_RE.search(s.lower())
    token = (m.group(1) or m.group(2)) if m else None
    unit = _UNIT_CANON.get(token) if token else None
    nums = [float(n) for n in _DOSE_NUM_RE.findall(s)]
    if not nums:
        return None
    if len(nums) >= 2:
        lo, hi = nums[0], nums[1]
        if lo > hi:
            return None  # garbled cell (e.g. prose row with stray numbers)
        return ("range", {"min": lo, "max": hi}, unit)
    return ("scalar", nums[0], unit)


def _scale_dose_value(val: object, factor: Decimal) -> object:
    if isinstance(val, dict):
        return {
            "min": float(Decimal(str(val["min"])) * factor),
            "max": float(Decimal(str(val["max"])) * factor),
        }
    return float(Decimal(str(val)) * factor)


def normalize_route_doses(tiers: dict[str, tuple[object, str | None]]) -> dict | None:
    """Normalize per-tier `(value, unit)` entries for one route into a single
    canonical unit, converting compatible mass/volume tiers and dropping any
    tier with an incompatible dimension."""
    if not tiers:
        return None
    unit_counts = Counter(u for _, u in tiers.values() if u)
    if not unit_counts:
        canon = "mg"
    else:
        common_unit = tiers.get("common", (None, None))[1]

        def _rank(u: str) -> tuple[int, int, int]:
            tie = -_UNIT_TIEBREAK.index(u) if u in _UNIT_TIEBREAK else -99
            return (unit_counts[u], 1 if u == common_unit else 0, tie)

        canon = max(unit_counts, key=_rank)

    out: dict[str, object] = {"unit": canon}
    for tier, (val, unit) in tiers.items():
        if unit is None or unit == canon:
            out[tier] = val
        elif unit in _MASS_SCALE and canon in _MASS_SCALE:
            out[tier] = _scale_dose_value(val, _MASS_SCALE[unit] / _MASS_SCALE[canon])
        elif unit in _VOL_SCALE and canon in _VOL_SCALE:
            out[tier] = _scale_dose_value(val, _VOL_SCALE[unit] / _VOL_SCALE[canon])
        # Incompatible dimensions (e.g. ml mixed into a mg route) are dropped.
    return out if len(out) > 1 else None


def parse_duration_value(raw: str) -> dict | None:
    """Parse a duration cell into {'min','max'} minutes."""
    head = _BR_RE.split(raw, maxsplit=1)[0]
    s = strip_md(head)
    # Remove parenthetical caveats before scanning numbers/units so notes like
    # "30 - 90 分钟（部分口服报告可达 2 - 3 小时…）" do not hijack the unit.
    s = _PAREN_NOTE_RE.sub("", s)
    if "（" in s:
        s = s.split("（", 1)[0]
    if "(" in s:
        s = s.split("(", 1)[0]
    if not s or "?" in s or "？" in s:
        return None
    s = _normalize_range_dashes(s)

    tokens = [
        (float(m.group(1)), (m.group(2) or "").lower() or None) for m in _DUR_TOKEN_RE.finditer(s)
    ]
    if not tokens:
        return None

    # Fallback unit if one appears detached from the digits (rare).
    fallback_unit: str | None = None
    for tok, _mult in _DURATION_UNIT_MULT.items():
        if len(tok) >= 2 and tok in s.lower():
            fallback_unit = tok
            break

    if len(tokens) == 1:
        val, u = tokens[0]
        mult = _DURATION_UNIT_MULT.get(u or fallback_unit or "", 1.0)
        mins = val * mult
        return {"min": mins, "max": mins}

    (v0, u0), (v1, u1) = tokens[0], tokens[1]
    eff_u0 = u0 or u1 or fallback_unit or ""
    eff_u1 = u1 or u0 or fallback_unit or ""
    lo = v0 * _DURATION_UNIT_MULT.get(eff_u0, 1.0)
    hi = v1 * _DURATION_UNIT_MULT.get(eff_u1, 1.0)
    if lo > hi:
        return None
    return {"min": lo, "max": hi}


# A locant comma inside a systematic name — "2,5-dimethoxy…", "3,4-methylenedioxy…",
# "3′,4′-MD-PCPy", "N,N-DMT". The tell is unambiguous: the left piece ends in a
# digit (with optional prime) or N/O locant, and the right piece begins with a
# matching locant followed by a hyphen/comma or end of token.
_LOCANT_LEFT_RE = re.compile(r"(?:\d[′']?|(?:^|[\s\-])[NO])$")
_LOCANT_RIGHT_RE = re.compile(r"^(?:\d+[′']?|[NO])(?:[-,]|$)")


def rejoin_locant_splits(parts: list[str]) -> list[str]:
    """Glue back name fragments a locant comma was split on."""
    out: list[str] = []
    for part in parts:
        if out and _LOCANT_LEFT_RE.search(out[-1]) and _LOCANT_RIGHT_RE.match(part):
            out[-1] = f"{out[-1]},{part}"
        else:
            out.append(part)
    return out


_NAME_SEPARATORS = frozenset("、,，/;；／")
_OPENERS, _CLOSERS = "([（【", ")]）】"


def split_outside_brackets(value: str) -> list[str]:
    """Split on the name separators, except inside brackets: the comma in
    "(1S,2S)-2-(methylamino)-1-phenylpropan-1-ol" is a stereo descriptor's, and
    cutting there turned one systematic name into "(1S" and "2S)-2-(methylamino)…"."""
    parts, buf, depth = [], [], 0
    for ch in value:
        if ch in _OPENERS:
            depth += 1
        elif ch in _CLOSERS:
            depth = max(depth - 1, 0)
        if ch in _NAME_SEPARATORS and depth == 0:
            parts.append("".join(buf))
            buf = []
        else:
            buf.append(ch)
    parts.append("".join(buf))
    return parts


def split_names(value: str) -> list[str]:
    parts = split_outside_brackets(strip_md(value))
    # Strip stray italic underscores left when "_a / b_" splits mid-emphasis.
    cleaned = [p.strip().strip("_").strip() for p in parts if p.strip().strip("_").strip()]
    return rejoin_locant_splits(cleaned)


def table_text(line: str) -> str:
    """The row with the list marker removed: cards open each table with "- | …"."""
    s = line.strip()
    return s[2:].strip() if s.startswith("- |") else s


def pick_cas(value: str) -> str | None:
    """The substance's own CAS number from a cell that may list several, each
    with a note: "113-45-1<br>298-59-9（盐酸盐）". The first number is the
    substance, unless another is marked racemic (消旋) without being a salt (盐),
    as on pages whose first number is one enantiomer."""
    normalized = value.replace("–", "-").replace("—", "-").replace("−", "-")
    entries = [
        (m.group(0), normalized[m.end() : m.end() + 12].split("<br")[0])
        for m in _CAS_RE.finditer(normalized)
    ]
    for number, note in entries:
        if "消旋" in note and "盐" not in note:
            return number
    return entries[0][0] if entries else None


def parse_formula(value: str) -> str | None:
    """Extract and validate a chemical formula, picking the freebase row when a
    cell lists multiple salt forms (e.g. '游离碱：C12H19NO2<br>苯磺酸盐：…')."""
    segments = [strip_md(seg) for seg in _BR_RE.split(value) if strip_md(seg)]
    if not segments:
        return None
    ordered = sorted(segments, key=lambda seg: 0 if "游离碱" in seg else 1)
    for seg in ordered:
        cleaned = re.sub(r"^[^A-Za-z]*[：:]\s*", "", seg).strip()
        candidate = re.split(r"[·•\s(（,，;；]", cleaned, maxsplit=1)[0].strip()
        if len(candidate) >= 2 and _FORMULA_TOKEN_RE.match(candidate):
            return candidate
    return None


def is_table_row(line: str) -> bool:
    s = table_text(line)
    return s.startswith("|") and s.count("|") >= 2


def row_cells(line: str) -> list[str]:
    cells = table_text(line).strip("|").split("|")
    return [c.strip() for c in cells]


def route_columns(cells: list[str]) -> list[str | None] | None:
    """Routes named by a 给药途径 header row, one per value column, or None when
    the row names none. A column repeating an earlier route (two oral products
    side by side) maps to None so it can't overwrite the first."""
    named = [c for c in cells[1:] if clean_cell(c)]
    if not named:
        return None
    routes = [match_route(c) for c in named]
    if not any(routes):
        return None
    out: list[str | None] = []
    for r in routes:
        out.append(None if r is None or r in out else r)
    return out


def parse_page(path: Path) -> dict | None:
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines()

    # Front-matter title.
    title = path.stem
    if lines and lines[0].strip() == "---":
        for ln in lines[1:]:
            if ln.strip() == "---":
                break
            if ln.startswith("title:"):
                title = ln.split(":", 1)[1].strip() or title

    rec: dict = {
        "title": title,
        "page_slug": path.stem,
        "names": [],
        "formula": None,
        "cas": None,
        "iupac": None,
        "categories": [],
        "tags": [],
        "doses": {},  # route -> {tier: scalar|range, unit}
        "durations": {},  # route -> {phase: {min,max}}
        "subjective_effects": [],
        "description": None,
    }

    raw_doses: dict[str, dict[str, tuple[object, str | None]]] = {}
    current_route = "oral"
    # Set by a multi-column 给药途径 header: the route each value column belongs to.
    columns: list[str | None] | None = None
    interaction_table = False

    for raw_line in lines:
        line = raw_line.rstrip()

        # Route markers: "⇣ [route]" headers and "**[route]** (Bioavailability)".
        if "⇣" in line:
            r = match_route(line.split("⇣", 1)[1])
            if r:
                current_route = r
                columns = None
                interaction_table = False
                continue
        stripped = line.strip()
        # A heading ends any open interaction table; a short route-only heading
        # ("#### **口服**", "#### [抽吸](…)") starts that route's section.
        if stripped.startswith("#"):
            interaction_table = False
            heading = clean_cell(stripped.lstrip("#"))
            r = match_route(heading) if 0 < len(heading) <= 8 else None
            if r:
                current_route = r
                columns = None
                continue
        if stripped.startswith("**") and (
            "生物利用度" in stripped
            or "Bioavailability" in stripped
            or len(clean_cell(stripped)) < 24
        ):
            r = match_route(stripped)
            if r:
                current_route = r
                columns = None
                interaction_table = False
                continue

        if not is_table_row(line):
            interaction_table = False
            continue

        cells = row_cells(line)
        if len(cells) < 2:
            continue
        label = clean_cell(cells[0])
        value = cells[1]

        if label in ROUTE_HEADERS:
            routes = route_columns(cells)
            if routes:
                current_route = routes[0] or current_route
                columns = routes if len(routes) > 1 else None
                interaction_table = False
            continue

        # Per-route section header — a table row whose first cell is just a route
        # name and whose value cell is empty or a section title ("| [口服] | |"
        # or "| **[抽吸]** | **剂量** |").
        if clean_cell(value) in ROUTE_SECTION_VALUES and 0 < len(label) <= 6:
            r = match_route(label)
            if r:
                current_route = r
                columns = None
                interaction_table = False
                continue

        # Skip interaction tables cleanly without polluting doses/durations.
        if "相互作用" in label or "药物联用" in label:
            interaction_table = True
            continue
        if interaction_table:
            continue

        # Chem-info / category rows.
        if label == CHEM_FORMULA and not rec["formula"]:
            rec["formula"] = parse_formula(value)
            continue
        if label.lower().startswith("cas") and not rec["cas"]:
            rec["cas"] = pick_cas(value)
            continue
        if label in CHEM_IUPAC and not rec["iupac"]:
            rec["iupac"] = strip_md(value) or None
            continue
        if label in CHEM_NAMES or label == CHEM_HEADER:
            rec["names"].extend(split_names(value))
            continue
        if label in CAT_PSYCHOACTIVE:
            rec["categories"].extend(split_names(value))
            continue
        if label in CAT_CHEMICAL:
            rec["tags"].extend(split_names(value))
            continue

        # Dose tier rows.
        if columns and len(cells) - 1 >= len(columns):
            per_route = [(r, v) for r, v in zip(columns, cells[1:], strict=False) if r]
        else:
            per_route = [(current_route, value)]

        if label in DOSE_TIERS:
            tier = DOSE_TIERS[label]
            for route, cell in per_route:
                parsed = parse_dose_value(cell)
                if parsed:
                    _, val, unit = parsed
                    raw_doses.setdefault(route, {}).setdefault(tier, (val, unit))
            # Side-by-side 4-column table (col 0/1 = dose, col 2/3 = duration,
            # as on ALD-52, 4-MeO-PCP, 海洛因).
            if not columns and len(cells) >= 4:
                c2 = clean_cell(cells[2])
                if c2 in DURATION_PHASES:
                    prof = parse_duration_value(cells[3])
                    if prof:
                        rec["durations"].setdefault(current_route, {}).setdefault(
                            DURATION_PHASES[c2], prof
                        )
            continue

        # Duration phase rows.
        if label in DURATION_PHASES:
            phase = DURATION_PHASES[label]
            for route, cell in per_route:
                prof = parse_duration_value(cell)
                if prof:
                    rec["durations"].setdefault(route, {}).setdefault(phase, prof)
            continue

        # Side-by-side duration continuation row with empty dose columns
        # (e.g. ALD-52 "| | | **药效残余** | 4 - 24 小时 |").
        if not columns and not label and len(cells) >= 4:
            c2 = clean_cell(cells[2])
            if c2 in DURATION_PHASES:
                prof = parse_duration_value(cells[3])
                if prof:
                    rec["durations"].setdefault(current_route, {}).setdefault(
                        DURATION_PHASES[c2], prof
                    )
            continue

    for route, tiers in raw_doses.items():
        normalized = normalize_route_doses(tiers)
        if normalized:
            rec["doses"][route] = normalized

    # Subjective effects: links into the 药效/ index.
    seen = set()
    for lm in re.finditer(r"\[([^\]]+)\]\(([^)]*药效/[^)]*)\)", text):
        name = strip_md(lm.group(1)).strip()
        if name and name not in seen and name != "index" and "主观效应" not in name:
            seen.add(name)
            rec["subjective_effects"].append(name)

    # Lead description: first prose paragraph block after the card/tables,
    # before the first major content "## " section heading.
    rec["description"] = extract_description(lines)
    # Pharmacology section -> locale-aware Mechanism of Action text.
    rec["mechanism"] = extract_section(lines, ("药理学", "药理作用"))

    # Mine the English name from the bold lead paragraph. FreeOD pages title
    # in Chinese but introduce the compound as either "**中文**（English，…)"
    # (English right after the paren) or "***Latin name***（…中文…)" (a Latin
    # bold lead). These English names are prepended so the ingester can match
    # the page onto an existing English substance instead of duplicating it.
    rec["names"] = extract_english_names(title, lines) + rec["names"]
    # Pull English out of "中文（English）" name cells (e.g. "哌甲酯（Methylphenidate）").
    mined: list[str] = []
    for n in rec["names"]:
        if "（" in n or "(" in n:
            pm = _PAREN_EN_RE.search(n)
            if pm:
                mined.append(pm.group(1).strip())
    rec["names"] = mined + rec["names"]

    # Dedup name list against the title.
    rec["names"] = list(dict.fromkeys(n for n in rec["names"] if n and n != title))
    rec["categories"] = list(dict.fromkeys(c for c in rec["categories"] if c != "class"))
    rec["tags"] = list(dict.fromkeys(rec["tags"]))

    # Keep only records that carry usable substance data.
    if not (rec["doses"] or rec["durations"] or rec["description"]):
        return None
    return rec


_BOILERPLATE_PARA_RE = re.compile(
    r"由于(?:个体|个人|每个人)[间在的]*体重"
    r"|总是从较低剂量开始"
    r"|免责声明"
    r"|(?:本站|本网站|这里|PW|FreeODwiki|以上)\s*的?(?:给药)?剂量.*?(?:教育|仅供|推荐|核实|参考)"
    r"|(?:强烈|非常)(?:建议不要|不建议).*(?:联用|混合使用|混在一起|服用高剂量|高剂量|大剂量|鼻吸)"
    r"|联用时.*可能(?:会)?(?:导致|发生)致命"
    r"|致命的药物过量.*可能"
    r"|(?:本|此|这个)页面尚未(?:经过|获得|得到)|还没有完全得到本站管理员"
    r"|可能包含一些不正确的信息.*风格和语法"
    r"|由于本物质缺少信息，请谨慎看待"
    r"|(?:关于|如需了解)如何正确格式化.*(?:物质|药物)条目"
    r"|^(?:请勿|不要)(?:将其?)?与.*混淆"
    r"|^请勿将.*混淆"
    r"|^下表列出的是.*处方药"
    r"|^(?:时长|剂量)收集自"
    r"|^(?:目录|剂量|时长|药物联用|相互作用|briefing|还行|⇣\s*\S*)$"
)

# Pre-overview "## " headings that precede the article's lead prose on a few
# pages (e.g. 美洛加巴林's clinical dosing table, 4-MeO-PCP's summary card).
_PRE_OVERVIEW_H2 = ("总结", "概览", "概要", "给药途径", "临床剂量")


def _is_boilerplate_para(plain: str) -> bool:
    return bool(_BOILERPLATE_PARA_RE.search(plain))


def extract_description(lines: list[str]) -> str | None:
    paras: list[str] = []
    buf: list[str] = []
    started = False
    in_caption = False
    in_code = False
    admon_indent: int | None = None

    for raw in lines:
        line = raw.strip()
        indent = len(raw) - len(raw.lstrip(" \t"))

        if line.startswith("```"):
            in_code = not in_code
            continue
        if in_code:
            continue

        if line.startswith("///"):
            in_caption = not in_caption
            continue
        if in_caption:
            continue

        # Skip MkDocs admonition blocks ("!!! ..." / "- !!! ...") and their
        # indented body lines.
        if line.startswith("!!!") or line.startswith("- !!!"):
            admon_indent = indent
            continue
        if admon_indent is not None:
            if not line or indent > admon_indent:
                continue
            admon_indent = None

        if line.startswith("## "):
            heading = strip_md(line[3:]).strip()
            if not paras and not buf and any(h in heading for h in _PRE_OVERVIEW_H2):
                continue
            break  # first major content section ends the overview

        if is_table_row(raw) or line.startswith("|"):
            continue
        if (
            line.startswith("#")
            or line.startswith("<")
            or line.startswith("[◀")
            or line.startswith("◀")
            or line.startswith("---")
            or line.startswith("===")
            or line.startswith("<!--")
        ):
            continue
        if (
            line.startswith("- ")
            or line.startswith("* ")
            or line.startswith("+ ")
            or line.startswith(">")
        ):
            continue
        if not line:
            if buf:
                para = " ".join(buf)
                if not _is_boilerplate_para(para):
                    paras.append(para)
                buf = []
            continue

        plain = clean_prose(line)
        if plain == "目录":
            break
        if not plain or _is_boilerplate_para(plain):
            continue

        # The overview starts at the bold compound-name lead paragraph.
        if not started:
            if (
                ("**" in raw and ("（" in plain or "(" in plain))
                or (len(plain) > 40 and "**" in raw)
                or len(plain) > 60
            ):
                started = True
            else:
                continue
        buf.append(plain)
        if len(paras) >= 4:
            break
    if buf:
        para = " ".join(buf)
        if not _is_boilerplate_para(para):
            paras.append(para)
    text = "\n\n".join(p for p in paras if p).strip()
    return text or None


_EN_TOKEN = r"[A-Za-z][A-Za-z0-9 .'\-]{1,46}?"
# A Latin bold lead: "***Mitragyna speciosa***（…)" / "**Modafinil**（…)".
_LEAD_LATIN_RE = re.compile(rf"^\*{{2,3}}({_EN_TOKEN})\*{{2,3}}\s*[（(]")
# English inside a "中文（English）" name cell or lead. A bracket right after a
# letter, digit or hyphen opens a substituent of a systematic name — the
# "(methylamino)" of "2-(methylamino)-1-phenylpropan-1-ol" — never a gloss.
_PAREN_EN_RE = re.compile(rf"(?<![-0-9A-Za-z])[（(]\s*\*{{0,3}}({_EN_TOKEN})\*{{0,3}}\s*[，,、)）]")
_GENERIC = {"the", "a", "an", "or", "and"}


def extract_english_names(title: str, lines: list[str]) -> list[str]:
    """Pull English/Latin names out of the bold lead paragraph.

    Anchored on the page title (``**可卡因**（Cocaine，…)``) so a stray callout
    or systematic-name line can't hijack the match; falls back to a Latin bold
    lead (``***Mitragyna speciosa***（…)``) for pages titled in Latin."""
    out: list[str] = []
    text = "\n".join(lines)
    # Title-anchored: the English directly follows the bolded title in a paren.
    if title:
        m = re.search(
            rf"\*\*{re.escape(title)}\*\*\s*[（(]\s*\*{{0,3}}({_EN_TOKEN})\*{{0,3}}\s*[，,、)）]",
            text,
        )
        if m:
            out.append(m.group(1).strip())
    # Latin bold lead (title isn't the lead, e.g. botanicals).
    for raw in lines:
        s = raw.strip()
        if s.startswith("**") and ("（" in s or "(" in s):
            m = _LEAD_LATIN_RE.match(s)
            if m:
                out.append(m.group(1).strip())
            break
    return [n for n in out if n and n.lower() not in _GENERIC]


def extract_section(lines: list[str], headers: tuple[str, ...]) -> str | None:
    """Collect prose under a `## <header>` heading until the next `## ` heading.

    Tables, images, captions, code fences, callouts, and figure rows are skipped;
    the remaining prose is returned as paragraph-joined plain text (or None if
    the section is absent/empty)."""
    paras: list[str] = []
    buf: list[str] = []
    capturing = False
    in_caption = False
    in_code = False
    for raw in lines:
        line = raw.strip()
        if line.startswith("## "):
            heading = strip_md(line[3:]).strip()
            if capturing:
                break  # next major section ends the capture
            capturing = any(h in heading for h in headers)
            in_caption = False
            in_code = False
            continue
        if not capturing:
            continue
        if line.startswith("```"):
            in_code = not in_code
            continue
        if in_code:
            continue
        if line.startswith("///"):
            in_caption = not in_caption
            continue
        if in_caption:
            continue
        if line.startswith("#"):
            continue  # keep subsection prose, drop the subheading itself
        if (
            is_table_row(raw)
            or line.startswith("|")
            or line.startswith("!")
            or line.startswith("[![")
            or line.startswith("<")
            or line.startswith("---")
        ):
            continue
        if not line:
            if buf:
                paras.append(" ".join(buf))
                buf = []
            continue
        plain = clean_prose(line.lstrip("-*> ").strip())
        if plain:
            buf.append(plain)
        if len(paras) >= 5:
            break
    if buf:
        paras.append(" ".join(buf))
    text = "\n\n".join(p for p in paras if p).strip()
    return text or None


DEFAULT_OUT = REPO / "data/sources/freeodwiki.json"
ENGLISH = REPO / "data/sources/freeodwiki-en.json"


def zh_sha(value) -> str:
    """The hash a translation in `freeodwiki-en.json` records for its Chinese."""
    blob = json.dumps(value, ensure_ascii=False, sort_keys=True).encode("utf-8")
    return hashlib.sha256(blob).hexdigest()[:16]


def merge_english(records: list[dict], store: Path) -> list[str]:
    """Attach English text from `store` to each record, in place.

    PsychonautWiki's own lead prose applies as is. A machine translation applies
    only while the Chinese it was made from is unchanged, so an edited FreeOD
    page never ships a translation of its old text. Returns the fields that need
    a new translation, as "page_slug: field".
    """
    if not store.exists():
        return []
    entries = json.loads(store.read_text(encoding="utf-8")).get("records") or {}
    stale: list[str] = []
    for rec in records:
        entry = entries.get(rec["page_slug"]) or {}
        description = entry.get("description")
        if description:
            translated = description["source"] == "freeodwiki"
            if not translated or description.get("zh_sha") == zh_sha(rec.get("description")):
                rec["description_en"] = description["text"]
                rec["description_en_source"] = description["source"]
                rec["description_en_mt"] = translated
            else:
                stale.append(f"{rec['page_slug']}: description")
        elif rec.get("description"):
            stale.append(f"{rec['page_slug']}: description (none yet)")
        mechanism = entry.get("mechanism")
        if mechanism:
            if mechanism.get("zh_sha") == zh_sha(rec.get("mechanism")):
                rec["mechanism_en"] = mechanism["text"]
                rec["mechanism_en_mt"] = True
            else:
                stale.append(f"{rec['page_slug']}: mechanism")
        effects = entry.get("effects")
        if effects:
            if effects.get("zh_sha") == zh_sha(rec.get("subjective_effects")):
                rec["subjective_effects_en"] = effects["names"]
            else:
                stale.append(f"{rec['page_slug']}: effects")
    return stale


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument(
        "repo",
        type=Path,
        nargs="?",
        default=None,
        help="Path to a FreeODwiki clone (default: <piru-data>/freeodwiki)",
    )
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    ap.add_argument("--english", type=Path, default=ENGLISH, help="English text store to merge")
    args = ap.parse_args()

    repo_dir = args.repo if args.repo is not None else local_paths.piru_data_dir() / "freeodwiki"
    drug_dir = repo_dir / "药物"
    if not drug_dir.is_dir():
        print(f"error: {drug_dir} not found", file=sys.stderr)
        return 1

    records = []
    stats = {
        "files": 0,
        "parsed": 0,
        "with_dose": 0,
        "with_duration": 0,
        "with_desc": 0,
        "with_mechanism": 0,
        "with_effects": 0,
        "with_cas": 0,
        "with_formula": 0,
    }
    for md in sorted(drug_dir.glob("*.md")):
        if md.stem in ("index", "README"):
            continue
        stats["files"] += 1
        rec = parse_page(md)
        if not rec:
            continue
        # A page titled as another page that exists is a copy of that article
        # (麻黄碱.md, ephedrine, once carried 甲卡西酮's text). Ingesting it would
        # file one compound's data under another, so it is skipped and named.
        if rec["title"] != md.stem and (drug_dir / f"{rec['title']}.md").exists():
            print(
                f"  skipped {md.name}: its content is the {rec['title']} article", file=sys.stderr
            )
            stats["skipped_copies"] = stats.get("skipped_copies", 0) + 1
            continue
        stats["parsed"] += 1
        stats["with_dose"] += bool(rec["doses"])
        stats["with_duration"] += bool(rec["durations"])
        stats["with_desc"] += bool(rec["description"])
        stats["with_mechanism"] += bool(rec.get("mechanism"))
        stats["with_effects"] += bool(rec["subjective_effects"])
        stats["with_cas"] += bool(rec["cas"])
        stats["with_formula"] += bool(rec["formula"])
        records.append(rec)

    stale = merge_english(records, args.english)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(records, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"wrote {len(records)} records to {args.out}")
    for k, v in stats.items():
        print(f"  {k}: {v}")
    if stale:
        print(f"  needs English ({len(stale)}): add to {args.english}")
        for line in stale:
            print(f"    {line}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
