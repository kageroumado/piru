import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

extension LinkedProfileTests {
    @Suite("The With chip", .serialized)
    @MainActor
    struct WithChipTests {
        @Test
        func `The With chip marks a linked profile in the session the doses join`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let context = directory.activeContainer.mainContext
            let recipient = DoseRecipient(
                profileID: directory.owner.id, context: context, colors: [], recentEntries: [], isActive: true, directory: directory,
            )
            let entry = DoseEntry(substance: "Caffeine", amount: 100)
            recipient.log([(entry: entry, substance: nil)], liveSession: nil, together: [sam])

            let session = try #require(entry.session)
            #expect(session.audiencePeople == [sam])
            #expect(session.sharedExperienceID != nil)
            let saved = try ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>())
            #expect(saved.map(\.person) == [sam])
        }

        /// A log whose doses fall in two sessions, one from yesterday, marks the people in both.
        @Test
        func `The With chip marks every session a log spans`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let now = DoseEntry(substance: "Caffeine", amount: 100)
            let yesterday = DoseEntry(substance: "Caffeine", amount: 100, timestamp: .now.addingTimeInterval(-30 * 3600))
            recipient(directory).log([(entry: now, substance: nil), (entry: yesterday, substance: nil)], liveSession: nil, together: [sam])

            let sessions = try [#require(now.session), #require(yesterday.session)]
            #expect(sessions[0].id != sessions[1].id)
            for session in sessions {
                #expect(session.audiencePeople == [sam])
                #expect(session.sharedExperienceID != nil)
            }
        }

        /// A dose that joins a session already in a shared experience leaves the session its id:
        /// changing it would take the session out of what the other person's graph found it by.
        @Test
        func `The With chip keeps the shared experience a session already has`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let experience = UUID()
            let live = try ownSession(minutes: -20, directory: directory)
            live.sharedExperienceID = experience
            try directory.activeContainer.mainContext.save()

            let entry = DoseEntry(substance: "Caffeine", amount: 100)
            recipient(directory).log([(entry: entry, substance: nil)], liveSession: live, together: [sam])

            #expect(entry.session?.id == live.id)
            #expect(live.sharedExperienceID == experience)
            #expect(live.audiencePeople == [sam])
        }

        /// Someone this device holds no pairing with is never marked, and the session gets no shared
        /// experience for them.
        @Test
        func `The With chip marks nobody who is not paired`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let entry = DoseEntry(substance: "Caffeine", amount: 100)
            recipient(directory).log([(entry: entry, substance: nil)], liveSession: nil, together: [UUID()])

            let session = try #require(entry.session)
            #expect(session.audiencePeople.isEmpty)
            #expect(session.sharedExperienceID == nil)
            let saved = try ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>())
            #expect(saved.isEmpty)
        }

        /// Picking someone already in the session writes no second row for them.
        @Test
        func `The With chip marks someone already in the session once`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let live = try ownSession(minutes: -20, directory: directory)
            try SessionAudience.add(sam, to: live, directory: directory)

            let entry = DoseEntry(substance: "Caffeine", amount: 100)
            recipient(directory).log([(entry: entry, substance: nil)], liveSession: live, together: [sam])

            let saved = try ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>())
            #expect(saved.map(\.person) == [sam])
        }
    }
}
