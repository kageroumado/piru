import Foundation
import os
import SwiftData
import UIKit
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
    /// Whose journal `container` is: the scope every watch dose is logged under.
    private var journal: UUID?
    private var changeObserver: Task<Void, Never>?

    /// Bind the coordinator to `journal`'s store and activate the session. No-op on devices
    /// without WatchConnectivity (iPad, Mac). Idempotent.
    func configure(container: ModelContainer, journal: UUID) {
        guard WCSession.isSupported() else { return }
        self.container = container
        self.journal = journal
        // Another journal took the watch over (the decoy, or the way back):
        // a new generation separates its doses from the last journal's.
        let changed = WatchJournalBinding.note(journal)
        let session = WCSession.default
        session.delegate = self
        session.activate()
        // Doses that arrived for this journal while it could not take them
        // (the other journal was bound, or it was sealed on a locked phone)
        // are logged now.
        logHeld()
        if changed {
            // The watch keeps the last manifest it was sent: it gets this
            // journal's.
            pushManifest()
        }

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

    /// Build the current manifest and hand it to the OS to deliver to the watch. Latest-wins:
    /// a newer context silently replaces an undelivered one, which is exactly right for a
    /// snapshot of "your current favorites/recents."
    func pushManifest() {
        // The manifest resolves reference doses and favorite defaults from the
        // batch cache; the watch session can activate before the launch prewarm
        // lands, and a cold build here stalled the main actor. Defer once.
        guard SubstanceStore.shared.isBatchCacheWarm else {
            Task { @MainActor in
                await SubstanceStore.shared.ensureAllLoaded()
                self.pushManifest()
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

    /// A watch dose belongs to the journal whose manifest it was logged from.
    /// One made from another journal's list (it was queued on the watch, or in
    /// flight, when the decoy took over or gave way) is held for that journal
    /// and never logged into this one.
    private func receive(_ payload: WatchDosePayload) {
        guard let journal else { return }
        // Seal When iPhone Locks: nothing writes the journal while the phone
        // is locked. The dose waits, and arrives after the unlock.
        if PrivacySettings.sealsWhenLocked(),
           StoreLaunchState.shared.sealedUntilUnlock || !UIApplication.shared.isProtectedDataAvailable {
            WatchJournalBinding.hold(payload, for: journal)
            Logger.watchSync.notice("received watch dose → held until the phone unlocks")
            return
        }
        let generation = payload.journalGeneration ?? 0
        if generation != JournalResetGeneration.current(),
           let owner = WatchJournalBinding.journal(ofGeneration: generation), owner != journal {
            WatchJournalBinding.hold(payload, for: owner)
            Logger.watchSync.notice("received watch dose → held for its own journal")
            return
        }
        log(payload)
    }

    /// Log every dose held for the bound journal. Called at each bind and
    /// when the phone unlocks.
    func logHeld() {
        guard let journal, !StoreLaunchState.shared.sealedUntilUnlock else { return }
        for var payload in WatchJournalBinding.takeHeld(for: journal) {
            // Held for this journal, whatever generation it was logged under.
            payload.journalGeneration = JournalResetGeneration.current()
            log(payload)
        }
    }

    /// Log `payload` into the bound journal, under that journal's scope: its
    /// reminders and store generation stay that profile's.
    private func log(_ payload: WatchDosePayload) {
        guard let context = container?.mainContext, let journal else { return }
        let outcome = ProfileScope.$pinned.withValue(journal) {
            WatchDoseReceiver.ingest(payload, in: context, journalGeneration: JournalResetGeneration.current())
        }
        // Count/outcome only — never the substance or amount (this is a device log).
        Logger.watchSync.notice("received watch dose → \(String(describing: outcome), privacy: .public)")
        // The received dose is a new recent; the change signal from `DoseLogService.log`
        // already re-pushes the manifest via `changeObserver`.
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
        guard let payload = WatchDosePayload(userInfo: userInfo) else { return }
        Task { @MainActor in self.receive(payload) }
    }

    /// Required on iOS: after a session deactivates (the user switched paired watches),
    /// reactivate so the new watch is served.
    nonisolated func sessionDidBecomeInactive(_: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
