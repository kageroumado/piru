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
@MainActor
enum ProfileSwitcher {
    static func switchTo(_ id: UUID, directory: ProfileDirectory = .shared) async {
        // A notification tap can arrive before the journal could be read; the
        // registry and the stores open with it.
        await directory.protectedData.waitUntilAvailable()
        guard id != directory.activeProfileID, directory.profiles.contains(where: { $0.id == id }) else { return }
        LiveActivityManager.shared.endForProfileSwitch()
        ActiveSessionManager.shared.clearSession()
        guard let container = directory.activate(id) else { return }
        StoreBinding.bindAll(to: container)
        DoseLogService.shared.storeSwitched()
        AppNavigator.shared.dismissAll()
        AppNavigator.shared.resetAllPaths()
        WidgetCenter.shared.reloadAllTimelines()
        await SubstanceStore.shared.ensureAllLoaded()
        // The mirrors the widgets read are this journal's from here on: the
        // display names were rewritten on bind, and the product-med map is
        // built, and published, on its first read.
        _ = CustomSubstanceStore.shared.productMeds
        // Its session recovery re-arms the Live Activity for the new journal.
        await AppLaunch.profileOpened(container: container)
    }

    /// Delete a profile and set its journal aside (``ProfileDirectory/deleteProfile(id:)``),
    /// switching to the owner first when it is the one open, and withdraw
    /// every reminder still pending or shown for it and every item still shared
    /// with it.
    static func delete(_ id: UUID, directory: ProfileDirectory = .shared) async throws {
        if id == directory.activeProfileID {
            await switchTo(directory.owner.id, directory: directory)
        }
        try directory.deleteProfile(id: id)
        ShareIdentityStore.shared.forget(profileID: id)
        await SharedInventory.shared.profileDeleted(id)
        let prefix = "piru.notif.\(ProfileScope.notificationNamespace(for: id))"
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let delivered = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(prefix) }
        center.removeDeliveredNotifications(withIdentifiers: delivered)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The last link that arrived while Piru was locked.
    private static var waiting: (@MainActor () -> Void)?
    private static var listening: Set<ObjectIdentifier> = []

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
    /// While Piru is locked nothing is opened: the link waits, and is followed
    /// once the lock lifts, in whichever journal the code that was typed
    /// opened. So a link cannot move the journal, or raise a sheet, under the
    /// lock screen.
    static func open(
        _ url: URL, directory: ProfileDirectory = .shared, lock: AppLockStore = .shared,
        route: @escaping @MainActor (URL) -> Void,
    ) {
        guard !lock.isLocked else {
            waiting = { open(url, directory: directory, lock: lock, route: route) }
            if listening.insert(ObjectIdentifier(lock)).inserted {
                lock.listen { event in
                    guard event == .unlocked, let follow = waiting else { return }
                    waiting = nil
                    follow()
                }
            }
            return
        }
        guard let named = DeepLink.profileID(in: url) else {
            route(url)
            return
        }
        guard canOpen(named, directory: directory) else { return }
        let profile = directory.canonical(named)
        // A paired person's link opens in the journal that is open.
        guard profile != directory.activeProfileID, directory.profiles.contains(where: { $0.id == profile }) else {
            route(url)
            return
        }
        Task(name: "Open link in profile") {
            await switchTo(profile, directory: directory)
            route(url)
        }
    }
}
