import Foundation
import Observation
import SwiftUI

/// What Piru's menu bar item shows: the glyph of the phase the session is in
/// and the time to its next phase change, or one neutral glyph.
///
/// Never a substance name: the menu bar is in view of anyone at the screen.
struct MenuBarFace: Equatable {
    let symbol: String
    /// The phase the glyph stands for; `nil` on the neutral face.
    let phase: DosePhase?
    /// Time to the next phase change, as "1h 40m".
    let countdown: String?
    /// The moment ``countdown`` or ``phase`` next reads differently.
    let changesAt: Date?

    /// Piru with nothing to say: locked, details hidden, or nothing active.
    static let neutral = MenuBarFace(symbol: Glyph.neutral, phase: nil, countdown: nil, changesAt: nil)

    private enum Glyph {
        /// The mark that stands for Piru wherever a journal stays out of view,
        /// as on a widget with Hide Details on.
        static let neutral = "pill"
    }

    /// The face for `substances` at `now`. Phase and time show only when the
    /// journal is open and unlocked and details may show outside Piru.
    static func make(
        substances: [ActiveSubstanceState],
        now: Date,
        isLocked: Bool,
        hidesDetails: Bool,
        journalReadable: Bool,
    ) -> MenuBarFace {
        guard journalReadable, !isLocked, !hidesDetails,
              let current = LiveActivitySummary.currentPhase(in: substances, asOf: now)
        else { return .neutral }
        guard let next = LiveActivitySummary.nextTransition(in: substances, asOf: now) else {
            return MenuBarFace(symbol: DosePhaseGlyph.current(current.phase), phase: current.phase, countdown: nil, changesAt: nil)
        }
        let minutes = wholeMinutes(until: next.date, from: now)
        return MenuBarFace(
            symbol: DosePhaseGlyph.current(current.phase),
            phase: current.phase,
            countdown: countdown(minutes: minutes),
            // The text steps down when the remainder crosses a whole minute,
            // and the last step is the phase change itself.
            changesAt: next.date.addingTimeInterval(-Double(minutes - 1) * 60),
        )
    }

    /// The whole minutes left until `date`, counting a part minute as one, so
    /// the countdown reads "1m" until the change and never "0m".
    static func wholeMinutes(until date: Date, from now: Date) -> Int {
        max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
    }

    /// "1h 40m", "2h", "5m".
    static func countdown(minutes: Int) -> String {
        TimeInterval(minutes * 60).durationHM
    }

    /// What VoiceOver reads for the item.
    var accessibilityLabel: String {
        let piru = "Piru"
        guard let phase else { return piru }
        let phaseName = String(localized: phase.name)
        guard let countdown else { return "\(piru), \(phaseName)" }
        let next = String(localized: "next phase in \(countdown)", comment: "Menu bar item, read by VoiceOver: the time until the session's next phase change, as \"1h 40m\"")
        return "\(piru), \(phaseName), \(next)"
    }
}

/// Keeps the menu bar item's face current: recomputed when the session, the
/// lock or Hide Details changes, and at each moment the countdown steps.
@Observable
@MainActor
final class MenuBarModel {
    static let shared = MenuBarModel()

    private(set) var face: MenuBarFace = .neutral

    /// The time the face is read at, moved on when the face says it steps:
    /// time is one more thing the face observes.
    private var clock = DebugClock.now

    @ObservationIgnored private var observing: Task<Void, Never>?
    @ObservationIgnored private var nextTick: Task<Void, Never>?

    private enum Timing {
        /// How often a face with no countdown is read again, so a session that
        /// starts or ends with nothing observed changing still shows.
        static let idleRefresh: TimeInterval = 60
    }

    private init() {}

    /// Start keeping the face current. Called while the item is in the menu bar.
    func start() {
        guard observing == nil else { return }
        observing = Task(name: "Menu bar face") {
            await SubstanceStore.shared.ensureAllLoaded()
            let faces = Observations { Self.currentFace(at: self.clock) }
            for await face in faces {
                if face != self.face { self.face = face }
                self.tick(at: face.changesAt ?? DebugClock.now.addingTimeInterval(Timing.idleRefresh))
            }
        }
    }

    /// Stop, back to the neutral face. Called when the item leaves the menu bar.
    func stop() {
        observing?.cancel()
        observing = nil
        nextTick?.cancel()
        nextTick = nil
        face = .neutral
    }

    /// Move ``clock`` on at `date`.
    private func tick(at date: Date) {
        nextTick?.cancel()
        let delay = max(0, date.timeIntervalSince(DebugClock.now))
        nextTick = Task(name: "Menu bar tick") {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            // Lock After may have run out while Piru was in the background,
            // and the menu bar is read without the app on screen.
            AppLockStore.shared.lockIfDue()
            self.clock = DebugClock.now
        }
    }

    /// The journal is open and is the person's own: not the stand-in a
    /// launch puts in place of a store that would not open or is sealed.
    static var journalIsOpen: Bool {
        let launch = StoreLaunchState.shared
        return ProfileDirectory.shared.openedActiveContainer != nil
            && !launch.sealedUntilUnlock && !launch.storeUnavailable
    }

    private static func currentFace(at now: Date) -> MenuBarFace {
        let readable = journalIsOpen
        return MenuBarFace.make(
            substances: readable ? ActiveSessionManager.shared.activeSubstanceStates : [],
            now: now,
            isLocked: AppLockStore.shared.isLocked,
            hidesDetails: PrivacyStore.shared.hidesDetails,
            journalReadable: readable,
        )
    }
}

/// The menu bar item: a glyph, and beside it the countdown when there is one.
struct MenuBarLabel: View {
    @State private var model = MenuBarModel.shared

    var body: some View {
        let face = model.face
        HStack(spacing: Spacing.xs) {
            Image(systemName: face.symbol)
            if let countdown = face.countdown {
                Text(verbatim: countdown)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: face.accessibilityLabel))
    }
}
