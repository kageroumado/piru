import Foundation
import os
#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// Sync's push on Apple platforms: the APNs token goes to the relay, and a silent push from the
/// relay runs a sync pass. Content-available pushes show nothing, so they need no notification
/// permission.
@MainActor
enum RemoteWake {
    private static let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    /// The most a wake may take. iOS gives a background push about 30 s.
    private static let limit: Duration = .seconds(25)

    /// Registers APNs as sync's push provider: sync asks for a token once it runs over the relay.
    static func install() {
        SyncPushHost.provider = .apns
    }

    static func tokenArrived(_ token: Data) {
        let token = SyncPushRegistration.Token.apns(token, sandbox: PushEnvironment.isSandbox)
        Task(name: "Register push token") { await SyncCoordinator.shared.pushTokenArrived(token) }
    }

    static func registrationFailed(_ error: any Error) {
        log.error("No push token: \(String(describing: error), privacy: .public)")
    }

    /// A push arrived: answers whether a pass finished, or `nil` when none could run in time (the
    /// journal locked or unopened, or the limit passed).
    static func woken() async -> Bool? {
        guard SyncCoordinator.isConfigured, !AppIdentity.isLegacy,
              let container = ProfileDirectory.shared.openedActiveContainer
        else { return nil }
        let finished = await SyncWake.within(limit) { await AppLaunch.syncWoken(container: container) }
        #if canImport(UIKit)
            // A launch in the background for the push started the foreground long-poll with sync.
            if UIApplication.shared.applicationState != .active {
                await SyncCoordinator.shared.stopListening()
            }
        #endif
        return finished
    }
}

nonisolated extension SyncPushProvider {
    static let apns = SyncPushProvider(platform: .apns) {
        #if canImport(UIKit)
            UIApplication.shared.registerForRemoteNotifications()
        #elseif canImport(AppKit)
            NSApplication.shared.registerForRemoteNotifications()
        #endif
    }
}

nonisolated extension SyncPushRegistration.Token {
    /// An APNs token from the bytes the system hands the app delegate: lowercase hex.
    static func apns(_ token: Data, sandbox: Bool) -> Self {
        SyncPushProvider.apns.token(token.map { String(format: "%02x", $0) }.joined(), sandbox: sandbox)
    }
}

/// Which APNs environment this build's tokens belong to, read from the provisioning profile it
/// was signed with. A development profile issues sandbox tokens; an App Store or TestFlight
/// build carries no profile (iOS) or a distribution one (macOS), and its tokens are production.
/// The simulator's tokens are sandbox.
nonisolated enum PushEnvironment {
    static let isSandbox: Bool = {
        #if targetEnvironment(simulator)
            return true
        #else
            guard let url = profileURL, let profile = try? Data(contentsOf: url) else { return false }
            return environment(inProfile: profile) == "development"
        #endif
    }()

    private static var profileURL: URL? {
        #if os(macOS)
            Bundle.main.bundleURL.appending(path: "Contents/embedded.provisionprofile")
        #else
            Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        #endif
    }

    /// The `aps-environment` entitlement in a provisioning profile: the plist inside its CMS
    /// signature.
    static func environment(inProfile profile: Data) -> String? {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound ..< profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: profile[start.lowerBound ..< end.upperBound], format: nil,
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return nil }
        return (entitlements["aps-environment"] ?? entitlements["com.apple.developer.aps-environment"]) as? String
    }
}

#if canImport(UIKit)
    final class PiruAppDelegate: NSObject, UIApplicationDelegate {
        func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
            RemoteWake.tokenArrived(deviceToken)
        }

        func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
            RemoteWake.registrationFailed(error)
        }

        func application(
            _: UIApplication, didReceiveRemoteNotification _: [AnyHashable: Any],
        ) async -> UIBackgroundFetchResult {
            switch await RemoteWake.woken() {
            case true?: .newData
            case false?: .noData
            case nil: .failed
            }
        }
    }

#elseif canImport(AppKit)
    final class PiruAppDelegate: NSObject, NSApplicationDelegate {
        func application(_: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
            RemoteWake.tokenArrived(deviceToken)
        }

        func application(_: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
            RemoteWake.registrationFailed(error)
        }

        func application(_: NSApplication, didReceiveRemoteNotification _: [String: Any]) {
            Task(name: "Sync on push") { _ = await RemoteWake.woken() }
        }
    }
#endif
