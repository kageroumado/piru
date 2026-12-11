import Foundation
import os
import SwiftData

/// The account's journal a device that holds entries would join, for the question it asks before
/// it does: joining merges its entries into that journal, on every device the journal is on.
nonisolated struct SyncAccountMerge: Hashable, Sendable {
    let journal: UUID
    /// The journal's other active devices, by name.
    let devices: [String]
    /// The same devices by id.
    let deviceIDs: [SyncDeviceID]
    /// When the earliest of them was added to the journal.
    var since: Date?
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
    func holdsRecords() async -> Bool {
        guard let container = await journalContainer() else { return true }
        return (try? SyncJoinLocalData.hasRecords(in: ModelContext(container))) ?? true
    }

    /// ``holdsRecords()`` for the store the last start named, answered without suspending.
    func holdsRecordsInStartedStore() -> Bool {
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
    /// copy of its store aside, listed under Saved Copies as "Before a Merge". Throws
    /// ``SyncJoinLocalData/CopyFailed`` when the copy cannot be made, so the caller does not merge.
    func setAsideBeforeMerge() async throws {
        mergeCopy = nil
        guard await holdsRecords() else { return }
        do {
            mergeCopy = try StoreRecovery.setAside(reason: StoreRecovery.mergeReason)
        } catch {
            log.error("No copy before the merge: \(String(describing: error), privacy: .public)")
            throw SyncJoinLocalData.CopyFailed()
        }
    }

    /// The person's answer to ``accountMerge``. Merging sets a copy of this device's store aside
    /// and starts sync, which joins the account's journal and records the merge once this device
    /// is in it (``joinSameAccountIfAlone(stateDirectory:)``). Keeping them separate drops the
    /// account's item and starts sync on this device's own journal, which becomes the one the
    /// account's next device joins; the other journal stays on the devices that hold it, and
    /// Connect with a Code still merges the two.
    func answerAccountMerge(merging: Bool) async throws {
        guard let pending = accountMerge else { return }
        guard merging else {
            SyncSameAccount.forget(pending.journal)
            accountMerge = nil
            await resume()
            return
        }
        try await setAsideBeforeMerge()
        approvedAccountMerge = pending
        accountMerge = nil
        await resume()
    }

    /// The copy ``setAsideBeforeMerge()`` made belongs to no merge: the join did not go
    /// through, or the other journal held nothing. The copy stays under Saved Copies.
    func discardMergeCopy() {
        mergeCopy = nil
    }

    // MARK: Undoing a merge

    /// A join just merged this device's journal with the one `devices` were on (`ids`, the same
    /// devices by id), and both held entries: for ``SyncMergeUndo/window`` this device can take
    /// it back, from the copy ``setAsideBeforeMerge()`` made. A join where this device held
    /// nothing made no copy and records nothing.
    func recordMerge(journal: UUID, with devices: [String], ids: [SyncDeviceID], now: Date = Date()) {
        guard let copy = mergeCopy else { return }
        mergeCopy = nil
        SyncMergeUndoStore.record(SyncMergeUndo(
            journal: journal, mergedAt: now, copy: copy.lastPathComponent, devices: devices, partners: ids,
        ))
    }

    enum MergeUndoError: Error, Equatable {
        /// No merge is on record, its window ended, or its copy is no longer on disk.
        case unavailable
        /// The merged journal has devices besides the two that merged.
        case blocked(SyncMergeUndo.Blocked)
        /// This device could not leave the merged journal now: another reset is running, or the
        /// launch has not named the journal's store yet. Nothing changed.
        case notLeft
    }

    /// The journal this device is in, running or as its saved records name it.
    private var journalNow: UUID? {
        if let running { return running.engine.replica.journal }
        guard let stateDirectory = lastStart?.stateDirectory else { return nil }
        return Self.namedJournal(in: SyncMembershipStore(stateDirectory: stateDirectory))
    }

    /// What stands in the way of undoing the merge on record, read from the merged journal's
    /// record as this device holds it, with sync on or off. `nil` when nothing does, when no
    /// merge is on record, or when the journal's record no longer lists this device.
    func mergeUndoBlocked() -> SyncMergeUndo.Blocked? {
        guard let undo = SyncMergeUndoStore.current(), let stateDirectory = lastStart?.stateDirectory else { return nil }
        guard journalNow == undo.journal else { return nil }
        let members = running?.members ?? SyncMembershipStore(stateDirectory: stateDirectory)
        guard let device = running?.identity.device ?? (try? SyncIdentity.saved())?.device,
              let record = try? members.record(for: undo.journal), let resolved = try? record.resolve(),
              resolved.active.contains(where: { $0.device == device })
        else { return nil }
        return undo.blocked(among: resolved.active, thisDevice: device, own: Set(SyncIdentity.formerDevices()))
    }

    /// Undo This Merge: leaves the merged journal as Remove This Device does, telling its other devices
    /// why (``SyncDeviceDeparture/undoesMerge``), then puts this device's copy from before the
    /// merge in the store's place. The merged journal, with what was logged since, is moved
    /// aside as a saved copy (``StoreRecovery/mergeUndoReason``). Sync stays stopped until Piru
    /// is relaunched, which opens the restored store and founds a fresh journal from it: an
    /// engine started before then would read the merged store still open in memory. Throws
    /// ``MergeUndoError/blocked(_:)`` and changes nothing while ``mergeUndoBlocked()`` names a
    /// reason, and ``MergeUndoError/notLeft`` while this device cannot leave the merged journal
    /// now. A restore that fails leaves the merge on record, so the undo can run again.
    func undoMerge() async throws {
        guard let undo = SyncMergeUndoStore.current() else { throw MergeUndoError.unavailable }
        // The undo leaves the journal this device is in: only the merged one may be left for it.
        guard journalNow == undo.journal else {
            SyncMergeUndoStore.clear()
            throw MergeUndoError.unavailable
        }
        if let blocked = mergeUndoBlocked() { throw MergeUndoError.blocked(blocked) }
        let copy = SyncMergeUndoStore.copyURL(of: undo)
        // Held from before the leave: a start that ran while the leave awaits the network
        // would build an engine over the store about to be replaced.
        awaitsRelaunch = true
        // Leaving first: the departure goes out while this device is still a member, and
        // nothing of the restored store is sent to the merged journal.
        do {
            guard try await resetSync(leavingAccount: true, undoingMerge: true, restarting: false) else {
                throw MergeUndoError.notLeft
            }
        } catch {
            awaitsRelaunch = false
            throw error
        }
        await prepareForReplacement(.replace)
        try StoreRecovery.restore(from: copy, settingAsideAs: StoreRecovery.mergeUndoReason)
        SyncMergeUndoStore.clear()
    }
}
