import Foundation

extension StagedDose {
    /// The journal entry this staged dose commits as: the quick-log tray's Log
    /// button and the Log Dose shortcut both write through here.
    ///
    /// The tray-wide values come in as parameters, `nil` where the caller has
    /// none. `meal` lands on oral doses only, the stomach an oral dose waits
    /// in. Tags are trimmed and blank ones dropped. An unknown amount commits
    /// as ``DoseEntry/isUnknownDose`` with amount 0 and keeps no by-volume
    /// detail (volume, strength, drink name), since those describe an amount.
    func makeEntry(
        timestamp: Date,
        endTime: Date? = nil,
        tags: [String] = [],
        meal: MealState? = nil,
        location: PickedLocation? = nil,
    ) -> DoseEntry {
        // A colloquial or user-defined unit ("drink", "capsule") commits as the
        // mass it stands for, and an estimate's spread is in the same unit, so
        // both take the same factor.
        let alias = CustomUnitStore.current
            .mergedAliases(for: librarySubstance, named: substanceName)
            .first { $0.label.caseInsensitiveCompare(unit) == .orderedSame }
        let factor = alias?.amountPerUnit ?? 1
        return DoseEntry(
            substance: substanceName,
            amount: isUnknownAmount ? 0 : totalAmount * factor,
            unit: isUnknownAmount ? unit : alias?.unit ?? unit,
            route: route,
            saltForm: saltForm,
            isomer: isomer,
            releaseForm: releaseForm,
            productName: productName,
            substanceUID: substanceUID,
            displayNameSnapshot: displayNameSnapshot,
            timestamp: timestamp,
            endTime: endTime,
            notes: note.isEmpty ? nil : note,
            tags: Self.cleanedTags(tags),
            isBackgroundMed: isBackgroundMed,
            locationName: location?.name,
            latitude: location?.latitude,
            longitude: location?.longitude,
            hadGrapefruit: hadGrapefruit ? true : nil,
            meal: route == .oral ? meal : nil,
            isApproximate: isApproximate,
            amountDeviation: isApproximate ? amountDeviation.map { $0 * factor } : nil,
            isUnknownDose: isUnknownAmount,
            isExcludedFromInventory: isExcludedFromInventory,
            relativeAmount: relativeAmount,
            volumeML: isUnknownAmount ? nil : volumeML,
            abv: isUnknownAmount ? nil : abv,
            drinkName: isUnknownAmount ? nil : drinkName,
            combinationName: combinationName,
            injectionSite: InjectionSite.applies(to: route) ? injectionSite : nil,
        )
    }

    /// `tags` trimmed of surrounding spaces, blanks dropped, order kept.
    static func cleanedTags(_ tags: [String]) -> [String] {
        tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

extension QuickLogManager.LoggedDose {
    /// The chip a committed dose leaves in the quick-log list, for `amount` of it.
    init(_ dose: StagedDose, amount: Double) {
        self.init(
            substance: dose.substanceName, route: dose.route, amount: amount, unit: dose.unit,
            volumeML: dose.volumeML, abv: dose.abv, drinkName: dose.drinkName, emoji: dose.emoji,
            substanceUID: dose.substanceUID, isomer: dose.isomer,
            releaseForm: dose.releaseForm, saltForm: dose.saltForm, productName: dose.productName,
        )
    }
}
