import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Piru

/// A dose of unknown amount (or recorded by relative level) has no numeric mass:
/// body load, tolerance, totals, and dose tiers leave it out, while timelines
/// draw its acute onset/come-up/peak/end timing as a dotted, neutral-height
/// shape-only curve whenever the substance has duration data.
@Suite("Unknown dose")
@MainActor
struct UnknownDoseTests {
    static let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func unknown(
        _ substance: String,
        unit: String = "mg",
        route: RouteOfAdministration = .oral,
        relativeAmount: RelativeAmount? = nil,
        at timestamp: Date = now,
    ) -> DoseEntry {
        DoseEntry(
            substance: substance,
            amount: 0,
            unit: unit,
            route: route,
            timestamp: timestamp,
            isUnknownDose: true,
            relativeAmount: relativeAmount,
        )
    }

    // MARK: - Curves and body load

    @Test
    func `An unknown or level-based dose resolves a neutral-height shape-only curve when duration data exists`() throws {
        let tint = P3Color(red: 0.917, green: 0.200, blue: 0.139)
        let state = try #require(ActiveSubstanceState.from(entry: unknown("Caffeine"), tint: tint))
        #expect(state.doseIsUnscaled)
        #expect(state.isShapeOnly)
        #expect(state.doseIntensity == ActiveSubstanceState.unknownIntensity)
        #expect(state.doseMagnitude == ActiveSubstanceState.unknownIntensity)
        #expect(state.heavyThresholdMagnitude == nil)
        #expect(state.totalMinutes > 0)

        let levelEntry = unknown("Nicotine", unit: "vape", route: .inhalation, relativeAmount: .usual)
        let levelState = try #require(ActiveSubstanceState.from(entry: levelEntry, tint: tint))
        #expect(levelState.doseIsUnscaled)
        #expect(levelState.isShapeOnly)
        #expect(levelState.doseIntensity == ActiveSubstanceState.unknownIntensity)
        #expect(levelState.heavyThresholdMagnitude == nil)
        #expect(levelState.totalMinutes > 0)

        // Unknown-amount alcohol skips zero-order mass pooling and draws a shape-only bell.
        let unknownAlcohol = unknown("Alcohol", unit: "g", route: .oral)
        let alcoholState = try #require(ActiveSubstanceState.from(entry: unknownAlcohol, tint: tint))
        #expect(alcoholState.isShapeOnly)
        #expect(alcoholState.zeroOrder == nil)

        // Control: a known dose resolves a scaled curve.
        let known = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: Self.now)
        let knownState = try #require(ActiveSubstanceState.from(entry: known, tint: tint))
        #expect(!knownState.doseIsUnscaled)
        #expect(!knownState.isShapeOnly)
    }

    @Test
    func `An unknown dose draws a shape-only curve when duration exists and a marker when none does`() {
        let (states, markers) = ActiveSubstanceState.timeline(for: [unknown("Caffeine")], colors: [])
        #expect(states.count == 1)
        #expect(states.first?.isShapeOnly == true)
        #expect(markers.isEmpty)

        // Without duration data, an unknown dose still lands as a timestamp marker.
        let (noDurStates, noDurMarkers) = ActiveSubstanceState.timeline(for: [unknown("UnlistedMysterySubstance")], colors: [])
        #expect(noDurStates.isEmpty)
        #expect(noDurMarkers.count == 1)
    }

    @Test
    func `TimelineStripBuilder draws unknown and level doses as dotted curves separate from measured doses`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = ModelContext(container)
        defer { withExtendedLifetime(container) {} }

        let base = Calendar.current.startOfDay(for: DebugClock.now).addingTimeInterval(9 * 3_600)
        let measured = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: base)
        let unknownEntry = unknown("Caffeine", at: base.addingTimeInterval(2 * 3_600))
        let levelEntry = unknown("Nicotine", unit: "vape", route: .inhalation, relativeAmount: .more, at: base.addingTimeInterval(3 * 3_600))
        for entry in [measured, unknownEntry, levelEntry] {
            context.insert(entry)
        }
        try context.save()

        for scale in TimelineCurveScale.allCases {
            var builder = try #require(TimelineStripBuilder(
                entries: [measured, unknownEntry, levelEntry],
                colors: [],
                colorMap: [:],
                zoom: 1,
                compressGaps: true,
                style: TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: false),
                curveScale: scale,
            ))
            let series = (0 ..< builder.sliceCount).flatMap { builder.layout(sliceAt: $0).series }
            let caffeineSeries = series.filter { $0.label.localizedCaseInsensitiveContains("Caffeine") }
            #expect(caffeineSeries.contains { !$0.isUnscaled }, "Measured caffeine must stay solid under \(scale)")
            #expect(caffeineSeries.contains { $0.isUnscaled }, "Unknown caffeine must stay dotted under \(scale)")

            let nicotineSeries = series.filter { $0.label.localizedCaseInsensitiveContains("Nicotine") }
            #expect(!nicotineSeries.isEmpty, "Level-based vape must draw a timeline curve under \(scale)")
            let allNicotineUnscaled = nicotineSeries.allSatisfy(\.isUnscaled)
            #expect(allNicotineUnscaled, "Level-based vape must stay dotted under \(scale)")
        }
    }

    @Test
    func `TimelineGraphRenderer strokes unscaled shape-only curves dotted and measured curves solid`() throws {
        let dottedFull = TimelineGraphRenderer.curveStrokeStyle(isUnscaled: true, compact: false)
        let dottedCompact = TimelineGraphRenderer.curveStrokeStyle(isUnscaled: true, compact: true)
        let solidFull = TimelineGraphRenderer.curveStrokeStyle(isUnscaled: false, compact: false)
        let solidLane = TimelineGraphRenderer.curveStrokeStyle(isUnscaled: false, compact: false, laneMode: true)

        #expect(!dottedFull.dash.isEmpty)
        #expect(!dottedCompact.dash.isEmpty)
        #expect(solidFull.dash.isEmpty)
        #expect(solidLane.dash.isEmpty)

        // Stacked groups keep shape-only doses separate from measured doses of the same substance.
        let measured = try #require(ActiveSubstanceState.from(
            entry: DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: Self.now),
            tint: .neutral,
        ))
        let shapeOnly = try #require(ActiveSubstanceState.from(
            entry: unknown("Caffeine", at: Self.now.addingTimeInterval(600)),
            tint: .neutral,
        ))
        let groups = TimelineCurveModel.stackedGroups(of: [measured, shapeOnly])
        #expect(groups.count == 2)
        #expect(groups.contains { $0.allSatisfy(\.isShapeOnly) })
        #expect(groups.contains { $0.allSatisfy { !$0.isShapeOnly } })

        // Two overlapping shape-only doses stay at neutral envelope height rather than summing upward.
        let shapeOnly2 = try #require(ActiveSubstanceState.from(
            entry: unknown("Caffeine", at: Self.now.addingTimeInterval(900)),
            tint: .neutral,
        ))
        let singlePeak = TimelineCurveModel.stackedIntensity(atGlobalMinutes: 60, group: [shapeOnly], earliestDose: Self.now)
        let doublePeak = TimelineCurveModel.stackedIntensity(atGlobalMinutes: 60, group: [shapeOnly, shapeOnly2], earliestDose: Self.now)
        #expect(doublePeak <= singlePeak + 1e-6)
    }

    @Test
    func `An unknown dose contributes no body load and does not suppress its neighbors`() throws {
        let doses = [
            unknown("Caffeine", at: Date.now.addingTimeInterval(-600)),
            DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: Date.now.addingTimeInterval(-900)),
        ]
        let active = ActiveSubstanceCalculator.compute(from: doses, colorMap: [:])
        let caffeine = try #require(active.first)
        #expect(active.count == 1)
        #expect(caffeine.doses.count == 1)
        #expect(caffeine.totalDosed == 100)
        #expect(ActiveSubstanceCalculator.compute(from: [doses[0]], colorMap: [:]).isEmpty)
    }

    // MARK: - Tolerance

    @Test
    func `The tolerance replay ignores an unknown dose`() {
        let resolve: (String) -> PharmacologyParameters? = { SubstanceStore.shared.pharmacologyParameters(forSubstanceName: $0) }
        let onlyUnknown = (0 ..< 10).map { day in
            unknown("Caffeine", at: Self.now.addingTimeInterval(-Double(day) * 86_400 - 24 * 3_600))
        }
        #expect(ToleranceStore.simulate(entries: onlyUnknown, now: Self.now, weightKg: 70, resolve: resolve).isEmpty)

        let known = (0 ..< 10).map { day in
            DoseEntry(substance: "Caffeine", amount: 200, unit: "mg", route: .oral, timestamp: Self.now.addingTimeInterval(-Double(day) * 86_400 - 24 * 3_600))
        }
        let alone = ToleranceStore.simulate(entries: known, now: Self.now, weightKg: 70, resolve: resolve)
        let mixed = ToleranceStore.simulate(entries: known + onlyUnknown, now: Self.now, weightKg: 70, resolve: resolve)
        #expect(alone[.adenosine]?.shiftFactor == mixed[.adenosine]?.shiftFactor)
    }

    // MARK: - Row facts

    @Test
    func `A journal row for an unknown dose carries the flag, no tier, and its acute timing duration`() throws {
        let core = try #require(DayEntryCore.make(from: [unknown("Caffeine")]).first)
        #expect(core.isUnknownDose == true)
        #expect(core.doseLevel == nil)
        #expect((core.totalMinutes ?? 0) > 0)
    }

    // MARK: - Staging

    @Test
    func `A staged dose declared unknown commits without an amount`() {
        let tray = DoseTrayModel()
        tray.stageDraft(substance: "Cocaine", route: .insufflation, unit: "mg", tint: nil, librarySubstance: nil)
        tray.staged[0].amount = 0
        #expect(!tray.isCommittable)

        tray.staged[0].isUnknownAmount = true
        #expect(tray.isCommittable)
        #expect(tray.staged[0].breakdownLabel == nil)
        #expect(tray.staged[0].doseLevel == nil)
    }

    @Test
    func `Toggling the Unknown pill switches unknown mode cleanly and preserves staged components`() {
        var dose = StagedDose(substanceName: "Methamphetamine", amount: 15, unit: "mg", route: .oral)
        dose.isApproximate = true
        dose.amountDeviation = 2
        dose.isExcludedFromInventory = true
        let model = StagedDoseEditorModel()
        model.showAmount(15)

        model.toggleUnknownAmount(item: &dose)
        #expect(dose.isUnknownAmount)
        #expect(!dose.isApproximate)
        #expect(dose.amountDeviation == nil)
        #expect(!dose.isExcludedFromInventory)
        #expect(model.amountText.isEmpty)
        #expect(dose.totalAmount == 15)
        #expect(dose.amountLabel == "? mg")

        model.toggleUnknownAmount(item: &dose)
        #expect(!dose.isUnknownAmount)
        #expect(dose.totalAmount == 15)
        #expect(model.amountText == "15")
    }

    @Test
    func `Emptying the amount field declares the amount unknown, typing takes it back`() {
        var dose = StagedDose(substanceName: "Caffeine", amount: 100, unit: "mg", route: .oral)
        let model = StagedDoseEditorModel()

        model.amountText = ""
        model.commitAmountText(to: &dose)
        #expect(dose.isUnknownAmount)
        #expect(dose.totalAmount == 0)

        model.amountText = "50"
        model.commitAmountText(to: &dose)
        #expect(!dose.isUnknownAmount)
        #expect(dose.totalAmount == 50)
    }

    @Test
    func `Stepping the amount off zero clears the unknown flag`() {
        var dose = StagedDose(substanceName: "Caffeine", amount: 0, unit: "mg", route: .oral)
        dose.isUnknownAmount = true
        StagedDoseEditorModel().setAmount(25, item: &dose)
        #expect(!dose.isUnknownAmount)
        #expect(dose.totalAmount == 25)
    }

    @Test
    func `Declaring a staged amount unknown keeps its components for toggling back`() {
        var dose = StagedDose(substanceName: "Caffeine", amount: 100, unit: "mg", route: .oral)
        dose.isUnknownAmount = true
        #expect(dose.totalAmount == 100)
        dose.isUnknownAmount = false
        #expect(dose.totalAmount == 100)
    }

    // MARK: - Editing

    @Test
    func `An edit draft may commit an unknown dose without a parseable amount`() {
        let draft = EntryDraft()
        draft.amount = ""
        #expect(!draft.canCommit)
        draft.isUnknownDose = true
        #expect(draft.canCommit)
    }

    @Test
    func `An edit draft seeded from an unknown dose opens with the flag set and no amount text`() {
        let draft = EntryDraft()
        draft.begin(from: unknown("Cocaine", route: .insufflation), hasByVolumeCapability: false)
        #expect(draft.isUnknownDose)
        #expect(draft.amount.isEmpty)
        #expect(draft.route == .insufflation)
        #expect(draft.canCommit)
    }
}
