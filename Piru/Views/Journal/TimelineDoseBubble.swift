import SwiftUI

/// One logged dose on the vertical timeline — a Liquid Glass bubble floating
/// over the curve lane. Full style gives the first row to the name and, for a
/// recent dose, how long ago it was taken, and puts dose + route chip on the
/// second, with the readout trailing on that
/// row; compact puts name and dose on one line, drops the chip, and trails
/// the readout beside them. The readout is the effect's phase progress (the
/// same bar the dose hero and the Active Now card draw) in effect mode, and
/// the elimination percentage in body-load mode.
struct TimelineDoseBubble: View {
    let item: TimelineDayLayout.CardItem
    let style: TimelineBubbleStyle
    /// Body-load mode: the trailing readout is what remains in the body.
    let pkMode: Bool
    /// The session this bubble stands for when it draws no envelope (a
    /// one-dose session); the bubble then marks who else was in it.
    var sharedSessionID: UUID?
    /// `false` for visual-only seam continuations in the non-owning half of a
    /// split day slice so no duplicate `Menu` (`PopUpButton`) or swipe control
    /// enters the accessibility tree.
    var rendersInteractive = true
    let onTap: () -> Void
    @Environment(\.selectedRecord) private var selectedRecord
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.rendersTimelineFlat) private var rendersFlat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(Android)
        @Environment(\.timelineBubbleWidth) private var stripWidth
    #endif

    static let cornerRadius: CGFloat = 14

    /// The bubble's width on the strip, per style.
    static func width(for style: TimelineBubbleStyle) -> CGFloat {
        switch style {
        case .full: 236
        case .compact: 224
        }
    }

    /// The bubble's height on the strip, per style: its height at the default
    /// text size, grown by ``heightScale``. The strip packs bubbles by this
    /// height, so it is what keeps a larger name clear of the next bubble.
    static func height(for style: TimelineBubbleStyle) -> CGFloat {
        let base: CGFloat = switch style {
        case .full: 58
        case .compact: 40
        }
        return (base * heightScale).rounded()
    }

    /// How much the bubble's text has grown over the default content size,
    /// capped: past the cap a bubble would outgrow the gaps between doses and
    /// the strip would stop reading as a timeline. Text in a capped bubble
    /// stays on one line and truncates.
    static var heightScale: CGFloat {
        #if canImport(UIKit)
            min(UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 1), maximumHeightScale)
        #else
            1
        #endif
    }

    private static let maximumHeightScale: CGFloat = 2

    private var isActive: Bool {
        (item.remainingFraction ?? 0) > 0.03
    }

    private var displayName: String {
        item.displayName
    }

    private var doseText: String {
        if item.isUnknownDose { return item.relativeAmount?.text(unit: item.unit) ?? "? \(item.unit)" }
        return DoseReadout.text(
            amount: item.amount, unit: item.unit, isApproximate: item.isApproximate, deviation: item.amountDeviation,
        )
    }

    private var durationSpan: TimeInterval? {
        guard let endTime = item.endTime, endTime > item.timestamp else { return nil }
        return endTime.timeIntervalSince(item.timestamp)
    }

    private var isSelected: Bool {
        if case let .entry(_, id) = selectedRecord { return id == item.id }
        return false
    }

    var body: some View {
        // An offscreen render draws a `Menu`, a UIKit control on iOS, as a
        // yellow placeholder; the picture needs only the bubble. A split-slice
        // visual continuation likewise renders the surface alone so no second
        // interactive control enters the accessibility tree.
        if rendersFlat || !rendersInteractive {
            bubbleLabel
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            interactiveBubble
        }
    }

    private var interactiveBubble: some View {
        Menu {
            TimelineDoseMenu(item: item)
        } label: {
            bubbleLabel
        } primaryAction: {
            onTap()
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Self.cornerRadius)
                    .strokeBorder(Theme.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("timeline.dose.\(item.id.uuidString.lowercased())")
        .menuStyle(.button)
        .buttonStyle(.plain)
        .timelineDoseSwipe(item, bubbleWidth: Self.width(for: style))
    }

    @ViewBuilder
    private var bubbleLabel: some View {
        #if os(Android)
            if let drawn {
                drawn.view
                    .accessibilityLabel(Text(verbatim: drawn.accessibilityText))
            } else {
                laidOutLabel
            }
        #else
            laidOutLabel
        #endif
    }

    #if os(Android)
        /// The bubble as one drawing: on the strip, where its width is known,
        /// when it shows nothing that moves or is a view of its own (elapsed
        /// time, a readout, a session mark).
        private var drawn: TimelineDrawnBubble? {
            guard let stripWidth, sharedSessionID == nil, !rendersFlat, !hasReadout,
                  !DoseElapsedLabel.applies(to: item.timestamp, now: DebugClock.now)
            else { return nil }
            return TimelineDrawnBubble(
                name: displayName,
                dose: durationSpan.map { "\(doseText) · \($0.durationHM)" } ?? doseText,
                route: dynamicTypeSize.isAccessibilitySize ? nil : item.route,
                dotColor: isActive ? item.color : item.color.opacity(Theme.Opacity.muted),
                style: style,
                width: stripWidth,
                colorScheme: colorScheme,
            )
        }

        /// Whether ``trailingReadout`` shows anything.
        private var hasReadout: Bool {
            if pkMode { return item.remainingFraction != nil && isActive }
            guard let state = item.state else { return false }
            return state.doseTimestamp.addingTimeInterval(state.totalMinutes * 60) > DebugClock.now
        }
    #endif

    private var laidOutLabel: some View {
        HStack(spacing: Spacing.md) {
            switch style {
            case .full:
                fullContent
            case .compact:
                compactLeading
                Spacer(minLength: 4)
                trailingReadout
            }

            if let sharedSessionID {
                SharedSessionMark(sessionID: sharedSessionID, diameter: 16)
            }
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.tertiaryLabel)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.lg)
        .frame(height: Self.height(for: style))
        .contentShape(.rect)
        .modifier(BubbleSurface(tint: item.color, flat: rendersFlat))
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(TimelineGlass.edgeHighlight(colorScheme: colorScheme), lineWidth: 0.5)
        }
        // No drop shadow on Android, drawn or laid out: Compose blurs one per bubble on the
        // render thread, 10–15 % of a scroll's work there, and at light mode's 6 % it changes
        // the pixels under a bubble by one level in 255.
        #if !os(Android)
        .shadow(color: .black.opacity(TimelineGlass.shadowOpacity(colorScheme: colorScheme)), radius: 10, y: 4)
        #endif
    }

    /// Name and elapsed time on the first row; dose, route chip and the
    /// readout share the second.
    private var fullContent: some View {
        HStack(spacing: Spacing.md) {
            LegendDot(color: isActive ? item.color : item.color.opacity(Theme.Opacity.muted))

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(displayName)
                        .sectionLabel()
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let durationSpan {
                        HStack(spacing: Spacing.xxs) {
                            Image(systemName: "timer")
                                .font(.caption2)
                                .accessibilityHidden(true)
                            Text(verbatim: durationSpan.durationHM)
                                .font(.caption2.monospacedDigit())
                        }
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(TrayTime.overCompact(duration: durationSpan)))
                    }
                    if DoseElapsedLabel.applies(to: item.timestamp, now: DebugClock.now) {
                        if durationSpan != nil {
                            Text(verbatim: "·")
                                .font(.caption2)
                                .foregroundStyle(Theme.tertiaryLabel)
                                .accessibilityHidden(true)
                        }
                        DoseElapsedLabel(timestamp: item.timestamp)
                    }
                }

                HStack(spacing: Spacing.xs) {
                    Text(verbatim: doseText)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                    // At accessibility sizes the route pill would squeeze the
                    // dose to "90…"; the dose and the readout keep the row.
                    if !dynamicTypeSize.isAccessibilitySize {
                        ROAPill(route: item.route, size: .compact)
                    }
                    Spacer(minLength: 4)
                    trailingReadout
                }
            }
        }
    }

    private var compactLeading: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text(displayName)
                .sectionLabel()
                .lineLimit(1)
            Text(verbatim: durationSpan.map { "\(doseText) · \($0.durationHM)" } ?? doseText)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(1)
                .layoutPriority(1)
        }
    }

    @ViewBuilder
    private var trailingReadout: some View {
        if pkMode {
            if let remaining = item.remainingFraction, isActive {
                Text("\(Int(remaining * 100))%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(item.color)
            }
        } else if let state = item.state, state.doseTimestamp.addingTimeInterval(state.totalMinutes * 60) > DebugClock.now {
            // Only a dose still inside its window gets the minute clock; every
            // historical bubble would otherwise schedule its own timer and a
            // subgraph that evaluates to nothing.
            TimelineView(.periodic(from: DoseElapsedLabel.minuteEpoch, by: 60)) { context in
                let now = DebugClock.override ?? context.date
                let end = state.doseTimestamp.addingTimeInterval(state.totalMinutes * 60)
                if now >= state.doseTimestamp, now < end {
                    DosePhaseProgressBar(state: state, now: now, style: .compact)
                }
            }
        }
    }
}

/// How long ago a dose was taken ("12m ago", "3h ago") or how long until a
/// future-dated dose ("in 2h 55m"), in the top-right corner of a full bubble.
/// Shown for future doses and for the first ``window`` after the dose: past
/// that, the strip's own time axis says when it was, and a day-old bubble
/// carrying "yesterday" would only repeat the day header.
///
/// The minute clock lives here, in the leaf, aligned to the wall-clock minute
/// boundary so both halves of a split day slice always agree on the same text.
struct DoseElapsedLabel: View {
    let timestamp: Date

    private static let window: TimeInterval = 12 * 3_600

    /// Start of the current wall-clock minute, so every live bubble ticks on
    /// the exact same schedule rather than per-mount sub-second offsets.
    static var minuteEpoch: Date {
        let seconds = floor(Date.now.timeIntervalSinceReferenceDate / 60) * 60
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// Whether a bubble gets the label at all, decided on each bubble render,
    /// so a historical bubble never schedules a timer.
    static func applies(to timestamp: Date, now: Date) -> Bool {
        now.timeIntervalSince(timestamp) < window
    }

    /// "in 3h", "Just now", "12m ago", "3h ago". Built from the app's own
    /// strings, which Android's Foundation can show; it has no
    /// `RelativeDateTimeFormatter`.
    static func label(elapsed: TimeInterval) -> String {
        if elapsed <= -60 {
            let wait = (-elapsed / 60).rounded(.up) * 60
            return String(localized: "in \(wait.durationHM)")
        }
        let minutes = Int(max(0, elapsed) / 60)
        if minutes < 1 { return String(localized: "Just now") }
        if minutes < 60 { return String(localized: "\(minutes)m ago") }
        return String(localized: "\(minutes / 60)h ago")
    }

    var body: some View {
        TimelineView(.periodic(from: Self.minuteEpoch, by: 60)) { context in
            let now = DebugClock.override ?? context.date
            let elapsed = now.timeIntervalSince(timestamp)
            if elapsed < Self.window {
                Text(verbatim: Self.label(elapsed: elapsed))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(elapsed <= -60 ? Theme.accent : Theme.secondaryLabel)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// The bubble's surface: Liquid Glass on screen, and a plain tinted card fill
/// where glass cannot exist.
private struct BubbleSurface: ViewModifier {
    let tint: Color
    let flat: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: TimelineDoseBubble.cornerRadius, style: .continuous)
        if flat {
            content.background {
                shape.fill(Theme.cardBackground)
                shape.fill(tint.opacity(TimelineGlass.tintOpacity))
            }
        } else {
            content.glassEffect(.regular.tint(tint.opacity(TimelineGlass.tintOpacity)), in: .rect(cornerRadius: TimelineDoseBubble.cornerRadius))
        }
    }
}

/// One collapsed multi-ingredient compound on the timeline strip or list.
/// Tapping toggles inline disclosure of its individual ingredient bubbles.
struct TimelineCompoundBubble: View {
    let item: TimelineDayLayout.CardItem
    let style: TimelineBubbleStyle
    let isExpanded: Bool
    var rendersInteractive = true
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.rendersTimelineFlat) private var rendersFlat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var ingredientCount: Int {
        item.compoundIngredients.count
    }

    private var dotColors: [Color] {
        var colors: [Color] = []
        for ingredient in item.compoundIngredients {
            if !colors.contains(ingredient.color) {
                colors.append(ingredient.color)
            }
            if colors.count == 3 { break }
        }
        return colors.isEmpty ? [item.color] : colors
    }

    /// Shared route across all ingredients, or `nil` when ingredients use different routes.
    private var sharedRoute: RouteOfAdministration? {
        guard let first = item.compoundIngredients.first?.route else { return nil }
        return item.compoundIngredients.allSatisfy { $0.route == first } ? first : nil
    }

    var body: some View {
        let label = compoundLabel
        if rendersFlat || !rendersInteractive {
            label
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            Button(action: onToggle) {
                label
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(item.displayName), \(CompoundEntryGrouping.ingredientCountLabel(ingredientCount))"))
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityHint(isExpanded ? Text("Collapses ingredients") : Text("Expands ingredients"))
            .accessibilityIdentifier("timeline.compound.\(item.id.uuidString.lowercased())")
        }
    }

    private var compoundLabel: some View {
        HStack(spacing: Spacing.md) {
            switch style {
            case .full:
                fullContent
            case .compact:
                compactContent
            }

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.tertiaryLabel)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.lg)
        .frame(height: TimelineDoseBubble.height(for: style))
        .contentShape(.rect)
        .modifier(BubbleSurface(tint: item.color, flat: rendersFlat))
        .overlay {
            RoundedRectangle(cornerRadius: TimelineDoseBubble.cornerRadius, style: .continuous)
                .strokeBorder(TimelineGlass.edgeHighlight(colorScheme: colorScheme), lineWidth: 0.5)
        }
        #if !os(Android)
        .shadow(color: .black.opacity(TimelineGlass.shadowOpacity(colorScheme: colorScheme)), radius: 10, y: 4)
        #endif
    }

    private var fullContent: some View {
        HStack(spacing: Spacing.md) {
            stackedDots
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(item.displayName)
                        .sectionLabel()
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if DoseElapsedLabel.applies(to: item.timestamp, now: DebugClock.now) {
                        DoseElapsedLabel(timestamp: item.timestamp)
                    }
                }
                HStack(spacing: Spacing.xs) {
                    Text(CompoundEntryGrouping.ingredientCountLabel(ingredientCount))
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                    if !dynamicTypeSize.isAccessibilitySize, let route = sharedRoute {
                        ROAPill(route: route, size: .compact)
                    }
                    Spacer(minLength: 4)
                }
            }
        }
    }

    private var compactContent: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text(item.displayName)
                .sectionLabel()
                .lineLimit(1)
            Text(CompoundEntryGrouping.ingredientCountLabel(ingredientCount))
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
        }
    }

    private var stackedDots: some View {
        HStack(spacing: -3) {
            ForEach(Array(dotColors.enumerated()), id: \.offset) { _, color in
                LegendDot(color: color, size: .compact)
                    .overlay(Circle().strokeBorder(Theme.background, lineWidth: 1))
            }
        }
    }
}

extension EnvironmentValues {
    /// Set by an offscreen render of the timeline. An `ImageRenderer` has no
    /// backdrop to sample, so it draws Liquid Glass as an opaque smear of
    /// whatever lies under it; the bubbles take a card fill there instead.
    @Entry var rendersTimelineFlat = false
}

/// The volumetric recipe every glass surface on the strip shares — a whisper
/// of the substance color in the glass, a top-edge highlight that says "lit
/// from above", and a soft drop shadow that lifts the bubble off the lane.
enum TimelineGlass {
    /// Opacity of the substance color tinting a bubble's glass.
    static let tintOpacity = 0.06

    /// Opacity of the white top-edge highlight.
    static func highlightOpacity(colorScheme: ColorScheme) -> Double {
        colorScheme == .dark ? 0.12 : 0.25
    }

    /// Opacity of the drop shadow under a bubble.
    static func shadowOpacity(colorScheme: ColorScheme) -> Double {
        colorScheme == .dark ? 0.30 : 0.06
    }

    /// A top-down stroke gradient: the highlight at the top edge fading to
    /// `floor` (transparent by default) at the bottom.
    static func edgeHighlight(colorScheme: ColorScheme, floor: Color = .clear) -> LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(highlightOpacity(colorScheme: colorScheme)), floor],
            startPoint: .top,
            endPoint: .bottom,
        )
    }
}
