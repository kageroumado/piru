import SwiftUI

/// How often the med repeats and when: the cadence picker, its interval or
/// days, and the times or the window a due day is kept by.
struct MedScheduleSection: View {
    @Bindable var item: DailyDoseItem

    var body: some View {
        Section {
            Picker("Repeats", selection: scheduleBinding) {
                Text(DoseFrequency.daily.displayName).tag(MedScheduleChoice.frequency(.daily))
                Text("Every N hours").tag(MedScheduleChoice.everyNHours)
                ForEach(DoseFrequency.allCases.filter { $0 != .daily }) { freq in
                    Text(freq.displayName).tag(MedScheduleChoice.frequency(freq))
                }
                Text("As needed").tag(MedScheduleChoice.asNeeded)
            }

            if item.isAsNeeded {
                Stepper(value: dailyLimit, in: 0 ... 12) {
                    if let limit = item.maxPerDay {
                        Text("Up to \(limit)× daily")
                    } else {
                        Text("No daily limit entered")
                    }
                }
            } else if item.isHourlyInterval {
                Stepper(value: intervalHoursBinding, in: DailyDoseItem.intervalHoursRange) {
                    Text("Every \(item.intervalHours ?? DailyDoseItem.defaultIntervalHours) hours")
                }
                ReliableToggle("Shift next dose from last taken", isOn: $item.shiftsFromLastDose, accessibilityID: "medDetail.shiftsFromLastDose")
                ReliableToggle("Starting Time", isOn: hasHourlyStartBinding, accessibilityID: "medDetail.hasHourlyStartTime")
                if !item.reminderTimesMinutes.isEmpty {
                    DatePicker("First dose", selection: hourlyStartBinding, displayedComponents: .hourAndMinute)
                        .accessibilityLabel("First dose")
                        .accessibilityIdentifier("medForm.hourlyStart")
                }
            } else {
                if item.frequency == .specificDays {
                    WeekdayPicker(selection: weekdays)
                } else if item.frequency.countsFromStartDate {
                    if item.frequency == .everyNDays {
                        Stepper(value: $item.frequencyIntervalDays, in: DoseFrequency.intervalRange) {
                            Text("Every \(item.frequencyIntervalDays) days")
                        }
                    }
                    DatePicker("Starting from", selection: startDateBinding, displayedComponents: .date)
                        .accessibilityLabel("Starting from")
                        .accessibilityIdentifier("medForm.startDate")
                }

                if item.supportsShiftingInterval {
                    ReliableToggle("Shift next dose from last taken", isOn: $item.shiftsFromLastDose, accessibilityID: "medDetail.shiftsFromLastDose")
                }

                Picker("Timing", selection: timingModeBinding) {
                    Text("Fixed Times").tag(MedTimingMode.fixedTimes)
                    Text("Time Window").tag(MedTimingMode.timeWindow)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if item.hasDailyWindow {
                    MedWindowRows(item: item)
                } else {
                    MedTimeRows(item: item)
                }
            }
        } header: {
            Text("Schedule")
        } footer: {
            MedScheduleFooter(item: item)
        }
        .listRowBackground(CardBackground())
    }

    /// The model stores the days as an array; the picker edits them as a set.
    private var weekdays: Binding<Set<Int>> {
        Binding(
            get: { Set(item.frequencyDays) },
            set: { item.frequencyDays = Array($0) },
        )
    }

    private var intervalHoursBinding: Binding<Int> {
        Binding(
            get: { item.intervalHours ?? DailyDoseItem.defaultIntervalHours },
            set: { item.intervalHours = $0 },
        )
    }

    private var hasHourlyStartBinding: Binding<Bool> {
        Binding(
            get: { !item.reminderTimesMinutes.isEmpty },
            set: { enabled in
                withAnimation(.snappy) {
                    item.reminderTimesMinutes = enabled ? [8 * 60] : []
                }
            },
        )
    }

    private var hourlyStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(item.reminderTimesMinutes.first ?? (8 * 60)) },
            set: { item.reminderTimesMinutes = [ClockTime.minutes(of: $0)] },
        )
    }

    private var timingModeBinding: Binding<MedTimingMode> {
        Binding(
            get: { item.hasDailyWindow ? .timeWindow : .fixedTimes },
            set: { mode in
                withAnimation(.snappy) {
                    switch mode {
                    case .fixedTimes:
                        item.windowStartMinutes = nil
                        item.cutoffMinutes = nil
                        item.preCutoffReminderMinutes = nil
                    case .timeWindow:
                        item.reminderTimesMinutes = []
                        if item.cutoffMinutes == nil {
                            item.cutoffMinutes = MedTimingMode.defaultCutoffMinutes
                        }
                        if item.remind, item.preCutoffReminderMinutes == nil {
                            item.preCutoffReminderMinutes = MedTimingMode.defaultPreCutoffLeadMinutes
                        }
                    }
                }
            },
        )
    }

    private var scheduleBinding: Binding<MedScheduleChoice> {
        Binding(
            get: {
                if item.isAsNeeded { return .asNeeded }
                if item.isHourlyInterval { return .everyNHours }
                return .frequency(item.frequency)
            },
            set: { choice in
                switch choice {
                case .asNeeded:
                    item.isAsNeeded = true
                    item.intervalHours = nil
                    item.shiftsFromLastDose = false
                    item.windowStartMinutes = nil
                    item.cutoffMinutes = nil
                    item.preCutoffReminderMinutes = nil
                case .everyNHours:
                    item.isAsNeeded = false
                    item.frequency = .daily
                    item.intervalHours = item.intervalHours ?? DailyDoseItem.defaultIntervalHours
                    item.windowStartMinutes = nil
                    item.cutoffMinutes = nil
                    item.preCutoffReminderMinutes = nil
                    if item.reminderTimesMinutes.count > 1, let first = item.reminderTimesMinutes.min() {
                        item.reminderTimesMinutes = [first]
                    }
                    let today = Calendar.current.journalDay(for: .now)
                    if item.startDate > today { item.startDate = today }
                case let .frequency(freq):
                    // The first cadence that counts from a start date counts
                    // from today, never from the day the med was saved. A
                    // daily or weekday schedule hides its start date, so one
                    // still ahead comes back to today rather than hiding the
                    // med until then.
                    let countedFromStart = !item.isAsNeeded && !item.isHourlyInterval && item.frequency.countsFromStartDate
                    item.isAsNeeded = false
                    item.intervalHours = nil
                    item.frequency = freq
                    if !item.supportsShiftingInterval {
                        item.shiftsFromLastDose = false
                    }
                    let today = Calendar.current.journalDay(for: .now)
                    if freq.countsFromStartDate {
                        if !countedFromStart || item.startDate == .distantPast { item.startDate = today }
                    } else if item.startDate > today {
                        item.startDate = today
                    }
                }
            },
        )
    }

    private var startDateBinding: Binding<Date> {
        Binding(
            get: { item.startDate == .distantPast ? Calendar.current.journalDay(for: .now) : item.startDate },
            set: { item.startDate = $0 },
        )
    }

    /// Stepper binding where 0 renders as "No daily limit entered" (`maxPerDay == nil`).
    private var dailyLimit: Binding<Int> {
        Binding(
            get: { item.maxPerDay ?? 0 },
            set: { item.maxPerDay = $0 == 0 ? nil : $0 },
        )
    }
}

/// One row per reminder time, then the button that adds one.
struct MedTimeRows: View {
    @Bindable var item: DailyDoseItem

    var body: some View {
        // Each row carries its own value: Cancel can restore a shorter list
        // while a row for a removed index is still being rendered.
        ForEach(Array(item.reminderTimesMinutes.enumerated()), id: \.offset) { index, minutes in
            DatePicker(
                selection: timeBinding(at: index),
                displayedComponents: .hourAndMinute,
            ) {
                Text(MedTimeGroup.group(forMinutes: minutes).label)
            }
            // Deletes the row's own time, never an offset: on Android the
            // swipe can report a delete twice, and a second offset into
            // the shortened list removes the next time or traps.
            .swipeActions(edge: .trailing) {
                Button("Delete", role: .destructive) {
                    withAnimation(.snappy) { item.reminderTimesMinutes.removeAll { $0 == minutes } }
                }
            }
        }

        Button {
            var times = item.reminderTimesMinutes
            times.append(Self.nextSuggestedTime(after: times))
            withAnimation(.snappy) { item.reminderTimesMinutes = times.sorted() }
        } label: {
            Label(
                item.reminderTimesMinutes.isEmpty ? "Add a Time" : "Add Time",
                systemImage: "plus.circle.fill",
            )
        }
    }

    private func timeBinding(at index: Int) -> Binding<Date> {
        Binding(
            get: {
                let times = item.reminderTimesMinutes
                guard times.indices.contains(index) else { return .now }
                return ClockTime.date(times[index])
            },
            set: { newValue in
                var times = item.reminderTimesMinutes
                guard times.indices.contains(index) else { return }
                times[index] = ClockTime.minutes(of: newValue)
                item.reminderTimesMinutes = times
            },
        )
    }

    /// The next time to append: 9:00 for the first, then 6 hours after the
    /// latest (capped to late evening).
    static func nextSuggestedTime(after times: [Int]) -> Int {
        guard let latest = times.max() else { return 9 * 60 }
        return min(latest + 6 * 60, 22 * 60)
    }
}

/// A time window's optional opening and its cutoff.
struct MedWindowRows: View {
    @Bindable var item: DailyDoseItem

    var body: some View {
        ReliableToggle("Window Start", isOn: hasWindowStartBinding, accessibilityID: "medDetail.hasWindowStart")
        if item.windowStartMinutes != nil {
            DatePicker("Opens at", selection: windowStartBinding, displayedComponents: .hourAndMinute)
                .accessibilityLabel("Opens at")
                .accessibilityIdentifier("medForm.windowStart")
        }
        DatePicker("Take by", selection: cutoffBinding, displayedComponents: .hourAndMinute)
            .accessibilityLabel("Take by")
            .accessibilityIdentifier("medForm.windowCutoff")
    }

    private var hasWindowStartBinding: Binding<Bool> {
        Binding(
            get: { item.windowStartMinutes != nil },
            set: { enabled in
                withAnimation(.snappy) {
                    if enabled {
                        let cutoff = item.cutoffMinutes ?? MedTimingMode.defaultCutoffMinutes
                        let fallback = MedTimingMode.defaultWindowStartMinutes
                        item.windowStartMinutes = MedSchedule.isValidWindow(startMinutes: fallback, cutoffMinutes: cutoff)
                            ? fallback
                            : max(0, cutoff - 60)
                    } else {
                        item.windowStartMinutes = nil
                    }
                }
            },
        )
    }

    private var windowStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(item.windowStartMinutes ?? MedTimingMode.defaultWindowStartMinutes) },
            set: { item.windowStartMinutes = ClockTime.minutes(of: $0) },
        )
    }

    private var cutoffBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(item.cutoffMinutes ?? MedTimingMode.defaultCutoffMinutes) },
            set: { item.cutoffMinutes = ClockTime.minutes(of: $0) },
        )
    }
}

/// What the schedule means, or what it still needs before ✓.
struct MedScheduleFooter: View {
    let item: DailyDoseItem

    var body: some View {
        if item.isAsNeeded {
            Text("Never marked missed. Setting a daily limit enables cumulative dose warnings.")
        } else if let hours = item.intervalHours, hours > 0 {
            if item.shiftsFromLastDose {
                Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
            } else {
                Text("Repeats every \(hours) hours.")
            }
        } else if item.frequency == .specificDays, item.frequencyDays.isEmpty {
            Text("Select at least one day.")
        } else if let cutoff = item.cutoffMinutes {
            if !MedSchedule.isValidWindow(startMinutes: item.windowStartMinutes, cutoffMinutes: cutoff) {
                Text("Window start must be before the cutoff time.")
                    .foregroundStyle(.red)
            } else if item.usesShiftingInterval {
                Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
            } else {
                Text("Marked missed after \(ClockTime.text(cutoff)), still loggable if taken late.")
            }
        } else if item.usesShiftingInterval {
            Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
        } else if item.reminderTimesMinutes.isEmpty {
            Text("No set time. This med still counts toward adherence once per due day.")
        }
    }
}
