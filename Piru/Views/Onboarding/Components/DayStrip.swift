import SwiftUI

/// A day laid on its side, from six in the morning, with a dot for each dose.
struct DayStrip: View {
    /// Minutes after midnight.
    let marks: [Int]
    /// Where the day has got to, drawn as a line.
    var now: Int?
    let tint: P3Color

    private static let start = 6 * 60
    private static let length = 24 * 60
    private static let labels = [6, 12, 18, 24]

    /// Where `minutes` falls along the strip, 0 to 1. The hours before six
    /// belong to the night before.
    static func position(_ minutes: Int) -> CGFloat {
        CGFloat((minutes - start + length) % length) / CGFloat(length)
    }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    Capsule()
                        .fill(Color.platformTertiarySystemFill)
                    ForEach(marks, id: \.self) { mark in
                        Circle()
                            .fill(tint.color)
                            .frame(width: 12, height: 12)
                            .position(x: x(mark, in: proxy.size.width), y: proxy.size.height / 2)
                    }
                    if let now {
                        Capsule()
                            .fill(Theme.accent)
                            .frame(width: 2, height: proxy.size.height + 8)
                            .position(x: x(now, in: proxy.size.width), y: proxy.size.height / 2)
                    }
                }
            }
            .frame(height: 28)
            HStack(spacing: 0) {
                ForEach(Self.labels, id: \.self) { hour in
                    Text(ClockTime.date(hour * 60), format: .dateTime.hour())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .captionSecondary()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    /// Inset by the strip's round ends, so a dot at either stays inside it.
    private func x(_ minutes: Int, in width: CGFloat) -> CGFloat {
        14 + (width - 28) * Self.position(minutes)
    }
}
