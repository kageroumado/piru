#if os(iOS)
    import Foundation
    import Testing
    @testable import Piru

    @Suite("Privacy — the watch while the decoy shows")
    @MainActor
    struct DecoyWatchTests {
        @Test
        func `The watch's journal is the owner's, and the decoy's while the decoy shows`() throws {
            let fixture = try LensFixture()
            let directory = fixture.directory
            let owner = directory.owner
            let alice = try directory.addProfile(name: "Alice")
            let decoy = try directory.addDecoyProfile()

            #expect(PhoneSyncCoordinator.watchJournalID(directory: directory) == owner.id)
            // Another profile's journal open: the watch stays the owner's.
            _ = directory.activate(alice.id)
            #expect(PhoneSyncCoordinator.watchJournalID(directory: directory) == owner.id)

            // The decoy shows: its manifest goes to the wrist, and a dose
            // logged there lands in its store.
            try fixture.show(.decoy)
            #expect(PhoneSyncCoordinator.watchJournalID(directory: directory) == decoy.id)
            #expect(directory.container(for: PhoneSyncCoordinator.watchJournalID(directory: directory), writable: true) === directory.activeContainer)

            try fixture.show(.real)
            #expect(PhoneSyncCoordinator.watchJournalID(directory: directory) == owner.id)
        }
    }
#endif
