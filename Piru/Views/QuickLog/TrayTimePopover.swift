import SwiftUI

/// Custom timing popover for the QuickLog "When" chip. Always surfaces the
/// `At once` / `Over time` split at the top: `At once` picks a single timestamp;
/// `Over time` picks a consumption window with Start/End pickers, quick span
/// buttons, and `Start now` / `End now` anchors.
struct TrayTimePopover: View {
    @Binding var time: TrayTime
    let durationChoices: [DoseTimeDefaults.DurationChoice]

    private enum Mode: Hashable {
        case atOnce
        case overTime
    }

    private var modeBinding: Binding<Mode> {
        Binding(
            get: { time.isDuration ? .overTime : .atOnce },
            set: { newMode in
                let span = time.resolvedSpan()
                switch newMode {
                case .atOnce:
                    time = .custom(span.start)
                case .overTime:
                    let end = span.end ?? span.start.addingTimeInterval(30 * 60)
                    time = .range(start: span.start, end: max(end, span.start.addingTimeInterval(60)))
                }
            },
        )
    }

    private var singleDateBinding: Binding<Date> {
        Binding(
            get: {
                if case let .custom(date) = time { date } else { time.resolved }
            },
            set: { time = .custom($0) },
        )
    }

    private var currentRange: (start: Date, end: Date) {
        let span = time.resolvedSpan()
        let end = max(span.end ?? span.start.addingTimeInterval(30 * 60), span.start.addingTimeInterval(60))
        return (span.start, end)
    }

    private var startBinding: Binding<Date> {
        Binding(
            get: { currentRange.start },
            set: { newStart in
                let range = currentRange
                let duration = max(60, range.end.timeIntervalSince(range.start))
                time = .range(start: newStart, end: newStart.addingTimeInterval(duration))
            },
        )
    }

    private var endBinding: Binding<Date> {
        Binding(
            get: { currentRange.end },
            set: { newEnd in
                let start = currentRange.start
                time = .range(start: start, end: max(newEnd, start.addingTimeInterval(60)))
            },
        )
    }

    /// Up to four quick span buttons drawn from the user's duration choices,
    /// falling back to the standard 15m / 30m / 1h / 2h spans when empty.
    private var quickSpanMinutes: [Int] {
        var unique: [Int] = []
        for choice in durationChoices where !unique.contains(choice.minutes) {
            unique.append(choice.minutes)
            if unique.count == 4 { break }
        }
        return unique.isEmpty ? [15, 30, 60, 120] : unique
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Picker("Timing", selection: modeBinding) {
                Text("At once").tag(Mode.atOnce)
                Text("Over time").tag(Mode.overTime)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if time.isDuration {
                overTimeControls
            } else {
                atOnceControls
            }
        }
        .frame(width: 320)
        .padding(Spacing.xl)
    }

    private var atOnceControls: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            DatePicker("Date", selection: singleDateBinding, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .accessibilityLabel(Text("Date"))
                .accessibilityIdentifier("quicklog.when.date")

            HStack {
                Text("Time")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                Spacer()
                DatePicker("Time", selection: singleDateBinding, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(Text("Time"))
                    .accessibilityIdentifier("quicklog.when.time")
            }
        }
    }

    private var overTimeControls: some View {
        let range = currentRange
        let durationSeconds = max(60, range.end.timeIntervalSince(range.start))
        let durationMinutes = Int((durationSeconds / 60).rounded())

        return VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack {
                Text("Start")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                Spacer()
                DatePicker("Start time", selection: startBinding)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(Text("Start time"))
                    .accessibilityIdentifier("quicklog.when.start")
            }
            HStack {
                Text("End")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                Spacer()
                DatePicker("End time", selection: endBinding, in: range.start.addingTimeInterval(60)...)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(Text("End time"))
                    .accessibilityIdentifier("quicklog.when.end")
            }

            HStack(spacing: Spacing.sm) {
                ForEach(quickSpanMinutes, id: \.self) { minutes in
                    let isSelected = abs(durationSeconds - Double(minutes) * 60) < 30
                    Button {
                        time = .range(
                            start: range.start,
                            end: range.start.addingTimeInterval(Double(minutes) * 60),
                        )
                    } label: {
                        Text(TrayTime.spanLabel(minutes: minutes))
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(
                                isSelected
                                    ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tintActive))
                                    : AnyShapeStyle(Color.platformSecondarySystemFill),
                                in: Capsule(),
                            )
                            .overlay {
                                if isSelected {
                                    Capsule()
                                        .strokeBorder(Theme.accent, lineWidth: 1.5)
                                }
                            }
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            let durationReadout = HStack(spacing: Spacing.xs) {
                Image(systemName: "timer")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(
                    durationMinutes <= DoseTimeDefaults.range.upperBound
                        ? TrayTime.overLabel(minutes: max(1, durationMinutes))
                        : TrayTime.overCompact(duration: durationSeconds),
                )
            }
            .font(.footnote.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryLabel)
            .fixedSize()

            let anchorButtons = HStack(spacing: Spacing.sm) {
                Button {
                    let now = Date.now
                    time = .range(start: now, end: now.addingTimeInterval(durationSeconds))
                } label: {
                    Text("Start now")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, Spacing.lg)
                        .frame(minHeight: 34)
                        .background(Color.platformSecondarySystemFill, in: Capsule())
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .fixedSize()

                Button {
                    let now = Date.now
                    time = .range(start: now.addingTimeInterval(-durationSeconds), end: now)
                } label: {
                    Text("End now")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, Spacing.lg)
                        .frame(minHeight: 34)
                        .background(Color.platformSecondarySystemFill, in: Capsule())
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .fixedSize()
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.md) {
                    durationReadout
                    Spacer(minLength: Spacing.xs)
                    anchorButtons
                }
                VStack(alignment: .leading, spacing: Spacing.md) {
                    durationReadout
                    anchorButtons
                }
            }
        }
    }
}
