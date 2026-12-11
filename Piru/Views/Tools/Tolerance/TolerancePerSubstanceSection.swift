import SwiftUI

/// One logged substance's tolerance readout: **every** mechanism class it drives (MDMA touches DAT/NET,
/// SERT and 5-HT2A, each with its own level), highest-severity first, plus its dose history. Only
/// substances the model actually scored appear — the "can't predict yet" set stays in its own section.
struct ToleranceSubstanceGroup: Identifiable {
    let name: String
    let displayName: String
    let doses: [DoseEntry]
    /// The mechanism classes this substance contributes to, sorted by severity (worst first).
    let classes: [ClassTolerance]

    var id: String {
        name
    }

    /// The substance's worst mechanism — drives the leading dot's color and the list ordering.
    var topSeverity: Double {
        classes.first?.severity ?? 0
    }
}

/// The **By substance** detail: one card per scored substance, each with its per-mechanism levels and
/// (expandable) dose history. Shows a spinner while the heavier per-substance replay is still running.
struct TolerancePerSubstanceSection: View {
    let groups: [ToleranceSubstanceGroup]
    let tier: UserProfile
    /// Forward projections for scheduled meds, keyed by substance name → class.
    let projections: [String: [ReceptorClasses.ReceptorClass: ToleranceStore.ToleranceProjection]]
    let recoveryForecasts: [String: [ReceptorClasses.ReceptorClass: ToleranceStore.RecoveryForecast]]
    /// The per-substance replay is still running (first entry into this view).
    let isReplayRunning: Bool
    @Binding var expandedSubstances: Set<String>

    var body: some View {
        if !groups.isEmpty {
            Section {
                Label("Each card is that substance's own contribution. Mechanisms are shared, so your overall level (the chart above, or By mechanism) can be higher.", systemImage: "person.fill.viewfinder")
                    .captionSecondary()
                    .padding(.vertical, Spacing.xs)
            }
            ForEach(groups) { group in
                Section {
                    ToleranceSubstanceCard(
                        group: group, tier: tier,
                        projections: projections[group.name] ?? [:],
                        recoveryForecasts: recoveryForecasts[group.name] ?? [:],
                        expandedSubstances: $expandedSubstances,
                    )
                }
            }
        } else if isReplayRunning {
            Section {
                HStack(spacing: Spacing.md) {
                    ProgressView()
                    Text("Calculating each substance's contribution…")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .padding(.vertical, Spacing.xs)
            }
        }
    }
}

struct ToleranceSubstanceCard: View {
    let group: ToleranceSubstanceGroup
    let tier: UserProfile
    /// This substance's forward projections, keyed by class — present when it is a scheduled med.
    let projections: [ReceptorClasses.ReceptorClass: ToleranceStore.ToleranceProjection]
    let recoveryForecasts: [ReceptorClasses.ReceptorClass: ToleranceStore.RecoveryForecast]
    @Binding var expandedSubstances: Set<String>

    /// Most doses shown when a card is expanded — enough to see the recent pattern without a
    /// hundreds-row wall (a heavy caffeine log runs to hundreds of rows, which would bury the rest).
    private static let expandedDoseLimit = 20

    var body: some View {
        let topColor = group.classes.first?.receptorClass.familyColor ?? .secondary
        let expanded = expandedSubstances.contains(group.name)
        let total = group.doses.count
        let cap = min(total, Self.expandedDoseLimit)
        let shown = expanded ? Array(group.doses.prefix(cap)) : Array(group.doses.prefix(3))
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(spacing: Spacing.md) {
                LegendDot(color: topColor, size: .large)
                Text(group.displayName)
                    .substanceTitle()
                Spacer(minLength: 8)
            }

            // Every mechanism this substance drives, each with its own level and family-colored bar.
            VStack(alignment: .leading, spacing: Spacing.lg) {
                ForEach(group.classes) { snapshot in
                    ToleranceMechanismRow(
                        row: ToleranceRow(
                            snapshot: snapshot, params: ReceptorClasses.parameters(for: snapshot.receptorClass),
                            recoveryForecast: recoveryForecasts[snapshot.receptorClass],
                        ),
                        name: toleranceClassName(snapshot.receptorClass, tier: tier),
                        projection: projections[snapshot.receptorClass],
                    )
                }
            }

            Divider()

            VStack(spacing: Spacing.md) {
                ForEach(shown) { entry in
                    ToleranceDoseRow(entry: entry)
                    if entry.id != shown.last?.id { Divider() }
                }
            }

            if total > 3 {
                Button {
                    toggleExpanded(group.name)
                } label: {
                    Text(collapsedLabel(total: total, expanded: expanded))
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, Spacing.sm)
    }

    /// The expand/collapse button's label: "Show less" when open, otherwise "Show all N doses" (when
    /// they all fit) or "Show 20 latest doses" (when the log is capped).
    private func collapsedLabel(total: Int, expanded: Bool) -> LocalizedStringResource {
        if expanded { return "Show less" }
        return total > Self.expandedDoseLimit
            ? "Show \(Self.expandedDoseLimit) latest entries"
            : "Show all \(total) entries"
    }

    private func toggleExpanded(_ name: String) {
        if expandedSubstances.contains(name) {
            expandedSubstances.remove(name)
        } else {
            expandedSubstances.insert(name)
        }
    }
}

/// One mechanism line inside a per-substance card: the class name and this substance's own level over
/// a slim family-colored bar, then the date that level reads near baseline when it is above it.
struct ToleranceMechanismRow: View {
    /// The substance's own contribution to one class, replayed alone.
    let row: ToleranceRow
    let name: LocalizedStringResource
    /// This substance's forward projection for the class, when it is a scheduled med.
    var projection: ToleranceStore.ToleranceProjection?

    private var severity: Double {
        min(1, max(0, row.snapshot.severity))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: Spacing.md) {
                LegendDot(color: row.familyColor, size: .compact)
                Text(name)
                    .font(.subheadline)
                Spacer(minLength: 8)
                Text(tolerancePercentText(severity * 100))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryLabel)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(Theme.Opacity.tintActive))
                    Capsule().fill(row.familyColor)
                        .frame(width: max(0, geo.size.width * severity))
                }
            }
            .frame(height: 7)
            if let projection {
                Text(toleranceProjectionText(projection.outcome))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            } else if let minutes = row.minutesToNearBaseline, minutes > 0 {
                Text(toleranceNearBaselineText(minutes: minutes))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(accessibilityValue))
    }

    private var accessibilityValue: String {
        let level = tolerancePercentText(severity * 100)
        if let projection {
            return "\(level), \(toleranceProjectionText(projection.outcome))"
        }
        guard let minutes = row.minutesToNearBaseline, minutes > 0 else { return level }
        return "\(level), \(toleranceNearBaselineText(minutes: minutes))"
    }
}

/// One dose in a per-substance card — the Your-History row layout (amount + route on the left, the
/// timestamp on the right) so the two screens read identically.
struct ToleranceDoseRow: View {
    let entry: DoseEntry

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("\(entry.amountDisplay) \(entry.unit.unitDisplay(for: entry.amount))")
                    .font(.subheadline)
                Text(entry.route.localizedName)
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Spacer()
            Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                .captionSecondary()
        }
    }
}
