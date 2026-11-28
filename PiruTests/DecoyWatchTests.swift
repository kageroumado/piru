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

        private func payload(_ substance: String, generation: Int) -> WatchDosePayload {
            var payload = WatchDosePayload(
                id: UUID(), substance: substance, amount: 100, unit: "mg", route: "oral",
                timestamp: Date(timeIntervalSince1970: 1_700_000_000), notes: nil,
                substanceUID: nil, displayName: substance,
            )
            payload.journalGeneration = generation
            return payload
        }

        @Test
        func `A journal change starts a new generation, so a late dose is known by its journal`() throws {
            let defaults = try #require(UserDefaults(suiteName: "piru.tests.watch-binding.\(UUID().uuidString)"))
            let real = UUID()
            let decoy = UUID()

            // The first bind, and a rebind to the same journal, change nothing.
            #expect(!WatchJournalBinding.note(real, defaults: defaults))
            #expect(!WatchJournalBinding.note(real, defaults: defaults))
            let before = JournalResetGeneration.current(in: defaults)

            // The decoy takes the watch over.
            #expect(WatchJournalBinding.note(decoy, defaults: defaults))
            let during = JournalResetGeneration.current(in: defaults)
            #expect(during == before + 1)
            #expect(WatchJournalBinding.journal(ofGeneration: before, defaults: defaults) == real)
            #expect(WatchJournalBinding.journal(ofGeneration: during, defaults: defaults) == decoy)
            // Nothing was deleted: recovery's reset date is untouched.
            #expect(defaults.object(forKey: JournalResetGeneration.dateKey) == nil)

            // And gives it back.
            #expect(WatchJournalBinding.note(real, defaults: defaults))
            let after = JournalResetGeneration.current(in: defaults)
            #expect(after == during + 1)
            #expect(WatchJournalBinding.journal(ofGeneration: after, defaults: defaults) == real)
            #expect(WatchJournalBinding.journal(ofGeneration: during, defaults: defaults) == decoy)
        }

        @Test
        func `A dose made from another journal's list waits for that journal`() throws {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("held-watch-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: file) }
            let real = UUID()
            let decoy = UUID()
            let late = payload("2C-B", generation: 3)

            // It arrived while the decoy was bound: held, never logged there.
            WatchJournalBinding.hold(late, for: real, in: file)
            WatchJournalBinding.hold(late, for: real, in: file)
            #expect(DeviceBackupExclusion.isExcluded(file))
            #expect(WatchJournalBinding.takeHeld(for: decoy, from: file).isEmpty)

            // Its own journal is bound again: it comes out once.
            #expect(WatchJournalBinding.takeHeld(for: real, from: file).map(\.id) == [late.id])
            #expect(WatchJournalBinding.takeHeld(for: real, from: file).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }
#endif
