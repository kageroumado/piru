import SwiftUI

/// Everything a Usage section draws from: the range's two results, the lens,
/// and how substances are named and colored. One value, so a new section
/// takes what it needs without another parameter threaded through the screen.
struct UsageSectionContext {
    let result: UsageAnalyticsResult
    let insights: UsageInsights
    let style: UsageSubstanceStyle
    /// The Entries/Common-doses lens, already fallen back to entries for a
    /// range where no entry has a common dose.
    let metric: UsageRankMetric
    let coverage: UsageCommonDoseCoverage
    let frame: UsageDayFrame
    let heartRows: [UsageHeartRow]
    let heartDays: Int

    init(
        result: UsageAnalyticsResult, insights: UsageInsights, colorMap: [String: Color],
        metric: UsageRankMetric, heartRows: [UsageHeartRow], heartDays: Int,
    ) {
        self.result = result
        self.insights = insights
        style = UsageSubstanceStyle(substances: result.substances, colorMap: colorMap)
        // Weighed by common doses, a range where no entry has one would be
        // empty on every chart.
        let metric: UsageRankMetric = result.commonDoseEntryCount == 0 ? .entries : metric
        self.metric = metric
        coverage = UsageCommonDoseCoverage(metric: metric, covered: result.commonDoseEntryCount, total: result.entryCount)
        frame = UsageDayFrame(insights)
        self.heartRows = heartRows
        self.heartDays = heartDays
    }

    /// Whether the range holds enough for `section` to draw anything. A
    /// section that doesn't is left off the screen, and Edit Sections says so.
    func fills(_ section: UsageSectionID) -> Bool {
        switch section {
        case .overview, .activity, .trends: true
        case .doseLevels: result.doseLevels.resolvedEntries > 0
        case .routes: !result.routes.rows.isEmpty
        case .coUse: !result.coUse.isEmpty
        case .heart: !heartRows.isEmpty
        default: insights.fills(section)
        }
    }

    /// The class pills of the cards that filter by class: the counted
    /// classes, then the left-out ones, with Supplement, never counted, last.
    var classPills: [(categoryIndex: Int, count: Int)] {
        let supplement = SubstanceCategory.allCases.firstIndex(of: .supplement)
        return result.categories
            + result.leftOutCategories.filter { $0.categoryIndex != supplement }
            + result.leftOutCategories.filter { $0.categoryIndex == supplement }
    }
}

/// Draws one section of the Usage screen. This switch is the one place a
/// section's statistic meets its view: a new ``UsageSectionID`` is a new arm.
///
/// Each arm hands its view only what that view reads, so a card's own state
/// (a picked substance, an opened list) re-evaluates that card alone.
struct UsageSectionView: View {
    let id: UsageSectionID
    let context: UsageSectionContext

    var body: some View {
        let result = context.result
        let insights = context.insights
        let style = context.style

        switch id {
        case .overview:
            UsageOverviewSection(overview: result.overview, range: result.range)
        case .activity:
            UsageHeatmapSection(
                heatmap: result.heatmap, hours: result.hours, categories: context.classPills,
                metric: context.metric, range: result.range, coverage: context.coverage,
                commonDoseEntriesByCategory: result.commonDoseEntriesByCategory,
            )
        case .weekClock:
            if let clock = insights.weekClock {
                UsageWeekClockSection(clock: clock, categories: context.classPills, metric: context.metric, coverage: context.coverage)
            }
        case .hourRows:
            if let hours = insights.hourRows {
                UsageHourRowsSection(hours: hours, style: style)
            }
        case .daySpan:
            if let spans = insights.daySpans {
                UsageDaySpanSection(spans: spans, style: style, frame: context.frame)
            }
        case .timeline:
            if let timeline = insights.timeline {
                UsageTimelineSection(timeline: timeline, style: style, frame: context.frame)
            }
        case .trends:
            UsageTrendsSection(
                trends: result.trends, style: style, range: result.range, metric: context.metric,
                timeAxis: result.timeAxis, coverage: context.coverage,
            )
        case .gaps:
            if let gaps = insights.gaps {
                UsageGapsSection(rows: gaps, style: style)
            }
        case .runs:
            if let runs = insights.runs {
                UsageRunsSection(rows: runs, style: style, frame: context.frame)
            }
        case .firsts:
            if let firsts = insights.firsts {
                UsageFirstsSection(debuts: firsts, style: style)
            }
        case .classMix:
            if let mix = insights.classMix {
                UsageClassMixSection(
                    mix: mix, metric: context.metric, weekly: result.range.usesWeeklyBuckets,
                    timeAxis: result.timeAxis, coverage: context.coverage,
                )
            }
        case .doseLevels:
            UsageDoseLevelSection(
                breakdown: result.doseLevels, style: style,
                weekly: result.range.usesWeeklyBuckets, timeAxis: result.timeAxis,
            )
        case .amounts:
            if let amounts = insights.amounts {
                UsageAmountsSection(amounts: amounts, units: insights.labels.units, style: style)
            }
        case .dayDoses:
            if let doses = insights.dayDoses {
                UsageDayDosesSection(doses: doses, style: style)
            }
        case .routes:
            UsageRouteSection(breakdown: result.routes, style: style, metric: context.metric)
        case .coUse:
            UsageCoUseSection(pairs: result.coUse, style: style, categories: result.categories)
        case .order:
            if let pairs = insights.order {
                UsageOrderSection(pairs: pairs, style: style)
            }
        case .dayStack:
            if let stack = insights.dayStack {
                UsageDayStackSection(stack: stack, frame: context.frame)
            }
        case .sessions:
            if let stats = insights.sessions {
                UsageSessionsSection(stats: stats)
            }
        case .felt:
            if let felt = insights.felt {
                UsageFeltSection(felt: felt, style: style)
            }
        case .heart:
            UsageHeartSection(rows: context.heartRows, days: context.heartDays, style: style)
        case .tags:
            if let counts = insights.tags {
                UsageLabelSection(
                    title: "Tags", storageKey: "tags", counts: counts,
                    labels: insights.labels.tags, entryCount: result.entryCount,
                )
            }
        case .meals:
            if let counts = insights.meals {
                UsageLabelSection(
                    title: "With food", storageKey: "meals", counts: counts,
                    labels: insights.labels.meals, entryCount: result.entryCount,
                )
            }
        case .places:
            if let counts = insights.places {
                UsageLabelSection(
                    title: "Places", storageKey: "places", counts: counts,
                    labels: insights.labels.places, entryCount: result.entryCount,
                )
            }
        case .sites:
            if let counts = insights.sites {
                UsageLabelSection(
                    title: "Injection sites", storageKey: "sites", counts: counts,
                    labels: insights.labels.sites, entryCount: result.entryCount,
                )
            }
        }
    }
}

/// One group of the Usage screen: its name over its shown sections that the
/// range can fill. A group with none draws nothing, header included.
struct UsageGroupView: View {
    let group: UsageSectionGroup
    let sections: [UsageSectionID]
    let context: UsageSectionContext

    var body: some View {
        let filled = sections.filter(context.fills)
        if !filled.isEmpty {
            // The Summary group is the screen's opening; a header over it
            // would only name the screen again.
            if group != .summary {
                Text(group.title)
                    .sectionHeader()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Spacing.md)
            }
            ForEach(filled) { section in
                UsageSectionView(id: section, context: context)
            }
        }
    }
}
