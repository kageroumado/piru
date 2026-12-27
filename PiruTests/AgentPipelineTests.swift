import Foundation
import SwiftData
import Testing
@testable import Piru

/// The steps every call passes before a handler runs: the token, the pause
/// switch, the rate limit, the tool list, the argument check, and what the
/// activity log keeps.
@MainActor
@Suite("Agent pipeline")
struct AgentPipelineTests {
    // MARK: Tokens

    @Test
    func `A token is shown once and only its hash is kept`() throws {
        let bench = try AgentTestBench()
        let made = try bench.grant([.history])

        #expect(made.token.hasPrefix(AgentToken.scheme))
        // 32 random bytes are 43 base64url characters.
        let secret = String(made.token.dropFirst(AgentToken.scheme.count))
        #expect(secret.count == 43)
        #expect(secret.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(made.grant.tokenHash == AgentToken.hash(made.token))
        #expect(made.grant.tokenHash.count == 32)
        #expect(made.grant.tokenPrefix == String(secret.prefix(8)))
        #expect(try bench.grant([.history]).token != made.token)

        let folder = bench.folder(for: .real)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let contents = try #require(String(bytes: Data(contentsOf: file), encoding: .utf8))
            #expect(!contents.contains(made.token))
            #expect(!contents.contains(secret))
        }
        // A store read back from disk knows the grant by its hash.
        let reread = AgentGrantStore(folder: folder)
        #expect(reread.grant(matching: AgentToken.hash(made.token))?.id == made.grant.id)
        #expect(reread.grant(matching: AgentToken.hash(made.token + "x")) == nil)
    }

    @Test
    func `A wrong, malformed, revoked, expired or rotated token is unauthorized`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let made = try bench.grant([.history])
        #expect(await bench.refusal("piru_search_entries", [:], token: made.token) == nil)

        let wrong = [
            AgentToken.mint(), "", "piru_ag_", "Bearer " + made.token, made.token + "x", String(made.token.dropLast()),
            made.token.uppercased(), AgentToken.scheme + String(repeating: "a", count: 500),
        ]
        for token in wrong {
            let result = await bench.call("piru_search_entries", [:], token: token)
            #expect(result.error == .unauthorized, "\(token.prefix(12))")
        }

        let expiring = try bench.grant([.history], expiresAt: bench.now.addingTimeInterval(60))
        #expect(await bench.refusal("piru_search_entries", [:], token: expiring.token) == nil)
        bench.now += 61
        #expect(await bench.refusal("piru_search_entries", [:], token: expiring.token) == .unauthorized)

        let rotated = try #require(try bench.stores().grants.rotateToken(of: made.grant.id))
        #expect(await bench.refusal("piru_search_entries", [:], token: made.token) == .unauthorized)
        #expect(await bench.refusal("piru_search_entries", [:], token: rotated) == nil)

        bench.enforcer.revoke(made.grant.id)
        #expect(await bench.refusal("piru_search_entries", [:], token: rotated) == .unauthorized)
        #expect(bench.enforcer.tools(for: .token(rotated)).error == .unauthorized)
        #expect(bench.prepareCount == 3)
    }

    @Test
    func `Digests are compared over their whole length`() {
        let digest = AgentToken.hash("piru_ag_one")
        var near = digest
        near[near.count - 1] ^= 1
        #expect(AgentToken.constantTimeEquals(digest, digest))
        #expect(!AgentToken.constantTimeEquals(digest, near))
        #expect(!AgentToken.constantTimeEquals(digest, digest.dropLast()))
        #expect(!AgentToken.constantTimeEquals(digest, Data()))
    }

    @Test
    func `The pause switch refuses every agent and leaves Shortcuts alone`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.grant([.history]).token
        try bench.stores().grants.setPaused(true)

        let paused = await bench.call("piru_search_entries", [:], token: token)
        #expect(paused.error?.code == .agentsPaused)
        #expect(paused.error?.retryable == true)
        #expect(bench.enforcer.tools(for: .token(token)).error?.code == .agentsPaused)
        let shortcut = await bench.enforcer.call("piru_search_entries", caller: .shortcuts)
        #expect(shortcut.error == nil)

        try bench.stores().grants.setPaused(false)
        #expect(await bench.refusal("piru_search_entries", [:], token: token) == nil)
    }

    @Test
    func `Shortcuts read under their own policy and never write`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 1, notes: "ZZSHORTCUTNOTE")
        bench.dose("Ketamine", 50, route: .insufflation, hoursAgo: 60 * 24)
        try bench.save()

        let search = await bench.enforcer.call("piru_search_entries", caller: .shortcuts)
        #expect(search.error == nil)
        // The default policy reads 30 days back and no notes.
        #expect(search.structuredContent["entries"]?.items.count == 1)
        #expect(!search.structuredContent.text.contains("ZZSHORTCUTNOTE"))
        let write = await bench.enforcer.call(
            "piru_log_dose", arguments: .object(["substance": .string("Caffeine"), "amount": .integer(100)]), caller: .shortcuts,
        )
        #expect(write.error?.code == .scopeDenied)
        #expect(try bench.doseCount() == 2)

        var policy = try bench.stores().grants.shortcuts
        policy.scopes = [.reference]
        try bench.stores().grants.setShortcuts(policy)
        #expect(await bench.enforcer.call("piru_search_entries", caller: .shortcuts).error?.code == .scopeDenied)
        policy.isEnabled = false
        try bench.stores().grants.setShortcuts(policy)
        #expect(await bench.enforcer.call("piru_lookup_substance", arguments: .object(["query": .string("Caffeine")]), caller: .shortcuts)
            .error?.code == .unauthorized)

        // The policy survives a reload, an all-time lookback included.
        policy.maxLookbackDays = nil
        try bench.stores().grants.setShortcuts(policy)
        #expect(AgentGrantStore(folder: bench.folder(for: .real)).shortcuts == policy)
    }

    // MARK: Rate limit

    @Test
    func `The sixty-first call in a minute is refused, and the next minute answers`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.grant([.reference]).token
        let other = try bench.grant([.reference]).token
        let arguments: [String: AgentJSON] = ["query": .string("Caffeine")]

        for index in 0 ..< AgentRateLimiter.callsPerMinute {
            #expect(await bench.refusal("piru_lookup_substance", arguments, token: token) == nil, "call \(index)")
        }
        let refused = await bench.call("piru_lookup_substance", arguments, token: token)
        #expect(refused.error?.code == .rateLimited)
        #expect(refused.error?.retryable == true)
        // A refused call counts against nobody else, and a call that fails
        // its argument check still counts.
        #expect(await bench.refusal("piru_lookup_substance", arguments, token: other) == nil)
        #expect(await bench.refusal("piru_lookup_substance", ["nope": .bool(true)], token: token) == .rateLimited)

        bench.now += 61
        #expect(await bench.refusal("piru_lookup_substance", arguments, token: token) == nil)
    }

    // MARK: Listing

    @Test
    func `tools/list holds exactly what the grant may call`() throws {
        let bench = try AgentTestBench()
        let all = Set(AgentToolRegistry.standard.tools.map(\.name))
        #expect(all.count == 11)

        func listed(_ scopes: Set<AgentScope>, _ mode: AgentWriteMode = .disabled, _ writes: Set<AgentWriteTool> = []) throws -> Set<String> {
            let token = try bench.grant(scopes, writeMode: mode, policy: AgentWritePolicy(allowedTools: writes)).token
            return try Set(bench.enforcer.tools(for: .token(token)).get().map(\.name))
        }

        #expect(try listed([]).isEmpty)
        #expect(try listed([.reference]) == ["piru_lookup_substance", "piru_simulate_dose"])
        #expect(try listed([.active]) == ["piru_get_active_state"])
        #expect(try listed([.history]) == ["piru_get_recent_sessions", "piru_search_entries"])
        #expect(try listed([.tolerance]) == ["piru_get_tolerance"])
        #expect(try listed([.insights]) == ["piru_get_usage_insights"])
        #expect(try listed([.inventory]) == ["piru_get_inventory_and_schedule"])
        // The scopes that widen an answer open no tool of their own.
        #expect(try listed([.notes, .vitals, .locations]).isEmpty)
        #expect(try listed([], .stageAndConfirm, [.logDose]) == ["piru_log_dose"])
        #expect(try listed([], .direct, [.addSessionNote, .restockInventory]) == ["piru_add_session_note"])
        // A refill tells what is kept, so it needs the inventory scope as well.
        #expect(try listed([.inventory], .direct, [.restockInventory]) == ["piru_get_inventory_and_schedule", "piru_restock_inventory"])
        #expect(try listed([], .disabled, Set(AgentWriteTool.allCases)).isEmpty)
        #expect(try listed(Set(AgentScope.allCases), .direct, Set(AgentWriteTool.allCases)) == all)

        let token = try bench.grant([.active]).token
        let resources = try bench.enforcer.resources(for: .token(token)).get().map(\.uri)
        #expect(resources == [AgentResources.capabilitiesURI, AgentResources.currentBriefURI])
    }

    @Test
    func `Every tool carries a schema pair, hints and a description`() {
        for tool in AgentToolRegistry.standard.tools {
            let descriptor = tool.descriptor
            #expect(descriptor.name.hasPrefix("piru_"), "\(tool.name)")
            #expect(!descriptor.title.isEmpty && !descriptor.description.isEmpty, "\(tool.name)")
            #expect(!descriptor.description.localizedCaseInsensitiveContains("harm reduction"), "\(tool.name)")
            for schema in [descriptor.inputSchema, descriptor.outputSchema] {
                #expect(schema["$schema"]?.stringValue == "https://json-schema.org/draft/2020-12/schema", "\(tool.name)")
                #expect(schema["type"]?.stringValue == "object", "\(tool.name)")
                #expect(schema["additionalProperties"]?.boolValue == false, "\(tool.name)")
            }
            #expect(descriptor.outputSchema["properties"]?[AgentTool.metaMember] != nil, "\(tool.name)")
            #expect(descriptor.annotations.openWorldHint == false, "\(tool.name)")
        }
    }

    @Test
    func `An unknown tool is refused by name and logged without it`() async throws {
        let bench = try AgentTestBench()
        let token = try bench.grant([.history]).token
        let result = await bench.call("piru_delete_everything_ZZTOOLNAME", [:], token: token)
        #expect(result.error?.code == .unknownTool)
        let row = try #require(try bench.stores().audit.entries.last)
        #expect(row.tool == "unknown")
        #expect(row.outcome == AgentErrorCode.unknownTool.rawValue)
    }

    // MARK: Arguments

    @Test
    func `Arguments that break a tool's schema are refused before the journal is opened`() async throws {
        let bench = try AgentTestBench()
        let token = try bench.grant(Set(AgentScope.allCases), writeMode: .direct, policy: AgentWritePolicy(
            allowedTools: Set(AgentWriteTool.allCases),
        )).token
        let long = String(repeating: "x", count: 5_000)

        let refused: [(String, [String: AgentJSON])] = [
            // Unknown members.
            ("piru_get_active_state", ["verbose": .bool(true)]),
            ("piru_search_entries", ["substance": .string("Caffeine"), "includeDeleted": .bool(true)]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "profileID": .string(UUID().uuidString)]),
            // Wrong types.
            ("piru_search_entries", ["limit": .string("10")]),
            ("piru_search_entries", ["limit": .number(2.5)]),
            ("piru_search_entries", ["substance": .integer(7)]),
            ("piru_search_entries", ["substance": .null]),
            ("piru_get_recent_sessions", ["includeMaintenance": .string("true")]),
            ("piru_get_tolerance", ["substances": .string("Caffeine")]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "amount": .string("100")]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "tags": .array([.integer(1)])]),
            // Out of range.
            ("piru_search_entries", ["limit": .integer(0)]),
            ("piru_search_entries", ["limit": .integer(201)]),
            ("piru_get_recent_sessions", ["sinceDays": .integer(-1)]),
            ("piru_get_recent_sessions", ["limit": .integer(51)]),
            ("piru_get_inventory_and_schedule", ["dueWindowHours": .integer(1_000)]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(-5)]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "amount": .number(1e12)]),
            ("piru_add_session_note", ["text": .string("x"), "shulgin": .integer(5)]),
            ("piru_add_session_note", ["text": .string("x"), "mood": .integer(-4)]),
            ("piru_restock_inventory", ["itemName": .string("Caffeine"), "deltaAmount": .integer(0)]),
            // Oversized strings and lists.
            ("piru_lookup_substance", ["query": .string(long)]),
            ("piru_search_entries", ["text": .string(long)]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "notes": .string(long)]),
            ("piru_add_session_note", ["text": .string(long)]),
            ("piru_get_tolerance", ["substances": .array(Array(repeating: .string("Caffeine"), count: 100))]),
            // Values outside an enumeration, and dates that are not dates.
            ("piru_search_entries", ["route": .string("telepathic")]),
            ("piru_search_entries", ["order": .string("random")]),
            ("piru_get_usage_insights", ["range": .string("forever")]),
            ("piru_search_entries", ["since": .string("yesterday")]),
            ("piru_log_dose", ["substance": .string("Caffeine"), "time": .string("2026-12-25")]),
            // Missing a required member.
            ("piru_lookup_substance", [:]),
            ("piru_log_dose", ["amount": .integer(100)]),
            ("piru_restock_inventory", ["itemName": .string("Caffeine")]),
        ]
        for (tool, arguments) in refused {
            let result = await bench.call(tool, arguments, token: token)
            #expect(result.error?.code == .invalidArguments, "\(tool) \(AgentJSON.object(arguments).text.prefix(80))")
        }
        // Arguments that are no object at all.
        for arguments in [AgentJSON.array([]), .string("{}"), .null] {
            let result = await bench.enforcer.call("piru_search_entries", arguments: arguments, caller: .token(token))
            #expect(result.error?.code == .invalidArguments)
        }
        // Nothing was resolved, loaded or read for any of them.
        #expect(bench.prepareCount == 0)
        #expect(try bench.doseCount() == 0)
        #expect(bench.enforcer.pendingActions.isEmpty)
    }

    @Test
    func `A window that ends before it starts, or a simulation a year out, is refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.grant([.history, .reference]).token
        #expect(await bench.refusal(
            "piru_search_entries", ["since": .string("2026-06-01T00:00:00Z"), "until": .string("2026-01-01T00:00:00Z")], token: token,
        ) == .invalidArguments)
        #expect(await bench.refusal(
            "piru_simulate_dose",
            ["substance": .string("Caffeine"), "atTime": .string(bench.now.addingTimeInterval(400 * 86_400).formatted(.iso8601))],
            token: token,
        ) == .invalidArguments)
        #expect(await bench.refusal("piru_lookup_substance", ["query": .string("zz no such substance")], token: token) == .substanceUnknown)
    }

    // MARK: Activity log

    @Test
    func `The activity log keeps argument names and never a value`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 1, notes: "ZZAUDITNOTE")
        try bench.save()
        let made = try bench.grant(Set(AgentScope.allCases), name: "Audited agent")

        _ = await bench.call("piru_search_entries", ["text": .string("ZZAUDITVALUE"), "substance": .string("Caffeine")], token: made.token)
        _ = await bench.call("piru_search_entries", ["ZZAUDITKEY": .string("ZZAUDITVALUE")], token: made.token)
        _ = await bench.call("piru_lookup_substance", ["query": .string("ZZAUDITQUERY")], token: made.token)
        _ = await bench.enforcer.read(resource: AgentResources.currentBriefURI, caller: .token(made.token))

        let entries = try bench.stores().audit.entries
        #expect(entries.map(\.tool) == ["piru_search_entries", "piru_search_entries", "piru_lookup_substance", "resource:brief-current"])
        #expect(entries.map(\.parameterKeys) == [["substance", "text"], [], ["query"], []])
        #expect(entries.map(\.outcome) == ["ok", "invalid_arguments", "substance_unknown", "ok"])
        #expect(entries.allSatisfy { $0.grantID == made.grant.id && $0.grantName == "Audited agent" && $0.durationMs >= 0 })

        let file = bench.folder(for: .real).appendingPathComponent("activity.jsonl")
        let contents = try #require(String(bytes: Data(contentsOf: file), encoding: .utf8))
        for value in ["ZZAUDITVALUE", "ZZAUDITKEY", "ZZAUDITQUERY", "ZZAUDITNOTE", "Caffeine", made.token] {
            #expect(!contents.contains(value), "\(value) reached the activity log")
        }
        #expect(AgentAuditLog(folder: bench.folder(for: .real)).entries == entries)
    }

    @Test
    func `The activity log is a ring of a thousand`() throws {
        let bench = try AgentTestBench()
        let folder = bench.folder(for: .real)
        let log = AgentAuditLog(folder: folder)
        let total = AgentAuditLog.capacity * 2 + 300
        for index in 0 ..< total {
            log.record(AgentAuditEntry(
                id: UUID(), timestamp: bench.now.addingTimeInterval(Double(index)), grantID: nil, grantName: nil,
                tool: "tool-\(index)", parameterKeys: [], outcome: AgentAuditEntry.successOutcome, durationMs: 1,
            ))
        }
        #expect(log.entries.count == AgentAuditLog.capacity)
        #expect(log.entries.first?.tool == "tool-\(total - AgentAuditLog.capacity)")
        #expect(log.entries.last?.tool == "tool-\(total - 1)")

        // The file is cut back as it grows, and a reload reads the newest thousand.
        let lines = try #require(String(bytes: Data(contentsOf: folder.appendingPathComponent("activity.jsonl")), encoding: .utf8))
            .split(separator: "\n").count
        #expect(lines < AgentAuditLog.capacity * 2)
        let reloaded = AgentAuditLog(folder: folder)
        #expect(reloaded.entries == log.entries)

        log.clear()
        #expect(log.entries.isEmpty)
        #expect(AgentAuditLog(folder: folder).entries.isEmpty)
    }

    @Test
    func `A caller with no grant cannot fill the activity log`() async throws {
        let bench = try AgentTestBench()
        _ = try bench.grant([.history])
        for _ in 0 ..< 50 {
            _ = await bench.call("piru_search_entries", [:], token: AgentToken.mint())
        }
        let entries = try bench.stores().audit.entries
        #expect(entries.count == 1)
        #expect(entries.first?.grantID == nil)
        #expect(entries.first?.outcome == AgentErrorCode.unauthorized.rawValue)
    }

    // MARK: Files

    @Test
    func `What the agent stores keep is sealed with the journal and gone with it`() async throws {
        let bench = try AgentTestBench()
        let token = try bench.grant([.history]).token
        _ = await bench.call("piru_search_entries", ["limit": .integer(0)], token: token)

        let container = bench.root.deletingLastPathComponent().deletingLastPathComponent()
        let folder = bench.folder(for: .real)
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(Set(kept.map(\.lastPathComponent)) == ["grants.json", "activity.jsonl"])
        let sealed = Set(StoreSeal.journalFiles(container: container, caches: nil).map(\.standardizedFileURL))
        #expect(sealed.isSuperset(of: kept.map(\.standardizedFileURL)))
        // The folder that holds every lens's files is left out of device backups.
        let deviceOnly = ProfileRegistry.deviceOnlyFolder(in: container)
        #expect(try deviceOnly.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        AgentFiles.forget(owner: bench.realID, in: container)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test
    func `A grant's limits are clamped as it is made and as it is read`() throws {
        let bench = try AgentTestBench()
        let made = try bench.grant(
            [.history], lookbackDays: 0, writeMode: .direct,
            policy: AgentWritePolicy(allowedTools: [.logDose], maxWritesPerDay: 100_000, maxBackdateHours: -3),
            name: "  " + String(repeating: "n", count: 200),
        ).grant
        #expect(made.maxLookbackDays == 1)
        #expect(made.name.count == AgentGrant.maximumNameLength)
        #expect(made.writePolicy?.maxWritesPerDay == 100)
        #expect(made.writePolicy?.maxBackdateHours == 0)

        // A policy file edited by hand reads through the same clamps.
        let edited = Data(#"{"allowedTools":["logDose"],"maxWritesPerDay":999999,"maxBackdateHours":99999}"#.utf8)
        let policy = try JSONDecoder().decode(AgentWritePolicy.self, from: edited)
        #expect(policy.maxWritesPerDay == 100)
        #expect(policy.maxBackdateHours == 720)
        #expect(policy.requireDryRunCheck == false)

        // A grant with writes off holds no write policy.
        let reader = try bench.grant([.history], writeMode: .disabled, policy: AgentWritePolicy(allowedTools: [.logDose])).grant
        #expect(reader.writePolicy == nil)
        #expect(!reader.allowsWrite(.logDose))
    }
}
