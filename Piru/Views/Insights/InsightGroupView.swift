import SwiftData
import SwiftUI

// MARK: - Display metadata

extension InsightGroup {
    var title: LocalizedStringKey {
        switch self {
        case .inYourBody: "In Your Body"
        case .toleranceReceptors: "Modeled Tolerance & Load"
        }
    }
}

extension Insight {
    /// Row title for the group screen and card headers.
    var cardTitle: LocalizedStringKey {
        switch self {
        case .adherence: "Adherence"
        case .usage: "Usage"
        case .effectInsights: "7-Day Effects"
        case .tolerance: "Modeled Tolerance"
        case .inSystem: "Estimated Active"
        case .bodyLoad: "Modeled levels over time"
        case .receptorLoad: "Receptor Load"
        case .steadyStateProjection: "Steady state"
        case .hormoneLevels: "Hormone Levels"
        case .patterns: "Patterns"
        case .feltPatterns: "Did It Work?"
        case .reports: "Reports"
        }
    }

    var icon: String {
        switch self {
        case .adherence: "calendar"
        case .usage: "chart.bar.fill"
        case .effectInsights: "chart.line.uptrend.xyaxis"
        case .tolerance: "chart.line.downtrend.xyaxis"
        case .inSystem: "hourglass"
        case .bodyLoad: "waveform.path.ecg"
        case .receptorLoad: "chart.xyaxis.line"
        case .steadyStateProjection: "arrow.up.forward.circle"
        case .hormoneLevels: "waveform.path.ecg"
        case .patterns: "list.clipboard"
        case .feltPatterns: "checkmark.bubble"
        case .reports: "square.and.arrow.up.on.square"
        }
    }

    var tint: Color {
        switch self {
        case .adherence: .orange
        case .usage: .blue
        case .effectInsights: .orange
        case .tolerance: .purple
        case .inSystem: .teal
        case .bodyLoad: .indigo
        case .receptorLoad: .pink
        case .steadyStateProjection: .mint
        case .hormoneLevels: .pink
        case .patterns: .brown
        case .feltPatterns: .teal
        case .reports: .indigo
        }
    }

    /// One-line description shown under the title in a group list.
    var blurb: LocalizedStringKey {
        switch self {
        case .adherence: "Which days you took your meds"
        case .usage: "When and how much you log"
        case .effectInsights: "Rolling Mood, Focus, Body, and Sleep Horizon across the week"
        case .tolerance: "Estimated adaptation by receptor pathway"
        case .inSystem: "What the model estimates is still active"
        case .bodyLoad: "Estimated active levels in your body over time"
        case .receptorLoad: "Modeled load on each receptor mechanism over time"
        case .steadyStateProjection: "Where a regular dose settles based on your logged schedule"
        case .hormoneLevels: "Estimated serum estradiol or testosterone from your logged esters"
        case .patterns: "Days used, exposure, dose trend, and overlap"
        case .feltPatterns: "Compare your dose ratings"
        case .reports: "Export sessions and journal summaries"
        }
    }
}

// MARK: - Group screen

/// The middle tier of the Insights two-level push: a group's graphs listed as
/// tappable cards with inline data previews. Only reached for groups with more
/// than one graph; a lone graph is pushed straight from the landing.
struct InsightGroupView: View {
    let group: InsightGroup

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                ForEach(group.insights) { insight in
                    GlanceCard(
                        icon: insight.icon,
                        tint: insight.tint,
                        titleColor: insight.tint,
                        title: Text(insight.cardTitle),
                        route: .insight(insight),
                    ) {
                        InsightGroupPreview(insight: insight)
                    }
                    .accessibilityIdentifier("insights.group.\(insight.rawValue)")
                }
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 40)
        }
        .skinBackdrop()
    }
}

// MARK: - Preview content per insight

/// Dispatches to a data-aware preview for insights that have one, or falls back
/// to the static blurb text.
private struct InsightGroupPreview: View {
    let insight: Insight

    var body: some View {
        switch insight {
        case .inSystem: InSystemPreview()
        case .bodyLoad: BodyLoadPreview()
        default: staticBlurb
        }
    }

    private var staticBlurb: some View {
        Text(insight.blurb)
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - In Your System preview

private struct InSystemPreview: View {
    @Environment(\.modelContext) private var modelContext
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }
    @Query private var substanceColors: [SubstanceColor]
    @State private var active: [ActiveSubstance] = []

    var body: some View {
        Group {
            if active.isEmpty {
                blurb("Nothing active right now")
            } else {
                VStack(spacing: Spacing.sm) {
                    ForEach(active.prefix(3)) { sub in
                        GlanceRow(dotColor: sub.color, title: Text(sub.displayName)) {
                            Text("\(Int((1 - sub.eliminatedFraction) * 100))%")
                                .captionSecondary()
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if active.count > 3 {
                        GlanceMoreRow(count: active.count - 3)
                    }
                }
            }
        }
        .task(id: DoseLogService.shared.shownRevision) {
            await SubstanceStore.shared.ensureAllLoaded()
            active = ActiveSubstanceCalculator.compute(from: allEntries, colorMap: substanceColors.colorMap)
        }
    }
}

// MARK: - Body Load preview

private struct BodyLoadPreview: View {
    private let manager = BodyLevelsManager.shared

    var body: some View {
        if let trail = manager.trail, !trail.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text("\(trail.series.count)")
                    .font(.piru(.title3, design: .rounded, weight: .bold))
                Text(trail.series.count == 1 ? "substance modeled" : "substances modeled")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            blurb("Estimated active levels in your body over time")
        }
    }
}

private func blurb(_ text: LocalizedStringKey) -> some View {
    Text(text)
        .font(.subheadline)
        .foregroundStyle(Theme.secondaryLabel)
        .frame(maxWidth: .infinity, alignment: .leading)
}
