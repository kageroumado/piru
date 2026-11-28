// The timeline's dose bubble as one drawing (Piru/Views/Journal/TimelineDoseBubble.swift). A
// view on Android costs by its node count, and a bubble laid out from views is some forty nodes;
// the strip scrolls through hundreds. A bubble that shows nothing moving (a past dose: no
// elapsed time, no readout, no session mark) is drawn instead, to the pixel the views land on.

import SwiftUI

struct TimelineDrawnBubble {
    let name: String
    let dose: String
    /// The route its chip names; `nil` leaves the chip off.
    let route: RouteOfAdministration?
    let dotColor: Color
    let style: TimelineBubbleStyle
    let width: CGFloat
    let colorScheme: ColorScheme

    private var size: CGSize {
        CGSize(width: width, height: TimelineDoseBubble.height(for: style))
    }

    /// What TalkBack reads for the bubble: the texts its views would have held.
    var accessibilityText: String {
        [name, dose, route.map { String(localized: $0.localizedName) }].compactMap(\.self).joined(separator: ", ")
    }

    var view: some View {
        SizedCanvas { context in draw(in: &context) }
    }

    /// Where the bubble's content sits across it: every measure runs from the leading edge,
    /// which is the right one in a right-to-left layout.
    private struct Frame {
        let width: CGFloat
        let isRightToLeft: Bool
        let snapped: (CGFloat) -> CGFloat

        /// The left edge of a piece `width` wide that starts `offset` from the leading edge.
        func x(_ offset: CGFloat, width: CGFloat) -> CGFloat {
            isRightToLeft ? self.width - offset - width : offset
        }
    }

    /// The chevron symbol's size at the default text size; it grows with the text, as a symbol in a font does.
    private static let chevronSize: CGFloat = 11
    private static let chipHorizontalPadding = CapsuleChipSize.compact.horizontalPadding
    private static let chipVerticalPadding = CapsuleChipSize.compact.verticalPadding

    private func draw(in context: inout GraphicsContext) -> CGSize {
        // Compose lays every view out on whole pixels; so does every measure here.
        let snapped = context.snapped
        let rect = CGRect(x: 0, y: 0, width: snapped(size.width), height: snapped(size.height))

        let radius = TimelineDoseBubble.cornerRadius
        context.fill(RoundedRectangle(cornerRadius: radius).path(in: rect), with: .color(Color.platformSecondarySystemBackground))
        // Inset by hand: SkipFuseUI's `inset(by:)` leaves a shape's path where it was.
        context.stroke(
            RoundedRectangle(cornerRadius: radius - 0.25).path(in: rect.insetBy(dx: 0.25, dy: 0.25)),
            with: .linearGradient(
                Gradient(colors: [Color.white.opacity(TimelineGlass.highlightOpacity(colorScheme: colorScheme)), .clear]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY),
            ),
            lineWidth: 0.5,
        )

        let padding = snapped(Spacing.lg)
        let gap = snapped(Spacing.md)
        let frame = Frame(width: rect.width, isRightToLeft: context.isRightToLeft, snapped: snapped)
        let chevron = snapped(Self.chevronSize * context.fontScale)
        let chevronOffset = rect.width - padding - chevron
        let chevronRect = CGRect(
            x: frame.x(chevronOffset, width: chevron), y: snapped((rect.height - chevron) / 2), width: chevron, height: chevron,
        )
        drawChevron(in: chevronRect, pointsLeft: frame.isRightToLeft, context: &context)

        // The content's span, measured from the leading edge.
        let content = CGRect(x: padding, y: 0, width: chevronOffset - gap - padding, height: rect.height)
        switch style {
        case .full:
            drawFull(in: content, context: &context, frame: frame)
        case .compact:
            drawCompact(in: content, context: &context, frame: frame)
        }
        return rect.size
    }

    /// The dot, then the name over the dose and its route chip.
    private func drawFull(in content: CGRect, context: inout GraphicsContext, frame: Frame) {
        let snapped = frame.snapped
        let dot = snapped(LegendDot.Size.regular.diameter)
        context.fill(
            Path(ellipseIn: CGRect(x: frame.x(content.minX, width: dot), y: snapped((content.height - dot) / 2), width: dot, height: dot)),
            with: .color(dotColor),
        )
        let left = content.minX + dot + snapped(Spacing.md)
        let width = max(0, content.maxX - left)
        let bounds = CGSize(width: width, height: .infinity)

        let nameText = context.resolve(nameLabel)
        let nameSize = nameText.measure(in: bounds)

        var chipSize = CGSize.zero
        var chipText: GraphicsContext.ResolvedText?
        var chipTextSize = CGSize.zero
        if let route {
            let text = context.resolve(CanvasLabel(
                String(localized: route.localizedName).lowercased(),
                font: .style(CapsuleChipSize.compact.textStyle, weight: .semibold),
                color: route.tintTextColor,
            ))
            chipText = text
            chipTextSize = text.measure(in: CGSize(width: CGFloat.infinity, height: .infinity))
            chipSize = CGSize(
                width: chipTextSize.width + 2 * snapped(Self.chipHorizontalPadding),
                height: chipTextSize.height + 2 * snapped(Self.chipVerticalPadding),
            )
        }
        let chipGap = route == nil ? 0 : snapped(Spacing.xs)
        let doseText = context.resolve(doseLabel)
        let doseBounds = CGSize(width: max(0, width - chipGap - chipSize.width), height: .infinity)
        let doseSize = doseText.measure(in: doseBounds)

        let rowHeight = max(doseSize.height, chipSize.height)
        let top = snapped((content.height - (nameSize.height + snapped(Spacing.xxs) + rowHeight)) / 2)
        context.draw(nameText, in: CGRect(x: frame.x(left, width: nameSize.width), y: top, width: width, height: nameSize.height))

        let rowTop = top + nameSize.height + snapped(Spacing.xxs)
        context.draw(
            doseText,
            in: CGRect(
                x: frame.x(left, width: doseSize.width), y: rowTop + snapped((rowHeight - doseSize.height) / 2),
                width: doseBounds.width, height: doseSize.height,
            ),
        )
        if let route, let chipText {
            let chip = CGRect(
                x: frame.x(left + doseSize.width + chipGap, width: chipSize.width),
                y: rowTop + snapped((rowHeight - chipSize.height) / 2),
                width: chipSize.width,
                height: chipSize.height,
            )
            context.fill(Capsule().path(in: chip), with: .color(route.tintColor.opacity(Theme.Opacity.tint)))
            context.draw(
                chipText,
                at: CGPoint(x: chip.minX + snapped(Self.chipHorizontalPadding), y: chip.minY + snapped(Self.chipVerticalPadding)),
                anchor: .topLeading,
            )
        }
    }

    /// The name and the dose on one baseline; the dose keeps its width and the name gives way.
    private func drawCompact(in content: CGRect, context: inout GraphicsContext, frame: Frame) {
        let snapped = frame.snapped
        // The spacer between the texts and the chevron keeps its minimum, and the row's own gap.
        let width = max(0, content.width - snapped(Spacing.xs) - snapped(Spacing.md))
        let doseText = context.resolve(doseLabel)
        let doseSize = doseText.measure(in: CGSize(width: width, height: .infinity))
        let doseBaseline = doseText.firstBaseline(in: CGSize(width: width, height: .infinity))
        let nameBounds = CGSize(width: max(0, width - doseSize.width - snapped(Spacing.sm)), height: .infinity)
        let nameText = context.resolve(nameLabel)
        let nameSize = nameText.measure(in: nameBounds)
        let nameBaseline = nameText.firstBaseline(in: nameBounds)

        let ascent = max(nameBaseline, doseBaseline)
        let height = ascent + max(nameSize.height - nameBaseline, doseSize.height - doseBaseline)
        let top = snapped((content.height - height) / 2)
        context.draw(
            nameText,
            in: CGRect(
                x: frame.x(content.minX, width: nameSize.width), y: top + ascent - nameBaseline,
                width: nameBounds.width, height: nameSize.height,
            ),
        )
        context.draw(
            doseText,
            in: CGRect(
                x: frame.x(content.minX + nameSize.width + snapped(Spacing.sm), width: doseSize.width), y: top + ascent - doseBaseline,
                width: doseSize.width, height: doseSize.height,
            ),
        )
    }

    /// In the tint: the bubble is a menu button's label, and SkipUI's `Menu` with a primary
    /// action colors its label as a tinted button whatever the button style.
    private var nameLabel: CanvasLabel {
        CanvasLabel(name, font: .style(.subheadline, weight: .semibold), color: .accentColor)
    }

    private var doseLabel: CanvasLabel {
        CanvasLabel(dose, font: .style(.footnote), color: Theme.secondaryLabel)
    }

    /// The disclosure chevron, matched to the `chevron.right` symbol a laid-out bubble shows at
    /// caption size: its outline as a round-capped stroke, and its color. SkipUI tints a bundled
    /// symbol twice, the vector's fill and then the icon, so a symbol in the tertiary label
    /// (60 % of the secondary) shows at 36 %. Compose turns the symbol in a right-to-left
    /// layout, where it points left.
    private func drawChevron(in rect: CGRect, pointsLeft: Bool, context: inout GraphicsContext) {
        let weight = rect.width * 0.138
        func x(_ fraction: CGFloat) -> CGFloat {
            rect.minX + rect.width * (pointsLeft ? 1 - fraction : fraction)
        }
        var path = Path()
        path.move(to: CGPoint(x: x(0.241), y: rect.minY + weight / 2))
        path.addLine(to: CGPoint(x: x(0.69), y: rect.midY))
        path.addLine(to: CGPoint(x: x(0.241), y: rect.maxY - weight / 2))
        context.stroke(
            path,
            with: .color(Theme.secondaryLabel.opacity(0.36)),
            style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round),
        )
    }
}

extension EnvironmentValues {
    /// The width the strip gives its bubbles. A bubble of known width can be drawn; elsewhere
    /// (the list layout) a bubble takes the width of its row and is laid out from views.
    @Entry var timelineBubbleWidth: CGFloat?
}
