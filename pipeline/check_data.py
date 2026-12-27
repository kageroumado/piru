#!/usr/bin/env python3
"""Check the built substance database and the curated layer before it ships.

    python3 pipeline/check_data.py

`pipeline/publish-db.sh` runs this first and publishes nothing if it fails, so a
database reaches the release only after every citation, identity and dose rule
below has passed against it. CI never runs these: CI checks the code anyone can
contribute, while only a data pass changes what these read.

Two lanes run side by side: every pipeline test file with the database present
(`run_tests.py --all`), and the gates listed here, one after another. The
citation gates read the local papers cache when it is present, so they see the
full text of a paper the committed abstracts don't cover.
"""

from __future__ import annotations

import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
DB = REPO / "Piru/Data/piru-substances.sqlite"

#: (what it holds the data to, command). Each runs from the repository root.
GATES: list[tuple[str, list[str]]] = [
    ("Curated substances validate", ["pipeline/build/validate_curated.py"]),
    # Two rows with one structure. Every merge pass in the builder keys on text,
    # so a duplicate whose names don't overlap and whose identifiers don't line
    # up survives all of them — which is how a Schedule I cathinone ended up
    # split across two rows with half its dose ladder on each. A collision is
    # EITHER a duplicate OR a wrong SMILES; data/curated/structural-duplicates.json
    # records the decision.
    ("No unadjudicated same-molecule rows", ["pipeline/audit/structural_dupes.py", "--gate"]),
    ("No dead or malformed shipped citation links", ["pipeline/audit/validate_links.py", "--gate"]),
    (
        "Source page links land on the substance's page",
        ["pipeline/audit/source_link_check.py", "--gate"],
    ),
    # Ratcheted: a NEW numeric claim absent from its cited full text or FDA SPL fails.
    (
        "Numeric claims appear in their cited full text or DailyMed SPL",
        ["pipeline/audit/citation_sourcing.py", "--check", "--offline", "--gate"],
    ),
    (
        "Mechanistic DDI rows cite a DailyMed label of the right drug",
        ["pipeline/audit/verify_ddi_labels.py", "--gate"],
    ),
    ("No duplicated values", ["pipeline/audit/dedup_check.py", "--gate"]),
    (
        "No fabricated or unverified citations",
        ["pipeline/audit/verify_citations.py", "--offline", "--gate"],
    ),
    # verify_citations proves an identifier RESOLVES; this asks whether the paper
    # is about the right molecule — the failure that let 28 benzofuran binding
    # rows cite a two-page editorial and LSD's 5-HT2A rows cite a cancer-genetics
    # paper. --gate-absent fails a confirmed hard absence on a per-compound number
    # (a nursing-ethics bibliography as cannabis's CB1 Kᵢ); --gate-no-subject a
    # paper that names no substance at all ("Cover Picture" as a binding source).
    # Both backlogs only shrink. A finding only a paper's full text clears goes on
    # the allowlist with its reason.
    (
        "No citation attached to the wrong substance",
        [
            "pipeline/audit/citation_topicality.py",
            "--offline",
            "--gate",
            "--gate-absent",
            "--gate-zero-overlap",
            "--gate-no-subject",
            "--no-write-cache",
        ],
    ),
    ("Signature coverage does not regress", ["pipeline/audit/signature_coverage.py", "--gate"]),
    # Neither check above compares the identifier to the label a curator wrote
    # beside it: fifteen rows cited "Abelian 2024 SAR paper" at a PMID that is
    # an archaeology news piece in Science.
    (
        "Citation labels match the record they point at",
        ["pipeline/audit/citation_labels.py", "--gate"],
    ),
    ("Shipped strings obey the voice rule", ["pipeline/audit/ui_text.py", "--gate"]),
    # A column that stops reaching a view still ships and no screen shows it.
    ("No shipped column stopped reaching a view", ["pipeline/audit/data_usage.py", "--gate"]),
    # Elimination is stored twice (half_lives, pk_routes); a contradiction ships
    # as two "correct" numbers on two screens.
    ("half_lives and pk_routes tell one story", ["pipeline/audit/pk_sanity.py", "--gate"]),
    # A route that should need less drug asking for more, or one source far from
    # the rest. Only a HIGH finding missing from dose-sanity-baseline.json fails.
    ("Dose numbers agree across routes and sources", ["pipeline/audit/dose_sanity.py", "--gate"]),
]


def run(command: list[str]) -> tuple[bool, float, str]:
    started = time.monotonic()
    result = subprocess.run(
        [sys.executable, *command], cwd=REPO, capture_output=True, text=True, check=False
    )
    output = (result.stdout or "") + (result.stderr or "")
    return result.returncode == 0, time.monotonic() - started, output


def run_gates() -> list[tuple[str, bool, float, str]]:
    results = []
    for name, command in GATES:
        ok, elapsed, output = run(command)
        print(f"  {'✓' if ok else '✗'} {elapsed:6.1f}s  {name}", flush=True)
        results.append((name, ok, elapsed, output))
    return results


def main() -> int:
    if not DB.exists():
        print(f"check-data: {DB.relative_to(REPO)} is missing; run pipeline/build.sh first")
        return 1
    print(f"check-data: {len(GATES)} gates, plus every pipeline test against the database\n")
    with ThreadPoolExecutor(max_workers=2) as pool:
        tests = pool.submit(run, ["pipeline/run_tests.py", "--all"])
        gates = pool.submit(run_gates)
        tests_ok, tests_elapsed, tests_output = tests.result()
        gate_results = gates.result()

    print(
        f"  {'✓' if tests_ok else '✗'} {tests_elapsed:6.1f}s  Pipeline tests, data tests included"
    )
    failed = [(name, output) for name, ok, _, output in gate_results if not ok]
    if not tests_ok:
        failed.insert(0, ("Pipeline tests, data tests included", tests_output))
    for name, output in failed:
        print(f"\n{'─' * 72}\nFAILED: {name}\n{'─' * 72}")
        # Tail only: these print full findings lists and the actionable part is last.
        print("\n".join([line for line in output.splitlines() if line.strip()][-40:]))
    if failed:
        print(f"\ncheck-data: {len(failed)} check(s) FAILED; nothing may be published")
        return 1
    print("\ncheck-data: every check passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
