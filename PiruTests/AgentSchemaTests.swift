import Foundation
import SwiftData
import Testing
@testable import Piru

/// Every answer a tool or resource gives fits the schema it publishes, and
/// the schemas themselves are what `tools/list` promises: closed objects, an
/// output schema per tool, and hints that match what the tool does.
@Suite("Agent — schemas")
@MainActor
struct AgentSchemaTests {
    /// A journal with something for every tool to read: doses in a session
    /// with a note, a benzodiazepine and two opioids for the equivalence
    /// references, a scheduled medication, and a stock item.
    private func seededBench() throws -> AgentTestBench {
        let bench = try AgentTestBench()
        let caffeine = bench.dose("Caffeine", 100, hoursAgo: 1, notes: "with breakfast", tags: ["morning"], place: "Home")
        bench.dose("Alprazolam", 0.5, hoursAgo: 30)
        bench.dose("Oxycodone", 5, hoursAgo: 50)
        bench.dose("Methadone", 10, hoursAgo: 70)
        bench.dose("Caffeine", 80, hoursAgo: 26)
        let session = try #require(caffeine.session)
        bench.context.insert(SessionNote(
            timestamp: bench.now.addingTimeInterval(-1_800), text: "steady", mood: 1, heartRate: 72, kind: .checkIn,
            session: session,
        ))
        bench.context.insert(DailyDoseItem(
            substance: "Caffeine", amount: 100, startDate: bench.now.addingTimeInterval(-7 * 86_400),
            reminderTimesMinutes: [8 * 60, 20 * 60],
        ))
        let start = bench.now.addingTimeInterval(-7 * 86_400)
        let item = InventoryItem(
            substance: "Caffeine", unit: "mg", trackingStart: start, lowStockThreshold: 200,
            manualEvents: [ManualEvent(kind: .initial, amount: 1_000, date: start)],
        )
        bench.context.insert(item)
        InventoryService.recompute(item, in: bench.context, notify: false)
        try bench.save()
        return bench
    }

    private func everyScope(
        _ bench: AgentTestBench, mode: AgentWriteMode = .direct,
    ) throws -> String {
        try bench.grant(
            Set(AgentScope.allCases), writeMode: mode,
            policy: AgentWritePolicy(
                allowedTools: Set(AgentWriteTool.allCases), maxWritesPerDay: 50, allowedSubstances: nil,
                maxBackdateHours: 24, requireDryRunCheck: false,
            ),
        ).token
    }

    private func stamp(_ date: Date) -> AgentJSON {
        .string(date.formatted(.iso8601))
    }

    /// One call or more per tool, with the arguments that reach most of its output.
    private func samples(_ bench: AgentTestBench) -> [(tool: String, arguments: [String: AgentJSON])] {
        [
            ("piru_get_active_state", [:]),
            ("piru_get_recent_sessions", ["sinceDays": .integer(30), "includeMaintenance": .bool(true)]),
            ("piru_search_entries", ["substance": .string("Caffeine"), "tag": .string("morning")]),
            ("piru_search_entries", ["since": stamp(bench.now.addingTimeInterval(-7 * 86_400)), "order": .string("oldest")]),
            ("piru_get_tolerance", ["includeInactive": .bool(true)]),
            ("piru_get_usage_insights", ["range": .string("30d")]),
            ("piru_get_usage_insights", ["range": .string("7d"), "substance": .string("Caffeine")]),
            ("piru_simulate_dose", ["substance": .string("Alprazolam"), "amount": .number(0.25), "unit": .string("mg")]),
            ("piru_simulate_dose", ["substance": .string("Caffeine")]),
            (
                "piru_simulate_dose",
                ["substance": .string("Alprazolam"), "withSubstances": .array([.string("Morphine")]), "againstActiveSession": .bool(false)],
            ),
            ("piru_lookup_substance", ["query": .string("MDMA"), "includeDeepPharmacology": .bool(true)]),
            ("piru_lookup_substance", ["query": .string("Sertraline"), "countryCode": .string("US")]),
            ("piru_lookup_substance", ["query": .string("Ketamine"), "countryCode": .string("FR")]),
            ("piru_lookup_substance", ["query": .string("Caffeine")]),
            ("piru_get_inventory_and_schedule", ["includeEmpty": .bool(true), "dueWindowHours": .integer(24)]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(50), "dryRun": .bool(true)]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(50), "unit": .string("mg"), "tags": .array([.string("agent")])]),
            ("piru_add_session_note", ["text": .string("calm"), "mood": .integer(1)]),
            ("piru_restock_inventory", ["itemName": .string("Caffeine"), "deltaAmount": .integer(500), "unit": .string("mg")]),
        ]
    }

    @Test
    func `Every tool's answer fits the output schema it publishes`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try seededBench()
        let token = try everyScope(bench)
        let registry = AgentToolRegistry.standard
        var exercised: Set<String> = []
        for sample in samples(bench) {
            let tool = try #require(registry.tool(named: sample.tool))
            let answer = try await bench.answer(sample.tool, sample.arguments, token: token)
            #expect(answer.errorCode == nil, "\(sample.tool) was refused")
            let violation = tool.output.firstViolation(in: answer, at: sample.tool)
            #expect(violation == nil, "\(violation ?? "")")
            exercised.insert(sample.tool)
        }
        // A new tool joins the samples, or this fails.
        #expect(exercised == Set(registry.tools.map(\.name)))
    }

    @Test
    func `A proposal and an empty journal still fit the output schemas`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let empty = try AgentTestBench()
        let readToken = try everyScope(empty, mode: .disabled)
        let registry = AgentToolRegistry.standard
        for tool in registry.tools where tool.writeTool == nil {
            let arguments: [String: AgentJSON] = switch tool.name {
            case "piru_simulate_dose": ["substance": .string("Caffeine"), "amount": .integer(100)]
            case "piru_lookup_substance": ["query": .string("Caffeine")]
            default: [:]
            }
            let answer = try await empty.answer(tool.name, arguments, token: readToken)
            #expect(tool.output.firstViolation(in: answer, at: tool.name) == nil, "\(tool.name) on an empty journal")
        }

        let staged = try seededBench()
        let stagingToken = try everyScope(staged, mode: .stageAndConfirm)
        let logDose = try #require(registry.tool(named: "piru_log_dose"))
        let proposal = try await staged.answer("piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(50)], token: stagingToken)
        #expect(proposal["status"]?.stringValue == AgentWriteOutput.pendingConfirmation)
        #expect(logDose.output.firstViolation(in: proposal, at: "proposal") == nil)
    }

    @Test
    func `A lookback cap and missing scopes leave answers inside their schemas`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try seededBench()
        let token = try bench.grant([.reference, .active, .history, .insights, .tolerance, .inventory], lookbackDays: 1).token
        let registry = AgentToolRegistry.standard
        for sample in samples(bench) {
            let tool = try #require(registry.tool(named: sample.tool))
            guard tool.writeTool == nil else { continue }
            let answer = await bench.call(sample.tool, sample.arguments, token: token).structuredContent
            if answer.errorCode != nil { continue }
            #expect(tool.output.firstViolation(in: answer, at: sample.tool) == nil, "\(sample.tool) under a one-day cap")
            #expect(!answer.text.contains("with breakfast"), "\(sample.tool) showed a note the grant does not read")
        }
    }

    @Test
    func `A refusal has the one error shape`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try seededBench()
        let token = try bench.grant([.reference]).token
        let refused = await bench.call("piru_get_active_state", token: token)
        let error = try #require(refused.structuredContent["error"])
        #expect(Set(error.objectValue?.keys.map(\.self) ?? []) == Set(["code", "message", "retryable"]))
        #expect(error["code"]?.stringValue == AgentErrorCode.scopeDenied.rawValue)
        #expect(error["retryable"]?.boolValue == false)
        #expect(refused.isError)
    }

    @Test
    func `The resources answer inside their shapes`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try seededBench()
        let token = try everyScope(bench)
        let enforcer = bench.enforcer

        let capabilities = await enforcer.read(resource: AgentResources.capabilitiesURI, caller: .token(token))
        guard case let .json(document) = try #require(capabilities.content) else {
            Issue.record("capabilities is not JSON")
            return
        }
        #expect(AgentResources.capabilitiesSchema.firstViolation(in: document, at: "capabilities") == nil)
        #expect(Set(document["tools"]?.items.compactMap(\.stringValue) ?? []) == Set(AgentToolRegistry.standard.tools.map(\.name)))

        for uri in [AgentResources.currentBriefURI, AgentResources.weekBriefURI] {
            let brief = await enforcer.read(resource: uri, caller: .token(token))
            #expect(brief.error == nil, "\(uri): \(brief.error?.message ?? "")")
            #expect(brief.content?.mimeType == "text/markdown")
            #expect(brief.content?.text.contains(AgentMeta.disclaimer) == true, "\(uri) carries the disclaimer")
        }
    }

    @Test
    func `Every published schema is closed and dated 2020-12`() {
        let registry = AgentToolRegistry.standard
        for tool in registry.tools {
            for schema in [tool.input.jsonSchema, tool.output.jsonSchema] {
                #expect(schema["$schema"]?.stringValue == "https://json-schema.org/draft/2020-12/schema")
                #expect(schema["type"]?.stringValue == "object")
                #expect(schema["additionalProperties"] == .bool(false))
            }
            #expect(tool.output.jsonSchema["required"]?.items.contains(.string(AgentTool.metaMember)) == true)
            #expect(!tool.annotations.openWorldHint)
            #expect(!tool.annotations.destructiveHint)
            #expect(tool.annotations.readOnlyHint == (tool.writeTool == nil))
            #expect(tool.annotations.idempotentHint == (tool.writeTool == nil))
            #expect(!tool.description.isEmpty && !tool.title.isEmpty)
        }
        #expect(Set(registry.tools.map(\.name)).count == registry.tools.count)
    }

    @Test
    func `The schema checker finds each kind of break`() {
        let schema = AgentSchema.object([
            .required("name", .text(5)),
            .optional("count", .integer(1 ... 3)),
            .optional("ratio", .number(0 ... 1)),
            .optional("when", .dateTime),
            .optional("kind", .oneOf(["a", "b"])),
            .optional("flags", .list(.boolean, max: 2)),
            .optional("map", .dictionary(.anyInteger)),
        ])
        let fits: AgentJSON = .object([
            "name": .string("ok"), "count": .integer(2), "ratio": .number(0.5), "when": .string("2026-12-25T23:03:00Z"),
            "kind": .string("a"), "flags": .array([.bool(true)]), "map": .object(["x": .integer(1)]),
        ])
        #expect(schema.firstViolation(in: fits) == nil)
        let breaks: [[String: AgentJSON]] = [
            [:],
            ["name": .string("too long")],
            ["name": .integer(1)],
            ["name": .string("ok"), "extra": .bool(true)],
            ["name": .string("ok"), "count": .integer(4)],
            ["name": .string("ok"), "count": .number(1.5)],
            ["name": .string("ok"), "ratio": .number(2)],
            ["name": .string("ok"), "when": .string("yesterday")],
            ["name": .string("ok"), "when": .string("2026-12-25T23:03:00")],
            ["name": .string("ok"), "kind": .string("c")],
            ["name": .string("ok"), "flags": .array([.bool(true), .bool(false), .bool(true)])],
            ["name": .string("ok"), "flags": .array([.integer(1)])],
            ["name": .string("ok"), "map": .object(["x": .string("1")])],
        ]
        for value in breaks {
            #expect(schema.firstViolation(in: .object(value)) != nil, "\(value) passed")
        }
        #expect(schema.firstViolation(in: .array([])) != nil)
    }
}
