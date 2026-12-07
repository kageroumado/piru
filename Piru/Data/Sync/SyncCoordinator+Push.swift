import Foundation
import os

/// Waking through push while sync runs over the relay: the relay pushes a content-free wake when
/// something arrives in this device's mailbox, and the device runs a pass.
extension SyncCoordinator {
    /// Asks the host's push provider for this device's token while sync runs over the relay. The
    /// token arrives through ``pushTokenArrived(_:)``.
    func wantPush() async {
        guard running?.transport is SyncRelayTransport, Self.isEnabled else { return }
        await MainActor.run { SyncPushHost.provider?.requestToken() }
    }

    /// The system issued a push token: the relay gets it unless it already has it from this launch.
    func pushTokenArrived(_ token: SyncPushRegistration.Token) async {
        SyncPushRegistration.shared.tokenArrived(token)
        await registerPush()
    }

    func registerPush() async {
        guard Self.isEnabled, let relay = running?.transport as? SyncRelayTransport else { return }
        do {
            try await SyncPushRegistration.shared.register(over: relay)
        } catch {
            log.error("Push token not registered: \(String(describing: error), privacy: .public)")
        }
    }

    /// Reset Sync moves this device to a new mailbox: the old one stops waking it.
    func unregisterPush() async {
        guard let relay = running?.transport as? SyncRelayTransport else { return }
        do {
            try await SyncPushRegistration.shared.unregister(over: relay)
        } catch {
            log.error("Push token not deleted: \(String(describing: error), privacy: .public)")
        }
    }

    /// A push arrived: one pass, joined with a pass already running. Answers whether a pass
    /// finished.
    func pushArrived() async -> Bool {
        guard running != nil else { return false }
        let before = SyncActivity.lastPass
        await SyncWake.passAndWait(pass: { await self.pass() }, inFlight: { self.passInFlight })
        return SyncActivity.lastPass != before
    }
}
