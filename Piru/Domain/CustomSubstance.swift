import Foundation
import Observation
import OSLog
import SwiftData

/// Personal dose ladder, duration profile, and optional unit override for one
/// route of administration on a ``CustomSubstanceEntry``.
struct RouteOverride: Codable, Hashable {
    var unit: String?
    var doses: DoseRange?
    var duration: DurationProfile?

    init(
        unit: String? = nil,
        doses: DoseRange? = nil,
        duration: DurationProfile? = nil,
    ) {
        let trimmedUnit = unit?.trimmingCharacters(in: .whitespaces)
        self.unit = (trimmedUnit?.isEmpty == false) ? trimmedUnit : nil
        self.doses = (doses?.hasAnyValue == true) ? doses : nil
        self.duration = duration
    }

    var hasAnyValue: Bool {
        (doses?.hasAnyValue ?? false) || duration != nil
    }
}

/// A user-defined substance — a net-new compound, a personal override of a
/// library substance, or a combination product — as the value type every read
/// site and the overlay engine work with. Persisted as a ``CustomSubstanceRecord``
/// row in the SwiftData store by ``CustomSubstanceStore``.
struct CustomSubstanceEntry: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    /// Optional personal display label. When set, the substance is *shown* as
    /// this everywhere (Journal, Library, detail, exports) while `name` stays the
    /// canonical identity used for logging/lookup — so e.g. a user can log "THC"
    /// but see it labeled "joint" without breaking existing dose history.
    /// Added v1.4; decoders treat missing as `nil`.
    var displayName: String?
    var category: SubstanceCategory
    var defaultRoute: RouteOfAdministration
    var unit: String
    var notes: String
    /// Optional personal dose ladder for the default route. When set on an entry
    /// that overrides a library substance, it replaces that route's dose tiers;
    /// for a net-new custom it provides dose guidance the library can't. Added v1.4.
    var doses: DoseRange?
    /// Optional pharmacokinetic profile. When present, the substance participates
    /// in the same timeline / Live-Activity / PK-curve rendering as a library
    /// substance. Added in v1.3 — decoders treat missing as `nil` for
    /// backward compatibility with pre-1.3 stored entries.
    var duration: DurationProfile?
    /// Optional personal half-life (minutes). Overrides the library value when set. Added v1.4.
    var halfLifeMinutes: Double?
    /// The compounds of a combination product, each with its amount per unit —
    /// co-codamol is 500 mg paracetamol + 30 mg codeine per tablet. Non-empty
    /// makes this entry a combination (``isCombination``): `unit` is then the
    /// unit word ("tablet"), and picking it in the quick log stages one dose per
    /// component. `nil` for a single compound; decoders treat missing as `nil`.
    var components: [CombinationComponent]?
    /// Per-route dose/duration overrides so a single custom or personalized
    /// substance can override more than one route of administration without
    /// clobbering other routes. Decoders treat missing as `[:]`.
    var routeOverrides: [RouteOfAdministration: RouteOverride]
    /// Explicit interaction classes that override the category fallback in
    /// ``InteractionChecker/drugClasses(for:)``. Empty falls back to category.
    var interactionClasses: [DrugClass]
    var createdAt: Date

    /// The longest half-life an entry may state, in minutes: a century, the
    /// bound ``DurationRange/maximumMinutes`` puts on a phase. The half-life
    /// formatters convert it to `Int`, and the elimination chart and the
    /// projected clear date step out to a multiple of it.
    static let maximumHalfLifeMinutes = DurationRange.maximumMinutes

    /// Every entry the store hands out is built here (``CustomSubstanceRecord/asEntry``),
    /// as is every entry a file carries, so this is where a half-life is held
    /// to ``maximumHalfLifeMinutes``.
    init(
        id: UUID = UUID(),
        name: String,
        displayName: String? = nil,
        category: SubstanceCategory = .other,
        defaultRoute: RouteOfAdministration = .oral,
        unit: String = "mg",
        notes: String = "",
        doses: DoseRange? = nil,
        duration: DurationProfile? = nil,
        halfLifeMinutes: Double? = nil,
        components: [CombinationComponent]? = nil,
        routeOverrides: [RouteOfAdministration: RouteOverride] = [:],
        interactionClasses: [DrugClass] = [],
        createdAt: Date = .now,
    ) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.category = category
        self.defaultRoute = defaultRoute
        self.unit = unit
        self.notes = notes
        self.doses = doses
        self.duration = duration
        self.halfLifeMinutes = halfLifeMinutes.map { min($0, Self.maximumHalfLifeMinutes) }
        self.components = components
        self.routeOverrides = routeOverrides.filter(\.value.hasAnyValue)
        self.interactionClasses = Self.normalizeInteractionClasses(interactionClasses)
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case displayName
        case category
        case defaultRoute
        case unit
        case notes
        case doses
        case duration
        case halfLifeMinutes
        case components
        case routeOverrides
        case interactionClasses
        case createdAt
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        category = try c.decode(SubstanceCategory.self, forKey: .category)
        defaultRoute = try c.decode(RouteOfAdministration.self, forKey: .defaultRoute)
        unit = try c.decode(String.self, forKey: .unit)
        notes = try c.decode(String.self, forKey: .notes)
        doses = try c.decodeIfPresent(DoseRange.self, forKey: .doses)
        duration = try c.decodeIfPresent(DurationProfile.self, forKey: .duration)
        halfLifeMinutes = try c.decodeIfPresent(Double.self, forKey: .halfLifeMinutes)
        components = try c.decodeIfPresent([CombinationComponent].self, forKey: .components)
        let rawOverrides = try c.decodeIfPresent([String: RouteOverride].self, forKey: .routeOverrides) ?? [:]
        routeOverrides = Self.decodeRouteOverrides(rawOverrides)
        let rawClasses = try c.decodeIfPresent([String].self, forKey: .interactionClasses) ?? []
        interactionClasses = Self.decodeInteractionClasses(rawClasses)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        try c.encode(category, forKey: .category)
        try c.encode(defaultRoute, forKey: .defaultRoute)
        try c.encode(unit, forKey: .unit)
        try c.encode(notes, forKey: .notes)
        try c.encodeIfPresent(doses, forKey: .doses)
        try c.encodeIfPresent(duration, forKey: .duration)
        try c.encodeIfPresent(halfLifeMinutes, forKey: .halfLifeMinutes)
        try c.encodeIfPresent(components, forKey: .components)
        let encodedOverrides = Self.encodeRouteOverrides(routeOverrides)
        if !encodedOverrides.isEmpty {
            try c.encode(encodedOverrides, forKey: .routeOverrides)
        }
        let encodedClasses = Self.encodeInteractionClasses(interactionClasses)
        if !encodedClasses.isEmpty {
            try c.encode(encodedClasses, forKey: .interactionClasses)
        }
        try c.encode(createdAt, forKey: .createdAt)
    }

    /// Canonical, deduplicated order so JSON blobs match byte-for-byte across
    /// synced devices and backups.
    nonisolated static func normalizeInteractionClasses(_ classes: [DrugClass]) -> [DrugClass] {
        let chosen = Set(classes)
        return DrugClass.allCases.filter { chosen.contains($0) }
    }

    nonisolated static func encodeInteractionClasses(_ classes: [DrugClass]) -> [String] {
        normalizeInteractionClasses(classes).map(\.rawValue)
    }

    nonisolated static func decodeInteractionClasses(_ raw: [String]) -> [DrugClass] {
        normalizeInteractionClasses(raw.compactMap(DrugClass.init(rawValue:)))
    }

    /// Keyed by `RouteOfAdministration.rawValue` so JSON persists a readable object
    /// map rather than Swift's array-of-pairs encoding for enum dictionary keys.
    static func encodeRouteOverrides(_ overrides: [RouteOfAdministration: RouteOverride]) -> [String: RouteOverride] {
        var out: [String: RouteOverride] = [:]
        for (route, override) in overrides where override.hasAnyValue {
            out[route.rawValue] = override
        }
        return out
    }

    static func decodeRouteOverrides(_ raw: [String: RouteOverride]) -> [RouteOfAdministration: RouteOverride] {
        var out: [RouteOfAdministration: RouteOverride] = [:]
        for (key, override) in raw where override.hasAnyValue {
            guard let route = RouteOfAdministration(rawValue: key) else { continue }
            out[route] = override
        }
        return out
    }

    /// Unified per-route overrides combining ``routeOverrides`` with the legacy
    /// single-route ``doses`` / ``duration`` on ``defaultRoute``.
    var effectiveRouteOverrides: [RouteOfAdministration: RouteOverride] {
        var merged = routeOverrides.filter(\.value.hasAnyValue)
        let legacyDoses = (doses?.hasAnyValue == true) ? doses : nil
        if legacyDoses != nil || duration != nil {
            if let existing = merged[defaultRoute] {
                merged[defaultRoute] = RouteOverride(
                    unit: existing.unit,
                    doses: existing.doses ?? legacyDoses,
                    duration: existing.duration ?? duration,
                )
            } else {
                merged[defaultRoute] = RouteOverride(
                    unit: nil,
                    doses: legacyDoses,
                    duration: duration,
                )
            }
        }
        return merged
    }

    /// Whether this entry is a combination product — it has components, so it
    /// is logged as one dose per component and has no pharmacology page of its own.
    var isCombination: Bool {
        !(components ?? []).isEmpty
    }

    /// Whether this combination is a liquid — its unit word is a millilitre
    /// (``CombinationComponent/isVolumeUnitWord(_:)``), so each component's
    /// amount is per mL and it is logged by a volume in mL, fractions
    /// included, rather than a count of units.
    var isLiquidCombination: Bool {
        isCombination && CombinationComponent.isVolumeUnitWord(unit)
    }

    /// Whether this combination is measured by weight (`g` or `mg`) — topical
    /// creams, gels, ointments, or compounded powders logged as a decimal weight.
    var isWeightCombination: Bool {
        isCombination && CombinationComponent.isWeightUnitWord(unit)
    }

    /// Whether this combination is logged by a continuous measured quantity
    /// (volume in mL or weight in g/mg) rather than a whole count of pieces.
    var isMeasuredCombination: Bool {
        isLiquidCombination || isWeightCombination
    }

    /// The components with what they are measured against, for a row that
    /// lists a product away from its unit: "2 g Morphine · per mL" for a
    /// liquid or "10 mg Clotrimazole · per g" for a topical cream. A counted
    /// per-unit product keeps the bare ``componentsSummary``.
    @MainActor var componentsListing: String? {
        guard let summary = componentsSummary else { return nil }
        guard isMeasuredCombination else { return summary }
        return String(localized: "\(summary) · per \(unit)")
    }

    /// "500 mg Paracetamol · 30 mg Codeine" — the components in the user's
    /// names for them, for the rows that list a combination. `nil` for a
    /// single compound.
    @MainActor var componentsSummary: String? {
        guard let components, !components.isEmpty else { return nil }
        return components
            .map { "\($0.amountPerUnit.doseFormatted) \($0.unit) \(CustomSubstanceStore.shared.displayName(for: $0.substance))" }
            .joined(separator: " · ")
    }

    /// The label to show the user — the personal override when set, else the name.
    var resolvedDisplayName: String {
        if let displayName, !displayName.trimmingCharacters(in: .whitespaces).isEmpty {
            return displayName
        }
        return name
    }

    @MainActor var asSubstance: Substance {
        let trimmedDisplay = displayName?.trimmingCharacters(in: .whitespaces)
        let overrides = effectiveRouteOverrides
        let defaultOverride = overrides[defaultRoute]
        var builtRoutes: [SubstanceRoute] = [
            SubstanceRoute(
                route: defaultRoute,
                unit: defaultOverride?.unit ?? unit,
                doses: defaultOverride?.doses ?? doses ?? DoseRange(),
                duration: defaultOverride?.duration ?? duration,
            ),
        ]
        for route in RouteOfAdministration.allCases where route != defaultRoute {
            guard let override = overrides[route] else { continue }
            builtRoutes.append(SubstanceRoute(
                route: route,
                unit: override.unit ?? unit,
                doses: override.doses ?? DoseRange(),
                duration: override.duration,
            ))
        }
        return Substance(
            name: name,
            displayName: (trimmedDisplay?.isEmpty == false) ? trimmedDisplay : nil,
            aliases: [],
            category: category,
            defaultRoute: defaultRoute,
            routes: builtRoutes,
            effects: [],
            halfLifeMinutes: halfLifeMinutes,
            sources: [Self.userDefinedSource],
        )
    }

    /// Slug appended to ``Substance/sources`` whenever a user-defined entry has
    /// contributed data to a resolved substance. Used by the detail view to
    /// surface "User-defined" attribution and by import logic to recognize its
    /// own writes on round-trip.
    static let userDefinedSource = "user-defined"
}

// MARK: - Substance overlay

extension Substance {
    /// Returns a copy of this library substance with the user-defined entry's
    /// personal data overlaid: display name, dose ladder, duration, and
    /// half-life for the matching route (appended as a new route when the
    /// library has none for it). Fields the entry leaves unset fall through to
    /// the library value — personal overrides fill or correct library data, they
    /// don't erase it. `name` (the canonical identity used for logging/lookup) is
    /// never changed; only `displayName` is.
    func applyingOverride(from custom: CustomSubstanceEntry) -> Substance {
        let trimmedDisplay = custom.displayName?.trimmingCharacters(in: .whitespaces)
        let hasDisplay = (trimmedDisplay?.isEmpty == false)
        let overrides = custom.effectiveRouteOverrides
        // Nothing to contribute → return unchanged so an empty entry doesn't
        // falsely mark the substance as personalized (user-defined source).
        guard hasDisplay || !overrides.isEmpty || custom.halfLifeMinutes != nil else {
            return self
        }
        let overriddenDisplayName = hasDisplay ? trimmedDisplay : displayName

        var updatedRoutes = routes
        for route in RouteOfAdministration.allCases {
            guard let override = overrides[route] else { continue }
            if let idx = updatedRoutes.firstIndex(where: { $0.route == route }) {
                let existing = updatedRoutes[idx]
                updatedRoutes[idx] = SubstanceRoute(
                    route: existing.route,
                    unit: override.unit ?? existing.unit,
                    doses: override.doses ?? existing.doses,
                    doseContext: existing.doseContext,
                    duration: override.duration ?? existing.duration,
                    protocolDosing: existing.protocolDosing,
                    durationOfAction: existing.durationOfAction,
                )
            } else {
                updatedRoutes.append(SubstanceRoute(
                    route: route,
                    unit: override.unit ?? custom.unit,
                    doses: override.doses ?? DoseRange(),
                    duration: override.duration,
                ))
            }
        }

        let mergedSources = sources.contains(CustomSubstanceEntry.userDefinedSource)
            ? sources
            : sources + [CustomSubstanceEntry.userDefinedSource]

        var overridden = Substance(
            name: name,
            displayName: overriddenDisplayName,
            aliases: aliases,
            category: category,
            extraBrowseCategories: extraBrowseCategories,
            defaultRoute: defaultRoute,
            routes: updatedRoutes,
            effects: effects,
            subjectiveEffects: subjectiveEffects,
            toleranceInfo: toleranceInfo,
            halfLifeMinutes: custom.halfLifeMinutes ?? halfLifeMinutes,
            sources: mergedSources,
            mechanismOfAction: mechanismOfAction,
            tags: tags,
            displayClass: displayClass,
            regulatoryStatus: regulatoryStatus,
            durationImplausible: durationImplausible,
            diazepamEquivalent: diazepamEquivalent,
            substanceUID: substanceUID,
            cas: cas,
            inchikey: inchikey,
            formula: formula,
            pubchemCID: pubchemCID,
            popularity: popularity,
            // Everything below is detail-screen metadata the override never
            // touches. It has to be forwarded explicitly: this is a fresh
            // `Substance`, not a mutation, so any field omitted here is silently
            // lost the moment a user renames a compound or overrides one dose.
            // That is how 2-FDCK's FreeOD Wiki link came to point at the site
            // root — `freeodwikiSlug` went nil and the URL builder fell back.
            isStub: isStub,
            molarMass: molarMass,
            peptideProfile: peptideProfile,
            references: references,
            drugCommunitySlug: drugCommunitySlug,
            freeodwikiSlug: freeodwikiSlug,
            dosewikiSlug: dosewikiSlug,
            psychonautwikiPage: psychonautwikiPage,
            overview: overview,
            smiles: smiles,
            iupacName: iupacName,
            physicochemical: physicochemical,
            popularAliases: popularAliases,
            curatedBrands: curatedBrands,
            misconceptions: misconceptions,
            combinations: combinations,
            waterHeat: waterHeat,
            isApprovedMedicine: isApprovedMedicine,
            medicalCategory: medicalCategory,
            atcPrimary: atcPrimary,
            whoEssential: whoEssential,
            atcCodes: atcCodes,
            regulatoryByCountry: regulatoryByCountry,
        )
        // A fresh Substance, so the façade-stamped custom units would be lost on a
        // direct `applyingOverride` (e.g. the detail screen); carry them across.
        overridden.customUnitAliases = customUnitAliases
        return overridden
    }
}

/// Observable singleton storing custom substances in the SwiftData store, so
/// they're backed up and recovered with the rest of the user's data.
///
/// Backed by ``CustomSubstanceRecord`` (in `Shared/`); the value-type
/// ``CustomSubstanceEntry`` is the currency read sites and the overlay engine
/// use. ``configure(container:)`` runs a one-time, verify-before-delete
/// migration of the legacy JSON blob in App-Group `UserDefaults` (key
/// `piru.customSubstances.v1`) into the store.
///
/// A lightweight `[canonicalName.lowercased(): displayName]` map is still
/// mirrored into the app group (``displayNameMapKey``) so the widget/Live-Activity
/// targets can apply personal display names without reading the store.
@Observable @MainActor
final class CustomSubstanceStore {
    static let shared = CustomSubstanceStore()

    private static let appGroupID = AppIdentity.appGroup
    /// Legacy App-Group `UserDefaults` key for the pre-migration JSON blob. Read
    /// once by ``migrateFromDefaultsIfNeeded()`` and removed after the rows are
    /// verified in the store.
    private static let legacyStorageKey = "piru.customSubstances.v1"
    /// Lightweight `[canonicalName.lowercased(): displayName]` map mirrored into
    /// the app group so the widget/Live-Activity targets can apply personal
    /// display names without linking the full custom-substance model.
    static let displayNameMapKey = "piru.substanceDisplayNames.v1"

    private(set) var all: [CustomSubstanceEntry] = []

    /// Bumped on every ``reload()``. Caches of overlay-aware lookups compare it
    /// to the value they were filled under and refill when it moves.
    private(set) var revision = 0

    /// The SwiftData context. `nil` until ``configure(container:)`` (or
    /// ``forTesting(context:)``) binds it — reads return empty, writes no-op.
    private var context: ModelContext?

    /// Strong reference to the context's container. A `ModelContext` does **not**
    /// keep its `ModelContainer` alive, so without this the container can be
    /// deallocated out from under us (e.g. a test helper that builds a container,
    /// hands us its `mainContext`, and returns) — and the next `fetch` traps.
    private var heldContainer: ModelContainer?

    /// App-group defaults, used only for the legacy-blob migration and the
    /// widget display-name mirror — never as the substances' system of record.
    private let mirrorDefaults: UserDefaults

    /// Whether ``mirrorDefaults`` is the App Group the widgets, the Live
    /// Activity and the watch read: the shared store's alone.
    private let mirrorsToAppGroup: Bool

    private init(mirrorDefaults: UserDefaults, mirrorsToAppGroup: Bool = false) {
        self.mirrorDefaults = mirrorDefaults
        self.mirrorsToAppGroup = mirrorsToAppGroup
    }

    private convenience init() {
        self.init(mirrorDefaults: UserDefaults(suiteName: Self.appGroupID) ?? .standard, mirrorsToAppGroup: true)
    }

    /// Whether this store may write its mirrors. The App Group belongs to the
    /// owner's journal, which the widgets, the Live Activity and the watch
    /// always read. While a linked profile shows (``ProfileScope/linkedProfile``)
    /// the store holds the owner's entries
    /// (``StoreBinding/ownersWhileLinked(_:directory:)``), or the sharer's mirror
    /// when the owner's store cannot be opened, so the App Group is left as it
    /// is until the owner's journal is bound again and republishes them.
    private var publishesMirror: Bool {
        !mirrorsToAppGroup || ProfileScope.linkedProfile == nil
    }

    /// Bind to the app's shared container at launch (before any view reads
    /// custom substances), run the one-time `UserDefaults` → store migration,
    /// and load `all`. Idempotent.
    func configure(container: ModelContainer) {
        heldContainer = container
        context = container.mainContext
        migrateFromDefaultsIfNeeded()
        reload()
    }

    /// A store over a profile's journal other than the open one, for a backup
    /// that reads or restores every profile. Its mirror is a defaults suite of
    /// its own: the widgets' display-name mirror and the legacy blob belong to
    /// the open journal, and this one must neither write the first nor
    /// migrate the second.
    static func inactiveProfile(container: ModelContainer) -> CustomSubstanceStore {
        let store = CustomSubstanceStore(mirrorDefaults: UserDefaults(suiteName: "piru.inactiveProfile") ?? .standard)
        store.heldContainer = container
        store.context = container.mainContext
        store.reload()
        return store
    }

    /// Test-only factory bound to an explicit (usually in-memory) context. The
    /// mirror/migration defaults default to a throwaway suite so tests never
    /// touch the real App Group; migration tests pass an explicit one carrying a
    /// seeded legacy blob. Runs the same migrate-then-load as ``configure(container:)``.
    static func forTesting(
        context: ModelContext,
        mirrorDefaults: UserDefaults? = nil,
    ) -> CustomSubstanceStore {
        let defaults = mirrorDefaults ?? UserDefaults(suiteName: "piru.tests.\(UUID().uuidString)")!
        let store = CustomSubstanceStore(mirrorDefaults: defaults)
        store.heldContainer = context.container
        store.context = context
        store.migrateFromDefaultsIfNeeded()
        store.reload()
        return store
    }

    // MARK: - Mutations

    func add(_ entry: CustomSubstanceEntry) {
        guard let context else { return }
        // Enforce unique lowercased names — replace any existing same-named
        // custom rather than inserting a second, so lookups stay unambiguous.
        let needle = entry.name.lowercased()
        for record in fetchRecords() where record.name.lowercased() == needle {
            context.delete(record)
        }
        context.insert(CustomSubstanceRecord(entry))
        save()
        reload()
    }

    func update(_ entry: CustomSubstanceEntry) {
        guard let context else { return }
        if let record = fetchRecords().first(where: { $0.id == entry.id }) {
            record.apply(entry)
        } else {
            context.insert(CustomSubstanceRecord(entry))
        }
        save()
        reload()
    }

    func delete(_ entry: CustomSubstanceEntry) {
        guard let context else { return }
        for record in fetchRecords() where record.id == entry.id {
            context.delete(record)
        }
        save()
        reload()
    }

    func delete(at offsets: IndexSet) {
        // `all` is the sorted projection the UI renders, so offsets index it.
        let targets = offsets.compactMap { $0 < all.count ? all[$0] : nil }
        guard !targets.isEmpty, let context else { return }
        let ids = Set(targets.map(\.id))
        for record in fetchRecords() where ids.contains(record.id) {
            context.delete(record)
        }
        save()
        reload()
    }

    // MARK: - Queries

    /// Case-insensitive name lookup.
    func contains(name: String) -> Bool {
        let needle = name.lowercased()
        return all.contains { $0.name.lowercased() == needle }
    }

    /// The one key every name-based lookup in the app agrees on.
    ///
    /// Two surfaces can name the same substance differently — a dose logged as
    /// "4-MMC", a library row canonically called "Mephedrone". Folding both
    /// spellings through the library's alias index lets a personal relabel stored
    /// under either one reach every surface.
    ///
    /// Falls back to the lowercased input when nothing in the library matches,
    /// which is the right answer for a custom-only substance: it *is* its own
    /// canonical name.
    ///
    /// Reads the **raw** store, not the `SubstanceLibrary` façade. The façade
    /// applies this store's overrides, so going through it would recurse:
    /// `canonicalKey` → `lookup` → overlay → `first(whereName:)` →
    /// `byCanonicalKey` → `canonicalKey`. `timelineRow` is a dict hit over the
    /// warm batch cache, keyed on name *and* alias, and applies nothing.
    static func canonicalKey(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        if let row = SubstanceStore.shared.timelineRow(trimmed) {
            return row.name.lowercased()
        }
        return trimmed.lowercased()
    }

    /// Canonical key → the entry overriding it.
    ///
    /// Built lazily on first use, never in `init` or ``reload()``: resolving a
    /// canonical key reads `SubstanceStore`, which is not ready while this store
    /// is constructed at launch (and the test runner crashes bootstrapping if it
    /// is forced). Cleared on reload, which is the only mutation point, so it
    /// cannot drift from `all`.
    private var canonicalIndex: [String: CustomSubstanceEntry]?

    /// Lowercased stored name → entry. Every library lookup (each active dose,
    /// each timeline bubble, each row) asks this store for an override first,
    /// so the exact-name check is a dict hit, not a scan that lowercases every
    /// stored name per call. Built beside ``byCanonicalKey``; same lifetime.
    private var lowercasedNameIndex: [String: CustomSubstanceEntry]?

    @ObservationIgnored private var productMedCache: (revision: Int, map: [String: MedSchedule.ProductMed])?

    /// The combination products as meds, keyed by lowercased name and label,
    /// for the dose↔med join (``MedSchedule/matches(entryKey:entryName:entryCombination:entryRoute:itemKey:itemName:itemRoute:products:)``).
    /// Built once per ``revision`` and mirrored into the app group then
    /// (``MedSchedule/productMedMapKey``) for the widgets and the off-main
    /// scans. Lazy for the same reason as ``byCanonicalKey``: the lead's staged
    /// name reads the substance catalog, which is cold while this store loads.
    var productMeds: [String: MedSchedule.ProductMed] {
        if let productMedCache, productMedCache.revision == revision { return productMedCache.map }
        var map: [String: MedSchedule.ProductMed] = [:]
        for entry in all {
            guard let lead = entry.components?.first else { continue }
            let med = MedSchedule.ProductMed(name: entry.name, lead: DoseTrayModel.stagedName(of: lead))
            map[entry.name.lowercased()] = map[entry.name.lowercased()] ?? med
            if let label = entry.displayName?.trimmingCharacters(in: .whitespaces).lowercased(), !label.isEmpty {
                map[label] = map[label] ?? med
            }
        }
        productMedCache = (revision, map)
        if publishesMirror {
            mirrorDefaults.set(MedSchedule.encodeProductMeds(map), forKey: MedSchedule.productMedMapKey)
        }
        return map
    }

    /// The names of the combination products taken by the meds whose substances
    /// are `medSubstances`, by the dose↔med join (``productMeds``).
    func productNames(takenBy medSubstances: some Sequence<String>) -> Set<String> {
        let products = productMeds
        return Set(medSubstances.compactMap { products[$0.lowercased()]?.name })
    }

    private var byLowercasedName: [String: CustomSubstanceEntry] {
        if let lowercasedNameIndex { return lowercasedNameIndex }
        let built = Dictionary(
            all.map { ($0.name.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first },
        )
        lowercasedNameIndex = built
        return built
    }

    private var byCanonicalKey: [String: CustomSubstanceEntry] {
        if let canonicalIndex { return canonicalIndex }
        let built = Dictionary(
            all.map { (Self.canonicalKey($0.name), $0) },
            uniquingKeysWith: { first, _ in first },
        )
        canonicalIndex = built
        return built
    }

    func first(whereName name: String) -> CustomSubstanceEntry? {
        // Nothing stored means nothing to override: skip both index builds and
        // the canonical-key resolve, which is the common case for every lookup.
        guard !all.isEmpty else { return nil }
        // Exact match first: it is the common case. The canonical index is the
        // fallback that makes an alias spelling resolve.
        if let exact = byLowercasedName[name.lowercased()] { return exact }
        return byCanonicalKey[Self.canonicalKey(name)]
    }

    /// The combination product `name` names, by its name, label, or bundled
    /// catalog alias; `nil` for a single compound or an unknown name. User-defined
    /// combinations take priority over bundled Schema v7 combination products.
    func combination(named name: String) -> CustomSubstanceEntry? {
        if let custom = Self.combination(named: name, in: all) {
            return custom
        }
        return SubstanceStore.shared.combinationProduct(named: name)?.asCustomSubstanceEntry()
    }

    static func combination(named name: String, in entries: [CustomSubstanceEntry]) -> CustomSubstanceEntry? {
        let needle = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return nil }
        let key = canonicalKey(name)
        return entries.first { entry in
            entry.isCombination && (
                entry.name.lowercased() == needle
                    || canonicalKey(entry.name) == key
                    || entry.displayName?.trimmingCharacters(in: .whitespaces).lowercased() == needle
            )
        }
    }

    /// Find an entry by its personal display name (case-insensitive). Lets a
    /// relabeled substance be located by the name the user gave it — e.g.
    /// "joint" resolving to the entry whose canonical name is "THC".
    func first(whereDisplayName displayName: String) -> CustomSubstanceEntry? {
        let needle = displayName.lowercased()
        return all.first {
            guard let dn = $0.displayName?.trimmingCharacters(in: .whitespaces), !dn.isEmpty else { return false }
            return dn.lowercased() == needle
        }
    }

    /// The user's relabel for a canonical name (THC → "joint"), or `nil` when
    /// they haven't set one.
    ///
    /// The bare question, without ``displayName(for:fallback:)``'s fallback
    /// chain — ``DoseTitle`` needs to know whether a relabel *exists* before it
    /// decides between the user's word, a composed form title, and the catalog's.
    /// Matches on the canonical name only, so resolve an alias-logged dose to its
    /// canonical name first.
    func relabel(forCanonicalName canonicalName: String) -> String? {
        guard let entry = first(whereName: canonicalName),
              let relabel = entry.displayName?.trimmingCharacters(in: .whitespaces),
              !relabel.isEmpty
        else { return nil }
        return relabel
    }

    /// The label to show for a substance identified by its canonical name. When
    /// a personal override sets a display name (e.g. THC → "joint") that wins;
    /// otherwise `fallback` (typically the library's `displayTitle`) is used, or
    /// the canonical name itself when no fallback is given. Use this at every
    /// site that renders a substance name from a raw `DoseEntry.substance` string.
    func displayName(for canonicalName: String, fallback: String? = nil) -> String {
        if let entry = first(whereName: canonicalName),
           let dn = entry.displayName?.trimmingCharacters(in: .whitespaces), !dn.isEmpty {
            return dn
        }
        if let fallback { return fallback }
        // No caller-supplied fallback: resolve the library's display title so the
        // common name reaches every logged-dose surface — journal, sessions,
        // tolerance chips — instead of the long systematic name. Resolve by name OR
        // ALIAS: a dose logged under a name that has since become an alias
        // ("Lysergic Acid Diethylamide") still maps to the "LSD" row.
        //
        // `lookup` — a dict hit over the warm batch cache, keyed on name
        // *and* alias — rather than `lookupByNameOrAlias`, which is ~21 SQL per
        // substance whenever `resolvedCache` is cold (launch, or any source
        // reorder) and runs on the main actor. This is a name lookup; it has no
        // business touching the chem/mechanism tables to answer it.
        if let library = SubstanceLibrary.lookup(canonicalName) {
            return library.displayTitle
        }
        return canonicalName
    }

    /// Whether the user has renamed this substance.
    ///
    /// A different question from *what* it is called — the name now rides on the
    /// `Substance` itself (see ``SubstanceLibrary/overlayAll(_:)``). This answers
    /// only "should the row show the catalog name underneath", which is the one
    /// thing a display title cannot tell you: plenty of substances have a
    /// `displayName` differing from their canonical name without any user
    /// involvement.
    func isPersonalized(_ canonicalName: String) -> Bool {
        guard let entry = first(whereName: canonicalName),
              let dn = entry.displayName?.trimmingCharacters(in: .whitespaces), !dn.isEmpty
        else { return false }
        // Raw store, for the same reason `canonicalKey` uses it.
        return dn != (SubstanceStore.shared.timelineRow(canonicalName)?.displayTitle ?? canonicalName)
    }

    // MARK: - Persistence

    private func fetchRecords() -> [CustomSubstanceRecord] {
        guard let context else { return [] }
        return (try? context.fetch(FetchDescriptor<CustomSubstanceRecord>())) ?? []
    }

    private func save() {
        try? context?.save()
    }

    /// Refresh the in-memory `all` projection from the store and re-publish the
    /// widget display-name mirror. Called after every mutation.
    func resetAfterDeletion() {
        mirrorDefaults.removeObject(forKey: Self.legacyStorageKey)
        reload()
    }

    private func reload() {
        all = fetchRecords()
            .map(\.asEntry)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        canonicalIndex = nil
        lowercasedNameIndex = nil
        revision &+= 1
        DayResolveCache.shared.clear()
        InteractionChecker.invalidateClassCache()
        writeMirror()
    }

    /// Mirror the personal display names into a plain `[String: String]` map the
    /// widget/Live-Activity targets can read without the full model.
    private func writeMirror() {
        guard publishesMirror else { return }
        let displayMap = Dictionary(
            all.compactMap { entry -> (String, String)? in
                guard let dn = entry.displayName?.trimmingCharacters(in: .whitespaces), !dn.isEmpty else { return nil }
                return (entry.name.lowercased(), dn)
            },
            uniquingKeysWith: { first, _ in first },
        )
        mirrorDefaults.set(displayMap, forKey: Self.displayNameMapKey)
    }

    // MARK: - One-time migration off UserDefaults

    /// Copy the legacy `UserDefaults` JSON blob into the store **once**, verify
    /// every entry landed, then delete the blob. If verification fails (the
    /// historical "SwiftData silently drops the insert" failure mode), the blob
    /// is *kept* so the next launch retries — data is never lost to a half-done
    /// migration. Idempotent: a no-op once the blob is gone.
    private func migrateFromDefaultsIfNeeded() {
        // The legacy blob is the owner's: it never moves into a linked profile's store.
        guard publishesMirror, let context, let data = mirrorDefaults.data(forKey: Self.legacyStorageKey) else { return }

        guard let entries = try? JSONDecoder().decode([CustomSubstanceEntry].self, from: data),
              !entries.isEmpty
        else {
            // Empty or unreadable blob — nothing to preserve, clear it.
            mirrorDefaults.removeObject(forKey: Self.legacyStorageKey)
            return
        }

        var present = Set(fetchRecords().map { $0.name.lowercased() })
        for entry in entries where !present.contains(entry.name.lowercased()) {
            context.insert(CustomSubstanceRecord(entry))
            present.insert(entry.name.lowercased())
        }
        save()

        // Verify every legacy substance is now represented in the store before
        // discarding the blob — this catches a dropped insert / failed save.
        let stored = Set(fetchRecords().map { $0.name.lowercased() })
        let migrated = entries.allSatisfy { stored.contains($0.name.lowercased()) }
        if migrated {
            mirrorDefaults.removeObject(forKey: Self.legacyStorageKey)
            Logger.customSubstance.notice("Migrated \(entries.count, privacy: .public) custom substances from UserDefaults into the store.")
        } else {
            Logger.customSubstance.error("Custom-substance migration failed verification; keeping the UserDefaults blob to retry next launch.")
        }
    }
}

// MARK: - Record ⇄ Entry mapping

/// Bridges the store-resident ``CustomSubstanceRecord`` (primitive fields, in
/// `Shared/`) and the typed value-type ``CustomSubstanceEntry`` (the UI/overlay
/// currency). Lives in the Piru target because it touches `DoseRange`,
/// `DurationProfile`, and `SubstanceCategory`, which aren't in `Shared/`.
@MainActor
extension CustomSubstanceRecord {
    /// Build a store record from a value-type entry (Codable sub-structs encode
    /// to opaque JSON blobs the widget never has to decode). `@MainActor` because
    /// `DoseRange`/`DurationProfile`/`CustomSubstanceEntry` carry main-actor-isolated
    /// Codable conformances under the module's default isolation.
    convenience init(_ entry: CustomSubstanceEntry) {
        self.init(
            id: entry.id,
            name: entry.name,
            displayName: entry.displayName,
            categoryRaw: entry.category.rawValue,
            defaultRouteRaw: entry.defaultRoute.rawValue,
            unit: entry.unit,
            notes: entry.notes,
            dosesData: entry.doses.flatMap { try? JSONEncoder().encode($0) },
            durationData: entry.duration.flatMap { try? JSONEncoder().encode($0) },
            halfLifeMinutes: entry.halfLifeMinutes,
            componentsData: Self.encodeComponents(entry.components),
            routeOverridesData: Self.encodeRouteOverrides(entry.routeOverrides),
            interactionClassesData: Self.encodeInteractionClasses(entry.interactionClasses),
            createdAt: entry.createdAt,
        )
    }

    /// Overwrite this record's mutable fields from an edited entry. `id` is the
    /// identity and `createdAt` is provenance — both are left untouched.
    func apply(_ entry: CustomSubstanceEntry) {
        name = entry.name
        displayName = entry.displayName
        categoryRaw = entry.category.rawValue
        defaultRouteRaw = entry.defaultRoute.rawValue
        unit = entry.unit
        notes = entry.notes
        dosesData = entry.doses.flatMap { try? JSONEncoder().encode($0) }
        durationData = entry.duration.flatMap { try? JSONEncoder().encode($0) }
        halfLifeMinutes = entry.halfLifeMinutes
        componentsData = Self.encodeComponents(entry.components)
        routeOverridesData = Self.encodeRouteOverrides(entry.routeOverrides)
        interactionClassesData = Self.encodeInteractionClasses(entry.interactionClasses)
    }

    /// An empty list encodes as `nil`: no components is a single compound, and
    /// a row must not read as a combination because an editor saved `[]`.
    private static func encodeComponents(_ components: [CombinationComponent]?) -> Data? {
        guard let components, !components.isEmpty else { return nil }
        return try? JSONEncoder().encode(components)
    }

    private static func encodeRouteOverrides(_ overrides: [RouteOfAdministration: RouteOverride]) -> Data? {
        let raw = CustomSubstanceEntry.encodeRouteOverrides(overrides)
        guard !raw.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(raw)
    }

    private static func encodeInteractionClasses(_ classes: [DrugClass]) -> Data? {
        let raw = CustomSubstanceEntry.encodeInteractionClasses(classes)
        guard !raw.isEmpty else { return nil }
        return try? JSONEncoder().encode(raw)
    }

    /// The value-type projection consumed by the UI and the overlay engine.
    var asEntry: CustomSubstanceEntry {
        let decodedOverrides = routeOverridesData
            .flatMap { try? JSONDecoder().decode([String: RouteOverride].self, from: $0) }
            .map(CustomSubstanceEntry.decodeRouteOverrides) ?? [:]
        let decodedClasses = interactionClassesData
            .flatMap { try? JSONDecoder().decode([String].self, from: $0) }
            .map(CustomSubstanceEntry.decodeInteractionClasses) ?? []
        return CustomSubstanceEntry(
            id: id,
            name: name,
            displayName: displayName,
            category: SubstanceCategory(rawValue: categoryRaw) ?? .other,
            defaultRoute: RouteOfAdministration(rawValue: defaultRouteRaw) ?? .oral,
            unit: unit,
            notes: notes,
            doses: dosesData.flatMap { try? JSONDecoder().decode(DoseRange.self, from: $0) },
            duration: durationData.flatMap { try? JSONDecoder().decode(DurationProfile.self, from: $0) },
            halfLifeMinutes: halfLifeMinutes,
            components: componentsData.flatMap { try? JSONDecoder().decode([CombinationComponent].self, from: $0) },
            routeOverrides: decodedOverrides,
            interactionClasses: decodedClasses,
            createdAt: createdAt,
        )
    }
}
