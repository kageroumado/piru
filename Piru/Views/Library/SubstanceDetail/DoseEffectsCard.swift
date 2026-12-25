import SwiftUI

/// **Dose & duration** — the ladder, the curve, and the phase table.
///
/// Keep this card and the Effects section separate: merging them into one
/// dial-driven card strands the Effects section with nothing but a source line
/// and leaves the per-band **frequency** data ("most reported at this dose")
/// nowhere to live. Each does the job it is shaped for. **Here: the grid**,
/// five tiers side by side, which is how you read a reference and compare tiers
/// against each other. **In Effects: the dial**, which is how you ask "what
/// does *this* dose feel like" and get an answer that changes as you drag. One
/// scale, two questions, two instruments.
struct DoseEffectsCard: View {
    let unit: String
    let doses: DoseRange?
    let duration: DurationProfile?
    var releaseWindow: String?
    var elementalFraction: Double?
    var showsDoseLadder = true
    var showsDuration = true
    var regimeLabel: DoseContext = .unknown
    var accent: Color = Theme.accent
    /// Category used to shape the drawn curve, via
    /// ``DurationProfile/fillingMissingPhases(for:)``. `nil` draws the raw phases.
    ///
    /// The curve and the numeric trio deliberately read from *different*
    /// profiles. The trio is a reference table and must stay verbatim source
    /// data. The curve is a shape, and a source that publishes only `onset` and
    /// `total` gives it no shape at all — `phaseBoundaries` then sums the
    /// present phases and collapses a 12 h profile into a ~1 h spike that
    /// contradicts the "12 h" printed directly beneath it. About a third of the
    /// bundled route profiles diverge this way, so the curve fills and only the
    /// trio stays raw.
    var curveCategory: SubstanceCategory?
    /// Route name shown on the compact single-tier dose card (e.g., OTC ibuprofen).
    var routeLabel: String?
    /// Active brand name and measured effect course when a formulation is selected.
    var selectedBrandName: String?
    var measuredCourse: [EffectCourseSample] = []
    /// Scoped food shift (generic when on base substance, or specific to the selected brand).
    var foodShift: FoodShiftInsight?
    /// Tier the user tapped, overriding the model's reference tier. Card-local
    /// and deliberately not persisted — it answers "what does Strong mean here?"
    /// in the moment, and should read as Common again next visit.
    @State private var selected: Int?
    /// The phase table grows in place rather than unfolding a disclosure.
    @State private var phasesExpanded = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasDosage: Bool {
        showsDoseLadder && (doses?.hasAnyValue ?? false)
    }
    private var hasDuration: Bool {
        showsDuration && duration != nil
    }

    private var tiers: DoseTierStripModel? {
        doses.map { DoseTierStripModel(doses: $0, unit: unit) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxl) {
            if hasDosage {
                doseBlock
            }
            if hasDuration, let duration {
                if hasDosage { Divider() }
                durationBlock(duration)
            }
            if let releaseWindow {
                if hasDosage || hasDuration { Divider() }
                releaseBlock(releaseWindow)
            }
            if let foodShift {
                FoodShiftInlineBadge(food: foodShift, accent: accent)
            }
        }
        .padding(.vertical, Spacing.xs)
        #if DEBUG
            .task { selected = ScreenshotTour.takeStagedChart(\.doseTier) ?? selected }
        #endif
    }

    // MARK: - Dose (the tier grid)

    private var doseBlock: some View {
        let tiers = self.tiers
        let populatedCount = tiers?.tiers.filter { $0.fullValue != nil }.count ?? 0
        let activeTier = tiers.map { min(max(selected ?? $0.selectedID, 0), 4) }
        return VStack(alignment: .leading, spacing: 14) {
            if populatedCount <= 2, let tiers, let only = tiers.tiers.first(where: { $0.fullValue != nil }), let fullValue = only.fullValue {
                HStack(spacing: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        if let routeLabel {
                            Text("\(routeLabel) · Typical dose", comment: "Compact single-tier dose header")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.secondaryLabel)
                        } else {
                            Text("Typical dose", comment: "Compact single-tier dose header without route")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                        Text(verbatim: fullValue)
                            .font(.piru(.title3, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.primary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(
                    Color.platformTertiarySystemFill,
                    in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner),
                )
                .accessibilityElement(children: .combine)
            } else {
                if let tiers, let activeTier, let selectedTier = tiers.tier(activeTier) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(selectedTier.name)
                            .font(.piru(.title3, weight: .bold))
                        Spacer(minLength: 8)
                        Text(selectedTier.fullValue)
                            .font(.system(.title2, design: .rounded).weight(.heavy).monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                    // Without an identity the two Texts cross-fade into each other
                    // on tap, which reads as a glitch rather than a value change.
                    .id(activeTier)
                    .transition(.opacity)
                }

                // The grid, not the dial. The dial lives in Effects, where the
                // question it answers ("what does this dose feel like?") is asked —
                // here the five tiers are a *reference*, read at a glance and
                // compared against each other, which a table does better than an arc.
                if let tiers, let activeTier {
                    DoseTierStrip(tiers: tiers, selectedID: activeTier, accent: accent) { id in
                        withAnimation(.snappy(duration: 0.18)) { selected = id }
                    }
                }
            }

            if regimeLabel == .recreational { regimeBadge }

            if let elementalFraction {
                Label {
                    elementalPercentCaption(elementalFraction)
                } icon: {
                    Image(systemName: "atom").imageScale(.small)
                        .accessibilityHidden(true)
                }
                .captionSecondary()
            }

            if let doses { disclaimer(for: doses) }
        }
    }

    private var regimeBadge: some View {
        Label {
            Text("Recreational doses, not a prescribed amount")
        } icon: {
            Image(systemName: "person.fill.questionmark").imageScale(.small)
                .accessibilityHidden(true)
        }
        .captionSecondary()
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func disclaimer(for doses: DoseRange) -> some View {
        if unit.localizedCaseInsensitiveContains("THC") {
            THCContentNote()
        } else {
            switch DoseLadder(range: doses, unit: unit).dosingPrecision {
            case .critical: VolumetricDosingDisclaimer()
            case .recommended: PreciseScaleNote()
            case .none: EmptyView()
            }
        }
    }

    // MARK: - Duration (curve + growing phase table)

    private func durationBlock(_ duration: DurationProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if let brand = selectedBrandName, measuredCourse.count >= 2 {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack {
                        Text("\(brand) release", comment: "Measured release curve header for selected brand")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                        Spacer()
                        if let total = duration.displayTotal?.compactString {
                            Text(verbatim: total)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(accent)
                        }
                    }
                    MeasuredCourseCurve(samples: measuredCourse, accent: accent)
                        .frame(height: 68)
                }
            } else if let boundaries = DurationCurveView.boundaries(for: duration, category: curveCategory) {
                DurationCurveView(boundaries: boundaries, accent: accent)
                    .frame(height: 74)
                    .frame(maxWidth: .infinity)
                    .clipped()
            }
            phaseTable(duration)
        }
    }

    /// Phases beyond onset/peak/total: come-up, offset, afterglow.
    private func foldedPhases(_ duration: DurationProfile) -> Bool {
        duration.comeup != nil || duration.offset != nil || duration.afterglow != nil
    }

    /// The trio, which **grows into** the full phase table on tap rather than
    /// unfolding a separate disclosure below itself. One surface, two depths.
    private func phaseTable(_ duration: DurationProfile) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                trioCell("Onset", duration.onset)
                trioDivider
                trioCell("Peak", duration.peak ?? duration.comeup)
                trioDivider
                trioCell("Total", duration.displayTotal)
            }

            if foldedPhases(duration) {
                if phasesExpanded {
                    VStack(spacing: Spacing.md) {
                        DurationPhaseRows(duration: duration)
                    }
                    .padding(.horizontal, Spacing.xl)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, Spacing.xs)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Color.primary.opacity(Theme.Opacity.hairline)).frame(height: 1)
                    }
                }
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        phasesExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: Spacing.xs) {
                        Text(phasesExpanded ? "Fewer" : "All phases")
                        Image(systemName: phasesExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var trioDivider: some View {
        Rectangle().fill(Color.primary.opacity(Theme.Opacity.hairline)).frame(width: 1, height: 40)
    }

    private func trioCell(_ name: LocalizedStringKey, _ range: DurationRange?) -> some View {
        VStack(spacing: 3) {
            Text(range?.compactString ?? "—")
                .font(.system(.headline, design: .rounded).weight(.heavy).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, Spacing.xs)
            Text(name)
                .scaledSystemFont(size: 9, weight: .bold, relativeTo: .caption2)
                .textCase(.uppercase).tracking(0.5)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xl)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Release window (extended-release)

    private func releaseBlock(_ window: String) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Duration of action")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                Text(window)
                    .font(.piru(.headline, design: .rounded, weight: .semibold))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MeasuredCourseCurve: View {
    let samples: [EffectCourseSample]
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            guard samples.count >= 2 else { return }
            let maxM = max(samples.map(\.minutes).max() ?? 720, 60)
            let maxE = max(samples.map(\.effect).max() ?? 1.0, 0.1)
            var line = Path()
            var area = Path()
            for (idx, sample) in samples.enumerated() {
                let xPos = CGFloat(sample.minutes / maxM) * size.width
                let yPos = size.height - CGFloat(sample.effect / maxE) * (size.height - 10) - 4
                if idx == 0 {
                    line.move(to: CGPoint(x: xPos, y: yPos))
                    area.move(to: CGPoint(x: xPos, y: size.height))
                    area.addLine(to: CGPoint(x: xPos, y: yPos))
                } else {
                    line.addLine(to: CGPoint(x: xPos, y: yPos))
                    area.addLine(to: CGPoint(x: xPos, y: yPos))
                }
            }
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.closeSubpath()
            ctx.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.32), accent.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height),
                ),
            )
            ctx.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
