import Foundation
import SwiftData
import Testing
@testable import Piru

/// A profile directory over a scratch folder, with the defaults it reads.
@MainActor
struct LensFixture {
    let directory: ProfileDirectory
    let folder: URL
    let defaults: UserDefaults
    let suiteName = "piru.tests.lens.\(UUID().uuidString)"

    init() throws {
        folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("lens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suiteName))
        directory = Self.open(folder: folder, defaults: defaults)
    }

    /// The directory a relaunch would make over the same folder and defaults.
    func relaunched() -> ProfileDirectory {
        Self.open(folder: folder, defaults: defaults)
    }

    private static func open(folder: URL, defaults: UserDefaults) -> ProfileDirectory {
        let directory = ProfileDirectory(
            directory: folder, defaults: defaults,
            identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
        ) { _, url in
            StoreRecovery.openContainer(at: url).container
        }
        directory.openActiveStore()
        return directory
    }

    /// Flip the lens and open the journal it shows, as ``DecoyJournal`` does.
    func show(_ lens: JournalLens) throws {
        directory.setLens(lens)
        let target = try #require(directory.profiles.first)
        _ = directory.activate(target.id)
    }
}

@Suite("Profiles — the journal lens")
@MainActor
struct ProfileLensTests {
    @Test
    func `Each lens shows its own profiles, owner and people, and nothing of the other's`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let owner = directory.owner
        let alice = try directory.addProfile(name: "Alice")
        let friend = try directory.savePerson(
            personID: UUID(), name: "Friend", avatar: .monogram(for: "Friend"), publicKey: Data(repeating: 1, count: 32),
        )
        let decoy = try directory.addDecoyProfile()

        // The user's own journal: the decoy is nowhere.
        #expect(directory.lens == .real)
        #expect(directory.profiles.map(\.id) == [owner.id, alice.id])
        #expect(directory.owner.id == owner.id)
        #expect(directory.people.map(\.id) == [friend.id])
        #expect(directory.everyone.map(\.id) == [owner.id, alice.id, friend.id])
        #expect(directory.profile(id: decoy.id) == nil)
        #expect(directory.container(for: decoy.id, writable: false) == nil)
        #expect(directory.activate(decoy.id) == nil)
        #expect(directory.hiddenProfiles.map(\.id) == [decoy.id])

        // The decoy journal: one person, no people, and the real ones gone.
        try fixture.show(.decoy)
        #expect(directory.profiles.map(\.id) == [decoy.id])
        #expect(directory.owner.id == decoy.id)
        #expect(directory.people.isEmpty)
        #expect(directory.everyone.map(\.id) == [decoy.id])
        #expect(!directory.hasMultipleProfiles)
        #expect(directory.activeProfile.id == decoy.id)
        #expect(directory.profile(id: alice.id) == nil)
        #expect(directory.profile(id: friend.id) == nil)
        #expect(directory.person(id: friend.id) == nil)
        #expect(directory.container(for: owner.id, writable: false) == nil)
        #expect(directory.activate(alice.id) == nil)
        #expect(directory.canonical(PiruProfile.legacyOwnerID) == decoy.id)
        #expect(Set(directory.hiddenProfiles.map(\.id)) == [owner.id, alice.id])
        // It wears the owner's name and color, so Profiles reads the same.
        #expect(directory.owner.name == owner.name)
        #expect(directory.owner.color == owner.color)
    }

    @Test
    func `The registry the widgets read follows the same lens`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let owner = directory.owner
        let alice = try directory.addProfile(name: "Alice")
        let decoy = try directory.addDecoyProfile()
        _ = directory.activate(alice.id)

        func shown() -> [UUID] {
            ProfileRegistry.load(from: fixture.folder, defaults: fixture.defaults).map(\.id)
        }
        func active() -> UUID {
            ProfileRegistry.activeProfileID(defaults: fixture.defaults, directory: fixture.folder)
        }
        #expect(shown() == [owner.id, alice.id])
        #expect(active() == alice.id)
        #expect(ProfileRegistry.hasMultipleProfiles(in: fixture.folder, defaults: fixture.defaults))

        // Flipping the lens alone moves what a launch, and a widget, opens.
        directory.setLens(.decoy)
        #expect(shown() == [decoy.id])
        #expect(active() == decoy.id)
        #expect(!ProfileRegistry.hasMultipleProfiles(in: fixture.folder, defaults: fixture.defaults))
        #expect(ProfileRegistry.activeStoreURL(defaults: fixture.defaults, directory: fixture.folder).lastPathComponent == decoy.storeFileName)
        #expect(fixture.relaunched().activeProfileID == decoy.id)

        // Back: the profile the journal was left on is the one that opens.
        directory.setLens(.real)
        #expect(active() == alice.id)

        // Owning stays with the owner's store, so per-profile keys never move.
        #expect(ProfileRegistry.ownerID(in: fixture.folder) == owner.id)
        #expect(!ProfileRegistry.isOwner(decoy.id, in: fixture.folder))
        #expect(ProfileScope.key("k", for: decoy.id) != "k")
    }

    @Test
    func `A name given to a person here survives the names they send`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let key = Data(repeating: 7, count: 32)
        let sam = try directory.savePerson(personID: UUID(), name: "Sam", avatar: .monogram(for: "Sam"), publicKey: key)
        #expect(sam.localName == nil)
        #expect(sam.theirName == "Sam")

        try directory.setLocalName("  Sam K. ", forPerson: sam.id)
        var shown = try #require(directory.person(id: sam.id))
        #expect(shown.profile.name == "Sam K.")
        #expect(shown.localName == "Sam K.")
        #expect(shown.theirName == "Sam")
        #expect(directory.profile(id: sam.id)?.name == "Sam K.")

        // They rename themselves: the name here stays, theirs follows.
        try directory.savePerson(personID: sam.id, name: "Samuel", avatar: .monogram(for: "Samuel"), publicKey: key)
        shown = try #require(directory.person(id: sam.id))
        #expect(shown.profile.name == "Sam K.")
        #expect(shown.theirName == "Samuel")
        let reloaded = try #require(fixture.relaunched().person(id: sam.id))
        #expect(reloaded.profile.name == "Sam K.")
        #expect(reloaded.theirName == "Samuel")

        // Cleared, or set to the name they already go by, they show under their own.
        try directory.setLocalName("", forPerson: sam.id)
        shown = try #require(directory.person(id: sam.id))
        #expect(shown.profile.name == "Samuel")
        #expect(shown.ownName == nil)
        try directory.setLocalName("Samuel", forPerson: sam.id)
        #expect(directory.person(id: sam.id)?.ownName == nil)
        #expect(throws: ProfileDirectory.DirectoryError.self) { try directory.setLocalName("X", forPerson: UUID()) }
    }

    @Test
    func `A rename that would read as someone else's saves nothing`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let sam = try directory.savePerson(
            personID: UUID(), name: "Sam", avatar: .monogram(for: "Sam"), publicKey: Data(repeating: 7, count: 32),
        )
        let rio = try directory.savePerson(
            personID: UUID(), name: "Rio", avatar: .monogram(for: "Rio"), publicKey: Data(repeating: 8, count: 32),
        )

        #expect(!directory.renamePerson(id: rio.id, to: "Sam"))
        #expect(directory.person(id: rio.id)?.profile.name == "Rio")

        #expect(directory.renamePerson(id: rio.id, to: "  Rio B. "))
        #expect(directory.person(id: rio.id)?.profile.name == "Rio B.")

        // Emptied while their own name is like another person's: the name given here stays.
        try directory.savePerson(personID: rio.id, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: Data(repeating: 8, count: 32))
        #expect(!directory.renamePerson(id: rio.id, to: ""))
        #expect(directory.person(id: rio.id)?.profile.name == "Rio B.")

        #expect(directory.renamePerson(id: sam.id, to: "Samantha"))
        #expect(!directory.renamePerson(id: UUID(), to: "Zed"))
    }

    @Test
    func `A newcomer looks like someone by their own name or the name given here`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let sam = try directory.savePerson(
            personID: UUID(), name: "Sam", avatar: .monogram(for: "Sam"), publicKey: Data(repeating: 7, count: 32),
        )
        try directory.setLocalName("Sam K.", forPerson: sam.id)
        let newcomer = Data(repeating: 8, count: 32)
        for name in ["Sam", "Sam K."] {
            let found = ShareReceiver.lookalike(name: name, avatar: .monogram(for: "Zed"), key: newcomer, directory: directory)
            #expect(found?.id == sam.id)
        }
        #expect(ShareReceiver.lookalike(name: "Rio", avatar: .monogram(for: "Zed"), key: newcomer, directory: directory) == nil)
    }

    @Test
    func `A write made in one lens never drops or changes the other's profiles`() async throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let owner = directory.owner
        let alice = try directory.addProfile(name: "Alice")
        let friend = try directory.savePerson(
            personID: UUID(), name: "Friend", avatar: .monogram(for: "Friend"), publicKey: Data(repeating: 1, count: 32),
        )
        let decoy = try directory.addDecoyProfile()
        try fixture.show(.decoy)

        // Added while the decoy shows: a profile and a person of the decoy's.
        let guest = try directory.addProfile(name: "Guest")
        let other = try directory.savePerson(
            personID: UUID(), name: "Other", avatar: .monogram(for: "Other"), publicKey: Data(repeating: 2, count: 32),
        )
        #expect(directory.profiles.map(\.id) == [decoy.id, guest.id])
        #expect(directory.people.map(\.id) == [other.id])

        // The real ones cannot be reached from here.
        var renamed = alice
        renamed.name = "Renamed"
        #expect(throws: ProfileDirectory.DirectoryError.self) { try directory.update(renamed) }
        #expect(throws: ProfileDirectory.DirectoryError.self) { try directory.deleteProfile(id: alice.id) }
        await #expect(throws: ProfileDirectory.DirectoryError.self) { try await directory.removePerson(id: friend.id) }
        #expect(throws: ProfileDirectory.DirectoryError.self) { try directory.deleteProfile(id: decoy.id) }
        #expect(throws: (any Error).self) {
            try directory.savePerson(personID: friend.id, name: "Friend", avatar: .monogram(for: "F"), publicKey: friend.publicKey)
        }

        try fixture.show(.real)
        #expect(directory.profiles.map(\.id) == [owner.id, alice.id])
        #expect(directory.profiles.map(\.name) == [owner.name, "Alice"])
        #expect(directory.people.map(\.id) == [friend.id])
        #expect(Set(directory.hiddenProfiles.map(\.id)) == [decoy.id, guest.id])

        // Both sets are on disk, and a relaunch reads them back.
        let relaunched = fixture.relaunched()
        #expect(relaunched.profiles.map(\.id) == [owner.id, alice.id])
        #expect(ProfileRegistry.loadAll(from: fixture.folder).count == 4)
    }

    @Test
    func `Removing the decoy journal deletes its files and leaves the real ones`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let alice = try directory.addProfile(name: "Alice")
        _ = try #require(directory.container(for: alice.id, writable: true))
        let decoy = try directory.addDecoyProfile()
        let container = try #require(directory.decoyContainer())
        container.mainContext.insert(DoseEntry(substance: "Caffeine", amount: 95))
        try container.mainContext.save()
        let store = directory.storeURL(for: decoy)
        #expect(FileManager.default.fileExists(atPath: store.path))

        // The real stores leave device backups only when Piru's own backup
        // can restore them; the decoy's never are in one.
        #expect(!directory.backedUpStoreFileNames.contains(decoy.storeFileName))
        #expect(directory.backedUpStoreFileNames.contains(alice.storeFileName))
        #expect(directory.decoyStoreFileNames == [decoy.storeFileName])
        let decoyFiles = try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path)
            .filter { $0.hasPrefix(decoy.storeFileName) }
        #expect(decoyFiles.contains(decoy.storeFileName))
        for name in decoyFiles {
            #expect(DeviceBackupExclusion.isExcluded(fixture.folder.appendingPathComponent(name)), "\(name)")
        }
        #expect(!DeviceBackupExclusion.isExcluded(directory.storeURL(for: alice)))

        try directory.removeDecoyJournal()
        #expect(directory.decoyProfile == nil)
        let left = try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path)
        #expect(!left.contains { $0.hasPrefix(decoy.storeFileName) })
        #expect(left.contains(alice.storeFileName))
        #expect(directory.profiles.count == 2)
    }

    @Test
    func `The registry a device backup carries stays in the older format, and the decoy's is kept apart`() throws {
        let fixture = try LensFixture()
        let shared = fixture.folder.appendingPathComponent(ProfileRegistry.fileName)
        let deviceOnly = ProfileRegistry.deviceOnlyFolder(in: fixture.folder).appendingPathComponent(ProfileRegistry.fileName)
        func object(_ url: URL) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        }
        func ids(_ url: URL) throws -> [String] {
            try #require(object(url)["profiles"] as? [[String: Any]]).compactMap { $0["id"] as? String }
        }
        let alice = try fixture.directory.addProfile(name: "Alice")
        #expect(try object(shared)["version"] as? Int == 2)
        let decoy = try fixture.directory.addDecoyProfile()
        #expect(try object(shared)["version"] as? Int == 2)
        #expect(try ids(shared) == [fixture.directory.owner.id, alice.id].map(\.uuidString))
        #expect(try object(deviceOnly)["version"] as? Int == 3)
        #expect(try ids(deviceOnly) == [decoy.id.uuidString])
        #expect(DeviceBackupExclusion.isExcluded(ProfileRegistry.deviceOnlyFolder(in: fixture.folder)))
        try fixture.directory.removeDecoyJournal()
        #expect(try ids(deviceOnly).isEmpty)
        #expect(try ids(shared).count == 2)
    }

    // MARK: - Every reader goes through the lens

    /// What sees past the lens, and the only files that may use it.
    private static let behindTheLens: [String: Set<String>] = [
        "ProfileRegistry.loadAll(": ["ProfileRegistry.swift", "ProfileDirectory.swift"],
        "PeopleRegistry.load(": ["ProfileDirectory.swift"],
        ".setLens(": ["ProfileDirectory.swift", "DecoyJournal.swift"],
        "PrivacySettings.setLens(": ["ProfileDirectory.swift"],
        ".decoyProfile": ["ProfileDirectory.swift", "DecoyJournal.swift"],
        ".decoyContainer(": ["ProfileDirectory.swift", "DecoyJournal.swift"],
        ".hiddenProfiles": ["ProfileDirectory.swift", "DecoyJournal.swift"],
        ".addDecoyProfile(": ["ProfileDirectory.swift", "DecoyJournal.swift"],
        ".removeDecoyJournal(": ["ProfileDirectory.swift", "DecoyJournal.swift"],
    ]

    private static func appSources(file: StaticString = #filePath) throws -> [URL: String] {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        var result: [URL: String] = [:]
        for dir in ["Piru", "Shared", "PiruWidget", "PiruLiveActivityExtension"] {
            guard let walker = FileManager.default.enumerator(at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                result[url] = try String(contentsOf: url, encoding: .utf8)
            }
        }
        #expect(result.count > 100, "source scan found too few files at \(root.path)")
        return result
    }

    @Test
    func `Nothing outside the directory and the decoy journal sees past the lens`() throws {
        for (url, text) in try Self.appSources() {
            for (needle, allowed) in Self.behindTheLens where text.contains(needle) {
                #expect(
                    allowed.contains(url.lastPathComponent),
                    "\(url.lastPathComponent) uses \(needle), which sees past the journal lens",
                )
            }
        }
    }

    @Test
    func `The directory's lists are derived through the lens, with the whole registry kept private`() throws {
        let sources = try Self.appSources()
        let directory = try #require(sources.first { $0.key.lastPathComponent == "ProfileDirectory.swift" }?.value)
        #expect(directory.contains("private var registry: [PiruProfile]"))
        #expect(directory.contains("private var pairedPeople: [PiruPerson]"))
        #expect(directory.contains("ProfileRegistry.visible(registry, lens: lens)"))
        // The lists every caller reads hold no storage of their own.
        for stored in ["private(set) var profiles", "private(set) var people", "var profiles: [PiruProfile] =", "var people: [PiruPerson] ="] {
            #expect(!directory.contains(stored), "ProfileDirectory stores \(stored)")
        }
        // Outside the two files, the unlensed registry is never read.
        for (url, text) in sources where !["ProfileRegistry.swift", "ProfileDirectory.swift"].contains(url.lastPathComponent) {
            #expect(!text.contains("loadAll("), "\(url.lastPathComponent) reads every profile, past the lens")
        }
    }
}
