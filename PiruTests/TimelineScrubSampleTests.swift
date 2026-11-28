import Foundation
import Testing
@testable import Piru

/// The scrub dots, the callout percentages and the VoiceOver summary read
/// ``TimelineGraphRenderer/scrubSamples(atMinute:)``; each must sit on the
/// curve the canvas draws.
@Suite("Timeline scrub samples")
struct TimelineScrubSampleTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)

    private func dose(_ name: String, magnitude: Double) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: t0,
            amount: 20,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 30,
            comeupEndMinutes: 60,
            peakEndMinutes: 180,
            offsetEndMinutes: 360,
            afterglowEndMinutes: nil,
            totalMinutes: 360,
            doseIntensity: min(magnitude, 1),
            doseMagnitude: magnitude,
            tachyphylaxis: 0,
        )
    }

    @Test
    func `An overlapping light curve's scrub sample sits on its drawn, compressed height`() throws {
        let light = dose("Light", magnitude: 0.1)
        let heavy = dose("Heavy", magnitude: 1.5)
        let substances = [light, heavy]
        let derived = TimelineCurveModel.computeDerived(
            substances: substances, markers: [], stackRedoses: false, dayBounded: false, currentTime: t0,
        )
        let renderer = TimelineGraphRenderer(
            substances: substances,
            markers: [],
            noteMarkers: [],
            derived: derived,
            currentTime: t0,
            compact: false,
            stackRedoses: false,
            showNowIndicator: false,
            highlighted: nil,
            chartFrame: false,
            vitals: nil,
            vitalsBandEnlarged: false,
            laneMode: false,
            showCompactMarkers: false,
            scrubX: nil,
        )

        let minute = 120.0
        let sample = try #require(renderer.scrubSamples(atMinute: minute).first { $0.name == "Light" })
        let drawn = TimelineCurveModel.intensity(at: minute, for: light)
            * TimelineCurveModel.drawnAmplitude(for: light, substances: substances, maxDose: derived.maxDoseBySubstance, yNorm: derived.yNormalization)
        #expect(abs(sample.value - drawn) < 1e-9)

        // The light curve is drawn lifted above its linear height; the sample
        // follows the lift rather than sitting under the line.
        let linear = TimelineCurveModel.intensity(at: minute, for: light)
            * TimelineCurveModel.heightScale(for: light, substances: substances, maxDose: derived.maxDoseBySubstance)
            * derived.yNormalization
        #expect(sample.value > linear)
    }
}
