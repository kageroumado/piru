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
        let (owner, sharing) = await MainActor.run { (SyncJoinLocalData.ownerName, SyncJoinLocalData.ownerSharing) }
        return try? SyncJoinLocalData.holdings(in: ModelContext(container), owner: owner, sharing: sharing)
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
        mergeCopy = nil
        guard holdsRecords() else { return }
        do {
            mergeCopy = try StoreRecovery.setAside(reason: StoreRecovery.mergeReason)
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
        // The account's journal has devices that sync, so it counts as holding entries.
        recordMerge(journal: pending.journal, with: pending.devices)
        approvedAccountMerge = pending.journal
        accountMerge = nil
        await resume()
    }

    // MARK: Undoing a merge

    /// A join just merged this device's journal with the one `devices` were on, and both held
    /// entries: for ``SyncMergeUndo/window`` this device can take it back, from the copy
    /// ``setAsideBeforeMerge()`` made. A join where this device held nothing made no copy and
    /// records nothing.
    func recordMerge(journal: UUID, with devices: [String], now: Date = Date()) {
        guard let copy = mergeCopy else { return }
        mergeCopy = nil
        SyncMergeUndoStore.record(SyncMergeUndo(journal: journal, mergedAt: now, copy: copy.lastPathComponent, devices: devices))
    }

    enum MergeUndoError: Error {
        /// No merge is on record, its window ended, or its copy is no longer on disk.
        case unavailable
    }

    /// Undo This Merge: leaves the merged journal as Reset Sync does, telling its other devices
    /// why (``SyncDeviceDeparture/undoesMerge``), then puts this device's copy from before the
    /// merge in the store's place. The merged journal, with what was logged since, is moved
    /// aside as a saved copy (``StoreRecovery/mergeUndoReason``). Piru must be relaunched to
    /// open the restored store; sync then founds a fresh journal from it.
    func undoMerge() async throws {
        guard let undo = SyncMergeUndoStore.current() else { throw MergeUndoError.unavailable }
        let copy = SyncMergeUndoStore.copyURL(of: undo)
        // Leaving first: the departure goes out while this device is still a member, and
        // nothing of the restored store is sent to the merged journal.
        try await resetSync(leavingAccount: true, undoingMerge: true)
        await prepareForReplacement(.replace)
        try StoreRecovery.restore(from: copy, settingAsideAs: StoreRecovery.mergeUndoReason)
        SyncMergeUndoStore.clear()
    }
}
