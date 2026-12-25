"""Canonical route alias mapping and normalisation shared by build and validation."""

from __future__ import annotations

# Map everything in this family to `inhalation`.
_ROUTE_ALIASES: dict[str, str] = {
    "insufflated": "insufflation",
    "insufflated*": "insufflation",
    "snorted": "insufflation",
    "snorting": "insufflation",
    "nasal": "insufflation",
    "intranasal": "insufflation",
    "intra-nasal": "insufflation",
    "inhaled": "inhalation",
    "smoked": "inhalation",
    "smoke": "inhalation",
    "smoking": "inhalation",
    "vaped": "inhalation",
    "vaping": "inhalation",
    "vape": "inhalation",
    "vaped / smoked": "inhalation",
    "vaporized": "inhalation",
    "vaporised": "inhalation",
    "vapourized": "inhalation",
    "vapourised": "inhalation",
    "vaporization": "inhalation",
    "nebulised": "inhalation",
    "nebulized": "inhalation",
    "plugged": "rectal",
    "iv": "intravenous",
    "i.v.": "intravenous",
    "im": "intramuscular",
    "i.m.": "intramuscular",
    "sc": "subcutaneous",
    "subq": "subcutaneous",
    "sublingually": "sublingual",
    "buccally": "buccal",
    "cutaneous": "topical",
    "topically": "topical",
    "rectally": "rectal",
    "po": "oral",
    "by mouth": "oral",
    "in": "",
    # Eye drops: no dedicated route in the 10-value enum — surface as "other"
    # rather than leaking a non-enum "ophthalmic" string the app decodes to .other anyway.
    "ophthalmic": "other",
    "ocular": "other",
}


def normalise_route(route: str) -> str:
    r = (route or "").strip().lower()
    return _ROUTE_ALIASES.get(r, r)
