import Foundation
import Testing
@testable import Piru

/// While the decoy journal shows, nothing about public links or the owner's server does: a decoy
/// session's link would go to the real share server under the real relay, and the Server screen
/// names that relay.
@Suite("Public links while the decoy shows")
@MainActor
struct PublicLinkDecoyTests {
    @Test
    func `The owner's real journal is offered public links and the Server screen`() throws {
        let fixture = try LensFixture()
        #expect(fixture.directory.lens == .real)
        #expect(PublicShareService.isOffered(for: UUID(), directory: fixture.directory))
        #expect(SyncServerView.isOffered(directory: fixture.directory))
    }

    @Test
    func `The decoy journal is offered neither a public link nor the Server screen`() throws {
        let fixture = try LensFixture()
        _ = try fixture.directory.addDecoyProfile()
        try fixture.show(.decoy)
        #expect(!PublicShareService.isOffered(for: UUID(), directory: fixture.directory))
        #expect(!SyncServerView.isOffered(directory: fixture.directory))
    }

    @Test
    func `Another local profile may publish its sessions, but sees no server to change`() throws {
        let fixture = try LensFixture()
        let alice = try fixture.directory.addProfile(name: "Alice")
        _ = fixture.directory.activate(alice.id)
        #expect(PublicShareService.isOffered(for: UUID(), directory: fixture.directory))
        #expect(!SyncServerView.isOffered(directory: fixture.directory))
    }

    @Test
    func `Every way to the Server screen goes through its one rule`() throws {
        let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
        let read = { (path: String) in try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
        let storage = try read("Piru/Views/Settings/DevicesBackup/DataStorageView.swift")
        #expect(storage.contains("offersServer: SyncServerView.isOffered(directory: directory)"))
        let sheet = try read("Piru/Views/PublicLinks/PublicShareConfigSheet.swift")
        #expect(sheet.contains("SyncServerView.isOffered(directory: directory)"))
        let screen = try read("Piru/Views/Settings/DevicesBackup/SyncServerView.swift")
        #expect(screen.contains("if Self.isOffered(directory: directory) {"))
        #expect(screen.components(separatedBy: "SyncServerModel()").count == 2, "the model is made only behind the rule")
    }
}
