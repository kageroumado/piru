import SwiftData
import SwiftUI

/// The Interactions entry on the Tools tab: when substances are currently
/// active together, it surfaces the two or three most important interactions
/// between them, ranked worst-first; otherwise one line says that nothing is
/// flagged among them, or what the checker covers. Tapping opens the
/// full ``InteractionCheckerView``.
struct InteractionsSummaryCard: View {
    @Query private var entries: [DoseEntry]

    /// Bound to the still-plausibly-active horizon (the quick-log window's
    /// 120 days clears even fluoxetine's ~5-half-life tail) — the unbounded
    /// query materialized the entire dose log on the main actor every time the
    /// Tools tab appeared. Whole rows on purpose: narrowing with
    /// `propertiesToFetch` left every object a partial fault that fired on its
    /// first read, one per dose per appearance (12,536 faults in one Tools
    /// session). Captured once at init; a few hours of drift across 120 days
    /// is nothing.
    init() {
        let cutoff = Date.now.addingTimeInterval(-120 * 86_400)
        let descriptor = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.timestamp >= cutoff },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
        )
        _entries = Query(descriptor)
    }

    @State private var summary = Summary.empty
    /// The dose-log revision `summary` was computed from. The task below also
    /// fires on every re-appearance of the Tools tab with the id unchanged,
    /// and just reading `entries` then materializes the whole 120-day window
    /// on the main actor (65–75 ms per appearance in the traces).
    @State private var computedRevision: Int?

    /// A ranked interaction between two currently-active substances.
    struct ActiveInteraction: Identifiable, Equatable {
        let id: String
        let a: String
        let b: String
        let severity: InteractionSeverity
        /// The mechanism, in the fewest words that still say what happens.
        let lead: String
    }

    /// Derived Tools ▸ Interactions card state. When dangerous/unsafe findings
    /// exist, those occupy the top rows and quieter cautions roll into `+N more`.
    /// When only caution findings exist among active doses, those cautions fill
    /// the top rows directly so the card never reports "None flagged" while
    /// active cautions are present.
    struct Summary: Equatable {
        let top: [ActiveInteraction]
        let moreCount: Int
        let activeCount: Int

        static let empty = Summary(top: [], moreCount: 0, activeCount: 0)

        var showsNoneFlagged: Bool {
            top.isEmpty && activeCount >= 2
        }

        static func make(
            activeCount: Int,
            results: [InteractionResult],
            maxShown: Int = InteractionsSummaryCard.maxShown,
        ) -> Summary {
            guard activeCount >= 2 else {
                return Summary(top: [], moreCount: 0, activeCount: activeCount)
            }
            let admitted = results.admitted(.notable)
            let visible = admitted.isEmpty ? results : admitted
            let top = visible.prefix(maxShown).map {
                ActiveInteraction(
                    id: "\($0.substanceA)|\($0.substanceB)",
                    a: $0.titleA,
                    b: $0.titleB,
                    severity: $0.severity,
                    lead: $0.leadClause,
                )
            }
            return Summary(
                top: top,
                moreCount: max(0, results.count - top.count),
                activeCount: activeCount,
            )
        }
    }

    static let maxShown = 3

    var body: some View {
        GlanceCard(
            icon: Tool.interactions.icon,
            title: Text(Tool.interactions.name),
            route: .tool(.interactions),
        ) {
            if summary.top.isEmpty {
                Group {
                    if summary.showsNoneFlagged {
                        Text("None flagged for active doses")
                    } else {
                        Text(Tool.interactions.subtitle)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: Spacing.lg) {
                    ForEach(summary.top) { interaction in
                        row(interaction)
                    }
                    if summary.moreCount > 0 {
                        GlanceMoreRow(count: summary.moreCount)
                    }
                }
            }
        }
        // Keyed on the dose-log revision — hashing `entries` here would both
        // pay an O(history) scan per body pass and subscribe this body to
        // every field of every dose.
        .task(id: DoseLogService.shared.shownRevision) {
            let revision = DoseLogService.shared.shownRevision
            if computedRevision == revision { return }
            await recompute()
            guard !Task.isCancelled else { return }
            computedRevision = revision
        }
    }

    /// Dot + pair + what actually happens. The dot carries the severity, so the
    /// line says why instead of repeating a severity word the color already gave.
    private func row(_ interaction: ActiveInteraction) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.lg) {
            LegendDot(color: interaction.severity.color, size: .large)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 1) {
                Text("\(interaction.a) + \(interaction.b)")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(interaction.lead)
                    .captionSecondary()
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(interaction.a) and \(interaction.b), \(String(localized: interaction.severity.label)): \(interaction.lead)"))
    }

    /// Currently-active substances → their worst pairwise interactions,
    /// ranked. Runs on the main actor (the drug-class lookups are MainActor),
    /// but only after the batch cache is warm — the active filter resolves a
    /// substance per entry, and a cold cache pays a synchronous batch build.
    private func recompute() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let active = InteractionChecker.activeEntries(from: entries)
        let names = Array(Set(active.map(\.substance)))
        guard names.count >= 2 else {
            summary = Summary(top: [], moreCount: 0, activeCount: names.count)
            return
        }
        let results = InteractionChecker.checkBatch(names, against: [])
        summary = Summary.make(activeCount: names.count, results: results)
    }
}
