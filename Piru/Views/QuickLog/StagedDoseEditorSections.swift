import SwiftUI

// MARK: - Header

/// The editor's title row: name, recognition subtitle, and the disclosure
/// chevron that collapses it. No remove button: the row swipes left to delete
/// and long-presses to a Remove item, like any iOS list row, and a trash beside
/// the chevron read as the collapse control's neighbor action.
struct StagedDoseEditorHeader: View {
    let title: String
    let subtitle: String?
    let morphID: UUID
    let namespace: Namespace.ID
    let onCollapse: () -> Void

    var body: some View {
        // 8pt chevron→text gap, matching the collapsed row exactly so the
        // matched-geometry morph doesn't shift the leading column. The title +
        // chevron are one element carrying the "Collapses the editor" hint.
        HStack(spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 1) {
                // No "recognized" seal beside the name: it fired only when
                // the typed alias resolved to a different canonical entry,
                // which the subtitle underneath already says in words, and
                // a green seal against a substance name reads as a claim
                // about how much to trust it. A custom substance got no
                // seal at all, the opposite of how testers read it.
                Text(title)
                    .font(.body.weight(.semibold))
                    .trayMorph(id: "title-\(morphID)", in: namespace, isSource: false)
                if let subtitle {
                    Text(subtitle)
                        .captionSecondary()
                        .lineLimit(1)
                }
            }
            Spacer()
            // Same glyph as the collapsed row, rotated to point down
            // (expanded, per Apple's disclosure convention) — trailing,
            // where the row's chevron sits, so the matched-geometry
            // swap morphs it in place like a rotation.
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryLabel)
                .rotationEffect(.degrees(90))
                .frame(width: 16)
                .trayMorph(id: "chevron-\(morphID)", in: namespace, isSource: false)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .onTapGesture(perform: onCollapse)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Collapses the editor")
    }
}

// MARK: - Shared controls

/// 42pt circles — the same height as the amount field, so a stepper row reads as
/// one control at one size.
struct StagedDoseStepButton: View {
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 42, height: 42)
                .background(Color.platformSecondarySystemFill, in: Circle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
    }
}

/// "= 150 + 182 mg · light" — the breakdown and dose-level line under a stepper.
struct StagedDoseReadout: View {
    let breakdown: String?
    let level: DoseLevel?

    var body: some View {
        HStack(spacing: 5) {
            if let breakdown {
                Text(verbatim: breakdown)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            if breakdown != nil, level != nil {
                Middot().foregroundStyle(.tertiary)
            }
            if let level {
                Text(level.displayName)
                    .textCase(.lowercase)
                    .foregroundStyle(level.labelColor)
            }
        }
        .font(.caption.weight(.medium))
        .frame(maxWidth: .infinity)
        // One spoken element ("13 mg, light") instead of a fragmented run that
        // includes a lone "·" stop.
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Amount stepper

/// The amount −/+ stepper and its breakdown/level readout — the default for every
/// substance, and the "By Mass" mode for alcohol and an injectable ester.
struct StagedDoseStepperBlock: View {
    @Binding var item: StagedDose
    @Bindable var model: StagedDoseEditorModel
    let namespace: Namespace.ID
    var amountFocus: FocusState<Bool>.Binding
    /// Switches the dose to volume entry from inside the unit menu; `nil` when
    /// its unit can't be drawn by volume.
    var onMeasureByVolume: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var unitAliases: [UnitAlias] {
        CustomUnitStore.shared.mergedAliases(for: item.librarySubstance, named: item.substanceName)
    }

    /// Stepper increment: whole count (1) for count units and colloquial aliases,
    /// otherwise anchored to the substance's reference dose when known.
    private var amountStep: Double {
        if StagedDoseEditorModel.isCountUnit(item.unit, aliases: unitAliases) {
            return 1
        }
        return DoseStepping.step(referenceDose: item.referenceDose, amount: item.amount)
    }

    /// Equivalent canonical mass when the user picked a colloquial alias unit
    /// ("2 drink" → "= 28 g").
    private var aliasBreakdown: String? {
        guard item.totalAmount > 0,
              let alias = unitAliases.first(where: { $0.label == item.unit })
        else { return nil }
        let mass = item.totalAmount * alias.amountPerUnit
        return "= \(mass.doseFormatted) \(alias.unit)"
    }

    var body: some View {
        VStack(alignment: .center, spacing: 5) {
            HStack(spacing: Spacing.md) {
                StagedDoseStepButton(systemImage: "minus") {
                    let next = max(0, item.amount - amountStep)
                    model.setAmount(next, item: &item)
                }
                .accessibilityLabel("Decrease amount")
                amountField
                StagedDoseStepButton(systemImage: "plus") {
                    let next = item.amount + amountStep
                    model.setAmount(next, item: &item)
                }
                .accessibilityLabel("Increase amount")
            }
            .phaseAnimator(reduceMotion ? [1.0] : [1.0, 1.03], trigger: model.stepTick) { content, scale in
                content.scaleEffect(scale)
            } animation: { _ in
                .snappy(duration: 0.15)
            }
            if item.isUnknownAmount {
                Text("Saved without a numeric dose. Draws a dotted timing curve; excluded from body load, totals, and tolerance.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else if model.amountTextIsUnreadable {
                Text("Can't tell if this separator marks decimals or thousands. Retype the amount.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.Semantic.Caution.text)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else if item.breakdownLabel != nil || aliasBreakdown != nil || item.doseLevel != nil {
                StagedDoseReadout(
                    breakdown: aliasBreakdown ?? item.breakdownLabel.map { "= \($0) \(item.unit.unitDisplay(for: item.totalAmount))" },
                    level: item.doseLevel,
                )
            }
        }
    }

    /// The amount is centered in the pill itself; the unit menu is a trailing
    /// overlay so it never shifts the number off-center.
    private var amountField: some View {
        TextField(text: $model.amountText, prompt: prompt) { Text("Amount") }
            .textFieldStyle(.plain)
            .decimalKeyboard()
            .focused(amountFocus)
            .multilineTextAlignment(.center)
            .screenTitle()
            .onChange(of: model.amountText) {
                model.commitAmountText(to: &item)
            }
            .frame(minHeight: 42)
            .frame(maxWidth: .infinity)
            // Same fill as the −/+ buttons — one control system, one shade.
            .background(Color.platformSecondarySystemFill, in: skinChipShape())
            // Label the field *before* the overlay, so the "Amount" label
            // sticks to the text field and doesn't shadow the unit menu
            // composited on top (which keeps its own "Dose unit" label).
            .accessibilityLabel("Amount")
            .overlay(alignment: .trailing) {
                StagedDoseUnitMenu(
                    unit: Binding(get: { item.unit }, set: { model.setUnit($0, item: &item) }),
                    amount: item.totalAmount,
                    standardChoices: model.standardUnitChoices(current: item.unit, route: item.route, aliases: unitAliases),
                    countChoices: StagedDoseEditorModel.countUnits(for: item.route),
                    aliases: unitAliases,
                    onMeasureByVolume: onMeasureByVolume,
                )
                .padding(.trailing, Spacing.xl)
            }
            .trayMorph(id: "amount-\(item.id)", in: namespace, isSource: false)
    }

    /// The placeholder carries the state of an empty field: `0` while nothing has
    /// been typed yet, `Unknown` once a number has been cleared away — which is
    /// the gesture that declares the amount unknown.
    ///
    /// The system placeholder gray is under 2:1 on this fill, so under Increase
    /// Contrast the prompt takes the secondary label color.
    private var prompt: Text {
        let text = item.isUnknownAmount ? Text("Unknown") : Text(verbatim: "0")
        return contrast == .increased ? text.foregroundStyle(Theme.secondaryLabel) : text
    }
}

/// The unit picker overlaid on the amount field: standard mass/volume units,
/// route-appropriate count units (puffs, hits, tabs…), substance
/// unit aliases, and the volumetric solution toggle when available.
struct StagedDoseUnitMenu: View {
    @Binding var unit: String
    let amount: Double
    let standardChoices: [String]
    let countChoices: [String]
    let aliases: [UnitAlias]
    var onMeasureByVolume: (() -> Void)?

    var body: some View {
        // Decoupled + fixed-size like the route pill: as a `Menu` label the
        // UIKit button sized "mg" outside the transaction, so the amount field's
        // morph squeezed it into two stacked letters ("m / g") mid-flight.
        HStack(spacing: Spacing.xxs) {
            Text(unit.unitDisplay(for: amount > 0 ? amount : 2))
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Theme.secondaryLabel)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityHidden(true)
        .overlay {
            Menu {
                Section {
                    ForEach(standardChoices, id: \.self) { choice in
                        unitButton(choice, title: choice.unitChoiceLabel)
                    }
                }
                if !countChoices.isEmpty {
                    Section("Count") {
                        ForEach(countChoices, id: \.self) { choice in
                            unitButton(choice, title: choice.unitChoiceLabel)
                        }
                    }
                }
                if !aliases.isEmpty {
                    Section("Custom Units") {
                        ForEach(aliases, id: \.label) { alias in
                            let detail = "\(alias.label) (\(alias.amountPerUnit.doseFormatted) \(alias.unit))"
                            unitButton(alias.label, title: detail)
                        }
                    }
                }
                if let onMeasureByVolume {
                    Section {
                        Button(action: onMeasureByVolume) {
                            Label {
                                Text(ByVolumeDosing.modeLabels.volume)
                            } icon: {
                                Image(systemName: "drop")
                            }
                        }
                    }
                }
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .accessibilityLabel("Dose unit")
            .accessibilityValue(unit.unitDisplay(for: amount > 0 ? amount : 2))
        }
    }

    private func unitButton(_ choice: String, title: String) -> some View {
        Button {
            unit = choice
        } label: {
            if choice == unit {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

// MARK: - By Volume (strength + volume steppers)

/// Strength (%ABV) and Volume steppers — the exact grams-picker control (42pt
/// capsule, centered number, unit as a trailing overlay) — plus a live grams /
/// standard-drinks readout. Tap the number to type; use −/+ to nudge without the
/// keyboard.
struct StagedDoseByDrinkBlock: View {
    @Bindable var model: StagedDoseEditorModel
    /// The concentration capability — drives the copy (Strength/% vs
    /// Concentration/(mg/mL)) and the readout unit (g + std drinks vs mg).
    let capability: ByVolumeDosing
    /// The converted canonical amount (grams of ethanol, or mg of ester).
    let grams: Double?
    let level: DoseLevel?
    /// Modeled 80% clearance window for alcohol; `nil` for non-alcohol drinks,
    /// solutions, or sub-threshold sips.
    var clearanceBand: AlcoholClearanceBand?
    var abvFocus: FocusState<Bool>.Binding
    var volumeFocus: FocusState<Bool>.Binding
    /// Switches the dose to its weighed amount from inside the volume unit menu.
    let onMeasureByMass: () -> Void

    private var strengthStep: Double {
        if capability.isVialConcentration { return 5 }
        return capability.isMassPerVolume ? 0.1 : 0.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            StagedDoseByDrinkRow(
                label: Text(capability.strengthFieldLabel),
                text: $model.abvText,
                focus: abvFocus,
                trailing: Text(verbatim: capability.strengthUnitLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel),
                onDec: { model.adjustStrength(-strengthStep, capability: capability) },
                onInc: { model.adjustStrength(strengthStep, capability: capability) },
                decLabel: "Lower strength",
                incLabel: "Raise strength",
            )
            StagedDoseByDrinkRow(
                label: Text("Volume"),
                text: $model.volumeText,
                focus: volumeFocus,
                trailing: StagedDoseVolumeUnitMenu(
                    unit: $model.volumeUnit, massUnit: capability.canonicalUnit, onMeasureByMass: onMeasureByMass,
                ),
                onDec: { model.adjustVolume(-1, capability: capability) },
                onInc: { model.adjustVolume(1, capability: capability) },
                decLabel: "Lower volume",
                incLabel: "Raise volume",
            )
            readout
        }
    }

    @ViewBuilder
    private var readout: some View {
        if let grams {
            VStack(spacing: Spacing.xs) {
                HStack(spacing: Spacing.sm) {
                    if capability.isMassPerVolume {
                        Text(verbatim: "\(grams.doseFormatted) \(capability.canonicalUnit)")
                            .fontWeight(.semibold)
                            .foregroundStyle(level?.labelColor ?? .primary)
                            .contentTransition(.numericText())
                    } else {
                        Text("\(Int(grams.rounded())) \(capability.canonicalUnit)")
                            .fontWeight(.semibold)
                            .foregroundStyle(level?.labelColor ?? .primary)
                            .contentTransition(.numericText())
                        // The standard-drink or UK-unit gloss is alcohol-only.
                        alcoholGloss(grams: grams)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    if let level {
                        Middot().foregroundStyle(.tertiary)
                        Text(level.displayName)
                            .textCase(.lowercase)
                            .foregroundStyle(level.labelColor)
                    }
                }
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
                // One spoken element instead of a run broken by a lone "·" stop.
                .accessibilityElement(children: .combine)

                if let clearanceBand {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "clock")
                            .accessibilityHidden(true)
                        Text("Modeled clearance ~\(clearanceBand.formattedRange())")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        } else if capability.isVialConcentration {
            // A volume with no concentration can't become a dose — the mg on the
            // syringe depend entirely on the vial's mg/mL. Say so where it's typed.
            Text("Enter the vial's concentration. A volume alone isn't a dose.")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // No placeholder for the empty alcohol case — the steppers are right above.
    }

    private func alcoholGloss(grams: Double) -> Text {
        let measure = AlcoholMeasure.current
        let count = measure.count(ethanolGrams: grams)
        return switch measure {
        case .usStandardDrink:
            Text("· \(count, format: .number.precision(.fractionLength(1))) standard drinks")
        case .ukUnit:
            Text("· \(count, format: .number.precision(.fractionLength(1))) units", comment: "UK units of alcohol")
        }
    }
}

/// One stepper row in the grams-picker shape: the number is centered in the
/// capsule itself; the unit is a trailing overlay so it never shifts the number
/// off-center (mirrors the amount field).
struct StagedDoseByDrinkRow<Trailing: View>: View {
    let label: Text
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    let trailing: Trailing
    let onDec: () -> Void
    let onInc: () -> Void
    let decLabel: LocalizedStringKey
    let incLabel: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            label
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
            HStack(spacing: Spacing.md) {
                StagedDoseStepButton(systemImage: "minus", action: onDec)
                    .accessibilityLabel(decLabel)
                TextField("0", text: $text)
                    .textFieldStyle(.plain)
                    .decimalKeyboard()
                    .focused(focus)
                    .multilineTextAlignment(.center)
                    .screenTitle()
                    .frame(minHeight: 42)
                    .frame(maxWidth: .infinity)
                    .background(Color.platformSecondarySystemFill, in: skinChipShape())
                    // Label before the overlay so it scopes to the field, not
                    // the unit menu / "%" composited on top of it.
                    .accessibilityLabel(label)
                    .overlay(alignment: .trailing) {
                        trailing
                            .padding(.trailing, Spacing.xl)
                    }
                StagedDoseStepButton(systemImage: "plus", action: onInc)
                    .accessibilityLabel(incLabel)
            }
        }
    }
}

struct StagedDoseVolumeUnitMenu: View {
    @Binding var unit: UnitVolume
    /// The unit the dose is weighed in, listed under the volumes: picking it
    /// switches the dose to its weighed amount.
    let massUnit: String
    let onMeasureByMass: () -> Void

    var body: some View {
        Menu {
            Picker("Volume unit", selection: $unit) {
                Text(verbatim: "mL").tag(UnitVolume.milliliters)
                Text(verbatim: "fl oz").tag(UnitVolume.fluidOunces)
            }
            Section {
                Button(massUnit.unitChoiceLabel, action: onMeasureByMass)
            }
        } label: {
            HStack(spacing: Spacing.xxs) {
                Text(unit == .fluidOunces ? "fl oz" : "mL")
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.secondaryLabel)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Volume unit")
    }
}

// MARK: - Pill picker (branded fixed-strength meds)

/// The pill-entry surface: strength chips (mirroring the drink-preset chips),
/// then a tablet-count stepper — or the plain mg stepper when the user drops to
/// free-form via the Custom chip.
struct StagedDosePillBlock: View {
    @Binding var item: StagedDose
    let model: StagedDoseEditorModel
    let product: ProductStrengths
    let pillHeight: CGFloat
    let namespace: Namespace.ID
    var amountFocus: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            StagedDoseChipRow {
                // The bare number: every chip in the row is the same unit, and the
                // readout under the stepper names it ("= 36 mg").
                ForEach(product.strengths, id: \.self) { mg in
                    StagedDoseValueChip(
                        title: Text(verbatim: mg.doseFormatted),
                        isSelected: model.pillStrength == mg,
                        pillHeight: pillHeight,
                    ) { model.selectStrength(mg, item: &item) }
                        .accessibilityLabel(Text("\(mg.doseFormatted) mg"))
                }
                StagedDoseFreeFormChip(
                    selected: model.pillStrength == nil,
                    pillHeight: pillHeight,
                    action: { model.selectFreeForm(item: item) },
                )
            }
            if model.pillStrength != nil {
                StagedDosePillCountRow(item: $item, model: model, product: product)
            } else {
                StagedDoseStepperBlock(
                    item: $item,
                    model: model,
                    namespace: namespace,
                    amountFocus: amountFocus,
                )
            }
        }
    }
}

struct StagedDoseFreeFormChip: View {
    let selected: Bool
    let pillHeight: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Custom", systemImage: "pencil")
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 13)
                .frame(height: pillHeight)
                .background(Color.platformSecondarySystemFill, in: skinChipShape())
                .foregroundStyle(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondaryLabel))
                .overlay(skinChipShape().stroke(selected ? Theme.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Custom milligrams"))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// −/+ over the pill count, with the "1 tablet · 36 mg" readout and the live
/// dose-level, so a branded pill reads in the unit the user holds.
struct StagedDosePillCountRow: View {
    @Binding var item: StagedDose
    let model: StagedDoseEditorModel
    let product: ProductStrengths

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .center, spacing: 5) {
            HStack(spacing: Spacing.md) {
                StagedDoseStepButton(systemImage: "minus") {
                    model.setPillCount(model.pillCount - 1, item: &item)
                }
                .accessibilityLabel(product.form == "pen" ? "Fewer pens" : "Fewer pills")
                Text(quantityLabel)
                    .screenTitle()
                    .frame(minHeight: 42)
                    .frame(maxWidth: .infinity)
                    .background(Color.platformSecondarySystemFill, in: skinChipShape())
                    .accessibilityLabel("Quantity")
                    .accessibilityValue(quantityLabel)
                StagedDoseStepButton(systemImage: "plus") {
                    model.setPillCount(model.pillCount + 1, item: &item)
                }
                .accessibilityLabel(product.form == "pen" ? "More pens" : "More pills")
            }
            .phaseAnimator(reduceMotion ? [1.0] : [1.0, 1.03], trigger: model.stepTick) { content, scale in
                content.scaleEffect(scale)
            } animation: { _ in
                .snappy(duration: 0.15)
            }
            StagedDoseReadout(
                breakdown: "= \(item.totalAmount.doseFormatted) \(item.unit.unitDisplay(for: item.totalAmount))",
                level: item.doseLevel,
            )
        }
    }

    /// Localized count noun for a form — "1 tablet" / "2 capsules" / "1 pen".
    /// Kept simple (English adds a trailing "s"; zh has no plural); the count shows numerically.
    private var quantityLabel: String {
        let n = "\(model.pillCount)"
        switch product.form {
        case "capsule":
            return model.pillCount == 1 ? String(localized: "\(n) capsule") : String(localized: "\(n) capsules")
        case "pen":
            return model.pillCount == 1 ? String(localized: "\(n) pen") : String(localized: "\(n) pens")
        default:
            return model.pillCount == 1 ? String(localized: "\(n) tablet") : String(localized: "\(n) tablets")
        }
    }
}

// MARK: - Pills row

/// Behaves like the location chip: neutral "Note" when empty, accent-tinted with
/// the note's first words once one exists. Toggles the multi-line editor below.
struct StagedDoseNotePill: View {
    let note: String
    let pillHeight: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "note.text")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(note.isEmpty ? String(localized: "Note") : note)
                    .lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 11)
            .frame(height: pillHeight)
            .background(
                note.isEmpty ? AnyShapeStyle(Color.platformSecondarySystemFill) : AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)),
                in: Capsule(),
            )
            .foregroundStyle(note.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.accent))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 180, alignment: .leading)
        .accessibilityLabel("Note")
        .accessibilityValue(note.isEmpty ? Text("None") : Text(note))
        .accessibilityHint("Adds a note to this entry")
    }
}

/// Explicitly marks the staged dose as having an unknown amount, without
/// requiring the user to guess that clearing the amount field does the same.
struct StagedDoseUnknownPill: View {
    let isOn: Bool
    let pillHeight: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: isOn ? "questionmark.circle.fill" : "questionmark.circle")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text("Unknown")
                    .lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 11)
            .frame(height: pillHeight)
            .background(
                isOn ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
                in: Capsule(),
            )
            .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Unknown amount"))
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
        .accessibilityHint(Text("Logs the dose without a numeric amount."))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("quicklog.toggle.unknown")
    }
}

/// Marks the amount as eyeballed rather than measured. Neutral when off;
/// tinted when on, and once a spread is typed it reads it back ("± 1 mg").
struct StagedDoseApproximatePill: View {
    let isOn: Bool
    let deviation: Double?
    let unit: String
    let pillHeight: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "plusminus")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(label)
                    .lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 11)
            .frame(height: pillHeight)
            .background(
                isOn ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
                in: Capsule(),
            )
            .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Approximate amount"))
        .accessibilityValue(accessibilityStateValue)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("quicklog.toggle.approximate")
    }

    private var accessibilityStateValue: String {
        guard isOn else { return String(localized: "Off") }
        let on = String(localized: "On")
        guard let shownDeviation else { return on }
        let spread = String(localized: "plus or minus \(shownDeviation.doseFormatted) \(unit)")
        return "\(on), \(spread)"
    }

    private var shownDeviation: Double? {
        isOn ? DoseReadout.validDeviation(deviation) : nil
    }

    /// The glyph is the ±, so a typed spread reads "± 1 mg" off the pill.
    private var label: String {
        guard let shownDeviation else { return String(localized: "Approximate") }
        return "\(shownDeviation.doseFormatted) \(unit)"
    }
}

/// Per-dose "not from stock" toggle — shown only when a tracked own or shared
/// inventory item would deduct this dose. Neutral when off; accent-tinted when
/// on so the user can opt out a friend's supply or sample right from Quick Log.
struct StagedDoseInventoryOptOutPill: View {
    @Binding var isOn: Bool
    let pillHeight: CGFloat

    var body: some View {
        Button {
            withAnimation(.snappy) { isOn.toggle() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text("Not from stock")
                    .lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 11)
            .frame(height: pillHeight)
            .background(
                isOn ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
                in: Capsule(),
            )
            .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Not from stock"))
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
        .accessibilityHint(Text("Keeps this dose out of your tracked inventory."))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("quicklog.toggle.notFromStock")
    }
}

/// Per-dose "had grapefruit" toggle — shown only for CYP3A4-heavy substrates when
/// grapefruit logging is enabled in Settings. Tinted when on; recorded on the
/// committed dose.
struct StagedDoseGrapefruitPill: View {
    @Binding var isOn: Bool
    let pillHeight: CGFloat

    @ScaledMetric(relativeTo: .footnote) private var iconSize: CGFloat = 13

    var body: some View {
        Button {
            withAnimation(.snappy) { isOn.toggle() }
        } label: {
            HStack(spacing: 5) {
                GrapefruitIcon()
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
                Text("Grapefruit")
                    .lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 11)
            .frame(height: pillHeight)
            .background(
                isOn ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
                in: Capsule(),
            )
            .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Had grapefruit with this dose"))
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
        .accessibilityInputLabels([Text("Grapefruit"), Text("Had grapefruit with this dose")])
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("quicklog.toggle.grapefruit")
    }
}

/// The injection-site pill and its menu, shown for intramuscular and
/// subcutaneous doses: the rotation's suggestion first, then every site the
/// route offers, then a way to record none. Built like the route pill — a
/// plain pill with the `Menu` overlaid — so the tray morph sizes it.
struct StagedDoseInjectionSiteMenu: View {
    @Binding var site: InjectionSite?
    @Binding var touched: Bool
    let route: RouteOfAdministration
    let suggested: InjectionSite?
    let pillHeight: CGFloat

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "syringe")
                .imageScale(.small)
            Text(site?.label ?? String(localized: "Site"))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .font(.footnote.weight(.semibold))
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 11)
        .frame(height: pillHeight)
        .background(Color.platformSecondarySystemFill, in: skinChipShape())
        .foregroundStyle(site == nil ? AnyShapeStyle(Theme.secondaryLabel) : AnyShapeStyle(.primary))
        .accessibilityHidden(true)
        .overlay {
            Menu {
                if let suggested {
                    Section("Next in Rotation") {
                        choice(suggested)
                    }
                }
                ForEach(InjectionSite.Area.offered(for: route), id: \.self) { area in
                    Section {
                        ForEach(InjectionSite.Side.allCases, id: \.self) { side in
                            choice(InjectionSite(area: area, side: side))
                        }
                    }
                }
                Section {
                    Button("No Site") { pick(nil) }
                }
            } label: {
                Color.clear.contentShape(Capsule())
            }
            .accessibilityLabel("Injection site")
            .accessibilityValue(site?.label ?? String(localized: "Not recorded"))
        }
    }

    private func choice(_ option: InjectionSite) -> some View {
        Button {
            pick(option)
        } label: {
            if option == site {
                Label(option.label, systemImage: "checkmark")
            } else {
                Text(option.label)
            }
        }
    }

    private func pick(_ option: InjectionSite?) {
        touched = true
        site = option
    }
}

/// The route pill and its menu.
struct StagedDoseRouteMenu: View {
    @Binding var item: StagedDose
    let pillHeight: CGFloat
    let namespace: Namespace.ID

    var body: some View {
        // Decoupled like the When chip: the visible pill is plain SwiftUI with
        // the Menu overlaid as an invisible tap target. As a `Menu` *label* the
        // pill was sized by the UIKit menu button, which applies the width
        // outside the SwiftUI transaction — so the tray's expand/collapse morph
        // interpolated a stale frame and clipped the label ("Sublingual" →
        // "subling…"). `fixedSize` pins it to its ideal width for the whole
        // animation; the overlay keeps the width SwiftUI-owned.
        HStack(spacing: 5) {
            Image(systemName: "arrow.down.circle")
                .imageScale(.small)
            Text(item.route.localizedName)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .font(.footnote.weight(.semibold))
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 11)
        .frame(height: pillHeight)
        .background(Color.platformSecondarySystemFill, in: skinChipShape())
        .foregroundStyle(.primary)
        .accessibilityHidden(true)
        .overlay {
            Menu {
                ForEach(RouteOfAdministration.allCases) { route in
                    Button {
                        item.route = route
                        // saltForm is the shared salt/ester axis: a real salt route
                        // defaults to its first form, but an ester is only ever
                        // kept-or-cleared (never assumed), so pick the reconciler
                        // that fits which axis this substance uses.
                        let saltForms = item.librarySubstance?.saltForms(for: route) ?? []
                        if saltForms.isEmpty {
                            EsterPicker.revalidate(&item.saltForm, against: item.esterForms(for: route))
                        } else {
                            SaltPicker.revalidate(&item.saltForm, against: saltForms)
                        }
                        IsomerPicker.revalidate(
                            &item.isomer,
                            against: (item.librarySubstance?.isomerOptions(for: route) ?? []).map {
                                IsomerPicker.Option(code: $0.code, displayName: $0.displayName)
                            },
                        )
                    } label: {
                        if route == item.route {
                            Label(String(localized: route.localizedName), systemImage: "checkmark")
                        } else {
                            Text(route.localizedName)
                        }
                    }
                }
            } label: {
                Color.clear.contentShape(Capsule())
            }
            .accessibilityLabel("Route")
            .accessibilityValue(item.route.localizedName)
        }
        .trayMorph(id: "route-\(item.id)", in: namespace, isSource: false)
    }
}

// MARK: - Deviation editor

/// The estimate's spread, typed under the pills: "Might be off by ± 1 mg". Shown
/// while the Approximate pill is on.
struct StagedDoseDeviationEditor: View {
    @Binding var deviation: Double?
    let unit: String
    var focus: FocusState<Bool>.Binding

    /// The field's text. The staged dose holds the parsed number, so the text
    /// lives here and seeds from it when the row appears.
    @State private var text = ""

    var body: some View {
        HStack(spacing: Spacing.md) {
            Text("Might be off by")
                .foregroundStyle(Theme.secondaryLabel)
            Spacer(minLength: Spacing.md)
            DoseDeviationField(text: $text, unit: unit, focus: focus)
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.md)
        // The amount field's own fill and shape: the two are one number, typed
        // in two parts, and must not read as different kinds of control.
        .background(Color.platformSecondarySystemFill, in: skinChipShape())
        .contentShape(skinChipShape())
        .onTapGesture { focus.wrappedValue = true }
        .onAppear { text = deviation.map { DecimalInput.editingText($0) } ?? "" }
        .onChange(of: text) { deviation = DoseReadout.validDeviation(DecimalInput.parse(text)) }
    }
}

// MARK: - Note editor

/// Multi-line note editor — a single line that grows with its content, with an
/// explicit close.
struct StagedDoseNoteEditor: View {
    @Binding var note: String
    var focus: FocusState<Bool>.Binding
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            TextField("Add note…", text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .accessibilityLabel(Text("Note"))
                .font(.footnote.weight(.medium))
                .lineLimit(1 ... 6)
                .focused(focus)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Theme.secondaryLabel)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.md)
        .background(Theme.inputBackground, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}
