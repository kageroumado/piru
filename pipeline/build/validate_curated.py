#!/usr/bin/env python3
"""Validate the curated per-substance files in data/curated/substances/.

Stdlib-only (no jsonschema dependency, matching the build pipeline). Catches the
silent-failure modes that otherwise only surface as missing/merged data after a
full rebuild: bad enums, malformed dose ranges, protocol dosing without a
frequency, duplicate compounds across files, and slug/filename drift.

Run standalone (CI / pre-commit):
    python3 pipeline/build/validate_curated.py
Exits non-zero if any ERROR is found. Importable: validate_dir(path) -> (errors, warnings).
"""

from __future__ import annotations

import json
import os
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

_BUILD_DIR = str(Path(__file__).resolve().parent)
if _BUILD_DIR not in sys.path:
    sys.path.insert(0, _BUILD_DIR)

from routes import normalise_route  # noqa: E402

REPO = Path(__file__).resolve().parents[2]
CURATED_DIR = REPO / "data/curated/substances"

CATEGORIES = {
    "Stimulant",
    "Psychedelic",
    "Dissociative",
    "Dysdelic",
    "Deliriant",
    "Opioid",
    "Benzodiazepine",
    "GABAergic",
    "Empathogen",
    "Cannabinoid",
    "Nootropic",
    "AMPAkine",
    "Eugeroic",
    "Depressant",
    "OrexinAntagonist",
    "Antidepressant",
    "Antipsychotic",
    "Analgesic",
    "Antihistamine",
    "Cardiovascular",
    "Antimicrobial",
    "Gastrointestinal",
    "Respiratory",
    "Endocrine",
    "Immunological",
    "Supplement",
    "Peptide",
    "Anticonvulsant",
    "Other",
}
ROUTES = {
    "oral",
    "sublingual",
    "buccal",
    "insufflation",
    "inhalation",
    "intravenous",
    "intramuscular",
    "subcutaneous",
    "transdermal",
    "topical",
    "rectal",
    "other",
}
# Ceiling for an acute dose-effect duration phase (minutes). 48h. Anything
# longer is a chronic/therapeutic timescale miscoded into the acute curve —
# it belongs in `durationOfAction` (the long-acting release window) instead.
ACUTE_DURATION_MAX_MINUTES = 48 * 60
DOA_UNITS = {"hours", "days", "weeks", "months"}

SUPPLIED_FORMS = {"lyophilized_vial", "solution", "topical", "implant", "oral_capsule"}
TEMPERATURES = {"room_temp", "refrigerate", "freeze"}
BINDING_ACTIONS = {
    "agonist",
    "partialAgonist",
    "antagonist",
    "inverseAgonist",
    "positiveAllostericModulator",
    "negativeAllostericModulator",
    "reuptakeInhibitor",
    "releasingAgent",
    "enzymeInhibitor",
    "channelBlocker",
    "modulator",
}
#: Valid ``misconceptions[].citations[].role`` values (mirror the iOS
#: ``MythCitation.Role`` enum and sqlite.py's ``_MYTH_ROLES``).
MYTH_ROLES = {"refutes", "retractedSource", "dataset"}
#: Soft cap on curated ``popularAliases`` — the detail header shows ~4.
POPULAR_ALIASES_MAX = 4

_GREEK = {
    "α": "alpha",
    "β": "beta",
    "γ": "gamma",
    "δ": "delta",
    "ε": "epsilon",
    "ζ": "zeta",
    "η": "eta",
    "θ": "theta",
    "κ": "kappa",
    "λ": "lambda",
    "μ": "mu",
    "ν": "nu",
    "ξ": "xi",
    "π": "pi",
    "ρ": "rho",
    "σ": "sigma",
    "τ": "tau",
    "φ": "phi",
    "χ": "chi",
    "ψ": "psi",
    "ω": "omega",
}
_GREEK_TRANS = str.maketrans(_GREEK)
_NON_ALNUM_RE = re.compile(r"[^a-z0-9]+")
_NORM_TRANS = str.maketrans("", "", " -,")
_PROVENANCE_FIELDS = (
    ("doses", "doseSource"),
    ("doses", "doseReason"),
    ("duration", "durationSource"),
    ("duration", "durationReason"),
)
_EMPTY: tuple[str, ...] = ()

Issues = tuple[list[str], list[str]]


def _is_non_empty_str(value: object) -> bool:
    return isinstance(value, str) and bool(value.strip())


def _normalise_route(route: str) -> str:
    return normalise_route(route or "")


def slugify(name: str) -> str:
    """Canonical filename slug for a curated substance. Must stay in lockstep
    with the file layout — `validate_dir` asserts filename stem == slugify(name)."""
    s = (name or "").lower()
    if not s.isascii():
        s = s.translate(_GREEK_TRANS)
    if "+" in s:
        s = s.replace("+", " plus ")
    s = _NON_ALNUM_RE.sub("-", s).strip("-")
    return s or "unnamed"


def _norm(s: str) -> str:
    return (s or "").lower().translate(_NORM_TRANS)


def _check_extra_categories(ec: object, primary: object, tag: str) -> list[str]:
    if not isinstance(ec, list):
        return [f"{tag}: extraCategories must be a list"]
    errors: list[str] = []
    for c in ec:
        if c not in CATEGORIES:
            errors.append(f"{tag}: bad extraCategories entry {c!r}")
        if c == primary:
            errors.append(f"{tag}: extraCategories duplicates primary category {c!r}")
    return errors


def _check_identity_fields(e: dict, tag: str) -> list[str]:
    errors: list[str] = []
    if "name" not in e:
        errors.append(f"{tag}: missing required field 'name'")
    if not e.get("name", ""):
        errors.append(f"{tag}: empty name")
    if "category" in e and e["category"] not in CATEGORIES:
        errors.append(f"{tag}: bad category {e.get('category')!r}")
    if "extraCategories" in e:
        errors.extend(_check_extra_categories(e["extraCategories"], e.get("category"), tag))
    if "aliases" in e and not isinstance(e["aliases"], list):
        errors.append(f"{tag}: aliases must be a list")
    if e.get("defaultRoute") and _normalise_route(e["defaultRoute"]) not in ROUTES:
        errors.append(f"{tag}: bad defaultRoute {e.get('defaultRoute')!r}")
    if "popularity" in e:
        p = e["popularity"]
        if not isinstance(p, int | float) or not (0.0 <= float(p) <= 1.0):
            errors.append(f"{tag}: popularity must be a number in [0, 1], got {p!r}")
    if "displayName" in e and not _is_non_empty_str(e["displayName"]):
        errors.append(f"{tag}: displayName must be a non-empty string")
    return errors


def _check_route_doses(doses: dict, tag: str) -> list[str]:
    errors: list[str] = []
    for tier in ("light", "common", "strong"):
        rg = doses.get(tier)
        if rg is None:
            continue
        if not (isinstance(rg, dict) and "lower" in rg and "upper" in rg):
            errors.append(f"{tag}: doses.{tier} must be {{lower, upper}}")
        elif rg["lower"] > rg["upper"]:
            errors.append(f"{tag}: doses.{tier} lower > upper ({rg['lower']} > {rg['upper']})")
    return errors


def _check_protocol_dosing(pd: dict, raw_route: object, tag: str) -> list[str]:
    errors: list[str] = []
    if not pd.get("frequency"):
        errors.append(
            f"{tag}: protocolDosing on {raw_route!r} has no 'frequency' (would be dropped at build)"
        )
    if "source" in pd and not _is_non_empty_str(pd["source"]):
        errors.append(f"{tag}: protocolDosing 'source' must be a non-empty reference string")
    for st in pd.get("titration") or _EMPTY:
        if "amount" not in st or "label" not in st:
            errors.append(f"{tag}: titration step needs amount + label")
    return errors


def _check_acute_duration(dur: dict, tag: str) -> list[str]:
    errors: list[str] = []
    for ph, v in dur.items():
        if not (isinstance(v, dict) and "min" in v and "max" in v):
            errors.append(f"{tag}: duration.{ph} must be {{min, max}}")
            continue
        hi = max(v.get("min") or 0, v.get("max") or 0)
        if hi > ACUTE_DURATION_MAX_MINUTES:
            errors.append(
                f"{tag}: duration.{ph} = {hi} min exceeds the acute ceiling "
                f"({ACUTE_DURATION_MAX_MINUTES} min / 48h) — this is a chronic "
                f"timescale, not an acute dose curve; put it in durationOfAction"
            )
    return errors


def _check_single_route(r: object, tag: str) -> tuple[list[str], str | None]:
    if not isinstance(r, dict):
        return [f"{tag}: route entry is not an object"], None
    rt = _normalise_route(r.get("route", ""))
    errors: list[str] = []
    if rt not in ROUTES:
        errors.append(f"{tag}: bad route {r.get('route')!r}")
    doses = r.get("doses")
    if doses:
        errors.extend(_check_route_doses(doses, tag))
    if "source" in r and not _is_non_empty_str(r["source"]):
        errors.append(f"{tag}: route 'source' must be a non-empty reference string")
    pd = r.get("protocolDosing")
    if pd is not None:
        errors.extend(_check_protocol_dosing(pd, r.get("route"), tag))
    dur = r.get("duration")
    if dur:
        errors.extend(_check_acute_duration(dur, tag))
    doa = r.get("durationOfAction")
    if doa is not None:
        if not (isinstance(doa, dict) and "min" in doa and "max" in doa):
            errors.append(f"{tag}: durationOfAction must be {{min, max, unit}}")
        elif str(doa.get("unit", "days")).lower() not in DOA_UNITS:
            errors.append(f"{tag}: durationOfAction.unit must be one of {sorted(DOA_UNITS)}")
    return errors, rt


def _check_routes(e: dict, tag: str) -> Issues:
    routes = e.get("routes")
    if not routes:
        return [], []
    errors: list[str] = []
    warnings: list[str] = []
    route_set: set[str] = set()
    for r in routes:
        r_err, rt = _check_single_route(r, tag)
        if r_err:
            errors.extend(r_err)
        if rt is not None:
            route_set.add(rt)
    default_route = e.get("defaultRoute")
    if default_route and route_set and _normalise_route(default_route) not in route_set:
        warnings.append(f"{tag}: defaultRoute {default_route!r} has no matching route entry")
    return errors, warnings


def _check_half_life_range(e: dict, tag: str) -> list[str]:
    lo, hi = e.get("halfLifeMinutesMin"), e.get("halfLifeMinutesMax")
    if lo is None and hi is None:
        return []
    if (lo is None) != (hi is None):
        return [f"{tag}: halfLifeMinutesMin and halfLifeMinutesMax go together"]
    errors: list[str] = []
    if not (isinstance(lo, int | float) and isinstance(hi, int | float)):
        errors.append(f"{tag}: halfLifeMinutesMin/Max must be numbers")
    elif not 0 < lo < hi:
        errors.append(f"{tag}: halfLifeMinutesMin must be above 0 and below the max")
    elif e.get("halfLifeMinutes") is not None and not lo <= e["halfLifeMinutes"] <= hi:
        errors.append(f"{tag}: halfLifeMinutes {e['halfLifeMinutes']} is outside its own range")
    if not e.get("halfLifeSource"):
        errors.append(f"{tag}: a halfLifeMinutes range needs halfLifeSource")
    return errors


def _check_peptide_and_pharma(e: dict, tag: str) -> Issues:
    errors: list[str] = []
    warnings: list[str] = []
    pp = e.get("peptideProfile")
    if pp is not None:
        if pp.get("suppliedForm") and pp["suppliedForm"] not in SUPPLIED_FORMS:
            errors.append(f"{tag}: bad peptideProfile.suppliedForm {pp['suppliedForm']!r}")
        st = pp.get("storage")
        if st and st.get("temperature") not in TEMPERATURES:
            errors.append(f"{tag}: bad storage.temperature {st.get('temperature')!r}")
        if e.get("category") != "Peptide":
            warnings.append(
                f"{tag}: has peptideProfile but category is {e.get('category')!r}, not 'Peptide'"
            )
    if "halfLifeSource" in e and not _is_non_empty_str(e["halfLifeSource"]):
        errors.append(f"{tag}: halfLifeSource must be a non-empty reference string")
    if "descriptionReferences" in e:
        refs = e["descriptionReferences"]
        if not (isinstance(refs, list) and refs and all(_is_non_empty_str(r) for r in refs)):
            errors.append(f"{tag}: descriptionReferences must be a non-empty list of references")
        elif not e.get("description"):
            errors.append(f"{tag}: descriptionReferences has no `description` to cite")
    if "halfLifeMinutesMin" in e or "halfLifeMinutesMax" in e:
        errors.extend(_check_half_life_range(e, tag))
    return errors, warnings


def _check_route_provenance(routes: list, tag: str) -> list[str]:
    errors: list[str] = []
    for r in routes:
        rtag = f"{tag} route {r.get('route')!r}"
        for block, field in _PROVENANCE_FIELDS:
            if field not in r:
                continue
            v = r[field]
            if not _is_non_empty_str(v):
                errors.append(f"{rtag}: {field} must be a non-empty string")
            elif "\n" in v:
                errors.append(f"{rtag}: {field} must be one line")
            elif not r.get(block):
                errors.append(f"{rtag}: {field} has no `{block}` block to explain")
    return errors


def _check_moa_and_aliases(e: dict, tag: str) -> Issues:
    errors: list[str] = []
    warnings: list[str] = []
    moa = e.get("mechanismOfAction")
    if moa is not None:
        for b in moa.get("bindings") or _EMPTY:
            if b.get("action") not in BINDING_ACTIONS:
                errors.append(f"{tag}: bad binding action {b.get('action')!r}")
            if b.get("affinity") not in (1, 2, 3):
                errors.append(f"{tag}: binding affinity must be 1/2/3, got {b.get('affinity')!r}")
    if "popularAliases" in e:
        aka = e["popularAliases"]
        if not isinstance(aka, list):
            errors.append(f"{tag}: popularAliases must be a list")
        else:
            for a in aka:
                if not _is_non_empty_str(a):
                    errors.append(f"{tag}: popularAliases entries must be non-empty strings")
            if len(aka) > POPULAR_ALIASES_MAX:
                warnings.append(
                    f"{tag}: {len(aka)} popularAliases — the header shows ~{POPULAR_ALIASES_MAX}; "
                    f"trim to the best-known names"
                )
    return errors, warnings


def _check_citation(c: object, ctag: str) -> list[str]:
    if not isinstance(c, dict):
        return [f"{ctag} must be an object"]
    errors: list[str] = []
    if not _is_non_empty_str(c.get("ref")):
        errors.append(f"{ctag} needs a non-empty 'ref' reference string")
    if "role" in c and c["role"] not in MYTH_ROLES:
        errors.append(f"{ctag} bad role {c.get('role')!r} (one of {sorted(MYTH_ROLES)})")
    if "note" in c and not _is_non_empty_str(c["note"]):
        errors.append(f"{ctag} 'note' must be a non-empty string when present")
    return errors


def _check_misconception(m: object, mtag: str) -> list[str]:
    if not isinstance(m, dict):
        return [f"{mtag} must be an object"]
    errors: list[str] = []
    if not _is_non_empty_str(m.get("claim")):
        errors.append(f"{mtag} needs a non-empty 'claim'")
    if not _is_non_empty_str(m.get("correction")):
        errors.append(f"{mtag} needs a non-empty 'correction'")
    cites = m.get("citations")
    if not (isinstance(cites, list) and cites):
        errors.append(f"{mtag} must have at least one citation")
    else:
        for j, c in enumerate(cites):
            errors.extend(_check_citation(c, f"{mtag}.citations[{j}]"))
    pq = m.get("pullQuote")
    if pq is not None:
        if not isinstance(pq, dict):
            errors.append(f"{mtag}.pullQuote must be an object")
        elif not (_is_non_empty_str(pq.get("text")) and _is_non_empty_str(pq.get("attribution"))):
            errors.append(f"{mtag}.pullQuote needs non-empty 'text' and 'attribution'")
    return errors


def _check_misconceptions(e: dict, tag: str) -> list[str]:
    myths = e["misconceptions"]
    if not isinstance(myths, list):
        return [f"{tag}: misconceptions must be a list"]
    errors: list[str] = []
    for i, m in enumerate(myths):
        errors.extend(_check_misconception(m, f"{tag}: misconceptions[{i}]"))
    return errors


def _check_advisory_provenance(e: dict, tag: str) -> list[str]:
    routes = e.get("routes") or _EMPTY
    has_quant = e.get("halfLifeMinutes") is not None or any(
        (r.get("doses") or {}) or r.get("protocolDosing") for r in routes
    )
    if not has_quant:
        return []
    moa = e.get("mechanismOfAction")
    has_provenance = bool(
        e.get("sources")
        or (moa or {}).get("references")
        or any(
            r.get("source")
            or r.get("doseSource")
            or r.get("durationSource")
            or (r.get("protocolDosing") or {}).get("source")
            for r in routes
        )
        or e.get("halfLifeSource")
    )
    if not has_provenance:
        return [
            f"{tag}: has dosing/half-life data but no references (add `sources` or a per-fact `source`)"
        ]
    return []


def _validate_entry_pure(e: dict, fname: str) -> Issues:
    errors = _check_identity_fields(e, fname)
    warnings: list[str] = []
    routes = e.get("routes")
    if routes:
        r_err, r_warn = _check_routes(e, fname)
        if r_err:
            errors.extend(r_err)
        if r_warn:
            warnings.extend(r_warn)
        prov_err = _check_route_provenance(routes, fname)
        if prov_err:
            errors.extend(prov_err)
    p_err, p_warn = _check_peptide_and_pharma(e, fname)
    if p_err:
        errors.extend(p_err)
    if p_warn:
        warnings.extend(p_warn)
    if "mechanismOfAction" in e or "popularAliases" in e:
        m_err, m_warn = _check_moa_and_aliases(e, fname)
        if m_err:
            errors.extend(m_err)
        if m_warn:
            warnings.extend(m_warn)
    if "misconceptions" in e:
        errors.extend(_check_misconceptions(e, fname))
    adv_warn = _check_advisory_provenance(e, fname)
    if adv_warn:
        warnings.extend(adv_warn)
    return errors, warnings


def _read_and_parse(path: str) -> tuple[object, ValueError | None]:
    try:
        with open(path, "rb") as fh:
            return json.loads(fh.read()), None
    except ValueError as exc:
        return None, exc


def _validate_dir_with_count(directory: Path = CURATED_DIR) -> tuple[list[str], list[str], int]:
    err: list[str] = []
    warn: list[str] = []
    if not directory.is_dir():
        return [f"curated directory not found: {directory}"], warn, 0
    entries = sorted(
        (de.name, de.path)
        for de in os.scandir(directory)
        if de.name.endswith(".json") and de.is_file()
    )
    paths = [p for _, p in entries]
    if len(paths) >= 32:
        with ThreadPoolExecutor(max_workers=8) as pool:
            parsed = list(pool.map(_read_and_parse, paths))
    else:
        parsed = [_read_and_parse(p) for p in paths]
    by_norm: dict[str, str] = {}
    for (fname, _), (e, exc) in zip(entries, parsed, strict=True):
        if exc is not None:
            err.append(f"{fname}: invalid JSON ({exc})")
            continue
        if not isinstance(e, dict):
            err.append(f"{fname}: top-level must be a JSON object")
            continue
        e_err, e_warn = _validate_entry_pure(e, fname)
        if e_err:
            err.extend(e_err)
        if e_warn:
            warn.extend(e_warn)
        name = e.get("name", "")
        if name:
            expected_slug = slugify(name)
            if fname[:-5] != expected_slug:
                err.append(
                    f"{fname}: filename does not match slugify({name!r}) = {expected_slug!r}"
                )
        k = _norm(name)
        if k and k in by_norm:
            err.append(f"{fname}: duplicate compound {name!r} also in {by_norm[k]}")
        elif k:
            by_norm[k] = fname
    return err, warn, len(entries)


def validate_dir(directory: Path = CURATED_DIR):
    """Returns (errors, warnings). errors are blocking; warnings are advisory."""
    err, warn, _ = _validate_dir_with_count(directory)
    return err, warn


def main() -> int:
    err, warn, n = _validate_dir_with_count()
    print(f"Validated {n} curated files: {len(err)} errors, {len(warn)} warnings")
    for w in warn:
        print(f"  ⚠ {w}")
    for e in err:
        print(f"  ✘ {e}")
    return 1 if err else 0


if __name__ == "__main__":
    sys.exit(main())
