"""Folders that differ per machine: an environment variable, else this clone's git config.

    git config piru.buildRoot /Volumes/Disk/piru

Git config is shared by every worktree of a clone and is never committed.
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent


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
