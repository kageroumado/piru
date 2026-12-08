import SwiftUI

/// Current circulating ethanol, using the same pooled course as the remaining
/// amount and curve. Weight is the profile's manual / Health value or its
/// explicitly disclosed population default; no body-composition data is inferred.
struct AlcoholBACReadout: View {
    let active: ActiveSubstance

    var body: some View {
        if let substance = SubstanceLibrary.lookup(active.name),
           let alcohol = SubstanceLibrary.lookup("Alcohol"), substance.id == alcohol.id,
           let course = active.zeroOrderCourse,
           let vd = SubstanceLibrary.distributionVolumeLitersPerKilogram(for: substance) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let profile = UserProfileStore.shared
                if let bac = course.bloodAlcoholGramsPerDeciliter(at: context.date, weightKg: profile.effectiveWeightKg, vdLitersPerKg: vd) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Estimated BAC: \(bac.formatted(.number.precision(.fractionLength(3)))) g/dL")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        Text("Based on \(profile.effectiveWeightKg.doseFormatted) kg and logged drinks. A model, not a measurement.")
                            .captionSecondary()
                        if profile.isWeightEstimated {
                            Text("Using the average 60 kg. Set your weight in Your Body for a personal estimate.")
                                .captionSecondary()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Spacing.md)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
