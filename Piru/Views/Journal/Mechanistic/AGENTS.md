# Mechanistic Effect Estimates — Maintenance & Explanation Contract

Everything in this folder (`Piru/Views/Journal/Mechanistic/`) renders outputs from
`Shared/Engines/EffectEngine.swift`, `Shared/Engines/SleepHorizon.swift`,
`Shared/Engines/PersonalPKUpdater.swift`, and `Piru/Data/Pharmacology/SubstanceModelDatabase.swift`.
The reference model and held-out clinical VPCs live in `~/Developer/piru-effect-model/v3/`.

## Core Rule: Explanations Must Never Drift From the Engine

Whenever you change **any equation, constant, formulation release profile, tolerance handshake,
or readout band** in `EffectEngine`, `SleepHorizon`, `SubstanceModelDatabase`, or `EffectLens`:

1. **Update `EffectStory.swift` and `EffectStoryView.swift`** ("How this works") so every visual
   lane and sentence matches the real engine behavior. Never draw a channel that `EffectEstimatesView`
   does not show, and never narrate an artifact (such as an Energy dip/rebound or a single-dose
   crash below baseline) that the engine does not produce.
2. **Update `EffectModelAssumptionsView`** in `EffectEstimatesView.swift` so every claim about
   calibrated substances, formulations, uncertainty bands, stores, and Sleep Horizon matches code.
3. **Keep `PiruTests/EffectStoryTests.swift` green as a mechanism contract.** That suite asserts
   live-engine invariants directly against every story step (clockwise acute tolerance, monotonic
   Energy decline with zero rebound, single-dose store sparing `>= 90%`, autonomic wakefulness
   outlasting Feeling, and redose Sleep Horizon shift). If a mechanism changes intentionally,
   update the story prose AND the contract test in the same commit.
4. **Update localization tables** whenever any user-facing string in this folder changes
   (`translate_catalog.py` + `localization/{es,ko,fr,pt_br,ru}_translations.py`, then run
   `python3 translate_catalog.py`).
5. **Preserve JS ↔ Swift parity** against `~/Developer/piru-effect-model/v3/`: check
   `PiruTests/EffectEngineTests.swift` golden values and run `node v3/validate.mjs` in the model
   repo after any parameter change.

## Architectural Rules in This Folder

- **3-Axis split (Mood / Focus / Body):** `EffectLens.mechanisticBase` is `[.mood, .focus, .body]`.
  Body is unsigned `0–100%` with readouts `Calm` / `Active` / `Elevated` / `Strained` (never `"Wired"`).
- **Progressive reddening below baseline:** `EffectLens.negativeStrokeStops()` /
  `negativeFillStops()` / `color(for:)` keep mild dips (`0..-0.04` Mood, `0..-0.10` Focus)
  in the lens's base color and warm smoothly toward `EffectLens.crash` (`#ff453a`) only as dips
  deepen (`-0.32` Mood, `-0.65` Focus). Never snap abruptly to red at `v < 0`.
- **No red crash shading on `D < adaptedD`:** `ModeledDopamineCharts.swift` shades only the
  positive reward gap (`level > adapted`). Normal return to baseline below `adapted` stays unshaded.
- **Causal historical tolerance & carryover:** `SessionDetailModel.computeMechanistic` replays
  8-channel causal tolerance (`EffectToleranceEngine.replayTolerance`) at `session.startDate`,
  merges pre-session `[-24 h, 0)` doses, warms up `[-96 h, -24 h)` carryover, and fits personal
  EB-MAP offsets from prior check-ins — never reading today's `ToleranceStore` for past sessions.
- **No `sAcute` from `ToleranceStore`:** `MechanisticSessionModel.toleranceInput(from:)` reads
  only `sAdaptive + sDeep` (+ `sSynthesis` for SERT). Intra-session acute tolerance belongs solely
  to `EffectEngine` (`Cs` / `Ce`) to avoid double-counting.
- **Mass-conserving XR inputs:** Extended-release products with an authored `ProductRelease`
  (`Concerta`, `Adderall XR`, `Metadate CD`, `Equasym XL`, `Medikinet XL`, `Ritalin LA`,
  `Focalin XR`, `Mydayis`, `Jornay PM`) enter `SessionResolveModel.computeMechanisticDoses` as
  `EffectReleaseInput` arrays; `Lisdexamfetamine` uses explicit enzymatic prodrug kinetics
  (`freebaseFraction = 0.296`, `isProdrug = true`).
- **Baseline reads "Baseline":** `EffectLens.mood.readout(0)` and `EffectLens.focus.readout(0)` must
  return `"Baseline"`, and `EffectLens.body.readout(0)` must return `"Calm"`.
- **Censored Sleep Horizon tails:** `SleepHorizonCard.clockText` caps continuous hours `>= 30.0`
  (past 06:00 next morning) as `06:00+` so slow-metabolizer censored runs never display midday.
