import Foundation
import os
import SwiftData

/// The account's journal a device that holds entries would join, for the question it asks before
/// it does: joining merges its entries into that journal, on every device the journal is on.
nonisolated struct SyncAccountMerge: Hashable, Sendable {
    let journal: UUID
    /// The journal's active devices, by name.
    let devices: [String]
}

/// What a join that makes two journals one needs from this device first: what it holds, the
/// person's answer on the account's path, and a copy of its store from before the merge.
extension SyncCoordinator {
    /// What the owner's journal holds, as a join sends it to the other device. `nil` when the
    /// open journal is another profile's or the decoy, or the store is sealed or unavailable.
    func joinHoldings() async -> SyncJoinHoldings? {
        guard let container = await journalContainer() else { return nil }
        let owner = await MainActor.run { SyncJoinLocalData.ownerName }
        return try? SyncJoinLocalData.holdings(in: ModelContext(container), owner: owner)
    }

    /// Whether the owner's journal holds records a merge would add to another journal. A store
    /// that cannot be counted counts as holding some.
    func holdsRecords() -> Bool {
        guard let lastStart, lastStart.eligible else { return true }
        return (try? SyncJoinLocalData.hasRecords(in: ModelContext(lastStart.container))) ?? true
    }

    /// The owner's real journal: the one the launch started sync over, or, for a
    /// `piru://sync-join` that arrives before the launch reaches `start`, the open store under
    /// the conditions ``joinSetup()`` falls back on.
    private func journalContainer() async -> ModelContainer? {
        if let lastStart {
            return lastStart.eligible ? lastStart.container : nil
        }
        return await MainActor.run {
            let directory = ProfileDirectory.shared
            guard directory.offersSync, !StoreLaunchState.shared.sealedUntilUnlock,
                  !StoreLaunchState.shared.storeUnavailable,
                  let container = directory.container(for: directory.activeProfileID, writable: true),
                  !container.isLaunchFallback
            else { return nil }
            return container
        }
    }

    /// Before another journal merges with this device's: when this device holds records, sets a
    /// copy of its store aside, listed under Recoverable Copies as "Before a Merge". Throws
    /// ``SyncJoinLocalData/CopyFailed`` when the copy cannot be made, so the caller does not merge.
    func setAsideBeforeMerge() throws {
        guard holdsRecords() else { return }
        do {
            try StoreRecovery.setAside(reason: StoreRecovery.mergeReason)
        } catch {
            log.error("No copy before the merge: \(String(describing: error), privacy: .public)")
            throw SyncJoinLocalData.CopyFailed()
        }
    }

    /// The person's answer to ``accountMerge``. Merging sets a copy of this device's store aside
    /// and starts sync, which joins the account's journal; declining turns sync off here.
    func answerAccountMerge(merging: Bool) async throws {
        guard let pending = accountMerge else { return }
        guard merging else {
            UserDefaults.standard.set(false, forKey: Self.enabledKey)
            await turnedOff()
            return
        }
        try setAsideBeforeMerge()
        approvedAccountMerge = pending.journal
        accountMerge = nil
        await resume()
    }
}
