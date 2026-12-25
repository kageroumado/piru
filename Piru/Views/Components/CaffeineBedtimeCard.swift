import SwiftUI

/// Displays modeled caffeine remaining at the user's configured bedtime, an
/// elimination timeline through bedtime + 6 h with a vertical bedtime marker,
/// `< 50 mg` / `< 25 mg` clearance projections, and an inline bedtime adjuster.
struct CaffeineBedtimeCard: View {
    let estimate: CaffeineBedtimeEstimate
    let accent: Color
    @Binding var bedtimeMinutes: Int
    /// When `true`, renders bare content suitable for a `List` `Section` row
    /// without nesting a second `.themeCard()` container.
    var embeddedInSection = false

    @State private var isEditingBedtime = false

    private var bedtimeClockText: String {
        CaffeineBedtimeEstimate.formatClockMinutes(estimate.bedtimeMinutes)
    }

    private var bedtimeDateBinding: Binding<Date> {
        Binding(
            get: {
                let calendar = Calendar.current
                let start = calendar.startOfDay(for: Date.now)
                let clamped = ((bedtimeMinutes % 1_440) + 1_440) % 1_440
                return calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: start)
                    ?? start.addingTimeInterval(Double(clamped) * 60)
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let total = (comps.hour ?? 23) * 60 + (comps.minute ?? 0)
                bedtimeMinutes = min(max(total, 0), 1_439)
            },
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            headerRow
            if isEditingBedtime {
                bedtimeEditor
            }
            headlineRow
            timelineCanvas
            milestonesRow
            footerCaption
        }
        .padding(embeddedInSection ? 0 : Spacing.xl)
        .padding(.vertical, embeddedInSection ? Spacing.xs : 0)
        .themeCard(enabled: !embeddedInSection)
    }

    // MARK: - Subviews

    private var headerRow: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "moon.stars.fill")
                .font(.subheadline)
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text("Bedtime Caffeine")
                .sectionLabel()
                .foregroundStyle(.primary)
            Spacer(minLength: 6)
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    isEditingBedtime.toggle()
                }
            } label: {
                HStack(spacing: Spacing.xxs) {
                    Text("Bedtime \(bedtimeClockText)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                    Image(systemName: isEditingBedtime ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(accent)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, 4)
                .background(accent.opacity(0.14), in: skinChipShape())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Adjust bedtime"))
            .accessibilityValue(Text(verbatim: bedtimeClockText))
        }
    }

    private var bedtimeEditor: some View {
        HStack {
            DatePicker(
                "Usual bedtime",
                selection: bedtimeDateBinding,
                displayedComponents: .hourAndMinute,
            )
            .font(.subheadline)
            .tint(Theme.accent)
            Spacer(minLength: 8)
            Button("Done") {
                withAnimation(.snappy(duration: 0.2)) {
                    isEditingBedtime = false
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: Theme.CornerRadius.input, style: .continuous))
    }

    private var headlineRow: some View {
        let bedtimeMg = Int(estimate.remainingAtBedtimeMg.rounded())
        let pct = Int(estimate.percentRemainingAtBedtime.rounded())

        return HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Estimated at \(bedtimeClockText)")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                Text(verbatim: "\(bedtimeMg) mg")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(bedtimeMg >= Int(CaffeineBedtimeEstimate.lowThresholdMg) ? Color.cautionText : accent)
                    .monospacedDigit()
            }
            Spacer(minLength: 6)
            if estimate.todayIntakeMg > 0 {
                Text("\(pct)% of \(estimate.todayIntakeMg.doseFormatted) mg")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: skinChipShape())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Estimated \(bedtimeMg) mg of caffeine remaining at bedtime, \(bedtimeClockText)"))
    }

    private var timelineCanvas: some View {
        let points = estimate.curvePoints
        let maxMg = max(60, (points.map(\.remainingMg).max() ?? 0) * 1.15)
        let start = points.first?.date ?? estimate.now
        let end = points.last?.date ?? estimate.bedtime.addingTimeInterval(CaffeineBedtimeEstimate.postBedtimeHorizonHours * 3_600)
        let span = max(60, end.timeIntervalSince(start))
        let clockLabel = bedtimeClockText

        return Canvas { context, size in
            let inset: CGFloat = 6
            let topInset: CGFloat = 22
            let labelAreaHeight: CGFloat = 18
            let graphWidth = size.width - inset * 2
            let graphHeight = size.height - labelAreaHeight - topInset
            guard graphHeight > 0, points.count > 1 else { return }
            let baseline = topInset + graphHeight

            func xPos(_ date: Date) -> CGFloat {
                let frac = min(1, max(0, date.timeIntervalSince(start) / span))
                return inset + CGFloat(frac) * graphWidth
            }

            func yPos(_ mg: Double) -> CGFloat {
                let frac = min(1, max(0, mg / maxMg))
                return topInset + graphHeight - CGFloat(frac) * graphHeight * 0.92
            }

            // 50 mg reference hairline
            if maxMg >= CaffeineBedtimeEstimate.lowThresholdMg {
                let y50 = yPos(CaffeineBedtimeEstimate.lowThresholdMg)
                var refLine = Path()
                refLine.move(to: CGPoint(x: inset, y: y50))
                refLine.addLine(to: CGPoint(x: inset + graphWidth, y: y50))
                context.stroke(refLine, with: .color(.primary.opacity(0.14)), style: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))

                let refLabel = Text(verbatim: "50 mg")
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.legibleOpacity(Theme.Opacity.muted))
                context.draw(context.resolve(refLabel), at: CGPoint(x: inset + graphWidth - 2, y: y50 - 1), anchor: .bottomTrailing)
            }

            // Filled curve + stroke
            var fill = Path()
            fill.move(to: CGPoint(x: xPos(points[0].date), y: baseline))
            for pt in points {
                fill.addLine(to: CGPoint(x: xPos(pt.date), y: yPos(pt.remainingMg)))
            }
            fill.addLine(to: CGPoint(x: xPos(points[points.count - 1].date), y: baseline))
            fill.closeSubpath()
            context.fill(fill, with: .color(accent.opacity(0.18)))

            var stroke = Path()
            for (idx, pt) in points.enumerated() {
                let p = CGPoint(x: xPos(pt.date), y: yPos(pt.remainingMg))
                if idx == 0 { stroke.move(to: p) } else { stroke.addLine(to: p) }
            }
            context.stroke(stroke, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))

            // Vertical dashed bedtime marker + non-clipping label
            let bedX = xPos(estimate.bedtime)
            let bedY = yPos(estimate.remainingAtBedtimeMg)
            var bedLine = Path()
            bedLine.move(to: CGPoint(x: bedX, y: topInset))
            bedLine.addLine(to: CGPoint(x: bedX, y: baseline))
            context.stroke(bedLine, with: .color(Theme.accent.opacity(0.75)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

            let bedDotSize: CGFloat = 7
            let bedDot = Path(ellipseIn: CGRect(x: bedX - bedDotSize / 2, y: bedY - bedDotSize / 2, width: bedDotSize, height: bedDotSize))
            context.fill(bedDot, with: .color(Theme.accent))
            context.stroke(bedDot, with: .color(.white.opacity(0.95)), lineWidth: 1.25)

            let resolvedBed = context.resolve(
                Text("Bedtime \(clockLabel)")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent),
            )
            let bedSize = resolvedBed.measure(in: CGSize(width: graphWidth, height: 18))
            let clampedBedX = min(max(bedX, inset + bedSize.width / 2), inset + graphWidth - bedSize.width / 2)
            context.draw(resolvedBed, at: CGPoint(x: clampedBedX, y: 10), anchor: .center)

            // Current time ("now") dot
            let nowX = xPos(estimate.now)
            let nowY = yPos(estimate.currentRemainingMg)
            let nowDotSize: CGFloat = 6
            let nowDot = Path(ellipseIn: CGRect(x: nowX - nowDotSize / 2, y: nowY - nowDotSize / 2, width: nowDotSize, height: nowDotSize))
            context.fill(nowDot, with: .color(accent))
            context.stroke(nowDot, with: .color(.white.opacity(0.9)), lineWidth: 1)

            // Clock-time x-axis ticks (5 evenly spaced marks)
            let tickCount = 4
            let labelY = topInset + graphHeight + labelAreaHeight / 2 + 1
            for i in 0 ... tickCount {
                let tickDate = start.addingTimeInterval(Double(i) / Double(tickCount) * span)
                let x = inset + CGFloat(Double(i) / Double(tickCount)) * graphWidth
                let tickText = tickDate.formatted(.dateTime.hour())
                let resolved = context.resolve(
                    Text(verbatim: tickText)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary.legibleOpacity(Theme.Opacity.dimmed)),
                )
                let anchor: UnitPoint = i == 0 ? .leading : (i == tickCount ? .trailing : .center)
                context.draw(resolved, at: CGPoint(x: x, y: labelY), anchor: anchor)
            }
        }
        .frame(height: 140)
        .padding(Spacing.md)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: Theme.CornerRadius.container, style: .continuous))
        .accessibilityHidden(true)
    }

    private var milestonesRow: some View {
        HStack(spacing: Spacing.md) {
            if estimate.todayIntakeMg > 0 {
                statColumn(title: "Today", value: "\(estimate.todayIntakeMg.doseFormatted) mg")
            }
            statColumn(
                title: "< 50 mg",
                value: thresholdText(alreadyBelow: estimate.isAlreadyBelow50Mg, date: estimate.timeBelow50Mg),
            )
            statColumn(
                title: "< 25 mg",
                value: thresholdText(alreadyBelow: estimate.isAlreadyBelow25Mg, date: estimate.timeBelow25Mg),
            )
        }
    }

    private func statColumn(title: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
            Text(verbatim: value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func thresholdText(alreadyBelow: Bool, date: Date?) -> String {
        if alreadyBelow {
            return String(localized: "Already below")
        }
        guard let date else { return "—" }
        return SessionBodyLoadModel.milestoneText(date, now: estimate.now)
    }

    private var footerCaption: some View {
        Text("Estimate from caffeine's ~\(SubstanceEliminationCurve.formatDuration(estimate.halfLifeMinutes)) modeled half-life. Individual clearance varies.")
            .font(.caption2)
            .foregroundStyle(Theme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Narrow-boundary wrapper for ``InYourBodyView`` so bedtime edits observe
/// ``UserProfileStore`` here without subscribing the whole scroll view.
struct CaffeineBedtimeLiveCard: View {
    let estimate: CaffeineBedtimeEstimate
    let accent: Color

    @State private var profile = UserProfileStore.shared

    var body: some View {
        CaffeineBedtimeCard(
            estimate: estimate,
            accent: accent,
            bedtimeMinutes: Binding(
                get: { profile.effectiveBedtimeMinutes },
                set: { profile.setBedtimeMinutes($0) },
            ),
        )
    }
}

/// Self-hiding section surfaced on the Caffeine substance page whenever the user
/// has active caffeine today, with inline bedtime adjustment.
struct CaffeineBedtimeDetailSection: View {
    let historyEntries: [DoseEntry]
    let accent: Color

    @State private var profile = UserProfileStore.shared

    var body: some View {
        if let estimate = CaffeineBedtimeEstimate.from(
            entries: historyEntries,
            bedtimeMinutes: profile.effectiveBedtimeMinutes,
        ) {
            Section {
                CaffeineBedtimeCard(
                    estimate: estimate,
                    accent: accent,
                    bedtimeMinutes: Binding(
                        get: { profile.effectiveBedtimeMinutes },
                        set: { profile.setBedtimeMinutes($0) },
                    ),
                    embeddedInSection: true,
                )
            }
        }
    }
}
