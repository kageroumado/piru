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

        /// Defaults of their own, with a device-only store in a scratch folder:
        /// the watch binding is kept there, beside them.
        private func bindingDefaults() throws -> UserDefaults {
            let defaults = try #require(UserDefaults(suiteName: "piru.tests.watch-binding.\(UUID().uuidString)"))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-binding-\(UUID().uuidString)")
            DeviceOnlyDefaults.pair(defaults, in: folder)
            return defaults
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
            let defaults = try bindingDefaults()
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
        func `A real dose that reaches a locked phone while the decoy shows waits for the real journal`() throws {
            let defaults = try bindingDefaults()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-watch-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let real = UUID()
            let decoy = UUID()
            WatchJournalBinding.note(real, defaults: defaults)
            let realGeneration = JournalResetGeneration.current(in: defaults)
            let queued = WatchMessage.dose(payload("2C-B", generation: realGeneration))

            // The decoy takes the watch over, the phone locks, the real dose arrives.
            WatchJournalBinding.note(decoy, defaults: defaults)
            let decoyGeneration = JournalResetGeneration.current(in: defaults)
            for sealed in [true, false] {
                #expect(WatchJournalBinding.route(queued, bound: decoy, sealed: sealed, defaults: defaults) == .hold(real))
            }
            guard case let .hold(journal) = WatchJournalBinding.route(queued, bound: decoy, sealed: true, defaults: defaults) else { return }
            WatchJournalBinding.hold(queued, for: journal, in: folder, sealed: true)
            // The unlock logs what was held for the decoy: the real dose is not there.
            #expect(WatchJournalBinding.takeHeld(for: decoy, from: folder).isEmpty)

            // The decoy's own dose waits for the unlock in the decoy, or logs at once.
            let own = WatchMessage.dose(payload("Caffeine", generation: decoyGeneration))
            #expect(WatchJournalBinding.route(own, bound: decoy, sealed: true, defaults: defaults) == .hold(decoy))
            #expect(WatchJournalBinding.route(own, bound: decoy, sealed: false, defaults: defaults) == .apply(own))

            // A list no journal owns any more is refused, sealed or not, so the
            // unlock cannot log it under a generation it was never made for.
            let unknown = WatchMessage.dose(payload("Ketamine", generation: decoyGeneration + 7))
            for sealed in [true, false] {
                #expect(WatchJournalBinding.route(unknown, bound: decoy, sealed: sealed, defaults: defaults) == .refuse)
            }

            // Back in the real journal, the held dose comes out for it.
            WatchJournalBinding.note(real, defaults: defaults)
            #expect(WatchJournalBinding.takeHeld(for: real, from: folder) == [queued])
        }

        @Test
        func `A dose in flight while the decoy came and went is logged into its own journal`() throws {
            let defaults = try bindingDefaults()
            let real = UUID()
            let decoy = UUID()
            WatchJournalBinding.note(real, defaults: defaults)
            WatchJournalBinding.note(decoy, defaults: defaults)
            WatchJournalBinding.note(real, defaults: defaults)
            let made = JournalResetGeneration.current(in: defaults)
            let inFlight = WatchMessage.dose(payload("2C-B", generation: made))

            // Real → decoy → real while it was in flight: it arrives under a
            // newer generation of its own journal.
            WatchJournalBinding.note(decoy, defaults: defaults)
            WatchJournalBinding.note(real, defaults: defaults)
            let current = JournalResetGeneration.current(in: defaults)
            #expect(current > made)
            for sealed in [false, true] {
                let route = WatchJournalBinding.route(inFlight, bound: real, sealed: sealed, defaults: defaults)
                #expect(route == (sealed ? .hold(real) : .apply(stamped(inFlight, current))))
            }
            // Stamped for the bound journal, so the receiver takes it.
            guard case let .apply(.dose(logged)) = WatchJournalBinding.route(inFlight, bound: real, sealed: false, defaults: defaults) else { return }
            #expect(JournalResetGeneration.accepts(logged, generation: current))
        }

        @Test
        func `A dose made before Delete Everything is never logged, and the decoy's deletion spares the real journal's`() throws {
            let defaults = try bindingDefaults()
            let real = UUID()
            let decoy = UUID()
            WatchJournalBinding.note(real, defaults: defaults)
            WatchJournalBinding.note(decoy, defaults: defaults)
            WatchJournalBinding.note(real, defaults: defaults)
            let beforeDeletion = WatchMessage.dose(payload("2C-B", generation: JournalResetGeneration.current(in: defaults)))

            // Delete Everything in the real journal, then the decoy shows.
            JournalResetGeneration.advance(in: defaults)
            #expect(WatchJournalBinding.noteReset(of: real, defaults: defaults))
            WatchJournalBinding.note(decoy, defaults: defaults)
            for sealed in [false, true] {
                #expect(WatchJournalBinding.route(beforeDeletion, bound: decoy, sealed: sealed, defaults: defaults) == .refuse)
            }
            WatchJournalBinding.note(real, defaults: defaults)
            #expect(WatchJournalBinding.route(beforeDeletion, bound: real, sealed: false, defaults: defaults) == .refuse)

            // Made in the real journal, then Delete Everything in the decoy: it
            // deleted the decoy only, so the real dose is logged when real returns.
            let spared = WatchMessage.dose(payload("Ketamine", generation: JournalResetGeneration.current(in: defaults)))
            WatchJournalBinding.note(decoy, defaults: defaults)
            JournalResetGeneration.advance(in: defaults)
            #expect(WatchJournalBinding.noteReset(of: decoy, defaults: defaults))
            #expect(WatchJournalBinding.route(spared, bound: decoy, sealed: false, defaults: defaults) == .hold(real))
            WatchJournalBinding.note(real, defaults: defaults)
            let current = JournalResetGeneration.current(in: defaults)
            #expect(WatchJournalBinding.route(spared, bound: real, sealed: false, defaults: defaults) == .apply(stamped(spared, current)))
        }

        @Test
        func `Delete Everything in another profile's journal leaves the watch's journal and its doses alone`() throws {
            let defaults = try bindingDefaults()
            let owner = UUID()
            let alice = UUID()
            WatchJournalBinding.note(owner, defaults: defaults)
            let inFlight = WatchMessage.dose(payload("Caffeine", generation: JournalResetGeneration.current(in: defaults)))

            // Alice's journal is deleted: the generation advances for every journal,
            // but the owner's watch is told nothing and its dose still lands.
            JournalResetGeneration.advance(in: defaults)
            #expect(!WatchJournalBinding.noteReset(of: alice, defaults: defaults))
            let current = JournalResetGeneration.current(in: defaults)
            #expect(!WatchJournalBinding.wasEmptied(owner, after: current - 1, defaults: defaults))
            #expect(WatchJournalBinding.route(inFlight, bound: owner, sealed: false, defaults: defaults) == .apply(stamped(inFlight, current)))

            // A second deletion of Alice's journal, then the owner's own: only the
            // owner's deletion refuses what was made before it.
            JournalResetGeneration.advance(in: defaults)
            #expect(!WatchJournalBinding.noteReset(of: alice, defaults: defaults))
            #expect(WatchJournalBinding.route(inFlight, bound: owner, sealed: false, defaults: defaults) == .apply(stamped(inFlight, current + 1)))
            JournalResetGeneration.advance(in: defaults)
            #expect(WatchJournalBinding.noteReset(of: owner, defaults: defaults))
            #expect(WatchJournalBinding.route(inFlight, bound: owner, sealed: false, defaults: defaults) == .refuse)
        }

        @Test
        func `A deleted journal takes its held doses with it, and one still on its way is refused`() throws {
            let defaults = try bindingDefaults()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-watch-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let real = UUID()
            let decoy = UUID()
            WatchJournalBinding.note(real, defaults: defaults)
            let own = WatchMessage.dose(payload("2C-B", generation: JournalResetGeneration.current(in: defaults)))
            WatchJournalBinding.note(decoy, defaults: defaults)
            let late = WatchMessage.dose(payload("Caffeine", generation: JournalResetGeneration.current(in: defaults)))

            // Made from the decoy's list, it arrives once the real journal is back.
            WatchJournalBinding.note(real, defaults: defaults)
            #expect(WatchJournalBinding.route(late, bound: real, sealed: false, defaults: defaults) == .hold(decoy))
            WatchJournalBinding.hold(late, for: decoy, in: folder, sealed: false)
            WatchJournalBinding.hold(own, for: real, in: folder, sealed: false)

            // The decoy journal is removed.
            WatchJournalBinding.forget(decoy, in: folder, defaults: defaults)
            #expect(WatchJournalBinding.heldFiles(for: decoy, in: folder).isEmpty)
            #expect(WatchJournalBinding.route(late, bound: real, sealed: false, defaults: defaults) == .refuse)
            // The real journal's doses are still its own.
            #expect(WatchJournalBinding.heldFiles(for: real, in: folder).count == 1)
            let current = JournalResetGeneration.current(in: defaults)
            #expect(WatchJournalBinding.route(own, bound: real, sealed: false, defaults: defaults) == .apply(stamped(own, current)))
        }

        @Test
        func `Removing the decoy journal deletes the doses held for it`() throws {
            let fixture = try LensFixture()
            let owner = fixture.directory.owner
            let decoy = try fixture.directory.addDecoyProfile()
            for journal in [owner.id, decoy.id] {
                WatchJournalBinding.hold(.dose(payload("Caffeine", generation: 1)), for: journal, in: fixture.folder, sealed: false)
            }

            try fixture.directory.removeDecoyJournal()
            #expect(WatchJournalBinding.heldFiles(for: decoy.id, in: fixture.folder).isEmpty)
            #expect(WatchJournalBinding.heldFiles(for: owner.id, in: fixture.folder).count == 1)
        }

        private func stamped(_ message: WatchMessage, _ generation: Int) -> WatchMessage {
            var message = message
            message.journalGeneration = generation
            return message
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
