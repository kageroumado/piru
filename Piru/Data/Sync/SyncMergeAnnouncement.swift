import Foundation
import SwiftData
import WidgetKit

/// What a merge from elsewhere moves on the main actor (``SyncCoordinator/announce(_:)``):
/// screens showing a deleted record close, journal caches and model stores reload, and active
/// sessions, widgets, inventory, and reminders stay in step with remote changes.
@MainActor
enum SyncMergeAnnouncement {
    /// How many times ``announce(_:container:)`` has moved `DoseLogService.revision` for a merge
    /// from elsewhere. The dose-change watch weighs it against the revision
    /// (``SyncLocalChangeGate``), so a remote merge is not bounced back into a pass 2 s later;
    /// ``PublicShareAutoUpdater`` weighs it the same way, so a link is uploaded by the device
    /// where the edit was made.
    private(set) static var count = 0

    /// Merges larger than this take the whole-journal passes: one fetch by id is no cheaper.
    private static let createdFetchLimit = 500

    /// Tells the screens and every live subsystem what `changes` wrote into the owner's journal,
    /// which `container` holds.
    static func announce(_ changes: SyncStoreChanges, container: ModelContainer?) {
        let currentSessionID = container.flatMap { ActiveSessionManager.shared.liveSession(in: $0.mainContext)?.id }
        if !changes.deleted.isEmpty {
            AppNavigator.shared.closeJournalRecords(naming: changes.deleted, currentSessionID: currentSessionID)
        }
        DoseLogEntries.shared.invalidate()
        SharedExperienceStore.shared.invalidate()
        count += 1
        DoseLogService.shared.changed()
        LaunchPassGate.recordArrivals(in: ProfileDirectory.shared.owner.id)
        if let container {
            refreshColorsAndStock(for: changes, in: container.mainContext)
            refreshOwnersStores(for: changes.types, container: container)
            // The rest moves what is on screen and what the device does for the owner: the
            // stores the screens read, the live session, the reminders. While a linked
            // profile shows, those are bound to its mirror, and the owner's are brought up to
            // date by the passes that run when the owner's journal opens again.
            if !ProfileDirectory.shared.showsLinkedProfile {
                refreshOwnerSurfaces(for: changes.types, container: container)
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Mints the color rows and replays the stock a merge's doses and items call for. Doses and
    /// items it only created name every substance they reach, so those alone are minted and
    /// replayed, as the app's own log does; an update or a deletion leaves no earlier name to
    /// follow, and a color row merged or removed may uncover any name, so either takes the
    /// pass over the whole journal.
    private static func refreshColorsAndStock(for changes: SyncStoreChanges, in context: ModelContext) {
        let doseType = DoseEntry.syncType
        let itemType = InventoryItem.syncType
        guard changes.types.contains(doseType) || changes.types.contains(itemType)
            || changes.types.contains(SubstanceColor.syncType) else { return }
        let createdDoses = changes.rewritten.contains(doseType) ? nil : created(DoseEntry.self, changes, in: context)
        if changes.types.contains(SubstanceColor.syncType) || createdDoses == nil && changes.types.contains(doseType) {
            SubstanceColorStore.mintMissingRows(in: context)
        } else if let createdDoses, !createdDoses.isEmpty {
            mintColorRows(for: createdDoses.map(\.substance), in: context)
        }
        guard changes.types.contains(doseType) || changes.types.contains(itemType) else { return }
        let createdItems = changes.rewritten.contains(itemType) ? nil : created(InventoryItem.self, changes, in: context)
        guard let createdDoses, let createdItems else {
            InventoryService.recomputeAll(in: context)
            return
        }
        let names = createdDoses.flatMap { [$0.substance] + [$0.combinationName].compactMap(\.self) }
            + createdItems.map(\.substance)
        InventoryService.recompute(forSubstances: Set(names), in: context)
    }

    /// The records of `Model` that `changes` created, or `nil` when there are too many to
    /// fetch by id or the fetch fails.
    private static func created<Model: SyncRecord>(
        _: Model.Type, _ changes: SyncStoreChanges, in context: ModelContext,
    ) -> [Model]? {
        let ids = changes.created[Model.syncType] ?? []
        guard !ids.isEmpty else { return [] }
        guard ids.count <= createdFetchLimit else { return nil }
        return try? Model.fetchForSync(Array(ids), in: context)
    }

    /// Inserts a default color row for each of `names` that has none, as
    /// ``SubstanceColorStore/mintMissingRows(in:)`` does for every name in the journal.
    private static func mintColorRows(for names: [String], in context: ModelContext) {
        let rows = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        var known = Set(rows.map { $0.substance.lowercased() })
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, known.insert(trimmed.lowercased()).inserted else { continue }
            context.insert(SubstanceColor(substance: trimmed, tint: SubstanceColorStore.backgroundDefaults(trimmed), usesDefault: true))
        }
    }

    /// Brings the stores that hold the owner's definitions and settings whichever profile
    /// shows (``StoreBinding/ownersWhileLinked(_:directory:)``) in step with a merge into the
    /// owner's journal, which `container` holds.
    private static func refreshOwnersStores(for types: Set<String>, container: ModelContainer) {
        if types.contains(CustomSubstanceRecord.syncType) {
            CustomSubstanceStore.shared.configure(container: container)
        }
        if types.contains(CustomUnitPreset.syncType) {
            CustomUnitStore.shared.configure(container: container)
        }
        if types.contains(NotificationPreferences.syncType) {
            NotificationPreferencesStore.shared.configure(container: container)
        }
    }

    /// Brings the stores, the live session and the reminders in step with a merge into the
    /// owner's journal, which `container` holds and the screen shows.
    private static func refreshOwnerSurfaces(for types: Set<String>, container: ModelContainer) {
        if types.contains(UserProfileRecord.syncType) {
            UserProfileStore.bindStore(container)
        }
        if types.contains(DoseEntry.syncType) || types.contains(Session.syncType) || types.contains(SubstanceColor.syncType) {
            ActiveSessionManager.shared.refreshFromStore(container: container)
        }
        if types.contains(DailyDoseItem.syncType) || types.contains(DoseRoutine.syncType)
            || types.contains(RoutineOccurrence.syncType) || types.contains(NotificationPreferences.syncType)
            || types.contains(DoseEntry.syncType) {
            Task(name: "Sync med reminders after remote merge") {
                await DoseNotificationManager.syncMedRemindersIfNeeded(container: container)
            }
        }
        if types.contains(Session.syncType) || types.contains(DoseEntry.syncType) {
            if let live = ActiveSessionManager.shared.liveSession(in: container.mainContext) {
                CheckInScheduler.dosesLogged(in: [live])
            }
        }
    }
}
