import Foundation
import SwiftData
import Testing
@testable import Piru

/// Each substance uses the class gauge. Check its starting value, the full forecast
/// and the near-baseline date through the same rows the tool displays.
@MainActor
@Suite("Tolerance — a substance alone never exceeds its class")
struct TolerancePerSubstanceInvariantTests {
    typealias Cal = ToleranceCalibrationTests
    static let now = Cal.now
    static let weightKg = 70.0

    /// Sample offsets (minutes from now) across the chart window — now, and each round tick to 8 weeks.
    static let tickMinutes: [Double] = [0, 360, 1_440, 3 * 1_440, 7 * 1_440, 14 * 1_440, 28 * 1_440, 56 * 1_440]

    private func expectPartLeqWhole(
        part: ToleranceStore.Forecast, joint: ToleranceStore.Forecast, label: String,
    ) {
        let eps = 0.02
        let aloneRow = ToleranceRow(forecast: part)
        let jointRow = ToleranceRow(forecast: joint)
        #expect(part.snapshot.severity <= joint.snapshot.severity + eps / 100, "\(label): alone severity > class at now")
        for minutes in Self.tickMinutes {
            let alone = aloneRow.tolerancePercent(afterMinutes: minutes)
            let whole = jointRow.tolerancePercent(afterMinutes: minutes)
            #expect(alone <= whole + eps, "\(label): alone \(alone)% > class \(whole)% at \(minutes) min")
        }
        if let wholeNB = jointRow.minutesToNearBaseline {
            let aloneNB = aloneRow.minutesToNearBaseline
            #expect(aloneNB != nil, "\(label): class reaches near baseline but alone never does")
            if let aloneNB { #expect(aloneNB <= wholeNB + 60, "\(label): alone near-baseline date is after the class's") }
        }
    }

    @Test
    func `Diazepam alone never reads above the GABA class it shares with alprazolam`() async throws {
        let params = ["Diazepam": Cal.diazepam(referenceDoseMg: 30), "Alprazolam": Cal.alprazolam(referenceDoseMg: 1)]
        let diazepam = Cal.dailyDoses("Diazepam", mg: 10, days: 20)
        let alprazolam = Cal.dailyDoses("Alprazolam", mg: 1, days: 6, endingHoursBeforeNow: 5 * 24)
        let forecasts = await ToleranceStore.projections(
            past: diazepam + alprazolam, future: [], params: params, now: Self.now, weightKg: Self.weightKg,
        )
        let whole = try #require(forecasts.joint[.gaba])
        let target = ToleranceRow.nearBaselineSeverity
        let wholeBaseline = try #require(whole.recovery.minutes(toTolerance: target))
        for name in ["Diazepam", "Alprazolam"] {
            let part = try #require(forecasts.perSubstance[name]?[.gaba])
            expectPartLeqWhole(part: part, joint: whole, label: name)
            let partBaseline = try #require(part.recovery.minutes(toTolerance: target))
            if partBaseline > 0 {
                #expect(abs(part.recovery.percent(afterMinutes: partBaseline) - target * 100) < 0.01)
            } else {
                #expect(part.recovery.peakPercent <= target * 100)
            }
            #expect(partBaseline <= wholeBaseline, "\(name) reaches near baseline later than its class")
        }
    }

    @Test
    func `The class can limit recovery after both trails have switched to analytic decay`() throws {
        let part = ToleranceStore.RecoveryForecast(
            levels: [50], stepMinutes: 30,
            tails: [.init(startMinutes: 0, layers: [(log(2.0), 240)])], occupancy: 0, occupancyCap: nil,
        )
        let whole = ToleranceStore.RecoveryForecast(
            levels: [50, 50], stepMinutes: 30,
            tails: [.init(startMinutes: 30, layers: [(log(2.0), 60)])], occupancy: 0, occupancyCap: nil,
        )
        let bounded = part.capped(by: whole)
        #expect(bounded.percent(afterMinutes: 30) == part.percent(afterMinutes: 30))
        let crossing = try #require(whole.minutes(toTolerance: 0.1))
        #expect(bounded.minutes(toTolerance: 0.1) == crossing)
        #expect(abs(bounded.percent(afterMinutes: crossing) - 10) < 0.01)
    }

    @Test
    func `A scheduled full agonist's projection never reads above its class's`() async throws {
        let params = [
            "Full": Cal.opioid(referenceDoseMg: 30),
            "Partial": Cal.opioid(referenceDoseMg: 30, intrinsicEfficacy: 0.3),
        ]
        let past = Cal.dailyDoses("Full", mg: 10, days: 30) + Cal.dailyDoses("Partial", mg: 20, days: 30, endingHoursBeforeNow: 7)
        let med = ToleranceStore.ScheduledMedSnapshot(
            substance: "Full", doseMg: 10, startDate: Self.now.addingTimeInterval(-60 * 86_400), frequency: .daily,
            frequencyDays: [], intervalDays: 2, reminderTimesMinutes: [9 * 60],
        )
        let future = ToleranceStore.futureDoses([med], from: Self.now, horizonMinutes: ToleranceStore.projectionHorizonMinutes)

        let projected = await ToleranceStore.projections(
            past: past, future: future, params: params, now: Self.now, weightKg: Self.weightKg,
        )
        let whole = try #require(projected.joint[.muOpioid]?.scheduled)
        let part = try #require(projected.perSubstance["Full"]?[.muOpioid]?.scheduled)
        #expect(part.points.count == whole.points.count)
        for (alone, joint) in zip(part.points, whole.points) {
            #expect(alone.minutesFromNow == joint.minutesFromNow)
            #expect(alone.percent <= joint.percent, "alone \(alone.percent)% > class \(joint.percent)% at \(alone.minutesFromNow) min")
        }
        if let alone = part.settlesPercent, let joint = whole.settlesPercent {
            #expect(alone <= joint)
        }
    }

    @Test
    func `Over the heavyLogging journal, no substance alone exceeds its class`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = container.mainContext
        let noon = try #require(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now))
        DemoData.seedHeavyLogging(context: context, now: noon)
        try context.save()
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())

        let store = ToleranceStore()
        store.configure(container: container)
        await store.recompute(from: entries, now: noon)
        await store.recomputePerSubstance(from: entries, now: noon)
        await store.recomputeProjections(from: entries, scheduledMeds: [], now: noon)
        #expect(!store.perSubstanceStates.isEmpty, "the per-substance replay produced nothing to check")
        for (name, aloneStates) in store.perSubstanceStates {
            for cls in aloneStates.keys {
                let part = try #require(store.perSubstanceForecasts[name]?[cls])
                let joint = try #require(store.forecasts[cls])
                expectPartLeqWhole(part: part, joint: joint, label: "\(name)/\(cls)")
            }
        }
    }
}
