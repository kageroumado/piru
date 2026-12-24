import SwiftData
import SwiftUI

/// Adjusts a single dose's timestamp and optional over-time consumption window
/// in place, then keeps the session accessory, Live Activity, and pending
/// reminders in sync with the new timing on dismiss.
struct TimeAdjustSheet: View {
    @Bindable var entry: DoseEntry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.sessionEditingService) private var editing
    @State private var originalTimestamp: Date?
    @State private var originalEndTime: Date?

    private var hasDuration: Bool {
        if let end = entry.endTime, end > entry.timestamp { return true }
        return false
    }

    private var durationBinding: Binding<Bool> {
        Binding(
            get: { hasDuration },
            set: { isOn in
                if isOn {
                    entry.endTime = entry.timestamp.addingTimeInterval(30 * 60)
                } else {
                    entry.endTime = nil
                }
            },
        )
    }

    private var endBinding: Binding<Date> {
        Binding(
            get: {
                if let end = entry.endTime, end > entry.timestamp { return end }
                return entry.timestamp.addingTimeInterval(30 * 60)
            },
            set: { newEnd in
                entry.endTime = max(newEnd, entry.timestamp.addingTimeInterval(60))
            },
        )
    }

    var body: some View {
        Form {
            DatePicker(hasDuration ? "Start" : "Date & Time", selection: $entry.timestamp)
                .onChange(of: entry.timestamp) { oldStart, newStart in
                    if let oldEnd = entry.endTime, oldEnd > oldStart {
                        entry.endTime = newStart.addingTimeInterval(oldEnd.timeIntervalSince(oldStart))
                    }
                }
            Toggle("Consumed over time", isOn: durationBinding)
            if hasDuration {
                DatePicker("End", selection: endBinding, in: entry.timestamp.addingTimeInterval(60)...)
            }
        }
        .navigationTitle("Adjust Time")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(Text("Close"))
            }
        }
        .onAppear {
            if originalTimestamp == nil {
                originalTimestamp = entry.timestamp
                originalEndTime = entry.endTime
            }
        }
        .onDisappear {
            if let originalTimestamp {
                editing.retimed(entry, from: originalTimestamp, previousEndTime: originalEndTime, in: modelContext)
            }
        }
    }
}
