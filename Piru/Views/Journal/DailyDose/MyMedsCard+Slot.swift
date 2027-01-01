import Foundation
import SwiftData

// Today's checkable slots, derived by ``MyMedsModel/slots(items:occurrences:entries:)``
// and read by the card, the quick-log manifest and the watch.
extension MyMedsCard {
    /// What today's occurrence row records for a slot.
    enum SlotState {
        case pending
        case taken
        case skipped
    }

    /// One checkable dose slot: a due med × one of its reminder times (or a
    /// single "anytime" slot). Earliest slots absorb today's matched doses
    /// first.
    ///
    /// Holds a ``DailyMedSnapshot`` and the med's row identity, never the
    /// `@Model`: the card keeps tapped slots across its interaction sheet, and
    /// logging re-resolves the live med from the card's `@Query` by
    /// ``itemID`` — a med deleted meanwhile is skipped instead of read.
    struct MedSlot: Identifiable {
        let med: DailyMedSnapshot
        let itemID: PersistentIdentifier
        let time: Int?
        let index: Int
        let state: SlotState
        /// The `DoseEntry.id` that ticked this slot, when it is taken — the
        /// dose an untick removes.
        var satisfyingEntryID: UUID?
        /// The ``RoutineOccurrenceService/slotKey(substance:substanceUID:route:slotMinutes:)``
        /// identifying this slot's occurrence for Skip Today / Undo Skip.
        var slotKey = ""
        /// Daily-window bounds when the med uses a cutoff window rather than fixed times.
        var windowStartMinutes: Int?
        var cutoffMinutes: Int?
        /// Exact due timestamp for an hourly/shifting-interval slot.
        var dueDate: Date?
        /// Whether logging this slot shifts subsequent due times from the logged timestamp.
        var isShiftingInterval = false

        /// How long after its time a slot stays plainly due. Past this, a tap
        /// asks whether the dose was taken at the slot's time or just now.
        static let lateAfterMinutes = 60

        var hasDailyWindow: Bool {
            cutoffMinutes != nil
        }

        var taken: Bool {
            state == .taken
        }

        var id: String {
            med.substance + String(med.sortOrder) + "#" + String(index)
        }

        var isDueNow: Bool {
            isDue(at: .now)
        }

        /// Pending, and more than ``lateAfterMinutes`` past its time.
        var isLate: Bool {
            isLate(at: Self.nowMinutes)
        }

        /// Exact instant check for `dueDate`-backed interval slots, falling back
        /// to `nowMinutes` for clock-based and window slots.
        func isDue(
            at now: Date,
            calendar: Calendar = .current,
            boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        ) -> Bool {
            guard state == .pending else { return false }
            if let dueDate {
                return dueDate <= now
            }
            let nowMinutes = calendar.journalMinutes(for: now, loggedIn: nil, boundaryHour: boundaryHour)
            return isDue(at: nowMinutes, boundaryHour: boundaryHour)
        }

        /// Pending and strictly past the daily window's cutoff time.
        var isWindowMissedNow: Bool {
            isWindowMissed(at: Self.nowMinutes)
        }

        /// Current phase of a daily-window slot at `nowMinutes`, or `nil` for fixed/anytime slots.
        func windowPhase(
            at nowMinutes: Int,
            boundaryHour: Int = Calendar.sessionDayBoundaryHour,
        ) -> MedSchedule.DailyWindowPhase? {
            guard let cutoffMinutes else { return nil }
            return MedSchedule.windowPhase(
                windowStartMinutes: windowStartMinutes,
                cutoffMinutes: cutoffMinutes,
                nowMinutes: nowMinutes,
                boundaryHour: boundaryHour,
            )
        }

        /// ``isDueNow`` at `nowMinutes` on the journal-day clock.
        func isDue(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
            guard state == .pending else { return false }
            if let phase = windowPhase(at: nowMinutes, boundaryHour: boundaryHour) {
                if case .open = phase { return true }
                return false
            }
            guard let time else { return true }
            return Calendar.journalMinutes(ofSlot: time, boundaryHour: boundaryHour) <= nowMinutes
        }

        /// Whether this daily-window slot has passed its cutoff unlogged at `nowMinutes`.
        func isWindowMissed(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
            guard state == .pending, let phase = windowPhase(at: nowMinutes, boundaryHour: boundaryHour) else { return false }
            if case .missed = phase { return true }
            return false
        }

        /// Trailing status/time text for a daily-window slot at `nowMinutes`.
        func windowStatusText(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> String? {
            guard let cutoffMinutes else { return nil }
            if state == .pending, let phase = windowPhase(at: nowMinutes, boundaryHour: boundaryHour) {
                switch phase {
                case let .upcoming(opensAt):
                    return String(localized: "Window opens at \(ClockTime.text(opensAt))")
                case let .open(cutoff), let .missed(cutoff):
                    return String(localized: "Take by \(ClockTime.text(cutoff))")
                }
            }
            return String(localized: "Take by \(ClockTime.text(cutoffMinutes))")
        }

        /// ``isLate`` at `nowMinutes` on the journal-day clock. An anytime or
        /// daily-window slot is never late (daily-window meds stay 1-tap loggable).
        func isLate(at nowMinutes: Int, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Bool {
            guard state == .pending, !hasDailyWindow, let time else { return false }
            return Calendar.journalMinutes(ofSlot: time, boundaryHour: boundaryHour) + Self.lateAfterMinutes < nowMinutes
        }

        /// Now, on the journal-day clock (minutes from the midnight that opens
        /// today's journal day; past 1440 after midnight).
        static var nowMinutes: Int {
            Calendar.current.journalMinutes(for: .now, loggedIn: nil)
        }
    }
}
