import SwiftData
import SwiftUI

/// Long-form overview prose (FreeOD Wiki), resolved locale-first by the store:
/// native Chinese when the app runs in Chinese, machine-translated English as a
/// fallback. Hidden when no source supplies an overview.
struct OverviewSection: View {
    /// Passed in (not read off `substance`) so its arrival survives the shell→
    /// full-record swap — see the note on ``SubstanceDetailLayout/overview``.
    let overview: SubstanceOverview?
    /// Only for the source deep link; the name it needs is already in the shell.
    let substance: Substance
    /// When Nervewing supplies the overview, links straight to the full offline report.
    var leadNervewingReport: NervewingReport?
    var onOpenNervewingReport: ((NervewingReport) -> Void)?

    @State private var overviewExpanded = false

    /// Overview collapses to `collapsedLines` lines with a "Read more" when the
    /// prose exceeds `collapsedThreshold` Latin characters (≈ that many lines), so
    /// short blurbs show in full with no toggle.
    private let collapsedLines = 5
    private let collapsedThreshold = 320

    var body: some View {
        if let overview, !overview.text.isEmpty {
            // Unlike the other folded blocks, the Overview reads better as a few
            // lines of prose with an inline "Read more" than as a closed
            // disclosure — you see what the substance *is* without a tap.
            let isLong = ProseLength.exceeds(collapsedThreshold, overview.displayText)
            Section {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("Overview")
                        .sectionLabel()
                    Text(overview.displayText)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(isLong && !overviewExpanded ? collapsedLines : nil)
                        .fixedSize(horizontal: false, vertical: true)
                    if isLong {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { overviewExpanded.toggle() }
                        } label: {
                            Text(overviewExpanded ? "Show less" : "Show more")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    if overview.machineTranslated {
                        let sourceName = AppSources.displayName(for: overview.sourceSlug)
                        Label("Machine-translated from \(sourceName)", systemImage: "character.bubble")
                            .font(.caption2)
                            .foregroundStyle(Theme.tertiaryLabel)
                    }
                    // Card and footer share one row — see ``DoseDurationSection``
                    // for why a peer row grows a hairline at some card heights.
                    SourceAttributionRow(
                        slug: overview.sourceSlug,
                        label: "Overview",
                        deepLink: overview.citation?.resolvedURL
                            ?? SubstanceSourceLinks.deepLink(overview.sourceSlug, substance: substance),
                    )
                    if overview.sourceSlug == AppSources.nervewingSlug,
                       let report = leadNervewingReport,
                       let onOpenNervewingReport {
                        Divider().opacity(0.45)
                        Button {
                            onOpenNervewingReport(report)
                        } label: {
                            HStack(spacing: Spacing.md) {
                                VStack(alignment: .leading, spacing: Spacing.xxs) {
                                    Text("Read full report")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Color.primary)
                                    Text(verbatim: "\(report.title) · \(report.formattedDate) · \(String(localized: "\(report.readTimeMinutes) min read"))")
                                        .captionSecondary()
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }
}

/// The user's own dose history for this substance — a disclosure that expands to
/// the recent entries, with dose-range and most-common aggregates in the header.
/// Its own boundary so toggling it doesn't touch the rest of the screen.
struct HistorySection: View {
    let entries: [DoseEntry]
    let model: SubstanceDetailModel
    let defaultUnit: String

    @State private var showEntries = false
    @State private var showAllHistory = false

    var body: some View {
        let count = entries.count
        let stats = model.historyStats
        let unit = stats.unit ?? defaultUnit
        let earliest = entries.last?.timestamp
        let latest = entries.first?.timestamp

        Section("Your History") {
            // A fold rather than a `DisclosureGroup`: that draws its chevron as a
            // separate, unnamed 10 pt button VoiceOver and Voice Control cannot name.
            Button {
                withAnimation(.snappy) { showEntries.toggle() }
            } label: {
                HStack(spacing: Spacing.md) {
                    HistorySummaryLabel(count: count, earliest: earliest, latest: latest, stats: stats, unit: unit)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .rotationEffect(.degrees(showEntries ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(showEntries ? Text("Expanded") : Text("Collapsed"))
            if showEntries {
                let displayEntries = showAllHistory ? entries : Array(entries.prefix(10))
                ForEach(displayEntries) { entry in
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
                    .accessibilityElement(children: .combine)
                }
                if entries.count > 10, !showAllHistory {
                    Button {
                        showAllHistory = true
                    } label: {
                        Text("Show all \(entries.count) entries")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

/// The history fold's header: the entry count and span, then the dose range
/// and the most common dose.
private struct HistorySummaryLabel: View {
    let count: Int
    let earliest: Date?
    let latest: Date?
    let stats: SubstanceDetailModel.HistoryStats
    let unit: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Two columns at standard sizes; stacked at accessibility sizes,
        // where side by side they broke "September" mid-word.
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout())
        layout {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("^[\(count) entry](inflect: true)")
                    .font(.subheadline.weight(.medium))
                if let earliest, let latest {
                    if Calendar.current.isDate(earliest, equalTo: latest, toGranularity: .month) {
                        Text(earliest.formatted(.dateTime.month(.wide).year()))
                            .captionSecondary()
                    } else {
                        Text("\(earliest.formatted(.dateTime.month(.abbreviated).year())) – \(latest.formatted(.dateTime.month(.abbreviated).year()))")
                            .captionSecondary()
                    }
                }
            }
            if !isStacked {
                Spacer()
            }
            VStack(alignment: isStacked ? .leading : .trailing, spacing: Spacing.xxs) {
                if stats.minDose == stats.maxDose {
                    Text("Dose: \(stats.minDose.doseFormatted) \(unit)")
                        .font(.subheadline.weight(.medium))
                } else {
                    Text("Range: \(stats.minDose.doseFormatted) – \(stats.maxDose.doseFormatted) \(unit)")
                        .font(.subheadline.weight(.medium))
                    Text("Most common: \(stats.mostCommon.doseFormatted) \(unit)")
                        .captionSecondary()
                }
            }
        }
    }
}

/// The compound's framing (peptide protocol, research compound, prescription
/// medication, no human data) as a chip in the header.
///
/// Never make it a full-width banner between the dose data and its meaning:
/// three such banners before the first sentence that explains the dose card
/// cost a screen of scroll to say one word. The title is the visible text; the
/// full sentence is the marker's accessibility label.
struct SubstanceStatusMarker: View {
    /// The framings a compound can carry, in the order they're tested. Resolving
    /// is a `static` on the enum rather than an optional-returning `body`, so the
    /// header can `if let` it: a `View` that renders nothing still occupies a
    /// stack slot and takes its spacing with it.
    enum Kind {
        case peptideProtocol
        case researchCompound
        case prescription
        case medicalReference
        case limitedHumanData

        static func resolve(for substance: Substance) -> Kind? {
            if substance.usesPeptidePresentation { return .peptideProtocol }
            if substance.displayClass == .medicalRx || substance.displayClass == .nonRecreational {
                if substance.primaryProtocolDosing != nil { return .researchCompound }
                return substance.displayClass == .medicalRx ? .prescription : .medicalReference
            }
            // Only a genuinely thin entry (no dose, duration, *or* protocol data)
            // earns the "limited human data" framing, and only where the phrase can
            // be true of the molecule — an OTC compound reaches here without a
            // display-class banner of its own, and calcium is not thinly studied.
            // `mayReportLimitedData` is the shared gate the list badge also reads.
            if substance.isStub, substance.displayClass.mayReportLimitedData { return .limitedHumanData }
            return nil
        }

        var title: LocalizedStringResource {
            switch self {
            case .peptideProtocol: "Peptide protocol reference"
            case .researchCompound: "Research / performance compound"
            case .prescription: "Prescription medication"
            case .medicalReference: "Reference only"
            case .limitedHumanData: "Limited human data"
            }
        }

        /// The full framing sentence, spoken as the marker's accessibility label.
        var detail: LocalizedStringResource {
            switch self {
            case .peptideProtocol:
                "Dosing shown reflects published or community protocols, not medical advice. Peptides are injected from reconstituted powder; handle and store it as noted below."
            case .researchCompound:
                "The protocol below reflects community or investigational use, not validated human dosing or medical advice. Many of these compounds are WADA-prohibited and lack human safety data."
            case .prescription, .medicalReference:
                "No dosing is shown here. What follows is for recognition and reference only."
            case .limitedHumanData:
                "This compound has no validated human dose data. The information below is for reference only, with primary literature in the linked sources. Do not extrapolate doses from related compounds."
            }
        }

        var systemImage: String {
            switch self {
            case .peptideProtocol: "syringe.fill"
            case .researchCompound: "flask.fill"
            case .prescription, .medicalReference: "cross.case.fill"
            case .limitedHumanData: "exclamationmark.triangle.fill"
            }
        }

        /// The label and glyph *inside* the pill, so it is the `text` variant:
        /// an `accent` mark drawn on an `accent`-derived fill measures 2.82:1.
        var labelColor: Color {
            switch self {
            case .researchCompound, .limitedHumanData: .cautionText
            case .peptideProtocol, .prescription, .medicalReference: .infoText
            }
        }

        /// The mark color the pill's fill is derived from.
        var markColor: Color {
            switch self {
            case .researchCompound, .limitedHumanData: .cautionAccent
            case .peptideProtocol, .prescription, .medicalReference: .infoAccent
            }
        }
    }

    let kind: Kind

    var body: some View {
        Label(kind.title, systemImage: kind.systemImage)
            .font(.caption2.weight(.semibold))
            .textCase(CapsuleChipSize.compact.wordCase)
            .foregroundStyle(kind.labelColor)
            .padding(.horizontal, 9)
            .padding(.vertical, Spacing.xs)
            // Matches ``CategoryChip``'s fill: 0.10 is the alpha the accent
            // scales' text variants are contrast-gated against.
            .background(kind.markColor.opacity(Theme.Opacity.tint), in: skinChipShape())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(kind.detail))
    }
}

// No full-width framing banner component on this screen: the framing is
// ``SubstanceStatusMarker``, a chip in the header, and nothing else here wants a
// banner.
