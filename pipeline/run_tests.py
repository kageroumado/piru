#!/usr/bin/env python3
"""Run the pipeline's test files: every `test_*.py` under `pipeline/`, found by
name so a new test file runs without being listed anywhere.

    python3 pipeline/run_tests.py          # the code tests (what CI runs)
    python3 pipeline/run_tests.py --all    # also the data tests; needs the built DB

A code test checks the pipeline's own Python against fixtures. Where one also
reads the bundled database it skips that part when the file is missing, which is
how CI runs it: CI checks code anyone can contribute, and never the data.

A data test exists to hold the shipped data to a rule (every override cited,
every removal still removed). Only a data pass changes what it reads, so it runs
in `pipeline/check_data.py` before a database is published, never on CI.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
DB = REPO / "Piru/Data/piru-substances.sqlite"

#: Test files whose subject is the data rather than the code. Named by file stem.
DATA_TESTS = frozenset(
    {
        "test_curated_mechanisms",
        "test_curated_override_provenance",
        "test_drugbank_adjudications",
        "test_exception_sourcing",
        "test_identifier_integrity",
        "test_nervewing",
        "test_open_pharma_v7",
        "test_overlay_integrity",
        "test_pgx_genes",
        "test_removed_substances",
        "test_row_citations",
    }
)


def test_files(include_data: bool) -> list[Path]:
    found = sorted(REPO.glob("pipeline/**/tests/test_*.py"))
    found = [path for path in found if ".build" not in path.parts]
    return [path for path in found if include_data or path.stem not in DATA_TESTS]


def run(path: Path) -> tuple[Path, bool, float, str]:
    started = time.monotonic()
    result = subprocess.run(
        [sys.executable, str(path)], cwd=REPO, capture_output=True, text=True, check=False
    )
    output = (result.stdout or "") + (result.stderr or "")
    return path, result.returncode == 0, time.monotonic() - started, output


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--all", action="store_true", help="also run the data tests")
    args = parser.parse_args()

    if args.all and not DB.exists():
        print(f"run-tests: --all needs {DB.relative_to(REPO)}; run pipeline/fetch-db.sh")
        return 1
    files = test_files(include_data=args.all)
    # Each file is its own process, so files run side by side; the slowest, the
    # identifier-integrity data test, sets the time of an --all run.
    with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        results = list(pool.map(run, files))

    failed = [(path, output) for path, ok, _, output in results if not ok]
    for path, ok, elapsed, _ in results:
        print(f"  {'✓' if ok else '✗'} {elapsed:6.1f}s  {path.relative_to(REPO)}")
    for path, output in failed:
        print(f"\n{'─' * 72}\nFAILED: {path.relative_to(REPO)}\n{'─' * 72}")
        print("\n".join(line for line in output.splitlines()[-60:] if line.strip()))
    kind = "test files" if args.all else "code test files"
    if failed:
        print(f"\nrun-tests: {len(failed)} of {len(results)} {kind} FAILED")
        return 1
    print(f"\nrun-tests: all {len(results)} {kind} passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
