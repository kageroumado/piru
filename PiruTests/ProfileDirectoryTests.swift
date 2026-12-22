import Foundation
import SwiftData
import Testing
@testable import Piru

/// A directory over a scratch folder whose stores are real files, opened the
/// way a non-owner store opens (no recovery, which reads the real App Group).
@MainActor
func makeScratchProfileDirectory(
    identities: ShareIdentityStore = ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
) throws -> (ProfileDirectory, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("profile-dir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let defaults = try #require(UserDefaults(suiteName: "piru.tests.profile-dir.\(UUID().uuidString)"))
    let directory = ProfileDirectory(
        directory: dir, defaults: defaults, identities: identities,
        opener: { _, url in StoreRecovery.openContainer(at: url).container },
        unpairing: { _ in },
    )
    directory.openActiveStore()
    return (directory, dir)
}

@Suite("Profiles — directory")
@MainActor
struct ProfileDirectoryTests {
    @Test
    func `Adding a person writes the registry and leaves the owner active`() throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        #expect(!directory.hasMultipleProfiles)
        let alice = try directory.addProfile(name: "  Alice ")
        #expect(alice.name == "Alice")
        #expect(alice.avatar.text == "A")
        #expect(alice.color != directory.owner.color)
        #expect(directory.hasMultipleProfiles)
        #expect(directory.activeProfileID == directory.owner.id)
        #expect(ProfileRegistry.load(from: dir).map(\.id) == [directory.owner.id, alice.id])
        #expect(throws: ProfileDirectory.DirectoryError.self) { try directory.addProfile(name: "   ") }
    }

    @Test
    func `Each profile's doses stay in its own store`() throws {
        let (directory, _) = try makeScratchProfileDirectory()
        let alice = try directory.addProfile(name: "Alice")
        let ownerContext = directory.activeContainer.mainContext
        ownerContext.insert(DoseEntry(substance: "Caffeine", amount: 100))
        try ownerContext.save()

        let aliceContainer = try #require(directory.activate(alice.id))
        #expect(directory.activeProfileID == alice.id)
        #expect(directory.activeContainer === aliceContainer)
        #expect(try aliceContainer.mainContext.fetchCount(FetchDescriptor<DoseEntry>()) == 0)
        aliceContainer.mainContext.insert(DoseEntry(substance: "Methylphenidate", amount: 10))
        try aliceContainer.mainContext.save()

        let ownerAgain = try #require(directory.activate(directory.owner.id))
        let ownerDoses = try ownerAgain.mainContext.fetch(FetchDescriptor<DoseEntry>())
        #expect(ownerDoses.map(\.substance) == ["Caffeine"])
        let aliceRead = try #require(directory.container(for: alice.id, writable: false))
        #expect(try aliceRead.mainContext.fetch(FetchDescriptor<DoseEntry>()).map(\.substance) == ["Methylphenidate"])
        #expect(directory.activate(directory.owner.id) == nil)
    }

    @Test
    func `Reading a journal nobody has written creates no file`() throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        let bob = try directory.addProfile(name: "Bob")
        let container = try #require(directory.container(for: bob.id, writable: false))
        #expect(try container.mainContext.fetchCount(FetchDescriptor<DoseEntry>()) == 0)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(bob.storeFileName).path))
        #expect(directory.container(for: UUID(), writable: false) == nil)
    }

    @Test
    func `Deleting a profile deletes its store and every file beside it`() throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        let alice = try directory.addProfile(name: "Alice")
        let container = try #require(directory.container(for: alice.id, writable: true))
        container.mainContext.insert(DoseEntry(substance: "Methylphenidate", amount: 10))
        try container.mainContext.save()
        #expect(FileManager.default.fileExists(atPath: directory.storeURL(for: alice).path))
        // Where SwiftData keeps the store's external-storage values.
        let support = ProfileDirectory.externalStorageFolder(ofStore: alice.storeFileName)
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(support).appendingPathComponent("_EXTERNAL_DATA"),
            withIntermediateDirectories: true,
        )

        try directory.deleteProfile(id: alice.id)
        #expect(directory.profile(id: alice.id) == nil)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!left.contains { $0.hasPrefix(alice.storeFileName) })
        #expect(!left.contains(support))
        #expect(left.contains(StoreRecovery.storeName))
        #expect(throws: ProfileDirectory.DirectoryError.self) { try directory.deleteProfile(id: directory.owner.id) }
    }

    @Test
    func `Unpairing deletes what the person shared`() async throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        let friend = try directory.savePerson(
            personID: UUID(), name: "Friend", avatar: .monogram(for: "Friend"), publicKey: Data(repeating: 1, count: 32),
        )
        let container = try #require(directory.container(for: friend.id, writable: true))
        container.mainContext.insert(DoseEntry(substance: "Caffeine", amount: 100))
        try container.mainContext.save()
        #expect(FileManager.default.fileExists(atPath: directory.storeURL(for: friend.profile).path))

        try await directory.removePerson(id: friend.id)
        #expect(directory.person(id: friend.id) == nil)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!left.contains { $0.hasPrefix(friend.profile.storeFileName) })
        #expect(left.contains(StoreRecovery.storeName))
    }

    @Test
    func `Deleting a profile removes what was kept under its id`() throws {
        let fixture = try LensFixture()
        let alice = try fixture.directory.addProfile(name: "Alice")
        let bob = try fixture.directory.addProfile(name: "Bob")
        let searched = SearchHistoryStore.storageKey
        for key in [searched, ProfileScope.key(searched, for: alice.id), ProfileScope.key(searched, for: bob.id)] {
            fixture.defaults.set(["Ketamine"], forKey: key)
        }

        try fixture.directory.deleteProfile(id: alice.id)
        #expect(fixture.defaults.object(forKey: ProfileScope.key(searched, for: alice.id)) == nil)
        #expect(fixture.defaults.object(forKey: ProfileScope.key(searched, for: bob.id)) != nil)
        #expect(fixture.defaults.object(forKey: searched) != nil)
    }

    @Test
    func `A store an earlier build set aside is deleted at the next launch`() throws {
        let fixture = try LensFixture()
        let alice = try fixture.directory.addProfile(name: "Alice")
        _ = try #require(fixture.directory.container(for: alice.id, writable: true))
        // What deleting a profile and unpairing a person left, and a recovery
        // copy of the owner's store, which stays.
        let setAside = [PiruProfile.storeFileName(for: UUID()), PiruPerson.storeFileName(for: UUID())]
            .flatMap { store in StoreRecovery.storeSuffixes.map { "\(store).profiledelete-1764000000\($0)" } }
        let recoveryCopy = StoreRecovery.storeName + ".predelete-1764000000"
        for name in setAside + [recoveryCopy] {
            try Data("journal".utf8).write(to: fixture.folder.appendingPathComponent(name))
        }
        // The external-storage folders those stores left under their own names
        // go with them; a live store's stays.
        let orphaned = setAside.filter { $0.hasSuffix(".profiledelete-1764000000") }
            .map { ProfileDirectory.externalStorageFolder(ofStore: String($0.dropLast(".profiledelete-1764000000".count))) }
        let live = ProfileDirectory.externalStorageFolder(ofStore: alice.storeFileName)
        for folder in orphaned + [live] {
            try FileManager.default.createDirectory(
                at: fixture.folder.appendingPathComponent(folder).appendingPathComponent("_EXTERNAL_DATA"),
                withIntermediateDirectories: true,
            )
        }

        _ = fixture.relaunched()
        let left = try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path)
        #expect(!left.contains { setAside.contains($0) })
        #expect(orphaned.count == 2)
        #expect(!left.contains { orphaned.contains($0) })
        #expect(left.contains(live))
        #expect(left.contains(recoveryCopy))
        #expect(left.contains(alice.storeFileName))
        #expect(left.contains(StoreRecovery.storeName))
    }

    @Test
    func `Renaming keeps the id and the store`() throws {
        let (directory, _) = try makeScratchProfileDirectory()
        var alice = try directory.addProfile(name: "Alice")
        alice.name = "Alicia"
        alice.avatar = try #require(ProfileAvatar.emoji("🦊"))
        alice.color = .forest
        try directory.update(alice)
        let stored = try #require(directory.profile(id: alice.id))
        #expect(stored.name == "Alicia")
        #expect(stored.avatar.kind == .emoji)
        #expect(stored.color == .forest)
        #expect(stored.storeFileName == PiruProfile.storeFileName(for: alice.id))
    }
}
