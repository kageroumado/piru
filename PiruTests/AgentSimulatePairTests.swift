import Foundation
import SwiftData
import Testing
@testable import Piru

/// `piru_simulate_dose` checked against named substances: as well as or
/// instead of what is active, with the named ones needing only the
/// reference scope and the journal needing the active one.
@Suite("Agent — simulating a dose with named substances")
@MainActor
struct AgentSimulatePairTests {
    /// A journal with an opioid on board, so a check that read it would warn
    /// about it.
    private func benchWithOxycodone() throws -> AgentTestBench {
        let bench = try AgentTestBench()
        bench.dose("Oxycodone", 5, hoursAgo: 1)
        try bench.save()
        return bench
    }

    private func report(_ answer: AgentJSON) throws -> AgentInteractionReport? {
        try answer.decoded(as: AgentSimulateDose.Output.self).interactions
    }

    /// Every substance a warning names, lowercased.
    private func named(_ report: AgentInteractionReport?) -> Set<String> {
        Set((report?.classWarnings ?? []).flatMap { [$0.substanceA.lowercased(), $0.substanceB.lowercased()] })
    }

    @Test
    func `A named substance is checked with only the reference scope, and the journal is not read`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try benchWithOxycodone()
        let token = try bench.grant([.reference]).token

        let answer = try await bench.answer(
            "piru_simulate_dose", ["substance": .string("Alprazolam"), "withSubstances": .array([.string("Morphine")])], token: token,
        )
        let interactions = try #require(try report(answer))
        #expect(named(interactions).contains("morphine"))
        #expect(!named(interactions).contains("oxycodone"))
        #expect(!answer.text.contains("Oxycodone"))

        // Asking for what is active as well still needs its scope.
        #expect(await bench.refusal(
            "piru_simulate_dose",
            ["substance": .string("Alprazolam"), "withSubstances": .array([.string("Morphine")]), "againstActiveSession": .bool(true)],
            token: token,
        ) == .scopeDenied)
    }

    @Test
    func `With the active scope the check covers both, and turning what is active off leaves the named one`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try benchWithOxycodone()
        let token = try bench.grant([.reference, .active]).token
        let arguments: [String: AgentJSON] = ["substance": .string("Alprazolam"), "withSubstances": .array([.string("Morphine")])]

        let both = try await report(bench.answer("piru_simulate_dose", arguments, token: token))
        #expect(named(both).isSuperset(of: ["morphine", "oxycodone"]))

        var namedOnly = arguments
        namedOnly["againstActiveSession"] = .bool(false)
        let alone = try await report(bench.answer("piru_simulate_dose", namedOnly, token: token))
        #expect(named(alone).contains("morphine"))
        #expect(!named(alone).contains("oxycodone"))

        // Neither: nothing to check against, so no report.
        let neither = try await bench.answer(
            "piru_simulate_dose", ["substance": .string("Alprazolam"), "againstActiveSession": .bool(false)], token: token,
        )
        #expect(try report(neither) == nil)
    }

    @Test
    func `The named substances' interactions with each other are left out`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.grant([.reference]).token
        let answer = try await bench.answer(
            "piru_simulate_dose",
            ["substance": .string("Caffeine"), "withSubstances": .array([.string("Alprazolam"), .string("Morphine")])],
            token: token,
        )
        let interactions = try #require(try report(answer))
        for warning in interactions.classWarnings {
            #expect(
                [warning.substanceA, warning.substanceB].contains { $0.caseInsensitiveCompare("Caffeine") == .orderedSame },
                "\(warning.substanceA) + \(warning.substanceB) does not hold the simulated dose",
            )
        }
        // Alprazolam and Morphine do warn when one of them is the simulated dose.
        let pair = try await report(bench.answer(
            "piru_simulate_dose", ["substance": .string("Alprazolam"), "withSubstances": .array([.string("Morphine")])], token: token,
        ))
        #expect(!(pair?.classWarnings.isEmpty ?? true))
    }

    @Test
    func `An unknown, empty or eleventh name is refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.grant([.reference]).token
        func refusal(_ names: [String]) async -> AgentErrorCode? {
            await bench.refusal(
                "piru_simulate_dose", ["substance": .string("Caffeine"), "withSubstances": .array(names.map { .string($0) })], token: token,
            )
        }
        #expect(await refusal(["zz no such substance"]) == .substanceUnknown)
        #expect(await refusal(["  "]) == .invalidArguments)
        #expect(await refusal(Array(repeating: "Morphine", count: AgentSimulateDose.Limits.withSubstances + 1)) == .invalidArguments)
        #expect(await refusal(Array(repeating: "Morphine", count: AgentSimulateDose.Limits.withSubstances)) == nil)
    }
}
