import SwiftUI

/// Visual "In Your Body" pharmacokinetics and active-metabolite clearance card.
///
/// Combines cross-route absorption bars, a dual-curve clearance chart (parent + dashed
/// longer-lived active metabolite tail), deduplicated active/inactive metabolites, and a
/// collapsed per-study citation disclosure so no PK evidence is lost.
struct InYourBodyDetailSection: View {
    let substance: Substance
    let model: SubstanceDetailModel
    let policy: DisclosurePolicy
    let onGlossary: (PharmacologyGlossarySheet.Topic) -> Void

    @State private var isExpanded: Bool?
    @State private var showStudyDetails = false
    @Environment(\.appNavigator) private var navigator
    @Environment(\.colorScheme) private var colorScheme

    private var insights: SubstanceDetailInsights {
        model.detailInsights
    }

    private var routesWithBio: [DetailPKRouteInsight] {
        insights.pkRoutes.filter { $0.bioavailabilityPct != nil }
    }

    private var hasGeneticSplit: Bool {
        routesWithBio.contains { $0.phenotypeTag != nil }
    }

    private var hasVisualBody: Bool {
        !routesWithBio.isEmpty
            || insights.halfLifeMinutes != nil
            || !insights.activeMetabolites.isEmpty
            || !insights.inactiveMetabolites.isEmpty
    }

    private var hasStudyDetails: Bool {
        !model.pkRoutes.isEmpty || !model.concentrationThresholds.isEmpty
    }

    private var defaultExpanded: Bool {
        policy.mechanismDefaultExpanded
    }

    private var expandedBinding: Binding<Bool> {
        Binding(
            get: { isExpanded ?? defaultExpanded },
            set: { isExpanded = $0 },
        )
    }

    private var categoryTextColor: Color {
        colorScheme == .dark ? substance.category.color : substance.category.labelColor
    }

    var body: some View {
        if hasVisualBody || hasStudyDetails {
            if defaultExpanded {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        HStack(spacing: Spacing.sm) {
                            Text("In Your Body")
                                .sectionLabel()
                            Button {
                                onGlossary(.pharmacokinetics)
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("What do these mean?")
                            Spacer(minLength: 6)
                            if let halfLife = insights.formattedHalfLife {
                                Text("Half-life \(halfLife)", comment: "Half-life badge on In Your Body card")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(categoryTextColor)
                            }
                        }
                        cardBody
                    }
                }
            } else {
                CollapsibleSection(
                    "In Your Body",
                    onInfo: { onGlossary(.pharmacokinetics) },
                    isExpanded: expandedBinding,
                ) {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        cardBody
                    }
                    .padding(.top, Spacing.sm)
                }
            }
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        if !routesWithBio.isEmpty {
            absorptionBlock
        }

        if let halfLife = insights.halfLifeMinutes {
            if !routesWithBio.isEmpty { Divider().opacity(0.45) }
            DualDecayChart(
                parentName: substance.displayTitle,
                parentHalfLifeMinutes: halfLife,
                longestMetabolite: insights.longestActiveMetabolite,
                isNonlinear: insights.isNonlinearClearance,
                accent: substance.category.color,
            )
        }

        if !insights.activeMetabolites.isEmpty || !insights.inactiveMetabolites.isEmpty {
            if !routesWithBio.isEmpty || insights.halfLifeMinutes != nil {
                Divider().opacity(0.45)
            }
            MetaboliteFlowStrip(
                active: insights.activeMetabolites,
                inactive: insights.inactiveMetabolites,
                accent: substance.category.color,
                labelColor: categoryTextColor,
                onSelectDrug: { name in
                    navigator.push(.substance(name: name))
                },
            )
        }

        if hasStudyDetails {
            Divider().opacity(0.45)
            studyDetailsFold
        }
    }

    private var absorptionBlock: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("ABSORBED INTO BLOOD")
                .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                .foregroundStyle(Theme.secondaryLabel)

            ForEach(routesWithBio) { route in
                let pct = min(100, max(0, route.bioavailabilityPct ?? 0))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Spacing.xs) {
                        Text(routeLabel(for: route))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 6)
                        Text(verbatim: "\(Int(pct.rounded()))%")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(categoryTextColor)
                        if let tmax = route.tmaxMinutes {
                            let peak = SubstanceDetailInsights.formatDurationMinutes(tmax)
                            Text("· blood peak \(peak)", comment: "Time to peak plasma concentration")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                    }
                    BioPercentBar(percent: pct, accent: substance.category.color)
                        .frame(height: 8)
                }
                .accessibilityElement(children: .combine)
            }

            if hasGeneticSplit {
                Text("Depends on CYP2D6 genetics — varies sharply between people.")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func routeLabel(for route: DetailPKRouteInsight) -> String {
        let base = route.routeEnum.map { String(localized: $0.localizedName) } ?? route.route.capitalized
        guard let tag = route.phenotypeTag else { return base }
        if tag.contains("Poor") {
            return "\(base) (\(String(localized: "slow CYP2D6")))"
        }
        if tag.contains("Extensive") {
            return "\(base) (\(String(localized: "typical CYP2D6")))"
        }
        return "\(base) (\(tag))"
    }

    private var studyDetailsFold: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { showStudyDetails.toggle() }
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text(showStudyDetails ? "Hide study details" : "Show PK study details")
                        .font(.caption.weight(.semibold))
                    Image(systemName: showStudyDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)

            if showStudyDetails {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    ForEach(model.pkRoutes) { row in
                        PKRouteRow(hit: row.hit, studyCount: row.studyCount, accent: substance.category.color)
                        if row.id != model.pkRoutes.last?.id { Divider() }
                    }
                    if !model.concentrationThresholds.isEmpty {
                        if !model.pkRoutes.isEmpty { Divider() }
                        ForEach(model.concentrationThresholds) { hit in
                            ConcentrationThresholdRow(hit: hit, accent: substance.category.color)
                            if hit.id != model.concentrationThresholds.last?.id { Divider() }
                        }
                    }
                }
            }
        }
    }
}

/// Shared horizontal fill bar used for bioavailability percentages and calibrated receptor strengths.
struct BioPercentBar: View {
    let percent: Double
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            let bg = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
            ctx.fill(bg, with: .color(.primary.opacity(Theme.Opacity.tint)))
            let width = max(6, size.width * CGFloat(min(100, max(0, percent)) / 100.0))
            let fg = Path(roundedRect: CGRect(x: 0, y: 0, width: width, height: size.height), cornerRadius: size.height / 2)
            ctx.fill(fg, with: .color(accent.opacity(percent >= 50 ? 0.92 : 0.58)))
        }
    }
}

/// Plots parent exponential clearance and overlays a dashed tail when an active metabolite
/// outlives the parent (e.g., Norfluoxetine 8.6d on Fluoxetine 2d → ~5–6 wk washout).
private struct DualDecayChart: View {
    let parentName: String
    let parentHalfLifeMinutes: Double
    let longestMetabolite: DetailMetaboliteInsight?
    let isNonlinear: Bool
    let accent: Color

    private var effectiveClearanceMinutes: Double {
        max(parentHalfLifeMinutes, longestMetabolite?.halfLifeMinutes ?? 0) * 5.0
    }

    private var isFluoxetine: Bool {
        parentName.caseInsensitiveCompare("Fluoxetine") == .orderedSame
    }

    var body: some View {
        let halfText = SubstanceDetailInsights.formatDurationMinutes(parentHalfLifeMinutes)
        let clearText = SubstanceDetailInsights.formatDurationMinutes(effectiveClearanceMinutes)

        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("HOW LONG IT STAYS IN YOUR BODY")
                .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                .foregroundStyle(Theme.secondaryLabel)

            DualDecayCanvas(
                parentHalfLifeMinutes: parentHalfLifeMinutes,
                metaboliteHalfLifeMinutes: longestMetabolite?.halfLifeMinutes,
                effectiveClearanceMinutes: effectiveClearanceMinutes,
                accent: accent,
            )
            .frame(height: 60)
            .accessibilityHidden(true)

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("50% left (\(parentName))", comment: "Parent half-life caption below decay curve")
                        .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(verbatim: halfText)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.primary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(longestMetabolite != nil ? "Active drug cleared" : "Mostly clear")
                        .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(verbatim: isFluoxetine ? "~5–6 wk" : "~\(clearText)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(longestMetabolite != nil ? Color.cautionText : Theme.secondaryLabel)
                }
            }

            if let met = longestMetabolite, let metHL = met.halfLifeMinutes {
                HStack(alignment: .top, spacing: Spacing.sm) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.cautionAccent)
                        .frame(width: 12, height: 2)
                        .padding(.top, Spacing.sm)
                        .accessibilityHidden(true)
                    if isFluoxetine {
                        Text("Norfluoxetine (8.6d half-life) keeps working ~5–6 wk — which is why MAOIs require a 5-week wait after stopping.")
                            .font(.caption2)
                            .foregroundStyle(Color.cautionText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        let metHalfText = SubstanceDetailInsights.formatDurationMinutes(metHL)
                        Text("\(met.name) stays active (\(metHalfText) half-life) — drives full washout.", comment: "Active metabolite washout note")
                            .font(.caption2)
                            .foregroundStyle(Color.cautionText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if isNonlinear {
                Text("Clears slower with repeated doses (self-blocking enzyme kinetics).")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct DualDecayCanvas: View {
    let parentHalfLifeMinutes: Double
    let metaboliteHalfLifeMinutes: Double?
    let effectiveClearanceMinutes: Double
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            let width = size.width
            let height = size.height - 10
            guard width > 10, height > 10 else { return }
            let totalSpan = effectiveClearanceMinutes
            let steps = 48

            var parentLine = Path()
            var parentFill = Path()
            for idx in 0 ... steps {
                let frac = Double(idx) / Double(steps)
                let time = frac * totalSpan
                let level = pow(0.5, time / parentHalfLifeMinutes)
                let xPos = CGFloat(frac) * width
                let yPos = height * CGFloat(1.0 - level) + 4
                if idx == 0 {
                    parentLine.move(to: CGPoint(x: xPos, y: yPos))
                    parentFill.move(to: CGPoint(x: xPos, y: height + 4))
                    parentFill.addLine(to: CGPoint(x: xPos, y: yPos))
                } else {
                    parentLine.addLine(to: CGPoint(x: xPos, y: yPos))
                    parentFill.addLine(to: CGPoint(x: xPos, y: yPos))
                }
            }
            parentFill.addLine(to: CGPoint(x: width, y: height + 4))
            parentFill.closeSubpath()
            ctx.fill(
                parentFill,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.28), accent.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: height + 4),
                ),
            )
            ctx.stroke(parentLine, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))

            if let metHL = metaboliteHalfLifeMinutes, metHL > parentHalfLifeMinutes {
                var metLine = Path()
                for idx in 0 ... steps {
                    let frac = Double(idx) / Double(steps)
                    let time = frac * totalSpan
                    let rise = 1.0 - pow(0.5, time / (parentHalfLifeMinutes * 0.6))
                    let decay = pow(0.5, time / metHL)
                    let level = min(0.85, rise * decay * 1.15)
                    let xPos = CGFloat(frac) * width
                    let yPos = height * CGFloat(1.0 - level) + 4
                    if idx == 0 {
                        metLine.move(to: CGPoint(x: xPos, y: yPos))
                    } else {
                        metLine.addLine(to: CGPoint(x: xPos, y: yPos))
                    }
                }
                ctx.stroke(
                    metLine,
                    with: .color(Color.cautionAccent),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, dash: [4, 3]),
                )
            }

            let xHalf = CGFloat(min(0.85, parentHalfLifeMinutes / totalSpan)) * width
            let yHalf = height * 0.50 + 4
            ctx.fill(
                Path(ellipseIn: CGRect(x: xHalf - 3.5, y: yHalf - 3.5, width: 7, height: 7)),
                with: .color(accent),
            )
        }
    }
}

private struct MetaboliteFlowStrip: View {
    let active: [DetailMetaboliteInsight]
    let inactive: [DetailMetaboliteInsight]
    let accent: Color
    let labelColor: Color
    let onSelectDrug: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("WHAT IT TURNS INTO")
                .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                .foregroundStyle(Theme.secondaryLabel)

            ForEach(active.prefix(3)) { met in
                let targetSubstance = SubstanceLibrary.lookup(met.name)
                if let targetSubstance {
                    Button { onSelectDrug(targetSubstance.name) } label: {
                        activeRow(met, showChevron: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    activeRow(met, showChevron: false)
                }
            }

            if let mainInactive = inactive.first {
                HStack(spacing: Spacing.sm) {
                    Text("Inactive")
                        .scaledSystemFont(size: 10, weight: .medium, relativeTo: .caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.xxs)
                        .background(Color.platformTertiarySystemFill, in: skinChipShape())
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiaryLabel)
                        .accessibilityHidden(true)
                    Text(verbatim: mainInactive.name)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                    Spacer()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func activeRow(_ met: DetailMetaboliteInsight, showChevron: Bool) -> some View {
        HStack(spacing: Spacing.sm) {
            if let trigger = met.combinationTrigger {
                Text(verbatim: "+ \(trigger)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.cautionText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.cautionAccent.opacity(Theme.Opacity.tint), in: skinChipShape())
            } else {
                Text("Active")
                    .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(labelColor)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xxs)
                    .background(accent.opacity(Theme.Opacity.tint), in: skinChipShape())
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
            Text(verbatim: met.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let halfLife = met.halfLifeMinutes {
                Text(verbatim: SubstanceDetailInsights.formatDurationMinutes(halfLife))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
            }
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
