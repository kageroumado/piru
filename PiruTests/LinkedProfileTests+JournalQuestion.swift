import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

extension LinkedProfileTests {
    @Suite("The Journal's question", .serialized)
    @MainActor
    struct JournalQuestionTests {
        /// The Journal asks whether the live session is with someone who logged around then, until it
        /// is answered: Yes marks them, No keeps it from coming back for that session.
        @Test
        func `The Journal asks about someone who logged around the live session`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let live = try ownSession(minutes: -30, directory: directory)
            guard SyncCoordinator.isConfigured else {
                #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) == nil)
                return
            }
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) == nil)

            try theirSession(sam, minutes: -20, directory: directory)
            let ask = try #require(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults))
            #expect(ask.sessionID == live.id && ask.person.id == sam)
            let no: Set = [TogetherQuestion.key(session: live.id, person: sam)]
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: no, defaults: fixture.defaults) == nil)

            try TogetherQuestion.accept(ask, in: directory.activeContainer.mainContext, directory: directory)
            #expect(live.audiencePeople == [sam])
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) == nil)
        }

        @Test
        func `The Journal leaves out someone who logged a place far from the live session's`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let live = try ownSession(minutes: -30, directory: directory)
            let theirs = try theirSession(sam, minutes: -20, directory: directory)
            #expect(!TogetherQuestion.wereApart(live, theirs))

            // Paris and, 1 km away, still Paris; then Lyon.
            live.doses?.first?.latitude = 48.8566
            live.doses?.first?.longitude = 2.3522
            #expect(!TogetherQuestion.wereApart(live, theirs))
            theirs.doses?.first?.latitude = 48.8656
            theirs.doses?.first?.longitude = 2.3522
            #expect(!TogetherQuestion.wereApart(live, theirs))
            theirs.doses?.first?.latitude = 45.7640
            theirs.doses?.first?.longitude = 4.8357
            #expect(TogetherQuestion.wereApart(live, theirs))
        }

        @Test
        func `The Journal asks nothing once the question is switched off`() throws {
            let suite = "piru.tests.together.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            #expect(TogetherQuestion.isEnabled(defaults))
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let live = try ownSession(minutes: -30, directory: directory)
            try theirSession(sam, minutes: -20, directory: directory)
            if SyncCoordinator.isConfigured {
                #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: defaults) != nil)
            }
            defaults[.togetherQuestionEnabled] = false
            #expect(!TogetherQuestion.isEnabled(defaults))
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: defaults) == nil)
        }

        @Test
        func `The Journal asks nothing without a live session`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            try theirSession(fixture.link.sharer, minutes: -20, directory: fixture.directory)
            #expect(TogetherQuestion.ask(about: nil, directory: fixture.directory, declined: [], defaults: fixture.defaults) == nil)
        }

        /// Their session already carries the live session's shared experience (the For chip logged it
        /// for them): they are in it, so there is nothing to ask.
        @Test
        func `The Journal leaves out someone already in the live session's experience`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let experience = UUID()
            let live = try ownSession(minutes: -30, directory: directory)
            live.sharedExperienceID = experience
            try directory.activeContainer.mainContext.save()
            let theirs = try theirSession(sam, minutes: -20, experience: experience, directory: directory)
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) == nil)

            guard SyncCoordinator.isConfigured else { return }
            theirs.sharedExperienceID = UUID()
            try ProfileScope.$pinned.withValue(sam) { try theirs.modelContext?.save() }
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults)?.person.id == sam)
        }

        /// Someone who logged the day before is not asked about: only a session around the live one's
        /// time counts.
        @Test
        func `The Journal leaves out someone who logged a day apart`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let live = try ownSession(minutes: -30, directory: directory)
            try theirSession(fixture.link.sharer, minutes: -60 * 26, directory: directory)
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) == nil)
        }

        /// A place on one side only says nothing about being apart, and one near pair among several
        /// places is enough to be together.
        @Test
        func `Places decide apart only when no pair of them is near`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let live = try ownSession(minutes: -30, directory: directory)
            let theirs = try theirSession(fixture.link.sharer, minutes: -20, directory: directory)

            live.doses?.first?.latitude = 48.8566
            live.doses?.first?.longitude = 2.3522
            #expect(!TogetherQuestion.wereApart(live, theirs))

            // A place with half a coordinate is no place.
            theirs.doses?.first?.latitude = 45.7640
            #expect(!TogetherQuestion.wereApart(live, theirs))
            theirs.doses?.first?.longitude = 4.8357
            #expect(TogetherQuestion.wereApart(live, theirs))

            // They logged once in Lyon and once beside the owner.
            let beside = DoseEntry(substance: "Caffeine", amount: 100, timestamp: .now.addingTimeInterval(-10 * 60))
            beside.latitude = 48.8600
            beside.longitude = 2.3500
            theirs.modelContext?.insert(beside)
            beside.session = theirs
            #expect(!TogetherQuestion.wereApart(live, theirs))
        }

        /// Someone paired whose journal is not shared with the owner has no session to match: the
        /// Journal never asks about them.
        @Test
        func `The Journal asks only about people who share their journal`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            _ = try pairAnother("Ely", directory: directory)
            let live = try ownSession(minutes: -30, directory: directory)
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) == nil)
        }

        /// An answer of No about one person moves the question to the next.
        @Test
        func `The Journal moves on to the next person after No`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let ely = try pairAnother("Ely", directory: directory)
            SyncLinkedSharers.record([
                fixture.link,
                SyncLinkedJournal(journal: UUID(), sharer: ely, me: UUID(), sharerName: "Ely", sharerKey: Data(repeating: 1, count: 32)),
            ])
            let live = try ownSession(minutes: -30, directory: directory)
            try theirSession(sam, minutes: -20, directory: directory)
            try theirSession(ely, minutes: -25, directory: directory)
            guard SyncCoordinator.isConfigured else { return }

            let first = try #require(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults))
            let no: Set = [TogetherQuestion.key(session: live.id, person: first.person.id)]
            let second = try #require(TogetherQuestion.ask(about: live, directory: directory, declined: no, defaults: fixture.defaults))
            #expect(Set([first.person.id, second.person.id]) == [sam, ely])
            let both = no.union([TogetherQuestion.key(session: live.id, person: second.person.id)])
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: both, defaults: fixture.defaults) == nil)
        }

        /// 0,0 and out-of-range coordinates are no place: a session holding only those is judged by
        /// time, never as far from everything.
        @Test
        func `A place of 0,0 or out of range says nothing about being apart`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let live = try ownSession(minutes: -30, directory: directory)
            let theirs = try theirSession(fixture.link.sharer, minutes: -20, directory: directory)
            live.doses?.first?.latitude = 48.8566
            live.doses?.first?.longitude = 2.3522

            for (latitude, longitude) in [(0.0, 0.0), (91.0, 2.0), (48.0, 200.0), (Double.nan, 2.0)] {
                theirs.doses?.first?.latitude = latitude
                theirs.doses?.first?.longitude = longitude
                #expect(!TogetherQuestion.wereApart(live, theirs), "\(latitude), \(longitude)")
            }
        }

        /// Yes after the session is gone (deleted, or merged away) writes nothing and throws nothing.
        @Test
        func `Yes writes nothing for a session that is gone`() throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            let directory = fixture.directory
            let sam = try #require(directory.person(id: fixture.link.sharer))
            try TogetherQuestion.accept(.init(sessionID: UUID(), person: sam), in: directory.activeContainer.mainContext, directory: directory)
            #expect(try ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>()).isEmpty)
        }
    }
}
