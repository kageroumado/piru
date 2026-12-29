#!/usr/bin/env python3
"""Run CI's Python job locally, by reading the workflow rather than restating it.

A second copy of the step list would drift from the workflow, and a check that
runs in one place and not the other fails the push after it lands. Reading the
workflow means a step added to CI runs before the next push with no second edit.

    python3 pipeline/ci_local.py

The job is Ruff plus `pipeline/run_tests.py`, the code tests. The data and
citation gates are not CI's: `pipeline/check_data.py` runs them, and
`pipeline/publish-db.sh` runs that before a database ships.

The `python3` the hook runs as needs PyYAML (this script's import), Ruff and
RDKit (what the mirrored steps run), at the versions the workflow pins:

    python3 -m pip install --user --break-system-packages pyyaml ruff==0.17.8 rdkit==2026.9.3

Wired as a pre-push hook in .pre-commit-config.yaml; a failing step blocks the push.

Two divergences from the workflow text, both so the local run sees what CI sees:

1. **Ruff is scoped to git-tracked files.** CI's `.` is a fresh checkout; locally
   it also walks git-ignored folders that hold unformatted files.
2. **Setup steps are skipped** (`pip install`, `apt-get`, `brew`): this machine is
   not a fresh runner, and nothing is installed behind your back.
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import time
from pathlib import Path

try:
    import yaml
except ModuleNotFoundError:  # PyYAML is this script's only third-party import.
    sys.exit(
        "ci-local: PyYAML is missing, so the workflow cannot be read and the pre-push\n"
        "gate is not running. Install the local dependency set once:\n\n"
        "    python3 -m pip install --user --break-system-packages pyyaml ruff==0.17.8 rdkit==2026.9.3\n\n"
        "Per point 2 above, this script will not install them for you."
    )

REPO = Path(__file__).resolve().parents[1]
WORKFLOW = REPO / ".github/workflows/ci.yml"
# The job whose steps we mirror. The Swift jobs need a simulator and ~6 minutes;
# `swiftformat --lint` already runs pre-push via its own hook, and the build+test
# is left to CI deliberately (see the pre-push comment in .pre-commit-config.yaml).
JOB = "python"

# Steps that provision a fresh runner. Matched on the command's first word.
_SETUP_PREFIXES = ("pip", "sudo", "brew", "python -m pip", "python3 -m pip")


def workflow_steps() -> list[tuple[str, str]]:
    """(name, command) for each runnable step of the mirrored job, in order."""
    data = yaml.safe_load(WORKFLOW.read_text())
    steps = data["jobs"][JOB]["steps"]
    out: list[tuple[str, str]] = []
    for step in steps:
        command = (step.get("run") or "").strip()
        if not command:
            continue  # `uses:` steps — checkout, setup-python
        if command.startswith(_SETUP_PREFIXES):
            continue
        out.append((step.get("name") or command, command))
    return out


def tracked_python_files() -> list[str]:
    result = subprocess.run(
        ["git", "ls-files", "*.py"], cwd=REPO, capture_output=True, text=True, check=True
    )
    return [line for line in result.stdout.splitlines() if line]


def as_argv(command: str) -> list[str]:
    """The command as a real argv, with ruff's `.` replaced by the tracked set."""
    parts = command.split()
    if parts and parts[0] == "ruff" and parts[-1] == ".":
        return parts[:-1] + tracked_python_files()
    return parts


def run(name: str, command: str) -> tuple[bool, float, str]:
    started = time.monotonic()
    result = subprocess.run(as_argv(command), cwd=REPO, capture_output=True, text=True, check=False)
    elapsed = time.monotonic() - started
    output = (result.stdout or "") + (result.stderr or "")
    return result.returncode == 0, elapsed, output


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", help="run just the steps whose command contains this string")
    args = parser.parse_args()

    if not WORKFLOW.exists():
        print(f"ci-local: {WORKFLOW} not found", file=sys.stderr)
        return 1

    steps = workflow_steps()
    if args.only:
        steps = [s for s in steps if args.only in s[1]]
        if not steps:
            print(f"ci-local: no step matches {args.only!r}", file=sys.stderr)
            return 1

    print(f"ci-local: {len(steps)} check(s) from {WORKFLOW.relative_to(REPO)} [{JOB}]\n")
    failures: list[tuple[str, str]] = []
    for name, command in steps:
        ok, elapsed, output = run(name, command)
        print(f"  {'✓' if ok else '✗'} {elapsed:6.1f}s  {name}")
        if not ok:
            failures.append((name, output))

    if failures:
        for name, output in failures:
            print(f"\n{'─' * 72}\nFAILED: {name}\n{'─' * 72}")
            # Tail only — these checks print full findings lists on failure and the
            # actionable part is at the end.
            tail = [line for line in output.splitlines() if line.strip()][-40:]
            print("\n".join(tail))
        print(f"\nci-local: {len(failures)} of {len(steps)} check(s) FAILED", file=sys.stderr)
        return 1

    print(f"\nci-local: all {len(steps)} check(s) passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
