import SwiftUI

// MARK: - Unified Expandable Week / Month Picker

/// Single date selector for ``AdherenceView``: shows a 7-day week strip by
/// default and expands in place into the full month calendar when the user taps
/// the month button. Every non-future day — including pre-start days — is
/// selectable and drives the live checklist directly beneath it.
struct AdherenceDatePickerCard: View {
    @Bindable var model: AdherenceModel

    @State private var showMonthPicker = false
    @AppStorage(AdherenceCalculator.splitsDayKey) private var splitsDay = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.xs), count: 7)

    private var calendar: Calendar { model.calendar }

    private var today: Date {
        calendar.journalDay(for: .now)
    }

    private var weekDays: [Date] {
        AdherenceModel.weekDays(containing: model.weekAnchor, calendar: calendar)
    }

    private var headerMonthDate: Date {
        model.monthExpanded ? model.displayedMonth : (weekDays.last ?? model.weekAnchor)
    }

    private var showingTodayContext: Bool {
        if model.selectedDay != today { return false }
        if model.monthExpanded {
            return calendar.isDate(model.displayedMonth, equalTo: today, toGranularity: .month)
        }
        return weekDays.contains(today)
    }

    private var canStepNext: Bool {
        if model.monthExpanded {
            return !calendar.isDate(model.displayedMonth, equalTo: today, toGranularity: .month)
                && AdherenceModel.startOfMonth(for: model.displayedMonth, calendar: calendar) < AdherenceModel.startOfMonth(for: today, calendar: calendar)
        }
        return !weekDays.contains(today) && (weekDays.last ?? today) < today
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            AdherencePickerHeader(
                monthDate: headerMonthDate,
                monthExpanded: model.monthExpanded,
                showsTodayButton: !showingTodayContext,
                canStepNext: canStepNext,
                onToggleExpanded: { withAnimation(.snappy) { model.toggleMonthExpanded() } },
                onPickMonth: { showMonthPicker = true },
                onJumpToday: { withAnimation(.snappy) { model.selectDay(today) } },
                onStepPeriod: { delta in withAnimation(.snappy) { model.stepPeriod(by: delta) } },
            )

            AdherenceWeekdayHeader(columns: columns, calendar: calendar)

            if model.monthExpanded {
                AdherenceMonthGrid(
                    columns: columns,
                    displayedMonth: model.displayedMonth,
                    selectedDay: model.selectedDay,
                    today: today,
                    adherenceByDay: model.adherenceByDay,
                    splitsDay: splitsDay,
                    calendar: calendar,
                    onSelectDay: { day in withAnimation(.snappy) { model.selectDay(day) } },
                )
                AdherenceCalendarLegend(splitsDay: splitsDay)
            } else {
                AdherenceWeekStrip(
                    columns: columns,
                    days: weekDays,
                    selectedDay: model.selectedDay,
                    today: today,
                    adherenceByDay: model.adherenceByDay,
                    splitsDay: splitsDay,
                    calendar: calendar,
                    onSelectDay: { day in withAnimation(.snappy) { model.selectDay(day) } },
                )
            }
        }
        .padding(14)
        .themeCard()
        .sheet(isPresented: $showMonthPicker) {
            AdherenceMonthPicker(displayedMonth: $model.displayedMonth, calendar: calendar) { pickedMonth in
                model.weekAnchor = pickedMonth
                model.monthExpanded = true
            }
            .presentationDetents([.medium])
            .presentationBackground(.regularMaterial)
        }
    }
}

// MARK: - Picker Header

private struct AdherencePickerHeader: View {
    let monthDate: Date
    let monthExpanded: Bool
    let showsTodayButton: Bool
    let canStepNext: Bool
    let onToggleExpanded: () -> Void
    let onPickMonth: () -> Void
    let onJumpToday: () -> Void
    let onStepPeriod: (Int) -> Void

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Button(action: onToggleExpanded) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "calendar")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(monthDate.formatted(.dateTime.month(.abbreviated).year()))
                        .font(.piru(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                    Image(systemName: monthExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Spacing.lg)
                .frame(minHeight: 36)
                .background(Color.platformSecondarySystemFill, in: skinChipShape())
                .minimumHitTarget()
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Select Month…", systemImage: "calendar", action: onPickMonth)
            }
            .accessibilityLabel(Text(monthDate.formatted(.dateTime.month(.wide).year())))
            .accessibilityHint(
                monthExpanded
                    ? Text("Collapses to week strip")
                    : Text("Expands to full month calendar"),
            )

            Spacer(minLength: Spacing.xs)

            if showsTodayButton {
                Button(action: onJumpToday) {
                    Text("Today")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, Spacing.md)
                        .frame(minHeight: 36)
                        .minimumHitTarget()
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 2) {
                Button { onStepPeriod(-1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .minimumHitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(monthExpanded ? Text("Previous Month") : Text("Previous Week"))

                Button { onStepPeriod(1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(canStepNext ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.tertiaryLabel))
                        .frame(width: 36, height: 36)
                        .minimumHitTarget()
                }
                .buttonStyle(.plain)
                .disabled(!canStepNext)
                .accessibilityLabel(monthExpanded ? Text("Next Month") : Text("Next Week"))
            }
        }
    }
}

// MARK: - Weekday Header

private struct AdherenceWeekdayHeader: View {
    let columns: [GridItem]
    let calendar: Calendar

    var body: some View {
        LazyVGrid(columns: columns, spacing: Spacing.xs) {
            ForEach(Array(calendar.orderedShortWeekdaySymbols(locale: AppLanguageRuntime.locale).enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Week Strip & Month Grid

private struct AdherenceWeekStrip: View {
    let columns: [GridItem]
    let days: [Date]
    let selectedDay: Date
    let today: Date
    let adherenceByDay: [Date: DayAdherence]
    let splitsDay: Bool
    let calendar: Calendar
    let onSelectDay: (Date) -> Void

    var body: some View {
        LazyVGrid(columns: columns, spacing: Spacing.xs) {
            ForEach(days, id: \.self) { dayStart in
                dayCell(for: dayStart)
            }
        }
    }

    @ViewBuilder
    private func dayCell(for dayStart: Date) -> some View {
        let isFuture = dayStart > today
        let isToday = dayStart == today
        let isSelected = dayStart == selectedDay
        let adherence = adherenceByDay[dayStart]
        AdherenceCalendarCell(
            date: dayStart,
            day: calendar.component(.day, from: dayStart),
            status: isFuture ? .noData : (adherence?.status ?? .noData),
            isToday: isToday,
            isSelected: isSelected,
            isFuture: isFuture,
            halves: isFuture || !splitsDay ? nil : adherence?.halves,
            onSelect: { onSelectDay(dayStart) },
        )
    }
}

private struct AdherenceMonthGrid: View {
    let columns: [GridItem]
    let displayedMonth: Date
    let selectedDay: Date
    let today: Date
    let adherenceByDay: [Date: DayAdherence]
    let splitsDay: Bool
    let calendar: Calendar
    let onSelectDay: (Date) -> Void

    var body: some View {
        let slots = monthSlots()
        LazyVGrid(columns: columns, spacing: Spacing.xs) {
            ForEach(slots) { slot in
                if let dayStart = slot.date {
                    let isFuture = dayStart > today
                    let isToday = dayStart == today
                    let isSelected = dayStart == selectedDay
                    let adherence = adherenceByDay[dayStart]
                    AdherenceCalendarCell(
                        date: dayStart,
                        day: calendar.component(.day, from: dayStart),
                        status: isFuture ? .noData : (adherence?.status ?? .noData),
                        isToday: isToday,
                        isSelected: isSelected,
                        isFuture: isFuture,
                        halves: isFuture || !splitsDay ? nil : adherence?.halves,
                        onSelect: { onSelectDay(dayStart) },
                    )
                } else {
                    Color.clear
                        .frame(height: 46)
                }
            }
        }
    }

    private struct MonthSlot: Identifiable {
        let id: String
        let date: Date?
    }

    private func monthSlots() -> [MonthSlot] {
        let start = AdherenceModel.startOfMonth(for: displayedMonth, calendar: calendar)
        guard let range = calendar.range(of: .day, in: .month, for: start) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: start) - calendar.firstWeekday
        let leadingBlanks = (firstWeekday + 7) % 7

        var slots: [MonthSlot] = (0 ..< leadingBlanks).map { MonthSlot(id: "blank-\($0)", date: nil) }
        for dayOffset in range {
            if let date = calendar.date(byAdding: .day, value: dayOffset - 1, to: start) {
                let dayStart = calendar.startOfDay(for: date)
                slots.append(MonthSlot(id: "day-\(dayOffset)", date: dayStart))
            }
        }
        return slots
    }
}

// MARK: - Calendar Cell

/// One day tile shared by the week strip and expanded month grid: day number
/// above a compact adherence glyph (filled disc, AM/PM split disc, hollow ring,
/// or subtle pre-start dot). Uses ``skinProminentFill(in:)`` when selected so
/// every skin keeps legible foreground/background contrast.
struct AdherenceCalendarCell: View {
    let date: Date
    let day: Int
    let status: AdherenceStatus
    let isToday: Bool
    let isSelected: Bool
    let isFuture: Bool
    var halves: DayAdherence.Halves?
    let onSelect: () -> Void

    @ScaledMetric(relativeTo: .footnote) private var cellHeight: CGFloat = 46

    /// Past accessibility1 a two-digit number no longer fits a seventh of the
    /// card width; the selected-day checklist right below scales without cap.
    private static let maximumTypeSize = DynamicTypeSize.accessibility1

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous)
        Group {
            if isFuture {
                cellContent
                    .foregroundStyle(Theme.tertiaryLabel)
            } else if isSelected {
                Button(action: onSelect) {
                    cellContent
                        .skinProminentFill(in: shape)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onSelect) {
                    cellContent
                        .foregroundStyle(.primary)
                        .background(
                            isToday ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.clear),
                            in: shape,
                        )
                        .overlay {
                            if isToday {
                                shape.stroke(Theme.accent, lineWidth: 1.5)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .dynamicTypeSize(...Self.maximumTypeSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(date.formatted(.dateTime.weekday(.wide).month(.wide).day())))
        .accessibilityValue(isFuture ? Text("Upcoming") : Text(statusDescription))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var cellContent: some View {
        VStack(spacing: 4) {
            Text(verbatim: "\(day)")
                .font(.piru(.subheadline, design: .rounded, weight: isSelected || isToday ? .bold : .semibold))
                .monospacedDigit()
            statusGlyph
                .frame(width: 10, height: 10)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: cellHeight)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var statusGlyph: some View {
        if isFuture {
            Color.clear
        } else if status == .noData {
            Circle()
                .fill(isSelected ? SkinStore.shared.current.onAccent.opacity(0.6) : Color.platformTertiaryLabel.opacity(0.55))
                .frame(width: 4, height: 4)
        } else if let halves, !isSelected, status == .partial {
            ZStack {
                HalfDisc(side: .leading).fill(Self.halfFill(for: halves.morning))
                HalfDisc(side: .trailing).fill(Self.halfFill(for: halves.evening))
            }
        } else {
            switch status {
            case .complete:
                Circle()
                    .fill(isSelected ? SkinStore.shared.current.onAccent : Color.successAccent)
                    .frame(width: 8, height: 8)
            case .partial:
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 9))
                    .foregroundStyle(isSelected ? SkinStore.shared.current.onAccent : Color.successAccent)
                    .accessibilityHidden(true)
            case .missed:
                Circle()
                    .stroke(
                        isSelected ? SkinStore.shared.current.onAccent.opacity(0.85) : Theme.secondaryLabel.opacity(0.6),
                        lineWidth: 1.5,
                    )
                    .frame(width: 8, height: 8)
            case .noData:
                Color.clear
            }
        }
    }

    private var statusDescription: LocalizedStringResource {
        if let description = halves?.mismatchDescription {
            return description
        }
        switch status {
        case .complete: return "All taken"
        case .partial: return "Partially taken"
        case .missed: return "All missed"
        case .noData: return "Nothing due"
        }
    }

    private static func halfFill(for status: AdherenceStatus) -> Color {
        switch status {
        case .complete: Color.successAccent
        case .partial: Color.successAccent.opacity(0.45)
        case .missed: Color.platformTertiaryLabel.opacity(0.45)
        case .noData: Color.platformTertiarySystemFill
        }
    }
}

/// One half of the day's disc, cut vertically. Two of these fill the same
/// square, so the seam lands dead center and the halves never drift apart.
nonisolated struct HalfDisc: Shape {
    enum Side {
        case leading
        case trailing
    }

    let side: Side

    func path(in rect: CGRect) -> Path {
        let diameter = min(rect.width, rect.height)
        let circle = CGRect(
            x: rect.midX - diameter / 2,
            y: rect.midY - diameter / 2,
            width: diameter,
            height: diameter,
        )
        let half = CGRect(
            x: side == .leading ? circle.minX : circle.midX,
            y: circle.minY,
            width: diameter / 2,
            height: diameter,
        )
        return Path(ellipseIn: circle).intersection(Path(half))
    }
}

// MARK: - Month Legend

private struct AdherenceCalendarLegend: View {
    let splitsDay: Bool

    var body: some View {
        HStack(spacing: Spacing.lg) {
            legendItem(label: "All taken") {
                Circle()
                    .fill(Color.successAccent)
                    .frame(width: 8, height: 8)
            }
            if splitsDay {
                legendItem(label: "AM/PM") {
                    ZStack {
                        HalfDisc(side: .leading).fill(Color.successAccent)
                        HalfDisc(side: .trailing).fill(Color.platformTertiaryLabel.opacity(0.45))
                    }
                    .frame(width: 9, height: 9)
                }
            }
            legendItem(label: "Missed") {
                Circle()
                    .stroke(Theme.secondaryLabel.opacity(0.6), lineWidth: 1.5)
                    .frame(width: 8, height: 8)
            }
            legendItem(label: "Pre-start") {
                Circle()
                    .fill(Color.platformTertiaryLabel.opacity(0.55))
                    .frame(width: 4, height: 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.sm)
        .overlay(alignment: .top) { Divider() }
        .accessibilityHidden(true)
    }

    private func legendItem(label: LocalizedStringKey, @ViewBuilder glyph: () -> some View) -> some View {
        HStack(spacing: Spacing.xs) {
            glyph()
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(1)
        }
    }
}

// MARK: - Month Picker Sheet

struct AdherenceMonthPicker: View {
    @Binding var displayedMonth: Date
    let calendar: Calendar
    let onPicked: (Date) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var pickerYear: Int
    private let monthColumns = Array(repeating: GridItem(.flexible(), spacing: Spacing.md), count: 3)

    init(displayedMonth: Binding<Date>, calendar: Calendar, onPicked: @escaping (Date) -> Void = { _ in }) {
        _displayedMonth = displayedMonth
        self.calendar = calendar
        self.onPicked = onPicked
        _pickerYear = State(initialValue: calendar.component(.year, from: displayedMonth.wrappedValue))
    }

    private var currentYear: Int {
        calendar.component(.year, from: Date.now)
    }

    private var currentMonth: Int {
        calendar.component(.month, from: Date.now)
    }

    private var selectedMonth: Int {
        calendar.component(.month, from: displayedMonth)
    }

    private var selectedYear: Int {
        calendar.component(.year, from: displayedMonth)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                HStack {
                    Button {
                        withAnimation(.snappy) { pickerYear -= 1 }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(Text("Previous Year"))
                    Spacer()
                    Text(verbatim: "\(pickerYear)")
                        .font(.piru(.title3, weight: .bold))
                    Spacer()
                    Button {
                        withAnimation(.snappy) { pickerYear += 1 }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(Text("Next Year"))
                    .disabled(pickerYear >= currentYear)
                }
                .padding(.horizontal)

                LazyVGrid(columns: monthColumns, spacing: Spacing.lg) {
                    ForEach(1 ... 12, id: \.self) { month in
                        let isFuture = pickerYear > currentYear || (pickerYear == currentYear && month > currentMonth)
                        let isSelected = pickerYear == selectedYear && month == selectedMonth
                        Button {
                            select(month: month)
                        } label: {
                            Text(calendar.monthSymbols[month - 1])
                                .font(.subheadline.weight(isSelected ? .bold : .regular))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Spacing.xl)
                                .background(
                                    isSelected ? Theme.accent.opacity(Theme.Opacity.tint) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner),
                                )
                                .foregroundStyle(
                                    isFuture
                                        ? AnyShapeStyle(Theme.secondaryLabel.legibleOpacity(Theme.Opacity.muted))
                                        : AnyShapeStyle(isSelected ? Theme.accent : .primary),
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isFuture)
                    }
                }
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, Spacing.md)
            .navigationTitle("Select Month")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                }
            }
        }
    }

    private func select(month: Int) {
        var comps = DateComponents()
        comps.year = pickerYear
        comps.month = month
        comps.day = 1
        if let date = calendar.date(from: comps) {
            withAnimation(.snappy) {
                displayedMonth = date
                onPicked(date)
            }
        }
        dismiss()
    }
}
