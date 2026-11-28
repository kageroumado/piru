import Foundation
import Testing
@testable import Piru

@Suite("Privacy — Data & Storage while the decoy shows")
@MainActor
struct DecoyDataStorageTests {
    @Test
    func `Delete Everything from the decoy keeps the hidden profiles' reminders`() {
        let owner = ProfileRegistry.ownerID()
        let alice = UUID()
        let decoy = UUID()
        let behind: Set<UUID> = [owner, alice]
        // Kept: everything of the profiles behind the decoy.
        #expect(AllDataDeletion.isKept("piru.notif.routine.Concerta", behind))
        #expect(AllDataDeletion.isKept("routineReminder_Concerta", behind))
        #expect(AllDataDeletion.isKept("piru.notif.\(alice.uuidString.lowercased()).routine.Vitamin D", behind))
        // Removed: the decoy's own.
        #expect(!AllDataDeletion.isKept("piru.notif.\(decoy.uuidString.lowercased()).routine.Magnesium", behind))
        #expect(!AllDataDeletion.isKept("piru.notif.\(decoy.uuidString.lowercased()).checkIn.\(UUID().uuidString).1", behind))
    }

    @Test
    func `The Mac's profile menu and the storage page read only what the lens shows`() throws {
        let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
        let menu = try String(
            contentsOf: root.appendingPathComponent("Piru/Views/Profiles/ProfileCommands+macOS.swift"), encoding: .utf8,
        )
        // The menu lists `profiles` and shows itself by `hasMultipleProfiles`:
        // one person in the decoy journal, so no list and no avatar.
        #expect(menu.contains("directory.hasMultipleProfiles"))
        #expect(menu.contains("directory.profiles"))
        for past in ["hiddenProfiles", "decoyProfile", "loadAll(", "registry"] {
            #expect(!menu.contains(past), "the Mac profile menu reads \(past)")
        }

        let fixture = try LensFixture()
        try fixture.directory.addProfile(name: "Alice")
        try fixture.directory.addDecoyProfile()
        #expect(fixture.directory.hasMultipleProfiles)
        try fixture.show(.decoy)
        #expect(!fixture.directory.hasMultipleProfiles)
        #expect(fixture.directory.profiles.count == 1)

        let model = try String(
            contentsOf: root.appendingPathComponent("Piru/Views/Settings/DataStorageModel.swift"), encoding: .utf8,
        )
        // Recovery copies are the owner's store's; the decoy lists none.
        #expect(model.contains("showsOwnJournal ? await Task.detached { StoreRecovery.recoverableStores() }.value : []"))
    }
}
