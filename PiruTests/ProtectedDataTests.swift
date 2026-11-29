import Foundation
import SwiftData
import Testing
@testable import Piru

/// A probe the test moves from locked to unlocked.
@MainActor
private final class DeviceLock {
    var isUnlocked: Bool

    init(unlocked: Bool) {
        isUnlocked = unlocked
    }

    func gate() -> ProtectedData {
        ProtectedData { self.isUnlocked }
    }
}

@MainActor
private final class LaunchFlag {
    var isSet = false
}

@Suite("Launch — protected data")
@MainActor
struct ProtectedDataTests {
    @Test
    func `Work runs at once when the files can be read`() {
        let gate = DeviceLock(unlocked: true).gate()
        var ran = 0
        gate.onAvailable { ran += 1 }
        #expect(gate.isAvailable)
        #expect(ran == 1)
    }

    @Test
    func `Work waits for the unlock, runs once and in order`() {
        let lock = DeviceLock(unlocked: false)
        let gate = lock.gate()
        var order: [String] = []
        gate.onAvailable { order.append("store") }
        gate.onAvailable { order.append("skins") }
        #expect(!gate.isAvailable)
        #expect(order.isEmpty)

        gate.refresh()
        #expect(order.isEmpty, "a refresh while still locked runs nothing")

        lock.isUnlocked = true
        gate.refresh()
        #expect(gate.isAvailable)
        #expect(order == ["store", "skins"])

        gate.refresh()
        #expect(order == ["store", "skins"], "a second refresh runs nothing again")
        gate.onAvailable { order.append("late") }
        #expect(order == ["store", "skins", "late"])
    }

    @Test
    func `A waiter resumes after the unlock's work has run`() async {
        let lock = DeviceLock(unlocked: false)
        let gate = lock.gate()
        let journalOpen = LaunchFlag()
        gate.onAvailable { journalOpen.isSet = true }
        let waiter = Task { @MainActor in
            await gate.waitUntilAvailable()
            return journalOpen.isSet
        }
        await Task.yield()
        lock.isUnlocked = true
        gate.refresh()
        #expect(await waiter.value, "the launch task sees the journal already open")
    }

    @Test
    func `The file probe reads present files and skips missing ones`() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("protected-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let missing = dir.appendingPathComponent("default.store")
        let present = dir.appendingPathComponent("profiles.json")
        #expect(ProtectedData.journalFilesAreReadable([missing]), "no file is nothing to wait for")
        try Data("{}".utf8).write(to: present)
        #expect(ProtectedData.journalFilesAreReadable([missing, present]))
    }

    // MARK: - Directory

    @Test
    func `A locked directory lists the owner alone and opens no store`() throws {
        let (written, dir) = try makeScratchProfileDirectory()
        let alice = try written.addProfile(name: "Alice")
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.protected.\(UUID().uuidString)"))
        ProfileRegistry.setActiveProfileID(alice.id, defaults: defaults, directory: dir)

        let lock = DeviceLock(unlocked: false)
        var opened: [URL] = []
        let directory = ProfileDirectory(
            directory: dir,
            defaults: defaults,
            identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
            protectedData: lock.gate(),
        ) { _, url in
            opened.append(url)
            return StoreRecovery.openContainer(at: url).container
        }

        #expect(directory.profiles.count == 1)
        #expect(directory.openedActiveContainer == nil)
        #expect(directory.container(for: alice.id, writable: true) == nil)
        #expect(directory.container(for: written.owner.id, writable: false) == nil)
        #expect(directory.activate(alice.id) == nil)
        #expect(opened.isEmpty, "nothing opens a store before the unlock")
    }

    @Test
    func `After the unlock the directory reads the registry and opens the active store`() throws {
        let (written, dir) = try makeScratchProfileDirectory()
        let alice = try written.addProfile(name: "Alice")
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.protected.\(UUID().uuidString)"))
        ProfileRegistry.setActiveProfileID(alice.id, defaults: defaults, directory: dir)

        let lock = DeviceLock(unlocked: false)
        let gate = lock.gate()
        var opened: [URL] = []
        let directory = ProfileDirectory(
            directory: dir,
            defaults: defaults,
            identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
            protectedData: gate,
        ) { _, url in
            opened.append(url)
            return StoreRecovery.openContainer(at: url).container
        }

        lock.isUnlocked = true
        gate.refresh()
        directory.openActiveStore()

        #expect(directory.profiles.map(\.id) == [written.owner.id, alice.id])
        #expect(directory.activeProfileID == alice.id)
        #expect(opened == [directory.storeURL(for: alice)])
        #expect(directory.openedActiveContainer != nil)
    }

    // MARK: - Registry

    @Test
    func `A registry read while its file is unreadable is not cached`() throws {
        let (written, dir) = try makeScratchProfileDirectory()
        let alice = try written.addProfile(name: "Alice")
        let file = dir.appendingPathComponent(ProfileRegistry.fileName)
        let fm = FileManager.default
        // The cache holds one registry; reading another evicts this one's.
        let (_, elsewhere) = try makeScratchProfileDirectory()
        _ = ProfileRegistry.load(from: elsewhere)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }

        #expect(ProfileRegistry.load(from: dir).count == 1, "an unreadable file answers the owner alone")

        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(
            ProfileRegistry.load(from: dir).map(\.id) == [written.owner.id, alice.id],
            "the modification date did not move, so only an uncached read finds Alice",
        )
    }

    // MARK: - In-memory fallback

    @Test
    func `Only the launch's temporary store counts as the fallback`() throws {
        let memory = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fallback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let onDisk = StoreRecovery.openContainer(at: dir.appendingPathComponent("default.store")).container
        #expect(!memory.isLaunchFallback, "an in-memory store is no fallback while the journal opened")

        let state = StoreLaunchState.shared
        let previous = state.storeUnavailable
        state.storeUnavailable = true
        defer { state.storeUnavailable = previous }
        #expect(memory.isLaunchFallback)
        #expect(!onDisk.isLaunchFallback)
    }
}
