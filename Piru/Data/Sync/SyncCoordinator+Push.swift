import Foundation
import os
import SwiftData

/// Waking through push while sync runs over the relay: the relay pushes a content-free wake when
/// something arrives in this device's mailbox, and the device runs a pass.
extension SyncCoordinator {
    /// Asks the host's push provider for this device's token while sync runs over the relay, and
    /// immediately retries registering any already-cached token (e.g. after an earlier offline
    /// launch or `turnOn()`).
    func wantPush() async {
        guard running?.transport is SyncRelayTransport, Self.isEnabled else { return }
        await MainActor.run { SyncPushHost.provider?.requestToken() }
        if SyncPushRegistration.shared.token != nil {
            await registerPush()
        }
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

    /// Remove This Device moves this device to a new mailbox: the old one stops waking it.
    func unregisterPush() async {
        guard let relay = running?.transport as? SyncRelayTransport else { return }
        do {
            try await SyncPushRegistration.shared.unregister(over: relay)
        } catch {
            log.error("Push token not deleted: \(String(describing: error), privacy: .public)")
        }
    }

    /// Handles a silent push wake in the background without starting foreground `watch()` or
    /// `listen()` loops, running a single pass (joined with any pass already in flight) and
    /// answering whether new data actually landed.
    func runBackgroundPushPass(container: ModelContainer, eligible: Bool, stateDirectory: URL) async -> Bool {
        lastStart = StartRequest(container: container, eligible: eligible, stateDirectory: stateDirectory)
        guard eligible, Self.isEnabled, !awaitsRelaunch else { return false }
        let wasRunning = running != nil
        if running?.container != ObjectIdentifier(container) {
            stop()
            let token = generation
            guard await joinSameAccountIfAlone(stateDirectory: stateDirectory), token == generation, Self.isEnabled,
                  running == nil
            else { return false }
            guard let engine = makeEngine(container: container, stateDirectory: stateDirectory) else { return false }
            await announce(engine)
        }
        await SyncWake.passAndWait(pass: { await self.pass() }, inFlight: { self.passInFlight })
        let merged = lastPassMergedChanges
        if !wasRunning {
            stopListening()
        }
        return merged
    }

    /// A push arrived while sync is already running: one pass, joined with a pass already running.
    /// Answers whether any new data landed.
    func pushArrived() async -> Bool {
        guard running != nil else { return false }
        await SyncWake.passAndWait(pass: { await self.pass() }, inFlight: { self.passInFlight })
        return lastPassMergedChanges
    }
}
