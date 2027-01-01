import Foundation
import SwiftData
import SwiftUI

// MARK: - Staged Dose Editor Model

/// Everything ``StagedDoseEditor`` types into: the amount field's text↔value
/// sync, the branded-pill picker's selection, and the by-volume (alcohol)
/// calculator's dials.
///
/// The staged dose itself stays a `@Binding` on the view. This model deliberately
/// keeps no copy of it — every method that has to write the dose takes it `inout`,
/// so there is exactly one source of truth for the amount and the editor's text
/// fields can never disagree with it.
@Observable
@MainActor
final class StagedDoseEditorModel {
    // MARK: Amount field

    var amountText = ""

    /// Suppresses the text→amount sync when `amountText` is being set *from* the
    /// dose (onAppear / stepper), so opening the editor never rewrites the staged
    /// amount through display rounding.
    var suppressAmountSync = false

    /// The field holds text that is not one number Piru can read without
    /// guessing (``DecimalInput/parse(_:locale:)``). The dose then carries no amount,
    /// so it can't be logged, and the editor says why.
    var amountTextIsUnreadable = false

    /// Bumped on each stepper tap — drives the value-change pulse + haptic.
    var stepTick = 0

    // MARK: Pill picker (branded fixed-strength meds)

    /// The chosen per-unit strength, or `nil` when the user dropped to free-form
    /// mg via the Custom chip.
    var pillStrength: Double?
    var pillCount = 1
    /// Guards the one-time seed of pill state from the staged amount on appear.
    var pillSeeded = false

    // MARK: By-volume custom logger (alcohol)

    var volumeText = ""
    var abvText = ""
    var drinkName = ""
    var drinkEmoji = ""
    var volumeUnit: UnitVolume = ByVolumeDefaults.preferredVolumeUnit

    // MARK: Injection site

    /// The rotation's next site for this substance and route, offered at the
    /// top of the site menu. `nil` until a site has been logged once.
    var suggestedInjectionSite: InjectionSite?

    // MARK: Grapefruit

    /// Whether this substance is CYP3A4-heavy — gates the per-dose grapefruit
    /// toggle. Resolved once on appear; the metabolism lookup shouldn't run every
    /// render.
    var isGrapefruitSubstrate = false

    // MARK: Inventory

    /// Whether a tracked own or shared inventory item would deduct this staged
    /// dose — gates the per-dose "Not from stock" pill.
    var hasMatchingInventory = false

    static let unitChoices = ["µg", "mg", "g", "mL", "IU"]

    /// Count units offered alongside mass/volume units for a given route.
    static func countUnits(for route: RouteOfAdministration) -> [String] {
        switch route {
        case .inhalation: ["puffs", "hits"]
        case .buccal: ["pouches"]
        case .oral, .sublingual: ["tabs", "caps", "drops"]
        case .subcutaneous: ["pens", "clicks"]
        case .topical: ["pumps", "drops"]
        default: []
        }
    }

    /// Whether `unit` is a whole-count unit (steps by 1 rather than fractional mass).
    static func isCountUnit(_ unit: String, aliases: [UnitAlias] = []) -> Bool {
        String.singularizableCountUnits.contains(unit.lowercased())
            || DoseQuantity.isInternationalUnit(unit)
            || aliases.contains { $0.label == unit }
    }

    // MARK: - Derived values

    var enteredVolumeML: Double? {
        guard let v = DecimalInput.parse(volumeText), v.isFinite, v > 0 else { return nil }
        return Measurement(value: v, unit: volumeUnit).converted(to: .milliliters).value
    }

    var enteredABV: Double? {
        guard let a = DecimalInput.parse(abvText), a.isFinite, a > 0 else { return nil }
        return a
    }

    /// Grams of ethanol implied by the dialed strength + volume, or `nil` until
    /// both are usable. A product past ``StagedDose/maximumAmount`` is `nil`
    /// too, so an absurd volume × concentration never reaches the tray.
    func customDrinkGrams(capability: ByVolumeDosing?) -> Double? {
        guard let cap = capability, let ml = enteredVolumeML, let abv = enteredABV else { return nil }
        let g = cap.canonicalAmount(volumeML: ml, strength: abv)
        return g.isFinite && g > 0 && g <= StagedDose.maximumAmount ? g : nil
    }

    /// Volume-stepper step in the displayed unit. Kind- and unit-aware: an injectable
    /// ester is drawn in tenths of a millilitre (a syringe, ~0.1–2 mL), so it steps by
    /// 0.1 mL; beverages (alcohol, coffee, tea) are poured in tens of millilitres, so
    /// they step by 10 mL.
    func volumeStep(capability: ByVolumeDosing?) -> Double {
        if capability?.isVialConcentration == true {
            return volumeUnit == .fluidOunces ? 0.05 : 0.1
        }
        return volumeUnit == .fluidOunces ? 0.5 : 10
    }

    /// Standard mass/volume units plus any unknown custom unit currently on the dose.
    func standardUnitChoices(current: String, route: RouteOfAdministration, aliases: [UnitAlias]) -> [String] {
        let countSet = Set(Self.countUnits(for: route))
        let aliasSet = Set(aliases.map(\.label))
        if Self.unitChoices.contains(current) || countSet.contains(current) || aliasSet.contains(current) {
            return Self.unitChoices
        }
        return [current] + Self.unitChoices
    }

    // MARK: - Amount

    func setAmount(_ value: Double, item: inout StagedDose) {
        stepTick += 1
        item.amount = value
        item.isUnknownAmount = false
        showAmount(value)
    }

    /// Toggle unknown-amount mode from the editor's Unknown pill. Turning it
    /// on preserves the staged components so toggling back restores them;
    /// turning it off repopulates the field from the preserved amount.
    func toggleUnknownAmount(item: inout StagedDose) {
        if item.isUnknownAmount {
            item.isUnknownAmount = false
            showAmount(item.amount)
        } else {
            item.isUnknownAmount = true
            item.isApproximate = false
            item.amountDeviation = nil
            item.isExcludedFromInventory = false
            amountTextIsUnreadable = false
            if !amountText.isEmpty {
                suppressAmountSync = true
                amountText = ""
            }
        }
        stepTick += 1
    }

    /// Measure the dose as `form`, or weigh it again when `nil`: a weighed dose
    /// restarts at the substance's reference amount, as a fresh draft does.
    func measure(as form: EverydayForm?, item: inout StagedDose) {
        if let form {
            item.measure(as: form)
        } else {
            item.measure(inMass: item.librarySubstance?.unit(for: item.route) ?? "mg")
            item.amount = item.referenceDose ?? 0
        }
        stepTick += 1
        guard item.everydayForm?.measure != .level else { return }
        showAmount(item.amount)
    }

    /// Weigh the dose as `preset`: its amount, in the unit a weighed dose uses,
    /// on its route when it names one. Whatever form or level the dose was
    /// measured by goes, since the preset is the measurement now.
    func apply(cannabisPreset preset: CannabisPreset, item: inout StagedDose) {
        if let route = preset.route { item.route = route }
        let staged = preset.stagingUnit(substance: item.librarySubstance, route: item.route)
        item.measure(inMass: staged.unit)
        setAmount(staged.amount, item: &item)
    }

    /// The unit menu's pick. Between weights the number stays, since the person
    /// is correcting its unit; a piece count or a level says nothing about
    /// milligrams, so leaving one empties the field.
    func setUnit(_ unit: String, item: inout StagedDose) {
        if let form = EverydayForm(unit: unit) {
            measure(as: form, item: &item)
        } else if item.everydayForm != nil {
            item.measure(inMass: unit)
            showAmount(item.amount)
        } else {
            item.unit = unit
        }
    }

    /// Apply a keystroke in the amount field to the staged dose.
    ///
    /// String binding (not `value:format:`) is deliberate — the staged amount must
    /// update per keystroke for the live dose-level / breakdown reclassification,
    /// and the suppress flag relies on owning the text. ``DecimalInput`` reads
    /// the separators; the field is populated from `doseFormatted` (ungrouped,
    /// with at most two fraction digits or a leading zero), which it reads as a
    /// decimal in every locale.
    func commitAmountText(to item: inout StagedDose) {
        if suppressAmountSync {
            suppressAmountSync = false
            return
        }
        // Clearing the field is how an unknown amount is declared: there is no
        // number left to log, and "0" would be a claim the user did not make.
        // Typing a digit back takes the row out of that state.
        let trimmed = amountText.trimmingCharacters(in: .whitespaces)
        item.isUnknownAmount = trimmed.isEmpty
        let parsed = trimmed.isEmpty ? nil : DecimalInput.parse(trimmed)
        amountTextIsUnreadable = !trimmed.isEmpty && parsed == nil
        item.amount = StagedDose.sanitizedAmount(parsed ?? 0)
    }

    /// Show `amount` in the field without letting the sync write it back.
    func showAmount(_ amount: Double) {
        amountTextIsUnreadable = false
        let text = amount > 0 ? amount.doseFormatted : ""
        // Armed only when the text changes: with no change `onChange` never
        // fires, and the flag would swallow the next keystroke.
        guard text != amountText else { return }
        suppressAmountSync = true
        amountText = text
    }

    // MARK: - By-volume dials

    /// Bump the strength field by `delta`, reformatted. Alcohol %ABV clamps to
    /// 0–95; a mg/mL concentration has no upper bound and retains two decimals.
    func adjustStrength(_ delta: Double, capability: ByVolumeDosing) {
        let current = DecimalInput.parse(abvText) ?? 0
        let raw = max(0, ((current + delta) * 100).rounded() / 100)
        let next = capability.isMassPerVolume ? raw : min(95, raw)
        abvText = next > 0 ? ByVolumeDefaults.format(next) : ""
        stepTick += 1
    }

    /// Bump the volume field by one `volumeStep` in the displayed unit, clamped ≥ 0.
    func adjustVolume(_ steps: Double, capability: ByVolumeDosing?) {
        let current = DecimalInput.parse(volumeText) ?? 0
        let next = max(0, current + steps * volumeStep(capability: capability))
        volumeText = next > 0 ? ByVolumeDefaults.format(next) : ""
        stepTick += 1
    }

    /// Re-render the volume field after the displayed unit changes.
    func convertVolumeText(from old: UnitVolume, to new: UnitVolume) {
        ByVolumeDefaults.preferredVolumeUnit = new
        guard let v = DecimalInput.parse(volumeText), v > 0 else { return }
        volumeText = ByVolumeDefaults.format(Measurement(value: v, unit: old).converted(to: new).value)
    }

    /// Fill the ABV/volume fields from the staged dose's structured metadata (or,
    /// if it only has grams from a By-Mass edit, derive a volume at a default
    /// strength) so By Volume is never blank. `force` overwrites existing text.
    func seedByDrinkFieldsIfNeeded(from item: StagedDose, capability: ByVolumeDosing?, force: Bool = false) {
        guard let capability else { return }
        if !force, !(volumeText.isEmpty && abvText.isEmpty) { return }
        if let abv = item.abv, let ml = item.volumeML {
            abvText = ByVolumeDefaults.format(abv)
            volumeText = ByVolumeDefaults.format(Measurement(value: ml, unit: .milliliters).converted(to: volumeUnit).value)
        } else if item.amount > 0, !capability.isMassPerVolume {
            // Alcohol grams-only dose: hold a default 5% ABV and back-derive volume
            // so By Volume is never blank. An ester has no default concentration to
            // assume — leave the fields blank for the user to enter the vial's mg/mL.
            let abv = item.abv ?? 5
            abvText = ByVolumeDefaults.format(abv)
            let ml = ByVolumeDosing.volumeML(grams: item.amount, abv: abv)
            volumeText = ByVolumeDefaults.format(Measurement(value: ml, unit: .milliliters).converted(to: volumeUnit).value)
        }
    }

    /// Give a fresh by-volume draft the substance's most recent by-volume log
    /// as its starting point — the same drink or the same vial, ready to adjust
    /// — instead of 0 mL at 0 %. A draft seeded from the fallback first preset
    /// also upgrades to the user's most recent drink when history exists; a row
    /// re-opened with its own user-entered volume, strength, or grams keeps them.
    func seedFromLastByVolumeLog(item: inout StagedDose, capability: ByVolumeDosing, context: ModelContext) {
        let isUneditedDraft = (item.abv == nil && item.volumeML == nil && item.amount <= 0)
            || item.isDefaultByVolumeSeed
        guard isUneditedDraft,
              let last = Self.lastByVolumeEntry(substance: item.substanceName, saltForm: item.saltForm, context: context),
              let abv = last.abv, let ml = last.volumeML, abv > 0, ml > 0
        else { return }
        item.abv = abv
        item.volumeML = ml
        let grams = capability.canonicalAmount(volumeML: ml, strength: abv)
        if grams.isFinite, grams > 0, grams <= StagedDose.maximumAmount {
            item.components = [StagedDose.Component(amount: (grams * 10).rounded() / 10)]
            item.isUnknownAmount = false
        }
        if capability.isVialConcentration {
            // A vial's concentration is the durable fact; the last draw's volume
            // is the first candidate for this one.
            item.drinkName = last.drinkName
        } else if let name = last.drinkName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            item.drinkName = name
            item.emoji = Self.presetEmoji(named: name, substance: item.substanceName, context: context)
        } else {
            item.drinkName = nil
            item.emoji = nil
        }
        item.isDefaultByVolumeSeed = false
    }

    private static func lastByVolumeEntry(substance: String, saltForm: String?, context: ModelContext) -> DoseEntry? {
        var descriptor = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.substance == substance && $0.saltForm == saltForm && $0.volumeML != nil && $0.abv != nil },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// The glyph of the saved preset a logged drink was named after — the entry
    /// itself keeps no emoji.
    private static func presetEmoji(named name: String, substance: String, context: ModelContext) -> String? {
        let lower = substance.lowercased()
        var descriptor = FetchDescriptor<CustomDrinkPreset>(
            predicate: #Predicate { $0.substanceName == lower && $0.name == name },
        )
        descriptor.fetchLimit = 1
        guard let emoji = try? context.fetch(descriptor).first?.emoji, !emoji.isEmpty else { return nil }
        return emoji
    }

    /// In By Mass, keep `item.volumeML` consistent with the edited grams by
    /// re-deriving volume at the held ABV — so flipping back to By Volume shows a
    /// matching volume rather than a stale or zeroed one.
    func reprojectVolumeFromGrams(item: inout StagedDose, capability: ByVolumeDosing) {
        if capability.isMassPerVolume {
            // Only reproject against a concentration the user actually entered —
            // there is no default mg/mL to assume.
            guard let strength = item.abv, strength > 0 else { return }
            item.volumeML = item.amount > 0 ? capability.volumeML(forAmount: item.amount, strength: strength) : nil
        } else {
            let abv = item.abv ?? 5
            item.abv = abv
            item.volumeML = item.amount > 0 ? ByVolumeDosing.volumeML(grams: item.amount, abv: abv) : nil
        }
    }

    /// Push the custom drink's grams + metadata onto the staged dose. Only writes
    /// once a usable volume + strength is entered, so opening the logger on a dose
    /// already staged from a chip never wipes its grams.
    func syncCustomDrink(item: inout StagedDose, capability: ByVolumeDosing?, byDrinkPreferred: Bool) {
        guard byDrinkPreferred, let capability, let grams = customDrinkGrams(capability: capability) else { return }
        item.components = [StagedDose.Component(amount: (grams * 10).rounded() / 10)]
        item.isUnknownAmount = false
        item.unit = capability.canonicalUnit
        item.volumeML = enteredVolumeML
        item.abv = enteredABV
        let trimmed = drinkName.trimmingCharacters(in: .whitespacesAndNewlines)
        item.drinkName = trimmed.isEmpty ? nil : trimmed
        item.emoji = drinkEmoji.isEmpty ? nil : drinkEmoji
        item.isDefaultByVolumeSeed = false
    }

    /// Fill the dials from a chosen preset. A volume-less preset fills only the
    /// strength, leaving the current volume to dial.
    func apply(preset: CustomDrinkPreset, item: inout StagedDose, capability: ByVolumeDosing?, byDrinkPreferred: Bool) {
        item.isDefaultByVolumeSeed = false
        abvText = ByVolumeDefaults.format(preset.strengthABV)
        if let ml = preset.volumeML {
            volumeText = ByVolumeDefaults.format(Measurement(value: ml, unit: .milliliters).converted(to: volumeUnit).value)
        }
        drinkName = preset.name
        drinkEmoji = preset.emoji
        syncCustomDrink(item: &item, capability: capability, byDrinkPreferred: byDrinkPreferred)
    }

    // MARK: - Pill picker

    /// Adopt a strength chip: the dose becomes `pillCount` units of this strength.
    func selectStrength(_ mg: Double, item: inout StagedDose) {
        if pillCount < 1 { pillCount = 1 }
        pillStrength = mg
        item.components = [StagedDose.Component(amount: mg, count: pillCount)]
        item.isUnknownAmount = false
        stepTick += 1
    }

    /// Drop to free-form mg (the Custom chip): keep the current amount and seed the
    /// stepper's text field so it opens populated rather than blank.
    func selectFreeForm(item: StagedDose) {
        pillStrength = nil
        showAmount(item.amount)
        stepTick += 1
    }

    func setPillCount(_ newCount: Int, item: inout StagedDose) {
        let clamped = max(1, newCount)
        pillCount = clamped
        if let strength = pillStrength {
            item.components = [StagedDose.Component(amount: strength, count: clamped)]
            item.isUnknownAmount = false
        }
        stepTick += 1
    }

    /// Seed the picker once from the staged amount: if it already factors as a
    /// whole number of a catalog strength, adopt that; otherwise pre-select the
    /// strength nearest the staged/reference amount (one pill) so the picker opens
    /// meaningful.
    func seedPillIfNeeded(_ product: ProductStrengths, item: inout StagedDose) {
        guard !pillSeeded else { return }
        pillSeeded = true
        // Largest strength first, so a 10 mg dose seeds as one 10 mg tablet rather
        // than two 5 mg — matching how a person actually holds their pills (the box
        // is 20 mg tablets, not four 5s).
        for strength in product.strengths.sorted(by: >) where strength > 0 {
            let ratio = item.amount / strength
            let rounded = ratio.rounded()
            if rounded >= 1, rounded <= Double(CombinationComponent.maximumUnits), abs(ratio - rounded) < 0.001 {
                pillStrength = strength
                pillCount = Int(rounded)
                return
            }
        }
        let target = item.amount > 0 ? item.amount : (item.referenceDose ?? product.strengths.first ?? 0)
        if let nearest = product.strengths.min(by: { abs($0 - target) < abs($1 - target) }) {
            pillStrength = nearest
            pillCount = 1
            item.components = [StagedDose.Component(amount: nearest, count: 1)]
        }
    }

    // MARK: - Solution (any substance by volume)

    /// Open a solution's By Volume on the concentration this substance was
    /// last logged at by volume, and back-derive the volume from a mass
    /// already entered, so the fields read the same dose rather than blank.
    /// A row that already carries a concentration keeps it.
    func seedSolution(item: inout StagedDose, context: ModelContext) {
        if item.abv == nil,
           let last = Self.lastByVolumeEntry(substance: item.substanceName, saltForm: item.saltForm, context: context),
           last.unit == item.unit, let perML = last.abv, perML > 0 {
            item.abv = perML
            if item.amount <= 0 { item.volumeML = last.volumeML }
        }
        if item.volumeML == nil, item.amount > 0, let perML = item.abv {
            let volume = ByVolumeDosing.volumeML(mass: item.amount, concentrationPerML: perML)
            item.volumeML = volume > 0 ? volume : nil
        }
        // A concentration with no volume yet still shows, so only the draw is left to type.
        if item.volumeML == nil, let perML = item.abv {
            abvText = ByVolumeDefaults.format(perML)
        }
    }

    /// Drop a solution's volume and concentration when it goes back to By
    /// Mass, keeping its mass.
    func clearSolution(item: inout StagedDose) {
        item.volumeML = nil
        item.abv = nil
        item.drinkName = nil
    }

    /// Drop the drink a dose was staged as, keeping its mass. The strength and
    /// volume fields keep their text, so By Volume reopens on the same cup.
    func dropDrink(item: inout StagedDose) {
        item.volumeML = nil
        item.abv = nil
        item.drinkName = nil
        item.emoji = nil
        item.isDefaultByVolumeSeed = false
    }

    // MARK: - Grapefruit

    func resolveGrapefruitSubstrate(substanceName: String) {
        isGrapefruitSubstrate = MetabolicModulation
            .clearanceEnzymes(forSubstanceName: substanceName)
            .contains(.cyp3a4)
    }

    // MARK: - Inventory

    func resolveMatchingInventory(
        for item: StagedDose,
        at date: Date,
        recipientID: UUID?,
        context: ModelContext,
    ) {
        hasMatchingInventory = InventoryService.matchingTrackedItem(
            substance: item.substanceName,
            substanceUID: item.librarySubstance?.substanceUID,
            saltForm: item.saltForm,
            isomer: item.isomer,
            productName: item.productName,
            at: date,
            in: context,
            recipientID: recipientID,
        ) != nil
    }
}
