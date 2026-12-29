import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

extension LinkedProfileTests {
    @Suite("Always Together", .serialized)
    @MainActor
    struct AlwaysTogetherTests {
        /// What sync would say everyone sees: the fixture has no sync records.
        private static func seeing(_ scope: SyncShareScope?) -> ([UUID]) async -> [UUID: SyncShareScope]? {
            { people in Dictionary(uniqueKeysWithValues: people.compactMap { person in scope.map { (person, $0) } }) }
        }

        /// Always Together puts the person in every past session of the owner's they logged around,
        /// leaves the rest, and ending it takes out only what it put in: a session they were added to
        /// by hand keeps them.
        @Test
        func `Always Together fills in past sessions and ending it keeps the ones added by hand`() async throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            guard SyncCoordinator.isConfigured else { return }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let store = AlwaysTogetherStore(defaults: fixture.defaults)
            let byHand = try ownSession(minutes: -60 * 72, directory: directory)
            let lastWeek = try ownSession(minutes: -60 * 24 * 7, directory: directory)
            let yesterday = try ownSession(minutes: -60 * 24, directory: directory)
            let alone = try ownSession(minutes: -60 * 24 * 4, directory: directory)
            try theirSession(sam, minutes: -60 * 72 + 20, directory: directory)
            try theirSession(sam, minutes: -60 * 24 * 7 + 30, directory: directory)
            try theirSession(sam, minutes: -60 * 24 - 15, directory: directory)
            try SessionAudience.add(sam, to: byHand, directory: directory)

            store.start(sam)
            await AlwaysTogether.sweep(directory: directory, store: store, scopes: Self.seeing(.everything))
            #expect(lastWeek.audiencePeople == [sam])
            #expect(yesterday.audiencePeople == [sam])
            #expect(alone.audiencePeople.isEmpty)
            #expect(byHand.audiencePeople == [sam])
            #expect(store.people[sam]?.marked == [lastWeek.id, yesterday.id])
            #expect(lastWeek.sharedExperienceID != nil)

            let index = SharedExperienceStore(directory: directory)
            await index.refreshIndex()
            #expect(index.participantsBySession[yesterday.id] == [sam])

            AlwaysTogether.stop(sam, directory: directory, store: store)
            #expect(!store.contains(sam))
            #expect(lastWeek.audiencePeople.isEmpty && yesterday.audiencePeople.isEmpty)
            #expect(lastWeek.sharedExperienceID == nil)
            #expect(byHand.audiencePeople == [sam])
            let saved = try ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>())
            #expect(saved.compactMap(\.session?.id) == [byHand.id])
        }

        /// Someone taken out of a session while Always Together stays out of it, through turning it
        /// off and on again, and the Journal never asks about them: the sweep is what puts them in.
        @Test
        func `Always Together never puts back someone taken out, and the Journal never asks`() async throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            guard SyncCoordinator.isConfigured else { return }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let store = AlwaysTogetherStore.shared
            defer { store.forget(sam) }
            let live = try ownSession(minutes: -30, directory: directory)
            try theirSession(sam, minutes: -20, directory: directory)
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) != nil)

            store.start(sam)
            await AlwaysTogether.sweep(directory: directory, store: store, scopes: Self.seeing(.everything))
            #expect(live.audiencePeople == [sam])

            try SessionAudience.remove(sam, from: live, directory: directory)
            #expect(store.people[sam]?.keptOut == [live.id])
            AlwaysTogether.stop(sam, directory: directory, store: store)
            store.start(sam)
            try theirSession(sam, minutes: -10, directory: directory)
            await AlwaysTogether.sweep(directory: directory, store: store, scopes: Self.seeing(.everything))
            #expect(live.audiencePeople.isEmpty)
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: fixture.defaults) == nil)
        }

        /// A share narrowed on another of the owner's devices ends Always Together here, and the
        /// sessions it put them in lose them before Only Sessions sends them.
        @Test
        func `A share narrowed elsewhere ends Always Together`() async throws {
            let fixture = try makeFixture()
            defer { tearDown() }
            guard SyncCoordinator.isConfigured else { return }
            let directory = fixture.directory
            let sam = fixture.link.sharer
            let store = AlwaysTogetherStore(defaults: fixture.defaults)
            let mine = try ownSession(minutes: -60, directory: directory)
            try theirSession(sam, minutes: -50, directory: directory)

            store.start(sam)
            await AlwaysTogether.sweep(directory: directory, store: store, scopes: Self.seeing(.everything))
            #expect(mine.audiencePeople == [sam])

            await AlwaysTogether.sweep(directory: directory, store: store, scopes: Self.seeing(.sessions))
            #expect(!store.contains(sam))
            #expect(mine.audiencePeople.isEmpty)
        }
    }
}
