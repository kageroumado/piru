import SwiftUI

/// The schedule choice offered for a med: a recurring cadence, or as-needed
/// (PRN). The model keeps as-needed as a separate axis from `DoseFrequency`
/// (`isAsNeeded`); the add form and the detail screen fold the two into one
/// picker so the schedule stays one decision.
enum MedScheduleChoice: Hashable {
    case frequency(DoseFrequency)
    case everyNHours
    case asNeeded
}

/// How a scheduled (non-PRN) med specifies its daily timing: zero or more fixed
/// clock times, or a daily administration window with a cutoff ("Take by").
enum MedTimingMode: String, CaseIterable, Hashable, Identifiable {
    case fixedTimes
    case timeWindow

    var id: String {
        rawValue
    }

    static let defaultWindowStartMinutes = 7 * 60
    static let defaultCutoffMinutes = 11 * 60
    static let defaultPreCutoffLeadMinutes = PreCutoffLeadChoice.thirty.rawValue
}

/// Offered lead times for a conditional pre-cutoff reminder.
enum PreCutoffLeadChoice: Int, CaseIterable, Identifiable {
    case fifteen = 15
    case thirty = 30
    case oneHour = 60
    case twoHours = 120

    var id: Int {
        rawValue
    }

    var label: LocalizedStringResource {
        switch self {
        case .fifteen: "15 min"
        case .thirty: "30 min"
        case .oneHour: "1 hour"
        case .twoHours: "2 hours"
        }
    }

    static func nearest(to minutes: Int?) -> PreCutoffLeadChoice {
        guard let minutes else { return .thirty }
        return allCases.min { abs($0.rawValue - minutes) < abs($1.rawValue - minutes) } ?? .thirty
    }
}

/// The Specific Days chips: one toggle per weekday, `selection` holding
/// `Calendar` weekday numbers (1 = Sunday … 7 = Saturday).
struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    private var weekdaySymbols: [(index: Int, short: String, full: String)] {
        var calendar = Calendar.current
        calendar.locale = AppLanguageRuntime.locale
        return (1 ... 7).map { ($0, calendar.shortWeekdaySymbols[$0 - 1], calendar.weekdaySymbols[$0 - 1]) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Days")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: Spacing.sm) {
                ForEach(weekdaySymbols, id: \.index) { day in
                    let isSelected = selection.contains(day.index)
                    Button {
                        if isSelected {
                            selection.remove(day.index)
                        } else {
                            selection.insert(day.index)
                        }
                    } label: {
                        Text(String(day.short.prefix(2)))
                            .font(.caption.weight(.semibold))
                            .selectableChip(isSelected: isSelected)
                    }
                    .buttonStyle(.plain)
                    // Cancels the chip's hit-target frame back to the visible
                    // circle so the row's layout is unchanged.
                    .padding(-5)
                    .accessibilityLabel(day.full)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}
