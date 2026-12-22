import SwiftData
import SwiftUI

/// "Two cigarettes, just now": a dose said the way people say it.
@Observable
@MainActor
final class SpokenDose {
    let form: EverydayForm
    var substance: String
    var count: Double = 1
    var level = RelativeAmount.usual
    /// `nil` logs it now.
    var time: Date?

    init(form: EverydayForm) {
        self.form = form
        substance = form.substances[0]
    }

    /// "2 cigarettes", or "Usual vape" for a form nobody counts.
    var amountLabel: String {
        switch form.measure {
        case .count: Self.countLabel(count, form: form)
        case .level: level.text(unit: form.unit)
        }
    }

    static func countLabel(_ count: Double, form: EverydayForm) -> String {
        "\(count == 0.5 ? "½" : count.doseFormatted) \(form.unit.unitDisplay(for: count))"
    }

    /// What is in it, by the catalog's name.
    var substanceTitle: String {
        SubstanceLibrary.lookup(substance)?.displayTitle ?? substance
    }

    /// The dose as the tray would stage it.
    var staged: StagedDose {
        var dose = StagedDose(
            substanceName: substance, amount: form.measure == .count ? count : 0, unit: form.unit, route: .inhalation,
            librarySubstance: SubstanceLibrary.lookup(substance),
        )
        if form.measure == .level {
            dose.isUnknownAmount = true
            dose.relativeAmount = level
        }
        return dose
    }

    func log(in context: ModelContext) -> LoggedLine {
        let entry = FirstLog.log(staged, at: time, in: context)
        return LoggedLine(
            title: amountLabel, detail: substanceTitle, time: entry.timestamp,
            tint: SubstanceColorStore.defaultTint(for: substance),
        )
    }
}
