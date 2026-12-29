import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

extension LinkedProfileTests {
    @Suite("Marking someone in a session", .serialized)
    @MainActor
    struct SessionTests {
        /// Add People adds a linked profile to the owner's session and takes them out, with no session
        /// of theirs needed. A local profile is linked by its session instead, and a linked profile on
        /// screen holds no audience.
        @Test
        func `Add People adds a linked profile to a session and takes them out`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let context = directory.activeContainer.mainContext
            let session = Session(startDate: .now)
            context.insert(session)
            try context.save()
            #expect(SessionAudience.linkedPeople(directory: directory).map(\.id) == (SyncCoordinator.isConfigured ? [sam] : []))

            try SessionAudience.add(sam, to: session, directory: directory)
            try SessionAudience.add(sam, to: session, directory: directory)
            #expect(session.audiencePeople == [sam])
            #expect(try context.fetch(FetchDescriptor<SessionAudienceMember>()).count == 1)

            let alice = try directory.addProfile(name: "Alice")
            try SessionAudience.add(alice.id, to: session, directory: directory)
            #expect(session.audiencePeople == [sam])

            try SessionAudience.remove(sam, from: session, directory: directory)
            #expect(session.audiencePeople.isEmpty)
            #expect(try context.fetch(FetchDescriptor<SessionAudienceMember>()).isEmpty)

            _ = try #require(directory.activate(sam))
            #expect(!SessionAudience.canHold(sam, directory: directory))
        }

        /// Add People is offered with a linked person, whatever they see of the journal.
        @Test
        func `Add People is offered for a linked person who sees everything`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            guard SyncCoordinator.isConfigured else {
                #expect(!SessionAudience.offersAddPeople(directory: directory))
                return
            }
            // Someone who sees the whole journal is still offered: adding marks who the owner was with.
            #expect(SessionAudience.offersAddPeople(directory: directory))
        }

        /// A dose logged For a linked profile during the owner's live session joins their session to it
        /// as one shared experience and adds them to the live session's audience. Taking them out takes
        /// the owner's experience out of their journal, so the session stops reaching them.
        @Test
        func `The For chip adds a linked profile to the live session's audience`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let context = directory.activeContainer.mainContext
            let live = Session(startDate: .now)
            context.insert(live)
            try context.save()

            let recipient = try #require(DoseRecipient.other(sam, directory: directory))
            recipient.log([(entry: DoseEntry(substance: "Caffeine", amount: 100), substance: nil)], liveSession: live)

            #expect(live.audiencePeople == [sam])
            let experience = try #require(live.sharedExperienceID)
            let theirs = try recipient.context.fetch(FetchDescriptor<Session>())
            #expect(theirs.map(\.sharedExperienceID) == [experience])
            let saved = try #require(ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>()).first)
            #expect(saved.person == sam)
            #expect(saved.session?.id == live.id)

            try SessionAudience.remove(sam, from: live, directory: directory)
            #expect(live.sharedExperienceID == nil)
            let after = try #require(directory.container(for: sam, writable: false)).mainContext
            let theirsAfter = try after.fetch(FetchDescriptor<Session>()).compactMap(\.sharedExperienceID)
            #expect(theirsAfter.count == 1)
            #expect(!theirsAfter.contains(experience))
        }

        /// Marking someone the owner was with shows the session they logged around then on the graph
        /// and the Journal row, with nothing written to their journal; taking them out ends it.
        @Test
        func `Marking a linked profile shows their session from that time`() async throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let mine = try ownSession(minutes: -60, directory: directory)
            let theirs = try theirSession(sam, minutes: -50, directory: directory)
            try theirSession(sam, minutes: -60 * 30, directory: directory)

            try SessionAudience.add(sam, to: mine, directory: directory)
            let experience = try #require(mine.sharedExperienceID)
            #expect(theirs.sharedExperienceID == nil)

            let store = SharedExperienceStore(directory: directory)
            let participants = await store.participants(for: experience)
            #expect(participants.map(\.id) == [sam])
            #expect(participants.first?.snapshot.sessionID == theirs.id)
            await store.refreshIndex()
            #expect(store.participantsBySession == [mine.id: [sam]])

            try SessionAudience.remove(sam, from: mine, directory: directory)
            #expect(mine.sharedExperienceID == nil)
            store.invalidate()
            await store.refreshIndex()
            #expect(store.participantsBySession.isEmpty)
        }

        /// A session someone was marked in before marking gave it a shared experience gets one at
        /// launch, so the other person's session shows on it; an unmarked session gets none.
        @Test
        func `A marked session without a shared experience gets one at launch`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let marked = try ownSession(minutes: -120, directory: directory)
            let alone = try ownSession(minutes: -60 * 30, directory: directory)
            marked.addToAudience(fixture.link.sharer)
            try directory.activeContainer.mainContext.save()
            #expect(marked.sharedExperienceID == nil)

            SessionAudience.giveMarkedSessionsExperiences(in: directory.activeContainer.mainContext)
            #expect(marked.sharedExperienceID != nil)
            #expect(alone.sharedExperienceID == nil)
        }

        /// Someone who marked the owner first carries a shared experience on their session. Marking them
        /// back never takes their id, which would send the session to whoever else's journal carries
        /// it, and they still show by time.
        @Test
        func `Marking a linked profile never takes the experience their session carries`() async throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let theirID = UUID()
            let mine = try ownSession(minutes: -60, directory: directory)
            let theirs = try theirSession(sam, minutes: -40, experience: theirID, directory: directory)

            try SessionAudience.add(sam, to: mine, directory: directory)
            let experience = try #require(mine.sharedExperienceID)
            #expect(experience != theirID)
            #expect(await SharedExperienceStore(directory: directory).participants(for: experience).map(\.id) == [sam])

            try SessionAudience.remove(sam, from: mine, directory: directory)
            #expect(mine.sharedExperienceID == nil)
            #expect(theirs.sharedExperienceID == theirID)
            #expect(TogetherQuestion.declined().contains(TogetherQuestion.key(session: mine.id, person: sam)))
        }

        /// Taking out one of two people leaves the session in its shared experience; taking out the
        /// last ends it, and No is recorded for each.
        @Test
        func `Taking out one of two people keeps the session's experience`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let ely = try pairAnother("Ely", directory: directory)
            let mine = try ownSession(minutes: -60, directory: directory)
            try SessionAudience.add(sam, to: mine, directory: directory)
            try SessionAudience.add(ely, to: mine, directory: directory)
            let experience = try #require(mine.sharedExperienceID)

            try SessionAudience.remove(sam, from: mine, directory: directory)
            #expect(mine.audiencePeople == [ely])
            #expect(mine.sharedExperienceID == experience)

            try SessionAudience.remove(ely, from: mine, directory: directory)
            #expect(mine.audiencePeople.isEmpty)
            #expect(mine.sharedExperienceID == nil)
            let declined = TogetherQuestion.declined()
            #expect(declined.contains(TogetherQuestion.key(session: mine.id, person: sam)))
            #expect(declined.contains(TogetherQuestion.key(session: mine.id, person: ely)))
        }

        /// The launch pass gives an id once; the next launch leaves it, so the other person's graph
        /// keeps finding the session.
        @Test
        func `The launch pass keeps the experience it gave`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let context = fixture.directory.activeContainer.mainContext
            let marked = try ownSession(minutes: -120, directory: fixture.directory)
            marked.addToAudience(fixture.link.sharer)
            try context.save()

            SessionAudience.giveMarkedSessionsExperiences(in: context)
            let given = try #require(marked.sharedExperienceID)
            SessionAudience.giveMarkedSessionsExperiences(in: context)
            #expect(marked.sharedExperienceID == given)
        }

        /// Splitting a session someone is marked in keeps them in both halves; the later half, often
        /// the live one, gets a shared experience of its own.
        @Test
        func `Splitting a marked session keeps the people in both halves`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let context = directory.activeContainer.mainContext
            let session = try ownSession(minutes: -120, directory: directory)
            let later = DoseEntry(substance: "Caffeine", amount: 100, timestamp: .now.addingTimeInterval(-30 * 60))
            context.insert(later)
            later.session = session
            session.refreshDoseBounds()
            try SessionAudience.add(sam, to: session, directory: directory)
            let experience = try #require(session.sharedExperienceID)

            let half = try #require(SessionService.split(session, at: later, in: context))
            try context.save()
            #expect(session.audiencePeople == [sam])
            #expect(half.audiencePeople == [sam])
            #expect(session.sharedExperienceID == experience)
            #expect(half.sharedExperienceID != nil && half.sharedExperienceID != experience)
        }

        @Test
        func `Splitting an unmarked session marks nobody`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let context = fixture.directory.activeContainer.mainContext
            let session = try ownSession(minutes: -120, directory: fixture.directory)
            let later = DoseEntry(substance: "Caffeine", amount: 100, timestamp: .now.addingTimeInterval(-30 * 60))
            context.insert(later)
            later.session = session
            session.refreshDoseBounds()

            let half = try #require(SessionService.split(session, at: later, in: context))
            #expect(half.audiencePeople.isEmpty)
            #expect(half.sharedExperienceID == nil)
        }
    }
}
