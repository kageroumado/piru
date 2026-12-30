import Foundation

/// A ``SubstanceShareCard`` written out as plain text, read from the same values the card
/// draws: the share sheet copies and sends it where no picture of the card can be drawn.
///
/// Every level carries the title, the category, the dose ladder of the card's route and its
/// onset, peak and total. Standard adds the reported effects, Rich the mechanism summary,
/// matching what each level adds to the card. The last line is the app's site.
struct SubstanceShareText {
    let substance: Substance
    let route: SubstanceRoute?
    let effects: [String]
    let mechanism: MechanismOfAction?
    let detail: ShareDetailLevel

    private enum Layout {
        static let effectCount = 6
        static let site = "piruapp.com"
    }

    init(_ card: SubstanceShareCard) {
        substance = card.substance
        route = card.route
        let reported = card.dedupedReportedEffects.map(\.displayName)
        effects = (reported.isEmpty ? card.substance.subjectiveEffects.map(\.name) : reported)
            .prefix(Layout.effectCount)
            .map(Self.capitalizingFirst)
        mechanism = card.mechanism
        detail = card.detail
    }

    /// The sources name effects in mixed case ("insomnia", "Increased heart rate"); one list
    /// reads as one style when each starts with a capital and keeps the rest as written.
    private static func capitalizingFirst(_ name: String) -> String {
        guard let first = name.first else { return name }
        return String(first).uppercased(with: .current) + name.dropFirst()
    }

    var text: String {
        var blocks = ["\(substance.displayTitle) · \(String(localized: substance.category.displayName))"]
        if let dose = doseBlock { blocks.append(dose) }
        if let duration = durationLine { blocks.append(duration) }
        if detail != .minimal, !effects.isEmpty {
            blocks.append("\(String(localized: "Reported effects")): \(effects.formatted(.list(type: .and)))")
        }
        if detail == .rich, let summary = mechanism?.displaySummary, !summary.isEmpty {
            blocks.append("\(String(localized: "Mechanism")): \(summary)")
        }
        blocks.append(Layout.site)
        return blocks.joined(separator: "\n\n")
    }

    private var doseBlock: String? {
        guard let route else { return nil }
        let doses = route.doses.bandDoseText(unit: route.unit)
        let names = [
            String(localized: "Threshold"), String(localized: "Light"), String(localized: "Common"),
            String(localized: "Strong"), String(localized: "Heavy"),
        ]
        let rows = names.indices.compactMap { index in doses[index].map { "\(names[index]): \($0)" } }
        guard !rows.isEmpty else { return nil }
        return ([String(localized: "Dose · \(route.route.displayName)")] + rows).joined(separator: "\n")
    }

    private var durationLine: String? {
        guard let duration = route?.duration else { return nil }
        let phases: [(String, DurationRange?)] = [
            (String(localized: "Onset"), duration.onset),
            (String(localized: "Peak"), duration.peak),
            (String(localized: "Total"), duration.displayTotal),
        ]
        let parts = phases.compactMap { name, range in range.map { "\(name) \($0.compactString)" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
