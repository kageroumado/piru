import Foundation
import UserNotifications
import WidgetKit

/// What a Privacy choice changes outside the app: the notifications already
/// scheduled or delivered, the widgets, and the Live Activity.
@MainActor
enum PrivacyEffects {
    /// Wire the effects to the stores. Called once, as the store opens.
    static func install() {
        PrivacyStore.shared.detailsVisibilityChanged = { applyDetailsVisibility() }
        // Hide Details follows App Lock until it is chosen.
        AppLockStore.shared.enabledChanged = { PrivacyStore.shared.reload() }
    }

    /// Bring everything outside Piru in line with Hide Details as it stands.
    static func applyDetailsVisibility() {
        let hidden = PrivacySettings.hidesDetails()
        WidgetCenter.shared.reloadAllTimelines()
        LiveActivityManager.shared.resumeIfRunning()
        Task(name: "Apply Hide Details to notifications") {
            await NotificationDisclosure.rewritePending(hidden: hidden)
            if hidden {
                await NotificationDisclosure.hideDelivered()
            }
        }
    }
}
