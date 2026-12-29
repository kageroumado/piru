# Working on Piru for Android

@README.md

## Gotchas

- **A control `droid tree` lists twice is composed twice.** Two live copies bound to one
  `@FocusState` take focus from each other every frame, and the screen recomposes without
  pause. Count the copies before profiling a lag; vendor patch 0006 is why `.shadow` no longer
  makes them.
- **Visited tabs stay composed** (vendor patch 0007): only the selected one is placed, and
  `onAppear`, `onDisappear`, `.task`, focus, alerts and confirmation dialogs follow which tab is
  shown. A `.sheet` in tab content still opens while its tab is hidden, so a sheet that can be
  raised by something finishing in the background belongs on the root `AppNavigator` stack.
- **`.equatable()` skips nothing on Android.** SkipUI's `EquatableView` evaluates its content
  every time the view around it is evaluated — its own `Evaluate` is the content's — so the
  timeline's hundreds of day slices were rebuilt on every evaluation of the list around them:
  a tab switch, a navigation push, the clock's five-minute tick. The `substitutions.txt` rule
  sends the timeline's day slices to `androidEquatableGated()`
  (`Android/SwiftUI/Equatable+Android.swift`), which keeps the evaluated content while the
  value it compares holds. The kept content is not re-evaluated while the comparison holds,
  so every environment value the gated view reads has to be in the comparison: one left out
  is one the view keeps showing after it changed. The gate lists the timeline's — the record
  open beside the list, whether records open beside it, the color scheme and the hour
  pills' scaled text size — and a new environment read in a gated view means adding it there.
- **`package-apk.sh` does not restage.** A template, stand-in or `symbols.tsv` change needs
  `build-app.sh`, or at least `python3 android/tools/stage.py`.
- **Upstream edits go through patches.** Edit the file in `Piru/` or `Shared/`, run
  `mkpatch.py`, then `git checkout --` the paths. To revise a patch, `git apply` it, edit,
  rewrite it with its line-1 reason, and revert.
- **The dependency graph is locked** by `android/app/Package.resolved`, vendored clones included
  (their commits are deterministic). After changing a vendor patch or a dependency, build, then
  copy `$PIRU_ANDROID_STAGE/Package.resolved` back over it and commit both together. The build
  that follows a vendor patch resolves again and moves unvendored packages to newer releases
  (skip-lib, skip-unit): keep their pins, change only the vendored revisions in the committed
  file (by hand, in SwiftPM's own formatting), and build once more against it.
- **A vendor patch can leave its Kotlin stale.** skipstone does not re-transpile a dependency
  whose checkout moved, and phase 1 stops before reaching it. After changing a skip-ui or
  skip-fuse-ui patch, run phase 1 for that target (`swift build --triple arm64-apple-ios …
  --target SkipUI` in the stage) and check the patch reached
  `.build/plugins/outputs/<package>/…/*.kt` before packaging.
- **A newly vendored package needs its pin rewritten.** `stage.py` copies the committed lock into
  the stage on every run and drops a vendored package's pin only on a run where its patches
  changed. A pin still naming the upstream release resolves through the mirror to that
  revision, which the vendored clone also holds, so the next build checks out the release
  without its patches. Check `.build/checkouts/<package>` for the patch after the build, and
  commit the package's new revision in `Package.resolved` in the same change that adds it to
  `VENDORED` (`git rev-parse HEAD` in `$PIRU_ANDROID_STAGE/Vendor/<package>` names it once
  `stage.py` has run).
- **Every catalog string finds its language in one place**: `Locale.localeSearchTags` in
  skip-foundation, through `Bundle.localizedBundle`. SwiftUI `Text`, `String(localized:)`,
  `NSLocalizedString`, plurals and notification text all pass through it. Never pin
  skip-foundation below 1.5.2: older releases send a Traditional Chinese phone to zh-Hans.
  Dates, substance names and Android's own `strings.xml` do not pass through it, so those
  reading right says nothing about the catalog.
- **The lock holds only at the path it was made in.** `Package.resolved`'s `originHash` covers
  the staged manifest, which names `android/Compat` by absolute path; from another checkout
  path SwiftPM treats the file as stale, re-resolves, and moves unvendored packages
  (skip-android-bridge, skip-lib) to newer releases. After a build, diff
  `$PIRU_ANDROID_STAGE/Package.resolved` against the committed one: only vendored revisions
  may differ.
- **Gradle can keep Kotlin from an older transpile.** After a vendor patch or a dependency moves
  a package, `package-apk.sh` may fail in a module the patch never touched (unresolved
  references in `SkipFoundation`), or in the moved module's one changed file with an error that
  is not in the source: the incremental compiler recompiles that file alone against the old
  state (skip-model 1.8.1: "Cannot access 'class SubjectHelper': it is internal in file").
  Trash that module's `build/` under
  `$PIRU_ANDROID_STAGE/.build/plugins/outputs/<package>/…/skipstone/<Module>/` and package again.
  The `$PIRU_STAGE_OUTPUTS/Piru/destination/skipstone/<Module>` entries are symlinks to those folders, so
  trashing one removes only the link.
- **Keep `/* SKIP @bridge */` a block comment.** skipstone drops a declaration whose marker
  became `/** */` or `//`; `android/.swiftformat` turns off the rules that would do that.
  Inside a worktree, format with `swiftformat --config .swiftformat` plus the options in
  `android/.swiftformat`, because the repository's config excludes `.claude`.
- **Typing on a slow emulator.** `droid type` drops characters while the app re-renders;
  send one character per `adb shell input text`, with a pause between.
- **Launcher cache.** The launcher caches the icon per `versionCode`. Never
  `pm clear com.google.android.apps.nexuslauncher`: it leaves a black home screen until a
  reboot.
- **Temporary probes.** `Logger(subsystem: "probe", …).error(...)` in an uncommitted upstream
  edit, then grep `adb logcat -d` for `PROBE`.
