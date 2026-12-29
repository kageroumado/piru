import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("Topical route, compounded weight units, and liquid/topical inventory", .serialized)
struct TopicalAndCompoundedMedTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    // MARK: - Topical route (local only, no systemic curves)

    @Test
    func `Topical doses draw no systemic effect, PK, body-load, tolerance, or interaction curves`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        // Use a substance with full acute durations + half-life + mechanistic params (Caffeine)
        // to prove `.topical` is gated by route rather than missing catalog data.
        let caffeine = SubstanceLibrary.lookup("Caffeine")
        #expect(caffeine != nil)

        let topicalEntry = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .topical,
            timestamp: now.addingTimeInterval(-3_600),
        )
        let oralEntry = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: now.addingTimeInterval(-3_600),
        )

        // Control: oral produces systemic models.
        #expect(ActiveSubstanceState.from(entry: oralEntry, tint: .neutral) != nil)
        #expect(oralEntry.modeledKinetics(substance: caffeine) != nil)
        #expect(PKResolver.params(substance: caffeine, route: .oral) != nil)

        // Topical produces no systemic curve anywhere.
        #expect(ActiveSubstanceState.from(entry: topicalEntry, tint: .neutral) == nil)
        #expect(ActiveSubstanceState.from(entry: topicalEntry, substance: caffeine, tint: .neutral) == nil)
        #expect(topicalEntry.modeledKinetics(substance: caffeine) == nil)
        #expect(ActiveSubstanceCalculator.compute(from: [topicalEntry], colorMap: [:], now: now).isEmpty)
        #expect(PKResolver.params(substance: caffeine, route: .topical) == nil)
        #expect(DosePK.status(substanceName: "Caffeine", route: .topical, lastDoseTimestamp: now.addingTimeInterval(-1_800)) == nil)
        #expect(TimelineActivity.pkActiveSpans(entries: [topicalEntry]).isEmpty)
        #expect(TimelineActivity.pkActivityIntervals(entries: [topicalEntry]).isEmpty)
        #expect(ToleranceStore.snapshots(of: [topicalEntry]).isEmpty)
        #expect(SessionResolveModel.computeMechanisticDoses([topicalEntry], startDate: now.addingTimeInterval(-7_200)).isEmpty)
        #expect(InteractionChecker.activeEntries(from: [topicalEntry], at: now).isEmpty)
        #expect(SessionBodyLoadModel.make(entries: [topicalEntry], colorMap: [:], now: now).isEmpty)

        // BodyLevelsManager skips topical entries too.
        let bodyEntry = BodyLoadEntry(topicalEntry)
        #expect(BodyLevelsManager.Plan.build(entries: [bodyEntry], colorMap: [:], range: .sevenDays, now: now) == nil)

        // SteadyStateProjectionBuilder skips repeated topical applications.
        let repeatedTopical = (0 ..< 6).map { day in
            DoseEntry(
                substance: "Caffeine",
                amount: 100,
                unit: "mg",
                route: .topical,
                timestamp: now.addingTimeInterval(Double(-day) * 86_400),
            )
        }
        #expect(SteadyStateProjectionBuilder.compute(entries: repeatedTopical, colorMap: [:], now: now).isEmpty)

        // Topical still appears as a timestamp marker on the timeline without a curve.
        let (states, markers) = ActiveSubstanceState.timeline(for: [topicalEntry], colors: [])
        #expect(states.isEmpty)
        #expect(markers.count == 1)
    }

    @Test
    func `LabelMatcher distinguishes openFDA TRANSDERMAL from TOPICAL and CUTANEOUS`() {
        #expect(LabelMatcher.route(fromOpenFDA: ["TRANSDERMAL"]) == .transdermal)
        #expect(LabelMatcher.route(fromOpenFDA: ["TOPICAL"]) == .topical)
        #expect(LabelMatcher.route(fromOpenFDA: ["CUTANEOUS"]) == .topical)
        #expect(EffectRouteProfile.from(.topical).fMul == 0)
        #expect(EffectRouteProfile.from(.transdermal).fMul > 0)
    }

    // MARK: - Weight and count units for My Meds & compounded products (F006 + F032)

    @Test
    func `MedProductDraft supports mL and g for continuous preparations and weight/count units for compounded products`() {
        let draft = MedProductDraft()
        #expect(!draft.isLiquid)
        #expect(draft.savedUnitWord == "pill")

        // Switching to Liquid defaults to mL, and allows switching to g.
        draft.isLiquid = true
        #expect(draft.unitWord == "mL")
        #expect(draft.savedUnitWord == "mL")
        #expect(MedProductDraft.liquidUnitWordChoices == ["mL", "g"])

        draft.unitWord = "g"
        #expect(draft.savedUnitWord == "g")

        // Switching back to Solid preserves g (valid for powders/creams).
        draft.isLiquid = false
        #expect(draft.unitWord == "g")

        // Solid unit picker includes g, mg, pump, drop, scoop alongside pills/tablets/capsules.
        for expected in ["pill", "tablet", "capsule", "g", "mg", "pump", "drop", "scoop"] {
            #expect(draft.unitWordChoices.contains(expected), "missing \(expected)")
        }

        // Switching Liquid -> Solid from mL restores default pill unit.
        draft.isLiquid = true
        draft.unitWord = "mL"
        draft.isLiquid = false
        #expect(draft.unitWord == "pill")
    }

    @Test
    func `Weight-measured topical cream stages, rescales, and labels cleanly without volumeML`() {
        let cream = CustomSubstanceEntry(
            name: "ZZClotrimazole 1% cream",
            defaultRoute: .topical,
            unit: "g",
            components: [
                CombinationComponent(substance: "ZZTopicalActive", amountPerUnit: 10, unit: "mg", route: .topical),
            ],
        )
        #expect(cream.isWeightCombination)
        #expect(cream.isMeasuredCombination)
        #expect(!cream.isLiquidCombination)
        #expect(cream.quantityLabel(1.5) == "1.5 g")
        #expect(cream.quantityChips == [0.5, 1])

        let tray = DoseTrayModel()
        tray.stage(product: cream, amount: 1.5)

        #expect(tray.staged.count == 1)
        #expect(tray.staged[0].substanceName == "ZZTopicalActive")
        #expect(tray.staged[0].totalAmount == 15)
        #expect(tray.staged[0].unit == "mg")
        #expect(tray.staged[0].route == .topical)
        #expect(tray.staged[0].combinationName == "ZZClotrimazole 1% cream")
        #expect(tray.staged[0].volumeML == nil)
        #expect(tray.staged[0].abv == nil)
        #expect(tray.stagedQuantity(of: cream) == 1.5)

        tray.setMeasuredQuantity(2.5, of: cream)
        #expect(tray.staged[0].totalAmount == 25)
        #expect(tray.stagedQuantity(of: cream) == 2.5)
    }

    @Test
    func `Singular and plural count units reconcile in DoseQuantity and InventoryMath`() {
        #expect(InventoryMath.convert(1, from: "pump", to: "pumps") == 1)
        #expect(InventoryMath.convert(2, from: "drops", to: "drop") == 2)
        #expect(InventoryMath.convert(1, from: "scoop", to: "scoops") == 1)
        #expect(InventoryMath.convert(2, from: "tablet", to: "tabs") == 2)
        #expect(InventoryMath.convert(2, from: "capsule", to: "caps") == 2)
        #expect(InventoryMath.convert(1, from: "tabs", to: "caps", unitStrengthMG: 36) == nil)

        #expect("pumps".unitDisplay(for: 1) == "pump")
        #expect("pumps".unitDisplay(for: 2) == "pumps")
        #expect("scoops".unitDisplay(for: 1) == "scoop")
        #expect("scoops".unitDisplay(for: 3) == "scoops")
        #expect(StagedDoseEditorModel.countUnits(for: .topical) == ["pumps", "drops"])
    }

    // MARK: - Liquid & topical My Meds inventory deduction regressions (F006)

    @Test
    func `Logging a liquid My Meds item expands components and deducts from both mass and mL inventory`() throws {
        let ctx = try makeContext()
        let solution = CustomSubstanceEntry(
            name: "ZZMorphine Solution Test",
            defaultRoute: .oral,
            unit: "mL",
            components: [
                CombinationComponent(substance: "ZZMorphineInvActive", amountPerUnit: 2, unit: "mg", route: .oral),
            ],
        )
        ctx.insert(CustomSubstanceRecord(solution))

        let med = DailyDoseItem(
            substance: solution.name,
            amount: 5,
            unit: "mL",
            route: .oral,
            sortOrder: 0,
        )
        ctx.insert(med)

        // Track stock both by product bottle (100 mL) and by active compound in mg (200 mg).
        let bottle = InventoryItem(
            substance: solution.name,
            unit: "mL",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 100, date: now)],
        )
        let activeMass = InventoryItem(
            substance: "ZZMorphineInvActive",
            unit: "mg",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 200, date: now)],
        )
        ctx.insert(bottle)
        ctx.insert(activeMass)

        let entries = DoseEntry.medicationEntries(med, at: now.addingTimeInterval(60))
        #expect(entries.count == 1)
        #expect(entries[0].substance == "ZZMorphineInvActive")
        #expect(entries[0].amount == 10)
        #expect(entries[0].unit == "mg")
        #expect(entries[0].volumeML == 5)
        #expect(entries[0].combinationName == solution.name)
        for entry in entries {
            ctx.insert(entry)
        }

        InventoryService.recomputeAll(in: ctx, notify: false)
        #expect(bottle.currentQuantity == 95)
        #expect(activeMass.currentQuantity == 190)

        // Also verify tracking the active compound itself in mL deducts via `volumeML`.
        let activeVolume = InventoryItem(
            substance: "ZZMorphineInvActive",
            saltForm: "HCl",
            unit: "mL",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 50, date: now)],
        )
        ctx.insert(activeVolume)
        let saltedLiquid = DoseEntry(
            substance: "ZZMorphineInvActive",
            amount: 10,
            unit: "mg",
            route: .oral,
            saltForm: "HCl",
            timestamp: now.addingTimeInterval(120),
            volumeML: 5,
            abv: 2,
        )
        ctx.insert(saltedLiquid)
        InventoryService.recompute(activeVolume, in: ctx, notify: false)
        #expect(activeVolume.currentQuantity == 45)
    }

    @Test
    func `Logging a topical gram-measured My Meds item deducts from both tube weight and active mass inventory`() throws {
        let ctx = try makeContext()
        let cream = CustomSubstanceEntry(
            name: "ZZClotrimazole Tube Test",
            defaultRoute: .topical,
            unit: "g",
            components: [
                CombinationComponent(substance: "ZZClotrimazoleInvActive", amountPerUnit: 10, unit: "mg", route: .topical),
            ],
        )
        ctx.insert(CustomSubstanceRecord(cream))

        let med = DailyDoseItem(
            substance: cream.name,
            amount: 1.5,
            unit: "g",
            route: .topical,
            sortOrder: 0,
        )
        ctx.insert(med)
        let tube = InventoryItem(
            substance: cream.name,
            unit: "g",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 30, date: now)],
        )
        let active = InventoryItem(
            substance: "ZZClotrimazoleInvActive",
            unit: "mg",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 300, date: now)],
        )
        ctx.insert(tube)
        ctx.insert(active)

        let entries = DoseEntry.medicationEntries(med, at: now.addingTimeInterval(60))
        #expect(entries.count == 1)
        #expect(entries[0].route == .topical)
        #expect(entries[0].amount == 15)
        #expect(entries[0].unit == "mg")
        #expect(entries[0].combinationName == cream.name)
        for entry in entries {
            ctx.insert(entry)
        }

        InventoryService.recomputeAll(in: ctx, notify: false)
        #expect(tube.currentQuantity == 28.5)
        #expect(active.currentQuantity == 285)
    }

    @Test
    func `Multi-component product tracked by product name deducts once per logged application`() throws {
        let ctx = try makeContext()
        let combo = CustomSubstanceEntry(
            name: "ZZCompounded Cream Test",
            defaultRoute: .topical,
            unit: "g",
            components: [
                CombinationComponent(substance: "ZZComboLead", amountPerUnit: 10, unit: "mg", route: .topical),
                CombinationComponent(substance: "ZZComboSecond", amountPerUnit: 5, unit: "mg", route: .topical),
            ],
        )
        ctx.insert(CustomSubstanceRecord(combo))

        let med = DailyDoseItem(substance: combo.name, amount: 2, unit: "g", route: .topical, sortOrder: 0)
        ctx.insert(med)
        let jar = InventoryItem(
            substance: combo.name,
            unit: "g",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 50, date: now)],
        )
        ctx.insert(jar)

        let entries = DoseEntry.medicationEntries(med, at: now.addingTimeInterval(60))
        #expect(entries.count == 2)
        for entry in entries {
            ctx.insert(entry)
        }

        InventoryService.recompute(jar, in: ctx, notify: false)
        // Must deduct 2 g once (lead component), never 4 g.
        #expect(jar.currentQuantity == 48)
    }

    @Test
    func `A product item's doses snapshot the same in one pass as one at a time`() throws {
        let ctx = try makeContext()
        let combo = CustomSubstanceEntry(
            name: "ZZSnapshot Cream Test",
            defaultRoute: .topical,
            unit: "g",
            components: [
                CombinationComponent(substance: "ZZSnapshotLead", amountPerUnit: 10, unit: "mg", route: .topical),
                CombinationComponent(substance: "ZZSnapshotSecond", amountPerUnit: 5, unit: "mg", route: .topical),
            ],
        )
        ctx.insert(CustomSubstanceRecord(combo))

        let med = DailyDoseItem(substance: combo.name, amount: 2, unit: "g", route: .topical, sortOrder: 0)
        ctx.insert(med)
        let jar = InventoryItem(
            substance: combo.name,
            unit: "g",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 50, date: now)],
        )
        ctx.insert(jar)

        // The product's own entries (lead and second component) and a loose dose of the lead.
        let loose = DoseEntry(
            substance: "ZZSnapshotLead",
            amount: 30,
            unit: "mg",
            route: .topical,
            timestamp: now.addingTimeInterval(120),
        )
        let doses = DoseEntry.medicationEntries(med, at: now.addingTimeInterval(60)) + [loose]
        #expect(doses.count == 3)
        for dose in doses {
            ctx.insert(dose)
        }

        let together = InventoryMath.snapshots(for: doses, trackedItem: jar)
        let oneAtATime = doses.map { InventoryMath.snapshot(for: $0, trackedItem: jar) }
        #expect(together.map(\.amount) == oneAtATime.map(\.amount))
        #expect(together.map(\.unit) == oneAtATime.map(\.unit))
        #expect(together.map(\.timestamp) == oneAtATime.map(\.timestamp))
        #expect(together.map(\.volumeML) == oneAtATime.map(\.volumeML))
        #expect(together.map(\.penStrengthsMG) == oneAtATime.map(\.penStrengthsMG))
        // The lead entry counts as 2 g of the cream; the loose dose keeps its own amount.
        #expect(together.contains { $0.amount == 2 && $0.unit == "g" })
        #expect(together.contains { $0.amount == 30 && $0.unit == "mg" })
        #expect(InventoryMath.snapshots(for: [], trackedItem: jar).isEmpty)
    }

    @Test
    func `Topical pump med deducts from pumps inventory despite singular/plural unit spelling`() throws {
        let ctx = try makeContext()
        let dispenser = InventoryItem(
            substance: "ZZTestosteroneGel",
            unit: "pumps",
            trackingStart: now,
            manualEvents: [ManualEvent(kind: .initial, amount: 60, date: now)],
        )
        ctx.insert(dispenser)

        let med = DailyDoseItem(
            substance: "ZZTestosteroneGel",
            amount: 1,
            unit: "pump",
            route: .topical,
            sortOrder: 0,
        )
        for entry in DoseEntry.medicationEntries(med, at: now.addingTimeInterval(60)) {
            ctx.insert(entry)
        }

        InventoryService.recompute(dispenser, in: ctx, notify: false)
        #expect(dispenser.currentQuantity == 59)
    }
}
