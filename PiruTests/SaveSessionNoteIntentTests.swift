import AppIntents
import Foundation
import SwiftData
import Testing
@testable import Piru

/// The headless Save Session Note action: what the note sheet would save,
/// checked the way the sheet bounds it, written to the current session.
@Suite("Shortcuts — Save Session Note")
@MainActor
struct SaveSessionNoteIntentTests {
    private typealias Request = SaveSessionNoteIntent.Request
    private typealias Failure = SaveSessionNoteIntent.Failure

    private func notes(in bench: AgentTestBench) throws -> [SessionNote] {
        try bench.context.fetch(FetchDescriptor<SessionNote>())
    }

    @Test
    func `A rating outside its scale is refused, one on it is kept`() {
        for request in [
            Request(shulgin: 5), Request(shulgin: -1), Request(mood: 4), Request(energy: -4), Request(social: 7), Request(worked: 2),
        ] {
            #expect(throws: (any Error).self, "\(request)") { try SaveSessionNoteIntent.validate(request) }
        }
        #expect(throws: Failure.outOfRange(field: "Mood", lower: -3, upper: 3)) {
            try SaveSessionNoteIntent.validate(Request(mood: -4))
        }
        #expect(throws: Failure.outOfRange(field: "Did It Work?", lower: -1, upper: 1)) {
            try SaveSessionNoteIntent.validate(Request(worked: 2))
        }
        for request in [
            Request(shulgin: 0), Request(shulgin: 4), Request(mood: -3), Request(energy: 3), Request(social: 0), Request(worked: -1),
        ] {
            #expect(throws: Never.self, "\(request)") { try SaveSessionNoteIntent.validate(request) }
        }
    }

    @Test
    func `A note needs something in it, and stays within a note's size`() {
        #expect(throws: Failure.empty) { try SaveSessionNoteIntent.validate(Request()) }
        #expect(throws: Failure.empty) { try SaveSessionNoteIntent.validate(Request(text: "  \n ", descriptors: [" "])) }
        #expect(throws: Failure.tooLong) { try SaveSessionNoteIntent.validate(Request(text: String(repeating: "a", count: 4_001))) }
        #expect(throws: Never.self) { try SaveSessionNoteIntent.validate(Request(text: "calm")) }
    }

    @Test
    func `Effects are named from the vocabulary, and an unknown one is refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let nausea = try #require(SubjectiveEffectOntology.shared.concept(slug: "nausea"))
        #expect(try SaveSessionNoteIntent.validate(Request(descriptors: ["nausea"])) == [nausea.id])
        #expect(try SaveSessionNoteIntent.validate(Request(descriptors: ["Nausea", nausea.id, nausea.name])) == [nausea.id])
        #expect(SaveSessionNoteIntent.concept(named: "Time Dilation")?.slug == "time-dilation")

        #expect(throws: Failure.unknownEffect("zz no such effect")) {
            try SaveSessionNoteIntent.validate(Request(descriptors: ["zz no such effect"]))
        }
        // A partial name is no name: the note never carries an effect nobody named.
        #expect(SaveSessionNoteIntent.concept(named: "naus") == nil)
        #expect(throws: Failure.tooManyEffects) {
            try SaveSessionNoteIntent.validate(Request(descriptors: Array(repeating: "nausea", count: 21)))
        }
    }

    @Test
    func `With no session the action says so and saves nothing`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        #expect(throws: Failure.noSession) {
            try SaveSessionNoteIntent.save(Request(text: "calm", mood: 1), in: bench.context, lock: bench.lock)
        }
        #expect(try notes(in: bench).isEmpty)
    }

    @Test
    func `A note lands on the current session with every field`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let older = bench.dose("Caffeine", 100, hoursAgo: 30)
        let latest = bench.dose("Caffeine", 80, hoursAgo: 1)
        try bench.save()
        let nausea = try #require(SubjectiveEffectOntology.shared.concept(slug: "nausea"))

        let note = try SaveSessionNoteIntent.save(
            Request(text: " steady ", shulgin: 2, mood: 1, energy: -1, social: 0, worked: 0, descriptors: ["nausea"]),
            in: bench.context, lock: bench.lock, now: bench.now,
        )
        #expect(note.session?.id == latest.session?.id)
        #expect(note.session?.id != older.session?.id)
        #expect(note.text == "steady")
        #expect(note.shulgin == 2)
        #expect(note.mood == 1)
        #expect(note.energy == -1)
        #expect(note.social == 0)
        #expect(note.worked == 0)
        #expect(note.descriptors == [nausea.id])
        #expect(note.kind == .observation)
        #expect(note.timestamp == bench.now)
        #expect(!bench.context.hasChanges)
        #expect(try notes(in: bench).count == 1)
    }

    @Test
    func `Nothing is saved while Piru is locked`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 1)
        try bench.save()
        try await bench.lockPiru()
        #expect(throws: Failure.storeUnavailable) {
            try SaveSessionNoteIntent.save(Request(text: "calm"), in: bench.context, lock: bench.lock)
        }
        #expect(try notes(in: bench).isEmpty)
    }

    @Test
    func `It runs without opening Piru, behind the device lock, and leaves Add Session Note as it was`() {
        #expect(SaveSessionNoteIntent.authenticationPolicy == .requiresAuthentication)
        #expect(!SaveSessionNoteIntent.openAppWhenRun)
        #expect(AddSessionNoteIntent.openAppWhenRun)
    }
}
