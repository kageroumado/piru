import Foundation

/// A merge of two journals that this device can still take back: when it happened, the copy of
/// this device's store from just before it, and the devices of the other journal.
///
/// Undoing restores that copy, leaves the merged journal as Remove This Device does and tells its other
/// devices (``SyncCoordinator/undoMerge()``). Each of them shows who undid it (``undoneBy``) and
/// restores its own copy only when its person asks for that there.
///
/// Only the two devices that merged hold a copy from before, so the undo is theirs alone: with
/// any other device in the merged journal it is blocked (``blocked(among:thisDevice:)``), and the
/// record and its copy stay.
nonisolated struct SyncMergeUndo: Codable, Hashable, Sendable {
    /// How long after a merge it can be undone.
    static let window: TimeInterval = 7 * 24 * 3600

    /// The journal the merge left this device in.
    let journal: UUID
    let mergedAt: Date
    /// The file name of this device's "Before a Merge" copy, beside its store.
    let copy: String
    /// The other journal's devices, by name.
    let devices: [String]
    /// The same devices by id.
    let partners: [SyncDeviceID]
    /// The device that undid the merge on its side, once its notice arrived.
    var undoneBy: String?

    var availableUntil: Date {
        mergedAt.addingTimeInterval(Self.window)
    }

    func isAvailable(now: Date = Date()) -> Bool {
        now < availableUntil
    }

    /// Why a merge on record cannot be undone on this device.
    enum Blocked: Hashable, Sendable {
        /// The merged journal has devices besides the two that merged, named here. None of them
        /// holds a copy from before the merge, so each would keep both journals' entries.
        case otherDevices([String])
    }

    /// What stands in the way of undoing this merge while `active` are the merged journal's
    /// active devices and `thisDevice` is one of them; `nil` when nothing does. The merge is
    /// two devices' to undo: this one and the one device it merged with, or this one alone once
    /// the other left. A merge with a journal of several devices is blocked while any is there.
    /// `own` are this device's earlier ids (``SyncIdentity/formerDevices(in:)``): a member under
    /// one of them is this device before a reinstall, and holds nothing to keep.
    func blocked(
        among active: [SyncMembershipRecord.Member], thisDevice: SyncDeviceID, own: Set<SyncDeviceID> = [],
    ) -> Blocked? {
        let others = active.filter { $0.device != thisDevice && !own.contains($0.device) }
        let extra = partners.count == 1 ? others.filter { $0.device != partners[0] } : others
        guard !extra.isEmpty else { return nil }
        let names = SyncMembershipRecord.Member.disambiguatedNames(in: active)
        return .otherDevices(extra.map { names[$0.device] ?? $0.displayName })
    }
}

/// Where the one merge this device can undo is kept: device-local, beside the sync switch, so it
/// outlives the sync state a reset or a removal deletes.
nonisolated enum SyncMergeUndoStore {
    static let key = "sync.mergeUndo"

    /// The merge that can still be undone. One past its window, or whose copy is no longer on
    /// disk, is forgotten here.
    static func current(
        now: Date = Date(), defaults: UserDefaults = .standard, storeFolder: URL = defaultStoreFolder,
    ) -> SyncMergeUndo? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let undo = try? JSONDecoder().decode(SyncMergeUndo.self, from: data), undo.isAvailable(now: now),
              FileManager.default.fileExists(atPath: storeFolder.appendingPathComponent(undo.copy).path)
        else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return undo
    }

    /// The copy `undo` restores.
    static func copyURL(of undo: SyncMergeUndo, storeFolder: URL = defaultStoreFolder) -> URL {
        storeFolder.appendingPathComponent(undo.copy)
    }

    /// A merge just happened: it replaces any earlier one, whose copy stays under Saved Copies.
    static func record(_ undo: SyncMergeUndo, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(undo) else { return }
        defaults.set(data, forKey: key)
    }

    /// `device` undid the merge into `journal` on its side. Answers whether this device holds
    /// that merge and now shows the notice.
    @discardableResult
    static func noteUndone(
        by device: String, journal: UUID, now: Date = Date(), defaults: UserDefaults = .standard,
        storeFolder: URL = defaultStoreFolder,
    ) -> Bool {
        guard var undo = current(now: now, defaults: defaults, storeFolder: storeFolder), undo.journal == journal else {
            return false
        }
        undo.undoneBy = device
        record(undo, defaults: defaults)
        return true
    }

    /// The person keeps the merged journal: the notice goes, and the merge can still be undone
    /// until its window ends.
    static func dismissNotice(
        now: Date = Date(), defaults: UserDefaults = .standard, storeFolder: URL = defaultStoreFolder,
    ) {
        guard var undo = current(now: now, defaults: defaults, storeFolder: storeFolder), undo.undoneBy != nil else { return }
        undo.undoneBy = nil
        record(undo, defaults: defaults)
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    static var defaultStoreFolder: URL {
        StoreRecovery.ownerStoreURL().deletingLastPathComponent()
    }
}
