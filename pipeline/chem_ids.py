"""Shared chemical-identifier utilities for the whole pipeline — the fetch
brushers *and* the build/audit layer.

Side-effect-free on import so both `pipeline/build/` and
`pipeline/fetch/brushers/` can import it (via a `sys.path` insert of the
`pipeline/` dir) without pulling in build state.

Two concerns live here:

* ``smiles_to_inchikey`` — the project's structural-identity oracle: recompute
  an InChIKey from a SMILES in-process via RDKit. The reconciler, the
  enrichment key-fixer and the CI integrity check share this one copy, matching
  ``pipeline/build/sqlite.py``.
* InChIKey layer accessors — ``inchikey_block1`` (the 14-char connectivity
  skeleton, the dedup/fold key) and ``inchikey_block2`` (the stereo/isotope
  layer, whose sentinel ``UHFFFAOYSA`` marks "no stereo specified"). These make
  skeleton-vs-stereo comparisons explicit instead of ad-hoc ``key[:14]`` slices.
"""

from __future__ import annotations

import importlib.util
import shutil
from typing import Any

# InChIKey block 2 for an empty stereo layer — i.e. racemic / unspecified
# stereochemistry. Every non-stereo InChIKey carries it; a resolved enantiomer
# carries a distinct block 2 instead.
UNSPECIFIED_STEREO_BLOCK = "UHFFFAOYSA"

_INCHIKEY_CACHE: dict[str, str | None] = {}
_RDKIT_FUNCS: tuple[Any, Any] | None = None
_RDKIT_LOADED = False


def obabel_available() -> bool:
    """True when the ``obabel`` CLI is on PATH."""
    return shutil.which("obabel") is not None


def rdkit_available() -> bool:
    """True when the ``rdkit`` package can be imported."""
    return importlib.util.find_spec("rdkit") is not None


def _load_rdkit() -> tuple[Any, Any] | None:
    global _RDKIT_FUNCS, _RDKIT_LOADED
    if not _RDKIT_LOADED:
        _RDKIT_LOADED = True
        try:
            from rdkit import Chem, RDLogger
            from rdkit.Chem.inchi import MolToInchiKey

            RDLogger.DisableLog("rdApp.*")
            _RDKIT_FUNCS = (Chem.MolFromSmiles, MolToInchiKey)
        except ImportError:
            _RDKIT_FUNCS = None
    return _RDKIT_FUNCS


def smiles_to_inchikey(smiles: str | None) -> str | None:
    """InChIKey computed from ``smiles`` in-process via RDKit, or ``None`` when
    ``smiles`` is empty, RDKit is unavailable, or parsing fails. Cached per
    SMILES for the process lifetime."""
    if not smiles:
        return None
    if smiles in _INCHIKEY_CACHE:
        return _INCHIKEY_CACHE[smiles]
    funcs = _load_rdkit()
    if funcs is None:
        return None
    mol_from_smiles, mol_to_inchikey = funcs
    try:
        mol = mol_from_smiles(smiles)
        key = (mol_to_inchikey(mol) or None) if mol is not None else None
    except Exception:
        key = None
    _INCHIKEY_CACHE[smiles] = key
    return key


def inchikey_block1(key: str | None) -> str | None:
    """The 14-char connectivity/skeleton block (InChIKey block 1), or ``None``
    when ``key`` is missing/too short. Substances sharing block 1 share a
    molecular skeleton (enantiomers, tautomers)."""
    if not key or len(key) < 14:
        return None
    return key[:14]


def inchikey_block2(key: str | None) -> str | None:
    """The 10-char stereo/isotope block (InChIKey block 2), or ``None``. Equals
    :data:`UNSPECIFIED_STEREO_BLOCK` when no stereochemistry is specified."""
    if not key or len(key) < 25:
        return None
    return key[15:25]


def same_skeleton(a: str | None, b: str | None) -> bool:
    """True when two InChIKeys share their connectivity block (block 1)."""
    block = inchikey_block1(a)
    return block is not None and block == inchikey_block1(b)
