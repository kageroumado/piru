import SwiftData
import SwiftUI

/// The add / edit sheet for one timestamped session note: the text first, then
/// the optional structure, then the moment it belongs to. Presented via
/// `SheetRoute.sessionNoteEditor` (the ⋯ menu, a note row, the dock shortcuts,
/// the Add Session Note shortcut, a check-in notification).
///
/// **The structure is shaped by what the session carries** (``CheckInForm``).
/// A medication asks whether it worked; a psychedelic asks how strong it is;
/// a session carrying both asks each question once, with the substance named.
/// Someone mid-experience is not going to read a form — the front of the sheet
/// is a handful of taps, and everything that is only sometimes relevant sits
/// behind a disclosure.
struct SessionNoteEditor: View {
    let session: Session
    /// Vitals the session screen already fetched, so the heart-rate snapshot
    /// needs no second HealthKit read. Nil when opened from elsewhere.
    var vitals: SessionVitals?

    @Environment(\.appNavigator) private var navigator
    @State private var draft: SessionNoteDraft
    @State private var showShulginInfo = false
    @State private var confirmDelete = false
    @State private var showSideEffects = false
    @State private var showDescriptors = false
    @State private var form = CheckInForm.unresolved
    @State private var formAccessibilityEpoch = 0
    @FocusState private var textFocused: Bool
    @AppStorage(HealthKitVitals.overlayKey, store: HealthKitVitals.settingsStore)
    private var showSessionVitals = false

    init(session: Session, note: SessionNote? = nil, kind: SessionNote.Kind = .observation, vitals: SessionVitals? = nil) {
        self.session = session
        self.vitals = vitals
        _draft = State(initialValue: SessionNoteDraft(session: session, existing: note, kind: kind))
    }

    private var title: LocalizedStringKey {
        switch (draft.isEditing, draft.kind) {
        case (true, .summary): "Summary"
        case (true, _): "Edit Note"
        case (false, .summary): "Summary"
        case (false, .checkIn): "How is it going?"
        case (false, .observation): "Add Note"
        }
    }

    private var discardTitle: LocalizedStringKey {
        switch (draft.isEditing, draft.kind) {
        case (true, _): "Discard Changes"
        case (false, .summary): "Discard Summary"
        case (false, _): "Discard Note"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    textSection
                    if draft.kind != .summary {
                        if form.asksWorked { workedSection }
                        if form.asksIntensity { shulginSection }
                        moodEnergySection
                        if !form.highlights.isEmpty { highlightsSection }
                        if !form.sideEffects.isEmpty { sideEffectsSection }
                        descriptorSection
                    }
                    timeSection
                    if draft.isEditing {
                        Section {
                            Button(role: .destructive) { confirmDelete = true } label: {
                                Label("Delete Note", systemImage: "trash")
                            }
                        }
                    }
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton(discardTitle: draft.hasChanges ? discardTitle : nil, accessibilityLabel: "Cancel") {
                        navigator.dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        draft.save()
                        navigator.dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(Theme.accent)
                    .disabled(!draft.hasContent)
                    .accessibilityLabel(Text("Save"))
                    .accessibilityIdentifier("noteEditor.save")
                }
            }
            .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Note", role: .destructive) {
                    draft.delete()
                    navigator.dismiss()
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // A pull-down would close past the discard question with the text in it.
        .interactiveDismissDisabled(draft.hasChanges)
        // A sheet of its own over the note, so pulling it down returns to the
        // note being written. Never push it inside the note's stack: there the
        // same pull closes the note with everything in it.
        .sheet(isPresented: $showDescriptors) {
            DescriptorPickerSheet(selection: $draft.descriptors)
        }
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            form = CheckInForm.build(for: session)
            await draft.loadHeartRate(showSessionVitals: showSessionVitals, provided: vitals)
        }
        .onChange(of: draft.timestamp) { _, _ in
            if !draft.isEditing { draft.refreshHeartRate() }
        }
        // iOS 27 `Form` (`UICollectionView`) leaves rows and section headers that
        // first laid out under the keyboard (`textFocused == true`) as empty
        // accessibility stubs even after the keyboard dismisses. Bumping an
        // epoch on keyboard dismissal forces fresh accessible cells for those
        // sections without disturbing the text editor or scroll position.
        .onChange(of: textFocused) { _, focused in
            if !focused {
                formAccessibilityEpoch += 1
            }
        }
        .onAppear { textFocused = true }
    }

    // MARK: - Sections

    private var textSection: some View {
        Section {
            TextEditor(text: $draft.text)
                .focused($textFocused)
                .frame(minHeight: 96)
                .accessibilityLabel(Text(draft.kind == .summary ? "Summary" : "Note"))
                .accessibilityIdentifier("noteEditor.text")
                .overlay(alignment: .topLeading) {
                    if draft.text.isEmpty {
                        Text(draft.kind == .summary ? "How was it, overall?" : "What do you notice?")
                            .foregroundStyle(Theme.tertiaryLabel)
                            .padding(.top, Spacing.md)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    /// "Did it work?" — the reference point is this person's own usual result,
    /// which is why the words are comparative and there is no scale to read.
    private var workedSection: some View {
        Section {
            Picker("Did it work?", selection: $draft.worked) {
                Text("—").tag(Int?.none)
                ForEach(WorkedScale.levels, id: \.self) { level in
                    if let label = WorkedScale.shortLabel(level) {
                        Text(label).tag(Int?.some(level))
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        } header: {
            sectionHeader("Did it work?", tag: form.tag(form.workedNames))
        }
    }

    /// The effects this class is taken for, one tap each. They are ordinary
    /// descriptors — the same vocabulary the picker below offers in full.
    private var highlightsSection: some View {
        Section {
            DescriptorToggleChips(slugs: form.highlights, draft: draft)
        } header: {
            Text("Noticing")
                .accessibilityLabel(Text("Noticing"))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("noteEditor.section.noticing")
        }
        .id("noticing.section.\(formAccessibilityEpoch)")
    }

    /// Collapsed by default: the list is long, most of it is absent most of the
    /// time, and an open one would be the first thing between someone and Save.
    private var sideEffectsSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showSideEffects) {
                DescriptorToggleChips(slugs: form.sideEffects, draft: draft)
                ForEach(draft.selected(among: form.sideEffects), id: \.self) { slug in
                    if let line = CheckInLenses.note(for: slug) {
                        Label {
                            Text(line)
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryLabel)
                        .padding(.top, Spacing.xs)
                    }
                }
            } label: {
                HStack {
                    Text("Any side effects?")
                    Spacer()
                    let count = draft.selected(among: form.sideEffects).count
                    if count > 0 {
                        Text("\(count)")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
            }
        }
    }

    /// A section header with an optional trailing substance name — present only
    /// when the session carries more than one substance and the question would
    /// otherwise be ambiguous about which.
    private func sectionHeader(_ title: LocalizedStringKey, tag: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let tag {
                Text(tag)
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
                    .textCase(nil)
            }
        }
    }

    private var shulginSection: some View {
        Section {
            Picker("Intensity", selection: $draft.shulgin) {
                Text("—").tag(Int?.none)
                ForEach(Array(ShulginScale.levels), id: \.self) { level in
                    Text(verbatim: ShulginScale.glyph(level) ?? "").tag(Int?.some(level))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        } header: {
            HStack {
                Text("Shulgin Scale")
                if let tag = form.tag(form.intensityNames) {
                    Text(tag)
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                        .textCase(nil)
                }
                Spacer()
                Button {
                    showShulginInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .accessibilityLabel(Text("About the Shulgin scale"))
                .popover(isPresented: $showShulginInfo) {
                    ShulginInfoView()
                        .presentationCompactAdaptation(.popover)
                }
            }
        }
    }

    @ViewBuilder
    private var moodEnergySection: some View {
        if form.showsMood || form.showsEnergy || form.showsSocial {
            Section {
                if form.showsMood {
                    SevenStepRow(title: "Mood", low: "Low", high: "High", identifier: "mood", value: $draft.mood)
                        .id("mood.\(formAccessibilityEpoch)")
                }
                if form.showsEnergy {
                    SevenStepRow(title: "Energy", low: "Sedated", high: "Stimulated", identifier: "energy", value: $draft.energy)
                        .id("energy.\(formAccessibilityEpoch)")
                }
                if form.showsSocial {
                    SevenStepRow(title: "Sociability", low: "Alone", high: "Social", identifier: "sociability", value: $draft.social)
                        .id("sociability.\(formAccessibilityEpoch)")
                }
            }
        }
    }

    private var descriptorSection: some View {
        Section {
            Button {
                showDescriptors = true
            } label: {
                HStack {
                    Text("Descriptors")
                        .foregroundStyle(.primary)
                    Spacer()
                    if !draft.descriptors.isEmpty {
                        Text("\(draft.descriptors.count)")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.tertiaryLabel)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !draft.descriptors.isEmpty {
                DescriptorChips(ids: draft.descriptors) { id in
                    draft.descriptors.removeAll { $0 == id }
                }
            }
        } footer: {
            Text("Use standard effect descriptors to tag what you noticed and search for it later.")
        }
    }

    private var timeSection: some View {
        Section {
            DatePicker("Time", selection: $draft.timestamp, displayedComponents: [.date, .hourAndMinute])
            if let bpm = draft.heartRate {
                LabeledContent("Heart rate") {
                    Text("\(bpm.roundedForDisplay) bpm")
                        .foregroundStyle(VitalsPalette.heart)
                        .monospacedDigit()
                }
            }
        } footer: {
            if draft.heartRate != nil {
                Text("The Apple Health sample nearest this time.")
            }
        }
    }
}

// MARK: - Seven-step slider row

/// A −3…+3 slider that records nothing until it is moved: nil renders at the
/// center, dimmed; a value shows as a signed number with a clear button.
private struct SevenStepRow: View {
    let title: LocalizedStringKey
    let low: LocalizedStringKey
    let high: LocalizedStringKey
    let identifier: String
    @Binding var value: Int?

    private var sliderValue: Binding<Double> {
        Binding(
            get: { Double(value ?? 0) },
            set: { value = Int($0.rounded()) },
        )
    }

    private var spokenValue: Text {
        if let value {
            return Text(verbatim: TripReport.signed(value))
        }
        return Text("Not recorded")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text(title)
                Spacer()
                if let value {
                    Text(verbatim: TripReport.signed(value))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                    Button {
                        self.value = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Clear"))
                    .accessibilityIdentifier("noteEditor.clear.\(identifier)")
                } else {
                    Text("Not recorded")
                        .font(.caption)
                        .foregroundStyle(Theme.tertiaryLabel)
                }
            }
            // Keep the native Slider's finite numeric AXValue so VoiceOver and
            // slider automation never receive NaN, and carry the signed or
            // "Not recorded" state in the sibling text and accessibility hint.
            Group {
                Slider(value: sliderValue, in: -3 ... 3, step: 1) {
                    Text(title)
                } minimumValueLabel: {
                    Text(low).font(.caption2).foregroundStyle(Theme.secondaryLabel)
                } maximumValueLabel: {
                    Text(high).font(.caption2).foregroundStyle(Theme.secondaryLabel)
                }
                .tint(value == nil ? Color.secondary.opacity(Theme.Opacity.muted) : Theme.accent)
                .accessibilityHint(spokenValue)
                .accessibilityIdentifier("noteEditor.slider.\(identifier)")
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Shulgin info

/// The scale as PiHKAL states it — cited by name, quoted in substance.
private struct ShulginInfoView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("The Shulgin Rating Scale")
                .cardTitle()
            Group {
                row("±", "Threshold: a real effect, its nature not yet clear.")
                row("+", "Definite, but the nature or duration not yet clear; ordinary activity possible.")
                row("++", "Unmistakable effect and duration; ordinary activity is possible, though you may prefer not to.")
                row("+++", "Full effect; the experience takes full focus and ordinary activity is set aside.")
                row("++++", "A rare, transcendental peak state: serene, all-encompassing, and outside the ordinary scale.")
            }
            Text("Shulgin & Shulgin, PiHKAL: A Chemical Love Story (1991), \"The Shulgin Rating Scale\".")
                .captionSecondary()
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: 340)
    }

    private func row(_ glyph: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.lg) {
            Text(verbatim: glyph)
                .font(.subheadline.weight(.bold).monospaced())
                .frame(width: 44, alignment: .trailing)
                .foregroundStyle(Theme.accent)
            Text(text)
                .font(.subheadline)
        }
    }
}

// MARK: - Toggle chips

/// A row of one-tap descriptor chips built from curated slugs: filled when the
/// note carries that concept, outlined when it does not.
///
/// A slug the loaded vocabulary cannot resolve draws nothing, so a database
/// older than a curated list degrades to a shorter row rather than a dead chip.
private struct DescriptorToggleChips: View {
    let slugs: [String]
    @Bindable var draft: SessionNoteDraft
    private var ontology: SubjectiveEffectOntology { .shared }

    private var resolved: [(slug: String, name: String)] {
        slugs.compactMap { slug in ontology.concept(slug: slug).map { (slug: slug, name: $0.localizedName) } }
    }

    var body: some View {
        FlowLayout(spacing: Spacing.sm) {
            ForEach(resolved, id: \.slug) { slug, name in
                let isOn = draft.hasDescriptor(slug: slug)
                Button {
                    draft.toggleDescriptor(slug: slug)
                } label: {
                    Text(verbatim: name)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, Spacing.lg)
                        .padding(.vertical, Spacing.sm)
                        .background(
                            Theme.accent.opacity(isOn ? Theme.Opacity.tint : 0),
                            in: skinChipShape(),
                        )
                        .overlay {
                            skinChipShape()
                                .stroke(
                                    isOn ? Theme.accent : Color.secondary.opacity(Theme.Opacity.muted),
                                    lineWidth: 1,
                                )
                        }
                        .foregroundStyle(isOn ? Theme.accent : Theme.secondaryLabel)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.vertical, Spacing.xs)
        .animation(.smooth(duration: 0.15), value: draft.descriptors)
    }
}

// MARK: - Chips

/// The chosen descriptors as removable chips (ids resolved through the
/// vocabulary; an id it no longer resolves draws no chip).
struct DescriptorChips: View {
    let ids: [String]
    var onRemove: ((String) -> Void)?
    private var ontology: SubjectiveEffectOntology { .shared }

    private var resolved: [(id: String, name: String)] {
        ids.compactMap { id in ontology.localizedName(for: id).map { (id: id, name: $0) } }
    }

    var body: some View {
        FlowLayout(spacing: Spacing.sm) {
            ForEach(resolved, id: \.id) { id, name in
                HStack(spacing: Spacing.xs) {
                    Text(verbatim: name)
                        .font(.caption.weight(.medium))
                    if onRemove != nil {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.sm)
                .background(Theme.accent.opacity(Theme.Opacity.tint), in: skinChipShape())
                .foregroundStyle(Theme.accent)
                .contentShape(Capsule())
                .onTapGesture { onRemove?(id) }
                .accessibilityAddTraits(onRemove == nil ? [] : .isButton)
                .accessibilityHint(onRemove == nil ? Text("") : Text("Removes the descriptor"))
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}
