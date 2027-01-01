import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

/// A linked profile: the profile of someone who shares their journal with the owner, on screen in
/// place of the owner's. The choice lives in this process alone, sync keeps running over the
/// owner's store, and only the rows the owner authored can change.
///
/// The suites of each topic are nested here, in `LinkedProfileTests+<Topic>.swift`, and share these
/// helpers. The parent's traits reach every nested test: `.serialized` keeps all of them one at a time.
@Suite("Profiles — a linked profile on screen", .serialized, .ownLinkedProfile, .ownLinkedSharers)
@MainActor
enum LinkedProfileTests {
    struct Fixture {
        let directory: ProfileDirectory
        let folder: URL
        let defaults: UserDefaults
        let link: SyncLinkedJournal
    }

    /// A directory with one paired person whose journal is shared with the owner. Every test
    /// clears the linked profile it shows with ``tearDown()``; the link goes with the test's own
    /// defaults (``OwnLinkedSharersTrait``).
    static func makeFixture() throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("linked-profile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.linked-profile.\(UUID().uuidString)"))
        let directory = ProfileDirectory(
            directory: folder, defaults: defaults, identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
        ) { _, url in
            StoreRecovery.openContainer(at: url).container
        }
        directory.openActiveStore()
        let sam = ShareIdentity.make()
        let person = try directory.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
            pairedAs: directory.owner.id,
        )
        let link = SyncLinkedJournal(
            journal: UUID(), sharer: person.id, me: UUID(), sharerName: "Sam", sharerKey: sam.publicKey.rawRepresentation,
        )
        SyncLinkedSharers.record([link])
        return Fixture(directory: directory, folder: folder, defaults: defaults, link: link)
    }

    static func tearDown() {
        ProfileScope.linkedProfile = nil
    }

    /// A session of `person`'s in their journal: one dose, `minutes` from now.
    @discardableResult
    static func theirSession(
        _ person: UUID, minutes: Double, experience: UUID? = nil, directory: ProfileDirectory,
    ) throws -> Session {
        let container = try #require(directory.container(for: person, writable: true))
        let context = container.mainContext
        let when = Date.now.addingTimeInterval(minutes * 60)
        let session = Session(startDate: when)
        session.sharedExperienceID = experience
        context.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: when)
        context.insert(dose)
        dose.session = session
        session.refreshDoseBounds()
        try ProfileScope.$pinned.withValue(person) { try context.save() }
        return session
    }

    /// The owner's session with one dose, `minutes` from now.
    static func ownSession(minutes: Double, directory: ProfileDirectory) throws -> Session {
        let context = directory.activeContainer.mainContext
        let when = Date.now.addingTimeInterval(minutes * 60)
        let session = Session(startDate: when)
        context.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: when)
        context.insert(dose)
        dose.session = session
        session.refreshDoseBounds()
        try context.save()
        return session
    }

    /// A second paired person beside the fixture's.
    static func pairAnother(_ name: String, directory: ProfileDirectory) throws -> UUID {
        let identity = ShareIdentity.make()
        return try directory.savePerson(
            personID: identity.personID, name: name, avatar: .monogram(for: name),
            publicKey: identity.publicKey.rawRepresentation, pairedAs: directory.owner.id,
        ).id
    }

    static func recipient(_ directory: ProfileDirectory) -> DoseRecipient {
        DoseRecipient(
            profileID: directory.owner.id, context: directory.activeContainer.mainContext, colors: [], recentEntries: [],
            isActive: true, directory: directory,
        )
    }
}

/// Runs each test with a linked-profile slot of its own, so the linked profile one shows is never
/// the profile a test running beside it reads its scoped keys under.
struct OwnLinkedProfileTrait: SuiteTrait, TestTrait, TestScoping {
    let isRecursive = true

    func provideScope(
        for _: Test, testCase _: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void,
    ) async throws {
        try await ProfileScope.$linkedSlot.withValue(ProfileScope.LinkedSlot()) {
            try await function()
        }
    }
}

extension Trait where Self == OwnLinkedProfileTrait {
    static var ownLinkedProfile: Self { Self() }
}

/// Runs each test with a defaults suite of its own for the linked sharers
/// (``SyncLinkedSharers/storage``), so a link one test installs is never one a test running beside
/// it reads.
struct OwnLinkedSharersTrait: SuiteTrait, TestTrait, TestScoping {
    let isRecursive = true

    func provideScope(
        for _: Test, testCase _: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void,
    ) async throws {
        let suite = "piru.tests.linked-sharers.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("No defaults suite for the linked sharers")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        try await SyncLinkedSharers.$storage.withValue(SendableDefaults(defaults)) {
            try await function()
        }
    }
}

extension Trait where Self == OwnLinkedSharersTrait {
    static var ownLinkedSharers: Self { Self() }
}
