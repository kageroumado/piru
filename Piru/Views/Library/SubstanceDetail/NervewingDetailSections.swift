import SwiftUI

// MARK: - 1. Anecdotal Dose & Duration Fallback Card (Rare Compounds Missing Standard Data)

/// Shown only when Piru has no standard dose ladder or duration profile for a substance
/// AND Nervewing provides an isolated n=1 estimate (e.g., rare research chemicals).
struct NervewingFallbackDoseSection: View {
    let substance: Substance
    let data: NervewingSubstanceData

    private var activeRouteLabel: String {
        let raw = (data.fallbackDose?.route ?? data.fallbackDuration?.route ?? "oral").lowercased()
        if let route = RouteOfAdministration(rawValue: raw) {
            return String(localized: route.localizedName)
        }
        return raw.prefix(1).uppercased() + raw.dropFirst()
    }

    private var caveatText: LocalizedStringResource {
        let tol = data.fallbackDose?.toleranceCaveated == true
        let combo = data.fallbackDuration?.isCombinationConfounded == true
        switch (tol, combo) {
        case (true, true):
            return "Tolerance-adjusted author estimate (not naive dosing) · co-use noted in timeline"
        case (true, false):
            return "Tolerance-adjusted author estimate (not naive dosing)"
        case (false, true):
            return "Single-author estimate (n=1), not validated dosing · co-use noted in timeline"
        case (false, false):
            return "Single-author estimate (n=1), not validated dosing"
        }
    }

    private var attributionURL: URL? {
        if let raw = data.fallbackDose?.sourceUrl ?? data.fallbackDuration?.sourceUrl,
           let parsed = URL(string: raw) {
            return parsed
        }
        return data.leadArticleURL
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                HStack(spacing: Spacing.sm) {
                    Text("\(activeRouteLabel) · Reported route", comment: "Route badge on Nervewing anecdotal dose card")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .padding(.horizontal, Spacing.lg)
                        .padding(.vertical, 5)
                        .background(Color.platformTertiarySystemFill, in: skinChipShape())
                    Spacer()
                }

                if let dose = data.fallbackDose, !dose.parsedTiers.isEmpty {
                    NervewingDoseTierStrip(tiers: dose.parsedTiers)
                }

                if let duration = data.fallbackDuration, !duration.headlinePhases.isEmpty {
                    NervewingDurationMetricsStrip(metrics: duration.headlinePhases)
                }

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Label(caveatText, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.cautionText)
                        .fixedSize(horizontal: false, vertical: true)

                    NervewingAttributionFooter(
                        label: "Dose & Duration",
                        substance: substance,
                        leadReport: data.leadReport,
                        sourceURL: attributionURL,
                    )
                }

                RecordEntryButton(substanceName: substance.name)
                    .padding(.top, Spacing.xxs)
            }
        }
    }
}

private struct NervewingDoseTierStrip: View {
    let tiers: [NervewingDoseEstimate.TierItem]

    var body: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(tiers) { tier in
                let spec = tierSpec(for: tier.label)
                VStack(spacing: Spacing.xs) {
                    Circle()
                        .fill(spec.color)
                        .frame(width: spec.diameter, height: spec.diameter)
                        .frame(height: 18)
                    Text(verbatim: tier.value)
                        .font(.piru(.subheadline, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(spec.localizedName)
                        .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.lg)
                .padding(.horizontal, Spacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.CornerRadius.inner)
                        .fill(Color.platformTertiarySystemFill),
                )
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func tierSpec(for label: String) -> (color: Color, diameter: CGFloat, localizedName: LocalizedStringKey) {
        switch label.lowercased() {
        case "threshold": (.Dose.Threshold.accent, 7, "Threshold")
        case "light": (.Dose.Light.accent, 10, "Light")
        case "common": (.Dose.Common.accent, 13, "Common")
        case "strong": (.Dose.Strong.accent, 15, "Strong")
        case "heavy": (.Dose.Heavy.accent, 18, "Heavy")
        default: (Theme.accent, 12, LocalizedStringKey(label))
        }
    }
}

private struct NervewingDurationMetricsStrip: View {
    let metrics: [NervewingDurationEstimate.PhaseMetric]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(metrics) { metric in
                if metric.id != metrics.first?.id {
                    Divider()
                        .frame(height: 28)
                        .opacity(0.45)
                }
                VStack(spacing: 3) {
                    Text(verbatim: metric.value)
                        .font(.piru(.subheadline, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(localizedPhaseLabel(metric.id, fallback: metric.label))
                        .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, Spacing.xxs)
    }

    private func localizedPhaseLabel(_ id: String, fallback: String) -> LocalizedStringKey {
        switch id {
        case "onset": "Onset"
        case "peak": "Peak"
        case "total": "Total"
        default: LocalizedStringKey(fallback)
        }
    }
}

// MARK: - 2. Expandable Field Reports Section (Pushes Offline Full-Text Reader + Source Link)

struct NervewingReportsSection: View {
    let substance: Substance
    let data: NervewingSubstanceData

    @State private var isExpanded = false
    @State private var showAllReports = false

    private var visibleReports: [NervewingReport] {
        showAllReports ? data.reports : Array(data.reports.prefix(4))
    }

    var body: some View {
        if !data.reports.isEmpty {
            CollapsibleSection(
                "Field Reports",
                count: data.reports.count,
                isExpanded: $isExpanded,
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(visibleReports) { report in
                        if report.id != visibleReports.first?.id {
                            Divider()
                                .opacity(0.45)
                                .padding(.vertical, Spacing.sm)
                        }
                        NavigationLink {
                            NervewingReportReaderView(substance: substance, report: report)
                        } label: {
                            NervewingReportRow(report: report)
                        }
                        .buttonStyle(.plain)
                    }

                    if data.reports.count > 4, !showAllReports {
                        Divider()
                            .opacity(0.45)
                            .padding(.vertical, Spacing.sm)
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { showAllReports = true }
                        } label: {
                            Text("Show all \(data.reports.count) reports")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, Spacing.xxs)
                        }
                        .buttonStyle(.plain)
                    }

                    NervewingAttributionFooter(
                        label: "First-person reports",
                        substance: substance,
                        leadReport: nil,
                        sourceURL: URL(string: "https://nervewing.blogspot.com/"),
                    )
                }
            }
        }
    }
}

private struct NervewingReportRow: View {
    let report: NervewingReport

    private var metadataLine: String {
        var bits: [String] = []
        if report.postKind == "combination_report" {
            bits.append(String(localized: "Combination"))
        } else if report.isSeriesExcerpt {
            bits.append(String(localized: "Excerpt"))
        }
        if let firstDose = report.doseTags.first {
            bits.append(firstDose)
        }
        bits.append(String(localized: "\(report.readTimeMinutes) min read"))
        return bits.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    Text(verbatim: report.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Text(verbatim: String(report.publishedDate.prefix(4)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                }

                Text(verbatim: report.oneLiner)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: Spacing.sm) {
                    Text(verbatim: metadataLine)
                        .font(.caption2)
                        .foregroundStyle(Theme.tertiaryLabel)
                        .lineLimit(1)
                    if report.hasHighTolerance {
                        Text("High tolerance")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.cautionText)
                    }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Spacing.xxs)
        .contentShape(Rectangle())
    }
}

private struct NervewingAttributionFooter: View {
    let label: LocalizedStringResource
    let substance: Substance
    let leadReport: NervewingReport?
    let sourceURL: URL?

    var body: some View {
        HStack(spacing: SourceAttributionRow.glyphSpacing) {
            SourceAttributionGlyph()
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
            Text("·")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
            if let sourceURL {
                Link(destination: sourceURL) {
                    Text(verbatim: "Nervewing")
                        .font(.caption2)
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            } else {
                Text(verbatim: "Nervewing")
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 8)
            if let leadReport {
                NavigationLink {
                    NervewingReportReaderView(substance: substance, report: leadReport)
                } label: {
                    HStack(spacing: 3) {
                        Text("Read source report")
                            .font(.caption2.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, Spacing.sm)
    }
}

// MARK: - 3. Full-Text Offline Field Report Reader Screen

struct NervewingReportReaderView: View {
    let substance: Substance
    let report: NervewingReport

    @Environment(\.colorScheme) private var colorScheme

    private var blocks: [NervewingParagraphBlock] {
        NervewingMarkdownSanitizer.extractBlocks(from: report.bodyMarkdown, removingTitle: report.title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                headerBlock
                summaryCard
                bodyCard
                if let url = report.sourceURL {
                    sourceCard(url: url)
                }
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.lg)
        }
        .skinBackdrop()
        .navigationTitle(Text(verbatim: substance.displayTitle))
        .inlineNavigationTitle()
        .toolbar {
            if let url = report.sourceURL {
                ToolbarItem(placement: .platformTopBarTrailing) {
                    Link(destination: url) {
                        Label("Original", systemImage: "arrow.up.right.square")
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
        }
    }

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(verbatim: report.title)
                .font(.piru(size: 28, weight: .bold, design: .rounded, relativeTo: .title))
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text("Nervewing · \(report.formattedDate) · \(report.readTimeMinutes) min read")
                .font(.caption)
                .foregroundStyle(Theme.secondaryLabel)

            if report.hasHighTolerance || report.isCombinationConfounded {
                FlowLayout(spacing: Spacing.sm) {
                    if report.hasHighTolerance {
                        Label("High personal tolerance noted", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.cautionText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, Spacing.xs)
                            .background(Color.cautionAccent.opacity(Theme.Opacity.tint), in: skinChipShape())
                    }
                    if report.isCombinationConfounded {
                        Text("Combination / co-use")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                            .padding(.horizontal, 9)
                            .padding(.vertical, Spacing.xs)
                            .background(Theme.secondaryLabel.opacity(Theme.Opacity.tint), in: skinChipShape())
                    }
                }
                .padding(.top, Spacing.xxs)
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Report Summary")
                .sectionLabel()
            Text(verbatim: report.cardSummary)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)

            if !report.doseTags.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("REPORTED IN POST")
                        .scaledSystemFont(size: 10, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(verbatim: report.doseTags.joined(separator: "  ·  "))
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Spacing.xxs)
            }

            if let chem = report.chemistryNotes, !chem.isEmpty {
                Divider().opacity(0.45)
                Text(verbatim: chem)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.xxl)
        .themeCard()
    }

    private var bodyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(blocks) { block in
                if block.isHeading {
                    Text(verbatim: block.text)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .padding(.top, Spacing.sm)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(AttributedString(markdownOrPlain: block.text))
                        .font(.subheadline)
                        .lineSpacing(4)
                        .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.90 : 0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.xxl)
        .themeCard()
    }

    private func sourceCard(url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "safari")
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Read original on Nervewing")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    Text(verbatim: report.url)
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.xxl)
            .themeCard()
        }
        .buttonStyle(.plain)
    }
}

private nonisolated struct NervewingParagraphBlock: Identifiable, Sendable {
    let id: Int
    let text: String
    let isHeading: Bool
}

/// Cleans scraped Blogger markdown into reader paragraphs: drops offline-broken remote
/// image tags, replaces inline HTML superscripts, and strips a duplicated H1 title.
private enum NervewingMarkdownSanitizer {
    static func extractBlocks(from rawMarkdown: String, removingTitle title: String) -> [NervewingParagraphBlock] {
        let filteredLines = rawMarkdown
            .components(separatedBy: "\n")
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !(trimmed.hasPrefix("![") && trimmed.hasSuffix(")"))
            }
        var text = filteredLines.joined(separator: "\n")
        text = text.replacingOccurrences(of: "<sup>", with: "^")
        text = text.replacingOccurrences(of: "</sup>", with: "")

        var rawBlocks = text
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let first = rawBlocks.first {
            let stripped = first.replacingOccurrences(of: "^#\\s+", with: "", options: .regularExpression)
            if stripped.caseInsensitiveCompare(title.trimmingCharacters(in: .whitespaces)) == .orderedSame {
                rawBlocks.removeFirst()
            }
        }

        return rawBlocks.enumerated().map { idx, block in
            if block.hasPrefix("## ") || block.hasPrefix("### ") {
                let heading = block.replacingOccurrences(of: "^#{2,3}\\s+", with: "", options: .regularExpression)
                return NervewingParagraphBlock(id: idx, text: heading, isHeading: true)
            }
            return NervewingParagraphBlock(id: idx, text: block, isHeading: false)
        }
    }
}
