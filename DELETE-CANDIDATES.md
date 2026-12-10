# Delete candidates

Looks dead; scope or origin unverified. Kiri confirms → it goes.

## `Shared/Engines/PersonalPKUpdater.swift` — `PersonalPKUpdater`
- **What**: the whole file, plus its cases in `PiruTests/EffectEngineTests.swift`
- **Looks dead because**: no caller in `Piru/` or `Shared/`; only its own file and its tests name it
- **Not deleted because**: it came with the v2 effect engine (`ae40d034`), whose message presents personal PK updating as part of the feature; it may be meant to be wired into `MechanisticSessionModel`
- **To confirm**: `/usr/bin/grep -rn PersonalPKUpdater Piru Shared`, then Kiri says wire it or drop it
- **Found**: 2026-12-11
