import SwiftData
import UserNotifications
import WidgetKit

/// Delete Everything: the journal itself, then every store, cache, schedule
/// and system surface that holds a copy of it or would act on it.
///
/// ``endSharing()`` runs first. Then two steps, so a caller can drop its own
/// references to the old journal between them: ``deleteJournal(context:)``
/// throws and leaves everything else untouched when the journal cannot be
/// deleted; ``resetEverythingElse(context:)`` runs only after it succeeds.
enum AllDataDeletion {
    /// How long Delete Everything waits for the people it shares with to be told.
    private static let sharingEndTimeout: Duration = .seconds(8)

    /// Ends the owner's shares before their real journal is deleted, so the people it was shared
    /// with are told while this device can still reach them
    /// (``SyncCoordinator/endSharingForDeleteEverything()``). Cut short after
    /// ``sharingEndTimeout``: with no connection the delete goes ahead.
    static func endSharing() async {
        let directory = ProfileDirectory.shared
        guard directory.lens == .real, directory.activeProfile.isOwner, !directory.showsDemo else { return }
        let ending = Task(name: "End sharing before Delete Everything") {
            await SyncCoordinator.shared.endSharingForDeleteEverything()
        }
        // The sync state is wiped next, so a pass cut short here loses nothing a later one would send.
        let timeout = Task(name: "Delete Everything sharing timeout") {
            try? await Task.sleep(for: sharingEndTimeout)
            ending.cancel()
        }
        await ending.value
        timeout.cancel()
    }

    /// Deletes every journal row in `context`'s store, with pending deferred
    /// bookkeeping cancelled first so none of it lands on the empty store.
    /// Refuses the demo journal: the rest of Delete Everything acts on the
    /// person's own state, whichever journal shows.
    ///
    /// Answers how many of the journal's public links could not be recorded as
    /// owed their deletion; the person is told when it is above zero
    /// (``PublicShareService/unrevokedLinkCount``).
    @discardableResult
    static func deleteJournal(context: ModelContext) throws -> Int {
        guard !context.container.isDemoJournal else { throw DemoJournalOnlyError() }
        // Only the owner's real journal syncs, so only its deletion turns sync off.
        let directory = ProfileDirectory.shared
        if directory.lens == .real, directory.activeProfile.isOwner {
            SyncCoordinator.journalWillBeReplaced(.deleteEverything)
        }
        DoseLogService.shared.cancelPendingBookkeeping()
        // The journal's public links lose their rows with it: each is owed a deletion from here on.
        let unrecorded = PublicShareService.shared.journalWillBeDeleted(in: context)
        try DataExportImport.deleteAll(context: context)
        return unrecorded
    }

    /// Resets the in-memory stores, the on-disk caches and recovery copies, the
    /// scheduled and delivered notifications, Live Activities, the automatic
    /// iCloud backup and the widgets. Returns the message of each cleanup step
    /// that failed; the steps after a failure still run.
    static func resetEverythingElse(context: ModelContext) async -> [String] {
        JournalResetGeneration.advance()
        DoseLogService.shared.changed()
        #if os(iOS)
            PhoneSyncCoordinator.shared.journalWasDeleted(ProfileDirectory.shared.activeProfileID)
        #endif
        ActiveSessionManager.shared.clearSession()
        DayResolveCache.shared.clear()
        JournalModel.dropHandover()
        NotificationPreferencesStore.shared.resetAfterDeletion()
        CustomSubstanceStore.shared.resetAfterDeletion()
        CustomUnitStore.shared.configure(container: context.container)
        SearchHistoryStore.shared.clear()
        QuickLogManager.suppressedRecents = []
        // While the decoy journal shows, Delete Everything deletes the decoy
        // and nothing behind it: the owner's recovery copies stay, and so do the
        // hidden profiles' reminders, which are still due.
        let behindDecoy = DecoyJournal.shared.hiddenProfileIDs
        var cleanupErrors: [String] = []
        var cleanups: [() throws -> Void] = [
            { try UserProfileStore.shared.resetAfterDeletion() },
            { try JournalDeriveCache.clear() },
            { try TimelineStripCache.clear() },
            { try BodyLevelsTrailCache.clear() },
            { try TimelineWidgetCacheWriter.shared.clear() },
        ]
        let copied = storesWithCopiesToDelete(
            owner: StoreRecovery.ownerStoreURL(), active: StoreRecovery.canonicalStoreURL(), behindDecoy: !behindDecoy.isEmpty,
        )
        for store in copied {
            // A recovery copy can hold public links the journal no longer does.
            PublicShareService.shared.storesWillBeDeleted(
                at: StoreRecovery.recoveryCandidates(excluding: store, includeIntentional: true),
            )
            cleanups.append { try StoreRecovery.deleteRecoveryCopies(of: store) }
        }
        for cleanup in cleanups {
            do { try cleanup() } catch { cleanupErrors.append(error.localizedDescription) }
        }
        CheckInScheduler.cancelAll()
        MorningCheckInReminder.reset()
        await removeNotifications(keeping: behindDecoy)
        await MedAlarmManager.cancelAll(keeping: behindDecoy)
        await LiveActivityManager.shared.deleteJournalActivities()
        // A sealed copy left in iCloud Drive or on this device still holds the journal.
        cleanupErrors += await BackupManager.shared.disableAndRemoveBackup()
        let directory = ProfileDirectory.shared
        #if os(Android)
            // The backup in the folder stays: the next one would replace it with an empty journal.
            if directory.lens == .real { FolderBackupManager.shared.disable() }
        #endif
        #if !os(Android)
            // An agent's grant ends with the journal of the lens it was made in.
            if directory.activeProfileID == directory.owner.id {
                AgentPolicyEnforcer.shared.forgetJournal(owner: directory.owner.id)
            }
        #endif
        if directory.lens == .real, directory.activeProfile.isOwner {
            // The shares end with the journal; a time left behind would end a later one.
            ShareLimitStore.shared.clear()
            AlwaysTogetherStore.shared.clear()
            await SyncCoordinator.shared.wipeForDeleteEverything(
                stateDirectory: directory.containerURL.appending(path: "Sync"),
            )
        }
        WidgetCenter.shared.reloadAllTimelines()
        return cleanupErrors
    }

    /// The stores whose recovery copies Delete Everything deletes: the journal's own, `active`,
    /// whose copies were set aside beside it (Journal Tools, a backup's restore, a migration). The
    /// owner's copies hold only the owner's journal, so they go only with it, and never while the
    /// decoy journal shows.
    static func storesWithCopiesToDelete(owner: URL, active: URL, behindDecoy: Bool) -> [URL] {
        let isOwners = active.standardizedFileURL.path == owner.standardizedFileURL.path
        return behindDecoy && isOwners ? [] : [active]
    }

    /// Remove every pending and delivered notification, except those of the
    /// profiles in `kept`.
    private static func removeNotifications(keeping kept: Set<UUID>) async {
        let center = UNUserNotificationCenter.current()
        guard !kept.isEmpty else {
            center.removeAllPendingNotificationRequests()
            center.removeAllDeliveredNotifications()
            return
        }
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { !isKept($0, kept) })
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { !isKept($0, kept) })
    }

    /// Whether the request `identifier` belongs to one of `kept`.
    static func isKept(_ identifier: String, _ kept: Set<UUID>) -> Bool {
        kept.contains(DecoyNotifications.classify(identifier).profile)
    }
}
