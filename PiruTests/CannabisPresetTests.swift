import Foundation
import SwiftData
import Testing
@testable import Piru

/// Quick Log's Cannabis presets: the built-in amounts, the person's own as
/// custom units of Cannabis, and what picking one does to a staged dose.
@Suite("Cannabis presets")
@MainActor
struct CannabisPresetTests {
    private func makeStore() throws -> (CustomUnitStore, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return (CustomUnitStore.forTesting(context: container.mainContext), container)
    }

    private var standardJoint: CannabisPreset {
        CannabisPreset.builtIns[0]
    }

    @Test
    func `The built-ins are the sourced figures, in milligrams of THC`() {
        let amounts = CannabisPreset.builtIns.map { "\($0.amount.doseFormatted) \($0.unit)" }
        #expect(amounts == ["7 mg", "5 mg"])
        #expect(standardJoint.route == .inhalation)
        #expect(CannabisPreset.builtIns[1].route == nil)
    }

    @Test
    func `Only Cannabis offers presets`() {
        #expect(CannabisPreset.applies(to: "Cannabis"))
        #expect(CannabisPreset.applies(to: "cannabis"))
        #expect(!CannabisPreset.applies(to: "Nicotine"))
    }

    @Test
    func `A saved custom unit of Cannabis follows the built-ins`() throws {
        let (store, _) = try makeStore()
        store.add(substanceName: "Cannabis", label: "cart session", amountPerUnit: 12, unit: "mg")
        store.add(substanceName: "Nicotine", label: "pouch", amountPerUnit: 6, unit: "mg")

        let presets = CannabisPreset.all(store: store)

        #expect(presets.last?.name == "cart session")
        #expect(presets.count == CannabisPreset.builtIns.count + 1)
        #expect(presets.last?.isBuiltIn == false)
    }

    @Test
    func `A dose matches a preset by its milligrams, and never while it has no number`() {
        let presets = CannabisPreset.builtIns
        #expect(CannabisPreset.matching(amount: 7, unit: "mg", isMeasured: true, in: presets)?.id == standardJoint.id)
        #expect(CannabisPreset.matching(amount: 7, unit: "mg THC", isMeasured: true, in: presets)?.id == standardJoint.id)
        #expect(CannabisPreset.matching(amount: 7000, unit: "µg", isMeasured: true, in: presets)?.id == standardJoint.id)
        #expect(CannabisPreset.matching(amount: 7, unit: "mg", isMeasured: false, in: presets) == nil)
        #expect(CannabisPreset.matching(amount: 8, unit: "mg", isMeasured: true, in: presets) == nil)
    }

    @Test
    func `Picking a preset turns a level into a numeric dose on its route`() {
        let model = StagedDoseEditorModel()
        var dose = StagedDose(substanceName: "Cannabis", amount: 0, unit: "mg", route: .oral)
        dose.measure(as: .vape)
        #expect(dose.isUnknownAmount)

        model.apply(cannabisPreset: standardJoint, item: &dose)

        #expect(dose.route == .inhalation)
        #expect(dose.everydayForm == nil)
        #expect(!dose.isUnknownAmount)
        #expect(dose.relativeAmount == nil)
        #expect(dose.totalAmount == 7)
        #expect(dose.unit == "mg")
        #expect(model.amountText == "7")

        let entry = dose.makeEntry(timestamp: .now)
        #expect(!entry.isUnknownDose)
        #expect(entry.amount == 7)
    }

    @Test
    func `A preset that fits any route keeps the dose's route`() {
        let model = StagedDoseEditorModel()
        var dose = StagedDose(substanceName: "Cannabis", amount: 0, unit: "mg", route: .oral)

        model.apply(cannabisPreset: CannabisPreset.builtIns[1], item: &dose)

        #expect(dose.route == .oral)
        #expect(dose.totalAmount == 5)
    }
}
