import SwiftData
import SwiftUI
import WidgetKit

// MARK: - Host

/// Resolves the optional item id and hosts the add/restock form as a navigator
/// sheet (so `navigator.dismiss()` works).
struct InventoryItemFormHost: View {
    let itemID: UUID?
    let prefillSubstance: String?
    let prefillSalt: String?
    var prefill: InventoryPrefill?

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let item = itemID.flatMap { SharedInventory.shared.item(id: $0, in: modelContext) }
        InventoryItemForm(
            existingItem: item,
            prefillSubstance: prefillSubstance,
            prefillSalt: prefillSalt,
            prefill: prefill,
        )
        // A shared-in item restocks in its owner's store.
        .environment(\.modelContext, item?.modelContext ?? modelContext)
    }
}

// MARK: - Amount draft

/// The stock a form states, in one of two shapes: a plain amount in a unit
/// ("500 mg", "30 mL"), or a count of pieces at a strength ("28 × 36 mg") —
/// the shape a box prints and the scanner reads. Counted stock keeps the count
/// as the item's unit (`tabs`, `caps`) with the strength alongside, so "28
/// tabs" stays 28 tabs rather than a flat 1,008 mg.
@MainActor @Observable
final class InventoryAmountDraft {
    enum Mode: Hashable {
        case amount
        case packs
        case pieces
    }

    /// What the form commits: the stock in the unit it was stated in, with the
    /// per-piece/concentration strength and pack size when provided.
    struct Stated {
        let amount: Double
        let unit: String
        let unitStrengthMG: Double?
        let packSize: Double?
    }

    static let unitOptions = ["µg", "mg", "g", "mL", "IU", "caps", "tabs", "drops", "pumps", "pens"]
    static let countUnitOptions = ["tabs", "caps", "pens"]

    var mode: Mode = .amount
    var amount: Double = 0
    var unit = "mg"
    var packCount: Double = 1
    var packSize: Double = 0
    var count: Double = 0
    var countUnit = "tabs"
    var strengthMG: Double = 0

    /// Total units added when restocking or creating by packs (`packCount × packSize`).
    var packTotal: Double {
        max(0, packCount) * max(0, packSize)
    }

    /// A restock opens pre-filled with what you last bought (the most recent
    /// restock / initial amount), falling back to ~10 strong doses; when the
    /// item carries a saved ``InventoryItem/packSize``, opens in ``Mode/packs``
    /// ready to pick a pack count. A fresh add starts at 0 until a substance is
    /// picked (`seed(from:)` then fills it). From the box scanner, a pack count
    /// opens the pieces shape with the count and any printed strength in place;
    /// a liquid ("30 mL") is a plain amount.
    init(prefill: InventoryPrefill?, existingItem: InventoryItem?) {
        if let existingItem {
            unit = existingItem.unit
            let lastBuy = Self.lastBuy(of: existingItem)
            amount = lastBuy
            strengthMG = existingItem.unitStrengthMG ?? 0
            if let savedPack = existingItem.packSize, savedPack > 0 {
                packSize = savedPack
                if prefill == nil {
                    mode = .packs
                    let ratio = lastBuy / savedPack
                    if lastBuy > 0, ratio >= 1, abs(ratio - ratio.rounded()) < 0.001 {
                        packCount = ratio.rounded()
                    } else {
                        packCount = 1
                    }
                }
            } else if lastBuy > 0 {
                packSize = lastBuy
            }
        }
        guard let prefill, let packCount = prefill.count, packCount > 0 else { return }
        if let packUnit = prefill.unit, !InventoryMath.isCountUnit(packUnit) {
            mode = .amount
            amount = packCount
            unit = packUnit
        } else {
            // A counted item restocks in its own unit, whatever noun the box
            // used for its pieces.
            mode = .pieces
            count = packCount
            if let itemUnit = existingItem?.unit, InventoryMath.isCountUnit(itemUnit) {
                countUnit = itemUnit
            } else {
                countUnit = prefill.unit ?? "tabs"
            }
            strengthMG = prefill.strengthMG ?? existingItem?.unitStrengthMG ?? 0
        }
    }

    var stated: Stated {
        let optionalStrength = InventoryMath.supportsStrength(unit) && strengthMG > 0 ? strengthMG : nil
        return switch mode {
        case .amount:
            Stated(amount: amount, unit: unit, unitStrengthMG: optionalStrength, packSize: nil)
        case .packs:
            Stated(
                amount: packTotal,
                unit: unit,
                unitStrengthMG: optionalStrength,
                packSize: packSize > 0 ? packSize : nil,
            )
        case .pieces:
            Stated(amount: count, unit: countUnit, unitStrengthMG: strengthMG > 0 ? strengthMG : nil, packSize: nil)
        }
    }

    /// The stated stock reconciled into `item`'s unit for a restock — packs
    /// directly multiply into `item.unit`, a count meets a milligram item
    /// through its strength, and a substance's custom unit aliases reconcile
    /// through their mass definition; `nil` when the two cannot be reconciled.
    func restockAmount(for item: InventoryItem) -> Double? {
        if mode == .packs {
            return packTotal > 0 ? packTotal : nil
        }
        let stated = stated
        let strength = item.unitStrengthMG ?? stated.unitStrengthMG
        let strengthUnit = item.unitStrengthMG != nil ? item.unit : stated.unit
        return InventoryMath.convert(
            stated.amount,
            from: stated.unit,
            to: item.unit,
            unitStrengthMG: strength,
            strengthUnit: strength != nil ? strengthUnit : nil,
            aliases: InventoryMath.unitAliases(for: item.substance),
        )
    }

    /// Adopt a picked library substance's dosing unit (peptides, etc. aren't
    /// oral) and, while the amount is still empty, seed it with roughly ten
    /// strong doses — a sensible "fresh supply" the user can adjust.
    func seed(from substance: Substance, saltForm: String?) {
        let resolved = substance.unit(for: substance.defaultRoute, saltForm: saltForm)
        unit = resolved.isEmpty ? "mg" : resolved
        if amount == 0,
           let strong = InventoryMath.representativeStrongDose(
               substance: substance.name, saltForm: saltForm, unit: unit,
           ) {
            amount = Self.roundToTwoSignificantFigures(strong * 10)
        }
    }

    /// Switch the form's unit while keeping amounts sensible: converts across
    /// compatible families (mg ↔ g, or mass ↔ count when strength is set) and
    /// resets unconvertible mass amounts (e.g. 480 mg) to a clean count default
    /// instead of carrying 480 over to tabs/caps/pens.
    func switchUnit(to newUnit: String, substanceName: String, saltForm: String?) {
        let oldUnit = unit
        guard DoseQuantity.unitKey(oldUnit) != DoseQuantity.unitKey(newUnit) else {
            unit = newUnit
            return
        }
        unit = newUnit
        let aliases = InventoryMath.unitAliases(for: substanceName)
        let strength = strengthMG > 0 ? strengthMG : nil
        let strengthUnit: String? = if strength != nil {
            InventoryMath.supportsStrength(oldUnit)
                ? oldUnit
                : (InventoryMath.supportsStrength(newUnit) ? newUnit : nil)
        } else {
            nil
        }

        if amount > 0 {
            if let converted = InventoryMath.convert(
                amount,
                from: oldUnit,
                to: newUnit,
                unitStrengthMG: strength,
                strengthUnit: strengthUnit,
                aliases: aliases,
            ) {
                amount = InventoryMath.isWholeCountUnit(newUnit) ? max(1, converted.rounded()) : converted
            } else if InventoryMath.isWholeCountUnit(newUnit) {
                amount = Self.defaultCount(for: newUnit)
            } else if let strong = InventoryMath.representativeStrongDose(
                substance: substanceName, saltForm: saltForm, unit: newUnit,
            ) {
                amount = Self.roundToTwoSignificantFigures(strong * 10)
            } else {
                amount = 0
            }
        }

        if packSize > 0 {
            if let converted = InventoryMath.convert(
                packSize,
                from: oldUnit,
                to: newUnit,
                unitStrengthMG: strength,
                strengthUnit: strengthUnit,
                aliases: aliases,
            ) {
                packSize = InventoryMath.isWholeCountUnit(newUnit) ? max(1, converted.rounded()) : converted
            } else if InventoryMath.isWholeCountUnit(newUnit) {
                packSize = Self.defaultCount(for: newUnit)
            } else {
                packSize = 0
            }
        }
    }

    static func defaultCount(for unit: String) -> Double {
        switch DoseQuantity.unitKey(unit) {
        case "pens": 1
        case "tabs", "caps": 30
        default: 10
        }
    }

    private static func lastBuy(of item: InventoryItem) -> Double {
        if let lastBuy = InventoryMath.lastRefill(of: item) { return lastBuy }
        if let strong = InventoryMath.representativeStrongDose(
            substance: item.substance, saltForm: item.saltForm, unit: item.unit,
        ) {
            return roundToTwoSignificantFigures(strong * 10)
        }
        return 0
    }

    /// Round a seed amount to two significant figures so the default reads as a
    /// clean number (3,250 → 3,300) rather than a noisy midpoint.
    private static func roundToTwoSignificantFigures(_ value: Double) -> Double {
        guard value > 0 else { return value }
        let magnitude = pow(10, floor(log10(value)) - 1)
        return (value / magnitude).rounded() * magnitude
    }
}

// MARK: - Form

/// Add a new tracked item or restock an existing one. With an `existingItem` it's
/// a restock (Substance omitted, unit fixed); otherwise it's the add form. When
/// opened from a substance screen the substance is prefilled and fixed. From
/// the box scanner, `prefill` fills in what the box stated (see
/// ``InventoryAmountDraft``); with no count read, the amount opens empty and
/// focused.
///
/// Uses ✕ / ✓ nav icons with the ✓ as the commit — no bottom button.
struct InventoryItemForm: View {
    let existingItem: InventoryItem?
    let prefillSubstance: String?
    let prefillSalt: String?
    let prefill: InventoryPrefill?

    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext

    @State private var substanceName: String
    @State private var draft: InventoryAmountDraft
    @State private var useBaseline = false
    @State private var note: String
    /// The library match for the typed name, when one was picked. `nil` for a
    /// custom (off-library) substance — still trackable, just no unit default.
    @State private var selectedSubstance: Substance?
    /// The isomer or product a new item narrows to; ``InventoryFormChoice/any``
    /// is the plain item.
    @State private var formChoice: InventoryFormChoice

    init(existingItem: InventoryItem?, prefillSubstance: String?, prefillSalt: String?, prefill: InventoryPrefill? = nil) {
        self.existingItem = existingItem
        self.prefillSubstance = prefillSubstance
        self.prefillSalt = prefillSalt
        self.prefill = prefill
        _substanceName = State(initialValue: existingItem?.substance ?? prefillSubstance ?? "")
        _draft = State(initialValue: InventoryAmountDraft(prefill: prefill, existingItem: existingItem))
        _note = State(initialValue: prefill?.note ?? "")
        _formChoice = State(initialValue: .any)
    }

    private var isRestock: Bool {
        existingItem != nil
    }
    private var substanceFixed: Bool {
        existingItem != nil || prefillSubstance != nil
    }
    private var itemSalt: String? {
        existingItem?.saltForm ?? prefillSalt
    }

    /// Resolved substance name (no salt) for the nav title.
    private var titleName: String {
        SubstanceLibrary.lookup(substanceName)?.displayTitle ?? substanceName
    }

    /// The library substance a new item is for: the one picked in search, or
    /// the prefilled one. `nil` on a restock, whose identity is fixed.
    private var formSubstance: Substance? {
        guard existingItem == nil else { return nil }
        if let selectedSubstance { return selectedSubstance }
        return prefillSubstance.flatMap { SubstanceLibrary.lookup($0) }
    }

    /// Concise bar title; on Restock, the item's full title + strength sit in
    /// the subtitle so strength (e.g. `10 mg`) never truncates at 390pt.
    private var navTitle: String {
        if existingItem != nil { return String(localized: "Restock") }
        if substanceFixed { return String(localized: "Track · \(titleName)") }
        return String(localized: "Track Substance")
    }

    /// "Set as new baseline" once an item already has one, else "Use as baseline".
    private var baselineLabel: LocalizedStringKey {
        (existingItem?.hasBaseline ?? false) ? "Set as new baseline" : "Use as baseline"
    }

    private var canCommit: Bool {
        if let existingItem { return (draft.restockAmount(for: existingItem) ?? 0) > 0 }
        return !substanceName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                substanceSection
                if let formSubstance {
                    InventoryFormSection(
                        options: InventoryFormChoice.options(for: formSubstance),
                        selection: $formChoice,
                    )
                }
                InventoryAmountSection(
                    draft: draft,
                    isRestock: isRestock,
                    // A counted item restocks in its own unit; the pieces shape
                    // is for stating a box against a plain amount.
                    allowsPieces: !InventoryMath.isCountUnit(existingItem?.unit ?? ""),
                    substanceName: substanceName,
                    saltForm: itemSalt,
                    focusesOnOpen: prefill != nil,
                )
                if existingItem == nil {
                    let choice = formSubstance == nil ? InventoryFormChoice.any : formChoice
                    InventoryMergeNotice(
                        draft: draft,
                        substanceName: substanceName.trimmingCharacters(in: .whitespaces),
                        saltForm: prefillSalt,
                        isomer: choice.isomer,
                        productName: choice.productName,
                    )
                }
                baselineSection
                noteSection
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .scrollDismissesKeyboard(.interactively)
            .themedPage()
            .navigationTitle(navTitle)
            .inlineNavigationTitle()
            .toolbar {
                if let existingItem {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text("Restock")
                                .font(.headline)
                                .lineLimit(1)
                            Text(verbatim: existingItem.displayTitle)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryLabel)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text("Restock \(existingItem.displayTitle)"))
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { navigator.dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { commit() } label: { Image(systemName: "checkmark") }
                        .accessibilityLabel("Save")
                        .disabled(!canCommit)
                }
            }
        }
    }

    // MARK: - Sections

    /// Only the generic add-from-manager form shows a substance picker; opened
    /// from a substance (track or restock) the substance lives in the nav title.
    @ViewBuilder
    private var substanceSection: some View {
        if !substanceFixed {
            Section {
                SubstanceSearchField(text: $substanceName) { selected, matchedAlias in
                    selectSubstance(selected, matchedAlias: matchedAlias)
                } onCustom: {
                    selectedSubstance = nil
                    formChoice = .any
                }
                if selectedSubstance == nil, !substanceName.isEmpty {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "info.circle")
                            .accessibilityHidden(true)
                        Text("Custom substance. Its doses count by exact name match.")
                    }
                    .captionSecondary()
                }
            } header: {
                Text("Substance")
            }
            .listRowBackground(CardBackground())
        }
    }

    /// Adopt a picked library substance: lock in its canonical name and let the
    /// draft take its unit and a seed amount. Both stay user-editable. A search
    /// that matched a product or an isomer's name ("Adderall", "Dexedrine")
    /// opens with that form chosen.
    private func selectSubstance(_ substance: Substance, matchedAlias: String?) {
        selectedSubstance = substance
        substanceName = substance.name
        formChoice = InventoryFormChoice.matching(matchedAlias, in: InventoryFormChoice.options(for: substance))
        draft.seed(from: substance, saltForm: prefillSalt)
    }

    private var baselineSection: some View {
        Section {
            Toggle(baselineLabel, isOn: $useBaseline)
                .tint(Theme.accent)
        } footer: {
            Text("Sets the resulting amount as a full supply so the supply bar shows how much remains. Leave off if this is not a full restock.")
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(CardBackground())
    }

    /// The note field is always present; an empty note simply isn't saved.
    private var noteSection: some View {
        Section {
            TextField("Add note…", text: $note, axis: .vertical)
                .accessibilityLabel(Text("Note"))
                .accessibilityIdentifier("inventory.form.note")
                .lineLimit(1 ... 4)
        } header: {
            Text("Note")
        }
        .listRowBackground(CardBackground())
    }

    // MARK: - Commit

    private func commit() {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = trimmedNote.isEmpty ? nil : trimmedNote
        if let item = existingItem {
            SharedInventory.write(to: item) {
                InventoryService.restock(
                    item,
                    amount: draft.restockAmount(for: item) ?? 0,
                    note: note,
                    setBaseline: useBaseline,
                    unitStrengthMG: draft.stated.unitStrengthMG,
                    packSize: draft.stated.packSize,
                    in: modelContext,
                )
            }
        } else {
            let stated = draft.stated
            // A choice made for a substance the field no longer names is void.
            let choice = formSubstance == nil ? InventoryFormChoice.any : formChoice
            InventoryService.create(
                substance: substanceName.trimmingCharacters(in: .whitespaces),
                saltForm: prefillSalt,
                isomer: choice.isomer,
                productName: choice.productName,
                unit: stated.unit,
                initial: stated.amount,
                threshold: nil,
                setBaseline: useBaseline,
                note: note,
                unitStrengthMG: stated.unitStrengthMG,
                packSize: stated.packSize,
                in: modelContext,
            )
        }
        WidgetCenter.shared.reloadAllTimelines()
        navigator.dismiss()
    }
}

// MARK: - Merge notice

/// Says, before the save, that this stock joins an item already tracked: the
/// add form restocks a matching item where it finds one, and a second item
/// that never appears reads as a lost entry. Its own view so the items query
/// and the draft's figures stay out of the form's body.
private struct InventoryMergeNotice: View {
    let draft: InventoryAmountDraft
    let substanceName: String
    let saltForm: String?
    let isomer: String?
    let productName: String?

    @Query private var items: [InventoryItem]

    var body: some View {
        let stated = draft.stated
        if !substanceName.isEmpty, let existing = InventoryService.mergeTarget(
            substance: substanceName,
            saltForm: saltForm,
            isomer: isomer,
            productName: productName,
            unit: stated.unit,
            unitStrengthMG: stated.unitStrengthMG,
            among: items,
        ) {
            let stock = "\(existing.currentQuantity.inventoryFormatted) \(existing.unit.unitDisplay(for: existing.currentQuantity))"
            Section {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text("Adds to the \(stock) you already track.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .captionSecondary()
                .accessibilityIdentifier("inventory.form.mergeNotice")
            }
            .listRowBackground(Color.clear)
        }
    }
}

// MARK: - Amount section

/// The amount editor: a shape picker (plain amount, or count × strength) over
/// the stepper rows for the chosen shape. Its own view so a keystroke in the
/// amount re-renders the steppers, not the whole form.
private struct InventoryAmountSection: View {
    @Bindable var draft: InventoryAmountDraft
    let isRestock: Bool
    let allowsPieces: Bool
    let substanceName: String
    let saltForm: String?
    /// Open with the keyboard on the first empty figure — for a form that
    /// arrived from the scanner with everything but that number filled in.
    let focusesOnOpen: Bool

    private var header: LocalizedStringResource {
        isRestock ? "Amount added" : "Starting amount"
    }

    /// The dose-anchored stepper increment for this substance in `unit`.
    private func stepBasis(in unit: String) -> Double? {
        InventoryMath.referenceDose(substance: substanceName, saltForm: saltForm, unit: unit)
    }

    /// The picker's choices, always including the substance's unit aliases and
    /// the currently-selected unit so a custom unit or peptide/IU unit never
    /// renders a blank picker.
    private var unitChoices: [String] {
        var options = InventoryAmountDraft.unitOptions
        let aliases = InventoryMath.unitAliases(for: substanceName).map(\.label)
        for label in aliases.reversed() where !options.contains(label) {
            options.insert(label, at: 0)
        }
        let current = draft.unit.trimmingCharacters(in: .whitespaces)
        if !current.isEmpty, !options.contains(current) {
            options.insert(current, at: 0)
        }
        return options
    }

    private var strengthUnitLabel: String {
        DoseQuantity.volumeUnit(draft.unit) != nil ? "mg/mL" : "mg"
    }

    var body: some View {
        Section {
            Picker("Entry", selection: $draft.mode) {
                Text("Amount").tag(InventoryAmountDraft.Mode.amount)
                Text("Packs").tag(InventoryAmountDraft.Mode.packs)
                if allowsPieces {
                    Text("Count × dose").tag(InventoryAmountDraft.Mode.pieces)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            modeRows
        } header: {
            Text(header)
        } footer: {
            footerText
        }
        .listRowBackground(CardBackground())
    }

    @ViewBuilder
    private var modeRows: some View {
        switch draft.mode {
        case .amount:
            amountRows
        case .packs:
            packsRows
        case .pieces:
            piecesRows
        }
    }

    @ViewBuilder
    private var amountRows: some View {
        InventoryStepperRow(
            value: $draft.amount,
            unit: draft.unit,
            label: header,
            stepBasis: stepBasis(in: draft.unit),
            unitChoices: isRestock ? nil : unitChoices,
            onUnitChange: isRestock ? nil : {
                draft.switchUnit(to: $0, substanceName: substanceName, saltForm: saltForm)
            },
            focusOnAppear: focusesOnOpen && draft.amount == 0,
            accessibilityIDPrefix: "inventory.form.amount",
        )
        if !isRestock, InventoryMath.supportsStrength(draft.unit) {
            InventoryStepperRow(
                value: $draft.strengthMG,
                unit: strengthUnitLabel,
                label: "Strength",
                stepBasis: stepBasis(in: "mg"),
                showsLabel: true,
                accessibilityIDPrefix: "inventory.form.strength",
            )
        }
    }

    @ViewBuilder
    private var packsRows: some View {
        InventoryStepperRow(
            value: $draft.packCount,
            unit: "packs",
            label: "Packs",
            fixedStep: 1,
            showsLabel: true,
            accessibilityIDPrefix: "inventory.form.packs",
        )
        InventoryStepperRow(
            value: $draft.packSize,
            unit: draft.unit,
            label: "Per pack",
            stepBasis: stepBasis(in: draft.unit),
            unitChoices: isRestock ? nil : unitChoices,
            onUnitChange: isRestock ? nil : {
                draft.switchUnit(to: $0, substanceName: substanceName, saltForm: saltForm)
            },
            showsLabel: true,
            accessibilityIDPrefix: "inventory.form.perPack",
        )
        if !isRestock, InventoryMath.supportsStrength(draft.unit) {
            InventoryStepperRow(
                value: $draft.strengthMG,
                unit: strengthUnitLabel,
                label: "Strength",
                stepBasis: stepBasis(in: "mg"),
                showsLabel: true,
                accessibilityIDPrefix: "inventory.form.strength",
            )
        }
        HStack {
            Text("Total")
                .foregroundStyle(Theme.secondaryLabel)
            Spacer()
            let total = draft.packTotal
            let unitText = draft.unit.unitDisplay(for: total)
            Text(verbatim: "\(draft.packCount.inventoryFormatted) × \(draft.packSize.inventoryFormatted) = +\(total.inventoryFormatted) \(unitText)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(total > 0 ? Color.successText : Theme.secondaryLabel)
        }
    }

    @ViewBuilder
    private var piecesRows: some View {
        InventoryStepperRow(
            value: $draft.count,
            unit: draft.countUnit,
            label: "Count",
            unitChoices: InventoryAmountDraft.countUnitOptions,
            onUnitChange: { draft.countUnit = $0 },
            focusOnAppear: focusesOnOpen && draft.count == 0,
            showsLabel: true,
            accessibilityIDPrefix: "inventory.form.count",
        )
        InventoryStepperRow(
            value: $draft.strengthMG,
            unit: "mg",
            label: "Strength",
            stepBasis: stepBasis(in: "mg"),
            focusOnAppear: focusesOnOpen && draft.count > 0 && draft.strengthMG == 0,
            showsLabel: true,
            accessibilityIDPrefix: "inventory.form.strength",
        )
    }

    @ViewBuilder
    private var footerText: some View {
        if draft.mode == .packs {
            Text("Saves this pack size on the item for future restocks.")
                .fixedSize(horizontal: false, vertical: true)
        } else if draft.mode == .pieces, isRestock {
            Text("Added at this strength, in the item's unit.")
                .fixedSize(horizontal: false, vertical: true)
        } else if draft.mode == .pieces {
            Text("Counted in \(draft.countUnit). Doses logged in mg are deducted using this strength.")
                .fixedSize(horizontal: false, vertical: true)
        } else if !isRestock, InventoryMath.supportsStrength(draft.unit) {
            Text("Optional strength distinguishes multiple strengths of the same substance and converts mg doses.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Form choice

/// The form a new inventory item narrows to — an isomer (Dextroamphetamine) or
/// a branded product (Adderall) — or ``any``, the plain item. The same facets a
/// logged dose carries, so the item's doses are the ones logged as that form
/// (``InventoryMath/owner(of:among:)``).
struct InventoryFormChoice: Hashable {
    var isomer: String?
    var productName: String?

    static let any = InventoryFormChoice()

    struct Option: Identifiable {
        let choice: InventoryFormChoice
        /// A proper noun from the catalog, shown verbatim.
        let title: String
        var id: InventoryFormChoice {
            choice
        }
    }

    /// What the picker offers, in two groups.
    struct Options {
        let isomers: [Option]
        let products: [Option]

        var isEmpty: Bool {
            isomers.isEmpty && products.isEmpty
        }
    }

    /// The substance's named isomers and its branded products (flagships first,
    /// the order ``SubstanceLibrary/allBrandProducts(forUID:)`` gives). Empty for
    /// the many substances with neither, which then show no picker.
    @MainActor
    static func options(for substance: Substance) -> Options {
        let isomers = substance.availableIsomers.map { code in
            Option(choice: InventoryFormChoice(isomer: code), title: substance.isomerDisplayName(for: code) ?? "\(substance.name) (\(code))")
        }
        var seen = Set<String>()
        let brands = substance.substanceUID.map(SubstanceLibrary.allBrandProducts(forUID:)) ?? []
        let products = brands.compactMap { brand -> Option? in
            guard seen.insert(brand.name.lowercased()).inserted else { return nil }
            return Option(choice: InventoryFormChoice(productName: brand.name), title: brand.name)
        }
        return Options(isomers: isomers, products: products)
    }

    /// The choice a search for `alias` names: the product it spells, else the
    /// isomer it names ("Dexedrine" → D), else ``any``.
    @MainActor
    static func matching(_ alias: String?, in options: Options) -> InventoryFormChoice {
        guard let alias else { return .any }
        if let product = options.products.first(where: { $0.title.caseInsensitiveCompare(alias) == .orderedSame }) {
            return product.choice
        }
        if let isomer = SubstanceLibrary.isomer(for: alias),
           let option = options.isomers.first(where: { $0.choice.isomer == isomer }) {
            return option.choice
        }
        return .any
    }
}

/// The "Stock of" picker on a new item, for a substance with isomers or
/// products to choose from. Its own view so a pick re-renders this row only.
private struct InventoryFormSection: View {
    let options: InventoryFormChoice.Options
    @Binding var selection: InventoryFormChoice

    var body: some View {
        if !options.isEmpty {
            Section {
                Picker("Stock of", selection: $selection) {
                    Text("Any").tag(InventoryFormChoice.any)
                    if !options.isomers.isEmpty {
                        Section {
                            ForEach(options.isomers) { Text($0.title).tag($0.choice) }
                        }
                    }
                    if !options.products.isEmpty {
                        Section {
                            ForEach(options.products) { Text($0.title).tag($0.choice) }
                        }
                    }
                }
                .pickerStyle(.menu)
            } footer: {
                Text("Doses of the chosen form are deducted from this item. An item set to Any covers all other forms.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(CardBackground())
        }
    }
}
