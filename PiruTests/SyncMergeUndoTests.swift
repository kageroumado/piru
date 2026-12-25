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
        let undo = SyncMergeUndo(
            journal: journal, mergedAt: merged, copy: "default.store.premerge-1800000000", devices: devices,
            partners: devices.map { _ in SyncDeviceID() },
        )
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

    private func member(_ name: String, _ device: SyncDeviceID = SyncDeviceID()) -> SyncMembershipRecord.Member {
        SyncMembershipRecord.Member(
            device: device, person: UUID(), signingKey: Data(), agreementKey: Data(), name: name, platform: "iOS",
            addedBy: device, addedAt: 0, removed: false,
        )
    }

    @Test
    func `A merge is the two merged devices' to undo, and this device's alone once the other left`() {
        let mine = member("Kiri's iPhone"), partner = member("Sam's iPhone")
        let undo = SyncMergeUndo(
            journal: journal, mergedAt: merged, copy: "copy", devices: [partner.name], partners: [partner.device],
        )
        #expect(undo.blocked(among: [mine, partner], thisDevice: mine.device) == nil)
        #expect(undo.blocked(among: [mine], thisDevice: mine.device) == nil)
    }

    @Test
    func `Any other device in the merged journal blocks the undo and is named, while the record stays on offer`() throws {
        let mine = member("Kiri's iPhone"), partner = member("Sam's iPhone"), later = member("Kiri's iPad")
        let undo = SyncMergeUndo(
            journal: journal, mergedAt: merged, copy: "default.store.premerge-1800000000", devices: [partner.name],
            partners: [partner.device],
        )
        #expect(undo.blocked(among: [mine, partner, later], thisDevice: mine.device) == .otherDevices(["Kiri's iPad"]))
        // The partner gone and another device in its place: that device holds no copy either.
        #expect(undo.blocked(among: [mine, later], thisDevice: mine.device) == .otherDevices(["Kiri's iPad"]))
        // A member under this device's own earlier id is this device before a reinstall.
        #expect(undo.blocked(among: [mine, partner, later], thisDevice: mine.device, own: [later.device]) == nil)

        // Blocked or not, the record and the copy it names are kept until the window ends.
        try Data("copy".utf8).write(to: folder.appendingPathComponent(undo.copy))
        SyncMergeUndoStore.record(undo, defaults: defaults)
        #expect(current() == undo)
    }

    @Test
    func `A merge into a journal of several devices cannot be undone while any of them is there`() {
        let mine = member("Kiri's iPhone"), mac = member("Mac"), pad = member("iPad")
        let undo = SyncMergeUndo(
            journal: journal, mergedAt: merged, copy: "copy", devices: [mac.name, pad.name],
            partners: [mac.device, pad.device],
        )
        #expect(undo.blocked(among: [mac, pad, mine], thisDevice: mine.device) == .otherDevices(["Mac", "iPad"]))
        #expect(undo.blocked(among: [mac, mine], thisDevice: mine.device) == .otherDevices(["Mac"]))
        #expect(undo.blocked(among: [mine], thisDevice: mine.device) == nil)
    }

    @Test
    func `With no merge on record, a notice and a clear do nothing`() {
        #expect(!SyncMergeUndoStore.noteUndone(by: "Mac", journal: journal, defaults: defaults, storeFolder: folder))
        SyncMergeUndoStore.dismissNotice(defaults: defaults, storeFolder: folder)
        SyncMergeUndoStore.clear(defaults: defaults)
        #expect(current() == nil)
    }

    @Test
    func `Blocking devices with identical names are disambiguated in deterministic order`() {
        let first = SyncMembershipRecord.Member(
            device: SyncDeviceID(), person: UUID(), signingKey: Data(), agreementKey: Data(),
            name: "iPhone", platform: "iOS", addedBy: SyncDeviceID(), addedAt: 100, removed: false,
        )
        let second = SyncMembershipRecord.Member(
            device: SyncDeviceID(), person: UUID(), signingKey: Data(), agreementKey: Data(),
            name: "iPhone", platform: "iOS", addedBy: SyncDeviceID(), addedAt: 200, removed: false,
        )
        let mine = SyncMembershipRecord.Member(
            device: SyncDeviceID(), person: UUID(), signingKey: Data(), agreementKey: Data(),
            name: "Mac Studio", platform: "macOS", addedBy: SyncDeviceID(), addedAt: 300, removed: false,
        )
        let undo = SyncMergeUndo(
            journal: journal, mergedAt: merged, copy: "copy", devices: ["iPhone (1)", "iPhone (2)"],
            partners: [first.device, second.device],
        )
        #expect(undo.blocked(among: [first, second, mine], thisDevice: mine.device) == .otherDevices(["iPhone (1)", "iPhone (2)"]))
    }
}
