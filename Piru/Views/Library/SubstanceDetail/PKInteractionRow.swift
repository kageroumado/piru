import SwiftUI

/// One measured pharmacokinetic interaction: what a named counterpart does to this
/// substance's exposure, by which enzyme, from which study.
///
/// Styled as a measurement, not a warning — no severity color, no alert glyph. The
/// row deliberately reads at the same weight as the Metabolism rows beside it,
/// because that is what it is: a sourced PK fact about this drug. The severity
/// ladder belongs to ``InteractionChecker``'s class rules, which are shown
/// elsewhere and are a different kind of claim.
struct PKInteractionRow: View {
    let hit: SubstanceStore.PKInteractionHit
    /// What the row is about, in the user's names: the counterpart on the
    /// substance's own page, the logged pair in a session.
    let title: String
    var accent: Color = Theme.secondaryLabel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                // `verbatim`: already in the user's names, or a class name copied
                // from its source, which is not a catalog key.
                Text(verbatim: title)
                    .sectionLabel()
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let mechanism = hit.mechanism {
                    Text(verbatim: ReferenceProse.localized(mechanism))
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                        .multilineTextAlignment(.trailing)
                }
            }
            if let effect = hit.labeledEffect {
                Text(verbatim: ReferenceProse.localized(effect))
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let ki = hit.kiMicromolar {
                Text("Kᵢ \(ki.doseFormatted) µM")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
            }
            // "AUC increased ~2.6×" is a number somebody measured; the row was
            // fetched with its DOI/PMID and printed without them, which reads as
            // the app's own claim.
            sourceLine(slug: hit.sourceSlug, detail: nil, citation: hit.citation, accent: accent)
                .font(.caption2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
