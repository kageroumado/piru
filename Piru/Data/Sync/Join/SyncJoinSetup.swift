import CryptoKit
import Foundation
import SwiftData

/// What this device holds that a join must ask about before it goes ahead.
nonisolated enum SyncJoinLocalData {
    /// The copy a merge sets aside first could not be made.
    struct CopyFailed: Error {}

    /// The owner's name as a join sends it: empty while it is still the name every install
    /// starts with, which says nothing about whose journal this is.
    @MainActor static var ownerName: String {
        let name = ProfileDirectory.shared.owner.name
        return name == ProfileRegistry.defaultOwnerName ? "" : name
    }

    /// The owner profile's sharing identity as a join sends it, minted the first time it is
    /// asked for. `nil` when the Keychain gives none or the owner's name cleans to nothing.
    @MainActor static var ownerSharing: SyncJoinSharing? {
        let owner = ProfileDirectory.shared.owner
        guard let identity = try? ShareIdentityStore.shared.identity(for: owner.id) else { return nil }
        let sharing = SyncJoinSharing(PairingCode(identity: identity, profile: owner))
        return sharing.pairingCode == nil ? nil : sharing
    }

    /// What the store holds, as the other device's merge question shows it.
    static func holdings(
        in context: ModelContext, owner: String, sharing: SyncJoinSharing? = nil,
    ) throws -> SyncJoinHoldings {
        try SyncJoinHoldings(
            owner: owner, entries: count(DoseEntry.self, in: context), sessions: count(Session.self, in: context),
            medications: count(DailyDoseItem.self, in: context), hasRecords: hasRecords(in: context), sharing: sharing,
        )
    }

    /// Whether the store holds any synced record (`SyncStore.recordTypes`). Only a device with none
    /// joins a camera-scanned code without a last confirmation question.
    static func hasRecords(in context: ModelContext) throws -> Bool {
        // The settings singletons exist on every device that has launched once, and a join takes
        // the journal's values for them: they are no entries to ask about.
        let entries = SyncStore.recordTypes.filter { $0 != UserProfileRecord.self && $0 != NotificationPreferences.self }
        for type in entries where try count(type, in: context) > 0 {
            return true
        }
        return false
    }

    private static func count<Record: SyncRecord>(_: Record.Type, in context: ModelContext) throws -> Int {
        try context.fetchCount(FetchDescriptor<Record>())
    }
}

/// What a join on this device runs over: the link to the other device, this device as the code
/// exchange names it, and what installs the welcome once the person confirms.
struct SyncJoinSetup {
    let link: SyncJoinLink
    let me: SyncJoinParty
    /// The private half of `me`'s agreement key, which opens the other device's sealed holdings.
    let agreementKey: Curve25519.KeyAgreement.PrivateKey
    /// What this device's journal holds, sent sealed to the other device.
    let holdings: SyncJoinHoldings
    /// Saves the joined journal's record and sync state, turns sync on and starts it. The
    /// confirmation is the exchange the welcome answered.
    let install: (VerifiedSyncJoinWelcome, SyncJoinConfirmation) async throws -> Void
    /// The people paired on this device, for a join that ends as a share.
    var people = SyncJoinPeople()

    /// This device's setup, with sync off or on. Turns nothing on. `nil` while this device
    /// cannot count what its journal holds, which every join sends.
    static func current() async -> Self? {
        guard let (identity, stateDirectory) = try? await SyncCoordinator.shared.joinSetup(),
              let link = SyncJoinLink.current(identity: identity),
              let holdings = await SyncCoordinator.shared.joinHoldings()
        else { return nil }
        let me = SyncJoinParty(identity, name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform)
        return Self(link: link, me: me, agreementKey: identity.agreementKey, holdings: holdings) { verified, confirmation in
            // A device that holds records keeps a copy of them from before the merge, or does not merge.
            try await SyncCoordinator.shared.setAsideBeforeMerge()
            let members = SyncMembershipStore(stateDirectory: stateDirectory)
            // If this device was solo in its own journal and is joining another, free the
            // iCloud Keychain slot so the joined journal can occupy it.
            if let prior = SyncCoordinator.namedJournal(in: members), prior != verified.welcome.record.journal,
               let oldRecord = try? members.record(for: prior),
               let resolved = try? oldRecord.resolve(),
               resolved.active.count <= 1 {
                SyncSameAccount.forget(prior)
            }
            // A record this device founded under the joined journal's id is replaced by the
            // install: the account's item that names that founding goes with it, and sync stops
            // first, so a pass in flight writes nothing of it back.
            let joined = verified.welcome.record
            if let held = try? members.record(for: joined.journal), held.anchor != joined.anchor {
                SyncSameAccount.forget(joined.journal, founding: held.anchor)
            }
            await SyncCoordinator.shared.stop()
            do {
                try members.install(verified, device: identity.device, stateDirectory: stateDirectory)
            } catch {
                await SyncCoordinator.shared.discardMergeCopy()
                throw error
            }
            // On record before sync restarts and merges: an undo the other device sends at once
            // finds the merge it undoes. A journal that held nothing is no merge to undo.
            if confirmation.hostHoldings.hasRecords {
                await SyncCoordinator.shared.recordMerge(
                    journal: confirmation.journal, with: [confirmation.host.name], ids: [confirmation.host.device],
                )
            } else {
                await SyncCoordinator.shared.discardMergeCopy()
            }
            Defaults[.syncEnabled] = true
            SyncCoordinator.clearRemoval()
            SyncCoordinator.clearSameAccountWait()
            await SyncCoordinator.shared.restart()
        }
    }
}
