import SwiftUI

/// Small watch-local helpers. The watch takes only the pure wire types and `ByVolumeDosing` from
/// `Shared/`, so display formatting, hex-color parsing, and Crown step sizing live here rather than
/// pulling `Shared/` files that import UIKit (unavailable on watchOS).
enum WatchDoseFormat {
    /// Trim a numeric amount for display: integer when whole, else up to one decimal.
    static func amount(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value.rounded() == value { return String(Int(value)) }
        return value.formatted(.number.precision(.fractionLength(1)).grouping(.never))
    }

    /// The route rawValue as a display label — the enum's `displayName` is just the
    /// capitalized rawValue, so the watch reproduces it without importing the (UIKit-bound) enum.
    static func route(_ rawValue: String) -> String {
        rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    /// A reminder time (minutes from midnight) on the watch's clock, as the phone card
    /// shows it.
    static func time(_ minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// Brief full-screen confirmation shown after a dose is queued, before the log screen
/// returns to the grid — so the tap reads as "done," with the pending sync surfaced there.
struct LoggedOverlay: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.65)).ignoresSafeArea()
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                Text("Logged")
                    .font(.headline)
                Label("Syncing to iPhone", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
