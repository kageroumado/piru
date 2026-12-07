import CryptoKit
import Foundation
import Testing
@testable import Piru

@Suite("Sync wiring: identity and folder transport")
struct SyncTransportTests {
    private func folder() -> URL {
        URL.temporaryDirectory.appending(path: "piru-sync-folder-\(UUID().uuidString)")
    }

    @Test
    func `The device identity is made once and read back the same`() throws {
        let storage = InMemorySecretStorage()
        let first = try SyncIdentity.load(from: storage)
        let again = try SyncIdentity.load(from: storage)
        #expect(first.device == again.device)
        #expect(first.signingKey.rawRepresentation == again.signingKey.rawRepresentation)
        #expect(first.agreementKey.rawRepresentation == again.agreementKey.rawRepresentation)
        #expect(try SyncIdentity.load(from: InMemorySecretStorage()).device != first.device)
        let renewed = try SyncIdentity.load(from: storage, renew: true)
        #expect(renewed.device != first.device)
        #expect(try SyncIdentity.load(from: storage).device == renewed.device)
    }

    @Test
    func `A sync state file is empty until the first save`() throws {
        let state = try SyncStateStore(url: nil)
        #expect(try state.isEmpty)
        let device = SyncDeviceID(), owner = UUID()
        var membership = SyncMembership(owner: owner)
        membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        var replica = SyncReplica(journal: UUID(), device: device)
        try state.commit(&replica)
        #expect(try !state.isEmpty)
    }

    @Test
    func `Two devices linking one folder share a journal and see each other`() throws {
        let root = folder()
        defer { try? FileManager.default.trashItem(at: root, resultingItemURL: nil) }
        let one = try SyncIdentity.load(from: InMemorySecretStorage())
        let two = try SyncIdentity.load(from: InMemorySecretStorage())
        let first = try SyncFolderTransport.link(root: root, identity: one)
        let second = try SyncFolderTransport.link(root: root, identity: two)
        #expect(first.journal == second.journal)
        #expect(second.membership.devices.keys.sorted() == [one.device, two.device].sorted())
        #expect(second.membership.devices[one.device]?.person == second.membership.owner)
        #expect(second.membership.devices[one.device]?.signingKey == one.signingKey.publicKey.rawRepresentation)
        #expect(try SyncFolderTransport.link(root: root, identity: one).membership == second.membership)
    }

    @Test
    func `Envelopes reach only their recipients, oldest first, until acknowledged`() async throws {
        let root = folder()
        defer { try? FileManager.default.trashItem(at: root, resultingItemURL: nil) }
        let (one, two, three) = (SyncDeviceID(), SyncDeviceID(), SyncDeviceID())
        let sender = SyncFolderTransport(root: root, device: one)
        try await sender.send(Data([1]), to: [two, three])
        try await sender.send(Data([2]), to: [two])
        let second = SyncFolderTransport(root: root, device: two)
        let arrived = try await second.incoming()
        #expect(arrived.map(\.envelope) == [Data([1]), Data([2])])
        #expect(try await SyncFolderTransport(root: root, device: three).incoming().map(\.envelope) == [Data([1])])
        #expect(try await sender.incoming().isEmpty)
        try await second.acknowledge([arrived[0].id])
        #expect(try await second.incoming().map(\.envelope) == [Data([2])])
    }

    @MainActor
    @Test
    func `A record another device deleted closes the screens and sheets showing it`() throws {
        let suite = "sync-nav-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gone = UUID(), kept = UUID(), session = UUID()
        let navigator = AppNavigator(
            selectedTab: .journal,
            paths: [.journal: [.session(id: kept), .entry(timestamp: .now, id: gone), .timeline]],
            sheetStack: [.sessionNoteEditor(sessionID: kept), .entryDetail(timestamp: .now, id: gone), .shareSession(sessionID: session)],
            storage: defaults, layout: TabLayoutStore(defaults: defaults),
        )
        navigator.closeJournalRecords(naming: [gone])
        #expect(navigator.path(for: .journal) == [.session(id: kept)])
        #expect(navigator.sheetStack == [.sessionNoteEditor(sessionID: kept)])
        navigator.closeJournalRecords(naming: [kept])
        #expect(navigator.path(for: .journal).isEmpty)
        #expect(navigator.sheetStack.isEmpty)
    }
}
