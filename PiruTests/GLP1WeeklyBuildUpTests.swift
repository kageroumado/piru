import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("Weekly GLP-1 buildup curves and pen dosing (F298)", .serialized)
struct GLP1WeeklyBuildUpTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeContext() throws -> (ModelContext, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return (ModelContext(container), container)
    }

    private func weeklySC(
        _ substance: String,
        mg: Double,
        weeks: Int,
        offsetHoursBeforeNow: Double = 2,
        now reference: Date? = nil,
    ) -> [DoseEntry] {
        let anchor = reference ?? now
        return (0 ..< weeks).map { week in
            DoseEntry(
                substance: substance,
                amount: mg,
                unit: "mg",
                route: .subcutaneous,
                timestamp: anchor.addingTimeInterval(-Double(week) * 7 * 86_400 - offsetHoursBeforeNow * 3_600),
            )
        }
    }

    // MARK: - Cited SC pk_routes (Tmax + half-life)

    @Test
    func `PKResolver uses cited SC pk_routes tmax_min for Semaglutide, Tirzepatide, and Retatrutide`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let cases: [(name: String, expectedHalfLife: Double, expectedTmax: Double)] = [
            ("Semaglutide", 10_080, 2_880), // t½ 7 d, Tmax 48 h
            ("Tirzepatide", 7_200, 1_440), // t½ 5 d, Tmax 24 h
            ("Retatrutide", 8_640, 1_440), // t½ 6 d, Tmax 24 h
        ]

        for item in cases {
            let substance = try #require(SubstanceLibrary.lookup(item.name), "\(item.name) missing from DB")
            #expect(substance.defaultRoute == .subcutaneous)
            #expect(SubstanceLibrary.pkRouteTmaxMinutes(for: substance.name, route: .subcutaneous) == item.expectedTmax)

            let params = try #require(PKResolver.params(substance: substance, route: .subcutaneous))
            #expect(params.halfLifeMinutes == item.expectedHalfLife)
            let resolvedTmax = PKModel.tmax(ke: params.ke, ka: params.ka)
            #expect(
                abs(resolvedTmax - item.expectedTmax) < 5,
                "\(item.name) Tmax was \(resolvedTmax)m, expected ~\(item.expectedTmax)m",
            )

            let entry = DoseEntry(
                substance: item.name,
                amount: 1,
                unit: "mg",
                route: .subcutaneous,
                timestamp: now.addingTimeInterval(-3_600),
            )
            let modeled = try #require(entry.modeledKinetics(substance: substance))
            #expect(abs(modeled.kinetics.peakMinutes - item.expectedTmax) < 5)
        }
    }

    @Test
    func `Long-half-life timeToFraction and minutesUntilConcentration are not truncated at 50,000 minutes`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let semaglutide = try #require(SubstanceLibrary.lookup("Semaglutide"))
        let params = try #require(PKResolver.params(substance: semaglutide, route: .subcutaneous))
        let kinetics = DoseKinetics.immediate(ke: params.ke, ka: params.ka)

        // Semaglutide t½ = 10,080 min (7 d); falling to 3% of Cmax past Tmax (~2,880 min) takes >53,000 min.
        let t3pct = PKModel.timeToFraction(0.03, ke: params.ke, ka: params.ka)
        let k3pct = kinetics.minutesUntilConcentration(0.03)
        #expect(t3pct > 50_000)
        #expect(abs(t3pct - k3pct) < 1)
    }

    // MARK: - Multi-week GLP-1 buildup (In Your Body, Steady State, BodyLevels, Timeline)

    @Test
    func `Five weekly 0.5 mg SC semaglutide doses accumulate toward 2x single-dose steady state`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        // Five weekly 0.5 mg SC doses: t = -28d, -21d, -14d, -7d, and 2h ago.
        let entries = weeklySC("Semaglutide", mg: 0.5, weeks: 5, offsetHoursBeforeNow: 2)

        // 1. ActiveSubstanceCalculator keeps all 5 weekly doses on board and sums buildup (~1.94x single dose).
        let active = try #require(
            ActiveSubstanceCalculator.compute(from: entries, colorMap: [:], now: now).first,
        )
        #expect(active.name == "Semaglutide")
        #expect(active.doses.count == 5)
        #expect(active.totalRemaining > 0.90, "expected ~0.96 mg remaining across 5 weekly 0.5 mg doses")
        #expect(active.totalRemaining < 1.05)

        // 2. SteadyStateProjectionBuilder recognizes weekly (168 h) cadence and predicts ~2.0x accumulation.
        let projection = try #require(
            SteadyStateProjectionBuilder.compute(entries: entries, colorMap: [:], active: [active], now: now).first,
        )
        #expect(abs(projection.intervalHours - 168) < 0.1)
        #expect(abs(projection.result.accumulationRatio - 2.0) < 0.02)
        #expect(abs(projection.currentAmount - active.totalRemaining) < 1e-9)
        #expect(projection.isOngoing)
        #expect(SubstanceEliminationCurve.cadenceText(projection.intervalHours) == "about weekly")

        // 3. BodyLevelsManager 30D trail climbs monotonically across weeks 1..5.
        let bodyEntries = entries.map(BodyLoadEntry.init)
        let plan = try #require(BodyLevelsManager.Plan.build(entries: bodyEntries, colorMap: [:], range: .thirtyDays, now: now))
        #expect(plan.doses.count == 5)
        let sampled = BodyLevelsManager.sample(doses: plan.doses, dates: plan.dates, seriesCount: plan.meta.count)
        let trail = plan.assemble(values: sampled)
        let series = try #require(trail.series.first)

        // Compare week-1 peak (first 7 days) vs week-5 peak (last 7 days): week 5 should be ~1.8–2.0x week 1.
        let week1Start = try #require(entries.map(\.timestamp).min())
        let week1End = week1Start.addingTimeInterval(6 * 86_400)
        let week5Start = now.addingTimeInterval(-5 * 86_400)
        let week1Peak = series.points.filter { $0.date >= week1Start && $0.date <= week1End }.map(\.amount).max() ?? 0
        let week5Peak = series.points.filter { $0.date >= week5Start }.map(\.amount).max() ?? 0
        #expect(week1Peak > 0)
        #expect(week5Peak > week1Peak * 1.6, "week 5 peak (\(week5Peak)) should accumulate well above week 1 (\(week1Peak))")
    }

    @Test
    func `TimelineStripBuilder PK mode renders multi-week semaglutide buildup across slices`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        try withExtendedLifetime(container) {
            let entries = weeklySC("Semaglutide", mg: 0.5, weeks: 5, offsetHoursBeforeNow: 48, now: DebugClock.now)
            for entry in entries {
                context.insert(entry)
            }

            var builder = try #require(TimelineStripBuilder(
                entries: entries,
                colors: [],
                colorMap: [:],
                zoom: 1,
                compressGaps: true,
                style: TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: true),
            ))
            let layouts = (0 ..< builder.sliceCount).map { builder.layout(sliceAt: $0) }
            let slicesWithCurve = layouts.filter { !$0.series.isEmpty }
            #expect(!slicesWithCurve.isEmpty)

            // Week-5 (newest) slice carries substantial trough carryover from prior 4 weeks and peaks near 1.0.
            let latestCurve = try #require(slicesWithCurve.first?.series.first)
            let latestMax = latestCurve.points.map(\.v).max() ?? 0
            let carryover = try #require(latestCurve.valueBelow)
            #expect(carryover > 0.35, "week 5 should show carryover from prior weekly injections")
            #expect(latestMax > 0.85)

            // Week-1 (oldest) slice peaks near half of week-5's stacked peak (~0.52).
            let earliestCurve = try #require(slicesWithCurve.last?.series.first)
            let earliestMax = earliestCurve.points.map(\.v).max() ?? 0
            #expect(earliestMax < latestMax * 0.70, "week 1 (\(earliestMax)) should be substantially lower than week 5 (\(latestMax))")
        }
    }

    @Test
    func `Weekly Tirzepatide and Retatrutide produce accurate steady-state accumulation ratios`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()

        // Tirzepatide: t½ = 5 d (120 h), weekly 168 h → R = 1 / (1 - 2^(-7/5)) ≈ 1.610.
        let tirzEntries = weeklySC("Tirzepatide", mg: 5, weeks: 5)
        let tirzProj = try #require(
            SteadyStateProjectionBuilder.compute(entries: tirzEntries, colorMap: [:], now: now).first,
        )
        #expect(abs(tirzProj.result.accumulationRatio - 1.61) < 0.03)

        // Retatrutide: t½ = 6 d (144 h), weekly 168 h → R = 1 / (1 - 2^(-7/6)) ≈ 1.803.
        let retaEntries = weeklySC("Retatrutide", mg: 4, weeks: 5)
        let retaProj = try #require(
            SteadyStateProjectionBuilder.compute(entries: retaEntries, colorMap: [:], now: now).first,
        )
        #expect(abs(retaProj.result.accumulationRatio - 1.80) < 0.03)

        // SteadyStateInputs adopts once-weekly 168 h interval automatically for weekly protocol drugs.
        let tirz = try #require(SubstanceLibrary.lookup("Tirzepatide"))
        let inputs = SteadyStateInputs()
        inputs.select(tirz)
        #expect(inputs.intervalHours == 168)
        #expect(inputs.doseAmount == 2.5)
    }

    // MARK: - Pen & click dosing units

    @Test
    func `Subcutaneous pen and click units format, reconcile, and step cleanly`() {
        #expect("pens".unitDisplay(for: 1) == "pen")
        #expect("pens".unitDisplay(for: 2) == "pens")
        #expect("clicks".unitDisplay(for: 1) == "click")
        #expect("clicks".unitDisplay(for: 18) == "clicks")

        #expect(InventoryMath.convert(1, from: "pen", to: "pens") == 1)
        #expect(InventoryMath.convert(18, from: "click", to: "clicks") == 18)
        #expect(StagedDoseEditorModel.countUnits(for: .subcutaneous) == ["pens", "clicks"])
        #expect(StagedDoseEditorModel.isCountUnit("pens"))
        #expect(StagedDoseEditorModel.isCountUnit("clicks"))

        // Semaglutide SC starting doses (0.25 -> 0.5 -> 1.0 mg) step in clean 0.25 mg increments.
        #expect(DoseStepping.step(referenceDose: nil, amount: 0.25) == 0.25)
        #expect(DoseStepping.step(referenceDose: nil, amount: 0.5) == 0.25)
    }
}
