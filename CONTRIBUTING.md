# Contributing

Bug reports and fixes are welcome. Piru is a dose journal and pharmacology reference — people read its
dose ladders, interaction warnings, half-lives, and "still in your system" curves and **make real
decisions about what they put in their body**. That raises the bar past a normal app: a wrong number
here isn't a cosmetic defect, it's a safety defect. The most valuable contributions are the ones
grounded in a **primary source** or verified on a **real device** — not what looks plausible.

Read [AGENTS.md](AGENTS.md) for the architecture and house conventions before starting. It's written for
agents, but it's the fastest orientation for anyone.

## The rule that matters most: cite your sources

Any change to pharmacology — a dose range, a duration, a half-life, a mechanism, a receptor affinity, an
interaction rule — **must cite a primary or authoritative source in the PR**, and the reviewer will check
your change against it. "I think it's around 50 mg" is not acceptable. "The DailyMed label / PsychonautWiki /
the PDSP K<sub>i</sub> entry says X — here's the link" is. If you can't source it, open a **Data correction**
issue instead of a PR and let it be verified there. Unsourced data edits are rejected on sight: the entire
point of Piru is that every claim traces back to something real.

## Bugs

Open an issue with the **Bug report** template, or post in the Discord's #bug-reports;
[BUG-REPORTS.md](BUG-REPORTS.md) explains both and how to get crash logs on each platform. For anything involving a dose, a curve, a timer, an
interaction, or a notification, the single most useful thing you can attach is a **shared session**: in the
app, **Share → Markdown** produces a clean, paste-able record of exactly what you logged and what Piru
computed. Redact anything you'd rather not share.

For a wrong dose, duration, half-life, interaction, or mechanism, use the **Data correction** template
instead — it asks for the substance, the field, the current value, the corrected value, and the source.

Security- or privacy-sensitive issues shouldn't go in public issues — see [SECURITY.md](SECURITY.md).

## Build

Run `pipeline/fetch-db.sh` before building to fetch the bundled substance database; the app requires it at launch.

Open in Xcode and Run the **Piru** scheme on an iOS 26+ simulator or device:

```sh
open Piru.xcodeproj
```

A headless build, when you need one:

```sh
pipeline/xc.py build          # the Mac app
pipeline/xc.py build --ios    # for the simulator
```

Requires **Xcode 26+** and **Swift 6**.

### Tests

The suite uses the **Apple Testing framework** (Swift Testing, not XCTest) — hundreds of tests across the
models, the data layer, the PK/effect math, the interaction rules, and navigation:

```sh
pipeline/xc.py test           # natively on the Mac
pipeline/xc.py test --ios     # on the simulator, for iOS-only code
```

If you change any non-UI logic — a PK or effect formula, an interaction rule, a dose/duration resolver, the
tolerance model — **add or update a test**. Safety-relevant math without a test won't be merged.

## Substance data — never hand-edit the database

The bundled library ships as `Piru/Data/piru-substances.sqlite`, but that file is a **build artifact**.
Editing it by hand is silently clobbered on the next rebuild and it hides pipeline bugs. Instead:

1. Edit the curated source under `data/curated/`.
2. Rebuild the whole DB — it's offline and reproducible: `pipeline/build.sh fast`.
3. Run `python3 pipeline/check_data.py`: the citation, link, identity and dose gates. CI does not run them.
4. Commit `manifest.json` and the snapshots. The database itself is gitignored; the maintainer publishes it
   with `pipeline/publish-db.sh`, which runs the same checks again first.

The pre-commit hook runs `pipeline/build/validate_curated.py` over staged curated files.

## Localization

Piru ships **English, Simplified Chinese, Traditional Chinese, Spanish, Japanese, Korean, French,
Brazilian Portuguese, Russian and Turkish**. **Every user-facing string must be localized**. A hardcoded `String` ships English to every
other language at runtime — for a safety warning, that's a real bug, not a nicety. Add the English `Text("…")`,
then add the translations to `translate_catalog.py` and the tables in `localization/`, and run it; don't
hand-edit `Localizable.xcstrings`. The full workflow is in [AGENTS.md](AGENTS.md).
For Japanese terminology and format conventions, see [JA_STYLE.md](localization/JA_STYLE.md).

## Style

SwiftFormat (`.swiftformat`) and SwiftLint (`.swiftlint.yml`) for Swift; ruff (`ruff.toml`) for the Python
pipeline. CI runs all three, plus the pipeline's code tests and the app's test suite, and fails the PR on any violation, so **use the same versions CI does** — each
SwiftFormat release turns on new default rules, and a tree that is clean on one version is red on the next:

| Tool | Version |
|---|---|
| SwiftFormat | 0.64.8 |
| SwiftLint | 0.65.1 |
| Ruff | 0.17.8 |
| Python (pipeline) | 3.15 |
| RDKit (pipeline tests) | 2026.9.3 |
| Xcode | 27.3 |

```sh
brew install swiftformat swiftlint && pip install ruff==0.17.8 rdkit==2026.9.3
swiftformat --version && swiftlint --version && ruff --version
pip install pre-commit && pre-commit install --hook-type pre-commit --hook-type pre-push
```

The pre-commit config formats staged files on commit; `swiftformat --lint .` and the Python CI job run again
as a pre-push gate, so a push that isn't clean is refused before it leaves your machine. Before opening a
PR, `swiftformat .` and `ruff format .` and confirm `swiftformat --lint .` prints nothing.

## Layout

- `Piru/Models/` — `Substance`, `DoseRange` and `DoseLadder`, `DurationProfile`, and the category enums; `Shared/DoseQuantity.swift` holds the unit-bearing dose amount.
- `Piru/Views/` — SwiftUI; the four tabs (Journal, Library, Tools, Insights), plus `Insights/` and `Components/`.
- `Piru/Data/` — `SubstanceStore` (GRDB over the bundled SQLite, per-field source-priority resolution),
  `Interactions` (class-based severity rules), `StoreRecovery`, `BackupManager`.
- `Piru/Navigation/` — `AppNavigator` (tab / sheet / path state) and the `piru://` deep-link codec.
- `Shared/` — the SwiftData `@Model`s, `PKModel`, and formatting, shared with the widget and Live Activity.
- `PiruWidget/`, `PiruLiveActivityExtension/` — Home Screen widgets and the Lock Screen Live Activity.
- `pipeline/` — the offline Python pipeline that builds the substance DB from `data/`.

The safety-critical code — `Interactions`, `PKModel`, the effect engine, and the curated
data layer — is the high-value, fragile part.

## Pull requests

Use the template. Reference the issue you fix and keep it focused. The checklist isn't decorative — for a
sensitive app it's the review:

- Sources cited for every pharmacology / dose / interaction change.
- Data changed through the pipeline, not by hand-editing the `.sqlite`.
- Tests added or updated for changed non-UI logic; the suite passes.
- Every new user-facing string localized (EN + zh-Hans + zh-Hant + es + ko + ja + fr + pt-BR + ru + tr).
- No new network calls, telemetry, or anything that moves journal data off the device (see [SECURITY.md](SECURITY.md)).
- Verified on a real device or simulator for anything touching curves, interactions, or notifications.
- `swiftformat --lint .` passes.

Fill in the Authorship section: agent, model, and whether the session was attended or automatic.

Contributions are licensed under the **GNU General Public License v3**, the same license as the project.
