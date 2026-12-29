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

    @Test
    func `The callout reads a curve against its own peak, so an overlapped curve still crests at 100%`() throws {
        let light = dose("Light", magnitude: 0.1)
        let heavy = dose("Heavy", magnitude: 1.5)
        let substances = [light, heavy]
        let derived = TimelineCurveModel.computeDerived(
            substances: substances, markers: [], stackRedoses: false, dayBounded: false, currentTime: t0,
        )
        let renderer = makeRenderer(substances: substances, derived: derived)

        // The curve's own crest, found the way the drawn peak is.
        let peakMinute = stride(from: 0.0, through: 360.0, by: 1.0)
            .max { TimelineCurveModel.intensity(at: $0, for: light) < TimelineCurveModel.intensity(at: $1, for: light) }
        let crest = try #require(peakMinute)
        let atCrest = try #require(renderer.scrubSamples(atMinute: crest).first { $0.name == "Light" })
        #expect(atCrest.shareOfPeak > 0.99)
        // The shared scale still puts it far below the heavy curve.
        #expect(atCrest.value < 0.5)

        // Climbing, the same sample reads below its own peak and still above
        // the shared scale's height. (Before 60 min the light curve is under the
        // 1% floor and carries no sample at all.)
        let climbing = try #require(renderer.scrubSamples(atMinute: 75).first { $0.name == "Light" })
        #expect(climbing.shareOfPeak < atCrest.shareOfPeak)
        #expect(climbing.shareOfPeak > climbing.value)
    }

    @Test
    func `A stacked redose takes the phase of the dose carrying the curve`() throws {
        let first = dose("Testine", magnitude: 1)
        let redose = ActiveSubstanceState(
            substanceName: "Testine",
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: t0.addingTimeInterval(300 * 60),
            amount: 20,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 30,
            comeupEndMinutes: 60,
            peakEndMinutes: 180,
            offsetEndMinutes: 360,
            afterglowEndMinutes: nil,
            totalMinutes: 360,
            doseIntensity: 1,
            doseMagnitude: 1,
            tachyphylaxis: 0,
        )
        let substances = [first, redose]
        let derived = TimelineCurveModel.computeDerived(
            substances: substances, markers: [], stackRedoses: true, dayBounded: false, currentTime: t0,
        )
        let renderer = makeRenderer(substances: substances, derived: derived, stackRedoses: true)

        // 390 min in: the first dose is in its offset, the redose at its peak.
        let sample = try #require(renderer.scrubSamples(atMinute: 390).first)
        #expect(sample.phase == DosePhase.peak.name)
    }

    @Test
    func `Duplicate same-substance scrub rows disambiguate measured vs unknown doses`() throws {
        let measured = ActiveSubstanceState(
            substanceName: "MDMA",
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: t0,
            amount: 120,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 30,
            comeupEndMinutes: 60,
            peakEndMinutes: 180,
            offsetEndMinutes: 360,
            afterglowEndMinutes: nil,
            totalMinutes: 360,
            doseIntensity: 0.8,
            doseMagnitude: 0.8,
            tachyphylaxis: 0,
        )
        let unknown = ActiveSubstanceState(
            substanceName: "MDMA",
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: t0.addingTimeInterval(600),
            amount: 0,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 30,
            comeupEndMinutes: 60,
            peakEndMinutes: 180,
            offsetEndMinutes: 360,
            afterglowEndMinutes: nil,
            totalMinutes: 360,
            doseIntensity: 0.6,
            doseMagnitude: 0.6,
            doseIsUnscaled: true,
            tachyphylaxis: 0,
        )
        let unique = dose("Caffeine", magnitude: 0.5)
        let substances = [measured, unknown, unique]
        let derived = TimelineCurveModel.computeDerived(
            substances: substances, markers: [], stackRedoses: true, dayBounded: false, currentTime: t0,
        )
        let renderer = makeRenderer(substances: substances, derived: derived, stackRedoses: true)

        let samples = renderer.scrubSamples(atMinute: 120)
        let mdmaDetails = Set(samples.filter { $0.name == "MDMA" }.compactMap(\.detail))
        #expect(mdmaDetails == Set(["120 mg", "? mg"]))
        let caffeine = try #require(samples.first { $0.name == "Caffeine" })
        #expect(caffeine.detail == nil)
    }

    private func makeRenderer(
        substances: [ActiveSubstanceState],
        derived: TimelineCurveModel.Derived,
        stackRedoses: Bool = false,
    ) -> TimelineGraphRenderer {
        TimelineGraphRenderer(
            substances: substances,
            markers: [],
            noteMarkers: [],
            derived: derived,
            currentTime: t0,
            compact: false,
            stackRedoses: stackRedoses,
            showNowIndicator: false,
            highlighted: nil,
            chartFrame: false,
            vitals: nil,
            vitalsBandEnlarged: false,
            laneMode: false,
            showCompactMarkers: false,
            scrubX: nil,
        )
    }
}
