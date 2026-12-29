import Foundation

/// The favorites + recents the phone pushes to the watch via
/// `WCSession.updateApplicationContext`. The **only** substance data on the wrist —
/// no SQLite, no 1,700-substance library, no timeline. Latest-wins and OS-persisted
/// (`session.receivedApplicationContext` survives the watch sleeping/relaunching), so
/// the watch always has the last manifest to render without the phone present.
///
/// Pure `Codable` — assembled on the phone from `FavoriteSubstance` + `QuickLogDose`
/// (`QuickLogManifestBuilder`), consumed on the watch as plain data. No `@Model`
/// reference, so it adds to the watch target without dragging SwiftData onto the wrist.
nonisolated struct QuickLogManifest: Codable, Hashable, Sendable {
    /// A reset invalidates every tile and queued entry from an earlier journal.
    var journalGeneration: Int?
    /// Build time — the latest-wins discriminator when two contexts race.
    var generatedAt: Date
    /// Favorites first, then recents, deduped by identity — most-recent order.
    var items: [QuickLogManifestItem]
    /// Drink presets for the alcohol by-volume flow, carried so the watch can log a
    /// drink with no pharmacology data. Empty when no by-volume favorite/recent exists.
    var drinkPresets: [ManifestDrinkPreset]
    /// Per-substance drink presets (keyed by lowercased substance name) when multiple
    /// by-volume substances ship presets (alcohol, caffeine). Nil from older phone builds.
    var drinkPresetsBySubstance: [String: [ManifestDrinkPreset]]?
    /// The My Meds checklist for today's journal day and the next, so a wrist that last
    /// heard from the phone before the day turned still opens on the right one. Nil from
    /// a phone build that doesn't send it.
    var medDays: [ManifestMedDay]?
    /// The last My Meds change from the watch the phone has handled (``WatchMedChange``):
    /// this manifest is the phone's answer to every change up to it.
    var handledMedChange: Int?

    init(
        generatedAt: Date,
        items: [QuickLogManifestItem],
        drinkPresets: [ManifestDrinkPreset] = [],
        drinkPresetsBySubstance: [String: [ManifestDrinkPreset]]? = nil,
        medDays: [ManifestMedDay]? = nil,
        journalGeneration: Int? = nil,
    ) {
        self.journalGeneration = journalGeneration
        self.generatedAt = generatedAt
        self.items = items
        self.drinkPresets = drinkPresets
        self.drinkPresetsBySubstance = drinkPresetsBySubstance
        self.medDays = medDays
    }

    /// Presets for `substance`, preferring the per-substance map and falling back to
    /// the legacy flat list for older manifests.
    func presets(forSubstance substance: String) -> [ManifestDrinkPreset] {
        drinkPresetsBySubstance?[substance.lowercased()] ?? drinkPresets
    }

    /// The med day `date` falls in; nil once every day the manifest carries is over, or
    /// when the phone sent no meds.
    func medDay(containing date: Date) -> ManifestMedDay? {
        medDays?.first { $0.contains(date) }
    }

    /// Whether the phone had handled the watch's My Meds change `number` when it built
    /// this manifest.
    func answers(medChange number: Int) -> Bool {
        number <= handledMedChange ?? 0
    }
}

/// One tile in the watch quick-log grid: a substance + route + a default measurement,
/// carrying the identity and drink detail needed to log it exactly as the phone would.
nonisolated struct QuickLogManifestItem: Codable, Hashable, Sendable, Identifiable {
    /// The journal this tile belongs to, retained when a logging form is open.
    var journalGeneration: Int?
    /// Stable wire identity — the `QuickLogDose.makeKey(...)` string, so favorites and
    /// recents dedupe on the same key the phone groups chips by.
    var id: String
    var substance: String
    /// Resolved display title ("Methylphenidate XR", "IPA"), else the bare substance.
    var displayName: String?
    var route: String
    /// Default amount in ``unit`` — the watch's Digital Crown nudges from here.
    var amount: Double
    var unit: String
    /// Digital-Crown increment, computed on the phone with the same `DoseStepping`
    /// logic the quick-log dock uses, so the watch nudges in identical steps (no
    /// off-ladder values like 124.5). Always > 0.
    var step: Double
    /// Tile color as a hex string (the substance's palette color), or nil for default.
    var tint: P3Color?
    /// Whether the user has this substance favorited (vs. a plain recent).
    var isFavorite: Bool
    /// True when this item logs alcohol by volume — the watch shows the drink-preset
    /// flow (presets → Crown volume → log) instead of the generic amount stepper.
    var isByVolume: Bool

    // MARK: Drink detail (a specific recorded drink chip) — nil for mass items.

    var volumeML: Double?
    var abv: Double?
    var drinkName: String?
    var emoji: String?

    // MARK: PSID identity.

    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    var productName: String?

    init(
        id: String,
        substance: String,
        displayName: String? = nil,
        route: String,
        amount: Double,
        unit: String,
        step: Double = 1,
        tint: P3Color? = nil,
        isFavorite: Bool = false,
        isByVolume: Bool = false,
        volumeML: Double? = nil,
        abv: Double? = nil,
        drinkName: String? = nil,
        emoji: String? = nil,
        substanceUID: String? = nil,
        isomer: String? = nil,
        releaseForm: String? = nil,
        saltForm: String? = nil,
        productName: String? = nil,
    ) {
        self.id = id
        self.substance = substance
        self.displayName = displayName
        self.route = route
        self.amount = amount
        self.unit = unit
        self.step = step
        self.tint = tint
        self.isFavorite = isFavorite
        self.isByVolume = isByVolume
        self.volumeML = volumeML
        self.abv = abv
        self.drinkName = drinkName
        self.emoji = emoji
        self.substanceUID = substanceUID
        self.isomer = isomer
        self.releaseForm = releaseForm
        self.saltForm = saltForm
        self.productName = productName
    }
}

/// A tappable drink preset on the watch — a fixed volume + default strength. The
/// phone resolves the localized name and canonical millilitres at build time so the
/// watch renders it with no `Measurement`/localization work of its own.
nonisolated struct ManifestDrinkPreset: Codable, Hashable, Sendable, Identifiable {
    /// Stable preset identity — the curated `DrinkPreset.Kind` rawValue, or the custom
    /// preset's own key.
    var id: String
    /// Display name ("Beer", "Wine", "Espresso", or a custom preset's name).
    var name: String
    var emoji: String
    /// Canonical volume in millilitres.
    var volumeML: Double
    /// Pre-filled strength (% ABV for alcohol, mg/mL for mass-per-volume drinks).
    var defaultABV: Double
    /// True for mass-per-volume drinks (coffee/tea mg/mL); nil/false for alcohol % ABV.
    var isMassPerVolume: Bool?
    /// Canonical dose unit ("mg" for caffeine, "g" for alcohol); nil defaults to "g".
    var canonicalUnit: String?
}

/// One journal day of the phone's My Meds checklist: its span on the clock (Settings ▸
/// Journal ▸ Day Starts At, which the watch can't read) and its due slots.
nonisolated struct ManifestMedDay: Codable, Hashable, Sendable {
    var start: Date
    var end: Date
    /// Earliest first, as the phone card lists them; anytime slots last.
    var slots: [ManifestMedSlot]

    func contains(_ date: Date) -> Bool {
        start <= date && date < end
    }
}

/// One checkable slot: a due med × one of its reminder times, or the single anytime slot
/// of a med with none. As-needed meds carry no slots.
nonisolated struct ManifestMedSlot: Codable, Hashable, Sendable, Identifiable {
    /// The med and its reminder time, as the phone names them. A dose taken here carries
    /// it back, so the phone logs that med and ticks this slot.
    var id: String
    var substance: String
    /// The title the phone card shows: the product name, else the substance's.
    var displayName: String
    var route: String
    var amount: Double
    var unit: String
    /// The reminder time as minutes from midnight; nil for an anytime slot.
    var slotMinutes: Int?
    /// A quiet med (a supplement), which folds into the Supplements row.
    var isQuiet: Bool
    /// The slot's state when the phone built the manifest.
    var taken: Bool
    var skipped: Bool

    // MARK: PSID identity — a med deleted on the phone meanwhile still logs as this product.

    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    var productName: String?
}

// MARK: - Watch-side payload construction

nonisolated extension QuickLogManifestItem {
    /// Build the dose payload the watch sends after the user adjusts this tile. `id` is a
    /// fresh UUID (the idempotency key); `amount`/`volumeML`/`abv`/`drinkName` override the
    /// tile defaults when the user nudged them. Pure and watch-safe — the watch never
    /// touches a `DoseEntry`.
    func makePayload(
        id: UUID,
        amount: Double,
        timestamp: Date,
        volumeML: Double? = nil,
        abv: Double? = nil,
        drinkName: String? = nil,
        emoji: String? = nil,
        notes: String? = nil,
    ) -> WatchDosePayload {
        WatchDosePayload(
            id: id,
            substance: substance,
            amount: amount,
            unit: unit,
            route: route,
            timestamp: timestamp,
            notes: notes,
            volumeML: volumeML ?? self.volumeML,
            abv: abv ?? self.abv,
            drinkName: drinkName ?? self.drinkName,
            emoji: emoji ?? self.emoji,
            substanceUID: substanceUID,
            isomer: isomer,
            releaseForm: releaseForm,
            saltForm: saltForm,
            productName: productName,
            displayName: displayName,
            journalGeneration: journalGeneration,
        )
    }
}

nonisolated extension QuickLogManifestItem {
    /// This tile as a dose that is no drink: a caffeine tablet logged from the
    /// drink list. It keeps the tile's amount, rounded to a whole step so the
    /// Crown counts in round numbers, and carries no volume or strength for
    /// the phone to recompute the amount from.
    var withoutDrink: QuickLogManifestItem {
        var plain = self
        plain.isByVolume = false
        plain.volumeML = nil
        plain.abv = nil
        plain.drinkName = nil
        plain.emoji = nil
        if step > 0 {
            plain.amount = max(step, (amount / step).rounded() * step)
        }
        return plain
    }
}

nonisolated extension ManifestMedSlot {
    /// The dose the watch sends when this slot is taken: the med's one dose as the phone
    /// saved it, plus the slot's id and the tick's number (``WatchMedChange``).
    /// `journalGeneration` is the manifest's.
    func makePayload(id: UUID, timestamp: Date, change: Int? = nil, journalGeneration: Int?) -> WatchDosePayload {
        WatchDosePayload(
            id: id,
            substance: substance,
            amount: amount,
            unit: unit,
            route: route,
            timestamp: timestamp,
            substanceUID: substanceUID,
            isomer: isomer,
            releaseForm: releaseForm,
            saltForm: saltForm,
            productName: productName,
            displayName: displayName,
            medSlot: self.id,
            medChange: change,
            journalGeneration: journalGeneration,
        )
    }
}

// MARK: - WatchConnectivity dictionary bridge

nonisolated extension QuickLogManifest {
    private static let manifestKey = "quickLogManifest"

    /// Encode for `WCSession.updateApplicationContext(_:)`. One key, one JSON blob, so the
    /// wire shape can't drift from the `Codable` synthesis.
    func applicationContext() -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return [Self.manifestKey: data]
    }

    /// Decode a manifest from `session.receivedApplicationContext` (or a delegate
    /// callback). Returns nil for any dictionary that isn't one of ours.
    init?(applicationContext: [String: Any]) {
        guard let data = applicationContext[Self.manifestKey] as? Data,
              let decoded = try? JSONDecoder().decode(QuickLogManifest.self, from: data)
        else { return nil }
        self = decoded
    }
}

/// Numbers the My Meds ticks and unticks made on the watch, in the order made. The watch
/// keeps the last number it gave out. The phone keeps the number of the last change it
/// handled and sends it back with the manifest (``QuickLogManifest/handledMedChange``),
/// so the watch knows which of its changes a manifest already answers without comparing
/// the two devices' clocks.
nonisolated enum WatchMedChange {
    static let key = "watchMedChange"

    /// The last change numbered (on the watch) or handled (on the phone).
    static func last(in defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: key)
    }

    /// The number of the watch's next change.
    static func next(in defaults: UserDefaults = .standard) -> Int {
        let next = last(in: defaults) + 1
        defaults.set(next, forKey: key)
        return next
    }

    /// Keep `number` as the last change: on the phone the one just handled, on the watch
    /// a phone's number ahead of its own (a new watch, a reinstall), so the next change
    /// made there isn't read as answered already.
    static func record(_ number: Int, in defaults: UserDefaults = .standard) {
        defaults.set(number, forKey: key)
    }
}

/// Persistent deletion boundary shared by the phone and Watch wire format.
nonisolated enum JournalResetGeneration {
    static let key = "journalResetGeneration"
    static let dateKey = "journalResetDate"

    static func current(in defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: key)
    }

    @discardableResult
    static func advance(in defaults: UserDefaults = .standard, at date: Date = Date()) -> Int {
        let next = current(in: defaults) + 1
        defaults.set(next, forKey: key)
        defaults.set(date, forKey: dateKey)
        return next
    }

    /// Start a new generation because another journal took the watch over
    /// (the decoy, or the way back). The watch then drops the doses it
    /// queued against the previous journal's list, and the phone can tell a
    /// late one from that list apart. The reset date stays: nothing was
    /// deleted, so recovery still trusts the copies set aside before now.
    @discardableResult
    static func advanceForJournalChange(in defaults: UserDefaults = .standard) -> Int {
        let next = current(in: defaults) + 1
        defaults.set(next, forKey: key)
        return next
    }

    static func accepts(_ payload: WatchDosePayload, generation: Int) -> Bool {
        (payload.journalGeneration ?? 0) == generation
    }

    static func accepts(_ untake: WatchMedUntake, generation: Int) -> Bool {
        (untake.journalGeneration ?? 0) == generation
    }

    static func accepts(_ manifest: QuickLogManifest, after current: QuickLogManifest?, minimumGeneration: Int) -> Bool {
        let incoming = manifest.journalGeneration ?? 0
        guard incoming >= minimumGeneration else { return false }
        guard let current else { return true }
        let existing = current.journalGeneration ?? 0
        return incoming > existing || (incoming == existing && manifest.generatedAt >= current.generatedAt)
    }
}
