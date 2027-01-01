import Foundation
import SwiftData
import UserNotifications
import WidgetKit

/// What a Privacy choice changes outside the app: the notifications already
/// scheduled or delivered, the widgets, and the Live Activity.
@MainActor
enum PrivacyEffects {
    /// Wire the effects to the stores. Called once, as the store opens.
    static func install() {
        PrivacyStore.shared.detailsVisibilityChanged = { applyDetailsVisibility() }
        PrivacyStore.shared.reminderNamesChanged = {
            guard let container = DoseNotificationManager.modelContainer else { return }
            DoseNotificationManager.syncMedReminders(in: container.mainContext)
        }
        PrivacyStore.shared.sealChanged = { applySeal() }
        DecoyEffects.install()
        let lock = AppLockStore.shared
        let decoy = DecoyJournal.shared
        lock.listen { event in
            switch event {
            // Hide Details follows App Lock until it is chosen.
            case .enabledChanged: PrivacyStore.shared.reload()
            case .locked: decoy.locked()
            case .unlocked: break
            }
        }
        lock.opening = { lens in await decoy.opening(lens) }
        lock.decoyPasscodeChanged = { decoy.passcodeChanged(isSet: $0) }
    }

    /// The device was unlocked for the first time since it started, on a
    /// launch that came before that. Every privacy choice was read from files
    /// still encrypted, which answer as if nothing were set, App Lock
    /// included. They are read again here, before the journal opens.
    static func reloadAfterLockedLaunch() {
        ProfileDirectory.shared.loadRegistryIfReadable()
        AppLockStore.shared.reloadAfterLockedLaunch()
        PrivacyStore.shared.reload()
        DecoyJournal.shared.reloadAfterLockedLaunch()
        BackupManager.shared.reloadAfterLockedLaunch()
    }

    /// Give every journal file the protection Seal When iPhone Locks asks
    /// for. Runs when the choice changes, at every store open and on every
    /// move to the background: SQLite's sidecars are made again unsealed.
    static func applySeal() {
        Task(name: "Apply journal file protection", priority: .utility) {
            await applySealNow()
        }
    }

    /// Awaited variant used at the end of background sync/backup so SQLite WAL/SHM sidecars
    /// created during those passes are sealed before suspension.
    static func applySealNow() async {
        let sealed = PrivacySettings.sealsWhenLocked()
        let container = ProfileDirectory.shared.containerURL
        await seal(sealed: sealed, container: container)
    }

    @concurrent
    private nonisolated static func seal(sealed: Bool, container: URL) async {
        StoreSeal.apply(
            sealed: sealed, container: container, caches: JournalCacheFile.folder, backup: BackupManager.localBackupURL,
        )
    }

    /// The phone unlocked: a journal that was sealed shut at launch opens
    /// now, and everything bound to the stand-in is bound to it.
    static func protectedDataBecameAvailable() async {
        guard let container = ProfileDirectory.shared.reopenAfterUnlock() else {
            // The journal was open all along: only what waited for the
            // unlock is left to do.
            #if os(iOS)
                PhoneSyncCoordinator.shared.logHeld()
            #endif
            return
        }
        StoreBinding.bindAll(to: container)
        DoseLogService.shared.storeSwitched()
        WidgetCenter.shared.reloadAllTimelines()
        await SubstanceStore.loaded()
        await AppLaunch.profileOpened(container: container)
        // The steps a sealed launch could not take: App Lock and the decoy
        // slot settled against the Keychain and the registry, which read only
        // now, then a decoy journal that the launch opened brought up to now.
        // Without the first, a passcode gone from the Keychain leaves App Lock
        // on with no code that opens it.
        await AppLockStore.shared.reconcile()
        await DecoyJournal.shared.reconcile()
        await DecoyJournal.shared.finishLaunch()
    }

    /// The notification pass in flight. Passes run one after another, and
    /// each reads the choice when it starts, so the last one always leaves
    /// the notifications matching it.
    private static var notificationPass: Task<Void, Never>?

    /// Bring everything outside Piru in line with Hide Details as it stands.
    static func applyDetailsVisibility() {
        WidgetCenter.shared.reloadAllTimelines()
        LiveActivityManager.shared.resumeIfRunning()
        if let container = DoseNotificationManager.modelContainer {
            DoseNotificationManager.syncMedReminders(in: container.mainContext)
        }
        reconcileNotifications(afterChange: true)
    }

    /// Put every pending and delivered notification in the form Hide Details
    /// asks for. Runs when the choice changes; and, while details are hidden,
    /// at launch and on every return to the foreground, which catches a
    /// request a scheduler built just before the choice changed. With
    /// details shown there is nothing to catch, and the notification center
    /// is left alone.
    static func reconcileNotifications(afterChange: Bool = false) {
        guard afterChange || PrivacySettings.hidesDetails() || DecoyJournal.shared.isShowing else { return }
        let previous = notificationPass
        notificationPass = Task(name: "Apply Hide Details to notifications") {
            await previous?.value
            let hidden = PrivacySettings.hidesDetails()
            // While the decoy journal shows, Hide Details is the decoy's own
            // choice: the profiles behind it stay hidden whatever it says.
            let behindDecoy = DecoyJournal.shared.hiddenProfileIDs
            let removed = await NotificationDisclosure.rewritePending(hidden: hidden) { identifier in
                !behindDecoy.contains(DecoyNotifications.classify(identifier).profile)
            }
            if hidden {
                await NotificationDisclosure.hideDelivered()
            }
            await DecoyNotifications.hide(profiles: behindDecoy)
            await MedAlarmManager.hideTitles(ofProfiles: behindDecoy)
            // Reminders that could not be rewritten in place are scheduled
            // again, in the form the choice asks for.
            // The person's own store, also while the demo journal shows in its place.
            if !removed.isEmpty, let container = ProfileDirectory.shared.journalContainer {
                await SubstanceStore.loaded()
                // A linked profile's store is the sharer's mirror; the owner's
                // reminders are rolled with every other profile's below.
                if !ProfileDirectory.shared.showsLinkedProfile {
                    await DoseNotificationManager.syncMedRemindersIfNeeded(container: container)
                }
                await AppLaunch.syncOtherProfilesReminders()
            }
        }
    }
}
