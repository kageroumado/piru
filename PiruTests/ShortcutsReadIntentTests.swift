import Foundation
import SwiftData
import Testing
@testable import Piru

/// The read actions and the Log Dose upgrade: what each makes of a tool's
/// result, how a refusal reaches the person, the brief's size, and that every
/// read goes through the agent pipeline as the Shortcuts caller.
@MainActor
@Suite("Shortcuts — read actions")
struct ShortcutsReadIntentTests {
    private static func setScopes(_ scopes: Set<AgentScope>, on bench: AgentTestBench) throws {
        var policy = try bench.stores().grants.shortcuts
        policy.scopes = scopes
        try bench.stores().grants.setShortcuts(policy)
    }

    private static func allAnswers(_ bench: AgentTestBench) async -> [String: ShortcutsAgent.Answer] {
        let enforcer = bench.enforcer
        return await [
            "active": GetActiveStateIntent.answer(format: .summary, enforcer: enforcer),
            "sessions": GetRecentSessionsIntent.answer(days: 7, substance: nil, includeNotes: false, format: .summary, enforcer: enforcer),
            "tolerance": GetToleranceIntent.answer(substance: nil, format: .summary, enforcer: enforcer),
            "interactions": CheckInteractionsIntent.answer(substance: "Caffeine", amount: 100, route: .oral, enforcer: enforcer),
            "lookup": LookupSubstanceIntent.answer(substance: "Caffeine", route: nil, enforcer: enforcer),
            "insights": GetInsightsSummaryIntent.answer(range: .sevenDays, enforcer: enforcer),
            "brief": GetAgentContextIntent.answer(preset: .last7Days, includeNotes: false, enforcer: enforcer),
        ]
    }

    // MARK: Answers

    @Test
    func `Active state comes back in each format, with a line naming what is active`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 1)
        try bench.save()

        let summary = await GetActiveStateIntent.answer(format: .summary, enforcer: bench.enforcer)
        let text = try #require(summary.value)
        #expect(text.contains("100 mg Caffeine (oral)"))
        #expect(text.hasSuffix(AgentMeta.disclaimer))
        #expect(summary.dialog.contains("Caffeine"))

        let markdown = try #require(await GetActiveStateIntent.answer(format: .markdown, enforcer: bench.enforcer).value)
        #expect(markdown.hasPrefix("# Piru: active now"))
        #expect(markdown.contains("## Doses"))

        let json = try #require(await GetActiveStateIntent.answer(format: .json, enforcer: bench.enforcer).value)
        let parsed = try #require(AgentJSON(text: json))
        #expect(parsed["isActive"]?.boolValue == true)
        #expect(parsed[AgentTool.metaMember] != nil)
    }

    @Test
    func `An empty journal is answered, not refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let answer = await GetActiveStateIntent.answer(format: .summary, enforcer: bench.enforcer)
        #expect(answer.value?.hasPrefix("Nothing logged is active.") == true)
        #expect(answer.dialog == String(localized: "Nothing logged is active right now."))
    }

    @Test
    func `Recent sessions leave out notes unless asked, and narrow to one substance`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 30, notes: "ZZSESSIONNOTE")
        bench.dose("Ketamine", 50, route: .insufflation, hoursAgo: 50)
        try bench.save()
        try Self.setScopes([.reference, .history, .notes], on: bench)

        let plain = try #require(await GetRecentSessionsIntent.answer(
            days: 7, substance: nil, includeNotes: false, format: .json, enforcer: bench.enforcer,
        ).value)
        #expect(!plain.contains("ZZSESSIONNOTE"))
        #expect(AgentJSON(text: plain)?["sessions"]?.items.count == 2)

        let withNotes = try #require(await GetRecentSessionsIntent.answer(
            days: 7, substance: nil, includeNotes: true, format: .json, enforcer: bench.enforcer,
        ).value)
        #expect(withNotes.contains("ZZSESSIONNOTE"))

        let ketamine = try #require(await GetRecentSessionsIntent.answer(
            days: 7, substance: "Ketamine", includeNotes: false, format: .summary, enforcer: bench.enforcer,
        ).value)
        #expect(ketamine.contains("Ketamine"))
        #expect(!ketamine.contains("Caffeine"))
    }

    @Test
    func `A lookup reads the catalog and says it is a reference`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let answer = await LookupSubstanceIntent.answer(substance: "Caffeine", route: .oral, enforcer: bench.enforcer)
        let text = try #require(answer.value)
        #expect(text.hasPrefix("# Caffeine"))
        #expect(text.contains("## oral"))
        #expect(text.hasSuffix("not a recommendation to take any amount."))
        #expect(answer.dialog.contains("Caffeine"))
    }

    @Test
    func `Insights and tolerance answer from the journal the policy reads`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        for day in 0 ..< 5 {
            bench.dose("Caffeine", 100, hoursAgo: Double(day) * 24 + 2)
        }
        try bench.save()

        let insights = await GetInsightsSummaryIntent.answer(range: .sevenDays, enforcer: bench.enforcer)
        #expect(insights.value?.contains("5 doses in") == true)
        #expect(insights.value?.contains("- Caffeine: 5 doses") == true)

        let tolerance = await GetToleranceIntent.answer(substance: "Caffeine", format: .markdown, enforcer: bench.enforcer)
        #expect(tolerance.value?.hasPrefix("# Piru: tolerance model") == true)
    }

    @Test
    func `A check against what is active names the rule it found, or says there is none`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let answer = await CheckInteractionsIntent.answer(substance: "Caffeine", amount: 100, route: .oral, enforcer: bench.enforcer)
        let text = try #require(answer.value)
        #expect(text.contains("## Interactions"))
        #expect(!answer.dialog.isEmpty)
    }

    @Test
    func `A pair check names the second substance, with or without what is active`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Oxycodone", 5, hoursAgo: 1)
        try bench.save()

        let pair = await CheckInteractionsIntent.answer(
            substance: "Alprazolam", secondSubstance: "Morphine", againstActiveSession: false, amount: nil, route: nil,
            enforcer: bench.enforcer,
        )
        let text = try #require(pair.value)
        #expect(text.hasPrefix("# Piru: Alprazolam with Morphine\n"))
        #expect(text.contains("Morphine"))
        #expect(!text.contains("Oxycodone"))
        #expect(pair.dialog.contains("with Morphine"))

        let both = await CheckInteractionsIntent.answer(
            substance: "Alprazolam", secondSubstance: "Morphine", amount: nil, route: nil, enforcer: bench.enforcer,
        )
        #expect(both.value?.hasPrefix("# Piru: Alprazolam with Morphine and what is active\n") == true)
        #expect(both.value?.contains("Oxycodone") == true)
    }

    @Test
    func `A pair check needs no active scope, and a check against nothing asks for something`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try Self.setScopes([.reference], on: bench)

        let pair = await CheckInteractionsIntent.answer(
            substance: "Alprazolam", secondSubstance: "Morphine", againstActiveSession: false, amount: nil, route: nil,
            enforcer: bench.enforcer,
        )
        #expect(pair.value != nil)
        let withActive = await CheckInteractionsIntent.answer(
            substance: "Alprazolam", secondSubstance: "Morphine", amount: nil, route: nil, enforcer: bench.enforcer,
        )
        #expect(withActive.value == nil)
        #expect(withActive.dialog == ShortcutsAgent.refusalDialog(for: .scopeDenied(.active)))

        let nothing = await CheckInteractionsIntent.answer(
            substance: "Alprazolam", againstActiveSession: false, amount: nil, route: nil, enforcer: bench.enforcer,
        )
        #expect(nothing.value == nil)
        #expect(nothing.dialog == "Choose a second substance, or turn on Include What Is Active.")
    }

    // MARK: Dialog lines

    @Test
    func `The spoken warning counts what is notable and names the strongest`() {
        func warning(_ severity: String, lowRelevance: Bool) -> AgentInteractionReport.Warning {
            AgentInteractionReport.Warning(
                severity: severity, substanceA: "A", substanceB: "B", description: "", basis: "class_rule", isLowRelevance: lowRelevance,
            )
        }
        func report(_ warnings: [AgentInteractionReport.Warning]) -> AgentInteractionReport {
            AgentInteractionReport(
                classWarnings: warnings, pkFindings: [], substancesWithoutInteractionClass: [],
                worstSeverity: warnings.first?.severity,
            )
        }
        #expect(ShortcutsAgent.warningSentence(.empty) == nil)
        #expect(ShortcutsAgent.warningSentence(report([warning("caution", lowRelevance: true)])) == nil)
        let caution = ShortcutsAgent.warningSentence(report([warning("caution", lowRelevance: false)]))
        #expect(caution?.contains(String(localized: InteractionSeverity.caution.label)) == true)
        // A dangerous pair is said aloud whatever its relevance.
        let dangerous = ShortcutsAgent.warningSentence(report([
            warning("caution", lowRelevance: false), warning("dangerous", lowRelevance: true),
        ]))
        #expect(dangerous?.contains(String(localized: InteractionSeverity.dangerous.label)) == true)
    }

    @Test
    func `Active state's summary text reports phase and interactions from the tool's result`() {
        let dose = AgentDoseRow(
            id: UUID(), substance: "Caffeine", productName: nil, saltForm: nil, amount: 100, unit: "mg", isApproximate: false,
            route: "oral", time: .now, endTime: nil, doseTier: nil, sessionId: nil, note: nil, tags: nil, place: nil,
        )
        let output = AgentActiveState.Output(
            isActive: true, sessionStart: .now,
            doses: [AgentActiveState.ActiveDose(dose: dose, phase: "peak", intensity: 0.9, nextPhase: "offset", nextPhaseAt: nil, baselineAt: nil)],
            elimination: [],
            interactions: AgentInteractionReport(
                classWarnings: [AgentInteractionReport.Warning(
                    severity: "caution", substanceA: "Caffeine", substanceB: "Nicotine", description: "Both stimulate.",
                    basis: "class_rule", isLowRelevance: false,
                )],
                pkFindings: [], substancesWithoutInteractionClass: [], worstSeverity: "caution",
            ),
            notes: nil,
        )
        let summary = ShortcutsAgentText.activeSummary(output)
        #expect(summary.contains("100 mg Caffeine (oral)"))
        #expect(summary.contains(", peak"))
        #expect(summary.contains("caution for Caffeine + Nicotine"))
        let lines = ShortcutsAgentText.activeLines(output, notes: false)
        #expect(lines.contains { $0.contains("modeled at 90% of its peak") })
        #expect(lines.contains("## Interactions"))
    }

    // MARK: Refusals

    @Test
    func `Every read action is refused with one plain line while Piru is locked`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try await bench.lockPiru()
        for (name, answer) in await Self.allAnswers(bench) {
            #expect(answer.value == nil, "\(name) answered while locked")
            #expect(answer.dialog == ShortcutsAgent.refusalDialog(for: .journalLocked), "\(name)")
        }
    }

    @Test
    func `Every read action is refused while Shortcuts may not read the journal`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        var policy = try bench.stores().grants.shortcuts
        policy.isEnabled = false
        try bench.stores().grants.setShortcuts(policy)
        for (name, answer) in await Self.allAnswers(bench) {
            #expect(answer.value == nil, "\(name) answered with Shortcuts off")
            #expect(answer.dialog == ShortcutsAgent.refusalDialog(for: .shortcutsOff), "\(name)")
        }
    }

    @Test
    func `A scope the policy withholds is named in the refusal`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try Self.setScopes([.reference], on: bench)

        let sessions = await GetRecentSessionsIntent.answer(days: 7, substance: nil, includeNotes: false, format: .summary, enforcer: bench.enforcer)
        #expect(sessions.value == nil)
        #expect(sessions.dialog == ShortcutsAgent.refusalDialog(for: .scopeDenied(.history)))

        // Asked for by name, so the check is refused rather than answered empty.
        let check = await CheckInteractionsIntent.answer(substance: "Caffeine", amount: nil, route: nil, enforcer: bench.enforcer)
        #expect(check.value == nil)
        #expect(check.dialog == ShortcutsAgent.refusalDialog(for: .scopeDenied(.active)))

        let lookup = await LookupSubstanceIntent.answer(substance: "Caffeine", route: nil, enforcer: bench.enforcer)
        #expect(lookup.value != nil)
    }

    @Test
    func `Each scope has its own refusal line`() {
        let lines = AgentScope.allCases.map { ShortcutsAgent.refusalDialog(for: .scopeDenied($0)) }
        #expect(Set(lines).count == AgentScope.allCases.count)
        for scope in AgentScope.allCases {
            #expect(ShortcutsAgent.deniedScope(in: .scopeDenied(scope)) == scope)
        }
        #expect(ShortcutsAgent.deniedScope(in: .writeDenied(.logDose)) == nil)
        #expect(ShortcutsAgent.deniedScope(in: .journalLocked) == nil)
    }

    // MARK: Brief

    @Test
    func `The brief covers each section the policy shares and names those it withholds`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.dose("Caffeine", 100, hoursAgo: 1)
        bench.dose("Caffeine", 100, hoursAgo: 30)
        try bench.save()

        let full = await GetAgentContextIntent.answer(preset: .last7Days, includeNotes: false, enforcer: bench.enforcer)
        let page = try #require(full.value)
        #expect(page.hasPrefix("# Piru brief: the last 7 days"))
        for heading in ["## Active now", "## The last 7 days", "## Tolerance (model estimate)", "## Sessions"] {
            #expect(page.contains(heading), "missing \(heading)")
        }
        #expect(page.hasSuffix(AgentMeta.disclaimer))
        #expect(!page.contains("Not shared with Shortcuts"))

        try Self.setScopes([.reference, .active], on: bench)
        let partial = try #require(await GetAgentContextIntent.answer(preset: .last7Days, includeNotes: false, enforcer: bench.enforcer).value)
        #expect(partial.contains("Not shared with Shortcuts: history, insights, tolerance."))

        try Self.setScopes([.reference], on: bench)
        let refused = await GetAgentContextIntent.answer(preset: .activeOnly, includeNotes: false, enforcer: bench.enforcer)
        #expect(refused.value == nil)
        #expect(refused.dialog == ShortcutsAgent.refusalDialog(for: .scopeDenied(.active)))
    }

    @Test
    func `The brief stays within its size bound for a crowded journal`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let names = [
            "Caffeine", "Nicotine", "Ketamine", "Sertraline", "Methylphenidate", "Alprazolam", "Diazepam", "Ibuprofen",
            "Paracetamol", "Melatonin", "Modafinil", "Gabapentin",
        ]
        let longNote = String(repeating: "a long note about how the evening went ", count: 12)
        // Twenty-four doses inside their window, and a month of history behind them.
        for (index, name) in (names + names).enumerated() {
            bench.dose(name, 10, hoursAgo: Double(index) * 0.1, notes: longNote)
        }
        for day in 1 ..< 30 {
            for (index, name) in names.enumerated() where (day + index).isMultiple(of: 3) {
                bench.dose(name, 10, hoursAgo: Double(day) * 24 + Double(index), notes: longNote)
            }
        }
        try bench.save()
        try Self.setScopes(Set(AgentScope.allCases), on: bench)

        for preset in [BriefPreset.activeOnly, .last7Days, .last30Days] {
            let page = try #require(await GetAgentContextIntent.answer(preset: preset, includeNotes: true, enforcer: bench.enforcer).value)
            #expect(page.utf8.count <= ShortcutsBrief.Limits.maxBytes, "\(preset) is \(page.utf8.count) bytes")
            #expect(page.hasSuffix(AgentMeta.disclaimer))
        }
    }

    @Test
    func `Fitting a page keeps whole lines and the disclaimer`() {
        let body = (0 ..< 200).map { "- line \($0) " + String(repeating: "x", count: 40) }
        let page = ShortcutsBrief.fit(body)
        #expect(page.utf8.count <= ShortcutsBrief.Limits.maxBytes)
        #expect(page.hasSuffix(AgentMeta.disclaimer))
        #expect(page.hasPrefix("- line 0 "))
        let short = ShortcutsBrief.fit(["# Title", "one line"])
        #expect(short == (["# Title", "one line"] + ShortcutsAgentText.footer()).joined(separator: "\n"))
    }

    // MARK: Log Dose

    @Test
    func `A dry run saves nothing and returns what the models say`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let request = DoseIntentLogger.Request(name: "Caffeine", amount: 100, unit: "mg", route: .oral)
        let answer = await LogDoseIntent.dryRun(request, enforcer: bench.enforcer)
        let json = try #require(answer.value.flatMap(AgentJSON.init(text:)))
        #expect(json["doses"]?.items.first?["substance"]?.stringValue == "Caffeine")
        #expect(answer.dialog.hasPrefix("Nothing was saved."))
        #expect(answer.dialog.contains("Caffeine"))
        #expect(try bench.doseCount() == 0)
    }

    @Test
    func `The dry run's arguments carry only what the request names`() {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let full = LogDoseIntent.simulation(of: DoseIntentLogger.Request(name: "Caffeine", amount: 100, unit: " mg ", route: .oral, time: time))
        #expect(full["substance"] == .string("Caffeine"))
        #expect(full["amount"]?.doubleValue == 100)
        #expect(full["unit"] == .string("mg"))
        #expect(full["route"] == .string("oral"))
        #expect(full["atTime"]?.stringValue.flatMap(AgentJSON.date(fromISO8601:)) == time)
        let bare = LogDoseIntent.simulation(of: DoseIntentLogger.Request(name: "Caffeine"))
        #expect(bare.keys.sorted() == ["substance"])
    }

    // MARK: Shape

    @Test
    func `The App Shortcuts fit the system's ten`() {
        #expect(PiruShortcuts.appShortcuts.count == 10)
    }

    private static func intentSources(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Piru/Intents")
    }

    @Test
    func `Every read action goes through the agent pipeline and reads nothing itself`() throws {
        let root = Self.intentSources()
        let reads = [
            "GetActiveStateIntent", "GetRecentSessionsIntent", "GetToleranceIntent", "CheckInteractionsIntent",
            "LookupSubstanceIntent", "GetInsightsSummaryIntent", "GetAgentContextIntent",
        ]
        // What a file that reads the journal or runs an engine itself would contain.
        let forbidden = [
            "FetchDescriptor", "mainContext", "ModelContext", "ModelContainer", "readableJournal", "ownJournal", ".run(",
            "InteractionChecker", "ToleranceStore", "SessionStateExport", "UsageAnalytics", "resolveFull", "caller: .token",
        ]
        for name in reads {
            let source = try String(contentsOf: root.appendingPathComponent("\(name).swift"), encoding: .utf8)
            #expect(source.contains("ShortcutsAgent.read(") || source.contains("ShortcutsBrief.build("), "\(name) bypasses the pipeline")
            #expect(source.contains("authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication"), "\(name)")
            #expect(!source.contains("openAppWhenRun"), "\(name) opens Piru")
            for token in forbidden {
                #expect(!source.contains(token), "\(name) contains \(token)")
            }
        }
        for helper in ["ShortcutsBrief", "ShortcutsAgentText"] {
            let source = try String(contentsOf: root.appendingPathComponent("\(helper).swift"), encoding: .utf8)
            for token in forbidden {
                #expect(!source.contains(token), "\(helper) contains \(token)")
            }
        }
        let bridge = try String(contentsOf: root.appendingPathComponent("ShortcutsAgent.swift"), encoding: .utf8)
        #expect(bridge.contains("enforcer.call(tool, arguments: .object(arguments), caller: .shortcuts)"))
        #expect(!bridge.contains("caller: .token"))
    }
}
