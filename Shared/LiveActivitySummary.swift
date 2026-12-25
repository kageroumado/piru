import Foundation
import SwiftUI

/// Pure timing and phase math shared between the Lock Screen, Dynamic Island,
/// and Apple Watch Smart Stack Live Activity presentations.
nonisolated enum LiveActivitySummary {
    /// Phase entered at an upcoming boundary.
    enum Phase: Equatable, Sendable {
        case comeup
        case peak
        case offset
        case afterglow
        case ended

        var symbolName: String {
            switch self {
            case .comeup: DosePhaseGlyph.comeup
            case .peak: DosePhaseGlyph.peak
            case .offset: DosePhaseGlyph.offset
            case .afterglow: DosePhaseGlyph.afterglow
            case .ended: DosePhaseGlyph.ended
            }
        }

        var title: LocalizedStringResource {
            switch self {
            case .comeup: "Come-up"
            case .peak: "Peak"
            case .offset: "Offset"
            case .afterglow: "Afterglow"
            case .ended: "End"
            }
        }
    }

    /// An upcoming phase boundary: the phase entered at `date`, when the
    /// preceding stretch began, and the owning substance's tint.
    struct Transition: Equatable, Sendable {
        let phase: Phase
        let start: Date
        let date: Date
        let tint: P3Color

        /// The stretch a compact countdown gauge drains across to this boundary.
        var lead: ClosedRange<Date> {
            min(start, date) ... date
        }
    }

    /// The phase a session is currently in, paired with the owning substance's tint.
    struct CurrentPhase: Equatable, Sendable {
        let phase: DosePhase
        let tint: P3Color
    }

    /// Everything the Apple Watch Smart Stack (`.small`) Live Activity renders
    /// beside its compact curve.
    struct WatchStackSnapshot: Equatable, Sendable {
        let currentPhase: CurrentPhase?
        let nextTransition: Transition?
        let sessionSpan: Range<Date>
        let isCompleted: Bool

        static func make(
            substances: [ActiveSubstanceState],
            lastUpdated: Date,
            asOf now: Date = .now,
        ) -> WatchStackSnapshot {
            let start = LiveActivitySummary.earliestDose(in: substances, fallback: lastUpdated)
            let end = LiveActivitySummary.latestEnd(in: substances, fallback: lastUpdated)
            let completed = substances.isEmpty || (substances.map(\.endDate).max() ?? .distantPast) <= now
            return WatchStackSnapshot(
                currentPhase: completed ? nil : LiveActivitySummary.currentPhase(in: substances, asOf: now),
                nextTransition: completed ? nil : LiveActivitySummary.nextTransition(in: substances, asOf: now),
                sessionSpan: start ..< max(start, end),
                isCompleted: completed,
            )
        }
    }

    /// Earliest dose timestamp across `substances`, or `fallback` when empty.
    static func earliestDose(in substances: [ActiveSubstanceState], fallback: Date) -> Date {
        substances.map(\.doseTimestamp).min() ?? fallback
    }

    /// Latest projected session end across `substances`, or `fallback + 1h` when empty.
    static func latestEnd(in substances: [ActiveSubstanceState], fallback: Date) -> Date {
        substances.map(\.endDate).max() ?? fallback.addingTimeInterval(3_600)
    }

    /// The soonest upcoming phase boundary across `substances` after `now`,
    /// or `nil` once every substance has run its course.
    static func nextTransition(
        in substances: [ActiveSubstanceState],
        asOf now: Date = .now,
    ) -> Transition? {
        var next: Transition?
        for sub in substances {
            var boundaries: [(Phase, Double)] = [
                (.comeup, sub.onsetEndMinutes),
                (.peak, sub.comeupEndMinutes),
                (.offset, sub.peakEndMinutes),
            ]
            if sub.afterglowEndMinutes != nil {
                boundaries.append((.afterglow, sub.offsetEndMinutes))
            }
            boundaries.append((.ended, sub.totalMinutes))

            var previous = sub.doseTimestamp
            for (phase, minutes) in boundaries {
                let date = sub.doseTimestamp.addingTimeInterval(minutes * 60)
                defer { previous = date }
                guard date > now else { continue }
                if next == nil || date < next!.date {
                    next = Transition(phase: phase, start: previous, date: date, tint: sub.tint)
                }
            }
        }
        return next
    }

    /// The single most salient active phase across `substances` at `now`.
    ///
    /// When multiple substances overlap, an active crest or rise outranks an
    /// earlier substance already winding down (`peak > comeup > onset > offset > afterglow`),
    /// with ties broken by the most recently dosed substance. Returns `nil` once
    /// every substance has ended.
    static func currentPhase(
        in substances: [ActiveSubstanceState],
        asOf now: Date = .now,
    ) -> CurrentPhase? {
        let running = substances.filter { $0.doseTimestamp <= now && $0.endDate > now }
        let candidates = running.isEmpty ? substances.filter { $0.endDate > now } : running
        guard !candidates.isEmpty else { return nil }

        let ranked: [(sub: ActiveSubstanceState, phase: DosePhase)] = candidates.map { sub in
            let elapsed = max(0, now.timeIntervalSince(sub.doseTimestamp) / 60)
            return (sub, DosePhase.at(sub, elapsedMinutes: elapsed))
        }
        let best = ranked.max { lhs, rhs in
            let lhsRank = phaseSalience(lhs.phase)
            let rhsRank = phaseSalience(rhs.phase)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.sub.doseTimestamp != rhs.sub.doseTimestamp {
                return lhs.sub.doseTimestamp < rhs.sub.doseTimestamp
            }
            return lhs.sub.substanceName > rhs.sub.substanceName
        }
        guard let best else { return nil }
        return CurrentPhase(phase: best.phase, tint: best.sub.tint)
    }

    private static func phaseSalience(_ phase: DosePhase) -> Int {
        switch phase {
        case .peak: 5
        case .comeup: 4
        case .onset: 3
        case .offset: 2
        case .afterglow: 1
        }
    }
}
