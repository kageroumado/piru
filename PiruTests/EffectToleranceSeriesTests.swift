import Foundation
import Testing
@testable import Piru

/// `EffectToleranceEngine.replayToleranceSeries` against the per-time replay it stands in for, and
/// the 24 h escalation window's two bounds.
@Suite("Effect tolerance replay series")
nonisolated struct EffectToleranceSeriesTests {
    private typealias Dose = EffectToleranceEngine.HistoricalDose

    /// The eight receptor shifts in channel order.
    private func shifts(_ result: EffectToleranceEngine.ReplayResult) -> [Double] {
        let t = result.tolerance
        return [t.sDAT, t.sNET, t.sSERT, t.sAutonomic, t.sOpioid, t.sGaba, t.s5HT2A, t.sNMDA]
    }

    /// Every snapshot of one series pass equals replaying that time on its own, shift by shift and
    /// layer by layer.
    private func expectSeriesMatchesEachReplay(_ history: [Dose], knots: [Double]) {
        let series = EffectToleranceEngine.replayToleranceSeries(history: history, evalAtHours: knots)
        #expect(series.count == knots.count)
        guard series.count == knots.count else { return }

        for (index, hour) in knots.enumerated() {
            let single = EffectToleranceEngine.replayTolerance(
                history: history.filter { $0.hours < hour },
                evalAtHours: hour,
            )
            let fromSeries = shifts(series[index])
            let fromReplay = shifts(single)
            for slot in fromSeries.indices {
                #expect(abs(fromSeries[slot] - fromReplay[slot]) <= 1e-12, "shift \(slot) at knot \(hour)")
            }
            for channel in EffectToleranceEngine.Channel.allCases {
                let a = series[index].layers[channel] ?? EffectToleranceEngine.LayerState()
                let b = single.layers[channel] ?? EffectToleranceEngine.LayerState()
                #expect(abs(a.sAdaptive - b.sAdaptive) <= 1e-12, "\(channel.rawValue) adaptive at knot \(hour)")
                #expect(abs(a.sDeep - b.sDeep) <= 1e-12, "\(channel.rawValue) deep at knot \(hour)")
                #expect(abs(a.chronic - b.chronic) <= 1e-12, "\(channel.rawValue) chronic at knot \(hour)")
            }
        }
    }

    private func dailyAmphetamine(count: Int, mg: Double, everyHours: Double) -> [Dose] {
        (0 ..< count).map { Dose(substance: "amphetamine", mg: mg, hours: Double($0) * everyHours) }
    }

    @Test
    func `One series pass matches a replay at every knot of an irregular multi-substance history`() {
        var history: [Dose] = []
        for day in 0 ..< 6 {
            let base = Double(day) * 24.0 - 96.0
            history.append(Dose(substance: "amphetamine", mg: 30, hours: base + 8.4))
            if day.isMultiple(of: 2) {
                history.append(Dose(substance: "amphetamine", mg: 20, hours: base + 13.1))
            }
            if day == 1 {
                history.append(Dose(substance: "alprazolam", mg: 1, hours: base + 22.0))
            }
        }
        // A two-day gap, then doses that enter and leave the 24 h window between knots.
        history.append(Dose(substance: "ketamine", mg: 60, hours: 60.0, route: .insufflation))
        history.append(Dose(substance: "ketamine", mg: 60, hours: 83.0, route: .insufflation))
        history.append(Dose(substance: "amphetamine", mg: 40, hours: 84.5))
        history.append(Dose(substance: "amphetamine", mg: 40, hours: 108.5))
        history.sort { $0.hours < $1.hours }

        expectSeriesMatchesEachReplay(history, knots: Array(stride(from: -24.0, through: 120.0, by: 3.0)))
    }

    @Test
    func `A substance taken by a second route still matches the replay at every knot`() {
        var history: [Dose] = [
            Dose(substance: "ketamine", mg: 60, hours: -72, route: .insufflation),
            Dose(substance: "ketamine", mg: 50, hours: -48, route: .insufflation),
            Dose(substance: "ketamine", mg: 70, hours: -20, route: .oral),
            Dose(substance: "ketamine", mg: 40, hours: 6, route: .insufflation),
            Dose(substance: "ketamine", mg: 55, hours: 30, route: .intramuscular),
        ]
        history.sort { $0.hours < $1.hours }

        expectSeriesMatchesEachReplay(history, knots: Array(stride(from: -24.0, through: 54.0, by: 3.0)))
    }

    @Test
    func `A newest-first history, the order the app fetches in, still matches the replay per time`() {
        var history = dailyAmphetamine(count: 5, mg: 30, everyHours: 24.0)
        history.append(Dose(substance: "ketamine", mg: 60, hours: 36.0, route: .insufflation))
        history.sort { $0.hours > $1.hours }

        expectSeriesMatchesEachReplay(history, knots: Array(stride(from: -24.0, through: 108.0, by: 3.0)))
    }

    @Test
    func `Doses that disagree about one substance's ceiling fall back to one replay per time`() throws {
        let params = try #require(EffectSubstanceCatalog.resolve(name: "amphetamine")?.params)
        // Same group key, two ceilings: which dose comes first decides the whole group's ceiling, so
        // a prefix and the whole history do not agree and the pass cannot be shared.
        let history = [
            Dose(substance: "amphetamine", mg: 30, hours: 24, params: params, ceilingMg: 80),
            Dose(substance: "amphetamine", mg: 30, hours: 0, params: params, ceilingMg: 40),
        ]
        let knots = Array(stride(from: 0.0, through: 48.0, by: 12.0))
        let series = EffectToleranceEngine.replayToleranceSeries(history: history, evalAtHours: knots)
        #expect(series.count == knots.count)
        guard series.count == knots.count else { return }
        for (index, hour) in knots.enumerated() {
            let single = EffectToleranceEngine.replayTolerance(
                history: history.filter { $0.hours < hour },
                evalAtHours: hour,
            )
            #expect(series[index].tolerance == single.tolerance, "knot \(hour)")
        }
    }

    @Test
    func `Only doses inside the 24 h window escalate`() {
        // Amphetamine's therapeutic ceiling is 40 mg and every escalation gate opens above 1.5x it,
        // so one 40 mg dose in the window can never open one and two always can. Spaced 25 h apart
        // the window holds one dose at every step, and the deep layer stays at exactly zero on all
        // eight channels.
        let spaced = dailyAmphetamine(count: 40, mg: 40, everyHours: 25.0)
        let spacedResult = EffectToleranceEngine.replayTolerance(history: spaced, evalAtHours: 40.0 * 25.0)
        for channel in EffectToleranceEngine.Channel.allCases {
            #expect(spacedResult.layers[channel]?.sDeep == 0, "\(channel.rawValue) deep layer")
        }
        #expect(spacedResult.tolerance.sDAT > 1.0)

        // Four 80 mg doses a day for 120 days put 320 mg in the window, far past the gate, and hold
        // occupancy high enough to open the chronic gate too: the deep layer has to engage.
        let dense: [Dose] = (0 ..< 120).flatMap { day in
            [6.0, 11.0, 16.0, 21.0].map { Dose(substance: "amphetamine", mg: 80, hours: Double(day) * 24.0 + $0) }
        }
        let denseResult = EffectToleranceEngine.replayTolerance(history: dense, evalAtHours: 120.0 * 24.0)
        let denseDAT = denseResult.layers[.dat] ?? EffectToleranceEngine.LayerState()
        #expect(denseDAT.chronic > 0.20)
        #expect(denseDAT.sDeep > 0)
    }

    @Test
    func `The window agrees with the per-knot replay across the 24 h boundary in both directions`() {
        // 23 h apart each dose is still inside the window when the next lands; 25 h apart none is.
        expectSeriesMatchesEachReplay(
            dailyAmphetamine(count: 8, mg: 40, everyHours: 23.0),
            knots: Array(stride(from: -24.0, through: 180.0, by: 3.0)),
        )
        expectSeriesMatchesEachReplay(
            dailyAmphetamine(count: 8, mg: 40, everyHours: 25.0),
            knots: Array(stride(from: -24.0, through: 192.0, by: 3.0)),
        )
        // Exactly 24 h apart sits on the inclusive bound, which `simulateMultiDay`'s knots land on.
        expectSeriesMatchesEachReplay(
            dailyAmphetamine(count: 8, mg: 40, everyHours: 24.0),
            knots: Array(stride(from: -24.0, through: 180.0, by: 3.0)),
        )
    }
}
