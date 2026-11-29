import Foundation
import Testing
@testable import Piru

@Suite("Privacy — shares that arrive while the decoy shows", .serialized)
@MainActor
struct DecoyShareInboxTests {
    private func shareFile(_ bytes: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pirushare")
        try Data(bytes.utf8).write(to: url)
        return url
    }

    @Test
    func `A share is held unopened while the decoy shows, and kept out of device backups`() throws {
        let fixture = try LensFixture()
        try fixture.directory.addDecoyProfile()
        try fixture.show(.decoy)
        let folder = fixture.folder.appendingPathComponent("HeldShares", isDirectory: true)
        let inbox = ShareInbox.shared
        inbox.item = nil

        let first = try shareFile("sealed for the real journal")
        #expect(inbox.handle(first, directory: fixture.directory, heldFolder: folder))
        // Nothing is shown, nothing says a share arrived.
        #expect(inbox.item == nil)
        let held = ShareInbox.heldShares(in: folder)
        #expect(held.count == 1)
        #expect(try Data(contentsOf: #require(held.first)) == Data("sealed for the real journal".utf8))
        #expect(DeviceBackupExclusion.isExcluded(folder))

        // It stays held for as long as the decoy shows.
        inbox.openHeld(directory: fixture.directory, heldFolder: folder)
        #expect(inbox.item == nil)
        #expect(ShareInbox.heldShares(in: folder).count == 1)
    }

    @Test
    func `Back in the user's own journal a held share opens and leaves the hold`() throws {
        let fixture = try LensFixture()
        let folder = fixture.folder.appendingPathComponent("HeldShares", isDirectory: true)
        ShareInbox.hold(Data("not a real envelope".utf8), in: folder)
        let inbox = ShareInbox.shared
        inbox.item = nil
        defer {
            inbox.item = nil
            AppNavigator.shared.dismissAll()
        }

        inbox.openHeld(directory: fixture.directory, heldFolder: folder)
        // It was opened like any share: these bytes are no envelope, so the
        // inbox says so, and the file is gone from the hold.
        if case .failed = inbox.item {} else {
            Issue.record("the held share was not opened: \(String(describing: inbox.item))")
        }
        #expect(ShareInbox.heldShares(in: folder).isEmpty)
    }
}
