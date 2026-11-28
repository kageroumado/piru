import Foundation
import os
import SwiftData
import WatchConnectivity

/// The phone half of the Apple Watch sync. Owns the
/// `WCSession` on the iPhone: it **pushes** the favorites/recents manifest to the watch via
/// `updateApplicationContext` (latest-wins, survives the watch sleeping) and **receives**
/// watch-logged doses via `transferUserInfo`, inserting each through `WatchDoseReceiver` →
/// `DoseLogService.log`. The phone stays the single source of truth; the watch never mutates
/// the store.
///
/// `WCSessionDelegate` callbacks arrive on a background queue, so each hops to the main actor
/// before touching SwiftData or the session state.
@MainActor
final class PhoneSyncCoordinator: NSObject {
    static let shared = PhoneSyncCoordinator()

    private var container: ModelContainer?
    private var changeObserver: Task<Void, Never>?
    /// A push is asked for and not yet built (see `pushManifest`).
    private var pushPending = false

    /// Bind the coordinator to the store and activate the session. No-op on devices without
    /// WatchConnectivity (iPad, Mac), and on the launch's temporary store: the watch keeps
    /// its doses queued until a launch opens the journal, where a dose received now would be
    /// gone at the next quit. Idempotent.
    func configure(container: ModelContainer) {
        guard WCSession.isSupported(), !container.isLaunchFallback else { return }
        self.container = container
        let session = WCSession.default
        session.delegate = self
        session.activate()

        // Re-push the manifest whenever the dose log changes, so a dose logged on the phone
        // (or just received from the watch) keeps the wrist's recents current.
        changeObserver?.cancel()
        changeObserver = Task { [weak self] in
            for await _ in DoseLogService.shared.changeStream() {
                self?.pushManifest()
            }
        }
    }

    // MARK: - Phone → Watch

    /// Ask for the manifest to be pushed. One change asks more than once — a dose from the
    /// wrist through its message, its change signal, and the reminder resync that follows
    /// its commit — and the asks of a second fold into one build.
    func pushManifest() {
        guard !pushPending else { return }
        pushPending = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            self.pushPending = false
            self.pushNow()
        }
    }

    /// Build the current manifest and hand it to the OS to deliver to the watch. Latest-wins:
    /// a newer context silently replaces an undelivered one, which is exactly right for a
    /// snapshot of "your current favorites/recents."
    private func pushNow() {
        // The manifest resolves reference doses and favorite defaults from the
        // batch cache; the watch session can activate before the launch prewarm
        // lands, and a cold build here stalled the main actor. Defer once.
        guard SubstanceStore.shared.isBatchCacheWarm else {
            Task { @MainActor in
                await SubstanceStore.shared.ensureAllLoaded()
                self.pushNow()
            }
            return
        }
        guard let context = container?.mainContext else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }

        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        let tintMap = colors.tintMap

        var manifest = QuickLogManifestBuilder.build(
            in: context,
            generatedAt: Date(),
            tint: { SubstancePalette.tint(for: $0, tintMap: tintMap) },
            favoriteDefault: Self.favoriteDefault(for:),
            step: { substance, route, unit, amount in
                // Same increment the quick-log dock uses: niceStep off the library
                // reference dose when known, else the magnitude fallback.
                let reference = SubstanceLibrary.lookup(substance)?.referenceDose(route: route, unit: unit)
                return DoseStepping.step(referenceDose: reference, amount: amount)
            },
        )
        // The owner's meds, like the doses the watch sends (see `receive`).
        manifest.medDays = ProfileScope.$pinned.withValue(ProfileDirectory.shared.owner.id) {
            QuickLogManifestBuilder.medDays(in: context, now: manifest.generatedAt, displayName: \.displayName)
        }
        manifest.handledMedChange = WatchMedChange.last()
        manifest.journalGeneration = JournalResetGeneration.current()
        for index in manifest.items.indices {
            manifest.items[index].journalGeneration = manifest.journalGeneration
        }
        send(manifest)
    }

    /// Publish an empty snapshot immediately; activation retries from the empty store if offline.
    func journalWasDeleted() {
        send(QuickLogManifest(generatedAt: Date(), items: [], journalGeneration: JournalResetGeneration.current()))
    }

    private func send(_ manifest: QuickLogManifest) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated,
              let payload = manifest.applicationContext() else { return }
        do {
            try session.updateApplicationContext(payload)
            Logger.watchSync.notice("pushManifest ok: items=\(manifest.items.count) paired=\(session.isPaired) installed=\(session.isWatchAppInstalled) reachable=\(session.isReachable)")
        } catch {
            Logger.watchSync.error("pushManifest FAILED: \(error.localizedDescription) items=\(manifest.items.count) paired=\(session.isPaired) installed=\(session.isWatchAppInstalled)")
        }
    }

    /// Resolve a favorited substance's default dose from the library, for a favorite with no
    /// recent chip. nil (skip the tile) when the substance or its common range is unknown.
    private static func favoriteDefault(for favorite: FavoriteSubstance) -> QuickLogManifestBuilder.FavoriteDefault? {
        guard let substance = SubstanceLibrary.lookup(favorite.substance) else { return nil }
        let route = substance.defaultRoute
        guard let common = substance.doseRange(for: route)?.common else { return nil }
        let amount = (common.lowerBound + common.upperBound) / 2
        return .init(amount: amount, unit: substance.defaultUnit, route: route, displayName: favorite.substance)
    }

    // MARK: - Watch → Phone

    /// Handle a watch message — `kind`, a dose or an untake — the moment it arrives, in
    /// the order it came: once its delegate call returns the system never delivers it
    /// again, so it never waits in memory for anything. `change` is its number when it
    /// is a My Meds tick or untick.
    ///
    /// A watch dose is the owner's, whoever's journal is open: the container is
    /// the owner's store, and the scope keeps its reminders and store
    /// generation the owner's too.
    private func receive(_ kind: String, change: Int?, _ handle: (ModelContext, _ journalGeneration: Int) -> Any) {
        guard let context = container?.mainContext else { return }
        let outcome = ProfileScope.$pinned.withValue(ProfileDirectory.shared.owner.id) {
            handle(context, JournalResetGeneration.current())
        }
        // Count/outcome only — never the substance or amount (this is a device log).
        Logger.watchSync.notice("received watch \(kind, privacy: .public) → \(String(describing: outcome), privacy: .public)")
        // Logged or refused, the change is handled, and the next manifest answers it. A
        // dose the phone logs or removes re-pushes through the change signal, but a
        // refused one (a slot taken or skipped already, nothing to remove) changes
        // nothing: push anyway, so the watch drops its own state for the phone's.
        if let change { WatchMedChange.record(change) }
        pushManifest()
    }
}

// MARK: - WCSessionDelegate

extension PhoneSyncCoordinator: WCSessionDelegate {
    nonisolated func session(
        _: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error _: Error?,
    ) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.pushManifest() }
    }

    nonisolated func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        // Decode off the delegate queue: the dictionary isn't Sendable, but the resulting
        // payload is — so only the payload crosses onto the main actor.
        if let payload = WatchDosePayload(userInfo: userInfo) {
            Task { @MainActor in
                self.receive("dose", change: payload.medChange) { WatchDoseReceiver.ingest(payload, in: $0, journalGeneration: $1) }
            }
        } else if let untake = WatchMedUntake(userInfo: userInfo) {
            Task { @MainActor in
                self.receive("untake", change: untake.medChange) { WatchDoseReceiver.untake(untake, in: $0, journalGeneration: $1) }
            }
        }
    }

    /// Required on iOS: after a session deactivates (the user switched paired watches),
    /// reactivate so the new watch is served.
    nonisolated func sessionDidBecomeInactive(_: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
