import Foundation

/// A merge of two journals that this device can still take back: when it happened, the copy of
/// this device's store from just before it, and the devices of the other journal.
///
/// Undoing restores that copy, leaves the merged journal as Reset Sync does and tells its other
/// devices (``SyncCoordinator/undoMerge()``). Each of them shows who undid it (``undoneBy``) and
/// restores its own copy only when its person asks for that there.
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
    /// The device that undid the merge on its side, once its notice arrived.
    var undoneBy: String?

    var availableUntil: Date {
        mergedAt.addingTimeInterval(Self.window)
    }

    func isAvailable(now: Date = Date()) -> Bool {
        now < availableUntil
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
