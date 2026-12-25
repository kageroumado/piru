import SwiftUI

/// The in-flight edit state for ``EntryDetailView``. Every editable fact of the
/// dose lives here as one `@Observable` unit — seeded from the committed entry
/// on `begin(from:)`, committed back on Done, discarded on Cancel (the next
/// `begin` re-seeds, so stale drafts never leak).
@Observable
@MainActor
final class EntryDraft {
    var amount = ""
    var unit = "mg"
    var route: RouteOfAdministration = .oral
    var saltForm: String?
    var isomer: String?
    var timestamp = Date.now
    var hasDuration = false
    var endTime = Date.now.addingTimeInterval(30 * 60)
    var notes = ""
    var tags: [String] = []
    var location: PickedLocation?
    var meal: MealState?
    /// Kept only for routes that take a site (``InjectionSite/applies(to:)``).
    var injectionSite: InjectionSite?
    /// The amount is an estimate, not a measured figure — carried onto the entry
    /// and shown as a `~` prefix.
    var isApproximate = false
    /// How far off the approximate amount may be, as typed: the `1` of
    /// "10 ± 1". Empty when none is given.
    var deviation = ""
    /// The dose has no amount at all — committed as `amount = 0` with
    /// ``DoseEntry/isUnknownDose`` set, and the amount field is irrelevant.
    var isUnknownDose = false
    /// Relative level for an unmeasured level-based dose (e.g. vape, hookah).
    var relativeAmount: RelativeAmount?
    /// Keeps the entry out of tracked inventory (``DoseEntry/isExcludedFromInventory``).
    var isExcludedFromInventory = false

    /// Whether Done may commit: an unknown dose needs no number; any other needs
    /// a parseable, positive one.
    var canCommit: Bool {
        isUnknownDose || parsedAmount != nil
    }

    /// The committed consumption end time, or `nil` for a point-in-time dose.
    var resolvedEndTime: Date? {
        guard hasDuration, endTime > timestamp else { return nil }
        return endTime
    }

    // By-volume editing (alcohol %ABV → grams).
    var byVolumeMode = false
    var volumeText = ""
    var abvText = ""
    var drinkName = ""
    var volumeUnit: UnitVolume = ByVolumeDefaults.preferredVolumeUnit

    /// The draft amount keeps a String binding (not `value:format:`) so the
    /// dose-level tint and badge update per keystroke. `begin(from:)` seeds the
    /// field with ``DecimalInput/editingText(_:locale:)`` so it reads back exactly.
    var parsedAmount: Double? {
        guard let value = DecimalInput.parse(amount), value > 0 else { return nil }
        return value
    }

    /// The deviation Done commits: a positive number on an approximate amount,
    /// else none.
    var parsedDeviation: Double? {
        guard isApproximate, !isUnknownDose else { return nil }
        return DoseReadout.validDeviation(DecimalInput.parse(deviation))
    }

    var enteredVolumeML: Double? {
        guard let value = DecimalInput.parse(volumeText), value > 0 else { return nil }
        return Measurement(value: value, unit: volumeUnit).converted(to: .milliliters).value
    }

    var enteredABV: Double? {
        guard let value = DecimalInput.parse(abvText), value > 0 else { return nil }
        return value
    }

    var trimmedDrinkName: String? {
        let trimmed = drinkName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func byVolumeGrams(capability: ByVolumeDosing?) -> Double? {
        guard let capability, let ml = enteredVolumeML, let abv = enteredABV else { return nil }
        let grams = capability.canonicalAmount(volumeML: ml, strength: abv)
        return grams > 0 ? grams : nil
    }

    func applyDrinkPreset(_ preset: DrinkPreset) {
        volumeText = ByVolumeDefaults.format(preset.volume.converted(to: volumeUnit).value)
        abvText = ByVolumeDefaults.format(preset.defaultABV)
    }

    func syncByVolumeAmount(capability: ByVolumeDosing?) {
        guard byVolumeMode else { return }
        unit = capability?.canonicalUnit ?? "g"
        amount = byVolumeGrams(capability: capability).map { ByVolumeDefaults.format($0) } ?? ""
    }

    /// Seed the drafts from a committed entry when entering edit mode.
    func begin(from entry: DoseEntry, hasByVolumeCapability: Bool) {
        amount = DecimalInput.editingText(entry.amount)
        unit = entry.unit
        route = entry.route
        saltForm = entry.saltForm
        isomer = entry.isomer
        timestamp = entry.timestamp
        if let end = entry.endTime, end > entry.timestamp {
            hasDuration = true
            endTime = end
        } else {
            hasDuration = false
            endTime = entry.timestamp.addingTimeInterval(30 * 60)
        }
        notes = entry.notes ?? ""
        tags = entry.tags
        isApproximate = entry.isApproximate
        deviation = entry.amountDeviation.map { DecimalInput.editingText($0) } ?? ""
        isUnknownDose = entry.isUnknownDose
        relativeAmount = entry.relativeAmount
        isExcludedFromInventory = entry.isExcludedFromInventory
        if entry.isUnknownDose { amount = "" }
        meal = entry.meal
        injectionSite = entry.injectionSite
        if let name = entry.locationName, let lat = entry.latitude, let lng = entry.longitude {
            location = PickedLocation(name: name, latitude: lat, longitude: lng)
        } else {
            location = nil
        }

        // By-volume round-trip: if this entry was logged by volume, restore the
        // drink-mode fields from its structured volume/ABV/name.
        byVolumeMode = false
        if hasByVolumeCapability, !entry.isUnknownDose, let ml = entry.volumeML, let abv = entry.abv {
            byVolumeMode = true
            // Display the stored milliliters in the current unit without mutating
            // `volumeUnit` (which would fire the conversion onChange on the
            // already-seeded text).
            volumeText = ByVolumeDefaults.format(
                Measurement(value: ml, unit: .milliliters).converted(to: volumeUnit).value,
            )
            abvText = ByVolumeDefaults.format(abv)
            drinkName = entry.drinkName ?? ""
        }
    }
}
