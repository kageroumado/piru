import Foundation
import Testing
@testable import Piru

/// The record of a merge this device can still undo: what it holds, when it lapses, and the
/// notice another device's undo leaves on it.
@Suite("Sync: the merge a device can undo")
struct SyncMergeUndoTests {
    private let defaults: UserDefaults
    private let suiteName = "piru.tests.merge-undo.\(UUID().uuidString)"
    private let folder: URL
    private let journal = UUID()
    private let merged = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("merge-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// A record whose copy is on disk.
    @discardableResult
    private func record(devices: [String] = ["Sam's iPhone"]) throws -> SyncMergeUndo {
        let undo = SyncMergeUndo(journal: journal, mergedAt: merged, copy: "default.store.premerge-1800000000", devices: devices)
        try Data("copy".utf8).write(to: folder.appendingPathComponent(undo.copy))
        SyncMergeUndoStore.record(undo, defaults: defaults)
        return undo
    }

    private func current(after interval: TimeInterval = 60) -> SyncMergeUndo? {
        SyncMergeUndoStore.current(now: merged.addingTimeInterval(interval), defaults: defaults, storeFolder: folder)
    }

    @Test
    func `A merge is on offer for seven days, with its copy and the other devices' names`() throws {
        let undo = try record()
        #expect(current() == undo)
        #expect(undo.availableUntil == merged.addingTimeInterval(7 * 24 * 3600))
        #expect(SyncMergeUndoStore.copyURL(of: undo, storeFolder: folder).lastPathComponent == undo.copy)
        #expect(current(after: SyncMergeUndo.window - 1) == undo)

        // Past the window it is forgotten, and stays forgotten for an earlier clock.
        #expect(current(after: SyncMergeUndo.window) == nil)
        #expect(defaults.data(forKey: SyncMergeUndoStore.key) == nil)
        #expect(current() == nil)
    }

    @Test
    func `A merge whose copy is gone is no longer offered`() throws {
        let undo = try record()
        try FileManager.default.removeItem(at: folder.appendingPathComponent(undo.copy))
        #expect(current() == nil)
        #expect(defaults.data(forKey: SyncMergeUndoStore.key) == nil)
    }

    @Test
    func `Another device's undo is shown on the merge it shares, until the person keeps the journal`() throws {
        try record()
        let now = merged.addingTimeInterval(3600)
        // An undo of some other journal's merge says nothing here.
        #expect(!SyncMergeUndoStore.noteUndone(by: "Mac", journal: UUID(), now: now, defaults: defaults, storeFolder: folder))
        #expect(current()?.undoneBy == nil)

        #expect(SyncMergeUndoStore.noteUndone(by: "Sam's iPhone", journal: journal, now: now, defaults: defaults, storeFolder: folder))
        #expect(current()?.undoneBy == "Sam's iPhone")

        // Keeping the merged journal takes the notice away and leaves the undo on offer.
        SyncMergeUndoStore.dismissNotice(now: now, defaults: defaults, storeFolder: folder)
        let kept = try #require(SyncMergeUndoStore.current(now: now, defaults: defaults, storeFolder: folder))
        #expect(kept.undoneBy == nil)
        #expect(kept.devices == ["Sam's iPhone"])
    }

    @Test
    func `With no merge on record, a notice and a clear do nothing`() {
        #expect(!SyncMergeUndoStore.noteUndone(by: "Mac", journal: journal, defaults: defaults, storeFolder: folder))
        SyncMergeUndoStore.dismissNotice(defaults: defaults, storeFolder: folder)
        SyncMergeUndoStore.clear(defaults: defaults)
        #expect(current() == nil)
    }
}
