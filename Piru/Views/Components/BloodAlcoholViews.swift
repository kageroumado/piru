import SwiftUI

/// The line under an alcohol row that says what its parenthesized figure is,
/// and the weight it was sized for once the person has set one.
struct BloodAlcoholCaption: View {
    let estimate: BloodAlcoholEstimate

    var body: some View {
        if let weight = estimate.weight {
            Text("In parentheses: estimated blood alcohol, based on \(weight.bodyWeightFormatted)")
        } else {
            Text("In parentheses: estimated blood alcohol")
        }
    }
}

/// Opens Settings ▸ Your Body, where weight is typed in or read from Apple
/// Health. Shown while a blood-alcohol estimate rests on the population default.
struct AddWeightLink: View {
    /// Draws the disclosure chevron itself, for a card outside a `List`.
    var drawsChevron = false

    var body: some View {
        NavigationLink {
            YourBodyView()
        } label: {
            HStack(spacing: Spacing.md) {
                Label {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Add Your Weight")
                            .foregroundStyle(.primary)
                        Text("Blood alcohol estimates use an average weight of \(UserProfileStore.defaultWeight.bodyWeightFormatted) until you add yours.")
                            .captionSecondary()
                    }
                } icon: {
                    Image(systemName: "scalemass")
                        .foregroundStyle(Theme.accent)
                }
                if drawsChevron {
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
    }
}
