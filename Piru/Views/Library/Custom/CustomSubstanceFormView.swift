import SwiftData
import SwiftUI

/// The form's edit state: one draft object instead of two dozen `@State`
/// fields, so the view is a thin renderer and the seeding / validation /
/// build logic is testable in one place. Mirrors `MedFormDraft` /
/// `EntryDraft`. Seeded once in `init` (held via `State(initialValue:)`,
/// so it resets with the sheet's identity, matching form semantics).
@Observable @MainActor
final class CustomSubstanceDraft {
    /// Dose tiers — nil means "leave blank / keep library value".
    struct DoseTierFields: Equatable {
        var threshold: Double?
        var lightMin: Double?
        var lightMax: Double?
        var commonMin: Double?
        var commonMax: Double?
        var strongMin: Double?
        var strongMax: Double?
        var heavy: Double?
    }

    struct DurationFields: Equatable {
        var hasDuration = false
        var onsetMin: Double?
        var onsetMax: Double?
        var comeupMin: Double?
        var comeupMax: Double?
        var peakMin: Double?
        var peakMax: Double?
        var offsetMin: Double?
        var offsetMax: Double?
        var afterglowMin: Double?
        var afterglowMax: Double?
        var totalMin: Double?
        var totalMax: Double?
    }

    struct RouteFields: Equatable {
        var unit: String
        var doses = DoseTierFields()
        var duration = DurationFields()
    }

    var name: String
    var displayName: String
    var category: SubstanceCategory
    var defaultRoute: RouteOfAdministration {
        didSet {
            guard defaultRoute != oldValue else { return }
            ensureRouteVisible(defaultRoute)
            if !isRouteCustomized(oldValue), selectedRoute == oldValue {
                selectedRoute = defaultRoute
            }
        }
    }

    var notes: String
    var halfLifeMinutes: Double?
    /// Explicit interaction-class overrides; empty falls back to ``category``.
    var interactionClasses: Set<DrugClass>

    /// The route whose dose tiers, unit, and duration are currently shown in
    /// the editor.
    var selectedRoute: RouteOfAdministration
    /// Routes shown in the route selector bar (ordered: default route, shipped
    /// routes, then any additional personalized routes).
    private(set) var visibleRoutes: [RouteOfAdministration]
    /// Per-route editable fields.
    var routeDrafts: [RouteOfAdministration: RouteFields]

    /// Shipped routes of the library substance being personalized, used to
    /// seed untouched routes and detect real user overrides.
    private let shippedRoutes: [RouteOfAdministration: SubstanceRoute]
    /// Routes whose doses or duration were explicitly overridden on `existing`,
    /// preserved unless the user clears that route.
    private var existingDosesOverrideRoutes: Set<RouteOfAdministration>
    private var existingDurationOverrideRoutes: Set<RouteOfAdministration>

    init(existing: CustomSubstanceEntry?, initialName: String?, personalizing: Substance?) {
        let shipped = Dictionary(
            (personalizing?.routes ?? []).map { ($0.route, $0) },
            uniquingKeysWith: { first, _ in first },
        )
        shippedRoutes = shipped

        let resolvedDefaultRoute = existing?.defaultRoute ?? personalizing?.defaultRoute ?? .oral
        let baseUnit = existing?.unit ?? shipped[resolvedDefaultRoute]?.unit ?? personalizing?.routes.first?.unit ?? "mg"

        name = personalizing?.name ?? existing?.name ?? initialName ?? ""
        displayName = existing?.displayName ?? ""
        category = existing?.category ?? personalizing?.category ?? .other
        defaultRoute = resolvedDefaultRoute
        selectedRoute = resolvedDefaultRoute
        notes = existing?.notes ?? ""

        let halfLife = existing?.halfLifeMinutes ?? (existing == nil ? personalizing?.halfLifeMinutes : nil)
        halfLifeMinutes = Self.positive(halfLife)
        interactionClasses = Set(existing?.interactionClasses ?? [])

        let existingOverrides = existing?.effectiveRouteOverrides ?? [:]
        existingDosesOverrideRoutes = Set(existingOverrides.compactMap { $0.value.doses != nil ? $0.key : nil })
        existingDurationOverrideRoutes = Set(existingOverrides.compactMap { $0.value.duration != nil ? $0.key : nil })

        var orderedRoutes: [RouteOfAdministration] = [resolvedDefaultRoute]
        for shippedRoute in personalizing?.routes ?? [] where !orderedRoutes.contains(shippedRoute.route) {
            orderedRoutes.append(shippedRoute.route)
        }
        for route in RouteOfAdministration.allCases where existingOverrides[route] != nil && !orderedRoutes.contains(route) {
            orderedRoutes.append(route)
        }
        visibleRoutes = orderedRoutes

        var drafts: [RouteOfAdministration: RouteFields] = [:]
        for route in orderedRoutes {
            let override = existingOverrides[route]
            let shippedRoute = shipped[route]
            let routeUnit = override?.unit ?? shippedRoute?.unit ?? baseUnit
            let seedDoses = override?.doses ?? shippedRoute?.doses
            let seedDuration = override?.duration ?? shippedRoute?.duration
            drafts[route] = RouteFields(
                unit: routeUnit,
                doses: Self.doseFields(from: seedDoses),
                duration: Self.durationFields(from: seedDuration),
            )
        }
        routeDrafts = drafts
    }

    private static func doseFields(from range: DoseRange?) -> DoseTierFields {
        DoseTierFields(
            threshold: positive(range?.threshold),
            lightMin: positive(range?.light?.lowerBound),
            lightMax: positive(range?.light?.upperBound),
            commonMin: positive(range?.common?.lowerBound),
            commonMax: positive(range?.common?.upperBound),
            strongMin: positive(range?.strong?.lowerBound),
            strongMax: positive(range?.strong?.upperBound),
            heavy: positive(range?.heavy),
        )
    }

    private static func durationFields(from profile: DurationProfile?) -> DurationFields {
        DurationFields(
            hasDuration: profile != nil,
            onsetMin: positive(profile?.onset?.min),
            onsetMax: positive(profile?.onset?.max),
            comeupMin: positive(profile?.comeup?.min),
            comeupMax: positive(profile?.comeup?.max),
            peakMin: positive(profile?.peak?.min),
            peakMax: positive(profile?.peak?.max),
            offsetMin: positive(profile?.offset?.min),
            offsetMax: positive(profile?.offset?.max),
            afterglowMin: positive(profile?.afterglow?.min),
            afterglowMax: positive(profile?.afterglow?.max),
            totalMin: positive(profile?.total?.min),
            totalMax: positive(profile?.total?.max),
        )
    }

    /// Non-positive shipped values render as an empty field, matching the
    /// old "blank means unset" semantics.
    private static func positive(_ value: Double?) -> Double? {
        guard let value, value > 0 else { return nil }
        return value
    }

    // MARK: - Route management

    var activeRoute: RouteFields {
        get {
            routeDrafts[selectedRoute] ?? defaultRouteFields(for: selectedRoute)
        }
        set {
            routeDrafts[selectedRoute] = newValue
        }
    }

    var addableRoutes: [RouteOfAdministration] {
        RouteOfAdministration.allCases.filter { !visibleRoutes.contains($0) }
    }

    func addAndSelectRoute(_ route: RouteOfAdministration) {
        ensureRouteVisible(route)
        selectedRoute = route
    }

    func ensureRouteVisible(_ route: RouteOfAdministration) {
        if !visibleRoutes.contains(route) {
            visibleRoutes.append(route)
        }
        if routeDrafts[route] == nil {
            routeDrafts[route] = defaultRouteFields(for: route)
        }
    }

    /// Clear personal overrides for `route`: restores library values when
    /// personalizing a shipped route, or empties/removes an added route.
    func clearOverride(for route: RouteOfAdministration) {
        existingDosesOverrideRoutes.remove(route)
        existingDurationOverrideRoutes.remove(route)
        if let shipped = shippedRoutes[route] {
            routeDrafts[route] = RouteFields(
                unit: shipped.unit,
                doses: Self.doseFields(from: shipped.doses),
                duration: Self.durationFields(from: shipped.duration),
            )
        } else {
            let fallbackUnit = routeDrafts[defaultRoute]?.unit ?? "mg"
            routeDrafts[route] = RouteFields(unit: fallbackUnit)
            if route != defaultRoute {
                visibleRoutes.removeAll { $0 == route }
                routeDrafts.removeValue(forKey: route)
                if selectedRoute == route {
                    selectedRoute = defaultRoute
                }
            }
        }
    }

    /// Whether `route` carries personal doses or duration beyond shipped library
    /// defaults.
    func isRouteCustomized(_ route: RouteOfAdministration) -> Bool {
        buildOverride(for: route) != nil
    }

    /// Whether the selected route can be cleared or removed.
    var canClearSelectedRoute: Bool {
        if isRouteCustomized(selectedRoute) { return true }
        return shippedRoutes[selectedRoute] == nil && selectedRoute != defaultRoute
    }

    private func defaultRouteFields(for route: RouteOfAdministration) -> RouteFields {
        if let shipped = shippedRoutes[route] {
            return RouteFields(
                unit: shipped.unit,
                doses: Self.doseFields(from: shipped.doses),
                duration: Self.durationFields(from: shipped.duration),
            )
        }
        let fallbackUnit = routeDrafts[defaultRoute]?.unit ?? "mg"
        return RouteFields(unit: fallbackUnit)
    }

    // MARK: - Derived

    var unit: String {
        get { activeRoute.unit }
        set { activeRoute.unit = newValue }
    }

    var unitLabel: String {
        let trimmed = activeRoute.unit.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "mg" : trimmed
    }

    var defaultUnit: String {
        let trimmed = (routeDrafts[defaultRoute]?.unit ?? "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "mg" : trimmed
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    var trimmedDisplayName: String {
        displayName.trimmingCharacters(in: .whitespaces)
    }

    var canSave: Bool {
        !trimmedName.isEmpty
    }

    var sortedInteractionClasses: [DrugClass] {
        CustomSubstanceEntry.normalizeInteractionClasses(Array(interactionClasses))
    }

    var interactionClassesSummary: String {
        let chosen = sortedInteractionClasses
        guard !chosen.isEmpty else { return String(localized: "From Category") }
        return chosen.map { String(localized: $0.displayName) }.joined(separator: ", ")
    }

    // MARK: - Builders

    static func buildDoses(from doses: DoseTierFields) -> DoseRange? {
        func val(_ v: Double?) -> Double? {
            guard let v, v > 0 else { return nil }
            return v
        }
        func range(_ lo: Double?, _ hi: Double?) -> ClosedRange<Double>? {
            guard let l = val(lo) else { return nil }
            let h = val(hi) ?? l
            guard h >= l else { return nil }
            return l ... h
        }
        let dr = DoseRange(
            threshold: val(doses.threshold),
            light: range(doses.lightMin, doses.lightMax),
            common: range(doses.commonMin, doses.commonMax),
            strong: range(doses.strongMin, doses.strongMax),
            heavy: val(doses.heavy),
        )
        return dr.hasAnyValue ? dr : nil
    }

    static func buildDuration(from duration: DurationFields) -> DurationProfile? {
        guard duration.hasDuration else { return nil }
        func range(_ min: Double?, _ max: Double?) -> DurationRange? {
            guard let lo = min, lo > 0 else { return nil }
            let hi = max ?? lo
            guard hi >= lo else { return nil }
            return DurationRange(min: lo, max: hi)
        }
        let onset = range(duration.onsetMin, duration.onsetMax)
        let comeup = range(duration.comeupMin, duration.comeupMax)
        let peak = range(duration.peakMin, duration.peakMax)
        let offset = range(duration.offsetMin, duration.offsetMax)
        let afterglow = range(duration.afterglowMin, duration.afterglowMax)
        let total = range(duration.totalMin, duration.totalMax)
        guard onset != nil || comeup != nil || peak != nil || offset != nil || total != nil else { return nil }
        return DurationProfile(
            onset: onset, comeup: comeup, peak: peak, offset: offset, afterglow: afterglow, total: total,
        )
    }

    func buildOverride(for route: RouteOfAdministration) -> RouteOverride? {
        guard let fields = routeDrafts[route] else { return nil }
        let builtDoses = Self.buildDoses(from: fields.doses)
        let builtDuration = Self.buildDuration(from: fields.duration)
        let trimmedUnit = fields.unit.trimmingCharacters(in: .whitespaces)

        if let shipped = shippedRoutes[route] {
            let shippedDoses: DoseRange? = shipped.doses.hasAnyValue ? shipped.doses : nil
            let dosesOverride: DoseRange? = (builtDoses != shippedDoses || existingDosesOverrideRoutes.contains(route)) ? builtDoses : nil
            let durationOverride: DurationProfile? = (builtDuration != shipped.duration || existingDurationOverrideRoutes.contains(route)) ? builtDuration : nil
            let unitOverride: String? = (!trimmedUnit.isEmpty && trimmedUnit != shipped.unit) ? trimmedUnit : nil
            let override = RouteOverride(unit: unitOverride, doses: dosesOverride, duration: durationOverride)
            return override.hasAnyValue ? override : nil
        }

        let unitOverride: String? = (!trimmedUnit.isEmpty && trimmedUnit != defaultUnit) ? trimmedUnit : nil
        let override = RouteOverride(unit: unitOverride, doses: builtDoses, duration: builtDuration)
        return override.hasAnyValue ? override : nil
    }

    func buildRouteOverrides() -> [RouteOfAdministration: RouteOverride] {
        var result: [RouteOfAdministration: RouteOverride] = [:]
        for route in visibleRoutes {
            if let override = buildOverride(for: route) {
                result[route] = override
            }
        }
        return result
    }

    func buildHalfLife() -> Double? {
        guard let v = halfLifeMinutes, v > 0 else { return nil }
        return v
    }

    /// Write every draft field onto an entry — the one assignment block all
    /// three save modes share.
    func apply(to entry: inout CustomSubstanceEntry) {
        let overrides = buildRouteOverrides()
        entry.name = trimmedName
        entry.displayName = trimmedDisplayName.isEmpty ? nil : trimmedDisplayName
        entry.category = category
        entry.notes = notes
        entry.components = nil
        entry.unit = defaultUnit
        entry.defaultRoute = defaultRoute
        entry.routeOverrides = overrides
        entry.doses = overrides[defaultRoute]?.doses
        entry.duration = overrides[defaultRoute]?.duration
        entry.halfLifeMinutes = buildHalfLife()
        entry.interactionClasses = sortedInteractionClasses
    }
}

/// Create/edit a net-new custom substance, or *personalize* a shipped one.
///
/// When `personalizing` is set, the form edits a personal override of that
/// library substance: the canonical `name` is fixed (it stays the logging/lookup
/// identity), a "Display as" field relabels it everywhere, and each route's dose
/// and duration fields pre-fill from the shipped values so the user edits from
/// real numbers across multiple routes in one save. Both modes persist a
/// `CustomSubstanceEntry` (keyed by canonical name).
struct CustomSubstanceFormView: View {
    /// Presented as a *local* sheet (quick-log search, custom list) as well as
    /// a navigator route — the environment dismiss targets whichever
    /// presentation actually owns it, where `navigator.dismiss()` would pop
    /// the navigator's top sheet out from under a local one.
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var store = CustomSubstanceStore.shared

    var existing: CustomSubstanceEntry?
    /// The shipped substance being personalized. Nil for net-new customs.
    var personalizing: Substance?
    var onSaved: ((CustomSubstanceEntry) -> Void)?

    @State private var draft: CustomSubstanceDraft
    @State private var showDuplicateAlert = false

    private var isEditing: Bool {
        existing != nil
    }
    private var isPersonalizing: Bool {
        personalizing != nil
    }

    init(
        existing: CustomSubstanceEntry? = nil,
        initialName: String? = nil,
        personalizing: Substance? = nil,
        onSaved: ((CustomSubstanceEntry) -> Void)? = nil,
    ) {
        self.existing = existing
        self.personalizing = personalizing
        self.onSaved = onSaved
        _draft = State(initialValue: CustomSubstanceDraft(
            existing: existing, initialName: initialName, personalizing: personalizing,
        ))
    }

    // MARK: - Rows

    private func rangeRow(
        _ label: LocalizedStringResource,
        min: Binding<Double?>,
        max: Binding<Double?>,
        suffix: LocalizedStringResource,
        accessibilityID: String,
    ) -> some View {
        let baseName = String(localized: label)
        return HStack {
            Text(label)
            Spacer()
            TextField("min", value: min, format: .number)
                .decimalKeyboard().multilineTextAlignment(.trailing).frame(width: 56)
                .accessibilityLabel(Text(verbatim: "\(baseName) min"))
                .accessibilityIdentifier("\(accessibilityID)Min")
            Text("–").foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
            TextField("max", value: max, format: .number)
                .decimalKeyboard().multilineTextAlignment(.trailing).frame(width: 56)
                .accessibilityLabel(Text(verbatim: "\(baseName) max"))
                .accessibilityIdentifier("\(accessibilityID)Max")
            Text(suffix).foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
        }
    }

    private func singleRow(
        _ label: LocalizedStringResource,
        value: Binding<Double?>,
        suffix: String,
        accessibilityID: String,
    ) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("amount", value: value, format: .number)
                .decimalKeyboard().multilineTextAlignment(.trailing).frame(width: 72)
                .accessibilityLabel(Text(label))
                .accessibilityIdentifier(accessibilityID)
            Text(suffix).foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Body

    var body: some View {
        // Custom substances are the person's own library, whichever journal shows.
        if DemoJournal.shared.isShowing {
            NavigationStack {
                DemoJournalOnlyNotice()
                    .withCancellationCloseButton()
            }
        } else {
            editor
        }
    }

    private var editor: some View {
        NavigationStack {
            Form {
                if isPersonalizing {
                    Section {
                        LabeledContent("Substance", value: draft.name)
                        TextField("Display as (e.g. joint)", text: $draft.displayName)
                            .autocorrectionDisabled()
                            .accessibilityLabel(Text("Display as"))
                            .accessibilityIdentifier("customSubstance.displayAs")
                    } header: {
                        Text("Display Name")
                    } footer: {
                        Text("Shown everywhere in place of \"\(draft.name)\". Leave blank to keep the original name. Your dose history is unaffected.")
                    }
                } else {
                    Section("Name") {
                        TextField("Substance name", text: $draft.name)
                            .autocorrectionDisabled()
                            .accessibilityLabel(Text("Substance name"))
                            .accessibilityIdentifier("customSubstance.name")
                    }
                }

                Section("Classification") {
                    Picker("Category", selection: $draft.category) {
                        ForEach(SubstanceCategory.allCases) { cat in
                            Label(cat.displayName, systemImage: cat.icon).tag(cat)
                        }
                    }
                    NavigationLink {
                        InteractionClassPickerView(selected: $draft.interactionClasses)
                    } label: {
                        LabeledContent("Interaction Classes") {
                            Text(draft.interactionClassesSummary)
                                .foregroundStyle(Theme.secondaryLabel)
                                .lineLimit(1)
                        }
                    }
                }

                compoundSections

                Section("Notes") {
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(3 ... 6)
                        .accessibilityLabel(Text("Notes"))
                        .accessibilityIdentifier("customSubstance.notes")
                }
            }
            .themedPage()
            .navigationTitle(navTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .fontWeight(.semibold)
                    .disabled(!draft.canSave)
                    .accessibilityLabel(isEditing || isPersonalizing ? "Save" : "Add")
                }
            }
            .alert("Duplicate Name", isPresented: $showDuplicateAlert) {
                Button("OK") {}
            } message: {
                Text("A custom substance named \"\(draft.trimmedName)\" already exists.")
            }
        }
    }

    // MARK: - Compound sections

    @ViewBuilder
    private var compoundSections: some View {
        Section("Dosing Defaults") {
            Picker("Default Route", selection: $draft.defaultRoute) {
                ForEach(RouteOfAdministration.allCases) { route in
                    Text(route.localizedName).tag(route)
                }
            }
            HStack {
                Text("Unit")
                Spacer()
                TextField("e.g. mg, mL, µg", text: $draft.unit)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 160)
                    .accessibilityLabel(Text("Unit"))
                    .accessibilityIdentifier("customSubstance.unit")
            }
        }

        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(draft.visibleRoutes) { route in
                        let selected = draft.selectedRoute == route
                        let customized = draft.isRouteCustomized(route)
                        Button {
                            draft.selectedRoute = route
                        } label: {
                            HStack(spacing: Spacing.xs) {
                                Text(route.localizedName)
                                if customized {
                                    Circle()
                                        .fill(selected ? Color.white : Theme.accent)
                                        .frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                }
                            }
                            .font(.subheadline.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? .white : .primary)
                            .padding(.horizontal, Spacing.md)
                            .padding(.vertical, Spacing.sm)
                            .background(
                                selected ? Theme.accent : Color.platformSecondarySystemFill,
                                in: skinChipShape(),
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    if !draft.addableRoutes.isEmpty {
                        Menu {
                            ForEach(draft.addableRoutes) { route in
                                Button {
                                    draft.addAndSelectRoute(route)
                                } label: {
                                    Text(route.localizedName)
                                }
                            }
                        } label: {
                            Label("Add Route", systemImage: "plus")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, Spacing.md)
                                .padding(.vertical, Spacing.sm)
                                .background(Theme.accent.opacity(Theme.Opacity.tint), in: skinChipShape())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, Spacing.xxs)
            }
            if draft.canClearSelectedRoute {
                Button(role: .destructive) {
                    draft.clearOverride(for: draft.selectedRoute)
                } label: {
                    Text(isPersonalizing ? "Clear Route Override" : "Remove Route")
                }
            }
        } header: {
            Text("Routes")
        } footer: {
            Text("Select a route to personalize its dose ranges and duration. A dot marks routes with custom values.")
        }

        Section {
            singleRow("Threshold", value: $draft.activeRoute.doses.threshold, suffix: draft.unitLabel, accessibilityID: "customSubstance.dose.threshold")
            rangeRow("Light", min: $draft.activeRoute.doses.lightMin, max: $draft.activeRoute.doses.lightMax, suffix: "\(draft.unitLabel)", accessibilityID: "customSubstance.dose.light")
            rangeRow("Common", min: $draft.activeRoute.doses.commonMin, max: $draft.activeRoute.doses.commonMax, suffix: "\(draft.unitLabel)", accessibilityID: "customSubstance.dose.common")
            rangeRow("Strong", min: $draft.activeRoute.doses.strongMin, max: $draft.activeRoute.doses.strongMax, suffix: "\(draft.unitLabel)", accessibilityID: "customSubstance.dose.strong")
            singleRow("Heavy", value: $draft.activeRoute.doses.heavy, suffix: draft.unitLabel, accessibilityID: "customSubstance.dose.heavy")
        } header: {
            Text("Reported Dose Ranges")
        } footer: {
            if isPersonalizing {
                Text("Optional dose tiers, in your chosen unit. Leave blank to keep the library values.")
            } else {
                Text("Optional dose tiers, in your chosen unit.")
            }
        }

        Section {
            HStack {
                Text("Half-life")
                Spacer()
                TextField("minutes", value: $draft.halfLifeMinutes, format: .number)
                    .decimalKeyboard().multilineTextAlignment(.trailing).frame(width: 80)
                    .accessibilityLabel(Text("Half-life"))
                    .accessibilityIdentifier("customSubstance.halfLife")
                Text("minutes").foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
        } header: {
            Text("Half-Life")
        } footer: {
            Text("Optional. Used for active-substance and clearance estimates.")
        }

        Section {
            Toggle("Custom duration", isOn: $draft.activeRoute.duration.hasDuration.animation())
            if draft.activeRoute.duration.hasDuration {
                rangeRow("Onset", min: $draft.activeRoute.duration.onsetMin, max: $draft.activeRoute.duration.onsetMax, suffix: "minutes", accessibilityID: "customSubstance.duration.onset")
                rangeRow("Come-up", min: $draft.activeRoute.duration.comeupMin, max: $draft.activeRoute.duration.comeupMax, suffix: "minutes", accessibilityID: "customSubstance.duration.comeup")
                rangeRow("Peak", min: $draft.activeRoute.duration.peakMin, max: $draft.activeRoute.duration.peakMax, suffix: "minutes", accessibilityID: "customSubstance.duration.peak")
                rangeRow("Offset", min: $draft.activeRoute.duration.offsetMin, max: $draft.activeRoute.duration.offsetMax, suffix: "minutes", accessibilityID: "customSubstance.duration.offset")
                rangeRow("Afterglow", min: $draft.activeRoute.duration.afterglowMin, max: $draft.activeRoute.duration.afterglowMax, suffix: "minutes", accessibilityID: "customSubstance.duration.afterglow")
                rangeRow("Total", min: $draft.activeRoute.duration.totalMin, max: $draft.activeRoute.duration.totalMax, suffix: "minutes", accessibilityID: "customSubstance.duration.total")
            }
        } header: {
            Text("Duration")
        } footer: {
            Text(
                draft.activeRoute.duration.hasDuration
                    ? "Minutes for each phase. Leave a phase blank to skip it; the timeline estimates missing phases from the ones you enter. Leave Total blank to sum the phases."
                    : "Add phase timings to enable a Live Activity timeline like library substances.",
            )
        }
    }

    private var navTitle: LocalizedStringResource {
        if isPersonalizing { return "Personalize" }
        return isEditing ? "Edit Substance" : "New Custom Substance"
    }

    // MARK: - Save

    private func save() {
        guard draft.canSave else { return }

        let saved: CustomSubstanceEntry

        if isPersonalizing {
            // Personalize mode: the entry is keyed by the canonical name. Update
            // an existing override or create one; never a rename, so no collision.
            var entry = existing ?? CustomSubstanceEntry(name: draft.trimmedName)
            draft.apply(to: &entry)
            if existing != nil { store.update(entry) } else { store.add(entry) }
            saved = entry
        } else if let existing {
            // Editing a net-new custom: allow rename unless it collides.
            if let collision = store.first(whereName: draft.trimmedName), collision.id != existing.id {
                showDuplicateAlert = true
                return
            }
            var updated = existing
            draft.apply(to: &updated)
            store.update(updated)
            if existing.name != updated.name {
                let outcome = CustomSubstanceRenameService.renameCustomSubstance(
                    from: existing.name,
                    to: updated.name,
                    in: modelContext,
                    customStore: store,
                )
                if outcome.dailyItemsRenamed > 0 {
                    DoseNotificationManager.syncMedReminders(in: modelContext)
                }
            }
            saved = updated
        } else {
            if store.contains(name: draft.trimmedName) {
                showDuplicateAlert = true
                return
            }
            var entry = CustomSubstanceEntry(name: draft.trimmedName)
            draft.apply(to: &entry)
            store.add(entry)
            saved = entry
        }

        onSaved?(saved)
        dismiss()
    }
}

/// Multi-select picker for explicit ``DrugClass`` interaction overrides on a
/// custom substance. Empty selection means "From Category".
struct InteractionClassPickerView: View {
    @Binding var selected: Set<DrugClass>

    var body: some View {
        List {
            Section {
                Button {
                    selected.removeAll()
                } label: {
                    HStack {
                        Text("From Category")
                            .foregroundStyle(.primary)
                        Spacer()
                        if selected.isEmpty {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected.isEmpty ? .isSelected : [])
            } footer: {
                Text("Uses the substance's category to check for drug interactions.")
            }
            .listRowBackground(CardBackground())

            Section {
                ForEach(DrugClass.selectableOverrides) { drugClass in
                    let isSelected = selected.contains(drugClass)
                    Button {
                        if isSelected {
                            selected.remove(drugClass)
                        } else {
                            selected.insert(drugClass)
                        }
                    } label: {
                        HStack {
                            Text(drugClass.displayName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            } header: {
                Text("Override Classes")
            } footer: {
                Text("Selected classes replace the category fallback when checking interactions.")
            }
            .listRowBackground(CardBackground())
        }
        .insetGroupedListStyle()
        .themedPage()
        .navigationTitle("Interaction Classes")
        .inlineNavigationTitle()
    }
}
