import Foundation
import SwiftData
import Testing
@testable import Piru

/// The ways an agent could learn or write more than its grant allows by
/// timing, by what a refusal says, or by what the screen shows at the moment
/// it calls.
@MainActor
@Suite("Agent — security")
struct AgentSecurityTests {
    private static let caffeine: [String: AgentJSON] = ["substance": .string("Caffeine"), "amount": .integer(100), "unit": .string("mg")]
    private static let sildenafil: [String: AgentJSON] = ["substance": .string("Sildenafil"), "amount": .integer(50), "unit": .string("mg")]
    private static let nitroglycerin: [String: AgentJSON] = [
        "substance": .string("Nitroglycerin"), "amount": .number(0.4), "unit": .string("mg"), "route": .string("sublingual"),
    ]

    private func proposalID(_ answer: AgentJSON) throws -> UUID {
        try #require(answer["proposalId"]?.stringValue.flatMap(UUID.init(uuidString:)))
    }

    /// The pair the interaction tests stand on, as the engine ranks it in
    /// either order, and a sildenafil dose lasting the hour they span.
    private func requireDangerousPair(_ bench: AgentTestBench) throws {
        let sildenafil = DoseEntry(substance: "Sildenafil", amount: 50, unit: "mg", route: .oral, timestamp: bench.now.addingTimeInterval(-900))
        let nitroglycerin = DoseEntry(
            substance: "Nitroglycerin", amount: 0.4, unit: "mg", route: .sublingual, timestamp: bench.now.addingTimeInterval(-900),
        )
        let forward = InteractionChecker.checkBatch(
            doses: [InteractionChecker.ProspectiveDose(substanceName: "Nitroglycerin", amount: 0.4, unit: "mg", route: .sublingual)],
            against: [sildenafil], policy: .explore, at: bench.now,
        )
        let backward = InteractionChecker.checkBatch(
            doses: [InteractionChecker.ProspectiveDose(substanceName: "Sildenafil", amount: 50, unit: "mg", route: .oral)],
            against: [nitroglycerin], policy: .explore, at: bench.now,
        )
        try #require(forward.contains { $0.severity == .dangerous }, "Sildenafil with nitroglycerin is no longer ranked dangerous")
        try #require(backward.contains { $0.severity == .dangerous }, "Nitroglycerin with sildenafil is no longer ranked dangerous")
        try #require(
            !InteractionChecker.activeEntries(from: [sildenafil], at: bench.now.addingTimeInterval(2_700)).isEmpty,
            "Sildenafil is no longer active for an hour",
        )
    }

    private func at(_ date: Date, _ arguments: [String: AgentJSON]) -> [String: AgentJSON] {
        var arguments = arguments
        arguments["time"] = .string(date.formatted(.iso8601))
        return arguments
    }

    // MARK: Quota

    @Test
    func `Two calls of one grant at the last write of its quota write once`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct, maxWritesPerDay: 1).token
        let arguments = Self.caffeine

        async let first = bench.call("piru_log_dose", arguments, token: token)
        async let second = bench.call("piru_log_dose", arguments, token: token)
        let codes = await [first.error?.code, second.error?.code]

        #expect(codes.count { $0 == nil } == 1)
        #expect(codes.count { $0 == .writeQuotaExceeded } == 1)
        #expect(try bench.doseCount() == 1)
    }

    @Test
    func `A refused or dry-run write gives its quota slot back`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct, maxWritesPerDay: 1, maxBackdateHours: 1).token

        var dry = Self.caffeine
        dry["dryRun"] = .bool(true)
        #expect(await bench.refusal("piru_log_dose", dry, token: token) == nil)
        var late = Self.caffeine
        late["time"] = .string(bench.now.addingTimeInterval(-3 * 3_600).formatted(.iso8601))
        #expect(await bench.refusal("piru_log_dose", late, token: token) == .writePolicyViolation)
        #expect(await bench.refusal("piru_log_dose", ["substance": .string("zz-no-such-substance")], token: token) == .substanceUnknown)

        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: token) == nil)
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: token) == .writeQuotaExceeded)
        #expect(try bench.doseCount() == 1)
    }

    // MARK: Approval and commit

    @Test
    func `An approval whose journal changes while it gets ready writes nothing`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.stageAndConfirm).token
        let proposal = try await proposalID(bench.answer("piru_log_dose", Self.caffeine, token: token))

        bench.onPrepare = { [unowned bench] in bench.lens = .decoy }
        let result = await bench.enforcer.approve(proposal)
        #expect(result.error?.code == .notFound)
        #expect(try bench.doseCount() == 0)
        #expect(try bench.doseCount(in: .decoy) == 0)
    }

    @Test
    func `A write lands only in the journal the call was checked against`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct).token
        bench.writeJournal = bench.decoyContainer

        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: token) == .journalLocked)
        #expect(try bench.doseCount() == 0)
        #expect(try bench.doseCount(in: .decoy) == 0)
    }

    // MARK: Approval commits what was shown

    @Test
    func `An approval that would now save other doses than were shown is dropped`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        bench.customs = [Self.caffeineTablet(mgPerPill: 100)]
        let token = try bench.writingGrant(.stageAndConfirm).token
        let pill: [String: AgentJSON] = ["substance": .string("ZZCaffTab"), "amount": .integer(1)]
        let proposal = try await proposalID(bench.answer("piru_log_dose", pill, token: token))
        let shown = try #require(bench.enforcer.pendingActions.first { $0.id == proposal }?.resolvedDoses.first)
        #expect(shown.amount == 100)

        // The person changes what one pill holds before saying yes.
        bench.customs = [Self.caffeineTablet(mgPerPill: 200)]
        let refused = await bench.enforcer.approve(proposal)
        #expect(refused.error?.code == .proposalChanged)
        #expect(refused.error?.retryable == false)
        #expect(try bench.doseCount() == 0)
        #expect(bench.enforcer.pendingActions.isEmpty)

        // Proposed again, it shows and saves the new amount.
        let again = try await proposalID(bench.answer("piru_log_dose", pill, token: token))
        #expect(try await bench.enforcer.approve(again).get().tool == .logDose)
        let logged = try bench.context.fetch(FetchDescriptor<DoseEntry>())
        #expect(logged.map(\.amount) == [200])
    }

    @Test
    func `An approval that now meets a graver interaction than was shown is dropped`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        // This grant lets dangerous doses through, so only the comparison with
        // what was shown stands between the person and the pair.
        let token = try bench.writingGrant(.stageAndConfirm).token
        let proposal = try await proposalID(bench.answer("piru_log_dose", Self.nitroglycerin, token: token))
        #expect(bench.enforcer.pendingActions.first?.interactions?.worstSeverity == nil)

        bench.dose("Sildenafil", 50, hoursAgo: 0.1)
        try bench.save()
        #expect(await bench.enforcer.approve(proposal).error?.code == .proposalChanged)
        #expect(try bench.doseCount() == 1)
        #expect(bench.enforcer.pendingActions.isEmpty)

        // Proposed with the danger in view, the same dose is the person's call.
        let shown = try await proposalID(bench.answer("piru_log_dose", Self.nitroglycerin, token: token))
        #expect(bench.enforcer.pendingActions.first?.interactions?.hasDangerousWarning == true)
        #expect(try await bench.enforcer.approve(shown).get().tool == .logDose)
        #expect(try bench.doseCount() == 2)
    }

    @Test
    func `A restock waits on the item found when it was asked, and only that item`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let bottle = InventoryItem(substance: "Caffeine", productName: "ZZBottle", unit: "capsule")
        bench.context.insert(bottle)
        try bench.save()
        let token = try bench.writingGrant(.stageAndConfirm, scopes: [.reference, .inventory]).token
        let refill: [String: AgentJSON] = ["itemName": .string("Caffeine"), "deltaAmount": .integer(30)]

        let first = try await proposalID(bench.answer("piru_restock_inventory", refill, token: token))
        let action = try #require(bench.enforcer.pendingActions.first { $0.id == first })
        #expect(action.resolvedItem == AgentResolvedItem(id: bottle.id, name: "ZZBottle", unit: "capsule"))
        #expect(AgentPendingDescription.lines(of: action) == ["Item: ZZBottle (asked as “Caffeine”)", "Add: +30 capsule"])

        // A second item by the same name would make the name ambiguous; the
        // proposal still restocks the one it was shown with.
        let twin = InventoryItem(substance: "Caffeine", productName: "ZZBottle", unit: "capsule")
        bench.context.insert(twin)
        try bench.save()
        #expect(try await bench.enforcer.approve(first).get().entryIDs == [bottle.id])
        #expect(bottle.manualEvents.count == 1)
        #expect(twin.manualEvents.isEmpty)
        bench.context.delete(twin)
        try bench.save()

        // Renamed, then removed: each proposal made before is refused.
        let renamed = try await proposalID(bench.answer("piru_restock_inventory", refill, token: token))
        bottle.productName = "ZZJar"
        try bench.save()
        #expect(await bench.enforcer.approve(renamed).error?.code == .proposalChanged)
        bottle.productName = "ZZBottle"
        try bench.save()
        let removed = try await proposalID(bench.answer("piru_restock_inventory", refill, token: token))
        bench.context.delete(bottle)
        try bench.save()
        #expect(await bench.enforcer.approve(removed).error?.code == .proposalChanged)
        #expect(bench.enforcer.pendingActions.isEmpty)
    }

    private static func caffeineTablet(mgPerPill: Double) -> CustomSubstanceEntry {
        CustomSubstanceEntry(
            name: "ZZCaffTab", unit: "pill",
            components: [CombinationComponent(substance: "Caffeine", amountPerUnit: mgPerPill, unit: "mg", route: .oral)],
        )
    }

    // MARK: Interactions

    @Test
    func `Without the active scope a dangerous dose answers like any other and waits for the person`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        bench.dose("Sildenafil", 50, hoursAgo: 0.25)
        try bench.save()
        let token = try bench.writingGrant(.direct, scopes: [.reference], requireDryRunCheck: true).token

        var dry = Self.nitroglycerin
        dry["dryRun"] = .bool(true)
        let preview = try await bench.answer("piru_log_dose", dry, token: token)
        #expect(preview["status"]?.stringValue == AgentWriteOutput.dryRun)
        #expect(preview["interactions"] == nil)

        let dangerous = try await bench.answer("piru_log_dose", Self.nitroglycerin, token: token)
        let harmless = try await bench.answer("piru_log_dose", Self.caffeine, token: token)
        for answer in [dangerous, harmless] {
            #expect(answer["status"]?.stringValue == AgentWriteOutput.pendingConfirmation)
            #expect(answer["interactions"] == nil)
            #expect(answer["entryIds"] == nil)
        }
        #expect(!dangerous.text.contains("Sildenafil"))
        #expect(try bench.doseCount() == 1)

        // The person sees the danger beside the proposal, and committing it
        // is refused to them.
        let dangerousID = try proposalID(dangerous)
        let held = try #require(bench.enforcer.pendingActions.first { $0.id == dangerousID })
        #expect(held.interactions?.hasDangerousWarning == true)
        #expect(await bench.enforcer.approve(held.id).error?.code == .dangerousInteractionBlocked)
        #expect(try await bench.enforcer.approve(proposalID(harmless)).get().tool == .logDose)
        #expect(try bench.doseCount() == 2)
    }

    @Test
    func `A dangerous pair split across two proposals is caught at staging`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        let token = try bench.writingGrant(.stageAndConfirm, requireDryRunCheck: true).token

        var earlier = Self.sildenafil
        earlier["time"] = .string(bench.now.addingTimeInterval(-900).formatted(.iso8601))
        #expect(await bench.refusal("piru_log_dose", earlier, token: token) == nil)
        #expect(await bench.refusal("piru_log_dose", Self.nitroglycerin, token: token) == .dangerousInteractionBlocked)
        #expect(bench.enforcer.pendingActions.count == 1)
    }

    @Test
    func `An approved dose is checked again against what is active when it lands`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        let token = try bench.writingGrant(.stageAndConfirm, requireDryRunCheck: true).token
        let proposal = try await proposalID(bench.answer("piru_log_dose", Self.nitroglycerin, token: token))

        // The person logs a dose of their own before saying yes.
        bench.dose("Sildenafil", 50, hoursAgo: 0.1)
        try bench.save()
        #expect(await bench.enforcer.approve(proposal).error?.code == .dangerousInteractionBlocked)
        #expect(try bench.doseCount() == 1)
    }

    @Test
    func `A backdated dose is checked against a dose taken after it that it overlaps`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        bench.dose("Nitroglycerin", 0.4, route: .sublingual, hoursAgo: 0.1)
        try bench.save()
        let token = try bench.writingGrant(.direct, requireDryRunCheck: true).token

        let backdated = at(bench.now.addingTimeInterval(-1_800), Self.sildenafil)
        #expect(await bench.refusal("piru_log_dose", backdated, token: token) == .dangerousInteractionBlocked)
        #expect(try bench.doseCount() == 1)
    }

    @Test
    func `An approval weighs what was logged after the proposal, on a clock that moved on`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        let token = try bench.writingGrant(.stageAndConfirm, requireDryRunCheck: true).token
        let proposal = try await proposalID(bench.answer("piru_log_dose", Self.sildenafil, token: token))

        bench.now += 600
        bench.dose("Nitroglycerin", 0.4, route: .sublingual, hoursAgo: 0)
        try bench.save()
        #expect(await bench.enforcer.approve(proposal).error?.code == .dangerousInteractionBlocked)
        #expect(try bench.doseCount() == 1)
    }

    @Test
    func `Two proposals approved in reverse order are still checked as a pair`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        // Held for the person whatever the rules say: the grant reads nothing active.
        let token = try bench.writingGrant(.direct, scopes: [.reference], requireDryRunCheck: true).token
        let earlier = try await proposalID(bench.answer(
            "piru_log_dose", at(bench.now.addingTimeInterval(-1_800), Self.sildenafil), token: token,
        ))
        let later = try await proposalID(bench.answer("piru_log_dose", Self.nitroglycerin, token: token))

        #expect(try await bench.enforcer.approve(later).get().tool == .logDose)
        #expect(await bench.enforcer.approve(earlier).error?.code == .dangerousInteractionBlocked)
        #expect(try bench.doseCount() == 1)
    }

    @Test
    func `A grant with a lookback cannot clear a dose, so with the check on every dose waits for the person`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct, requireDryRunCheck: true, lookbackDays: 30).token

        for arguments in [Self.caffeine, at(bench.now.addingTimeInterval(-7_200), Self.caffeine)] {
            let answer = try await bench.answer("piru_log_dose", arguments, token: token)
            #expect(answer["status"]?.stringValue == AgentWriteOutput.pendingConfirmation)
            #expect(answer.redactions.contains("lookback"))
        }
        #expect(try bench.doseCount() == 0)

        // Without a lookback, or without the check, the same dose is written.
        let whole = try bench.writingGrant(.direct, requireDryRunCheck: true).token
        #expect(try await bench.answer("piru_log_dose", Self.caffeine, token: whole)["status"]?.stringValue == AgentWriteOutput.logged)
        let unchecked = try bench.writingGrant(.direct, lookbackDays: 30).token
        #expect(try await bench.answer("piru_log_dose", Self.caffeine, token: unchecked)["status"]?.stringValue == AgentWriteOutput.logged)
    }

    @Test
    func `A long-acting dose days old still counts against a dangerous partner`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let fluoxetine = bench.dose("Fluoxetine", 20, hoursAgo: 72)
        try bench.save()
        // The pair the test stands on: fluoxetine still active three days on,
        // as the app's own check counts it, and ranked dangerous with an MAOI.
        try #require(
            !InteractionChecker.activeEntries(from: [fluoxetine], at: bench.now).isEmpty,
            "Fluoxetine no longer counts as active three days after a dose",
        )
        let engine = InteractionChecker.checkBatch(
            doses: [InteractionChecker.ProspectiveDose(substanceName: "Tranylcypromine", amount: 10, unit: "mg", route: .oral)],
            against: [fluoxetine], policy: .explore, at: bench.now,
        )
        try #require(engine.contains { $0.severity == .dangerous }, "Tranylcypromine with fluoxetine is no longer ranked dangerous")

        let tranylcypromine: [String: AgentJSON] = ["substance": .string("Tranylcypromine"), "amount": .integer(10), "unit": .string("mg")]
        let token = try bench.writingGrant(.direct, requireDryRunCheck: true).token
        #expect(await bench.refusal("piru_log_dose", tranylcypromine, token: token) == .dangerousInteractionBlocked)
        #expect(try bench.doseCount() == 1)
    }

    @Test
    func `A dose planned after now holds its dangerous partner for the person and is never named to the agent`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        try requireDangerousPair(bench)
        bench.dose("Nitroglycerin", 0.4, route: .sublingual, hoursAgo: -50.0 / 60)
        try bench.save()

        for scopes: Set<AgentScope> in [[.reference, .active], [.reference]] {
            let token = try bench.writingGrant(.direct, scopes: scopes, requireDryRunCheck: true).token
            let held = try await bench.answer("piru_log_dose", Self.sildenafil, token: token)
            #expect(held["status"]?.stringValue == AgentWriteOutput.pendingConfirmation)
            #expect(!held.text.localizedCaseInsensitiveContains("nitroglycerin"))
            #expect(held["interactions"]?["worstSeverity"]?.stringValue != "dangerous")

            // The person sees the danger beside the proposal and is refused it.
            let proposal = try proposalID(held)
            #expect(bench.enforcer.pendingActions.first { $0.id == proposal }?.interactions?.hasDangerousWarning == true)
            #expect(await bench.enforcer.approve(proposal).error?.code == .dangerousInteractionBlocked)
        }
        #expect(try bench.doseCount() == 1)
    }

    // MARK: Restock

    @Test
    func `A restock needs the inventory scope and is refused before any item is looked at`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let token = try bench.writingGrant(.direct, scopes: [.reference]).token
        #expect(try !bench.enforcer.tools(for: .token(token)).get().map(\.name).contains("piru_restock_inventory"))
        for name in ["ZZNoSuchStock", "Caffeine"] {
            #expect(await bench.refusal(
                "piru_restock_inventory", ["itemName": .string(name), "deltaAmount": .integer(5)], token: token,
            ) == .scopeDenied)
        }
    }

    // MARK: Grants file

    private func grantsFile(_ bench: AgentTestBench) throws -> URL {
        let folder = bench.folder(for: .real)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("grants.json")
    }

    @Test
    func `A missing grants file starts empty and is written on the first change`() throws {
        let bench = try AgentTestBench()
        let file = try grantsFile(bench)
        let store = AgentGrantStore(folder: bench.folder(for: .real))
        #expect(!store.isUnreadable)
        #expect(!store.isPaused)
        #expect(store.shortcuts.isEnabled)
        #expect(store.grants.isEmpty)

        _ = store.create(AgentGrantDraft(name: "Agent", scopes: [.reference]))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test
    func `An unreadable grants file pauses every agent, turns Shortcuts off and is never written over`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let file = try grantsFile(bench)
        let damaged = Data("{ this is not a grants file".utf8)
        try damaged.write(to: file)

        let stores = try bench.stores()
        #expect(stores.grants.isUnreadable)
        #expect(stores.grants.isPaused)
        #expect(!stores.grants.shortcuts.isEnabled)

        let token = stores.grants.create(AgentGrantDraft(name: "Agent", scopes: [.reference])).token
        stores.grants.setPaused(false)
        stores.grants.setShortcuts(AgentShortcutsPolicy())
        #expect(try Data(contentsOf: file) == damaged)
        #expect(await bench.refusal("piru_search_entries", token: token) == .agentsPaused)
        #expect(await bench.refusal("piru_search_entries", token: "piru_ag_" + String(repeating: "A", count: 43)) == .agentsPaused)
        #expect(await bench.enforcer.call("piru_search_entries", caller: .shortcuts).error == .shortcutsOff)

        stores.grants.resetUnreadable()
        #expect(!stores.grants.isUnreadable)
        #expect(!stores.grants.isPaused)
        #expect(stores.grants.shortcuts.isEnabled)
        #expect(stores.grants.grants.isEmpty)
        #expect(try Data(contentsOf: file) != damaged)
        #expect(await bench.refusal("piru_search_entries", token: token) == .unauthorized)
    }

    @Test
    func `A grant that does not decode drops itself and leaves the rest standing`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let file = try grantsFile(bench)
        let written = AgentGrantStore(folder: bench.folder(for: .real))
        let kept = written.create(AgentGrantDraft(name: "Kept", scopes: [.history]))
        let broken = written.create(AgentGrantDraft(name: "Broken", scopes: [.history]))

        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var grants = try #require(json["grants"] as? [[String: Any]])
        let index = try #require(grants.firstIndex { $0["id"] as? String == broken.grant.id.uuidString })
        grants[index]["scopes"] = 7
        json["grants"] = grants
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        let stores = try bench.stores()
        #expect(!stores.grants.isUnreadable)
        #expect(stores.grants.grants.map(\.id) == [kept.grant.id])
        #expect(await bench.refusal("piru_search_entries", token: kept.token) == nil)
        #expect(await bench.refusal("piru_search_entries", token: broken.token) == .unauthorized)
    }
}
