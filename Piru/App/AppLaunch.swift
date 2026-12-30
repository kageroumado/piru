import Foundation
import SwiftData
#if os(iOS)
    import UIKit
#endif

/// The launch and lifecycle policy every host runs: recovering and opening the
/// journal store, the passes and migrations after the first frame, and what a
/// return to the foreground or a move to the background does.
///
/// `PiruApp` (iOS, macOS) and the Android host both call these, in this order:
///
/// 1. ``openStore()`` once, as soon as the journal's files can be read
///    (``ProtectedData``) and before any view reads the store;
/// 2. ``finishLaunching(container:hooks:)`` from the root view's `.task`;
/// 3. ``becameActive(container:)`` on every return to the foreground;
/// 4. ``enteredBackground(container:)`` on every move to the background.
///
/// A host adds only what its platform owns (widgets, Live Activities, the watch,
/// background tasks, HealthKit, StoreKit, TipKit), around these calls or through
/// ``Hooks``, so this file compiles without those frameworks.
enum AppLaunch {
    /// Platform work ``finishLaunching(container:hooks:)`` runs at fixed points.
    struct Hooks {
        /// Runs once the launch is counted and whether any dose was ever logged
        /// is known, before the migrations. iOS configures TipKit here.
        var engagementKnown: (_ hasLoggedDose: Bool) -> Void = { _ in }
        /// Runs after the migrations and the reminder sync, before the DEBUG
        /// fixtures. iOS refreshes the HealthKit body weight here.
        var passesFinished: () -> Void = {}
    }

    // MARK: - Before the first frame

    /// Recover and open the active profile's store, and bind every
    /// store-backed singleton to it. An open failure runs the app on an
    /// in-memory store and flags ``StoreLaunchState``; see
    /// ``StoreRecovery/openContainer(at:)``. A store that is merely still
    /// encrypted, before the first unlock after a restart, is no open failure:
    /// the host waits for ``ProtectedData`` before calling this.
    @discardableResult
    static func openStore() -> ModelContainer {
        // The owner's store is recovered BEFORE it opens: if it is empty or
        // absent but a backed-up store holds the user's data, that is
        // restored (backing up the empty store first; never deleting). This
        // covers the widget-creates-empty-store race. Another profile's store
        // just opens. See ProfileDirectory and StoreRecovery.
        // With Every Launch on, this launch opens the decoy journal.
        let opening = Signposts.begin("openStore")
        defer { opening.end() }
        DecoyJournal.shared.prepareLaunch()
        let container = ProfileDirectory.shared.openActiveStore()

        // Before any view reads the profile, the tolerance cache, custom
        // substances and units, or the notification choices the schedulers
        // gate on. Each binding's one-time migrations run here too.
        StoreBinding.bindAll(to: container)
        // Point `Skin.current` at the observable store so the semantic-color
        // shorthands in Shared/ follow a skin change, not a UserDefaults snapshot.
        SkinStore.activate()
        KaleidoscopeTint.activate()

        // Automatic lightweight migration fills the SAME UUID into every
        // pre-existing row when it adds a synced id (the default expression is
        // evaluated once) — uniquify before any UI reads. Idempotent; gated so
        // the fetches run once per build and arrival: a new row the app writes
        // gets its own id.
        LaunchPassGate.run("duplicateEntryIDs", after: .arrivals, container: container) {
            StoreRecovery.backfillDuplicateEntryIDs(container: container)
        }

        PrivacyEffects.install()
        // The journal files carry their device-backup flag and their file
        // protection from the first open, a paired person's opened later too.
        BackupManager.shared.deviceBackups.refreshExclusion()
        ProfileDirectory.storeOpened = { BackupManager.shared.deviceBackups.refreshExclusion() }
        // A deletion marks the public links it reaches in its own save, from whichever path it
        // comes: a screen, the watch, an intent, a background launch.
        ProfileDirectory.journalOpened = { PublicShareService.shared.watch($0) }
        if ProfileDirectory.shared.lens == .real, let opened = ProfileDirectory.shared.openedActiveContainer {
            PublicShareService.shared.watch(opened.mainContext)
        }
        PrivacyEffects.applySeal()

        // Register every notification category once, here — not as a side
        // effect of whichever type happens to schedule first.
        DoseNotificationManager.registerCategories()

        return container
    }

    /// A profile switch opened `container`: the passes a launch runs over a
    /// store, for this one, since it may never have been opened in this
    /// process (or ever). Every pass is idempotent or gated per profile. A
    /// linked profile's store is the sharer's mirror, so it takes only the
    /// passes ``openPasses(linkedProfile:)`` leaves it.
    static func profileOpened(container: ModelContainer, directory: ProfileDirectory = .shared) async {
        BackupManager.shared.deviceBackups.refreshExclusion()
        PrivacyEffects.applySeal()
        for pass in openPasses(linkedProfile: directory.activeLinkedPerson != nil) {
            await run(pass, container: container)
        }
        followPublicLinks()
    }

    /// Whether the journal's public links are followed: set once a journal has had its passes.
    /// Coming forward before then leaves them to the launch, so no link is read from a store
    /// still being migrated.
    private static var followsPublicLinks = false

    /// Brings the links that follow a live session up to date and asks again for the link
    /// deletions a server has not confirmed (``PublicShareAutoUpdater/follow()``).
    private static func followPublicLinks() {
        followsPublicLinks = true
        PublicShareAutoUpdater.shared.follow()
    }

    /// What runs over a store as it opens, in order. Each pass is run by
    /// ``run(_:container:)`` alone, so a linked profile skips every one that
    /// writes.
    enum OpenPass: CaseIterable {
        /// Uniquify the duplicate entry ids an old lightweight migration left.
        case duplicateEntryIDs
        /// Bring the stored default substance colors in line with the catalog.
        case substanceColorRefresh
        /// Mint color rows for substances that arrived without one.
        case substanceColorMint
        /// Backfill sessions, break up overlong ones, place legacy summaries.
        case sessions
        /// The PSID, curated-identity and ester identity backfills.
        case identityBackfills
        /// Restore the active session and its Live Activity.
        case sessionRecovery
        /// Fold duplicate inventory items and replay stock.
        case inventory
        /// Start sync over the owner's journal, or stop it.
        case sync
        /// Roll the med reminder horizon forward.
        case medReminders

        /// Whether the pass writes the store it runs over, or acts on the
        /// journal on screen (a Live Activity, reminders): what a linked
        /// profile, whose rows are the sharer's, must never take.
        var writesJournal: Bool {
            switch self {
            case .duplicateEntryIDs, .substanceColorRefresh, .substanceColorMint, .sessions, .identityBackfills,
                 .sessionRecovery, .inventory, .medReminders:
                true
            case .sync:
                false
            }
        }

        /// The passes ``runStorePasses(container:)`` runs at launch, after the
        /// color passes and before sync.
        static let store: [OpenPass] = [.sessions, .identityBackfills, .sessionRecovery, .inventory]
    }

    /// The passes a store takes as it opens. A linked profile takes sync
    /// alone, which runs over the owner's journal.
    static func openPasses(linkedProfile: Bool) -> [OpenPass] {
        linkedProfile ? OpenPass.allCases.filter { !$0.writesJournal } : OpenPass.allCases
    }

    private static func run(_ pass: OpenPass, container: ModelContainer) async {
        switch pass {
        case .duplicateEntryIDs:
            LaunchPassGate.run("duplicateEntryIDs", after: .arrivals, container: container) {
                StoreRecovery.backfillDuplicateEntryIDs(container: container)
            }
        case .substanceColorRefresh:
            SubstanceColorStore.refreshDefaults(in: container.mainContext)
        case .substanceColorMint:
            await mintSubstanceColors(container: container)
        case .sessions:
            runSessionPasses(container: container)
        case .identityBackfills:
            runIdentityBackfills(container: container)
        case .sessionRecovery:
            // Restore the active session (accessory pill, Active Now card, Live
            // Activity) after the process was killed, once sessions are populated.
            ActiveSessionManager.shared.recoverSession(container: container)
            // A launch that recovers nothing changes no tracked dose, and the
            // file an earlier launch wrote may still hold a session.
            TimelineWidgetCacheWriter.shared.sync()
        case .inventory:
            runInventoryPasses(container: container)
        case .sync:
            await startSync(container: container)
        case .medReminders:
            await DoseNotificationManager.syncMedRemindersIfNeeded(container: container)
        }
    }

    // MARK: - After the first frame

    /// The launch passes: warm the substance catalog, count the launch, run the
    /// store's migrations and backfills, restore the active session, and roll
    /// the reminder horizon forward. Call once from the root view's `.task`.
    static func finishLaunching(container: ModelContainer, hooks: Hooks = Hooks()) async {
        let passes = Signposts.begin("finishLaunching")
        defer { passes.end() }
        AppNavigator.shared.markScreen()
        await AppLockStore.shared.reconcile()
        await DecoyJournal.shared.reconcile()
        // Sealed, on a locked phone: there is no journal to run a pass over.
        // They run from ``becameActive(container:)`` once it opens.
        guard !StoreLaunchState.shared.sealedUntilUnlock else {
            await SubstanceStore.loaded()
            // The notification center needs no store: what the decoy journal
            // hides, and what Hide Details hides, is hidden on this launch too.
            PrivacyEffects.reconcileNotifications()
            return
        }
        // After a device restore the journal comes back from the sealed
        // backup, before any pass reads it.
        await BackupManager.shared.restoreAfterDeviceRestoreIfNeeded(container: container)
        // Open the store and await its batch catalog: everything below (session
        // backfill's per-dose duration resolve, the PSID backfill, demo seeding)
        // resolves substances, and a resolve against a cold batch builds it
        // synchronously on the main actor.
        await SubstanceStore.loaded()
        Signposts.event("catalogWarm")
        // Building the product-med map publishes its mirror, which the widgets
        // and the off-main adherence scans read.
        _ = CustomSubstanceStore.shared.productMeds
        // Publish every substance's class color, bring the stored default rows
        // in line with it, and mint rows for substances that arrived without
        // one (sync, imports, the widget's Take button).
        SubstanceColorStore.installCatalogTints()
        SubstanceColorStore.refreshDefaults(in: container.mainContext)
        Task(name: "Mint substance color rows") {
            await mintSubstanceColors(container: container)
        }
        // First-run nudge sequencing: bump the launch counter and record whether a dose
        // has ever been logged, so the tips ladder (log a dose → where settings live) and
        // the Discord invite only surface once the user is genuinely engaged.
        Defaults[.appLaunchCount] += 1
        #if !os(Android)
            ReviewPrompt.recordFirstLaunch()
        #endif
        let hasDose = ((try? container.mainContext.fetchCount(FetchDescriptor<DoseEntry>())) ?? 0) > 0
        hooks.engagementKnown(hasDose)
        // Warm the search-history store (opens its App Group suite + decodes the
        // recent list) at launch so the first Search-tab open doesn't pay the
        // cold first-touch on its hot path.
        _ = SearchHistoryStore.shared.recent

        await runStorePasses(container: container)
        Signposts.event("storePassesDone")
        // Sync starts before the waits below: the reminder pass can wait on notification
        // permission until onboarding is done.
        await startSync(container: container)
        // A share whose end passed while Piru was closed: the sweep from coming forward ran
        // before sync could read it, so sweep again now that it can.
        ShareLimitSweeper.refresh()
        followPublicLinks()

        // Roll the routine follow-up horizon forward (they're materialized as
        // one-shots over a few days) and drop today's re-asks for routines
        // already logged.
        await DoseNotificationManager.syncMedRemindersIfNeeded(container: container)
        await syncOtherProfilesReminders()
        await DecoyJournal.shared.finishLaunch()
        // Whatever is pending or delivered matches Hide Details as it stands.
        PrivacyEffects.reconcileNotifications()
        // Shared items' stock follows every profile's dose log from here on.
        SharedInventory.shared.start()
        hooks.passesFinished()
        #if DEBUG
            runDebugFixtures(container: container)
        #endif
    }

    /// The migrations, backfills and cache warm-ups over the journal, in the
    /// order they depend on each other. Needs the substance catalog warm.
    private static func runStorePasses(container: ModelContainer) async {
        for pass in OpenPass.store {
            await run(pass, container: container)
        }
    }

    private static func runSessionPasses(container: ModelContainer) {
        // Backfill sessions for any pre-session-model history. Idempotent
        // and failure-isolated (only sets the optional relationship).
        SessionService.ensureSessionsPopulated(in: container.mainContext)
        // One-time: break up sessions spanning a day or more into the
        // sessions their rest gaps make.
        SessionService.repairOverlongSessions(in: container.mainContext)
        // Sessions someone was marked in before marking gave them a shared
        // experience: without one, the other person's session never shows.
        SessionAudience.giveMarkedSessionsExperiences(in: container.mainContext)
        // Give every pre-notes summary its place on the session
        // timeline (additive; idempotent). Gated: the app writes a
        // summary with its note, so the walk over every session with a
        // summary only finds work in rows that arrived from elsewhere.
        LaunchPassGate.run("sessionNoteSummaries", after: .arrivals, container: container) {
            SessionNoteService.migrateLegacySummaries(in: container.mainContext)
        }
    }

    private static func runIdentityBackfills(container: ModelContainer) {
        // One-time: remap every logged dose onto its stable PSID identity
        // (substanceUID + displayNameSnapshot). Backup-first, additive,
        // never-drop, guarded once (see PSIDBackfillMigration). Runs
        // post-launch, off the critical path; the batch cache was awaited
        // warm above. Gated on what resolves a name: the stragglers left
        // are names no resolver knows until the catalog or the custom
        // substances change, and a fetch of them finds nothing new.
        let context = container.mainContext
        let pendingDoses = PSIDBackfillMigration.gateInput(in: context)
        if pendingDoses[0] != 0 {
            LaunchPassGate.run("psidDoseBackfill", after: .identity(pending: pendingDoses), container: container) {
                PSIDBackfillMigration.runIfNeeded(container: container)
            }
        }
        // Same identity onto the curated rows (recents, favorites,
        // daily meds), so they key on substance identity instead of a
        // name — additive, never-drop, guarded once. See D.2.3.
        let pendingCurated = CuratedIdentityBackfillMigration.gateInput(in: context)
        if pendingCurated.dropLast().contains(where: { $0 != 0 }) {
            LaunchPassGate.run("psidCuratedBackfill", after: .identity(pending: pendingCurated), container: container) {
                CuratedIdentityBackfillMigration.runIfNeeded(container: container)
            }
        }
        backfillEsterIdentity(container: container)
    }

    /// Mints a color row for every logged, stocked or scheduled substance
    /// without one. The app's own writes mint as they write (``NamedRowWrite``),
    /// so the scan only finds work in rows that arrived from elsewhere.
    static func mintSubstanceColors(container: ModelContainer, defaults: UserDefaults = .standard) async {
        await LaunchPassGate.runAsync("substanceColorMint", after: .arrivals, container: container, defaults: defaults) {
            await SubstanceColorStore.mintMissingRows(container: container, defaults: SubstanceColorStore.backgroundDefaults)
        }
    }

    /// Reclassifies rows typed as an ester name ("Estradiol Valerate") onto the
    /// base substance and its ester facet, so they title, feed the Injection
    /// Levels tool, and dedup like a picker-logged ester. Snapshot-first for dose
    /// history (``EsterIdentityBackfillMigration``). The app's own writes stamp
    /// the identity as they write (``NamedRowWrite``), so the scan of every
    /// `saltForm == nil` row only finds work in rows that arrived from elsewhere.
    static func backfillEsterIdentity(container: ModelContainer, defaults: UserDefaults = .standard) {
        LaunchPassGate.run("esterIdentityBackfill", after: .arrivals, container: container, defaults: defaults) {
            EsterIdentityBackfillMigration.runIfNeeded(container: container, defaults: defaults)
        }
    }

    private static func runInventoryPasses(container: ModelContainer) {
        // One-time: fold inventory items that share a substance
        // identity (two scanned boxes, an alias and its canonical
        // name) into one, before the recompute below replays the
        // survivors. `create` enforces the identity at the write,
        // so this only finds work in rows that arrived from elsewhere
        // or a rename onto a name already stocked.
        LaunchPassGate.run("inventoryIdentityMerge", after: .arrivals, container: container) {
            for id in InventoryService.mergeDuplicateItems(in: container.mainContext) {
                DoseNotificationManager.cancelInventoryLowStock(itemID: id)
            }
        }
        // Warm the inventory caches so badges/widget read fresh
        // numbers on first paint. Stock edits recompute their own item
        // as they save, so only a dose-log change can leave a stale
        // quantity behind; the gate skips the replay otherwise.
        LaunchPassGate.run("inventoryRecompute", after: .doseLog, container: container) {
            InventoryService.recomputeAll(in: container.mainContext)
        }
    }

    #if DEBUG
        /// Launch-argument fixtures for development and UI capture.
        private static func runDebugFixtures(container: ModelContainer) {
            // `-piruPerf <dir>` is a pipeline/perf run: it seeds its own
            // fixture (PerfFixtures) and drives its own flows (PerfTour).
            #if !os(Android)
                if PerfTour.isRequested {
                    PerfTour.start(container: container)
                    return
                }
            #endif
            // A `-piruImportFile <path>` launch wipes + imports an
            // exported JSON; a `-piruPersona <name>` launch wipes +
            // reseeds a user archetype for UI-state testing;
            // otherwise an empty store fills with the "week"
            // persona (`-piruNoDemoData` suppresses that).
            if !DemoData.insertImportFileData(container: container),
               !DemoData.insertPersonaData(container: container) {
                DemoData.insertDefaultData(container: container)
            }
            // `-piruScanFixture <name>` opens Tools ▸ Identify a Box
            // with a canned reading resolved (ScanFixtures).
            // Warm the batch cache first: the Tools tab's cards
            // resolve substances on render, and a cold cache
            // asserts in DEBUG.
            if ScanFixtures.isRequested {
                Task {
                    // Source prefs load after launch and republish
                    // the cache; wait them out, then warm it.
                    try? await Task.sleep(for: .seconds(1))
                    await SubstanceStore.loaded()
                    AppNavigator.shared.open(.tool(.identify), home: .tools)
                }
            }
            // `-piruSpreadsheetFile <path>` opens the spreadsheet import
            // with that file read (SpreadsheetImportModel).
            if SpreadsheetImportModel.debugPreloadPath != nil {
                Task(name: "Spreadsheet import fixture") {
                    try? await Task.sleep(for: .seconds(1))
                    await SubstanceStore.loaded()
                    AppNavigator.shared.present(.spreadsheetImport)
                }
            }
            // `-piruScreenshots <dir>` walks every screen for
            // pipeline/screenshots.py to capture (ScreenshotTour).
            if ScreenshotTour.isRequested {
                Task(name: "Screenshot tour") {
                    await ScreenshotTour.run(container: container)
                }
            }
        }
    #endif

    // MARK: - Lifecycle

    /// A return to the foreground: re-derive the inventory caches and roll the
    /// reminder horizon, so doses logged from the widget or other surfaces
    /// while away are reflected and a crossed threshold can notify.
    static func becameActive(container: ModelContainer) {
        // A launch on a locked phone ran on the sealed stand-in; the phone is
        // unlocked now, so the journal opens. The passes below run on it.
        if StoreLaunchState.shared.sealedUntilUnlock {
            Task(name: "Open journal after unlock") { await PrivacyEffects.protectedDataBecameAvailable() }
            return
        }
        // A linked profile's store is the sharer's mirror: no pass writes it.
        let linked = ProfileDirectory.shared.activeLinkedPerson != nil
        // The gate shares its name with the launch pass, so the first
        // activation after a launch that already replayed the log is skipped,
        // and a later one replays only when the dose count or generation moved.
        if !linked {
            // The replay resolves every substance the log names, and a scene
            // becomes active before the launch has awaited the batch prefill:
            // reaching the cold arm of `SubstanceStore.all` here builds the
            // whole catalog on the main actor (and asserts in DEBUG). Wait for
            // the prefill, then run the pass.
            Task(name: "Inventory recompute") {
                await SubstanceStore.loaded()
                LaunchPassGate.run("inventoryRecompute", after: .doseLog, container: container) {
                    InventoryService.recomputeAll(in: container.mainContext)
                }
            }
        }
        // SQLite made its sidecar files again while away; they get the flag.
        BackupManager.shared.deviceBackups.refreshExclusion()
        if !linked, BackupManager.shared.pendingRestore == .waitingForKey {
            Task(name: "Retry restore after device restore") {
                await BackupManager.shared.restoreAfterDeviceRestoreIfNeeded(container: container)
            }
        }
        // What the journal's other devices sent while away, and another try at a sync start that
        // failed.
        if SyncCoordinator.isConfigured {
            Task(name: "Sync on return") { await SyncCoordinator.shared.resume() }
        }
        // Reminders to check on the people in a shared session follow every journal from here on.
        FriendCheckInScheduler.follow()
        // Shares set to end by themselves whose time passed while away end now.
        ShareLimitSweeper.refresh()
        if followsPublicLinks { followPublicLinks() }
        // Same horizon-roll as launch: doses logged from other surfaces while
        // away may have satisfied a routine. The sync resolves med names, so it
        // waits for the substance cache — a fast relaunch can reach here before
        // the launch task has warmed it, and a cold `SubstanceStore.all`
        // asserts in DEBUG.
        Task(name: "Sync med reminders") {
            await SubstanceStore.loaded()
            if !linked {
                await DoseNotificationManager.syncMedRemindersIfNeeded(container: container)
            }
            await syncOtherProfilesReminders()
            PrivacyEffects.reconcileNotifications()
            ShareInbox.shared.openHeld()
            await SharedInventory.shared.refresh()
        }
    }

    /// Roll every other profile's med reminders forward too, each in its own
    /// store and under its own identifiers, so a person's reminders keep
    /// firing while someone else's journal is open. The owner's roll forward
    /// here too while a linked profile is on screen.
    static func syncOtherProfilesReminders(directory: ProfileDirectory = .shared) async {
        guard directory.hasMultipleProfiles || directory.activeLinkedPerson != nil else { return }
        for profile in directory.profiles where profile.id != directory.activeProfileID {
            // A journal nobody has opened holds no meds; leave its file uncreated.
            guard FileManager.default.fileExists(atPath: directory.storeURL(for: profile).path),
                  let container = directory.container(for: profile.id, writable: true) else { continue }
            await ProfileScope.$pinned.withValue(profile.id) {
                await DoseNotificationManager.syncMedRemindersIfNeeded(container: container)
            }
        }
    }

    /// A move to the background: seals every journal and sync file first, then runs the pre-background
    /// sync pass and automatic encrypted backup (while GRDB is resumed) and seals again to cover the
    /// SQLite WAL/SHM sidecars those passes wrote. The upload to the user's backup server comes after
    /// that seal: it can outlast the time iOS gives.
    static func enteredBackground(container: ModelContainer) async {
        // Before the seal: Combine Repeated Entries and the body weight change
        // what the Live Timeline widget draws without changing a tracked dose.
        TimelineWidgetCacheWriter.shared.sync()
        await PrivacyEffects.applySealNow()
        // A journal sealed shut has nothing to back up from, or to sync.
        guard !StoreLaunchState.shared.sealedUntilUnlock else { return }
        if SyncCoordinator.isConfigured {
            await DatabaseSuspension.withResumed {
                await SyncCoordinator.shared.passBeforeBackground()
            }
            // What the pass wrote is sealed before anything else runs. Setting protection reads no
            // journal page.
            await PrivacyEffects.applySealNow()
        }
        // A sync pass that outlasted the lock finds the sealed journal's key gone, and the backup's
        // read of it would stop the app (StoreSeal.isShutNow); it runs at the next move instead.
        guard !StoreSeal.isShutNow else { return }
        await BackupManager.shared.runAutomaticBackup(context: container.mainContext) {
            await PrivacyEffects.applySealNow()
        }
    }

    // MARK: - Sync

    /// A push woke the app because something arrived for this device. Runs a single background
    /// sync pass with GRDB resumed and without starting foreground polling or long-polling loops.
    /// Answers whether any sync data changed.
    static func syncWoken(container: ModelContainer) async -> Bool {
        guard SyncCoordinator.isConfigured,
              !StoreLaunchState.shared.sealedUntilUnlock,
              !StoreLaunchState.shared.storeUnavailable,
              !container.isLaunchFallback
        else { return false }
        #if os(iOS)
            if PrivacySettings.sealsWhenLocked(),
               !UIApplication.shared.isProtectedDataAvailable || !StoreSeal.canRead(StoreRecovery.ownerStoreURL()) {
                return false
            }
        #endif
        let directory = ProfileDirectory.shared
        guard directory.syncsOwnerJournal,
              let journal = syncedJournal(opened: container, directory: directory), !journal.isLaunchFallback
        else { return false }
        let stateDirectory = directory.containerURL.appending(path: "Sync")
        return await DatabaseSuspension.withResumed {
            // A launch into the background runs no launch passes, and a merge resolves substances
            // (the active session's recovery among them) against the catalog.
            await SubstanceStore.loaded()
            return await SyncCoordinator.shared.runBackgroundPushPass(
                container: journal, eligible: true, stateDirectory: stateDirectory,
            )
        }
    }

    /// Starts sync over the owner's real journal while the owner's profile or a linked profile is
    /// on screen and that journal is open, healthy (never the empty in-memory launch fallback),
    /// and unsealed, and stops it otherwise. With a linked profile on screen `container` is the
    /// sharer's mirror, and sync runs over the owner's store all the same.
    static func startSync(container: ModelContainer, directory: ProfileDirectory = .shared) async {
        guard SyncCoordinator.isConfigured else { return }
        let journal = syncedJournal(opened: container, directory: directory)
        let readable = directory.lens == .real
            && !StoreLaunchState.shared.sealedUntilUnlock && !StoreLaunchState.shared.storeUnavailable
        let eligible = readable && directory.syncsOwnerJournal && journal.map { !$0.isLaunchFallback } ?? false
        // Ineligible, the container only records the request: sync stops.
        await SyncCoordinator.shared.start(
            container: journal ?? container, eligible: eligible, stateDirectory: directory.containerURL.appending(path: "Sync"),
            keepsRecords: readable,
        )
    }

    /// The store sync runs over when `opened` is the store on screen: `opened` itself, or the
    /// owner's while a linked profile shows. Never the mirror.
    static func syncedJournal(opened: ModelContainer, directory: ProfileDirectory = .shared) -> ModelContainer? {
        directory.activeLinkedPerson == nil ? opened : directory.syncContainer
    }
}
