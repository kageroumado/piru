import Foundation
import os
import SwiftData
import WidgetKit

private enum Limits {
    /// How many commits ``DoseLogService/dosesTouched(since:)`` can look back over.
    static let touchHistory = 64
}

/// The single choke point for **mutating the dose log**, and the one place a "the dose log changed"
/// signal is emitted. Derived caches (the tolerance engine) subscribe via ``changeStream()`` and refresh
/// in the background, so no user-interactive path ever triggers a heavy recompute.
///
/// ## Why a service, not a notification
/// SwiftData exposes no public save notification, and the dose-write paths are scattered (quick-log
/// tray, entry form, daily-dose log, edits and deletes, import, the Watch receiver). Routing them
/// through one type makes the change signal impossible to forget. The watch is phone-authoritative:
/// its doses arrive over WatchConnectivity and the phone inserts
/// them here, so this stays the sole writer and SwiftData History (a cross-process tool) isn't needed.
///
/// ## Canonical vs. batch
/// ``log(_:in:recentEntries:)`` is the canonical single-dose pipeline (insert → session assignment →
/// save → harm-reduction notifications → check-ins → signal) for callers that log exactly one dose
/// (the entry form path, the Watch receiver). ``logBatch(_:colors:in:beforeSave:deferredBookkeeping:)``
/// is the batch entry point: many inserts behind one `save()` for frame-budget reasons (the quick-log
/// tray, both daily-med surfaces, the intents), with site-specific mutations riding the same commit via
/// `beforeSave` and per-entry notification work deferred past the dismissal via `deferredBookkeeping`.
/// Both hand the sessions they touched to ``CheckInScheduler/dosesLogged(in:)``. Import keeps its
/// own commit shape and just calls ``changed()`` afterward.
@Observable @MainActor
final class DoseLogService {
    static let shared = DoseLogService()

    /// Monotonic commit counter, bumped once per committed dose-log change. Views key `.task(id:)`
    /// off this instead of hashing model arrays in `body` — one observed `Int`, one invalidation
    /// per commit, and no per-field Observation subscriptions on the models themselves.
    private(set) var revision = 0

    /// ``revision`` for the journal on screen alone: its own commits and a switch of store. A
    /// commit to another journal (a sharer's journal arriving, a dose logged for someone else)
    /// leaves it. The Journal's list and timeline, which rebuild the whole journal on screen from
    /// their key, read this one.
    private(set) var shownRevision = 0

    /// The doses each recent commit to the journal on screen touched, oldest first, under the
    /// ``shownRevision`` it moved to: `nil` for a commit that did not name them. Emptied when the
    /// store on screen switches.
    @ObservationIgnored private var touchHistory: [(revision: Int, doses: Set<PersistentIdentifier>?)] = []

    /// Every dose the journal on screen's commits after `revision` touched, or `nil` when one of
    /// them named none or the history no longer reaches back that far. Empty when nothing moved.
    func dosesTouched(since revision: Int) -> Set<PersistentIdentifier>? {
        guard revision <= shownRevision else { return nil }
        guard revision < shownRevision else { return [] }
        guard let oldest = touchHistory.first, oldest.revision <= revision + 1 else { return nil }
        var touched = Set<PersistentIdentifier>()
        for record in touchHistory where record.revision > revision {
            guard let doses = record.doses else { return nil }
            touched.formUnion(doses)
        }
        return touched
    }

    /// ``OutsideDoseWrites`` as of the last time the app announced them.
    @ObservationIgnored private var outsideWritesSeen = OutsideDoseWrites.count(
        in: UserDefaults(suiteName: AppIdentity.appGroup),
    )

    /// The revision that moves with the commits to `context`'s store: ``shownRevision`` for the
    /// journal on screen, ``revision`` for any other store.
    func revision(for context: ModelContext) -> Int {
        context.container === ProfileDirectory.shared.openedActiveContainer ? shownRevision : revision
    }

    /// Counts the batches logged from this device's own screens, the moments a rating may be asked.
    /// Doses from the Watch and from Shortcuts arrive with nobody looking at the phone and are left out.
    private(set) var dosesLogged = 0

    /// One continuation per live subscriber — ``changed()`` broadcasts to all of them.
    @ObservationIgnored private var changeContinuations: [UUID: AsyncStream<Void>.Continuation] = [:]

    /// The in-flight deferred-bookkeeping task. Superseded (not abandoned) by a
    /// fresh ``scheduleDeferredBookkeeping(forSubstances:in:bookkeeping:)`` — see
    /// that method's note on why pending work accumulates rather than dropping.
    @ObservationIgnored private var deferralTask: Task<Void, Never>?
    /// Each store with deferred work owed, in the order first scheduled: its
    /// context, the profile it belongs to, and the substances whose inventory
    /// still needs a scoped recompute, unioned across every schedule since the
    /// last flush. Kept per store so a dose logged for someone else recomputes
    /// their inventory, never the active profile's.
    @ObservationIgnored private var pendingStores: [PendingStore] = []
    /// Per-site notification work (one closure per commit) still owed, run in
    /// order on the next flush. `@MainActor` — they touch `@Model` entries.
    @ObservationIgnored private var pendingBookkeeping: [@MainActor () -> Void] = []

    /// A fresh stream of dose-log change ticks for one subscriber. Every caller MUST mint its
    /// own stream: `AsyncStream` is single-consumer, and several loops iterating a shared one
    /// compete — each tick resumes exactly one of them, so the others silently go stale.
    /// `bufferingNewest(1)`: a burst coalesces to a single pending tick (consumers debounce
    /// regardless) and the most recent signal is never dropped.
    func changeStream() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        changeContinuations[id] = continuation
        continuation.onTermination = { _ in
            Task { @MainActor in
                DoseLogService.shared.changeContinuations[id] = nil
            }
        }
        return stream
    }

    /// Delay before the deferred bookkeeping runs — long enough to clear a
    /// sheet's dismissal animation so it doesn't drop frames.
    private static let deferralDelay: Duration = .milliseconds(450)

    /// Canonical single-dose log: insert, assign its session, save, fire harm-reduction notifications,
    /// then signal. For the entry-form path and the Watch receiver — callers that log exactly one dose.
    /// Returns whether the dose was saved; a failed save schedules no notification or check-in.
    @discardableResult
    func log(_ entry: DoseEntry, in context: ModelContext, recentEntries: [DoseEntry] = []) -> Bool {
        let logging = Signposts.begin("logDose")
        defer { logging.end() }
        context.insert(entry)
        NamedRowWrite.prepare(entry, in: context)
        SessionService.assignSession(for: entry, in: context)
        guard context.saveOrLog("log dose") else { return false }
        if Self.takesBookkeeping(ProfileScope.currentID) {
            let names = Set([entry.substance] + [entry.combinationName].compactMap(\.self))
            InventoryService.recompute(forSubstances: names, in: context)
            context.saveOrLog("inventory after dose")
        }
        // The demo journal's doses are drawn and never reminded of.
        if !context.container.isDemoJournal {
            DoseNotificationManager.doseLogged(entry: entry, recentEntries: recentEntries)
            CheckInScheduler.dosesLogged(in: [entry.session].compactMap(\.self))
            MorningCheckInReminder.scheduleIfFirstUnscheduledLog(entries: [entry], in: context)
        }
        // A logged dose may satisfy a routine — reconcile so its remaining
        // follow-up re-asks for today are cancelled.
        DoseNotificationManager.syncMedReminders(in: context)
        changed(touching: [entry.persistentModelID])
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }

    /// Whether a dose logged into `profileID`'s store schedules check-ins, notifications and
    /// inventory: every local profile's does, a linked mirror's never.
    nonisolated static func takesBookkeeping(_ profileID: UUID) -> Bool {
        !SyncLinkedSharers.all.contains(profileID)
    }

    /// Batch log: insert every dose, assign sessions, commit once, then run the shared post-commit
    /// pipeline (live-session update → change signal → deferred bookkeeping). `colors` is the caller's
    /// current `SubstanceColor` snapshot; a first-time substance gets a deterministic palette color
    /// inserted in the same commit and visible to the Live Activity immediately. `beforeSave` runs
    /// extra mutations inside the same commit (e.g. quick-log chip curation), so the per-save `@Query`
    /// invalidation storm fires once. `deferredBookkeeping` carries per-entry notification work into
    /// ``scheduleDeferredBookkeeping(forSubstances:in:bookkeeping:)``'s post-dismissal flush. An empty
    /// batch is a complete no-op — no save, no signal.
    func logBatch(
        _ doses: [(entry: DoseEntry, substance: Substance?)],
        colors: [SubstanceColor],
        in context: ModelContext,
        beforeSave: () -> Void = {},
        deferredBookkeeping: @escaping @MainActor () -> Void = {},
        fromThisScreen: Bool = true,
    ) {
        guard !doses.isEmpty else { return }
        let logging = Signposts.begin("logDose", "\(doses.count)")
        defer { logging.end() }
        var colors = colors
        let linkedAuthor = SyncLinkedSharers.me(for: ProfileScope.currentID)
        // A linked journal's colors are the sharer's: a first-time substance mints no row there.
        let mintsColors = !JournalEditor.of().isLinked
        for (entry, _) in doses {
            if let linkedAuthor, !SyncAuthorship.isBound(entry.id, to: linkedAuthor) {
                entry.id = SyncAuthorship.id(for: linkedAuthor)
            }
            context.insert(entry)
            // The ester identity and, for a brand-new substance, its class-color
            // row up front, tracked in the local snapshot so the live session
            // picks it up without a store round-trip.
            NamedRowWrite.prepare(entry, colors: &colors, mintsColor: mintsColors, in: context)
            SessionService.assignSession(for: entry, in: context)
            // A session this dose opened is the linked author's too: bound to them, so the sharer's
            // devices accept it from their device and Stop Sharing moves it with their doses.
            if let linkedAuthor, let session = entry.session, !SyncAuthorship.isBound(session.id, to: linkedAuthor),
               context.insertedModelsArray.contains(where: { $0.persistentModelID == session.persistentModelID }) {
                session.id = SyncAuthorship.id(for: linkedAuthor)
            }
        }
        beforeSave()
        var touched: Set<PersistentIdentifier>?
        do {
            try context.save()
            touched = Set(doses.map(\.entry.persistentModelID))
        } catch {
            // Callers fire their success feedback and dismissal before this
            // commit (deliberately — the sheet must slide immediately), so a
            // failure here leaves the live session showing doses the store
            // doesn't have. The inserts stay pending on the context, so the
            // next save — SwiftData's autosave or the next commit — retries
            // them; record it loudly instead of vanishing the evidence.
            Logger.doseLog.fault("Batch dose commit save failed for \(doses.count) dose(s): \(error)")
        }
        let isDemo = context.container.isDemoJournal
        if fromThisScreen, !isDemo { dosesLogged += 1 }
        // A journal shared with the owner (a linked mirror) takes the dose and nothing else: no
        // live session, Live Activity, check-in, reminder or inventory of the owner's answers to
        // it, whether it was picked with the For chip or is on screen as a linked profile.
        let takesBookkeeping = Self.takesBookkeeping(ProfileScope.currentID)
        // The live session and its Live Activity are the journal on screen; a
        // dose logged for someone else stays in their store.
        if ProfileScope.isActive, takesBookkeeping {
            ActiveSessionManager.shared.addDoses(entries: doses, allColors: colors)
        }
        guard takesBookkeeping else {
            changed(touching: touched)
            return
        }
        // The demo journal's doses are drawn and never reminded of: its stock
        // is replayed, and nothing is scheduled.
        guard !isDemo else {
            changed()
            scheduleDeferredBookkeeping(
                forSubstances: Set(doses.map(\.entry.substance) + doses.compactMap(\.entry.combinationName)),
                in: context,
            )
            return
        }
        CheckInScheduler.dosesLogged(in: doses.compactMap(\.entry.session))
        if fromThisScreen {
            MorningCheckInReminder.scheduleIfFirstUnscheduledLog(entries: doses.map(\.entry), in: context)
        }
        changed(touching: touched)
        scheduleDeferredBookkeeping(
            forSubstances: Set(doses.map(\.entry.substance) + doses.compactMap(\.entry.combinationName)),
            in: context,
            bookkeeping: deferredBookkeeping,
        )
    }

    /// Persistent counterpart of ``revision``: bumped on every commit and kept
    /// in the app-group defaults, so a cache written in one launch can be
    /// validated in the next (``revision`` restarts at 0 per process).
    /// Kept per profile (``ProfileScope``): each store has its own commits.
    nonisolated static var storeGeneration: Int {
        Defaults[.doseLogStoreGeneration.perProfile]
    }

    /// ``storeGeneration`` of any profile's store, active or not.
    nonisolated static func storeGeneration(for profileID: UUID) -> Int {
        Defaults[.doseLogStoreGeneration.forProfile(profileID)]
    }

    /// Record a commit to `profileID`'s store made from outside its own screens
    /// (linking a shared session from another profile): its generation moves,
    /// and everything memoized on ``revision`` re-reads.
    func changed(in profileID: UUID) {
        ProfileScope.$pinned.withValue(profileID) {
            changed()
        }
    }

    /// Announces the commits another process (a widget's Take button) made to the journal on
    /// screen since the last call, as one change.
    func announceOutsideWrites() {
        let count = OutsideDoseWrites.count(in: UserDefaults(suiteName: AppIdentity.appGroup))
        guard count != outsideWritesSeen else { return }
        outsideWritesSeen = count
        changed()
    }

    /// How many times ``storeSwitched()`` has moved ``revision``: a switch of journal is no edit
    /// (``SyncLocalChangeGate``).
    private(set) var storeSwitches = 0

    /// The active profile changed: everything memoized on ``revision`` is about
    /// another store now, and every change-stream subscriber re-reads.
    func storeSwitched() {
        storeSwitches += 1
        revision += 1
        shownRevision += 1
        touchHistory.removeAll()
        for continuation in changeContinuations.values {
            continuation.yield(())
        }
    }

    func cancelPendingBookkeeping() {
        deferralTask?.cancel()
        deferralTask = nil
        pendingStores = []
        pendingBookkeeping = []
    }

    /// Announce that the dose log changed after a commit the caller performed itself — an in-place edit,
    /// the quick-log tray's batched multi-insert, or an import. The caller owns insert/edit + `save()`;
    /// this only emits the change tick that wakes the derived caches.
    ///
    /// `doses` names every dose the commit inserted, edited or deleted, read after the save so each
    /// identifier is permanent; a listener then re-reads those doses and keeps the rest of what it
    /// derived. `nil` (an import, a sync, a merge) says nothing about which moved, and every listener
    /// reads the whole log again.
    func changed(touching doses: Set<PersistentIdentifier>? = nil) {
        revision += 1
        if ProfileScope.isActive {
            shownRevision += 1
            touchHistory.append((shownRevision, doses))
            if touchHistory.count > Limits.touchHistory {
                touchHistory.removeFirst(touchHistory.count - Limits.touchHistory)
            }
        }
        Defaults[.doseLogStoreGeneration.perProfile] += 1
        for continuation in changeContinuations.values {
            continuation.yield(())
        }
    }

    // MARK: - Quick Log Edit Synchronization

    /// Value snapshot of a `DoseEntry`'s Quick Log chip-defining fields, captured
    /// before an edit commits so ``syncQuickLogAfterEdit(from:to:in:fixedOrder:)``
    /// can update or prune the matching ``QuickLogDose`` row.
    struct QuickLogEditSnapshot: Equatable {
        let entryID: UUID
        let substance: String
        let route: RouteOfAdministration
        let amount: Double
        let unit: String
        let volumeML: Double?
        let abv: Double?
        let drinkName: String?
        let substanceUID: String?
        let isomer: String?
        let releaseForm: String?
        let saltForm: String?
        let productName: String?
        let isUnknownDose: Bool
        let relativeAmount: RelativeAmount?
        let combinationName: String?

        init(_ entry: DoseEntry) {
            entryID = entry.id
            substance = entry.substance
            route = entry.route
            amount = entry.amount
            unit = entry.unit
            volumeML = entry.volumeML
            abv = entry.abv
            drinkName = entry.drinkName
            substanceUID = entry.substanceUID
            isomer = entry.isomer
            releaseForm = entry.releaseForm
            saltForm = entry.saltForm
            productName = entry.productName
            isUnknownDose = entry.isUnknownDose
            relativeAmount = entry.relativeAmount
            combinationName = entry.combinationName
        }

        var isChipEligible: Bool {
            combinationName == nil && (!isUnknownDose || relativeAmount != nil)
        }

        var identityKey: String {
            QuickLogDose.identityKey(
                substanceUID: substanceUID,
                substance: substance,
                isomer: isomer,
                releaseForm: releaseForm,
                saltForm: saltForm,
            )
        }

        var chipKey: String {
            QuickLogDose.makeKey(
                substance: substance,
                route: route,
                amount: amount,
                unit: unit,
                substanceUID: substanceUID,
                isomer: isomer,
                releaseForm: releaseForm,
                saltForm: saltForm,
                volumeML: volumeML,
                abv: abv,
                drinkName: drinkName,
            )
        }

        var nameOnlyChipKey: String {
            QuickLogDose.makeKey(
                substance: substance,
                route: route,
                amount: amount,
                unit: unit,
                substanceUID: nil,
                isomer: isomer,
                releaseForm: releaseForm,
                saltForm: saltForm,
                volumeML: volumeML,
                abv: abv,
                drinkName: drinkName,
            )
        }
    }

    /// Keeps curated ``QuickLogDose`` chips synchronized after an existing
    /// ``DoseEntry`` is edited so corrected typos never linger as 1-tap chips or
    /// prefilled search defaults.
    ///
    /// When no other ``DoseEntry`` still carries `previous`'s measurement, the
    /// matching ``QuickLogDose`` is replaced in place (or pruned when the edited
    /// entry is ineligible or already represented by another chip). When another
    /// logged entry still uses `previous`, the old chip stays and the edited
    /// measurement is recorded alongside it.
    func syncQuickLogAfterEdit(
        from previous: QuickLogEditSnapshot,
        to entry: DoseEntry,
        in context: ModelContext,
        fixedOrder: Bool = Defaults[.quickLogFixedOrder],
    ) {
        guard !JournalEditor.of().isLinked else { return }
        let updated = QuickLogEditSnapshot(entry)
        guard previous.combinationName == nil, updated.combinationName == nil else { return }
        guard previous.chipKey != updated.chipKey || previous.isChipEligible != updated.isChipEligible else { return }

        var allChips = (try? context.fetch(FetchDescriptor<QuickLogDose>())) ?? []
        let matchingOldChips = allChips.filter { Self.quickLogChip($0, matches: previous) }
        guard !matchingOldChips.isEmpty else { return }

        let substanceName = previous.substance
        let editedID = entry.id
        let sameSubstanceEntries = (try? context.fetch(FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.substance == substanceName && $0.id != editedID },
        ))) ?? []
        let otherEntryUsesOldChip = sameSubstanceEntries.contains { other in
            guard !other.isDeleted, other.combinationName == nil else { return false }
            let snapshot = QuickLogEditSnapshot(other)
            guard snapshot.isChipEligible == previous.isChipEligible else { return false }
            return Self.snapshotsMatchChip(snapshot, previous)
        }

        if otherEntryUsesOldChip {
            guard updated.isChipEligible else { return }
            QuickLogManager.record([Self.loggedDose(from: updated)], fixedOrder: fixedOrder, context: context, save: false)
            context.saveOrLog("quick log after edit")
            changed()
            return
        }

        guard updated.isChipEligible else {
            for chip in matchingOldChips {
                context.delete(chip)
            }
            context.saveOrLog("quick log after edit")
            changed()
            return
        }

        let existingNewChip = allChips.first { chip in
            !matchingOldChips.contains(where: { $0 === chip }) && Self.quickLogChip(chip, matches: updated)
        }

        if let existingNewChip {
            let newestOldUse = matchingOldChips.map(\.lastUsedAt).max() ?? existingNewChip.lastUsedAt
            let earliestOldOrder = matchingOldChips
                .filter { $0.identityKey == existingNewChip.identityKey && $0.route == existingNewChip.route }
                .map(\.sortOrder)
                .min()
            for chip in matchingOldChips {
                context.delete(chip)
                allChips.removeAll { $0 === chip }
            }
            existingNewChip.lastUsedAt = max(existingNewChip.lastUsedAt, newestOldUse)
            if !fixedOrder {
                let group = allChips.filter { $0.identityKey == existingNewChip.identityKey && $0.route == existingNewChip.route }
                if let minOrder = group.map(\.sortOrder).min() {
                    existingNewChip.sortOrder = min(existingNewChip.sortOrder, minOrder - 1)
                }
            } else if let earliestOldOrder {
                existingNewChip.sortOrder = min(existingNewChip.sortOrder, earliestOldOrder)
            }
            context.saveOrLog("quick log after edit")
            changed()
            return
        }

        let primary = matchingOldChips[0]
        for duplicate in matchingOldChips.dropFirst() {
            context.delete(duplicate)
            allChips.removeAll { $0 === duplicate }
        }

        let groupChanged = primary.identityKey != updated.identityKey || primary.route != updated.route
        primary.substance = updated.substance
        primary.route = updated.route
        primary.amount = updated.amount
        primary.unit = updated.unit
        primary.volumeML = updated.volumeML
        primary.abv = updated.abv
        primary.drinkName = updated.drinkName
        if !primary.hasDrinkDetail {
            primary.emoji = nil
        }
        primary.substanceUID = updated.substanceUID ?? primary.substanceUID
        primary.isomer = updated.isomer
        primary.releaseForm = updated.releaseForm
        primary.saltForm = updated.saltForm
        primary.productName = updated.productName

        if groupChanged {
            let siblings = allChips.filter {
                $0 !== primary && $0.identityKey == primary.identityKey && $0.route == primary.route
            }
            primary.sortOrder = if fixedOrder {
                (siblings.map(\.sortOrder).max() ?? -1) + 1
            } else {
                (siblings.map(\.sortOrder).min() ?? 0) - 1
            }
            let targetGroup = siblings + [primary]
            if targetGroup.count > QuickLogDose.perGroupLimit {
                let byRecency = targetGroup
                    .filter { $0 !== primary }
                    .sorted { $0.lastUsedAt > $1.lastUsedAt }
                let allowedSiblings = max(0, QuickLogDose.perGroupLimit - 1)
                for stale in byRecency[allowedSiblings...] {
                    context.delete(stale)
                }
            }
        }

        context.saveOrLog("quick log after edit")
        changed()
    }

    private static func quickLogChip(_ chip: QuickLogDose, matches snapshot: QuickLogEditSnapshot) -> Bool {
        if chip.key == snapshot.chipKey { return true }
        guard chip.substanceUID == nil || snapshot.substanceUID == nil else { return false }
        let chipNameOnlyKey = QuickLogDose.makeKey(
            substance: chip.substance,
            route: chip.route,
            amount: chip.amount,
            unit: chip.unit,
            substanceUID: nil,
            isomer: chip.isomer,
            releaseForm: chip.releaseForm,
            saltForm: chip.saltForm,
            volumeML: chip.volumeML,
            abv: chip.abv,
            drinkName: chip.drinkName,
        )
        return chipNameOnlyKey == snapshot.nameOnlyChipKey
    }

    private static func snapshotsMatchChip(_ lhs: QuickLogEditSnapshot, _ rhs: QuickLogEditSnapshot) -> Bool {
        if lhs.chipKey == rhs.chipKey { return true }
        guard lhs.substanceUID == nil || rhs.substanceUID == nil else { return false }
        return lhs.nameOnlyChipKey == rhs.nameOnlyChipKey
    }

    private static func loggedDose(from snapshot: QuickLogEditSnapshot) -> QuickLogManager.LoggedDose {
        QuickLogManager.LoggedDose(
            substance: snapshot.substance,
            route: snapshot.route,
            amount: snapshot.amount,
            unit: snapshot.unit,
            volumeML: snapshot.volumeML,
            abv: snapshot.abv,
            drinkName: snapshot.drinkName,
            substanceUID: snapshot.substanceUID,
            isomer: snapshot.isomer,
            releaseForm: snapshot.releaseForm,
            saltForm: snapshot.saltForm,
            productName: snapshot.productName,
        )
    }

    /// Schedule the post-commit bookkeeping that is off screen (the scoped
    /// inventory recompute, the per-entry notifications, one `WidgetCenter`
    /// timeline reload) to run after the UI transition settles. Run before
    /// `dismiss()`, the on-main inventory recompute and the `reloadAllTimelines()`
    /// IPC drop frames on the dismissal.
    ///
    /// A utility `Task` + `Task.sleep` rather than `DispatchQueue.main.asyncAfter`:
    /// it is cancellable, and the scheduler can stall it further while the main
    /// actor is busy. A rapid second commit supersedes the timer but accumulates
    /// its work (`substances` is unioned, the `bookkeeping` closure is queued), so
    /// coalescing merges two flushes into one widget reload and one inventory pass
    /// and never drops a recompute or a notification. `bookkeeping` carries the
    /// site-specific notification work (e.g. `DoseNotificationManager.doseLogged`
    /// per created entry); the inventory recompute and widget reload are owned here.
    func scheduleDeferredBookkeeping(
        forSubstances substances: Set<String>,
        in context: ModelContext,
        bookkeeping: @escaping @MainActor () -> Void = {},
    ) {
        // A context does not retain its container; hold it until the pass
        // runs, or a container released in the meantime (a test's in-memory
        // store) leaves `context` fetching from nothing and SwiftData traps.
        // Each piece of bookkeeping holds its own: a later call replaces the
        // task, and the work queued before it still reads the earlier store.
        let container = context.container
        // The profile whose store this is, so work that runs after a switch
        // still schedules under that profile's notification identifiers.
        let profile = ProfileScope.currentID
        // A linked mirror keeps no inventory, meds or reminders of its own (``takesBookkeeping(_:)``).
        guard Self.takesBookkeeping(profile) else { return }
        if let index = pendingStores.firstIndex(where: { $0.context === context }) {
            pendingStores[index].substances.formUnion(substances)
        } else {
            pendingStores.append(PendingStore(context: context, container: container, profile: profile, substances: substances))
        }
        pendingBookkeeping.append {
            withExtendedLifetime(container) { ProfileScope.$pinned.withValue(profile) { bookkeeping() } }
        }
        deferralTask?.cancel()
        deferralTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: Self.deferralDelay)
            guard !Task.isCancelled, let self else { return }
            let stores = self.pendingStores
            let bookkeeping = self.pendingBookkeeping
            self.pendingStores = []
            self.pendingBookkeeping = []
            defer { withExtendedLifetime(stores) {} }
            for store in stores {
                await InventoryService.recompute(forSubstances: store.substances, replayingOffMainIn: store.context)
            }
            guard !Task.isCancelled else { return }
            for work in bookkeeping {
                work()
            }
            // Batched commits (quick-log tray, import) may satisfy a routine —
            // reconcile so its remaining follow-up re-asks are cancelled.
            for store in stores {
                ProfileScope.$pinned.withValue(store.profile) {
                    DoseNotificationManager.syncMedReminders(in: store.context)
                }
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

/// One store's share of the deferred bookkeeping (``DoseLogService/scheduleDeferredBookkeeping(forSubstances:in:bookkeeping:)``).
/// Holds the container so the context stays readable until the flush.
@MainActor
private struct PendingStore {
    let context: ModelContext
    let container: ModelContainer
    let profile: UUID
    var substances: Set<String>
}
