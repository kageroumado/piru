import SwiftData
import SwiftUI

/// The edit-mode body of ``EntryDetailView``: the hero's facts turned into
/// editable controls, driven entirely by the shared ``EntryDraft``. The timeline
/// graph stays visible and live-previews the drafts; Done commits from the parent.
struct EntryEditContent: View {
    @Bindable var draft: EntryDraft
    let entry: DoseEntry
    let substance: Substance?
    let substanceColor: Color
    let tint: P3Color
    @Binding var showColorPicker: Bool
    @Binding var showLocationPicker: Bool
    @Binding var showingDeleteConfirmation: Bool
    @FocusState private var amountFocused: Bool

    private let defaultUnits = ["mg", "g", "µg", "mL", "IU", "drops", "puffs"]

    var body: some View {
        Section {
            if byVolumeCapability != nil {
                Picker("Input", selection: $draft.byVolumeMode) {
                    Text(ByVolumeDosing.modeLabels.volume).tag(true)
                    Text(ByVolumeDosing.modeLabels.mass).tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(draft.isUnknownDose)
            }
            if isLevelInput {
                RelativeAmountDial(
                    amount: Binding(
                        get: { draft.relativeAmount ?? .usual },
                        set: {
                            draft.isUnknownDose = true
                            draft.relativeAmount = $0
                        },
                    ),
                )
                .padding(.vertical, Spacing.xs)
            } else if draft.byVolumeMode, let capability = byVolumeCapability {
                let grams = draft.byVolumeGrams(capability: capability)
                ByVolumeDoseInputView(
                    capability: capability,
                    volumeText: $draft.volumeText,
                    abvText: $draft.abvText,
                    volumeUnit: $draft.volumeUnit,
                    grams: grams,
                    readoutColor: draftDoseLevel?.swiftUIColor,
                    clearanceBand: alcoholClearanceBand(grams: grams, capability: capability),
                    name: $draft.drinkName,
                    onSelectPreset: draft.applyDrinkPreset,
                )
                .disabled(draft.isUnknownDose)
            } else {
                HStack {
                    TextField("Amount", text: $draft.amount)
                        .accessibilityLabel(Text("Amount"))
                        .decimalKeyboard()
                        .focused($amountFocused)
                        .foregroundStyle(draftDoseLevel?.swiftUIColor ?? .primary)
                        .disabled(draft.isUnknownDose)
                    if let level = draftDoseLevel {
                        DoseLevelBadge(level: level)
                            .transition(.opacity.combined(with: .scale))
                            .animation(.easeInOut(duration: 0.2), value: level)
                    }
                    Picker("Unit", selection: $draft.unit) {
                        ForEach(currentUnits, id: \.self) { Text($0) }
                    }
                    .labelsHidden()
                }
            }
            if !isLevelInput {
                Toggle(isOn: $draft.isApproximate) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Approximate amount")
                        Text("Marks the dose with ~; the estimated amount is still used for curves.")
                            .captionSecondary()
                    }
                }
                .disabled(draft.isUnknownDose)
                if draft.isApproximate, !draft.isUnknownDose {
                    DoseDeviationRow(text: $draft.deviation, unit: draft.unit)
                }
                Toggle(isOn: $draft.isUnknownDose) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Unknown amount")
                        Text("Logs the dose with no number. Draws a dotted timing curve; excluded from body load, totals, and tolerance.")
                            .captionSecondary()
                    }
                }
                .onChange(of: draft.isUnknownDose) {
                    if draft.isUnknownDose {
                        draft.isApproximate = false
                        draft.isExcludedFromInventory = false
                        amountFocused = false
                    }
                }
            }
            EntryInventoryOptOutToggle(
                isExcluded: $draft.isExcludedFromInventory,
                isUnknownDose: draft.isUnknownDose,
                substance: entry.substance,
                substanceUID: entry.substanceUID,
                saltForm: draft.saltForm,
                isomer: draft.isomer,
                productName: entry.productName,
                timestamp: draft.timestamp,
            )
            .ownRecordsOnly()
            Picker("Route", selection: $draft.route) {
                ForEach(availableRoutes) { route in
                    Text(route.localizedName).tag(route)
                }
            }
            .onChange(of: draft.route) {
                // saltForm is the shared salt/ester axis — reconcile against
                // whichever this substance uses (see StagedDoseRouteMenu).
                if draftSaltForms.isEmpty {
                    EsterPicker.revalidate(&draft.saltForm, against: draftEsterForms)
                } else {
                    SaltPicker.revalidate(&draft.saltForm, against: draftSaltForms)
                }
                IsomerPicker.revalidate(&draft.isomer, against: draftIsomerOptions)
                if let sub = substance {
                    draft.unit = sub.unit(for: draft.route, saltForm: draft.saltForm, isomer: draft.isomer)
                }
                // A route without the volume input (an ester moved to oral)
                // edits by mass; the hidden vial fields must not commit.
                if byVolumeCapability == nil { draft.byVolumeMode = false }
            }
            SaltPicker(forms: draftSaltForms, selection: $draft.saltForm, style: .formRow)
                .onChange(of: draft.saltForm) {
                    if let sub = substance {
                        draft.unit = sub.unit(for: draft.route, saltForm: draft.saltForm, isomer: draft.isomer)
                    }
                }
            EsterPicker(forms: draftEsterForms, selection: $draft.saltForm, style: .formRow)
            IsomerPicker(options: draftIsomerOptions, selection: $draft.isomer, style: .formRow)
                .onChange(of: draft.isomer) {
                    if let sub = substance {
                        draft.unit = sub.unit(for: draft.route, saltForm: draft.saltForm, isomer: draft.isomer)
                    }
                }
            DatePicker(draft.hasDuration ? "Start" : "Date & Time", selection: $draft.timestamp)
                .onChange(of: draft.timestamp) { oldStart, newStart in
                    if draft.hasDuration {
                        let span = max(60, draft.endTime.timeIntervalSince(oldStart))
                        draft.endTime = newStart.addingTimeInterval(span)
                    } else {
                        draft.endTime = newStart.addingTimeInterval(30 * 60)
                    }
                }
            Toggle(isOn: $draft.hasDuration) {
                if draft.hasDuration {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Consumed over time")
                        Text(TrayTime.overCompact(duration: max(60, draft.endTime.timeIntervalSince(draft.timestamp))))
                            .captionSecondary()
                            .monospacedDigit()
                    }
                } else {
                    Text("Consumed over time")
                }
            }
            .onChange(of: draft.hasDuration) { _, isOn in
                if isOn, draft.endTime <= draft.timestamp {
                    draft.endTime = draft.timestamp.addingTimeInterval(30 * 60)
                }
            }
            if draft.hasDuration {
                DatePicker("End", selection: $draft.endTime, in: draft.timestamp.addingTimeInterval(60)...)
            }
            if draft.route == .oral {
                Picker("Stomach", selection: $draft.meal) {
                    Text("Not recorded").tag(MealState?.none)
                    ForEach(MealState.allCases, id: \.self) { meal in
                        Text(meal.label).tag(Optional(meal))
                    }
                }
            }
            if InjectionSite.applies(to: draft.route) {
                Picker("Injection Site", selection: $draft.injectionSite) {
                    Text("Not recorded").tag(InjectionSite?.none)
                    ForEach(InjectionSite.Area.offered(for: draft.route), id: \.self) { area in
                        ForEach(InjectionSite.Side.allCases, id: \.self) { side in
                            let site = InjectionSite(area: area, side: side)
                            Text(site.label).tag(Optional(site))
                        }
                    }
                }
            }
            Button {
                showColorPicker = true
            } label: {
                HStack {
                    Text("Color")
                        .foregroundStyle(.primary)
                    Spacer()
                    Circle()
                        .fill(substanceColor)
                        .frame(width: 16, height: 16)
                    Image(systemName: "chevron.right")
                        .captionSecondary()
                        .accessibilityHidden(true)
                }
            }
            // Substance colors are the owner's own journals' to keep.
            .ownRecordsOnly()
        }

        Section("Location") {
            if let location = draft.location {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "mappin.circle.fill")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(location.name)
                    Spacer()
                    Button {
                        draft.location = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Remove location"))
                }
                Button("Change Location") { showLocationPicker = true }
            } else {
                Button {
                    showLocationPicker = true
                } label: {
                    Label("Add Location", systemImage: "mappin.and.ellipse")
                }
            }
        }

        if let state = previewState {
            Section {
                EntryTimelineGraph(state: state, chartFrame: false)
                    .listRowInsets(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6))
            } header: {
                Text("Timeline")
            }
        }

        if let sub = substance, sub.displayClass.showsDoseLadder {
            Section("Dose Reference") {
                DoseInfoView(
                    substance: sub,
                    route: draft.route,
                    saltForm: draft.saltForm,
                    isomer: draft.isomer,
                    currentDose: entry.namesUnmodeledForm ? nil : draftDose,
                )
                .padding(.vertical, Spacing.xs)
            }
        }

        Section("Notes") {
            TextField("Notes", text: $draft.notes, axis: .vertical)
                .accessibilityLabel(Text("Notes"))
                .lineLimit(3 ... 6)
        }

        Section("Tags") {
            TagEditorView(tags: $draft.tags)
        }

        Section {
            Button("Delete Entry", role: .destructive) {
                showingDeleteConfirmation = true
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Derived

    /// `.level` everyday forms (e.g. Vape) record a qualitative level with no
    /// numeric dose, so Approximate and Unknown amount toggles stay hidden here
    /// just as in Quick Log.
    private var isLevelInput: Bool {
        EverydayForm(unit: draft.unit)?.measure == .level || (draft.isUnknownDose && draft.relativeAmount != nil)
    }

    /// The by-volume capability on the draft's route — an ester's vial input
    /// only on an injection route (``ByVolumeDosing/offersVolumeInput(on:)``).
    private var byVolumeCapability: ByVolumeDosing? {
        guard let capability = substance?.byVolumeDosing,
              capability.offersVolumeInput(on: draft.route) else { return nil }
        return capability
    }

    /// The draft's amount in the unit it is written in, aliases included.
    private var draftDose: DoseQuantity? {
        guard !draft.isUnknownDose, let amount = draft.parsedAmount, let substance else { return nil }
        return substance.quantity(amount, unit: draft.unit)
    }

    /// The draft's tier. The release form is the committed entry's: the edit
    /// form doesn't change it.
    private var draftDoseLevel: DoseLevel? {
        guard let draftDose, let substance else { return nil }
        return substance.doseLevel(
            of: draftDose,
            route: draft.route, saltForm: draft.saltForm, isomer: draft.isomer, releaseForm: entry.releaseForm,
        )
    }

    /// Salt forms offered for the draft route — drives the edit-mode salt picker.
    private var draftSaltForms: [String] {
        substance?.saltForms(for: draft.route) ?? []
    }

    /// Hormone-ester labels for the draft route — drives the edit-mode ester
    /// picker (Estradiol → Cypionate / Valerate / Enanthate).
    private var draftEsterForms: [String] {
        EsterPicker.forms(
            forSubstanceName: entry.substance,
            uid: substance?.substanceUID,
            route: draft.route,
        )
    }

    /// Named isomer options for the draft route — drives the edit-mode isomer picker.
    private var draftIsomerOptions: [IsomerPicker.Option] {
        (substance?.isomerOptions(for: draft.route) ?? []).map {
            IsomerPicker.Option(code: $0.code, displayName: $0.displayName)
        }
    }

    private var currentUnits: [String] {
        guard let sub = substance else { return defaultUnits }
        let routeUnits = sub.routes.map(\.unit)
        let aliasLabels = sub.unitAliases.map(\.label)
        let unique = Array(Set(routeUnits + aliasLabels + defaultUnits))
        let defaultUnit = sub.unit(for: draft.route)
        let ordered = [defaultUnit] + aliasLabels.filter { $0 != defaultUnit }
        return ordered + unique.filter { !ordered.contains($0) }
    }

    private var availableRoutes: [RouteOfAdministration] {
        substance?.orderedRoutes ?? RouteOfAdministration.allCases
    }

    /// A throwaway, uninserted entry mirroring the in-progress drafts so the graph
    /// tracks edits live — including switching to a dotted shape-only timing curve
    /// while Unknown amount is on.
    private var previewEntry: DoseEntry? {
        if draft.isUnknownDose {
            return DoseEntry(
                substance: entry.substance,
                amount: 0,
                unit: draft.unit,
                route: draft.route,
                saltForm: draft.saltForm,
                isomer: draft.isomer,
                releaseForm: entry.releaseForm,
                productName: entry.productName,
                timestamp: draft.timestamp,
                endTime: draft.resolvedEndTime,
                meal: draft.meal,
                isUnknownDose: true,
                relativeAmount: draft.relativeAmount,
            )
        }
        guard let amount = draft.parsedAmount else { return nil }
        return DoseEntry(
            substance: entry.substance,
            amount: amount,
            unit: draft.unit,
            route: draft.route,
            saltForm: draft.saltForm,
            isomer: draft.isomer,
            releaseForm: entry.releaseForm,
            productName: entry.productName,
            timestamp: draft.timestamp,
            endTime: draft.resolvedEndTime,
            meal: draft.meal,
        )
    }

    private var previewState: ActiveSubstanceState? {
        ActiveSubstanceState.from(entry: previewEntry ?? entry, tint: tint)
    }

    private func alcoholClearanceBand(grams: Double?, capability: ByVolumeDosing) -> AlcoholClearanceBand? {
        guard !draft.isUnknownDose, !capability.isMassPerVolume, let grams else { return nil }
        return AlcoholClearanceBand.make(
            substanceName: entry.substance,
            grams: grams,
            start: draft.timestamp,
            end: draft.resolvedEndTime,
            weightKg: UserProfileStore.shared.effectiveWeightKg,
        )
    }
}

/// Isolated `@Query` boundary for the per-entry inventory opt-out toggle so
/// stock changes never invalidate the rest of ``EntryEditContent``.
private struct EntryInventoryOptOutToggle: View {
    @Binding var isExcluded: Bool
    let isUnknownDose: Bool
    let substance: String
    let substanceUID: String?
    let saltForm: String?
    let isomer: String?
    let productName: String?
    let timestamp: Date

    @Query(sort: \InventoryItem.createdAt) private var inventoryItems: [InventoryItem]

    private var showsToggle: Bool {
        isExcluded
            || InventoryService.matchingTrackedItem(
                substance: substance,
                substanceUID: substanceUID,
                saltForm: saltForm,
                isomer: isomer,
                productName: productName,
                at: timestamp,
                own: inventoryItems,
            ) != nil
    }

    var body: some View {
        if showsToggle {
            Toggle(isOn: $isExcluded) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Not from stock")
                    Text("Keeps this dose out of your tracked inventory.")
                        .captionSecondary()
                }
            }
            .disabled(isUnknownDose)
        }
    }
}

/// The form row under "Approximate amount" that takes the estimate's spread:
/// "Might be off by ± 1 mg".
private struct DoseDeviationRow: View {
    @Binding var text: String
    let unit: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Spacing.md) {
            Text("Might be off by")
            Spacer(minLength: Spacing.md)
            DoseDeviationField(text: $text, unit: unit, focus: $focused)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}
