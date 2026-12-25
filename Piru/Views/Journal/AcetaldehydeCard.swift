import SwiftUI

/// Acetaldehyde readout for alcohol, shown only when
/// the user has self-reported the ALDH2 "alcohol flush" variant and the entry is alcohol (the caller
/// gates it). ALDH2 carriers clear acetaldehyde, ethanol's first and toxic by-product, slowly, so it
/// accumulates: the flush is the toxicity, and acetaldehyde is an IARC Group 1 carcinogen whose
/// dose-dependent throat and esophageal cancer risk is markedly higher in flush-reactive drinkers.
/// Qualitative by the house labeling rule: a dose-scaled load band and the mechanism, never a µM number.
struct AcetaldehydeCard: View {
    /// Grams of ethanol in this dose, when it can be read as a mass (drives the qualitative load band).
    let gramsEthanol: Double?

    /// Qualitative acetaldehyde-exposure band — scales with the ethanol oxidized, which all passes
    /// through ADH to acetaldehyde. Ordinal only; never presented as a concentration.
    ///
    /// **These cut points do not belong in `concentration_effects`.**
    /// That table holds
    /// measured concentration→effect rows; these are counts of standard drinks
    /// with an ordinal word attached, and filing them there would give a display
    /// ladder the authority of a measurement — the same fabricated-µM claim the
    /// card's own doc comment refuses one line up.
    ///
    /// The band is safe to show as a traffic light here, where a daily-total one
    /// would not be, because it grades the *dose*
    /// against a mechanism that has no threshold rather than grading the reader
    /// against an authority's line — and the copy beside it says exactly that:
    /// there is no amount that clears as cleanly as it does for others.
    enum Load {
        case elevated
        case high
        case veryHigh

        init(standardDrinks: Double) {
            switch standardDrinks {
            case ..<1.5: self = .elevated
            case ..<3.5: self = .high
            default: self = .veryHigh
            }
        }

        var label: LocalizedStringKey {
            switch self {
            case .elevated: "Elevated"
            case .high: "High"
            case .veryHigh: "Very high"
            }
        }

        var tint: Color {
            switch self {
            case .elevated: .yellow
            case .high: .orange
            case .veryHigh: .red
            }
        }
    }

    private var load: Load? {
        guard let grams = gramsEthanol, grams > 0 else { return nil }
        return Load(standardDrinks: ByVolumeDosing.standardDrinks(grams: grams))
    }

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: Spacing.lg) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.cautionAccent)
                    .font(.piru(.title3))
                    .padding(.top, Spacing.xxs)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack {
                        Text("Acetaldehyde")
                            .sectionLabel()
                        Spacer(minLength: 8)
                        if let load {
                            Text(load.label)
                                .font(.caption.weight(.semibold))
                                .textCase(CapsuleChipSize.compact.wordCase)
                                .foregroundStyle(load.tint)
                                .padding(.horizontal, Spacing.md)
                                .padding(.vertical, 3)
                                .background(load.tint.opacity(Theme.Opacity.tint), in: skinChipShape())
                        }
                    }

                    Text("Your ALDH2 variant clears acetaldehyde (the first toxic byproduct of alcohol) slowly, so it accumulates. This buildup causes flushing, a racing heart, and nausea. Acetaldehyde is an IARC Group 1 carcinogen, so each drink carries higher long-term throat and esophageal cancer risk for people with alcohol flush. Less alcohol produces less acetaldehyde, and even small amounts clear more slowly than usual.")
                        .captionSecondary()

                    Text("Avoid mixing alcohol with metronidazole or certain other antibiotics. They block this same step and can cause a severe reaction even after a small drink.")
                        .captionSecondary()
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.vertical, Spacing.xxs)
        } header: {
            Text("Acetaldehyde (ALDH2)")
        } footer: {
            Text("Educational reference based on your self-reported alcohol flush.")
        }
    }
}
