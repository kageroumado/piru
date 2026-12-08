"""Single source of truth for InChIKey collision dispositions across the pipeline.

Several same-skeleton (block-1) or same-full-key InChIKey collisions in the
catalog are not accidental: some are distinct drugs whose upstream keys were
corrupted to collide, some are the same drug split across two rows, and some are
legitimate stereoisomer families. This module reads their dispositions from one
curated registry (``data/curated/inchikey-collisions.json``) for the build's
merge logic and the overlay-integrity test alike. The fold families stay in
``isomer-families.json`` and are referenced there by disposition only.

Each cluster is a set of exact ``canonical_name`` values with a disposition:

* ``distinct`` — different drugs whose upstream InChIKeys share a block; the
  dedup merge must NEVER fuse them.
* ``merge`` — the same drug split across rows; fold every member into ``into``.

Kept stdlib-only and import-light so ``pipeline/build/``, ``pipeline/audit/``,
and the test suite can all import it (via a ``sys.path`` insert of ``pipeline/``).
Consumers: the build's do-not-merge guard and forced-merge pass, the
overlay-integrity test, and (Stage 0.1) PSID FAMILY assignment.
"""

from __future__ import annotations

import json
from itertools import combinations
from pathlib import Path

_REGISTRY = Path(__file__).resolve().parent.parent / "data/curated/inchikey-collisions.json"
_ISOMER_FAMILIES = _REGISTRY.parent / "isomer-families.json"
_RELEASE_FAMILIES = _REGISTRY.parent / "release-families.json"
_BRANDS = _REGISTRY.parent / "brands.json"
_PRODUCT_STRENGTHS = _REGISTRY.parent / "product-strengths.json"
_PRODUCT_DURATIONS = _REGISTRY.parent / "product-durations.json"
_PRODUCT_RELEASE = _REGISTRY.parent / "product-release.json"
_PRODUCT_EFFECT_COURSE = _REGISTRY.parent / "product-effect-course.json"
_ESTER_PK = _REGISTRY.parent / "ester_pk"


def load() -> dict:
    """The raw registry (``distinct``/``merge`` lists), metadata keys included."""
    return json.loads(_REGISTRY.read_text())


def fold_families() -> list[dict]:
    """The curated stereoisomer fold families (from isomer-families.json). Each is
    ``{parent, variants:[{name, isomer, ...}]}`` — all members share one FAMILY."""
    return json.loads(_ISOMER_FAMILIES.read_text()).get("families", [])


def release_registry() -> dict:
    """The curated release-form registry (from release-families.json):
    ``{codes:{CODE:{displayName, rank, tokens, phrases}}, brands:[...], exclude:[...]}``.

    Unlike the isomer families this drives **no substance fold** — extended-release
    products live in the catalog as brand *aliases* of their parent, never as rows
    of their own, so Stage B annotates aliases rather than merging substances.
    """
    return json.loads(_RELEASE_FAMILIES.read_text())


def brand_registry() -> list[dict]:
    """The curated flagship brand list (from brands.json): ``[{parent, brand}, ...]``.

    Seeds `aliases.kind='brand'` for the famous base-form brands the search subtitle
    should lead with (Vyvanse, Ritalin, Xanax…) that the release/isomer form maps
    don't already enumerate. Purely a name-provenance hint for display ordering —
    it drives no fold and no facet (D.1.7). Empty list if the file is absent."""
    if not _BRANDS.exists():
        return []
    return json.loads(_BRANDS.read_text()).get("brands", [])


def product_strengths_registry() -> list[dict]:
    """Curated per-product tablet/capsule strengths (from product-strengths.json):
    ``[{parent, product, form, strengths_mg:[...]}, ...]``.

    A display/entry convenience so a logged brand can be logged as a *pill* — the
    strengths select the dose `amount` only; they drive no fold, no facet, no dose
    ladder, no curve (like the alcohol by-volume logger picking grams). Consumed by
    sqlite.py build_product_strengths(). Empty list if the file is absent."""
    if not _PRODUCT_STRENGTHS.exists():
        return []
    return json.loads(_PRODUCT_STRENGTHS.read_text()).get("products", [])


def product_durations_registry() -> list[dict]:
    """Curated per-product duration-of-effect envelopes (from product-durations.json):
    ``[{parent, product, route, duration:{onset,comeup,peak,offset,afterglow,total}}, ...]``,
    phases in minutes.

    So an extended-release brand (Concerta, Adderall XR…) draws a curve of the
    labeled LENGTH rather than its parent's immediate-release curve. Keyed by the
    specific product name, not the release-form umbrella (Concerta ≠ Ritalin LA ≠
    Adderall XR all being 'XR'). Consumed by sqlite.py build_product_durations().
    Empty list if the file is absent."""
    if not _PRODUCT_DURATIONS.exists():
        return []
    return json.loads(_PRODUCT_DURATIONS.read_text()).get("products", [])


def product_release_registry() -> list[dict]:
    """Curated per-product drug-release profiles (from product-release.json):
    ``[{parent, product, inputs:[{fraction, kind, lag_min,
    tmax_min|absorption_half_life_min|duration_min}], sources}, ...]``,
    times in minutes.

    The plasma side of an extended-release product: how its dose enters the blood
    (Concerta's overcoat plus osmotic core, Ritalin LA's two bead populations),
    kept apart from the effect envelopes in product-durations.json. Consumed by
    sqlite.py build_product_release(). Empty list if the file is absent."""
    if not _PRODUCT_RELEASE.exists():
        return []
    return json.loads(_PRODUCT_RELEASE.read_text()).get("products", [])


def product_effect_course_registry() -> list[dict]:
    """Curated per-product measured effect time courses (from
    product-effect-course.json): ``[{parent, product, measure, source,
    points:[{hours, effect}]}, ...]``, effect relative to the course's peak.

    The effect side of an extended-release product, as a laboratory-classroom study
    measured it hour by hour (Concerta's ascending course, Metadate CD's morning
    peak), kept apart from its release inputs and its duration envelope. Consumed by
    sqlite.py build_product_effect_course(). Empty list if the file is absent."""
    if not _PRODUCT_EFFECT_COURSE.exists():
        return []
    return json.loads(_PRODUCT_EFFECT_COURSE.read_text()).get("products", [])


def ester_pk_registry() -> list[dict]:
    """Curated depot PK parameters for injectable hormone esters (from
    ``data/curated/ester_pk/*.json``, one file per analyte):
    ``[{analyte, parent, ester_id, ester_label, d, k1, k2, k3, confidence,
    provenance, routes:[...]}, ...]`` — rates per day, `d` in output-unit per mg
    (pg/mL for estradiol, ng/dL for testosterone).

    Feeds the Injection Levels tool's three-compartment depot curve. Keyed by
    `ester_id`; `parent` ties each ester to its base substance for the coverage
    gate (an ester whose parent is absent is dead data — skipped, not failed).
    Consumed by sqlite.py build_ester_pk(). Empty list if the directory is absent."""
    if not _ESTER_PK.exists():
        return []
    rows: list[dict] = []
    for path in sorted(_ESTER_PK.glob("*.json")):
        doc = json.loads(path.read_text())
        analyte = doc.get("analyte")
        parent = doc.get("parent")
        for ester in doc.get("esters", []):
            rows.append({"analyte": analyte, "parent": parent, **ester})
    return rows


def distinct_clusters() -> list[list[str]]:
    """Member-name lists for every ``distinct`` cluster (raw canonical names)."""
    return [c["members"] for c in load().get("distinct", [])]


def do_not_merge_pairs() -> list[frozenset[str]]:
    """Every pairwise name combination within a ``distinct`` cluster — the pairs
    the dedup merge must refuse to fuse. Names are RAW canonical; the caller
    normalises (this module stays free of build-layer helpers)."""
    pairs: list[frozenset[str]] = []
    for members in distinct_clusters():
        pairs.extend(frozenset(pair) for pair in combinations(members, 2))
    return pairs


def classify(names) -> str | None:
    """Disposition for a set of canonical names that share an InChIKey block 1:
    ``"fold"`` (one stereoisomer family — share a FAMILY), ``"distinct"`` (different
    drugs — separate FAMILYs), ``"merge"`` (same drug, one should fold into the
    other), or ``None`` when the collision is unclassified. The build's PSID
    FAMILY assignment fails loudly on ``None`` so a corrupt/un-triaged collision
    can never silently merge two drugs into one identity."""
    members = set(names)
    for fam in fold_families():
        family_members = {fam["parent"]} | {v["name"] for v in fam["variants"]}
        if members <= family_members:
            return "fold"
    distinct_pairs = {frozenset(pair) for pair in do_not_merge_pairs()}
    if len(members) >= 2 and all(
        frozenset(pair) in distinct_pairs for pair in combinations(members, 2)
    ):
        return "distinct"
    for cluster in load().get("merge", []):
        if members <= set(cluster["members"]):
            return "merge"
    return None


def force_merge_tuples() -> list[tuple[str, str, bool]]:
    """``(loser, winner, fold_aliases)`` for each ``merge`` cluster — winner is
    the cluster's ``into``, every other member is a loser folded (with aliases)
    into it. Feeds the build's ``_FORCE_MERGE`` list."""
    tuples: list[tuple[str, str, bool]] = []
    for cluster in load().get("merge", []):
        winner = cluster["into"]
        for member in cluster["members"]:
            if member != winner:
                tuples.append((member, winner, True))
    return tuples
