import SwiftUI
import UIKit

/// Puts ``PrivacyShield`` in a window of its own above each scene, so the lock
/// screen and the app-switcher blur cover sheets, alerts and menus too: those
/// are presented above everything the root view can draw.
///
/// It also runs the Lock After clock off the app's moves to and from the
/// background.
@MainActor
final class PrivacyShieldWindows {
    static let shared = PrivacyShieldWindows()

    private var shields: [ObjectIdentifier: SceneShield] = [:]
    private var observers: [NotificationCenter.ObservationToken] = []

    /// Start covering scenes as they connect. Call once, before the first
    /// scene connects.
    func install() {
        guard observers.isEmpty else { return }
        // UIKit posts these on the main thread, and each observer runs there,
        // synchronously with the post. The center removes an observer once its
        // token is released.
        let center = NotificationCenter.default
        observers = [
            center.addObserver(of: UIScene.self, for: .willConnect) { [weak self] message in
                guard let self, let scene = message.scene as? UIWindowScene else { return }
                shields[ObjectIdentifier(scene)] = SceneShield(scene: scene)
            },
            center.addObserver(for: SceneDidDisconnect.self) { [weak self] message in
                self?.shields[ObjectIdentifier(message.scene)] = nil
            },
            center.addObserver(of: UIScene.self, for: .didActivate) { [weak self] message in
                self?.shields[ObjectIdentifier(message.scene)]?.setActive(true)
            },
            // Before iOS takes the app-switcher snapshot.
            center.addObserver(of: UIScene.self, for: .willDeactivate) { [weak self] message in
                self?.shields[ObjectIdentifier(message.scene)]?.setActive(false)
            },
            center.addObserver(of: UIApplication.self, for: .didEnterBackground) { [weak self] _ in
                AppLockStore.shared.movedToBackground()
                self?.refresh()
            },
            center.addObserver(of: UIApplication.self, for: .willEnterForeground) { [weak self] _ in
                AppLockStore.shared.returningToForeground()
                self?.refresh()
            },
        ]
        AppLockStore.shared.listen { [weak self] event in
            if event == .locked {
                // A keyboard is drawn above every window of the app.
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            self?.refresh()
        }
        PrivacyStore.shared.switcherBlurChanged = { [weak self] in self?.refresh() }
    }

    /// Show or hide every scene's shield for the state as it stands.
    func refresh() {
        for shield in shields.values {
            shield.refresh()
        }
    }
}

/// A scene left the app. UIKit declares a message for the other scene
/// notifications and none for this one.
private struct SceneDidDisconnect: NotificationCenter.MainActorMessage {
    typealias Subject = UIScene

    static var name: Notification.Name {
        UIScene.didDisconnectNotification
    }

    let scene: UIScene

    static func makeMessage(_ notification: Notification) -> Self? {
        (notification.object as? UIScene).map(Self.init)
    }

    static func makeNotification(_ message: Self) -> Notification {
        Notification(name: name, object: message.scene)
    }
}

/// One scene's shield window.
@MainActor
private final class SceneShield {
    @Observable
    final class Activity {
        var isActive = true
    }

    private let window: UIWindow
    private let activity = Activity()
    private weak var scene: UIWindowScene?

    init(scene: UIWindowScene) {
        self.scene = scene
        window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        let host = UIHostingController(rootView: SceneShieldRoot(activity: activity) { [weak window] scheme in
            window?.overrideUserInterfaceStyle = Self.interfaceStyle(for: scheme)
        })
        host.view.backgroundColor = .clear
        window.rootViewController = host
        refresh()
    }

    func setActive(_ active: Bool) {
        activity.isActive = active
        refresh()
    }

    func refresh() {
        window.overrideUserInterfaceStyle = Self.interfaceStyle(for: SkinStore.shared.colorScheme)
        let covers = AppLockStore.shared.isLocked || (!activity.isActive && PrivacyStore.shared.blursAppSwitcher)
        window.isHidden = !covers
        // VoiceOver and every other accessibility client read this window
        // alone while it is up: the journal underneath is still in the tree.
        for other in scene?.windows ?? [] where other !== window {
            other.accessibilityElementsHidden = covers
        }
    }

    private static func interfaceStyle(for scheme: SkinColorScheme) -> UIUserInterfaceStyle {
        switch scheme {
        case .light: .light
        case .dark: .dark
        case .system: .unspecified
        }
    }
}

private struct SceneShieldRoot: View {
    let activity: SceneShield.Activity
    let onSchemeChange: (SkinColorScheme) -> Void
    @State private var skins = SkinStore.shared

    var body: some View {
        PrivacyShield(isActive: activity.isActive)
            .tint(Theme.accent)
            .fontDesign(skins.current.fontDesign)
            .preferredColorScheme(skins.colorScheme.colorScheme)
            .onChange(of: skins.colorScheme, initial: true) { _, scheme in
                onSchemeChange(scheme)
            }
    }
}
