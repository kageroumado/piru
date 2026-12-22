import SwiftUI

/// The times a first entry is offered at. The last opens the picker on now.
struct LogTimeChoices: View {
    @Binding var time: Date?

    var body: some View {
        Button("Just Now") { set(hoursAgo: nil) }
        Button("An Hour Ago") { set(hoursAgo: 1) }
        Button("2 Hours Ago") { set(hoursAgo: 2) }
        Button("Another Time") { set(hoursAgo: 0) }
    }

    private func set(hoursAgo hours: Double?) {
        withAnimation(.snappy) { time = hours.map { Date.now.addingTimeInterval(-$0 * 3_600) } }
    }
}

/// When it was: a menu while it was just now, a date picker once it wasn't.
struct LogTimeRow: View {
    @Binding var time: Date?

    var body: some View {
        if time == nil {
            OnboardingMenuRow(title: "When", value: "Just Now") { LogTimeChoices(time: $time) }
        } else {
            LogTimePickerRow(time: $time)
        }
    }
}

/// A set time, and a cross that goes back to now.
struct LogTimePickerRow: View {
    @Binding var time: Date?

    var body: some View {
        HStack(spacing: Spacing.md) {
            DatePicker(
                "When", selection: Binding(get: { time ?? .now }, set: { time = $0 }),
                in: ...Date.now, displayedComponents: [.date, .hourAndMinute],
            )
            Button("Just Now", systemImage: "xmark.circle.fill") { withAnimation(.snappy) { time = nil } }
                .labelStyle(.iconOnly)
                .foregroundStyle(Theme.secondaryLabel)
                .frame(width: IconSize.touchTarget, height: IconSize.touchTarget)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .padding(.trailing, -OnboardingMetrics.accessoryOutset)
        }
        .onboardingRow()
    }
}
