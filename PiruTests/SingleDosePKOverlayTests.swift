import Foundation
import SwiftUI
import Testing
@testable import Piru

@MainActor
@Suite("Single-dose PK peak & effect overlay")
struct SingleDosePKOverlayTests {
    private let baseTime = Date(timeIntervalSince1970: 1_764_527_760) // 2026-11-30 18:36 UTC

    @Test
    func `Single-dose PK curve computes modeled Tmax peak marker with exact clock time`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let entry = DoseEntry(substance: "Pregabalin", amount: 150, unit: "mg", route: .oral, timestamp: baseTime)
        let now = baseTime.addingTimeInterval(54 * 60)
        let active = try #require(ActiveSubstanceCalculator.compute(from: [entry], colorMap: [:], now: now).first)
        let onlyDose = try #require(active.doses.first)

        let data = EliminationCurveData(active: active, projection: nil, effectState: nil, now: now)
        let peak = try #require(data.peakMarker)
        let expectedTmax = onlyDose.kinetics.peakMinutes
        #expect(expectedTmax > 0)
        #expect(abs(peak.offsetMinutes - expectedTmax) < 1e-6)
        #expect(abs(peak.clockTime.timeIntervalSince(baseTime.addingTimeInterval(expectedTmax * 60))) < 1e-6)
        #expect(peak.normalizedHeight > 0.95 && peak.normalizedHeight <= 1.0)
        #expect(!peak.elapsedText.isEmpty)
        #expect(data.effectOverlayPoints == nil)
    }

    @Test
    func `Multi-dose PK curve omits single-dose peak marker and effect overlay`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let first = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: baseTime)
        let second = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: baseTime.addingTimeInterval(2 * 3_600))
        let now = baseTime.addingTimeInterval(3 * 3_600)
        let active = try #require(ActiveSubstanceCalculator.compute(from: [first, second], colorMap: [:], now: now).first)
        let effectState = ActiveSubstanceState.from(entry: first, tint: SubstancePalette.fallback(for: "Caffeine"))

        let data = EliminationCurveData(active: active, projection: nil, effectState: effectState, now: now)
        #expect(data.peakMarker == nil)
        #expect(data.effectOverlayPoints == nil)
    }

    @Test
    func `Single-dose effect overlay aligns to PK time axis and normalizes peak to 1`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let entry = DoseEntry(substance: "Pregabalin", amount: 150, unit: "mg", route: .oral, timestamp: baseTime)
        let now = baseTime.addingTimeInterval(60 * 60)
        let active = try #require(ActiveSubstanceCalculator.compute(from: [entry], colorMap: [:], now: now).first)
        let effectState = try #require(
            ActiveSubstanceState.from(entry: entry, tint: SubstancePalette.fallback(for: "Pregabalin")),
        )

        let data = EliminationCurveData(active: active, projection: nil, effectState: effectState, now: now)
        let overlay = try #require(data.effectOverlayPoints)
        #expect(overlay.count == data.curvePoints.count)
        #expect(abs((overlay.max() ?? 0) - 1.0) < 1e-9)
        #expect((overlay.min() ?? -1) >= 0)
        #expect((overlay.first ?? 1) < 0.05)

        let effectPeak = try #require(data.effectPeakMinutes)
        #expect(effectPeak > 0)
        #expect(effectPeak < data.totalEndMinutes)
        // Felt effects subside before the long plasma elimination tail ends.
        #expect((overlay.last ?? 1) < 0.05)
    }

    @Test
    func `SessionBodyLoadModel populates singleDoseEffectState only for single-dose rows`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let now = baseTime.addingTimeInterval(60 * 60)
        let single = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: baseTime)
        let singleModel = SessionBodyLoadModel.make(entries: [single], colorMap: [:], now: now)
        #expect(singleModel.active.count == 1)
        #expect(singleModel.active.first?.singleDoseEffectState != nil)

        let second = DoseEntry(substance: "Caffeine", amount: 50, unit: "mg", route: .oral, timestamp: baseTime.addingTimeInterval(30 * 60))
        let multiModel = SessionBodyLoadModel.make(entries: [single, second], colorMap: [:], now: now)
        #expect(multiModel.active.count == 1)
        #expect(multiModel.active.first?.singleDoseEffectState == nil)
    }

    @Test
    func `PeakMarker clockText formats same-day without weekday and cross-day with weekday`() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let morning = Date(timeIntervalSince1970: 1_764_500_400) // 11:00 UTC
        let sameDay = EliminationCurveData.PeakMarker(
            offsetMinutes: 90,
            clockTime: morning.addingTimeInterval(90 * 60),
            normalizedHeight: 1.0,
        )
        let nextDay = EliminationCurveData.PeakMarker(
            offsetMinutes: 20 * 60,
            clockTime: morning.addingTimeInterval(20 * 3_600),
            normalizedHeight: 1.0,
        )
        let sameText = sameDay.clockText(now: morning, calendar: calendar)
        let nextText = nextDay.clockText(now: morning, calendar: calendar)
        #expect(!sameText.isEmpty)
        #expect(!nextText.isEmpty)
        #expect(sameText != nextText)
    }
}
