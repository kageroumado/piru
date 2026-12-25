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
    private var observers: [any NSObjectProtocol] = []

    /// Start covering scenes as they connect. Call once, before the first
    /// scene connects.
    func install() {
        guard observers.isEmpty else { return }
        observe(UIScene.willConnectNotification) { shields, scene in
            guard let scene = scene as? UIWindowScene else { return }
            shields.shields[ObjectIdentifier(scene)] = SceneShield(scene: scene)
        }
        observe(UIScene.didDisconnectNotification) { shields, scene in
            guard let scene else { return }
            shields.shields[ObjectIdentifier(scene)] = nil
        }
        observe(UIScene.didActivateNotification) { shields, scene in
            guard let scene else { return }
            shields.shields[ObjectIdentifier(scene)]?.setActive(true)
        }
        // Before iOS takes the app-switcher snapshot.
        observe(UIScene.willDeactivateNotification) { shields, scene in
            guard let scene else { return }
            shields.shields[ObjectIdentifier(scene)]?.setActive(false)
        }
        observe(UIApplication.didEnterBackgroundNotification) { shields, _ in
            AppLockStore.shared.movedToBackground()
            shields.refresh()
        }
        observe(UIApplication.willEnterForegroundNotification) { shields, _ in
            AppLockStore.shared.returningToForeground()
            shields.refresh()
        }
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

    private func observe(_ name: Notification.Name, _ handle: @escaping @MainActor (PrivacyShieldWindows, UIScene?) -> Void) {
        // UIKit posts scene and application notifications on the main thread,
        // and a nil queue runs the block there, synchronously with the post.
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
            let scene = note.object as? UIScene
            MainActor.assumeIsolated {
                guard let self else { return }
                handle(self, scene)
            }
        })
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
