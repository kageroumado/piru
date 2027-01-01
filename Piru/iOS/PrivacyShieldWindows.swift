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
        let host = UIHostingController(rootView: SceneShieldRoot(activity: activity) { [weak window, weak scene] scheme in
            window?.overrideUserInterfaceStyle = scene.flatMap(SwitcherAppearance.held) ?? Self.interfaceStyle(for: scheme)
        })
        host.view.backgroundColor = .clear
        window.rootViewController = host
        refresh()
    }

    func setActive(_ active: Bool) {
        activity.isActive = active
        if let scene {
            // iOS redraws the switcher card in the other appearance while the
            // app is away, and a dark phone can end up showing the light card.
            // Following the system, Piru keeps the look it left with until it
            // is back; a skin's own Light or Dark already holds every window.
            let follows = SkinStore.shared.colorScheme == .system
            SwitcherAppearance.hold(active || !follows ? nil : scene.traitCollection.userInterfaceStyle, in: scene)
        }
        refresh()
    }

    func refresh() {
        window.overrideUserInterfaceStyle = scene.flatMap(SwitcherAppearance.held)
            ?? Self.interfaceStyle(for: SkinStore.shared.colorScheme)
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

/// The light or dark a scene keeps while it is away from the foreground. Every
/// window of the scene wears it, and each writer of a window's appearance
/// defers to it until the scene is active again.
@MainActor
enum SwitcherAppearance {
    private struct Hold {
        let style: UIUserInterfaceStyle
        /// Each window's own setting from before the hold, put back after it.
        let before: [Setting]
    }

    private struct Setting {
        weak var window: UIWindow?
        let style: UIUserInterfaceStyle
    }

    private static var holds: [ObjectIdentifier: Hold] = [:]

    static func held(in scene: UIWindowScene) -> UIUserInterfaceStyle? {
        holds[ObjectIdentifier(scene)]?.style
    }

    /// Holds `style` over every window of `scene`, or with `nil` gives each
    /// window back the setting it had before.
    static func hold(_ style: UIUserInterfaceStyle?, in scene: UIWindowScene) {
        let key = ObjectIdentifier(scene)
        if let previous = holds.removeValue(forKey: key) {
            for entry in previous.before {
                entry.window?.overrideUserInterfaceStyle = entry.style
            }
        }
        guard let style else { return }
        holds[key] = Hold(style: style, before: scene.windows.map { Setting(window: $0, style: $0.overrideUserInterfaceStyle) })
        for window in scene.windows {
            window.overrideUserInterfaceStyle = style
        }
    }
}
