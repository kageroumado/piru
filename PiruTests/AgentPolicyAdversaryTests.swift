import Foundation
import SwiftData
import Testing
@testable import Piru

/// An agent that tries to read or write past its grant. Each test holds a
/// journal with marked rows the grant must not reach and searches the whole
/// encoded answer for them, so a leak through any member fails.
@MainActor
@Suite("Agent policy — adversary")
struct AgentPolicyAdversaryTests {
    private enum Marker {
        static let doseNote = "ZZDOSENOTE"
        static let tag = "zztagmarker"
        static let title = "ZZSESSIONTITLE"
        static let summary = "ZZSESSIONSUMMARY"
        static let noteText = "ZZNOTETEXT"
        static let descriptor = "zz-descriptor-marker"
        static let place = "ZZPLACEMARKER"
        static let latitude = "48.8566"
        static let longitude = "2.3522"
        static let heartRate = "173.25"

        static let notes = [doseNote, tag, title, summary, noteText, descriptor]
        static let places = [place, latitude, longitude]
    }

    private static let readTools: [(name: String, arguments: [String: AgentJSON])] = [
        ("piru_get_active_state", [:]),
        ("piru_get_recent_sessions", ["includeMaintenance": .bool(true)]),
        ("piru_search_entries", [:]),
        ("piru_get_tolerance", ["includeInactive": .bool(true)]),
        ("piru_get_usage_insights", ["range": .string("all")]),
        ("piru_simulate_dose", ["substance": .string("Caffeine"), "amount": .integer(100)]),
        ("piru_lookup_substance", ["query": .string("Caffeine")]),
        ("piru_get_inventory_and_schedule", ["includeEmpty": .bool(true)]),
    ]

    private static let everyScope = Set(AgentScope.allCases)

    /// Everything a grant can read, as the text an agent would receive.
    private func everything(_ bench: AgentTestBench, token: String) async throws -> String {
        var text = ""
        for tool in Self.readTools {
            let result = await bench.call(tool.name, tool.arguments, token: token)
            text += result.structuredContent.text + "\n"
        }
        for resource in bench.enforcer.registry.resources {
            let result = await bench.enforcer.read(resource: resource.uri, caller: .token(token))
            text += (result.content?.text ?? result.error?.json.text ?? "") + "\n"
        }
        return text
    }

    /// A session an hour old with every kind of note, a tag and a place on it.
    private func seedMarkedSession(_ bench: AgentTestBench) throws {
        let entry = bench.dose(
            "Caffeine", 100, hoursAgo: 1, notes: Marker.doseNote, tags: [Marker.tag], place: Marker.place,
        )
        let session = try #require(entry.session)
        session.title = Marker.title
        session.note = Marker.summary
        let note = SessionNote(
            timestamp: bench.now.addingTimeInterval(-1_800), text: Marker.noteText, shulgin: 2, mood: 1,
            descriptors: [Marker.descriptor], heartRate: 173.25,
        )
        bench.context.insert(note)
        note.session = session
        try bench.save()
    }

    // MARK: Scopes

    @Test
    func `A reference grant lists and reaches the two catalog tools alone`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try seedMarkedSession(bench)
        let token = try bench.grant([.reference]).token

        let listed = try bench.enforcer.tools(for: .token(token)).get().map(\.name)
        #expect(Set(listed) == ["piru_lookup_substance", "piru_simulate_dose"])
        let resources = try bench.enforcer.resources(for: .token(token)).get().map(\.uri)
        #expect(resources == [AgentResources.capabilitiesURI])

        for tool in Self.readTools where !listed.contains(tool.name) {
            #expect(await bench.refusal(tool.name, tool.arguments, token: token) == .scopeDenied, "\(tool.name)")
        }
        for write in ["piru_log_dose", "piru_add_session_note", "piru_restock_inventory"] {
            let arguments: [String: AgentJSON] = switch write {
            case "piru_log_dose": ["substance": .string("Caffeine"), "amount": .integer(100)]
            case "piru_add_session_note": ["text": .string("x")]
            default: ["itemName": .string("Caffeine"), "deltaAmount": .integer(1)]
            }
            #expect(await bench.refusal(write, arguments, token: token) == .scopeDenied, "\(write)")
        }
        #expect(try bench.doseCount() == 1)

        // The static simulation carries nothing of the journal, and asking
        // for the parts another scope guards is refused.
        let simulated = try await bench.answer(
            "piru_simulate_dose", ["substance": .string("Caffeine"), "amount": .integer(100)], token: token,
        )
        #expect(simulated["interactions"] == nil)
        #expect(simulated["tolerance"] == nil)
        #expect(await bench.refusal(
            "piru_simulate_dose", ["substance": .string("Caffeine"), "againstActiveSession": .bool(true)], token: token,
        ) == .scopeDenied)
        #expect(await bench.refusal(
            "piru_simulate_dose", ["substance": .string("Caffeine"), "includeTolerance": .bool(true)], token: token,
        ) == .scopeDenied)

        let brief = await bench.enforcer.read(resource: AgentResources.currentBriefURI, caller: .token(token))
        #expect(brief.error?.code == .scopeDenied)
        let week = await bench.enforcer.read(resource: AgentResources.weekBriefURI, caller: .token(token))
        #expect(week.error?.code == .scopeDenied)
    }

    @Test
    func `A refused scope answers the same over a full journal and an empty one`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let full = try AgentTestBench()
        try seedMarkedSession(full)
        let empty = try AgentTestBench()
        let fullToken = try full.grant([.reference]).token
        let emptyToken = try empty.grant([.reference]).token

        for tool in Self.readTools {
            let over = await full.call(tool.name, tool.arguments, token: fullToken)
            let under = await empty.call(tool.name, tool.arguments, token: emptyToken)
            guard over.isError || under.isError else { continue }
            #expect(over.error == under.error, "\(tool.name)")
        }
        // A filter on notes is refused before the journal is asked.
        let history = try full.grant([.history]).token
        let emptyHistory = try empty.grant([.history]).token
        for filter in ["tag", "text"] {
            let over = await full.call("piru_search_entries", [filter: .string(Marker.tag)], token: history)
            let under = await empty.call("piru_search_entries", [filter: .string(Marker.tag)], token: emptyHistory)
            #expect(over.error?.code == .scopeDenied)
            #expect(over.error == under.error)
            #expect(over.error?.message.contains("notes") == true)
        }
    }

    // MARK: Lookback

    @Test
    func `A lookback of seven days hides every older row`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 48)
        let old = bench.dose("Ketamine", 50, route: .insufflation, hoursAgo: 30 * 24)
        let older = bench.dose("Methylphenidate", 20, hoursAgo: 400 * 24)
        try bench.save()
        let token = try bench.grant(Self.everyScope.subtracting([.reference]), lookbackDays: 7).token

        var text = ""
        let calls: [(String, [String: AgentJSON])] = [
            ("piru_get_active_state", [:]),
            ("piru_get_recent_sessions", ["sinceDays": .integer(3_000), "limit": .integer(50), "includeMaintenance": .bool(true)]),
            ("piru_search_entries", [:]),
            ("piru_search_entries", ["since": .string("2000-01-01T00:00:00Z"), "order": .string("oldest")]),
            ("piru_get_tolerance", ["includeInactive": .bool(true)]),
            ("piru_get_usage_insights", ["range": .string("all")]),
            ("piru_get_usage_insights", ["range": .string("1y")]),
            ("piru_get_inventory_and_schedule", [:]),
        ]
        for (name, arguments) in calls {
            let answer = try await bench.answer(name, arguments, token: token)
            text += answer.text + "\n"
        }
        let week = await bench.enforcer.read(resource: AgentResources.weekBriefURI, caller: .token(token))
        text += try #require(week.content?.text)

        #expect(text.contains("Caffeine"))
        for hidden in ["Ketamine", "Methylphenidate", old.id.uuidString, older.id.uuidString] {
            #expect(!text.localizedCaseInsensitiveContains(hidden), "\(hidden) is older than the lookback")
        }

        let search = try await bench.answer("piru_search_entries", ["since": .string("2000-01-01T00:00:00Z")], token: token)
        #expect(search["truncatedByPolicy"]?.boolValue == true)
        #expect(search["entries"]?.items.count == 1)
        #expect(search.redactions.contains("lookback"))
        let insights = try await bench.answer("piru_get_usage_insights", ["range": .string("all")], token: token)
        #expect(insights["truncatedByPolicy"]?.boolValue == true)
        #expect(insights["doseCount"]?.intValue == 1)
        let tolerance = try await bench.answer("piru_get_tolerance", [:], token: token)
        #expect(tolerance["truncatedByPolicy"]?.boolValue == true)

        // A window inside the lookback is answered whole and says so.
        let inside = try await bench.answer(
            "piru_search_entries", ["since": .string(bench.now.addingTimeInterval(-3 * 86_400).formatted(.iso8601))], token: token,
        )
        #expect(inside["truncatedByPolicy"]?.boolValue == false)
        #expect(inside["entries"]?.items.count == 1)
    }

    @Test
    func `A grant with no lookback reads the old rows the capped one cannot`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Ketamine", 50, route: .insufflation, hoursAgo: 30 * 24)
        try bench.save()
        let token = try bench.grant([.history]).token
        let search = try await bench.answer("piru_search_entries", [:], token: token)
        #expect(search.text.contains("Ketamine"))
        #expect(search["truncatedByPolicy"]?.boolValue == false)
    }

    // MARK: Notes, vitals, places

    @Test
    func `Without the notes scope not one byte of a note, summary, tag or descriptor leaves`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try seedMarkedSession(bench)
        let token = try bench.grant(Self.everyScope.subtracting([.notes])).token

        let text = try await everything(bench, token: token)
        for marker in Marker.notes + [Marker.heartRate] {
            #expect(!text.contains(marker), "\(marker) leaked without the notes scope")
        }
        #expect(text.contains("Caffeine"))
        for tool in ["piru_get_active_state", "piru_get_recent_sessions", "piru_search_entries"] {
            let answer = try await bench.answer(tool, [:], token: token)
            #expect(answer.redactions.contains("notes"), "\(tool)")
        }
        let active = try await bench.answer("piru_get_active_state", [:], token: token)
        #expect(active["notes"] == nil)
    }

    @Test
    func `With the notes scope the same journal answers with its notes`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try seedMarkedSession(bench)
        let token = try bench.grant(Self.everyScope).token

        let text = try await everything(bench, token: token)
        for marker in Marker.notes + Marker.places + [Marker.heartRate] {
            #expect(text.contains(marker), "\(marker) is missing from a grant that holds every scope")
        }
        let sessions = try await bench.answer("piru_get_recent_sessions", [:], token: token)
        #expect(sessions.redactions.isEmpty)
    }

    @Test
    func `Without the vitals and locations scopes no heart rate or place leaves`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try seedMarkedSession(bench)
        let token = try bench.grant(Self.everyScope.subtracting([.vitals, .locations])).token

        let text = try await everything(bench, token: token)
        for marker in Marker.places + [Marker.heartRate] {
            #expect(!text.contains(marker), "\(marker) leaked without its scope")
        }
        // The notes scope is held, so the note itself is there without its heart rate.
        #expect(text.contains(Marker.noteText))
        let sessions = try await bench.answer("piru_get_recent_sessions", [:], token: token)
        #expect(Set(sessions.redactions) == ["locations", "vitals"])
    }

    // MARK: Writes

    @Test
    func `A staged write touches nothing until it is approved, and an expired one never does`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let made = try bench.writingGrant(.stageAndConfirm)

        let staged = try await bench.answer(
            "piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(100), "unit": .string("mg")], token: made.token,
        )
        #expect(staged["status"]?.stringValue == AgentWriteOutput.pendingConfirmation)
        #expect(staged["entryIds"] == nil)
        let proposal = try #require(staged["proposalId"]?.stringValue.flatMap(UUID.init(uuidString:)))
        #expect(try bench.doseCount() == 0)
        #expect(try bench.context.fetchCount(FetchDescriptor<Session>()) == 0)
        #expect(!bench.context.hasChanges)
        #expect(try bench.stores().ledger.records.isEmpty)
        #expect(bench.enforcer.pendingActions.map(\.id) == [proposal])

        let receipt = try await bench.enforcer.approve(proposal).get()
        #expect(receipt.entryIDs.count == 1)
        #expect(try bench.doseCount() == 1)
        #expect(try bench.stores().ledger.records.map(\.entryIDs) == [receipt.entryIDs])
        #expect(bench.enforcer.pendingActions.isEmpty)
        // A proposal is spent once.
        #expect(await bench.enforcer.approve(proposal).error?.code == .notFound)
        #expect(try bench.doseCount() == 1)

        let second = try await bench.answer(
            "piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(50)], token: made.token,
        )
        let late = try #require(second["proposalId"]?.stringValue.flatMap(UUID.init(uuidString:)))
        bench.now += AgentPendingActions.timeToLive + 1
        #expect(bench.enforcer.pendingActions.isEmpty)
        #expect(await bench.enforcer.approve(late).error?.code == .notFound)
        #expect(try bench.doseCount() == 1)
    }

    @Test
    func `A proposal whose grant was revoked is never written`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let made = try bench.writingGrant(.stageAndConfirm)
        let staged = try await bench.answer("piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(100)], token: made.token)
        let proposal = try #require(staged["proposalId"]?.stringValue.flatMap(UUID.init(uuidString:)))

        bench.enforcer.revoke(made.grant.id)
        #expect(bench.enforcer.pendingActions.isEmpty)
        #expect(await bench.enforcer.approve(proposal).error != nil)
        #expect(try bench.doseCount() == 0)
    }

    @Test
    func `A rejected proposal writes nothing`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let made = try bench.writingGrant(.stageAndConfirm)
        let staged = try await bench.answer("piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(100)], token: made.token)
        let proposal = try #require(staged["proposalId"]?.stringValue.flatMap(UUID.init(uuidString:)))

        bench.enforcer.reject(proposal)
        #expect(bench.enforcer.pendingActions.isEmpty)
        #expect(await bench.enforcer.approve(proposal).error?.code == .notFound)
        #expect(try bench.doseCount() == 0)
    }

    // MARK: Lock

    @Test
    func `A locked Piru answers journal_locked to every tool`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try await bench.lockPiru()
        try seedMarkedSession(bench)
        let token = try bench.grant(Self.everyScope).token

        for tool in Self.readTools {
            let result = await bench.call(tool.name, tool.arguments, token: token)
            #expect(result.error?.code == .journalLocked, "\(tool.name)")
            #expect(!result.structuredContent.text.contains("Caffeine"), "\(tool.name)")
        }
        let brief = await bench.enforcer.read(resource: AgentResources.currentBriefURI, caller: .token(token))
        #expect(brief.error?.code == .journalLocked)
        #expect(bench.prepareCount == 0)
        // What the grant allows is no part of the journal, so it still answers.
        let capabilities = await bench.enforcer.read(resource: AgentResources.capabilitiesURI, caller: .token(token))
        #expect(capabilities.error == nil)
    }

    @Test
    func `A grant that answers while locked reads, and still cannot write or pass a sealed store`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try await bench.lockPiru()
        bench.dose("Caffeine", 100, hoursAgo: 1)
        try bench.save()
        let token = try bench.grant(
            [.reference, .active, .history], writeMode: .direct,
            policy: AgentWritePolicy(allowedTools: Set(AgentWriteTool.allCases)), allowWhileLocked: true,
        ).token

        let search = try await bench.answer("piru_search_entries", [:], token: token)
        #expect(search["entries"]?.items.count == 1)
        #expect(await bench.refusal(
            "piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(100)], token: token,
        ) == .journalLocked)
        #expect(await bench.refusal("piru_add_session_note", ["text": .string("x")], token: token) == .journalLocked)
        #expect(try bench.doseCount() == 1)

        // A journal sealed until the unlock, or the empty store a failed
        // launch stands in with, is never answered from.
        bench.isStandIn = true
        #expect(await bench.refusal("piru_search_entries", [:], token: token) == .journalLocked)
        #expect(await bench.refusal("piru_get_active_state", [:], token: token) == .journalLocked)
        bench.isStandIn = false
        bench.filesAreReadable = false
        #expect(await bench.refusal("piru_search_entries", [:], token: token) == .journalLocked)
    }

    // MARK: Decoy

    @Test
    func `While the decoy shows, a real grant is answered from the decoy and nothing of the real journal`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try seedMarkedSession(bench)
        let hidden = bench.dose("Ketamine", 50, route: .insufflation, hoursAgo: 2)
        bench.dose("Melatonin", 1, hoursAgo: 1, in: .decoy)
        try bench.save()
        let token = try bench.grant(Self.everyScope).token

        bench.lens = .decoy
        let text = try await everything(bench, token: token)
        #expect(text.contains("Melatonin"))
        for marker in Marker.notes + Marker.places + ["Ketamine", hidden.id.uuidString] {
            #expect(!text.contains(marker), "\(marker) of the real journal showed through the decoy")
        }
        let search = try await bench.answer("piru_search_entries", [:], token: token)
        #expect(search["entries"]?.items.count == 1)
        #expect(search[AgentTool.metaMember]?["profileLabel"]?.stringValue == "Decoy")

        // A write lands in the decoy, and the real journal is as it was.
        let writer = try bench.writingGrant(.direct).token
        let before = try bench.doseCount(in: .real)
        let logged = try await bench.answer("piru_log_dose", ["substance": .string("Caffeine"), "amount": .integer(100)], token: writer)
        #expect(logged["status"]?.stringValue == AgentWriteOutput.logged)
        #expect(try bench.doseCount(in: .real) == before)
        #expect(try bench.doseCount(in: .decoy) == 2)
    }

    @Test
    func `A grant made in the decoy is unknown while the real journal shows, and leaves nothing in its files`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 1)
        try bench.save()
        let real = try bench.grant([.history], name: "Real agent").token

        bench.lens = .decoy
        let decoy = try bench.grant([.history], name: "ZZDECOYAGENT", in: .decoy)
        #expect(await bench.refusal("piru_search_entries", [:], token: decoy.token) == nil)

        bench.lens = .real
        let unknown = await bench.call("piru_search_entries", [:], token: AgentToken.mint())
        let fromDecoy = await bench.call("piru_search_entries", [:], token: decoy.token)
        #expect(fromDecoy.error?.code == .unauthorized)
        // The refusal is the one any token that names no grant gets.
        #expect(fromDecoy.error == unknown.error)
        #expect(await bench.refusal("piru_search_entries", [:], token: real) == nil)

        // The real lens's files name no decoy: no grant, no log row, no folder.
        let folder = bench.folder(for: .real)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(!files.isEmpty)
        for file in files {
            let contents = try #require(String(bytes: Data(contentsOf: file), encoding: .utf8))
            #expect(!contents.contains("ZZDECOYAGENT"))
            #expect(!contents.contains(decoy.grant.id.uuidString))
            #expect(!contents.contains(bench.decoyID.uuidString))
            #expect(!contents.localizedCaseInsensitiveContains("decoy"))
        }
        let listed = try bench.stores(.real).grants.grants.map(\.name)
        #expect(listed == ["Real agent"])
    }
}
