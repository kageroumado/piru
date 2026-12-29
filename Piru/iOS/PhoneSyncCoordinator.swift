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
    /// A push is asked for and not yet built (see `pushManifest`).
    private var pushPending = false

    /// Bind the coordinator to `journal`'s store and activate the session. No-op on devices
    /// without WatchConnectivity (iPad, Mac), and on the launch's temporary store: the watch
    /// keeps its messages queued until a launch opens the journal, where a dose received now
    /// would be gone at the next quit. Idempotent.
    func configure(container: ModelContainer, journal: UUID) {
        guard WCSession.isSupported(), !container.isLaunchFallback else { return }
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
    ///
    /// While a linked profile shows, `container` and the custom substances that title the
    /// manifest stay the owner's (``StoreBinding/ownersWhileLinked(_:directory:)``), so the push
    /// goes out as from the owner's journal.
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
        // The bound journal's meds, like the messages the watch sends (see `receive`).
        manifest.medDays = ProfileScope.$pinned.withValue(journal ?? ProfileDirectory.shared.owner.id) {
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
    /// Called after Delete Everything emptied `deleted`'s journal and advanced the generation,
    /// which is marked as a reset: a dose the watch made from that journal's list is never logged.
    /// Another profile's journal is no concern of the watch's, which is told nothing.
    func journalWasDeleted(_ deleted: UUID) {
        guard WatchJournalBinding.noteReset(of: deleted) else { return }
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

    /// Take a watch message the moment it arrives: once its delegate call returns the
    /// system never delivers it again, so it is applied or written to the hold at once,
    /// and never waits in memory.
    ///
    /// A message belongs to the journal whose manifest it was made from. One made from
    /// another journal's list (it was queued on the watch, or in flight, when the decoy
    /// took over or gave way) is held for that journal and never applied to this one.
    private func receive(_ message: WatchMessage) {
        guard let journal else { return }
        // Seal When iPhone Locks: nothing writes the journal while the phone
        // is locked. The message waits, and arrives after the unlock.
        let sealed = PrivacySettings.sealsWhenLocked()
            && (StoreLaunchState.shared.sealedUntilUnlock || !UIApplication.shared.isProtectedDataAvailable)
        switch WatchJournalBinding.route(message, bound: journal, sealed: sealed) {
        case let .apply(stamped):
            apply(stamped)
        case let .hold(owner):
            WatchJournalBinding.hold(message, for: owner)
            Logger.watchSync.notice("received watch \(message.kind, privacy: .public) → held for \(owner == journal ? "the unlock" : "its own journal", privacy: .public)")
        case .refuse:
            refuse(message, sealed: sealed)
        }
    }

    /// Answer a message no journal takes, like a refusal in `apply`. A sealed
    /// journal cannot be read for the manifest; the next push after the
    /// unlock answers it.
    private func refuse(_ message: WatchMessage, sealed: Bool) {
        Logger.watchSync.notice("received watch \(message.kind, privacy: .public) → staleJournal")
        if let change = message.medChange { WatchMedChange.record(change) }
        if !sealed { pushManifest() }
    }

    /// Apply every message held for the bound journal, in the order they came. Called
    /// at each bind and when the phone unlocks. Each is routed again: one whose journal
    /// Delete Everything emptied since it was held is refused.
    func logHeld() {
        guard let journal, !StoreLaunchState.shared.sealedUntilUnlock else { return }
        for message in WatchJournalBinding.takeHeld(for: journal) {
            switch WatchJournalBinding.route(message, bound: journal, sealed: false) {
            case let .apply(stamped): apply(stamped)
            case let .hold(owner): WatchJournalBinding.hold(message, for: owner)
            case .refuse: refuse(message, sealed: false)
            }
        }
    }

    /// Apply `message` to the bound journal, under that journal's scope: its
    /// reminders and store generation stay that profile's.
    private func apply(_ message: WatchMessage) {
        guard let context = container?.mainContext, let journal else { return }
        let generation = JournalResetGeneration.current()
        let outcome: Applied = ProfileScope.$pinned.withValue(journal) {
            switch message {
            case let .dose(payload): .dose(WatchDoseReceiver.ingest(payload, in: context, journalGeneration: generation))
            case let .untake(untake): .untake(WatchDoseReceiver.untake(untake, in: context, journalGeneration: generation))
            }
        }
        // Count/outcome only — never the substance or amount (this is a device log).
        Logger.watchSync.notice("received watch \(message.kind, privacy: .public) → \(outcome.logged, privacy: .public)")
        // Logged or refused, the change is handled, and the next manifest answers it. A
        // dose the phone logs or removes re-pushes through the change signal, but a
        // refused one (a slot taken or skipped already, nothing to remove) changes
        // nothing: push anyway, so the watch drops its own state for the phone's.
        if let change = message.medChange { WatchMedChange.record(change) }
        pushManifest()
    }

    /// What a watch message came to, for the device log.
    private enum Applied {
        case dose(WatchDoseReceiver.Outcome)
        case untake(WatchDoseReceiver.UntakeOutcome)

        var logged: String {
            switch self {
            case let .dose(outcome): String(describing: outcome)
            case let .untake(outcome): String(describing: outcome)
            }
        }
    }
}

// MARK: - WCSessionDelegate

extension PhoneSyncCoordinator: WCSessionDelegate {
    nonisolated func session(
        _: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error _: any Error?,
    ) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.pushManifest() }
    }

    nonisolated func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        // Decode off the delegate queue: the dictionary isn't Sendable, but the resulting
        // payload is — so only the payload crosses onto the main actor.
        if let payload = WatchDosePayload(userInfo: userInfo) {
            Task { @MainActor in self.receive(.dose(payload)) }
        } else if let untake = WatchMedUntake(userInfo: userInfo) {
            Task { @MainActor in self.receive(.untake(untake)) }
        }
    }

    /// Required on iOS: after a session deactivates (the user switched paired watches),
    /// reactivate so the new watch is served.
    nonisolated func sessionDidBecomeInactive(_: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
