# `pipeline/perf/` — performance runs

One command seeds a large store, walks scripted user journeys inside the app,
records them with Instruments, and writes a report of what was slow, with
thresholds that pass or fail.

```bash
pipeline/perf/run.py                                         # heavy fixture, every flow, iOS simulator
pipeline/perf/run.py --fixture stress --flows journal-scroll,quicklog --loops 3
pipeline/perf/run.py --no-build --baseline <earlier run>/report.json
pipeline/perf/run.py --analyze-only <run dir>                # re-read a run with new thresholds
pipeline/perf/run.py --simulator "iPhone Duo" --flows timeline-scroll --launch-arg=-piruSkin --launch-arg=tsuki
pipeline/perf/run.py --ci                                    # the CI subset and gate
pipeline/perf/run.py --platform android --apk app-release-debugsigned.apk
```

The report lands in `<root>/<date>-<platform>-<fixture>/report.md` and
`report.json`. `<root>` is `$PIRU_PERF_ROOT`, else `$TMPDIR/piru-perf`; nothing
is written in the repo. The exit status is 1 when a finding reaches failure level, or with
`--baseline` when a metric regressed past its tolerance; 2 when the flows did
not finish.

## How a run goes (iOS)

1. **Build** the `Piru` scheme in the **Debug configuration compiled like
   Release** (`-O`, whole module, no testability, no coverage, dSYM). Debug
   keeps the `#if DEBUG` hooks the flows need; `-Onone` numbers say nothing
   about CPU cost and Release compiles the hooks out. What remains different
   from a shipped build is DEBUG-only code (assertions, the fixtures). With
   `PIRU_PERF_BUILD_ROOT` set, the build writes `DerivedData` (or the folder
   `PIRU_PERF_DERIVED_DATA` names), `SourcePackages` and `CompilationCache`
   under it; otherwise xcodebuild's defaults apply.
2. **Simulator** "Piru Perf" (iPhone 18 Pro Max, iOS 27), created on first use.
   `PIRU_PERF_DEVICE_TYPE` and `PIRU_PERF_RUNTIME` override both;
   `--simulator <name>` records on an existing one instead (an iPhone Duo runs
   in the pose it was left in). `--launch-arg` passes the measured launch an
   extra argument, such as a skin to wear.
3. **Seed** (`-piruPerfSeedOnly`): one launch wipes the perf store and writes the
   fixture, selects the Journal tab in its Days grouping, then writes
   `app/seeded.json` and is terminated. The perf store is `perf.store`, its own
   file, so a run never touches a development journal; the measured launch
   always opens on the same screen, so launch work lands in the same step from
   run to run.
4. **Record**: a second, cold launch under
   `xctrace record --template "Time Profiler"` plus Hangs, Points of Interest,
   Data Fetches, Data Saves and Data Faults (`--swiftui` adds the SwiftUI
   instrument, which records only on a device or the Mac). The app runs the
   flows and writes `app/steps.json`, then `app/done.json`. A crash report for
   the app on that simulator ends the run at once and becomes a `crash`
   finding with its frames; a step that makes no progress for 240 s ends it too.
5. **Analyze** (`analyze.py`, `tracelane.py`), then move the trace to the Trash
   unless `--keep-trace`.

Every date in a fixture is relative to the pinned present (`--now`, default
today 14:00), and both launches get the same `-piruNow`, so a run reproduces.

## Fixtures (`Piru/Debug/Perf/PerfFixtures*.swift`)

Selected by `-piruPerfFixture <name>`; seeded rows go in directly with their
sessions assigned, so even 12,000 doses seed in seconds.

| Fixture | What it holds |
|---|---|
| `heavy` | ~5,300 doses over two years across 64 substances: redosed sessions, notes, tags, 12 places with coordinates, food state, grapefruit, approximate doses, brands (Concerta, Adderall, Vyvanse, Xanax…), salts, drinks by volume, a custom unit; three scheduled meds with occurrences and stock |
| `dailyMeds` | ten scheduled meds over 18 months, every routine occurrence (logged, skipped, missed), stock with monthly refills and corrections, three items low |
| `customData` | 15 custom substances with durations, 10 relabels, 8 duration overrides, picked colors, 6 custom units, over a 2,000-dose journal that logs the customs |
| `profiles` | the owner plus three profiles of 1,500 doses each, and 20 nights logged by all four as one shared session |
| `hormones` | two years of injected estradiol (valerate, then cypionate) with rotating sites, daily spironolactone, progesterone, 48 lab values |
| `stress` | 12,000 doses over three years plus the meds and custom layers |
| `empty` | nothing (the import target) |

To add one: a case in `PerfFixtures.Fixture`, a branch in `seed(_:container:)`,
and a generator next to the others. Keep it seeded (`PerfRNG`) and dated from
`DebugClock.now`.

## Flows (`Piru/Debug/Perf/PerfTour+Flows.swift`)

| Flow | Steps |
|---|---|
| `journal-scroll` | each Journal grouping, scrolled end to end in flings and back |
| `timeline-scroll` | the vertical timeline opened, scrolled at reading speed (a quarter page per move), then in flings end to end |
| `open-close` | the 30 newest entries opened and closed, then the 30 newest sessions |
| `quicklog` | four rounds: open the quick log, type a search, close, commit three doses through `DoseLogService.logBatch` |
| `library-search` | Search typed one character at a time (70 ms apart), three queries |
| `substance-pages` | five substance pages scrolled, their pharmacology page, the dose-source comparison sheet |
| `insights` | the Insights overview and every insight and insight group |
| `stats-ranges` | the Usage model computed for every range over the whole log |
| `tab-storm` | 60 tab switches 50 ms apart |
| `skins` | the skin picker open, every skin worn in turn |
| `profile-switch` | every profile switched to and back, twice |
| `export-import` | the whole store exported, wiped, and the export imported |
| `backup-restore` | a passphrase-sealed backup written, then restored with replace |
| `storms` | 20 settings sheets presented and dismissed fast, double presents, reversed flings |

The cold launch is measured first in every run.

Flows move through `AppNavigator` (tabs, pushes, sheets) and, on iOS, through
the UIKit views SwiftUI hosts (`PerfDriver`: the largest scroll view on the
front sheet, the search field), never screen coordinates. **To add a flow**,
append a `Flow` to `PerfTour.catalog`; each `Step` is an async closure that
returns an optional note for the report. Step names are part of the report's
keys, so a baseline compares only steps whose names did not change.

Each step is an `os_signpost` interval (`glass.kagerou.piru.perf`, Points of
Interest, name `step`) and a row in `steps.json` with what the app measured
itself: wall time, main-thread and process CPU, footprint at start, end and
peak (sampled every 50 ms off the main thread), context switches, every main
run-loop busy span over 50 ms, the display refreshes the main thread kept up
with and the ones it missed (`frames`, from a display link), and counters (`PerfProbe`): SQL statements per
GRDB connection, `SubstanceLibrary.resolveFull` calls, `lookup` calls and
lookups that missed the batch cache.

## What the report checks (`thresholds.json`)

Every number has a `warn` and a `fail` level; edit the file to change them, or
pass `--thresholds <file>`.

| Area | Metric (per step unless named) | warn / fail |
|---|---|---|
| Main thread | longest run-loop stall; hangs from the Hangs instrument | 100 / 250 ms |
| | total stalled time over 100 ms | 500 / 2,000 ms |
| Frames | hitch time: ms late for a display refresh, per second of the step | 50 / 400 ms/s |
| | share of the main thread blocked (locks, I/O, IPC), from the leaf frame | 25 / 60 % |
| CPU | main-thread CPU | 1.5 / 6 s |
| | main-thread CPU as a share of wall time | 60 / 90 % |
| Launch | process start to the first idle run loop over a warm catalog | 2.5 / 6 s |
| Memory | peak footprint | 700 / 1,400 MB |
| | growth across one step; growth per pass with `--loops` | 60 / 250 MB; 25 / 100 MB |
| Threads | involuntary context switches per second | 400 / 2,000 |
| Caches | `resolveFull` calls | 40 / 400 |
| | lookups that missed the batch cache | 1 / 50 |
| | SQL statements per connection | 300 / 3,000 |
| Data | Core Data fetches / saves / faults | 200 / 2,000; 20 / 200; 20k / 200k |
| Repeated work | a watched symbol entered ≥ 15 times in one step on the main thread | ≥ 40 / 400 ms in all |
| SwiftUI | body updates per step; one view's updates per step | 3,000 / 30,000; 500 / 5,000 |
| Android | slow (> 16.7 ms) / frozen (> 700 ms) frame share; cold launch | 15 / 40 %; 1 / 5 %; 2.5 / 6 s |

**Repeated work** is how a missing cache shows up in a sampling profiler: the
analyzer walks the main thread's samples in time order and counts the separate
bursts in which a watched symbol (`repeated_work.watch`: `resolveFull`, GRDB
statements, `ImageRenderer`, `ModelContext.fetch`, date formatters, the PK and
effect engines, JSON coding) is on the stack. Add a symbol to the list to watch
it.

## Reading the report

`report.md`, top to bottom: the status line, the fixture, launch times, the
findings worst first (each with its step, the number, the threshold and the
heaviest frames), regressions against the baseline, a table of every step, and
the heaviest functions on the main thread over the whole run by self and by
inclusive time. `report.json` has the same under stable keys: `steps[].key` is
`<flow>/<step>#<loop>`, `steps[].metrics` the in-app readings,
`steps[].trace` the trace readings, `findings[]` with `level`, `kind`, `step`,
`metric`, `value`, `threshold`.

Timings taken while other builds or simulators run are noisy: compare runs
taken under the same load, and read counts before times.

Stacks under a finding are the app code under the main thread's CPU time:
per sample the leaf-most app frame and its two callers, weighted by time (the
harness's own `Perf*` frames are skipped, so the work a step triggers is
charged to the app code it reached). A hang also says how much of it the main
thread spent on the CPU: Time Profiler samples a thread only while it runs, so
a hang that was mostly off the CPU was blocked, or starved by a loaded host.
Launch under a trace is measured from the app's first sample, because a
process launched by `xctrace` sits suspended before it runs; "store open to
interactive" is measured in the app from the launch hook.

The trace lane uses the `swiftui-specialist` skill's `instruments_parser`
(found through `$PIRU_INSTRUMENTS_PARSER` or the skill's install path). The
main thread's time is classified by its leaf frame, because the thread-state
column calls a thread parked in the run loop "Running"; samples carrying the
SwiftUI instrument's own tracing frames are discounted. App frames the export
leaves unsymbolicated are resolved with `atos` against the build's dSYM.

## Baselines

`--baseline <report.json>` compares every step metric by key: a metric
regresses when `new > base + |base| × relative + absolute` (`baseline` in
`thresholds.json`: counts 10 % + 2, times 30 % + 30 ms, memory 20 % + 15 MB).
Context-switch counts follow host load and are left out.

## CI

`.github/workflows/perf.yml` runs on demand only (`workflow_dispatch`, a fixture
to pick). It runs `run.py --ci`: the flows `journal-scroll`, `open-close`,
`quicklog`, `library-search` and `tab-storm`, no Instruments recording, on the
runner's newest simulator. The gate is what does not depend on machine speed:
the cache counters (`resolveFull`, batch-cache misses, SQL statements per
connection) at their fail levels, and any main-thread stall over 2 s. Every
other finding is reported as `info`. The report and `steps.json` are uploaded
as an artifact.

## The Release build on an iPhone (`phone.py`)

`run.py` measures a Debug configuration over a seeded store on the simulator.
`phone.py` records the build that ships, on a phone, with the journal already on
it and a person walking the app:

```bash
pipeline/perf/phone.py build                         # Release, signed for development, installed
pipeline/perf/phone.py record journal                # launch and walk the app; Ctrl-C ends it
pipeline/perf/phone.py record launch-1 --profile launch
pipeline/perf/phone.py record resume --attach        # the app as it is already running
pipeline/perf/phone.py record tabs --profile swiftui --attach   # 5 s of view updates
pipeline/perf/phone.py report journal                # <root>/<date>-phone/journal.md
pipeline/perf/phone.py profiles
```

- **The build** is the `Release` configuration signed for development, which
  is what Xcode's Profile action makes: optimized, no DEBUG code, and
  `get-task-allow`, so a recorder can launch and attach to it. It has the
  shipping bundle identifier, so it installs over the app on the phone and
  opens that app's journal. Its version is the checkout's; installing a
  TestFlight or App Store build afterwards puts the store's back.
- **Marks.** Release has no harness in it, so the app marks Points of Interest
  itself (`Piru/Utilities/Signposts.swift`): `openStore` and `finishLaunching`
  intervals with `catalogWarm` and `storePassesDone` inside them, a `logDose`
  interval for each write to the dose log, and a `screen` event each time
  another screen comes to the front (`journal`, `tools > tool.interactions`,
  `sheet quickLog`, `background`). They are on only while a tool records. A
  route is marked by its case, and by what it carries only when that is a tool
  or an insight, so no substance or record is named in a trace. A tab narrowed
  to one pane marks its list again when the person goes back to it.
- **The report** cuts the recording by those `screen` events: for each stay,
  how long the main thread worked, its stalls and hitches, and the app's own
  functions under it. Above that it has the launch phases, every stall from
  33 ms up with its stack (`xctrace triage`), and the main thread split into
  working time and time asleep in the run loop. A SwiftUI recording adds a
  table of the app's view bodies: how often each ran again, was skipped, or
  was made.
- **Three sounds**, for someone who is looking at the phone: a tick three
  seconds ahead, a ping to start, a chime when the recording has ended. A
  locked phone launches nothing: `record` waits for it to be unlocked.

| Profile | Limit | What it records | For |
|---|---|---|---|
| `walk` (default) | 10 min | Time Profiler with waiting threads, Hangs, Hitches | walking through the app |
| `launch` | 20 s | App Launch: phases, dyld, file reads, thread states | launches |
| `swiftui` | 5 s | every view update and what caused it | one action: a scroll, a tab switch |
| `tasks` | 2 min | Swift tasks and actors | what waited on what |
| `data` | 10 min | SwiftData fetches, saves, faults | logging, import, export |
| `system` | 30 s | scheduling | what blocked or preempted the main thread |
| `power` | 10 min | energy by subsystem | a screen left alone, animated skins |
| `memory` | 10 min | allocations | growth over a long walk |

**Keep a SwiftUI recording to one action.** Instruments works through every
update's causes after the recording ends, on one core, and the work grows much
faster than the recording does: 5 s of scrolling saves in two minutes, 8 s of
logging a dose in three, and 25 s of a launch had not saved after 20.
`record` ends a recorder that is still saving after five minutes and says so.
Walk the app under `walk`, read which screen kept the main thread busy, and
put that one action under `swiftui`.

**Reading a stall.** `xctrace triage` folds system frames into the app frame
above them, so a stall whose stack ends at `App.main()` was spent inside the
system: the report prints, under each stall, the `xctrace show` command that
gives its whole stack. Take stall lengths from a `walk` recording; under
`swiftui` they include the instrument's own cost. A phone with an assistive
feature or UI Automation switched on loads the accessibility runtime into the
app, and its work is in the recording too: each string drawn into a graphics
context queues a main-thread block (`AXUIContextDrawingAnnotation`).

**Launched or attached.** `record` launches the app unless `--attach` is given,
ending the running one first, so a launch recording starts from no process. A
recorder ends the app it launched when it stops; `--attach` opens the app
again when it finds none. A SwiftUI recording that attached names only the
views made after it attached, and the report reads the others' names out of
the update's own description. An attached recording has no `screen` mark
until the screen changes.

### What to record

One recording per line; the name is the trace's. Do nothing on the phone
between the command and the ping.

| Recording | Profile | On the phone |
|---|---|---|
| `launch-1` … `launch-3` | `launch` | Nothing: the app launches and sits. The first launch after `build` or an import pays the passes the next ones skip, so three. |
| `launch-reboot` | `launch` | The same, as the first launch after restarting the phone and unlocking it. |
| `journal` | `walk --limit 60s` | Scroll to the bottom of each grouping (Days, Grouped, Timeline) and back; open an entry, a session; return. |
| `logging` | `walk --attach --limit 60s` | Quick log one dose with a search, then another; redose; edit an amount; delete one. |
| `insights` | `walk --attach --limit 90s` | Open each insight; on each, every range from 7D to All. |
| `tools` | `walk --attach --limit 90s` | Interactions with a pair, Half-Life, Steady State, the Pharmacology Table, Receptor Search, Inventory, Injection Levels. |
| `library` | `walk --attach --limit 60s` | Search three substances letter by letter; open each page and scroll it to the end; a Library category. |
| `resume` | `walk --attach --limit 45s` | Home, wait, back into the app; another app and back; Settings, Skins, the Diary. |
| `idle` | `walk --attach --limit 60s` | Leave each main screen alone for 15 s, hands off. A still screen that keeps the main thread busy is redrawing for nothing. |
| `scroll`, `tabs`, `quicklog` | `swiftui --attach` | One action each: scroll the Journal; switch tabs; open quick log, search, log (`--limit 8s`). |
| `data` | `data --attach` | Export the journal; make a backup; import a file into a profile made for it. |
| `tasks` | `tasks --attach` | The same writes as `logging`, to read what the main actor waited on. |
| `skins` | `power --attach` | An animated skin on the Journal for a minute, then the plain one. |

A generated journal (`run.py --fixture stress --flows export-import --no-trace`
leaves `app/export.json` in the run's folder) goes into a second profile made
for it, which never syncs, and is deleted with that profile afterwards. Its
dates are laid out from the day it was generated, so generate it on the day.

## Android

The Android app compiles the Swift source in its release configuration, which
has no DEBUG hooks, so `--platform android` measures from outside the process
over `adb`: three cold starts (`am start -W -S`), then per flow
(`journal-scroll`, `tab-storm`, `library-search`, `reversed-flings`, driven by
`adb shell input`) the frames from `dumpsys gfxinfo framestats`, main-thread CPU
from `/proc`, and PSS; `--simpleperf` restarts adbd as root and adds
`simpleperf record -g` stacks. Every flow brings the app to the front first,
and a process that changed between flows is a `crash` finding. It drives
whatever store the app holds; `--android-store <file>` installs one first
(rooted emulator, `su 0`; the replaced files are moved aside, not deleted).
Measure a release APK re-signed with the debug key, on a headless emulator
(`-no-window -gpu host`), with no build or simulator running on the host:

```bash
emulator -avd piru-spike -no-window -gpu host -no-audio -no-boot-anim -read-only -no-snapshot-save &
pipeline/perf/run.py --platform android --apk app-release-debugsigned.apk --android-store large-4000.store --simpleperf
```

### On a phone

A published release is neither profileable nor open to `run-as`, and an unrooted
phone has no `su`. Two measuring builds of the release configuration cover it,
selected by `PIRU_PROFILE` at packaging (`android/app/Android/app/build.gradle.kts`,
`src/profile/AndroidManifest.xml`); unset, the build is the release, and
`package-apk.sh` refuses to sign either with the release key:

- `PIRU_PROFILE=profileable` adds `<profileable android:shell="true"/>`, so
  `simpleperf record --app` attaches from the shell;
- `PIRU_PROFILE=debuggable` also makes the APK debuggable, which `run-as` needs
  to put a store in place.

```bash
export PIRU_CONFIG=release PIRU_UNSIGNED=1
PIRU_PROFILE=debuggable android/tools/package-apk.sh    # sign both with ~/.android/debug.keystore
PIRU_PROFILE=profileable android/tools/package-apk.sh
adb install --user 0 piru-debuggable.apk                # launch once, then the store:
pipeline/perf/run.py --platform android --android-store large-4000.store --flows insights   # places it through run-as
adb install -r --user 0 piru-profileable.apk            # same key, so the journal stays
pipeline/perf/run.py --platform android --simpleperf --flows all
```

A debuggable app runs its Kotlin without ART's optimizations: measure only the
profileable one. The phone set of flows adds `journal-days`, `journal-timeline`,
`quicklog` (four opens, then one dose from a favorite), `insights`,
`tolerance`, `substance-page` and `session`; their navigation taps by label
through `uiautomator`, which costs the app a little accessibility work inside
`quicklog` and `session`. Uninstall the measuring build afterwards: the store
goes with it.

The frame time is `FrameCompleted − IntendedVsync` per frame; on an emulator
starved by host load every frame reads slow, so compare Android runs only
against Android runs taken on the same idle host.
