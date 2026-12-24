import CoreLocation
import Foundation
import SwiftData

/// A single logged dose of a substance.
///
/// SwiftData `@Model` shared across the main Piru app, the Home Screen widget
/// (`PiruWidget`), and the Lock Screen Live Activity extension
/// (`PiruLiveActivityExtension`). Because the same store is opened from
/// extensions, schema changes here must remain compatible across all three
/// targets.
///
/// ## Storage Conventions
/// - ``route`` is a `RouteOfAdministration` enum that SwiftData persists via
///   its `String` `rawValue` (`"oral"`, `"insufflation"`, etc.), making the
///   column human-readable and stable across renames of the Swift type. Every
///   read goes through the enum's `Decodable` conformance; keep it declared as
///   the enum regardless — re-declaring it as a `String` attribute with
///   `@Attribute(originalName: "route")` is not a lightweight migration, and a
///   store opened by such a build falls back to temporary storage.
/// - ``tags`` is a computed view over ``tagsRaw``, a comma-separated string.
///   Tags are CSV-encoded rather than stored as a relationship because
///   SwiftData arrays of value types are awkward to query across targets
///   and the tag set is small and read-mostly. Whitespace is trimmed on read.
///
/// ## Invariants
/// - ``amount`` is clamped to be non-negative at construction time, and is `0`
///   for an ``isUnknownDose`` entry.
@Model
final class DoseEntry {
    // `timestamp` is the dominant sort/filter key across the app — the journal's reverse-chron
    // `@Query`, the tolerance replay's lookback windows, both dose-entry warning predicates
    // (`timestamp >= cutoff`), the widget, and session recovery all sort or range-filter on it — so an
    // index earns its (small, append-time) cost many times over at 3k+ rows. `id` is also indexed for
    // the exact-match lookups deep links / edits / dedup do (`#Predicate { $0.id == … }`, fetchLimit 1).
    #Index<DoseEntry>([\.timestamp], [\.id])

    /// Stable identity for cross-boundary references — route payloads, deep
    /// links, notification keys, and the Piru export format. `persistentModelID`
    /// can't serve this role: it isn't Codable-friendly across launches and
    /// changes on store rebuilds/restores.
    ///
    /// Defaulted so the V3→V4 schema migration stays additive. Deliberately NOT
    /// `@Attribute(.unique)` — unique constraints + migration have sharp edges;
    /// uniqueness is app-level instead (fresh value per insert, per-row
    /// reassignment in the V3→V4 migration stage, and
    /// `StoreRecovery.backfillDuplicateEntryIDs` as the post-open safety net,
    /// because a lightweight migration fills ONE shared default into every
    /// existing row).
    var id: UUID = UUID()

    /// The substance's canonical (non-normalized) display name as logged by the user.
    var substance: String
    /// Quantity of the dose in ``unit``. Clamped to be `>= 0` at init.
    var amount: Double
    /// Unit of measure for ``amount`` (e.g. `"mg"`, `"µg"`, `"g"`, `"mL"`).
    var unit: String
    /// Route of administration; persisted as `rawValue` (a `String`).
    var route: RouteOfAdministration
    /// The salt/ester form logged (Citrate, Glycinate, Carbonate…), for the
    /// handful of substances that offer a choice (Magnesium, Lithium). `nil` for
    /// every other dose — which keeps the V4→V5 migration lightweight, since nil
    /// is the correct value for every pre-existing row.
    var saltForm: String?

    /// The stereoisomer form logged (D/S/L/R), for the handful of substances that
    /// resolve to a distinct enantiomer (Focalin = `D`, Esketamine = `S`). `nil`
    /// = racemic/unspecified — the correct value for every pre-existing row, so the
    /// field-add stays a lightweight migration. Participates in the PSID form
    /// identity, so a Focalin dose is a distinct recent/favorite from a
    /// methylphenidate one. Populated at log time and by the PSID backfill.
    var isomer: String?

    /// The release form logged — `"XR"` (extended-release, the umbrella for
    /// XR/ER/SR/CR/LA/XL), `"IR"`, or `"DEP"` (depot); `nil` = standard/unspecified.
    ///
    /// **Identity/label only.** No source carries a distinct extended-release dose
    /// or duration, so this records *which form the logged string named* — recovered
    /// from a brand ("Concerta" → `"XR"`) by the PSID backfill — and never selects a
    /// dose ladder or curve. There is deliberately no release picker: the axis
    /// offers no real choice until per-release durations are authored.
    var releaseForm: String?

    /// The PSID family (`substances.substance_uid`) this dose resolves to: the
    /// stable substance identity, preferred over the fuzzy `substance` name
    /// match. `nil` for a dose whose name doesn't resolve (typo, deleted, or an
    /// exotic custom substance); such a dose stays fully functional via
    /// ``substance``. Set at log time and by ``PSIDBackfillMigration``. See
    /// ``PSID``.
    var substanceUID: String?

    /// The name the user named this dose by, when it wasn't the canonical one —
    /// the catalog alias their search matched ("Concerta", "Vyvanse", "Adderall"),
    /// or the literal string a daily item was saved under. `nil` when they named
    /// the substance itself, so this never asserts a product they didn't say.
    ///
    /// Not a facet and not a key: ``substance`` stays canonical and every lookup
    /// keeps resolving through it. This is the user's word, kept verbatim —
    /// the one representation that is precise *and* honest without new
    /// pharmacology, and the only thing that serves both Concerta (a release form
    /// we decline to model) and Vyvanse (a prodrug with no form at all).
    ///
    /// Populated at log time only. A pre-existing dose has none and cannot get
    /// one: the string it was logged under was canonicalized at staging and is
    /// gone.
    var productName: String?

    /// The composite display title captured at resolve time — "Methylphenidate",
    /// "Esketamine", later "Methylphenidate XR" once facets exist — so the
    /// journal can title a dose from its resolved identity without re-deriving,
    /// and so the title is stable even if the catalog later relabels. `nil` until
    /// the dose resolves to a ``substanceUID``. Additive/optional.
    var displayNameSnapshot: String?
    /// When the dose was taken (or when consumption began, if ``endTime`` is set).
    var timestamp: Date

    /// When consumption finished, for a dose taken slowly over a span (sipping a
    /// drink, taking lines over 30 minutes). `nil` for a dose taken all at once.
    /// Strictly after ``timestamp`` when set; engines model uniform (flat-rate)
    /// consumption across `[timestamp, endTime]`. Additive and optional, so the
    /// field-add is a lightweight migration.
    var endTime: Date?

    /// How long consumption lasted in minutes, or `nil` when taken all at once
    /// (or when ``endTime`` is not strictly after ``timestamp``).
    nonisolated var consumptionDurationMinutes: Double? {
        guard let endTime else { return nil }
        let minutes = endTime.timeIntervalSince(timestamp) / 60
        return minutes > 0 ? minutes : nil
    }

    /// The time zone the dose was logged in (`"Europe/Paris"`), so its day and
    /// its morning-or-evening are read on the clock it was taken by: a dose at
    /// 08:00 in Paris stays a morning dose on that Paris day when the journal
    /// is opened in Tokyo, where the same instant is 15:00. Written by the
    /// initializer at log time; `nil` for a dose whose zone is unknown (one
    /// logged before the field existed, or imported from a file that does not
    /// carry it), which every reader takes as the current zone. Additive and
    /// optional, so the field-add is a lightweight migration.
    var timeZoneIdentifier: String?

    /// The med reminder slot this dose was checked off for, as minutes from
    /// midnight (`480` = the 8:00 slot), when the user ticked a specific slot.
    /// The My Meds checklist gives this dose to that slot before it matches
    /// anything else by time, so an 8:00 dose recorded "just now" at 15:00
    /// ticks 8:00 rather than the nearer 20:00. `nil` for every dose logged any
    /// other way, which the checklist matches to the nearest slot. Additive and
    /// optional, so the field-add is a lightweight migration.
    var medSlotMinutes: Int?

    /// Optional free-form note attached to the dose.
    var notes: String?
    /// CSV-encoded backing storage for ``tags``. Prefer reading/writing ``tags``.
    var tagsRaw: String?

    /// The session this dose belongs to, assigned at log time by
    /// ``SessionClustering`` and persisted. Optional so the V1→V2 migration stays
    /// lightweight and `nil` for any not-yet-populated entry; ``Session`` owns
    /// the inverse with a `.nullify` delete rule.
    var session: Session?

    /// Whether this dose was logged as a *background* medication (a daily med
    /// flagged "background"). Background doses never open or extend a recreational
    /// session — they fold into the current one if active, else form a quiet
    /// maintenance session. Stamped at log time from the ``DailyDoseItem`` so it
    /// survives later edits to the template. Defaults `false`.
    var isBackgroundMed: Bool = false

    /// Optional place where the dose was taken — a human-readable name (an Apple
    /// Maps POI, an address, or a reverse-geocoded current location). Stored
    /// alongside ``latitude``/``longitude`` so the journal can show the spot on a
    /// map. All three are optional and default `nil`, keeping the migration
    /// lightweight and leaving every existing dose location-less.
    var locationName: String?
    /// Latitude of ``locationName`` in degrees, or `nil` if no location is set.
    var latitude: Double?
    /// Longitude of ``locationName`` in degrees, or `nil` if no location is set.
    var longitude: Double?

    /// Whether grapefruit was taken with this dose — a per-dose CYP3A4-inhibition
    /// context flag (Stage 4c). Only ever set for grapefruit-sensitive (3A4-heavy)
    /// substrates when the user has enabled grapefruit logging; `nil`/`false` for
    /// every other dose, which keeps the migration additive and lightweight.
    var hadGrapefruit: Bool?

    /// What was in the stomach when this dose was taken, as ``MealState``'s raw
    /// value — `nil` when it wasn't recorded, which draws the curve unshifted.
    /// Only oral doses read it (see `DoseEntry.applyingMeal(to:)`); stored raw so
    /// the field-add stays a lightweight migration.
    var mealRaw: String?

    var meal: MealState? {
        get { mealRaw.flatMap(MealState.init(rawValue:)) }
        set { mealRaw = newValue?.rawValue }
    }

    /// Whether the ``amount`` is the user's *estimate* rather than a measured
    /// figure — "about half a tab", "a bump", a split capsule eyeballed. Renders
    /// the amount with a leading `~` so a guess never reads as a precise
    /// measurement, and nothing else changes: the same curves are drawn off the
    /// same number, because an approximate amount is still the best number we
    /// have. Defaults `false`, keeping the field-add a lightweight migration.
    var isApproximate: Bool = false

    /// How far off the ``amount`` may be, in the dose's own ``unit``: the `1` of
    /// "10 ± 1 mg", for an eyeballed dose whose spread the user can put a number
    /// on. PsychonautWiki Journal's `estimatedDoseStandardDeviation`, and
    /// exported under that key. Set only on an ``isApproximate`` dose, whose
    /// readouts then print `10 ± 1` in place of `~10`; the curves still run on
    /// ``amount`` alone. `nil` for every other dose, keeping the field-add a
    /// lightweight migration.
    var amountDeviation: Double?

    /// Whether the dose was taken without knowing how much — a line, a pill of
    /// unknown strength, some of someone's drink. The dose is a record (substance,
    /// route, time, notes, tags) with no number: ``amount`` is `0`, the readouts
    /// print `?`, and every numeric engine — curves, body load, tolerance,
    /// cumulative totals, statistics, inventory — leaves it out. Supersedes
    /// ``isApproximate`` and ``amountDeviation``, which are claims about a number
    /// this dose does not have.
    /// Defaults `false`, keeping the field-add a lightweight migration.
    var isUnknownDose: Bool = false

    /// Whether this dose is kept out of tracked inventory — e.g. a friend's
    /// supply, a sample, or a dose taken away from the user's own stock. Both
    /// personal and shared-stock replays skip it while keeping the dose in
    /// curves, totals, tolerance, and adherence. Defaults `false`, keeping the
    /// field-add a lightweight migration.
    var isExcludedFromInventory: Bool = false

    /// How much an unmeasured dose was, as ``RelativeAmount``'s raw value. Set
    /// only beside ``isUnknownDose``: it says "a bit more than usual" about a
    /// dose that has no number. `nil` for every other dose, keeping the
    /// field-add a lightweight migration.
    var relativeAmountRaw: Int?

    var relativeAmount: RelativeAmount? {
        get { isUnknownDose ? relativeAmountRaw.flatMap(RelativeAmount.init(rawValue:)) : nil }
        set { relativeAmountRaw = newValue?.rawValue }
    }

    /// The amount as a journal readout: the level or `?` for an unknown dose,
    /// else the magnitude-rounded numeral. The one string every "amount unit"
    /// line prints.
    var amountDisplay: String {
        guard isUnknownDose else { return amount.doseFormatted }
        return relativeAmount.map { String(localized: $0.label) } ?? "?"
    }

    /// By-volume input metadata for drinks logged by concentration × volume
    /// (alcohol). ``amount`` remains the canonical grams the PK/ladder run on;
    /// these record *how it was measured* so the dose round-trips as a drink on
    /// edit and can be shown in its natural terms. All `nil` for every dose not
    /// logged by volume, keeping the migration additive and lightweight.
    var volumeML: Double?
    /// Strength paired with ``volumeML``: percent alcohol-by-volume for a
    /// drink, concentration in ``unit`` per mL for an injectable ester, and for
    /// a component of a liquid combination (``combinationName`` set) its amount
    /// per mL in ``unit``, so `amount` = `volumeML` × `abv`.
    var abv: Double?
    /// Optional user-given drink name (e.g. "IPA"), shown in place of the bare
    /// substance where present.
    var drinkName: String?

    /// The combination product this dose was logged as one component of — a
    /// paracetamol dose staged by picking "Co-codamol" carries "Co-codamol".
    /// Label only: the dose stays a plain dose of its own substance for every
    /// engine. `nil` for a dose logged on its own, so the field-add stays a
    /// lightweight migration.
    var combinationName: String?

    /// Where an intramuscular or subcutaneous dose went, as
    /// ``InjectionSite/rawValue`` (`"thigh.left"`). `nil` for every other
    /// route and whenever no site was recorded, so the field-add stays a
    /// lightweight migration.
    var injectionSiteRaw: String?

    var injectionSite: InjectionSite? {
        get { injectionSiteRaw.flatMap(InjectionSite.init(rawValue:)) }
        set { injectionSiteRaw = newValue?.rawValue }
    }

    /// The dose's location as a coordinate, or `nil` unless both ``latitude`` and
    /// ``longitude`` are set. A named place may have no coordinate (e.g. a
    /// free-typed label), so a non-nil ``locationName`` does not imply this.
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// This dose's substance-identity key, matching the one recents/favorites/
    /// daily items group on (``QuickLogDose/identityKey``) — the PSID family plus
    /// form facets, or the lowercased name when unresolved. Used to join a dose to
    /// its curated chip and to a daily item's "logged today" check by identity
    /// rather than a bare name.
    var identityKey: String {
        QuickLogDose.identityKey(
            substanceUID: substanceUID, substance: substance,
            isomer: isomer, releaseForm: releaseForm, saltForm: saltForm,
        )
    }

    /// Free-form labels attached to the dose, decoded from ``tagsRaw``.
    ///
    /// Backed by a comma-separated string for portable SwiftData storage across
    /// the app, widget, and Live Activity extensions. Whitespace around each
    /// tag is trimmed on read; setting an empty array writes `nil`.
    var tags: [String] {
        get {
            guard let raw = tagsRaw, !raw.isEmpty else { return [] }
            return raw.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        set {
            tagsRaw = newValue.isEmpty ? nil : newValue.joined(separator: ",")
        }
    }

    init(
        substance: String,
        amount: Double,
        unit: String = "mg",
        route: RouteOfAdministration = .oral,
        saltForm: String? = nil,
        isomer: String? = nil,
        releaseForm: String? = nil,
        productName: String? = nil,
        substanceUID: String? = nil,
        displayNameSnapshot: String? = nil,
        timestamp: Date = .now,
        endTime: Date? = nil,
        timeZoneIdentifier: String? = TimeZone.current.identifier,
        medSlotMinutes: Int? = nil,
        notes: String? = nil,
        tags: [String] = [],
        isBackgroundMed: Bool = false,
        locationName: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        hadGrapefruit: Bool? = nil,
        meal: MealState? = nil,
        isApproximate: Bool = false,
        amountDeviation: Double? = nil,
        isUnknownDose: Bool = false,
        isExcludedFromInventory: Bool = false,
        relativeAmount: RelativeAmount? = nil,
        volumeML: Double? = nil,
        abv: Double? = nil,
        drinkName: String? = nil,
        combinationName: String? = nil,
        injectionSite: InjectionSite? = nil,
    ) {
        self.substance = substance
        self.amount = isUnknownDose ? 0 : max(0, amount)
        self.unit = unit
        self.route = route
        self.saltForm = saltForm
        self.isomer = isomer
        self.releaseForm = releaseForm
        self.productName = productName
        self.substanceUID = substanceUID
        self.displayNameSnapshot = displayNameSnapshot
        self.timestamp = timestamp
        self.endTime = endTime.flatMap { $0 > timestamp ? $0 : nil }
        self.timeZoneIdentifier = timeZoneIdentifier
        self.medSlotMinutes = medSlotMinutes
        self.notes = notes
        self.tagsRaw = tags.isEmpty ? nil : tags.joined(separator: ",")
        self.isBackgroundMed = isBackgroundMed
        self.locationName = locationName
        self.latitude = latitude
        self.longitude = longitude
        self.hadGrapefruit = hadGrapefruit
        self.mealRaw = meal?.rawValue
        // A deviation is itself the claim that the amount is an estimate.
        let deviation = isUnknownDose ? nil : DoseReadout.validDeviation(amountDeviation)
        self.isApproximate = (isApproximate || deviation != nil) && !isUnknownDose
        self.amountDeviation = deviation
        self.isUnknownDose = isUnknownDose
        self.isExcludedFromInventory = isExcludedFromInventory && !isUnknownDose
        self.relativeAmountRaw = isUnknownDose ? relativeAmount?.rawValue : nil
        self.volumeML = volumeML
        self.abv = abv
        self.drinkName = drinkName
        self.combinationName = combinationName
        self.injectionSiteRaw = injectionSite?.rawValue
    }
}

// MARK: - The dose's own clock

nonisolated extension DoseEntry {
    /// The journal day this dose belongs to, read on the clock of the zone it
    /// was logged in and keyed like every other journal day in `calendar`
    /// (see ``Foundation/Calendar/journalDay(for:loggedIn:boundaryHour:)``).
    func journalDay(in calendar: Calendar = .current, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Date {
        calendar.journalDay(for: timestamp, loggedIn: timeZoneIdentifier, boundaryHour: boundaryHour)
    }

    /// How far into its journal day this dose fell on the clock it was logged
    /// by, in minutes (see ``Foundation/Calendar/journalMinutes(for:loggedIn:boundaryHour:)``).
    func journalMinutes(in calendar: Calendar = .current, boundaryHour: Int = Calendar.sessionDayBoundaryHour) -> Int {
        calendar.journalMinutes(for: timestamp, loggedIn: timeZoneIdentifier, boundaryHour: boundaryHour)
    }
}
