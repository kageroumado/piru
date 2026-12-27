import Foundation
import Testing
@testable import Piru

/// Settings ▸ AI & Agents: the rules the grant form keeps, whose grants the
/// screen lists, and the token that is shown once.
@MainActor
@Suite("Agent settings")
struct AgentSettingsTests {
    private static let caffeine: [String: AgentJSON] = ["substance": .string("Caffeine"), "amount": .integer(100), "unit": .string("mg")]

    // MARK: The form's rules

    @Test
    func `Allowing restock turns inventory on, and says so`() {
        var form = AgentGrantForm.newAgent
        form.writeMode = .direct
        #expect(!form.reads(.inventory))

        form.setAllows(.restockInventory, true)
        #expect(form.allows(.restockInventory))
        #expect(form.reads(.inventory))
        #expect(form.inventoryFollowsRestock)
        #expect(form.draft.scopes.contains(.inventory))
        #expect(form.draft.writePolicy?.allowedTools.contains(.restockInventory) == true)
    }

    @Test
    func `Turning inventory off takes restock away`() {
        var form = AgentGrantForm.newAgent
        form.writeMode = .stageAndConfirm
        form.setAllows(.restockInventory, true)

        form.setReads(.inventory, false)
        #expect(!form.allows(.restockInventory))
        #expect(!form.inventoryFollowsRestock)
        #expect(form.draft.writePolicy?.allowedTools.contains(.restockInventory) == false)
    }

    @Test
    func `A grant that allows restock without inventory opens with restock off`() {
        let draft = AgentGrantDraft(
            name: "Old", scopes: [.reference], writeMode: .direct,
            writePolicy: AgentWritePolicy(allowedTools: [.logDose, .restockInventory]),
        )
        let form = AgentGrantForm(draft)
        #expect(!form.reads(.inventory))
        #expect(!form.allows(.restockInventory))
        #expect(form.allows(.logDose))
    }

    @Test
    func `No sequence of changes leaves restock allowed without inventory`() {
        let steps: [(inout AgentGrantForm) -> Void] = [
            { $0.setReads(.inventory, true) },
            { $0.setReads(.inventory, false) },
            { $0.setAllows(.restockInventory, true) },
            { $0.setAllows(.restockInventory, false) },
            { $0.writeMode = .disabled },
            { $0.writeMode = .direct },
            { $0.writeMode = .stageAndConfirm },
        ]
        for first in steps.indices {
            for second in steps.indices {
                for third in steps.indices {
                    var form = AgentGrantForm.newAgent
                    for step in [first, second, third] {
                        steps[step](&form)
                        let draft = form.draft
                        let restock = draft.writeMode != .disabled
                            && draft.writePolicy?.allowedTools.contains(.restockInventory) == true
                        #expect(!restock || draft.scopes.contains(.inventory), "steps \(first), \(second), \(third)")
                        #expect(!form.allows(.restockInventory) || form.reads(.inventory))
                    }
                }
            }
        }
    }

    @Test
    func `The daily quota and the backdate window stay inside their ranges`() {
        var form = AgentGrantForm.newAgent
        form.writeMode = .direct

        form.writesPerDay = 0
        #expect(form.writesPerDay == AgentWritePolicy.writesPerDayRange.lowerBound)
        form.writesPerDay = 10_000
        #expect(form.writesPerDay == AgentWritePolicy.writesPerDayRange.upperBound)
        form.writesPerDay = 25
        #expect(form.draft.writePolicy?.maxWritesPerDay == 25)

        form.backdateHours = -5
        #expect(form.backdateHours == AgentWritePolicy.backdateHoursRange.lowerBound)
        form.backdateHours = 100_000
        #expect(form.backdateHours == AgentWritePolicy.backdateHoursRange.upperBound)
        #expect(form.backdateChoices.contains(form.backdateHours))
    }

    @Test
    func `A grant that only reads saves no write policy, and keeps the choices for when writing comes back`() {
        var form = AgentGrantForm.newAgent
        form.writeMode = .direct
        form.writesPerDay = 7
        form.setAllows(.addSessionNote, true)

        form.writeMode = .disabled
        #expect(form.draft.writePolicy == nil)
        #expect(!form.allows(.addSessionNote))

        form.writeMode = .direct
        #expect(form.allows(.addSessionNote))
        #expect(form.draft.writePolicy?.maxWritesPerDay == 7)
    }

    @Test
    func `A new agent reads substance info and what is active, 30 days back, and writes nothing`() {
        let draft = AgentGrantForm.newAgent.draft
        #expect(draft.scopes == [.reference, .active])
        #expect(draft.maxLookbackDays == 30)
        #expect(draft.writeMode == .disabled)
        #expect(!AgentGrantForm.newAgent.canSave)
    }

    // MARK: Whose grants show

    @Test
    func `While the decoy shows, the screen lists the decoy's own grants, waiting changes and activity: none`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let staging = try bench.writingGrant(.stageAndConfirm)
        try bench.grant([.reference, .history], name: "Reader")
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: staging.token) == nil)

        let model = AgentSettingsModel(enforcer: bench.enforcer)
        model.refresh()
        #expect(model.grants.count == 2)
        #expect(model.pendingActions.count == 1)
        #expect(!model.activity.isEmpty)

        bench.lens = .decoy
        model.refresh()
        #expect(model.grants.isEmpty)
        #expect(model.pendingActions.isEmpty)
        #expect(model.activity.isEmpty)
        #expect(model.stores?.folder == bench.folder(for: .decoy))

        bench.lens = .real
        model.refresh()
        #expect(model.grants.map(\.name).sorted() == ["Reader", "Test agent"])
    }

    @Test
    func `A refused approval is kept for the screen until it is read`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let model = AgentSettingsModel(enforcer: bench.enforcer)
        model.refresh()

        await model.approve(UUID())
        #expect(model.refusal?.code == .notFound)
        #expect(model.showsRefusal)
        model.showsRefusal = false
        #expect(model.refusal == nil)
    }

    // MARK: The token, shown once

    @Test
    func `A new agent's token is shown once, matches the grant, and is kept nowhere`() throws {
        let bench = try AgentTestBench()
        let stores = try bench.stores()
        let editor = AgentGrantEditorModel(adding: stores, enforcer: bench.enforcer)
        #expect(editor.state == .adding)
        #expect(editor.revealedToken == nil)

        editor.create()
        #expect(editor.revealedToken == nil, "A nameless agent is not made")
        #expect(stores.grants.grants.isEmpty)

        editor.form.name = "  Claude Code  "
        editor.create()
        let token = try #require(editor.revealedToken)
        let grant = try #require(stores.grants.grants.first)
        #expect(stores.grants.grants.count == 1)
        #expect(editor.state == .editing(grant.id))
        #expect(grant.name == "Claude Code")
        #expect(stores.grants.grant(matching: AgentToken.hash(token))?.id == grant.id)
        #expect(grant.tokenPrefix == AgentToken.visiblePrefix(of: token))

        // Only the hash reaches the disk.
        let files = try FileManager.default.contentsOfDirectory(at: bench.folder(for: .real), includingPropertiesForKeys: nil)
        for file in files {
            let contents = try String(contentsOf: file, encoding: .utf8)
            #expect(!contents.contains(token))
            #expect(!contents.contains(String(token.dropFirst(AgentToken.scheme.count))))
        }

        // A second Add does nothing: the screen is the agent's edit screen now.
        editor.create()
        #expect(stores.grants.grants.count == 1)

        editor.acknowledgeToken()
        #expect(editor.revealedToken == nil)
    }

    @Test
    func `Replacing the token shows the new one once and stops the old one`() throws {
        let bench = try AgentTestBench()
        let stores = try bench.stores()
        let made = try bench.grant([.reference], name: "Agent")
        let editor = AgentGrantEditorModel(editing: made.grant, in: stores, enforcer: bench.enforcer)
        #expect(editor.revealedToken == nil)

        editor.replaceToken()
        let token = try #require(editor.revealedToken)
        #expect(token != made.token)
        #expect(stores.grants.grant(matching: AgentToken.hash(made.token)) == nil)
        #expect(stores.grants.grant(matching: AgentToken.hash(token))?.id == made.grant.id)

        editor.acknowledgeToken()
        #expect(editor.revealedToken == nil)
    }

    @Test
    func `An edit is saved as it is made, and Remove deletes the grant and what it had waiting`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let bench = try AgentTestBench()
        let stores = try bench.stores()
        let made = try bench.writingGrant(.stageAndConfirm)
        #expect(await bench.refusal("piru_log_dose", Self.caffeine, token: made.token) == nil)
        #expect(bench.enforcer.pendingActions.count == 1)

        let editor = AgentGrantEditorModel(editing: made.grant, in: stores, enforcer: bench.enforcer)
        editor.form.setReads(.notes, true)
        editor.form.writesPerDay = 3
        let saved = try #require(stores.grants.grants.first)
        #expect(saved.scopes.contains(.notes))
        #expect(saved.writePolicy?.maxWritesPerDay == 3)
        #expect(saved.tokenHash == made.grant.tokenHash)

        editor.remove()
        #expect(stores.grants.grants.isEmpty)
        #expect(bench.enforcer.pendingActions.isEmpty)
        #expect(editor.revealedToken == nil)
    }
}
