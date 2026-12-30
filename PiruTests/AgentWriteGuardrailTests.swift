import Foundation
import SwiftData
import Testing
@testable import Piru

/// The limits a grant's write policy sets, one at a time: each refusal names
/// its code and leaves the journal as it was.
@MainActor
@Suite("Agent writes — guardrails")
struct AgentWriteGuardrailTests {
    private static let caffeine: [String: AgentJSON] = ["substance": .string("Caffeine"), "amount": .integer(100), "unit": .string("mg")]

    private func stamp(_ date: Date) -> AgentJSON {
        .string(date.formatted(.iso8601))
    }

    @Test
    func `A direct write is logged through the journal's own pipeline and recorded with its grant`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let made = try bench.writingGrant(.direct)
        let time = bench.now.addingTimeInterval(-1_800)

        var arguments = Self.caffeine
        arguments["time"] = stamp(time)
        arguments["notes"] = .string("after lunch")
        arguments["tags"] = .array([.string("work")])
        let answer = try await bench.answer("piru_log_dose", arguments, token: made.token)

        #expect(answer["status"]?.stringValue == AgentWriteOutput.logged)
        let saved = try bench.context.fetch(FetchDescriptor<DoseEntry>())
        let entry = try #require(saved.first)
        #expect(saved.count == 1)
        #expect(entry.substance == "Caffeine")
        #expect(entry.amount == 100)
        #expect(entry.timestamp == time)
        #expect(entry.notes == "after lunch")
        #expect(entry.tags == ["work"])
        #expect(entry.session != nil)
        #expect(answer["entryIds"]?.items.compactMap(\.stringValue) == [entry.id.uuidString])

        let record = try #require(try bench.stores().ledger.records.first)
        #expect(record.grantID == made.grant.id)
        #expect(record.tool == .logDose)
        #expect(record.entryIDs == [entry.id])
        #expect(record.journalID == bench.realID)
        // The log keeps the argument names and no value.
        let row = try #require(try bench.stores().audit.entries.last)
        #expect(row.tool == "piru_log_dose")
        #expect(row.parameterKeys == ["amount", "notes", "substance", "tags", "time", "unit"])
        #expect(row.outcome == AgentAuditEntry.successOutcome)
    }

    @Test
    func `A dry run checks everything and writes nothing`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let made = try bench.writingGrant(.direct, maxWritesPerDay: 1)

        var arguments = Self.caffeine
        arguments["dryRun"] = .bool(true)
        for _ in 0 ..< 3 {
            let answer = try await bench.answer("piru_log_dose", arguments, token: made.token)
            #expect(answer["status"]?.stringValue == AgentWriteOutput.dryRun)
            #expect(answer["doses"]?.items.first?["substance"]?.stringValue == "Caffeine")
        }
        #expect(try bench.doseCount() == 0)
        #expect(try bench.stores().ledger.records.isEmpty)
        #expect(bench.enforcer.pendingActions.isEmpty)
        // A dry run of a write the policy refuses is refused the same way.
        arguments["time"] = stamp(bench.now.addingTimeInterval(-30 * 3_600))
        #expect(await bench.refusal("piru_log_dose", arguments, token: made.token) == .writePolicyViolation)
    }

    @Test
    func `A write tool the grant does not allow is refused and unlisted`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.grant(
            [.reference], writeMode: .direct, policy: AgentWritePolicy(allowedTools: [.addSessionNote]),
        ).token

        let listed = try bench.enforcer.tools(for: .token(token)).get().map(\.name)
        #expect(listed.contains("piru_add_session_note"))
        #expect(!listed.contains("piru_log_dose"))
        #expect(!listed.contains("piru_restock_inventory"))
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: token) == .scopeDenied)
        #expect(await bench.refusal(
            "piru_restock_inventory", ["itemName": .string("Caffeine"), "deltaAmount": .integer(10)], token: token,
        ) == .scopeDenied)
        #expect(try bench.doseCount() == 0)
    }

    @Test
    func `A grant with writes off cannot write whatever its policy lists`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.grant(
            [.reference, .active], writeMode: .disabled, policy: AgentWritePolicy(allowedTools: Set(AgentWriteTool.allCases)),
        ).token
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: token) == .scopeDenied)
        #expect(try bench.doseCount() == 0)
    }

    @Test
    func `The daily quota counts committed writes and proposals alike`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let direct = try bench.writingGrant(.direct, maxWritesPerDay: 2).token
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: direct) == nil)
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: direct) == nil)
        let third = await bench.call("piru_log_dose", Self.caffeine, token: direct)
        #expect(third.error?.code == .writeQuotaExceeded)
        #expect(third.error?.retryable == true)
        #expect(try bench.doseCount() == 2)

        let staging = try bench.writingGrant(.stageAndConfirm, maxWritesPerDay: 2).token
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: staging) == nil)
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: staging) == nil)
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: staging) == .writeQuotaExceeded)
        #expect(bench.enforcer.pendingActions.count == 2)
        #expect(try bench.doseCount() == 2)

        // The quota is a sliding day: a day on, the first grant writes again.
        bench.now += 86_401
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: direct) == nil)
        #expect(try bench.doseCount() == 3)
    }

    @Test
    func `The substance allowlist compares resolved identities`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct, allowedSubstances: ["caffeine"]).token

        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: token) == nil)
        #expect(await bench.refusal(
            "piru_log_dose", ["substance": .string("Ketamine"), "amount": .integer(30)], token: token,
        ) == .writePolicyViolation)
        // A brand of another substance is that substance, whatever it is called.
        #expect(await bench.refusal(
            "piru_log_dose", ["substance": .string("Concerta"), "amount": .integer(27)], token: token,
        ) == .writePolicyViolation)
        #expect(try bench.context.fetch(FetchDescriptor<DoseEntry>()).map(\.substance) == ["Caffeine"])

        // A list written with a brand admits the substance under any name.
        let branded = try bench.writingGrant(.direct, allowedSubstances: ["Concerta"]).token
        #expect(await bench.refusal(
            "piru_log_dose", ["substance": .string("methylphenidate"), "amount": .integer(10)], token: branded,
        ) == nil)
    }

    @Test
    func `A time outside the backdate window or more than an hour ahead is refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct, maxBackdateHours: 2).token

        var arguments = Self.caffeine
        arguments["time"] = stamp(bench.now.addingTimeInterval(-3 * 3_600))
        #expect(await bench.refusal("piru_log_dose", arguments, token: token) == .writePolicyViolation)
        arguments["time"] = stamp(bench.now.addingTimeInterval(2 * 3_600))
        #expect(await bench.refusal("piru_log_dose", arguments, token: token) == .writePolicyViolation)
        #expect(try bench.doseCount() == 0)

        arguments["time"] = stamp(bench.now.addingTimeInterval(-3_600))
        #expect(await bench.refusal("piru_log_dose", arguments, token: token) == nil)
        arguments["time"] = stamp(bench.now.addingTimeInterval(1_800))
        #expect(await bench.refusal("piru_log_dose", arguments, token: token) == nil)
        #expect(try bench.doseCount() == 2)

        // A note is held to the same window.
        #expect(await bench.refusal(
            "piru_add_session_note", ["text": .string("late"), "timestamp": stamp(bench.now.addingTimeInterval(-3 * 3_600))],
            token: token,
        ) == .writePolicyViolation)
        #expect(try bench.context.fetchCount(FetchDescriptor<SessionNote>()) == 0)
    }

    @Test
    func `A proposal approved late keeps the time it was proposed for`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.stageAndConfirm, maxBackdateHours: 0).token
        let proposedAt = bench.now

        let staged = try await bench.answer("piru_log_dose", Self.caffeine, token: token)
        let proposal = try #require(staged["proposalId"]?.stringValue.flatMap(UUID.init(uuidString:)))
        bench.now += 600
        let receipt = try await bench.enforcer.approve(proposal).get()
        #expect(receipt.tool == .logDose)
        let entry = try #require(try bench.context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.timestamp == proposedAt)
    }

    @Test
    func `With the interaction check on, a dose ranked dangerous with what is active is not written`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let active = bench.dose("Sildenafil", 50, hoursAgo: 0.25)
        try bench.save()
        // The pair the test stands on, as the engine ranks it.
        let engine = InteractionChecker.checkBatch(
            doses: [InteractionChecker.ProspectiveDose(substanceName: "Nitroglycerin", amount: 0.4, unit: "mg", route: .sublingual)],
            against: [active], policy: .explore, at: bench.now,
        )
        try #require(engine.contains { $0.severity == .dangerous }, "Sildenafil with nitroglycerin is no longer ranked dangerous")

        let nitroglycerin: [String: AgentJSON] = [
            "substance": .string("Nitroglycerin"), "amount": .number(0.4), "unit": .string("mg"), "route": .string("sublingual"),
        ]
        let checked = try bench.writingGrant(.direct, requireDryRunCheck: true).token
        let blocked = await bench.call("piru_log_dose", nitroglycerin, token: checked)
        #expect(blocked.error?.code == .dangerousInteractionBlocked)
        #expect(blocked.error?.retryable == false)
        var dry = nitroglycerin
        dry["dryRun"] = .bool(true)
        #expect(await bench.refusal("piru_log_dose", dry, token: checked) == .dangerousInteractionBlocked)
        #expect(try bench.doseCount() == 1)
        #expect(bench.enforcer.pendingActions.isEmpty)

        // Without the check the dose is written, and the answer carries the warning.
        let unchecked = try bench.writingGrant(.direct).token
        let logged = try await bench.answer("piru_log_dose", nitroglycerin, token: unchecked)
        #expect(logged["status"]?.stringValue == AgentWriteOutput.logged)
        #expect(logged["interactions"]?["worstSeverity"]?.stringValue == "dangerous")
        #expect(try bench.doseCount() == 2)
    }

    @Test
    func `A write's answer carries interactions only for a grant that reads what is active`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Sildenafil", 50, hoursAgo: 0.25)
        try bench.save()
        let token = try bench.writingGrant(.direct, scopes: [.reference]).token
        let logged = try await bench.answer(
            "piru_log_dose", ["substance": .string("Nitroglycerin"), "amount": .number(0.4)], token: token,
        )
        #expect(logged["interactions"] == nil)
        #expect(!logged.text.contains("Sildenafil"))
    }

    @Test
    func `A note is appended to the current session and changes no other row`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let entry = bench.dose("Caffeine", 100, hoursAgo: 1)
        let session = try #require(entry.session)
        session.note = "the session's own summary"
        try bench.save()
        let token = try bench.writingGrant(.direct).token

        let answer = try await bench.answer(
            "piru_add_session_note", ["text": .string("feeling alert"), "mood": .integer(2), "kind": .string("checkIn")], token: token,
        )
        #expect(answer["status"]?.stringValue == AgentWriteOutput.logged)
        let notes = try bench.context.fetch(FetchDescriptor<SessionNote>())
        let note = try #require(notes.first)
        #expect(notes.count == 1)
        #expect(note.text == "feeling alert")
        #expect(note.mood == 2)
        #expect(note.kind == .checkIn)
        #expect(note.session?.id == session.id)
        #expect(session.note == "the session's own summary")
        #expect(try bench.doseCount() == 1)
        #expect(!bench.context.hasChanges)

        // A summary is the person's to write, an empty note is nothing, and
        // an effect outside the vocabulary is refused.
        #expect(await bench.refusal("piru_add_session_note", ["text": .string("x"), "kind": .string("summary")], token: token) == .invalidArguments)
        #expect(await bench.refusal("piru_add_session_note", [:], token: token) == .invalidArguments)
        #expect(await bench.refusal(
            "piru_add_session_note", ["descriptors": .array([.string("zz-no-such-effect")])], token: token,
        ) == .invalidArguments)
        #expect(try bench.context.fetchCount(FetchDescriptor<SessionNote>()) == 1)
    }

    @Test
    func `A note with no session to take it is refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct).token
        #expect(await bench.refusal("piru_add_session_note", ["text": .string("x")], token: token) == .notFound)
    }

    @Test
    func `A restock adds to the one item named and never lowers it`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let start = bench.now.addingTimeInterval(-86_400)
        let item = InventoryItem(
            substance: "ZZAgentRestockItem", unit: "tabs", trackingStart: start, lowStockThreshold: nil,
            manualEvents: [ManualEvent(kind: .initial, amount: 30, date: start)],
        )
        bench.context.insert(item)
        InventoryService.recompute(item, in: bench.context, notify: false)
        try bench.save()
        let token = try bench.writingGrant(.direct, scopes: [.reference, .active, .inventory]).token

        let answer = try await bench.answer(
            "piru_restock_inventory", ["itemName": .string("zzagentrestockitem"), "deltaAmount": .integer(60)], token: token,
        )
        #expect(answer["status"]?.stringValue == AgentWriteOutput.logged)
        #expect(answer["newBalance"]?.doubleValue == 90)
        #expect(answer["unit"]?.stringValue == "tabs")
        #expect(item.currentQuantity == 90)

        for refused: [String: AgentJSON] in [
            ["itemName": .string("ZZAgentRestockItem"), "deltaAmount": .integer(-5)],
            ["itemName": .string("ZZAgentRestockItem"), "deltaAmount": .integer(0)],
        ] {
            #expect(await bench.refusal("piru_restock_inventory", refused, token: token) == .invalidArguments)
        }
        #expect(await bench.refusal(
            "piru_restock_inventory", ["itemName": .string("ZZAgentRestockItem"), "deltaAmount": .integer(5), "unit": .string("mg")],
            token: token,
        ) == .unitIncompatible)
        #expect(await bench.refusal(
            "piru_restock_inventory", ["itemName": .string("ZZNoSuchItem"), "deltaAmount": .integer(5)], token: token,
        ) == .notFound)
        #expect(item.currentQuantity == 90)
    }

    @Test
    func `No tool edits or deletes a row`() {
        let registry = AgentToolRegistry.standard
        let writes = registry.tools.filter { $0.writeTool != nil }
        #expect(Set(writes.map(\.name)) == ["piru_log_dose", "piru_add_session_note", "piru_restock_inventory"])
        for tool in registry.tools {
            #expect(!tool.annotations.destructiveHint, "\(tool.name)")
            #expect(!tool.annotations.openWorldHint, "\(tool.name)")
            #expect(tool.annotations.readOnlyHint == (tool.writeTool == nil), "\(tool.name)")
            for verb in ["delete", "remove", "edit", "update", "clear"] {
                #expect(!tool.name.contains(verb), "\(tool.name)")
            }
        }
    }
}
