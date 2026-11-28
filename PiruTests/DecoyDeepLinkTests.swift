import Foundation
import Testing
@testable import Piru

@Suite("Privacy — links while the decoy shows")
@MainActor
struct DecoyDeepLinkTests {
    private func link(_ profile: UUID) throws -> URL {
        try DeepLink.tagging(#require(URL(string: "piru://day")), profile: profile)
    }

    @Test
    func `A link that names a hidden profile goes nowhere`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let owner = directory.owner
        let alice = try directory.addProfile(name: "Alice")
        let friend = try directory.savePerson(
            personID: UUID(), name: "Friend", avatar: .monogram(for: "Friend"), publicKey: Data(repeating: 1, count: 32),
        )
        let decoy = try directory.addDecoyProfile()

        var routed: [URL] = []
        func open(_ url: URL) {
            ProfileSwitcher.open(url, directory: directory) { routed.append($0) }
        }

        // The user's own journal: its own links work, the decoy's do not exist.
        #expect(ProfileSwitcher.canOpen(alice.id, directory: directory))
        #expect(ProfileSwitcher.canOpen(friend.id, directory: directory))
        #expect(ProfileSwitcher.canOpen(PiruProfile.legacyOwnerID, directory: directory))
        #expect(!ProfileSwitcher.canOpen(decoy.id, directory: directory))
        try open(link(owner.id))
        try open(link(friend.id))
        try open(link(decoy.id))
        #expect(routed.count == 2)

        // The decoy journal: every real profile's link, and a paired
        // person's, is refused. A link that names nobody opens as it is.
        try fixture.show(.decoy)
        routed = []
        #expect(!ProfileSwitcher.canOpen(owner.id, directory: directory))
        #expect(!ProfileSwitcher.canOpen(alice.id, directory: directory))
        #expect(!ProfileSwitcher.canOpen(friend.id, directory: directory))
        #expect(ProfileSwitcher.canOpen(decoy.id, directory: directory))
        try open(link(owner.id))
        try open(link(alice.id))
        try open(link(friend.id))
        #expect(routed.isEmpty)
        try open(link(decoy.id))
        try open(#require(URL(string: "piru://day")))
        #expect(routed.count == 2)
        #expect(directory.activeProfileID == decoy.id)
    }

    @Test
    func `A link that arrives while Piru is locked waits for the unlock`() async throws {
        let fixture = try LensFixture()
        let lockFixture = try AppLockFixture()
        try await lockFixture.launch().enable(passcode: "111111")
        let lock = lockFixture.launch()
        #expect(lock.isLocked)

        var routed: [URL] = []
        let url = try #require(URL(string: "piru://day"))
        ProfileSwitcher.open(url, directory: fixture.directory, lock: lock) { routed.append($0) }
        #expect(routed.isEmpty)

        #expect(await lock.submit("111111") == .accepted)
        #expect(routed == [url])
        // It is followed once: the next unlock opens nothing.
        lock.lock(manual: true)
        #expect(await lock.submit("111111") == .accepted)
        #expect(routed == [url])
    }
}
