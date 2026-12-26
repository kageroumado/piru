import SwiftUI

// MARK: - 1. Anecdotal Dose & Duration Fallback Card (Rare Compounds Missing Standard Data)

/// Shown only when Piru has no standard dose ladder or duration profile for a substance
/// AND Nervewing provides an isolated n=1 estimate (e.g., rare research chemicals).
struct NervewingFallbackDoseSection: View {
    let substance: Substance
    let data: NervewingSubstanceData
    var onOpenReport: ((NervewingReport) -> Void)?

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
                        leadReport: data.leadReport,
                        sourceURL: attributionURL,
                        onOpenReport: onOpenReport,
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
    var onOpenReport: ((NervewingReport) -> Void)?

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
                ForEach(visibleReports) { report in
                    Button {
                        onOpenReport?(report)
                    } label: {
                        NervewingReportRow(report: report)
                    }
                    .buttonStyle(.plain)
                }

                if data.reports.count > 4, !showAllReports {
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
                    leadReport: nil,
                    sourceURL: URL(string: "https://nervewing.blogspot.com/"),
                    topPadding: 0,
                )
                .listRowSeparator(.hidden, edges: .top)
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
    let leadReport: NervewingReport?
    let sourceURL: URL?
    var topPadding: CGFloat = Spacing.sm
    var onOpenReport: ((NervewingReport) -> Void)?

    @Environment(\.openURL) private var openURL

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
                Button {
                    openURL(sourceURL)
                } label: {
                    Text(verbatim: "Nervewing")
                        .font(.caption2)
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.borderless)
            } else {
                Text(verbatim: "Nervewing")
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 8)
            if let leadReport, let onOpenReport {
                Button {
                    onOpenReport(leadReport)
                } label: {
                    HStack(spacing: 3) {
                        Text("Read source report")
                            .font(.caption2.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.top, topPadding)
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
        let cleanedSummary = NervewingMarkdownSanitizer.cleanSummary(report.cardSummary)
        let cleanedNotes = NervewingMarkdownSanitizer.cleanChemistryNotes(report.chemistryNotes)
        return VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Report Summary")
                .sectionLabel()
            Text(verbatim: cleanedSummary)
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

            if !cleanedNotes.isEmpty {
                Divider().opacity(0.45)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if cleanedNotes.count == 1 {
                        Text(verbatim: cleanedNotes[0].text)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(cleanedNotes) { note in
                            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                                Text(verbatim: "•")
                                    .font(.caption)
                                    .foregroundStyle(Theme.tertiaryLabel)
                                Text(verbatim: note.text)
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.xxl)
        .themeCard()
    }

    private var bodyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(blocks) { block in
                switch block.kind {
                case .heading:
                    Text(verbatim: block.text)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .padding(.top, Spacing.sm)
                        .fixedSize(horizontal: false, vertical: true)
                case let .list(items):
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        ForEach(items) { item in
                            Text(NervewingMarkdownSanitizer.attributedInline(item.text))
                                .font(.subheadline)
                                .lineSpacing(3)
                                .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.90 : 0.88))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                case .paragraph:
                    Text(NervewingMarkdownSanitizer.attributedInline(block.text))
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

nonisolated struct NervewingTextItem: Identifiable, Hashable, Sendable {
    let id: Int
    let text: String
}

nonisolated struct NervewingParagraphBlock: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case heading
        case paragraph
        case list([NervewingTextItem])
    }

    let id: Int
    let text: String
    let kind: Kind

    var isHeading: Bool {
        kind == .heading
    }
}

/// Cleans scraped Blogger markdown and editorial notes for the offline reader:
/// drops broken remote images, converts inline HTML superscripts, preserves
/// list and line breaks, and removes internal pipeline/typo annotations.
nonisolated enum NervewingMarkdownSanitizer {
    /// Parses inline Markdown while preserving every newline verbatim —
    /// Foundation's default `.full` mode collapses Markdown lists into one line
    /// when rendered by SwiftUI `Text`.
    static func attributedInline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// Removes internal URL-slug / scraper discrepancy remarks from a report summary.
    static func cleanSummary(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(
            of: #";\s*note URL slug typo\s+'[^']*'"#,
            with: "",
            options: [.regularExpression, .caseInsensitive],
        )
        text = text.replacingOccurrences(
            of: #"\s*Note minor source discrepancies:[^.]*\.(?:\s*|$)"#,
            with: " ",
            options: [.regularExpression, .caseInsensitive],
        )
        return tidyWhitespace(text)
    }

    /// Splits numbered chemistry notes into reader-facing lines and removes
    /// internal scraper/pipeline typo notes and raw corpus `#NNN` index tags.
    static func cleanChemistryNotes(_ raw: String?) -> [NervewingTextItem] {
        guard let raw else { return [] }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let parts: [String] = if trimmed.range(of: #"(?:^|\s)1\)\s+"#, options: .regularExpression) != nil,
                                 trimmed.range(of: #"\s2\)\s+"#, options: .regularExpression) != nil {
            splitNumberedItems(trimmed)
        } else {
            [trimmed]
        }

        return parts.compactMap { sanitizeNoteItem($0) }
            .enumerated()
            .map { NervewingTextItem(id: $0.offset, text: $0.element) }
    }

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

        var result: [NervewingParagraphBlock] = []
        for block in rawBlocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }

            if lines.count == 1, block.hasPrefix("## ") || block.hasPrefix("### ") {
                let heading = block.replacingOccurrences(of: "^#{2,3}\\s+", with: "", options: .regularExpression)
                result.append(NervewingParagraphBlock(id: result.count, text: heading, kind: .heading))
                continue
            }

            if lines.count >= 2 {
                let listLineFlags = lines.map(isListLine)
                let listLineCount = listLineFlags.filter(\.self).count
                if listLineCount >= 2 {
                    // Preserve an optional non-list header line right above list items
                    // (e.g., "**Sensory**\n1. Are there...").
                    var startIndex = 0
                    if !listLineFlags[0], listLineFlags.dropFirst().allSatisfy(\.self) {
                        result.append(NervewingParagraphBlock(id: result.count, text: lines[0], kind: .paragraph))
                        startIndex = 1
                    }
                    let items = lines[startIndex...]
                        .map(formatListLine)
                        .enumerated()
                        .map { NervewingTextItem(id: $0.offset, text: $0.element) }
                    result.append(
                        NervewingParagraphBlock(
                            id: result.count,
                            text: items.map(\.text).joined(separator: "\n"),
                            kind: .list(items),
                        ),
                    )
                    continue
                }
            }

            result.append(NervewingParagraphBlock(id: result.count, text: block, kind: .paragraph))
        }
        return result
    }

    // MARK: - Helpers

    private static func isListLine(_ line: String) -> Bool {
        line.range(of: #"^(?:[-*•]\s+|\d+[.):]\s+|[a-z]\.\s+)"#, options: .regularExpression) != nil
    }

    private static func formatListLine(_ line: String) -> String {
        if let range = line.range(of: #"^[-*]\s+"#, options: .regularExpression) {
            let remainder = String(line[range.upperBound...])
            // TOC items already carry explicit numbers (e.g. "- **1: Question**").
            if remainder.range(of: #"^(?:\*{1,2})?\d+[.:]"#, options: .regularExpression) != nil {
                return remainder
            }
            return "• \(remainder)"
        }
        return line
    }

    private static func splitNumberedItems(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?:^|\s+)\d+\)\s+"#) else {
            return [text]
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2 else { return [text] }
        var items: [String] = []
        for idx in matches.indices {
            let start = matches[idx].range.upperBound
            let end = idx + 1 < matches.count ? matches[idx + 1].range.location : ns.length
            let chunk = ns.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { items.append(chunk) }
        }
        return items
    }

    private static func sanitizeNoteItem(_ raw: String) -> String? {
        let lower = raw.lowercased()
        // Drop standalone typo-tracking entries generated by the scrape pipeline.
        if lower.hasPrefix("typo ") || lower.hasPrefix("typos ")
            || lower.hasPrefix("author typo")
            || lower.hasPrefix("note typo") {
            return nil
        }

        var text = raw
        // Strip inline "— NOTE TYPO ..." clauses to end of sentence/note.
        text = text.replacingOccurrences(
            of: #"\s*[—–-]\s*NOTE\s+TYPO\b.*$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive],
        )
        // Strip pipeline URL/filename mismatch notices (including backticked paths with dots).
        text = text.replacingOccurrences(
            of: #"(?:^|\s)NOTE\s+URL/FILENAME\s+MISMATCH:.*?(?=\s+Confirmed\b|\s+First\b|$)"#,
            with: "",
            options: [.regularExpression, .caseInsensitive],
        )
        // Strip parenthetical author-typo notes.
        text = text.replacingOccurrences(
            of: #"\s*\(Note:[^)]*typo[^)]*\)"#,
            with: "",
            options: [.regularExpression, .caseInsensitive],
        )
        // Strip sentences calling out source typos or unproofread slug discrepancies.
        for pattern in [
            #"(?:^|\s)Typo in source text:[^.]*(?:\.|$)"#,
            #"(?:^|\s)Mentions author's early typo[^.]*(?:\.|$)"#,
            #"(?:^|\s)Source contains minor unproofread naming discrepancies.*$"#,
        ] {
            text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        // Remove raw corpus index numbers ("confirmed later in #219", "(#112)", "(#182)").
        text = text.replacingOccurrences(
            of: #",\s*confirmed(?:\s+later)?\s+in\s+#\d+"#,
            with: "",
            options: [.regularExpression, .caseInsensitive],
        )
        text = text.replacingOccurrences(
            of: #"\s*confirmed(?:\s+later)?\s+in\s+#\d+"#,
            with: "",
            options: [.regularExpression, .caseInsensitive],
        )
        text = text.replacingOccurrences(
            of: #"\s*\(#\d+\)"#,
            with: "",
            options: .regularExpression,
        )
        text = text.replacingOccurrences(
            of: #"\s+in\s+#\d+"#,
            with: "",
            options: [.regularExpression, .caseInsensitive],
        )
        text = text.replacingOccurrences(
            of: #"\s+#\d+"#,
            with: "",
            options: .regularExpression,
        )

        text = tidyWhitespace(text)
        guard !text.isEmpty else { return nil }
        if let last = text.last, !".!?)\"'".contains(last) {
            text.append(".")
        }
        return text
    }

    private static func tidyWhitespace(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+([.,;:])"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
