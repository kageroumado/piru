import Foundation
import SwiftData
import UserNotifications
import WidgetKit

/// Changes whose journal the app shows. One path for the avatar menu, the Mac
/// shortcuts, a `profile=` deep link and a notification tap:
///
/// 1. the previous profile's Live Activity ends and its live session clears;
/// 2. the new store opens (``ProfileDirectory/activate(_:)``) and every
///    ``StoreBound`` singleton binds to it;
/// 3. revision-keyed memos drop, navigation returns to the tab roots (a pushed
///    record belongs to the old journal), and the root view rebuilds on the
///    new ``ProfileDirectory/activeProfileID``;
/// 4. the store's launch passes run, then every other profile's reminders
///    are rolled forward so nobody's stop firing.
///
/// A linked profile (``ProfileDirectory/linkedMirrors``) is switched to the
/// same way. Its store is the sharer's mirror, so the passes that write run
/// for none of it (``AppLaunch/OpenPass``), and sync keeps running over the
/// owner's journal.
@MainActor
enum ProfileSwitcher {
    static func switchTo(_ id: UUID, directory: ProfileDirectory = .shared) async {
        // A notification tap can arrive before the journal could be read; the
        // registry and the stores open with it.
        await directory.protectedData.waitUntilAvailable()
        guard directory.protectedData.isAvailable, let container = open(id, directory: directory) else { return }
        await finish(container)
    }

    /// Whether `id` names a profile the app can show: a journal of this
    /// device's, or a linked profile.
    static func isSwitchable(_ id: UUID, directory: ProfileDirectory = .shared) -> Bool {
        let id = directory.canonical(id)
        return directory.profiles.contains { $0.id == id } || directory.switchableLinkedProfiles.contains { $0.id == id }
    }

    /// Leaves the linked profile `sharer` for the owner's, when it is the one
    /// on screen: run before its mirror is emptied or its person removed. The
    /// owner's store is bound before this returns; the passes follow.
    ///
    /// Answers the task that runs those passes, for a caller that must not go on before the
    /// owner's journal is fully open; `nil` when `sharer` was not on screen.
    @discardableResult
    static func leaveLinkedProfile(_ sharer: UUID, directory: ProfileDirectory = .shared) -> Task<Void, Never>? {
        guard directory.activeLinkedPerson?.id == sharer else { return nil }
        // The app's stores, screens and launch passes follow the app's own directory. Any
        // other directory changes its active profile and nothing else.
        guard directory === ProfileDirectory.shared else {
            _ = directory.activate(directory.owner.id)
            return nil
        }
        guard let container = open(directory.owner.id, directory: directory) else { return nil }
        return Task(name: "Leave linked profile") { await finish(container) }
    }

    /// Leaves whichever linked profile is on screen for the owner's. A linked
    /// profile shows only while the app is in front: what runs without the
    /// screen (a shortcut, an automatic backup, a wake for sync) works in a
    /// journal of this device's.
    @discardableResult
    static func leaveLinkedProfile(directory: ProfileDirectory = .shared) -> Task<Void, Never>? {
        guard let sharer = directory.activeLinkedPerson?.id else { return nil }
        return leaveLinkedProfile(sharer, directory: directory)
    }

    /// Steps 1 to 3: the store opens and every singleton binds to it, before
    /// anything awaits. `nil` when `id` is active already or names no profile
    /// the app can show.
    private static func open(_ id: UUID, directory: ProfileDirectory) -> ModelContainer? {
        guard id != directory.activeProfileID, isSwitchable(id, directory: directory) else { return nil }
        // The demo journal stands in for the profile being left; the switch binds the one it opens.
        DemoJournal.shared.abandon(directory: directory)
        LiveActivityManager.shared.endForProfileSwitch()
        ActiveSessionManager.shared.clearSession()
        guard let container = directory.activate(id) else { return nil }
        StoreBinding.bindAll(to: container)
        DoseLogService.shared.storeSwitched()
        AppNavigator.shared.dismissAll()
        AppNavigator.shared.resetAllPaths()
        // The previous journal's session goes from the Live Timeline widget's
        // file before the widgets reload.
        TimelineWidgetCacheWriter.shared.profileSwitched()
        WidgetCenter.shared.reloadAllTimelines()
        return container
    }

    /// Step 4, for the store ``open(_:directory:)`` bound.
    private static func finish(_ container: ModelContainer) async {
        await SubstanceStore.loaded()
        // The mirrors the widgets read are this journal's from here on: the
        // display names were rewritten on bind, and the product-med map is
        // built, and published, on its first read. A linked profile publishes
        // neither, and the owner's stay (``CustomSubstanceStore``).
        _ = CustomSubstanceStore.shared.productMeds
        // Its session recovery re-arms the Live Activity for the new journal.
        await AppLaunch.profileOpened(container: container)
    }

    /// Delete a profile and its journal (``ProfileDirectory/deleteProfile(id:)``),
    /// switching to the owner first when it is the one open, and withdraw
    /// every reminder still pending or shown for it and every item still shared
    /// with it.
    static func delete(_ id: UUID, directory: ProfileDirectory = .shared) async throws {
        if id == directory.activeProfileID {
            await switchTo(directory.owner.id, directory: directory)
        }
        try directory.deleteProfile(id: id)
        await forgetDeletedJournal(id)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// What this device keeps for deleted journal `id` outside its store: its
    /// sharing identity, its place in shared inventory, its notifications,
    /// pending and delivered, and, when it owned a lens, that lens's agent
    /// grants. A deleted profile and the decoy journal both go through here.
    static func forgetDeletedJournal(_ id: UUID) async {
        ShareIdentityStore.shared.forget(profileID: id)
        #if !os(Android)
            AgentPolicyEnforcer.shared.forgetJournal(owner: id)
        #endif
        await SharedInventory.shared.profileDeleted(id)
        let prefix = "piru.notif.\(ProfileScope.notificationNamespace(for: id))"
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let delivered = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(prefix) }
        center.removeDeliveredNotifications(withIdentifiers: delivered)
    }

    /// Removes person `id` (``ProfileDirectory/removePerson(id:)``), leaving their linked
    /// profile for the owner's first when it is the one on screen, and redraws what showed
    /// their sessions whether or not the removal went through.
    static func removePerson(_ id: UUID, directory: ProfileDirectory = .shared) async throws {
        await leaveLinkedProfile(id, directory: directory)?.value
        defer {
            SharedExperienceStore.shared.invalidate()
            DoseLogService.shared.changed()
        }
        try await directory.removePerson(id: id)
    }

    /// Whether a link or a notification that names `id` may be followed: the
    /// journal that is showing holds that profile. A profile the lens hides
    /// reads exactly like one that does not exist.
    static func canOpen(_ id: UUID, directory: ProfileDirectory = .shared) -> Bool {
        directory.profile(id: id) != nil
    }

    /// Open `url` in the profile it names (`profile=<uuid>`), switching first.
    /// A link that names a profile the journal on screen does not hold goes
    /// nowhere: following it into whatever is open would land a record's link
    /// in the wrong journal.
    ///
    /// While Piru is locked nothing is opened: the link waits for the unlock
    /// (``AppLockStore/openWhenUnlocked(_:)``), and is then followed in
    /// whichever journal the code that was typed opened.
    static func open(
        _ url: URL, directory: ProfileDirectory = .shared, lock: AppLockStore = .shared,
        route: @escaping @MainActor (URL) -> Void,
    ) {
        lock.openWhenUnlocked { follow(url, directory: directory, route: route) }
    }

    private static func follow(_ url: URL, directory: ProfileDirectory, route: @escaping @MainActor (URL) -> Void) {
        // A link or a reminder is about the person's own journal.
        if directory === ProfileDirectory.shared {
            DemoJournal.shared.leave(directory: directory, offerPro: false)
        }
        guard let named = DeepLink.profileID(in: url) else {
            route(url)
            return
        }
        guard canOpen(named, directory: directory) else { return }
        let profile = directory.canonical(named)
        // A paired person's link opens in the journal that is open, unless they are a linked
        // profile.
        guard profile != directory.activeProfileID, isSwitchable(profile, directory: directory) else {
            route(url)
            return
        }
        Task(name: "Open link in profile") {
            await switchTo(profile, directory: directory)
            route(url)
        }
    }
}
