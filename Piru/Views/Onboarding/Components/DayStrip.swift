import SwiftUI

/// A day laid on its side, from six in the morning, with a dot for each dose.
struct DayStrip: View {
    /// Minutes after midnight.
    let marks: [Int]
    /// Where the day has got to, drawn as a line.
    var now: Int?
    let tint: P3Color
    @State private var width: CGFloat = 0

    private static let start = 6 * 60
    private static let length = 24 * 60
    private static let hours = [6, 12, 18, 24]
    private static let height: CGFloat = 28

    /// Where `minutes` falls along the strip, 0 to 1. The hours before six
    /// belong to the night before.
    static func position(_ minutes: Int) -> CGFloat {
        CGFloat((minutes - start + length) % length) / CGFloat(length)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            strip
            labels
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private var strip: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.platformTertiarySystemFill)
            ForEach(Self.hours.dropFirst(), id: \.self) { hour in
                Rectangle()
                    .fill(Color.platformQuaternaryLabel)
                    .frame(width: 1, height: 8)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(x: x(hour * 60))
            }
            ForEach(marks, id: \.self) { mark in
                Circle()
                    .fill(tint.color)
                    .frame(width: 12, height: 12)
                    .offset(x: x(mark) - 6)
            }
            if let now {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 2, height: Self.height + 8)
                    .offset(x: x(now) - 1)
            }
        }
        .frame(height: Self.height)
    }

    /// Each hour's name centered under its tick. The first starts at the
    /// strip's edge, which it would otherwise run past at a large text size.
    private var labels: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.hours, id: \.self) { hour in
                let isFirst = hour == Self.hours.first
                Text(ClockTime.date(hour * 60), format: .dateTime.hour())
                    .frame(width: columnWidth, alignment: isFirst ? .leading : .center)
                    .offset(x: isFirst ? 0 : x(hour * 60) - columnWidth / 2)
            }
        }
        .captionSecondary()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var columnWidth: CGFloat {
        max(0, width - Self.height) / CGFloat(Self.hours.count)
    }

    /// Inset by the strip's round ends, so a dot at either stays inside it.
    private func x(_ minutes: Int) -> CGFloat {
        Self.height / 2 + max(0, width - Self.height) * Self.position(minutes)
    }
}
