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
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-watch-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let real = UUID()
            let decoy = UUID()
            let late = payload("2C-B", generation: 3)
            let later = payload("Ketamine", generation: 3)

            // They arrived while the decoy was bound: held, never logged there.
            // Each is its own file, so holding one never reads another.
            let arrival = Date(timeIntervalSince1970: 1_800_000_000)
            let untick = WatchMedUntake(medSlot: "slot", entryID: late.id, change: 4, timestamp: arrival, journalGeneration: 3)
            WatchJournalBinding.hold(.dose(late), for: real, in: folder, sealed: false, arrived: arrival)
            WatchJournalBinding.hold(.dose(late), for: real, in: folder, sealed: false, arrived: arrival + 1)
            WatchJournalBinding.hold(.untake(untick), for: real, in: folder, sealed: false, arrived: arrival + 2)
            WatchJournalBinding.hold(.dose(later), for: real, in: folder, sealed: true, arrived: arrival + 3)
            let files = WatchJournalBinding.heldFiles(for: real, in: folder)
            #expect(files.count == 3)
            #expect(files.allSatisfy { DeviceBackupExclusion.isExcluded($0) })
            #expect(files.allSatisfy { StoreSeal.isJournalFile($0.lastPathComponent) })
            #expect(WatchJournalBinding.takeHeld(for: decoy, from: folder).isEmpty)

            // Their own journal is bound again: each comes out once, in the
            // order it came, so the untick follows the tick it undoes.
            #expect(WatchJournalBinding.takeHeld(for: real, from: folder) == [.dose(late), .untake(untick), .dose(later)])
            #expect(WatchJournalBinding.takeHeld(for: real, from: folder).isEmpty)
            #expect(WatchJournalBinding.heldFiles(for: real, in: folder).isEmpty)
        }
    }
#endif
