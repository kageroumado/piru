# Delete candidates

Looks dead; scope or origin unverified. Kiri confirms → it goes.

## `Shared/Engines/PersonalPKUpdater.swift` — `PersonalPKUpdater`
- **What**: the whole file, plus its cases in `PiruTests/EffectEngineTests.swift`
- **Looks dead because**: no caller in `Piru/` or `Shared/`; only its own file and its tests name it
- **Not deleted because**: it came with the v2 effect engine (`ae40d034`), whose message presents personal PK updating as part of the feature; it may be meant to be wired into `MechanisticSessionModel`
- **To confirm**: `/usr/bin/grep -rn PersonalPKUpdater Piru Shared`, then Kiri says wire it or drop it
- **Found**: 2026-12-11

## Superseded SubstanceDetail section views (`CombinationsSection.swift`, `WaterHeatSection.swift`, `SafetySection.swift`, `CYP2D6NoteSection.swift`, `SubstanceDetailSections.swift`)
- **What**: `Piru/Views/Library/SubstanceDetail/{CombinationsSection,WaterHeatSection,SafetySection,CYP2D6NoteSection,SubstanceDetailSections}.swift`
- **Looks dead because**: `SubstanceDetailLayout` now composes `MixWithCareSection`, `DrugLevelsEnzymeSection`, `WaterHeatDetailSection`, `CommonMythsDetailSection`, and `CompactEffectsSection` instead; no active view instantiates these five structs
- **Not deleted because**: removing them marks ~5 legacy `Localizable.xcstrings` keys stale (`Activated by CYP2D6`, `Cleared by CYP2D6`, `Common misconceptions`, `Water & heat`, `Combinations`), which should be pruned together in a dedicated catalog-cleanup pass once Kiri confirms the v2 detail layout
- **To confirm**: `grep -rnE "CombinationsList|WaterHeatCard|SafetySection|CYP2D6NoteSection|EffectsSection" Piru/ PiruTests/ android/`, then remove and prune dead catalog keys with `translate_catalog.py`
- **Found**: 2026-12-25
