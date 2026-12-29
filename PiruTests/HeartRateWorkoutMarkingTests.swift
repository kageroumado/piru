import Foundation
import Testing
@testable import Piru

/// The heart-rate trace flags each sample a workout covers. The flagging is
/// one sweep in time order; these pin it to the test of every sample against
/// every workout.
@Suite("Heart-rate workout marking")
struct HeartRateWorkoutMarkingTests {
    /// Every workout tested against every sample: the flag the sweep stands in for.
    private func oracle(_ samples: [HeartRateSample], _ workouts: [DateInterval]) -> [Bool] {
        samples.map { sample in workouts.contains { $0.contains(sample.date) } }
    }

    @Test
    func `The sweep flags the samples every workout check flags`() async {
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next(_ bound: Double) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53) * bound
        }
        // Samples a few minutes apart over two days, a few out of order, and
        // workouts that overlap, nest, touch a sample at either end, and run
        // past the last sample.
        var samples = (0 ..< 600).map { index in
            HeartRateSample(date: origin.addingTimeInterval(Double(index) * 290 + next(60)), bpm: 60 + next(80))
        }
        samples.swapAt(10, 400)
        var workouts = (0 ..< 25).map { _ in
            DateInterval(start: origin.addingTimeInterval(next(180_000)), duration: next(7_200))
        }
        workouts.append(DateInterval(start: origin.addingTimeInterval(-3_600), duration: 3_600))
        workouts.append(DateInterval(start: samples[100].date, end: samples[120].date))
        workouts.append(DateInterval(start: samples[110].date, end: samples[115].date))
        workouts.append(DateInterval(start: samples[590].date, end: origin.addingTimeInterval(400_000)))

        let marked = await HealthKitVitals.marking(samples, asWorkout: workouts)
        #expect(marked.map(\.date) == samples.map(\.date))
        #expect(marked.map(\.bpm) == samples.map(\.bpm))
        #expect(marked.map(\.isWorkout) == oracle(samples, workouts))
        // Hoisted out of `#expect`: with the key path SwiftFormat prefers, the macro expansion can't
        // prove the `rethrows` call non-throwing.
        let anyWorkout = marked.contains(where: \.isWorkout)
        #expect(anyWorkout)
        #expect(marked.contains { !$0.isWorkout })
    }

    @Test
    func `No workout leaves every sample as it was read`() async {
        let samples = [HeartRateSample(date: .now, bpm: 70)]
        #expect(await HealthKitVitals.marking(samples, asWorkout: []) == samples)
    }
}
