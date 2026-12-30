import AppKit
import Observation
import os
import ServiceManagement
import SwiftUI

/// The calls Settings ▸ Menu Bar makes on the login item: `SMAppService.mainApp`
/// in the app, a stand-in in tests.
protocol LoginItemControl {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemControl {}

/// Whether Piru shows in the menu bar, and whether it opens at login.
///
/// The first is kept on this Mac alone (``DeviceOnlyDefaults``): never synced,
/// exported or backed up. The second is macOS's own record, read back from
/// the login item, so a removal in System Settings shows here.
@Observable
@MainActor
final class MenuBarSettings {
    static let shared = MenuBarSettings()

    static let shownKey = "menuBar.shown"

    private(set) var isShown: Bool
    /// The login item as macOS reports it.
    private(set) var loginItem: SMAppService.Status

    /// Runs after ``isShown`` changed: the item joins or leaves the menu bar.
    @ObservationIgnored var shownChanged: @MainActor (Bool) -> Void = { _ in }

    @ObservationIgnored private let store: any ChoiceStore
    @ObservationIgnored private let login: any LoginItemControl

    init(store: any ChoiceStore = DeviceOnlyDefaults.shared, login: any LoginItemControl = SMAppService.mainApp) {
        self.store = store
        self.login = login
        isShown = store.bool(forKey: Self.shownKey)
        loginItem = login.status
    }

    /// Opening at login follows the item: it is on only while the item shows.
    var opensAtLogin: Bool {
        isShown && loginItem == .enabled
    }

    /// The login item is registered and macOS waits for the person to allow
    /// it, or they turned it off in System Settings.
    var loginItemNeedsApproval: Bool {
        isShown && loginItem == .requiresApproval
    }

    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        store.set(shown, forKey: Self.shownKey)
        isShown = shown
        if !shown, loginItem != .notRegistered {
            setOpensAtLogin(false)
        }
        shownChanged(shown)
    }

    func setOpensAtLogin(_ opens: Bool) {
        do {
            if opens {
                try login.register()
            } else {
                try login.unregister()
            }
        } catch {
            Logger.app.error("Login item not \(opens ? "registered" : "unregistered", privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        refreshLoginItem()
    }

    /// Read the login item's status again: the person may have changed it in
    /// System Settings.
    func refreshLoginItem() {
        let status = login.status
        if status != loginItem { loginItem = status }
    }
}

// MARK: - Settings section

/// Settings ▸ Menu Bar, on the Settings page itself: one switch, and the
/// login item under it while it is on.
struct MenuBarSection: View {
    @State private var settings = MenuBarSettings.shared

    var body: some View {
        Section {
            Toggle(isOn: shownBinding) {
                Label("Show Piru in Menu Bar", systemImage: "menubar.rectangle")
            }
            if settings.isShown {
                Toggle(isOn: loginBinding) {
                    Label("Open at Login", systemImage: "power")
                }
            }
        } footer: {
            MenuBarSectionFooter(needsApproval: settings.loginItemNeedsApproval)
        }
        .onAppear { settings.refreshLoginItem() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            settings.refreshLoginItem()
        }
    }

    private var shownBinding: Binding<Bool> {
        Binding(
            get: { settings.isShown },
            set: { settings.setShown($0) },
        )
    }

    private var loginBinding: Binding<Bool> {
        Binding(
            get: { settings.opensAtLogin },
            set: { opens in
                settings.setOpensAtLogin(opens)
                if opens, settings.loginItemNeedsApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            },
        )
    }
}

private struct MenuBarSectionFooter: View {
    let needsApproval: Bool

    var body: some View {
        if needsApproval {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Piru opens at login once it is allowed in System Settings ▸ General ▸ Login Items & Extensions.")
                Button("Open Login Items") {
                    SMAppService.openSystemSettingsLoginItems()
                }
                .buttonStyle(.link)
            }
        } else {
            Text("Piru stays in the menu bar after its window closes.")
        }
    }
}
