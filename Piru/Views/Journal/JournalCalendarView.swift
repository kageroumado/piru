import SwiftData
import SwiftUI
import TipKit

struct JournalCalendarView: View {
    let entries: [DoseEntry]
    /// Settings ▸ Journal ▸ Hidden Classes. A day holding only hidden entries
    /// is not marked: the Journal shows nothing there to jump to.
    let hiddenCategories: Set<SubstanceCategory>
    let onSelectDate: (Date) -> Void

    @State private var selectedMonth: Date = .now

    /// Per-day entry counts keyed by journal day (`DoseEntry.journalDay`, each
    /// dose on the clock of the zone it was logged in),
    /// bucketed once per change to `entries` so each of the ~31 day cells does
    /// an O(1) lookup instead of scanning every entry.
    @State private var dayCounts: [Date: Int] = [:]

    private var calendar: Calendar {
        Calendar.current
    }

    private func rebuildDayCounts() {
        let boundaryHour = Calendar.sessionDayBoundaryHour
        dayCounts = JournalVisibility.visible(entries, hiding: hiddenCategories).reduce(into: [:]) { counts, entry in
            counts[entry.journalDay(in: calendar, boundaryHour: boundaryHour), default: 0] += 1
        }
    }

    var body: some View {
        VStack(spacing: Spacing.xxl) {
            // Month navigation
            HStack {
                Button {
                    if let previous = calendar.date(byAdding: .month, value: -1, to: selectedMonth) {
                        selectedMonth = previous
                    }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel(Text("Previous month"))
                Spacer()
                Text(selectedMonth.formatted(.dateTime.month(.wide).year()))
                    .cardTitle()
                Spacer()
                Button {
                    if let next = calendar.date(byAdding: .month, value: 1, to: selectedMonth) {
                        selectedMonth = next
                    }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .accessibilityLabel(Text("Next month"))
            }
            .padding(.horizontal)

            // Day-of-week header. Rotated to `firstWeekday` so it agrees with the
            // leading-blank math below — see `orderedShortWeekdaySymbols`.
            let weekdays = calendar.orderedShortWeekdaySymbols(locale: AppLanguageRuntime.locale)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: Spacing.md) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, day in
                    Text(day)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Theme.secondaryLabel)
                }

                // Calendar days
                ForEach(daysInMonth()) { item in
                    if item.day == 0 {
                        Color.clear.frame(height: 40)
                    } else if let date = item.date {
                        let count = dayCounts[date, default: 0]
                        Button {
                            onSelectDate(date)
                        } label: {
                            VStack(spacing: Spacing.xxs) {
                                Text("\(item.day)")
                                    .font(.subheadline)
                                    .foregroundStyle(count > 0 ? .primary : Theme.secondaryLabel)
                                    .fontWeight(count > 0 ? .semibold : .regular)
                                if count > 0 {
                                    Circle()
                                        .fill(Theme.accent)
                                        .frame(width: 5, height: 5)
                                } else {
                                    Color.clear.frame(width: 5, height: 5)
                                }
                            }
                            .frame(width: 40, height: 40)
                            .background {
                                if calendar.isDateInToday(date) {
                                    Circle().fill(Theme.accent.opacity(Theme.Opacity.tintActive))
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .accessibilityLabel(dayAccessibilityLabel(for: date))
                        .accessibilityValue(count > 0 ? Text("^[\(count) entry](inflect: true)") : Text(verbatim: ""))
                    }
                }
            }
            .padding(.horizontal)

            Spacer()
        }
        .padding(.top)
        .task(id: DoseLogService.shared.shownRevision) {
            await SubstanceStore.shared.ensureAllLoaded()
            rebuildDayCounts()
        }
    }

    /// "July 15" — plus "Today", the accent halo's only spoken equivalent.
    private func dayAccessibilityLabel(for date: Date) -> Text {
        let name = date.formatted(.dateTime.month(.wide).day())
        return calendar.isDateInToday(date) ? Text("\(name), Today") : Text(verbatim: name)
    }

    private struct CalendarDay: Identifiable, Hashable {
        let id: Int // unique within the grid (slot index); negative for leading placeholders
        let day: Int // 0 = placeholder
        let date: Date? // nil for placeholders
    }

    private func daysInMonth() -> [CalendarDay] {
        let comps = calendar.dateComponents([.year, .month], from: selectedMonth)
        guard let monthStart = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: monthStart) else { return [] }

        let firstWeekday = calendar.component(.weekday, from: monthStart)
        let leadingBlanks = (firstWeekday - calendar.firstWeekday + 7) % 7

        var days: [CalendarDay] = []
        for blank in 0 ..< leadingBlanks {
            days.append(CalendarDay(id: -(blank + 1), day: 0, date: nil))
        }
        for day in range {
            days.append(CalendarDay(id: day, day: day, date: calendar.date(byAdding: .day, value: day - 1, to: monthStart)))
        }
        return days
    }
}
