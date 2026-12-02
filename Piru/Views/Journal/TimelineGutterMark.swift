import SwiftUI

/// The one recipe every mark in the vertical timeline's gutter is built from
/// — the day tag, the "Now" tag, the hour ruler pills and the dose time
/// capsules share this fill, corner radius, padding and type ramp, so the
/// gutter reads as one family of labels. Marks are opaque: each hangs across
/// the axis from the strip's leading edge and covers the ruler behind it.
///
/// Type ramp (``TimelineGutterFont``): primary 13 pt semibold, secondary
/// 11 pt; the day tag alone steps up to 14/12 so the day word stays legible
/// as the strip's landmark. All four scale with Dynamic Type to a cap.
struct TimelineGutterMark<Content: View>: View {
    /// A mark's line count decides its height at the default text size, so
    /// the gutter's collision rules (``TimelineGutterLabels``) match what is
    /// drawn.
    enum Lines {
        case one
        case two
    }

    let lines: Lines
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: TimelineGutterMarkMetrics.cornerRadius, style: .continuous)
        content()
            .lineLimit(1)
            .padding(.horizontal, TimelineGutterMarkMetrics.horizontalPadding)
            .frame(minHeight: lines == .one ? TimelineGutterMarkMetrics.singleLineHeight : TimelineGutterMarkMetrics.twoLineHeight)
            // Back to front: the page color, the tint over it, the hairline on top.
            .background {
                shape.strokeBorder(Color.primary.opacity(Theme.Opacity.hairline), lineWidth: 1)
            }
            .background(Color.primary.opacity(0.05), in: shape)
            .background(Theme.background, in: shape)
    }
}

/// The recipe's measurements and type ramp, shared by every mark and by the
/// gutter's collision rules.
enum TimelineGutterMarkMetrics {
    static let cornerRadius: CGFloat = 8
    static let horizontalPadding: CGFloat = 5
    /// Height of a one-line mark at the default text size.
    static let singleLineHeight: CGFloat = 22
    /// Height of a two-line mark (the day tag) at the default text size.
    static let twoLineHeight: CGFloat = 40
    /// Diameter of the dot the Now mark carries on the axis.
    static let dotSize: CGFloat = 6
    /// Extra leading padding, inside the recipe's own, that centers a mark's
    /// dot on the axis: the mark starts at ``TimelineGutter/edgeInset`` and
    /// the axis sits at ``TimelineGutter/axisX``.
    static let dotLeadingPadding: CGFloat = TimelineGutter.axisX - TimelineGutter.edgeInset - dotSize / 2 - horizontalPadding
    /// Gap between a mark's dot and its text.
    static let dotSpacing: CGFloat = 4
}

/// The gutter's type ramp. Each role scales with Dynamic Type up to a cap:
/// the gutter is a fixed lane beside the curves, and past the cap a mark would
/// run under the dose bubbles instead of getting more legible. Marks grow
/// taller with their text, from ``TimelineGutterMarkMetrics/singleLineHeight``.
enum TimelineGutterFont {
    case primary
    case secondary
    case dayPrimary
    case daySecondary
}

extension TimelineGutterFont {
    /// The role's size at the default text size.
    var size: CGFloat {
        switch self {
        case .primary: 13
        case .secondary: 11
        case .dayPrimary: 14
        case .daySecondary: 12
        }
    }

    /// The cap on the role's size.
    var maximumSize: CGFloat {
        switch self {
        case .primary: 17
        case .secondary: 14
        case .dayPrimary: 18
        case .daySecondary: 15
        }
    }

    /// The text style the role scales with.
    var textStyle: Font.TextStyle {
        switch self {
        case .primary, .dayPrimary: .footnote
        case .secondary: .caption2
        case .daySecondary: .caption
        }
    }

    var weight: Font.Weight {
        switch self {
        case .primary, .dayPrimary: .semibold
        case .secondary, .daySecondary: .regular
        }
    }

    var monospacedDigit: Bool {
        self != .dayPrimary
    }

    /// The role at an already scaled and capped `size`, for a mark drawn on a
    /// canvas, where no view modifier scales it.
    func canvasFont(size: CGFloat) -> CanvasFont {
        .system(size: size, weight: weight, design: .rounded, monospacedDigit: monospacedDigit)
    }

    #if os(Android)
        /// The role at the device's text size, scaled and capped as
        /// ``SwiftUI/View/timelineGutterFont(_:)`` scales it.
        var drawnFont: CanvasFont {
            canvasFont(size: min(ScaledMetric(wrappedValue: size, relativeTo: textStyle).wrappedValue, maximumSize))
        }
    #endif
}

extension View {
    func timelineGutterFont(_ role: TimelineGutterFont) -> some View {
        scaledSystemFont(
            size: role.size, weight: role.weight, design: .rounded,
            relativeTo: role.textStyle, maximumSize: role.maximumSize, monospacedDigit: role.monospacedDigit,
        )
    }
}

// MARK: - The recipe on a canvas

/// A gutter mark as a canvas draws it: the ``TimelineGutterMark`` recipe's
/// fills and hairline around rows of text, to the pixel a view of it lands on.
///
/// The strip draws its hour pills this way on every platform. Android draws
/// all of its marks so: a view there costs by its node count, and a drawn
/// mark is one node.
struct TimelineDrawnMark {
    /// One row of text, its runs side by side on a shared baseline; the day
    /// tag stacks two.
    var rows: [[CanvasLabel]]
    /// The dot a mark carries on the axis, ahead of its text.
    var dot: Color?
    /// Padding ahead of the content, inside the recipe's own.
    var leadingPadding: CGFloat = 0

    /// Draws the mark with its top leading corner at `origin` and returns its
    /// size.
    @discardableResult
    func draw(at origin: CGPoint, in context: inout GraphicsContext) -> CGSize {
        // Views land on whole pixels; so does every measure of the mark.
        let snapped = context.snapped
        let unbounded = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        let rows = self.rows.map { row in
            let runs = row.map { label in
                let text = context.resolve(label)
                let size = text.measure(in: unbounded)
                return (text: text, size: size, baseline: text.firstBaseline(in: unbounded))
            }
            let ascent = runs.map(\.baseline).max() ?? 0
            let descent = runs.map { $0.size.height - $0.baseline }.max() ?? 0
            // A lone run is exactly its own height; summing its two halves can land a hair off.
            let height = runs.count == 1 ? runs[0].size.height : ascent + descent
            return (runs: runs, width: runs.reduce(0) { $0 + $1.size.width }, ascent: ascent, height: height)
        }
        let dotSize = snapped(TimelineGutterMarkMetrics.dotSize)
        let dotWidth = dot == nil ? 0 : dotSize + snapped(TimelineGutterMarkMetrics.dotSpacing)
        let contentHeight = max(rows.reduce(0) { $0 + $1.height }, dot == nil ? 0 : dotSize)
        let padding = snapped(TimelineGutterMarkMetrics.horizontalPadding)
        let leading = padding + snapped(leadingPadding)
        let minimumHeight = rows.count > 1 ? TimelineGutterMarkMetrics.twoLineHeight : TimelineGutterMarkMetrics.singleLineHeight
        let height = max(snapped(minimumHeight), contentHeight)
        let rect = CGRect(
            x: snapped(origin.x),
            y: snapped(origin.y),
            width: leading + dotWidth + (rows.map(\.width).max() ?? 0) + padding,
            height: height,
        )

        let radius = TimelineGutterMarkMetrics.cornerRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        context.fill(shape.path(in: rect), with: .color(Theme.background))
        context.fill(shape.path(in: rect), with: .color(Color.primary.opacity(0.05)))
        // The hairline's rect and radius are inset here, NOT with `inset(by:)`: SkipFuseUI's
        // inset shape answers `path(in:)` with the shape's own path, so the stroke would
        // straddle the mark's edge on Android.
        context.stroke(
            RoundedRectangle(cornerRadius: radius - 0.5, style: .continuous).path(in: rect.insetBy(dx: 0.5, dy: 0.5)),
            with: .color(Color.primary.opacity(Theme.Opacity.hairline)),
            lineWidth: 1,
        )

        // Content runs from the mark's leading edge, the right one in a right-to-left layout.
        let rightToLeft = context.isRightToLeft
        func x(_ offset: CGFloat, width: CGFloat) -> CGFloat {
            rightToLeft ? rect.maxX - offset - width : rect.minX + offset
        }

        let contentTop = snapped(rect.minY + (height - contentHeight) / 2)
        if let dot {
            let dotRect = CGRect(
                x: x(leading, width: dotSize),
                y: contentTop + snapped((contentHeight - dotSize) / 2),
                width: dotSize,
                height: dotSize,
            )
            context.fill(Path(ellipseIn: dotRect), with: .color(dot))
        }
        var y = contentTop + snapped((contentHeight - rows.reduce(0) { $0 + $1.height }) / 2)
        for row in rows {
            var offset = leading + dotWidth
            for run in row.runs {
                context.draw(
                    run.text, at: CGPoint(x: x(offset, width: run.size.width), y: y + row.ascent - run.baseline), anchor: .topLeading,
                )
                offset += run.size.width
            }
            y += row.height
        }
        return rect.size
    }
}

#if os(Android)
    extension TimelineDrawnMark {
        /// The mark as a view of its own, the size it draws.
        var view: some View {
            SizedCanvas { context in draw(at: .zero, in: &context) }
        }
    }
#endif

// MARK: - Hour ruler

/// One hour on the ruler, as the locale writes an hour on its own — "1 AM"
/// where the day runs in twelves, "13" where it runs to twenty-four.
///
/// The strip draws its hour pills on its canvas (``draw(_:atY:fontSize:in:)``):
/// a day holds up to two dozen, each four layers as a view, and they are
/// decoration that VoiceOver skips.
enum TimelineHourMark {
    /// The hour-only label for `date` in the current locale and the user's
    /// 12/24 h preference.
    static func label(for date: Date) -> String {
        #if os(Android)
            // swift-foundation reads an AM/PM request as a 12-hour clock in every locale.
            let twelveHour = [.oneToTwelve, .zeroToEleven].contains(AppLanguageRuntime.locale.hourCycle)
            return date.formatted(Date.FormatStyle().hour(.defaultDigits(amPM: twelveHour ? .abbreviated : .omitted)))
        #else
            date.formatted(Date.FormatStyle().hour(.defaultDigits(amPM: .abbreviated)))
        #endif
    }

    /// Draws the pill for the hour at slice-local `y`, hanging from the
    /// strip's leading edge. `fontSize` is the primary gutter size, scaled
    /// and capped by the caller.
    static func draw(_ label: String, atY y: CGFloat, fontSize: CGFloat, in context: inout GraphicsContext) {
        let label = CanvasLabel(label, font: TimelineGutterFont.primary.canvasFont(size: fontSize), color: Theme.secondaryLabel)
        TimelineDrawnMark(rows: [[label]]).draw(
            at: CGPoint(x: TimelineGutter.edgeInset, y: y - TimelineGutterMarkMetrics.singleLineHeight / 2),
            in: &context,
        )
    }
}

// MARK: - Now

/// The "Now" tag: the accent dot on the axis and the word, on the shared mark
/// recipe with the accent tint.
struct TimelineNowMark: View {
    var body: some View {
        #if os(Android)
            TimelineDrawnMark(
                rows: [[CanvasLabel(String(localized: "Now"), font: TimelineGutterFont.primary.drawnFont, color: Theme.accent)]],
                dot: Theme.accent,
                leadingPadding: TimelineGutterMarkMetrics.dotLeadingPadding,
            )
            .view
            .accessibilityLabel(Text("Now"))
        #else
            TimelineGutterMark(lines: .one) {
                HStack(alignment: .center, spacing: TimelineGutterMarkMetrics.dotSpacing) {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: TimelineGutterMarkMetrics.dotSize, height: TimelineGutterMarkMetrics.dotSize)
                        .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] }
                    Text("Now")
                        .timelineGutterFont(.primary)
                        .foregroundStyle(Theme.accent)
                }
                .padding(.leading, TimelineGutterMarkMetrics.dotLeadingPadding)
            }
            .accessibilityElement(children: .combine)
        #endif
    }
}

// MARK: - Day tag

/// The day marker at the top of each slice — the relative day or weekday
/// over the date, on the shared mark recipe one type step up.
struct TimelineDayHeader: View {
    let date: Date
    let isToday: Bool

    var body: some View {
        #if os(Android)
            let dateText = Self.dateText(date)
            TimelineDrawnMark(rows: [
                [CanvasLabel(primaryText, font: TimelineGutterFont.dayPrimary.drawnFont, color: isToday ? .primary : Theme.secondaryLabel)],
                [CanvasLabel(dateText, font: TimelineGutterFont.daySecondary.drawnFont, color: Theme.secondaryLabel)],
            ])
            .view
            .accessibilityLabel(Text(verbatim: "\(primaryText), \(dateText)"))
        #else
            TimelineGutterMark(lines: .two) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(primaryText)
                        .timelineGutterFont(.dayPrimary)
                        .foregroundStyle(isToday ? .primary : Theme.secondaryLabel)
                    Text(Self.dateText(date))
                        .timelineGutterFont(.daySecondary)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .accessibilityElement(children: .combine)
        #endif
    }

    /// Month and day, plus the year when it isn't the current one, in the
    /// locale's own order ("Oct 11, 2028", "2028年10月11日").
    static func dateText(_ date: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar).month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return date.formatted(style)
    }

    /// Relative to the current journal day, so at 02:00 under a 4 AM day start
    /// the slice still running reads "Today".
    private var primaryText: String {
        let calendar = Calendar.current
        if isToday { return String(localized: "Today") }
        if calendar.isJournalDayYesterday(date) { return String(localized: "Yesterday") }
        if date == calendar.journalDay(after: calendar.journalDay(for: DebugClock.now)) { return String(localized: "Tomorrow") }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
}
