"""Folders that differ per machine: an environment variable, else this clone's git config.

    git config piru.buildRoot /Volumes/Disk/piru

Git config is shared by every worktree of a clone and is never committed.
"""

import os
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent


def main_checkout_root() -> Path:
    """Root of the primary git checkout (resolves through linked worktrees)."""
    result = subprocess.run(
        ["git", "rev-parse", "--path-format=absolute", "--git-common-dir"],
        cwd=REPO,
        capture_output=True,
        text=True,
        check=False,
    )
    common = result.stdout.strip()
    if common:
        git_dir = Path(common)
        if git_dir.name == ".git":
            return git_dir.parent
    return REPO


def configured(variable: str, key: str) -> Path | None:
    """The folder this machine names, or None when it names none or the folder is absent.

    An absent folder is an unmounted disk as often as a typo, so callers fall back to their
    default.
    """
    value = os.environ.get(variable)
    if not value:
        value = subprocess.run(
            ["git", "config", "--type=path", "--get", key],
            cwd=REPO,
            capture_output=True,
            text=True,
            check=False,
        ).stdout.strip()
    if not value:
        return None
    folder = Path(value).expanduser()
    return folder if folder.is_dir() else None


def build_root() -> Path | None:
    """Where build output goes instead of the caches folder: ``PIRU_BUILD_ROOT`` or ``piru.buildRoot``."""
    return configured("PIRU_BUILD_ROOT", "piru.buildRoot")


def piru_data_dir() -> Path:
    """Out-of-repo data directory (``PIRU_DATASOURCES``, else sibling ``../piru-data`` of main checkout)."""
    env = os.environ.get("PIRU_DATASOURCES")
    if env:
        return Path(env).expanduser()
    sibling = main_checkout_root().parent / "piru-data"
    if sibling.exists():
        return sibling
    return Path.home() / "Developer" / "piru-data"


def extract_dir() -> Path:
    """Directory for brushed external extracts (Pyrls/MedTAP/NPS).

    Honors ``PIRU_EXTERNAL_DIR``, then ``build_root()/extract``, then
    ``/Volumes/Ugreen/Build/piru/extract`` when mounted, else
    ``~/Library/Caches/piru-extract``.
    """
    env = os.environ.get("PIRU_EXTERNAL_DIR")
    if env:
        return Path(env).expanduser()
    if root := build_root():
        return root / "extract"
    ugreen = Path("/Volumes/Ugreen/Build/piru")
    if ugreen.parent.is_dir():
        return ugreen / "extract"
    return Path.home() / "Library" / "Caches" / "piru-extract"
