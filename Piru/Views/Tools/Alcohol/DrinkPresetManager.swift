import SwiftData
import SwiftUI
import WidgetKit

@MainActor
func saveDrinkPresetChanges(in context: ModelContext) {
    do {
        try context.save()
        WidgetCenter.shared.reloadTimelines(ofKind: "QuickDrinks")
    } catch {
        // A failed save leaves the widget on its last persisted presets.
    }
}

#if canImport(UIKit)
    import UIKit
#endif

// MARK: - Drink Preset Manager

/// Full management surface for a by-volume substance's presets, presented as a
/// sheet from the chip's edit menu item. A native List permanently in edit mode:
/// grabbers reorder, minus/swipe deletes, tap a row to edit it, `+` to add — the
/// same pattern as ``QuickLogEditSheet`` (see there for why rows are `Button`s and
/// `editMode` is scoped to the `List`). Copy adapts to the by-volume kind: alcohol
/// manages *drinks*, an injectable ester manages *concentrations*.
struct DrinkPresetManagerView: View {
    let substanceName: String

    @Query private var presets: [CustomDrinkPreset]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var path: [CustomDrinkPreset] = []

    init(substanceName: String) {
        self.substanceName = substanceName
        let lower = substanceName.lowercased()
        _presets = Query(
            filter: #Predicate { $0.substanceName == lower },
            sort: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)],
        )
    }

    private var isVialConcentration: Bool {
        SubstanceLibrary.lookup(substanceName)?.byVolumeDosing?.isVialConcentration ?? false
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(presets) { preset in
                        Button {
                            path.append(preset)
                        } label: {
                            presetRow(preset)
                        }
                        .foregroundStyle(.primary)
                    }
                    .onMove(perform: move)
                    .onDelete(perform: delete)
                }
            }
            .permanentEditMode()
            .navigationDestination(for: CustomDrinkPreset.self) { preset in
                DrinkPresetForm(preset: preset, substanceName: substanceName)
            }
            .navigationTitle(isVialConcentration ? Text("Concentrations") : Text("Drinks"))
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        DrinkPresetForm(preset: nil, substanceName: substanceName)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(isVialConcentration ? Text("New concentration") : Text("New Drink"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .skinButtonStyle(.prominent)
                    .accessibilityLabel("Done")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func presetRow(_ preset: CustomDrinkPreset) -> some View {
        DrinkPresetRow(preset: preset)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = presets
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, preset) in ordered.enumerated() {
            preset.sortOrder = Double(index)
        }
        saveDrinkPresetChanges(in: modelContext)
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(presets[index])
        }
        saveDrinkPresetChanges(in: modelContext)
    }
}

// MARK: - Preset Row

/// One drink preset's list row (emoji, name, strength/volume detail, chevron) —
/// shared between ``DrinkPresetManagerView`` and ``QuickLogEditSheet``.
struct DrinkPresetRow: View {
    let preset: CustomDrinkPreset

    var body: some View {
        HStack(spacing: Spacing.xl) {
            Text(preset.emoji)
                .font(.piru(.title3))
            Text(preset.name)
            Spacer()
            Text(preset.detailLabel)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryLabel)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Add / Edit Form

/// One preset's editor: emoji + name, strength, and an optional fixed serving
/// volume. Strength + name define a preset; a fixed-volume preset (a 330 mL can)
/// fills both dials on select, a strength-only one (an IPA you pour freely) fills
/// just the strength. For a mass-per-volume substance (an injectable ester) the
/// strength is a concentration (mg/mL) and there is no fixed serving — the volume
/// drawn varies per injection — so the volume section is hidden.
/// Internal (not private) so ``QuickLogEditSheet`` can push the same editor.
struct DrinkPresetForm: View {
    /// `nil` creates a new preset on save.
    let preset: CustomDrinkPreset?
    let substanceName: String

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var emoji = "🍺"
    @State private var strengthText = ""
    @State private var volumeText = ""
    @State private var volumeUnit: UnitVolume = ByVolumeDefaults.preferredVolumeUnit
    @State private var fixedVolume = true

    private var capability: ByVolumeDosing? {
        SubstanceLibrary.lookup(substanceName)?.byVolumeDosing
    }

    private var isMassPerVolume: Bool {
        capability?.isMassPerVolume ?? false
    }

    private var isVialConcentration: Bool {
        capability?.isVialConcentration ?? false
    }

    private var strengthUnitLabel: String {
        capability?.strengthUnitLabel ?? "%"
    }

    private var defaultEmoji: String {
        capability?.drinkPresets.first?.kind.emoji ?? (isVialConcentration ? "💉" : "🍺")
    }

    /// Concentration/ABV cap: a percent tops out at 95; a mass concentration
    /// (mg/mL) has no meaningful upper bound to clamp here.
    private var enteredStrength: Double? {
        guard let value = DecimalInput.parse(strengthText), value > 0 else { return nil }
        if !isMassPerVolume, value > 95 { return nil }
        return value
    }

    private var enteredVolumeML: Double? {
        guard let value = DecimalInput.parse(volumeText), value > 0 else { return nil }
        return Measurement(value: value, unit: volumeUnit).converted(to: .milliliters).value
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && enteredStrength != nil
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: Spacing.xl) {
                    #if canImport(UIKit)
                        EmojiField(text: $emoji)
                            .frame(width: IconSize.touchTarget, height: IconSize.touchTarget)
                            .background(Color.platformSecondarySystemFill, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.medium, style: .continuous))
                            .accessibilityLabel(isVialConcentration ? Text("Concentration emoji") : Text("Drink emoji"))
                    #else
                        TextField("", text: $emoji)
                            .frame(width: IconSize.touchTarget, height: IconSize.touchTarget)
                            .multilineTextAlignment(.center)
                            .accessibilityLabel(isVialConcentration ? Text("Concentration emoji") : Text("Drink emoji"))
                    #endif
                    TextField(isVialConcentration ? String(localized: "Name (e.g. EV 40)") : String(localized: "Name (e.g. IPA)"), text: $name)
                        .wordsAutocapitalize()
                }
            }
            Section {
                LabeledContent {
                    // One HStack — LabeledContent stacks multiple content
                    // views vertically.
                    HStack(spacing: Spacing.xs) {
                        TextField("0", text: $strengthText)
                            .decimalKeyboard()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 80)
                        Text(verbatim: strengthUnitLabel)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                } label: {
                    Text(capability?.strengthFieldLabel ?? ByVolumeDosing.alcoholStrengthFieldLabel)
                }
                // Vial concentrations vary in draw volume per injection; beverage
                // presets (alcohol, coffee/tea) allow a fixed serving size.
                if !isVialConcentration {
                    Toggle("Fixed serving size", isOn: $fixedVolume)
                        .tint(Theme.accent)
                    if fixedVolume {
                        LabeledContent("Volume") {
                            HStack(spacing: Spacing.xs) {
                                TextField("0", text: $volumeText)
                                    .decimalKeyboard()
                                    .multilineTextAlignment(.trailing)
                                    .frame(maxWidth: 80)
                                Picker("Volume unit", selection: $volumeUnit) {
                                    Text(verbatim: "mL").tag(UnitVolume.milliliters)
                                    Text(verbatim: "fl oz").tag(UnitVolume.fluidOunces)
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(formTitle)
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm, action: save)
                    .disabled(!canSave)
            }
        }
        .onAppear(perform: seed)
        .onChange(of: volumeUnit) { old, new in
            ByVolumeDefaults.preferredVolumeUnit = new
            guard let value = DecimalInput.parse(volumeText), value > 0 else { return }
            volumeText = ByVolumeDefaults.format(Measurement(value: value, unit: old).converted(to: new).value)
        }
    }

    private var formTitle: Text {
        if isVialConcentration {
            return preset == nil ? Text("New concentration") : Text("Edit concentration")
        }
        return preset == nil ? Text("New Drink") : Text("Edit Drink")
    }

    private func seed() {
        guard let preset else {
            emoji = defaultEmoji
            if isVialConcentration { fixedVolume = false }
            return
        }
        name = preset.name
        emoji = preset.emoji
        strengthText = ByVolumeDefaults.format(preset.strengthABV)
        fixedVolume = preset.volumeML != nil
        if let ml = preset.volumeML {
            volumeText = ByVolumeDefaults.format(Measurement(value: ml, unit: .milliliters).converted(to: volumeUnit).value)
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let abv = enteredStrength else { return }
        let glyph = emoji.isEmpty ? defaultEmoji : emoji
        // A vial concentration preset is strength-only — never a fixed serving volume.
        let volume = (!isVialConcentration && fixedVolume) ? enteredVolumeML : nil

        if let preset {
            preset.name = trimmed
            preset.emoji = glyph
            preset.strengthABV = abv
            preset.volumeML = volume
        } else {
            let lower = substanceName.lowercased()
            var descriptor = FetchDescriptor<CustomDrinkPreset>(
                predicate: #Predicate { $0.substanceName == lower },
                sortBy: [SortDescriptor(\.sortOrder, order: .reverse)],
            )
            descriptor.fetchLimit = 1
            let maxOrder = (try? modelContext.fetch(descriptor))?.first?.sortOrder ?? -1
            modelContext.insert(CustomDrinkPreset(
                name: trimmed, emoji: glyph, strengthABV: abv, volumeML: volume,
                substanceName: lower, sortOrder: maxOrder + 1,
            ))
        }
        saveDrinkPresetChanges(in: modelContext)
        dismiss()
    }
}

// MARK: - Emoji Field

#if canImport(UIKit)
    private struct EmojiField: UIViewRepresentable {
        @Binding var text: String

        func makeUIView(context: Context) -> UITextField {
            let field = EmojiUITextField()
            field.text = text
            field.delegate = context.coordinator
            field.textAlignment = .center
            field.font = .systemFont(ofSize: 24)
            field.tintColor = .clear
            field.setContentHuggingPriority(.required, for: .horizontal)
            return field
        }

        func updateUIView(_ uiView: UITextField, context _: Context) {
            if uiView.text != text { uiView.text = text }
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(text: $text)
        }

        final class Coordinator: NSObject, UITextFieldDelegate {
            @Binding var text: String
            init(text: Binding<String>) {
                _text = text
            }

            func textField(_ textField: UITextField, shouldChangeCharactersIn _: NSRange, replacementString string: String) -> Bool {
                // Keep only the newly typed glyph (single emoji), replacing any prior.
                if string.isEmpty {
                    text = ""
                    textField.text = ""
                } else {
                    text = string
                    textField.text = string
                }
                return false
            }
        }
    }

    /// `UITextField` that forces the emoji keyboard by advertising the emoji input mode.
    private final class EmojiUITextField: UITextField {
        override var textInputContextIdentifier: String? {
            ""
        }

        override var textInputMode: UITextInputMode? {
            UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
        }
    }
#endif
