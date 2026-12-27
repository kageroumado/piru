import Foundation
import SwiftData

// MARK: - Custom Substance Wire Type

/// Piru-native wire shape for a user-defined substance — part of ``PiruFile``,
/// **not** the PsyLog format (which carries no custom substances at all). Named
/// like its `Piru*Data` siblings. Mirrors ``CustomSubstanceEntry`` so Piru→Piru
/// round-trips preserve every field — display name, dose ladder, duration, and
/// half-life — which is what restores a user's personalization and the timeline
/// graph for substances the bundled library lacks data for. A genuine PsyLog
/// file omits this key entirely (or carries an empty string-array placeholder);
/// the file-level decoder treats both as "no customs".
nonisolated struct PiruCustomSubstanceData: Codable {
    var id: UUID
    var name: String
    var category: SubstanceCategory
    var defaultRoute: RouteOfAdministration
    var unit: String
    var notes: String
    var duration: DurationProfile?
    var createdAt: Int64
    // Personalization fields. Optional, so synthesized `Codable` decodes them as
    // `nil` when absent and older files and PsyLog files still import. Never omit
    // them from the wire shape: a user's label, dose ladder and half-life would
    // be dropped on every Piru→Piru round-trip and from backups.
    var displayName: String?
    var doses: DoseRange?
    var halfLifeMinutes: Double?
    /// A combination product's components. Optional on both sides: omitted for
    /// a single compound, absent from files written before combinations.
    var components: [CombinationComponent]?
    /// Per-route personal dose/duration overrides, keyed by
    /// `RouteOfAdministration.rawValue`. Optional on both sides for back-compat.
    var routeOverrides: [String: RouteOverride]?
    /// Explicit `DrugClass.rawValue` overrides for interaction checking.
    /// Optional on both sides for back-compat.
    var interactionClasses: [String]?

    @MainActor
    init(_ entry: CustomSubstanceEntry) {
        self.id = entry.id
        self.name = entry.name
        self.category = entry.category
        self.defaultRoute = entry.defaultRoute
        self.unit = entry.unit
        self.notes = entry.notes
        self.duration = entry.duration
        self.createdAt = entry.createdAt.msSince1970
        self.displayName = entry.displayName
        self.doses = entry.doses
        self.halfLifeMinutes = entry.halfLifeMinutes
        self.components = entry.components
        let encodedOverrides = CustomSubstanceEntry.encodeRouteOverrides(entry.routeOverrides)
        self.routeOverrides = encodedOverrides.isEmpty ? nil : encodedOverrides
        let encodedClasses = CustomSubstanceEntry.encodeInteractionClasses(entry.interactionClasses)
        self.interactionClasses = encodedClasses.isEmpty ? nil : encodedClasses
    }

    @MainActor
    var asEntry: CustomSubstanceEntry {
        CustomSubstanceEntry(
            id: id,
            name: name,
            displayName: displayName,
            category: category,
            defaultRoute: defaultRoute,
            unit: unit,
            notes: notes,
            doses: doses,
            duration: duration,
            halfLifeMinutes: halfLifeMinutes,
            components: components,
            routeOverrides: routeOverrides.map(CustomSubstanceEntry.decodeRouteOverrides) ?? [:],
            interactionClasses: interactionClasses.map(CustomSubstanceEntry.decodeInteractionClasses) ?? [],
            createdAt: Date(ms: createdAt),
        )
    }
}

// MARK: - Piru Native Wire Types

/// Piru's own export shape — a complete, lossless dump of the user's data,
/// including the things the PsyLog/PW format can't represent: session titles &
/// notes, per-dose location and background-med flag, real tag arrays,
/// favorites, picked colors, and daily-dose schedules. Detected on import by
/// the `piruExportVersion` key. Timestamps are epoch milliseconds, matching the
/// PsyLog format's convention.
nonisolated struct PiruFile: Codable, Sendable {
    var piruExportVersion: Int
    /// The app version that produced the file, e.g. "Piru 1.4 (212)".
    var appVersion: String
    var exportedAt: Int64
    var sessions: [PiruSessionData]
    /// Doses not assigned to any session (defensive; normally empty).
    var orphanDoses: [PiruDoseData]
    var dailyDoseItems: [PiruDailyDoseData]
    /// Colors the user picked. A substance on its class color is absent: the
    /// importing device generates the same color for it.
    var substanceColors: [PiruColorData]
    var favorites: [PiruFavoriteData]
    var customSubstances: [PiruCustomSubstanceData]
    /// Optional for back-compat: files written before inventory tracking omit
    /// the key, which decodes to `nil` (treated as empty). Mirrors the
    /// `id`/`saltForm` optional-on-decode pattern the dose data uses.
    var inventory: [PiruInventoryData]?
    /// Optional for the same back-compat reason: absent from older files,
    /// which leaves the importing install's rows of that kind untouched.
    var labMeasurements: [PiruLabMeasurementData]?
    var diaryPages: [PiruDiaryPageData]?
    var appointments: [PiruAppointmentData]?
    var customUnits: [PiruCustomUnitData]?
    var drinkPresets: [PiruDrinkPresetData]?
    var quickLogDoses: [PiruQuickLogDoseData]?
    var routineOccurrences: [PiruRoutineOccurrenceData]?
    var profile: PiruProfileData?
    var notificationPreferences: PiruNotificationPreferencesData?
    /// App preferences kept outside the store — see ``ExportedSettings``.
    var settings: PiruSettingsData?
    /// In a backup made with more than one profile: who they are, and every
    /// journal but the owner's, whose journal is this file's own top level
    /// (so a build without profiles restores the owner's). See
    /// ``PiruProfilesSection``.
    var profiles: PiruProfilesSection?
    /// The journal's public links, in a sealed backup alone
    /// (``DataExportImport/publishedShareRecords(in:)``). Each holds the key that opens its link
    /// and the token that manages it, so no file written in the clear carries the section.
    var publishedShares: [PiruPublishedShareData]?
}

extension PiruFile {
    /// Every section defaults to empty when its key is absent, so a file from a
    /// build that had no favorites, custom substances, or inventory yet, or one
    /// trimmed by hand, still imports what it does carry. The version stays
    /// required: without it the file is not a Piru export.
    nonisolated init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        piruExportVersion = try c.decode(Int.self, forKey: .piruExportVersion)
        appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion) ?? "?"
        exportedAt = try c.decodeIfPresent(Int64.self, forKey: .exportedAt) ?? 0
        sessions = try c.decodeIfPresent([PiruSessionData].self, forKey: .sessions) ?? []
        orphanDoses = try c.decodeIfPresent([PiruDoseData].self, forKey: .orphanDoses) ?? []
        dailyDoseItems = try c.decodeIfPresent([PiruDailyDoseData].self, forKey: .dailyDoseItems) ?? []
        substanceColors = try c.decodeIfPresent([PiruColorData].self, forKey: .substanceColors) ?? []
        favorites = try c.decodeIfPresent([PiruFavoriteData].self, forKey: .favorites) ?? []
        customSubstances = try c.decodeIfPresent([PiruCustomSubstanceData].self, forKey: .customSubstances) ?? []
        inventory = try c.decodeIfPresent([PiruInventoryData].self, forKey: .inventory)
        labMeasurements = try c.decodeIfPresent([PiruLabMeasurementData].self, forKey: .labMeasurements)
        diaryPages = try c.decodeIfPresent([PiruDiaryPageData].self, forKey: .diaryPages)
        appointments = try c.decodeIfPresent([PiruAppointmentData].self, forKey: .appointments)
        customUnits = try c.decodeIfPresent([PiruCustomUnitData].self, forKey: .customUnits)
        drinkPresets = try c.decodeIfPresent([PiruDrinkPresetData].self, forKey: .drinkPresets)
        quickLogDoses = try c.decodeIfPresent([PiruQuickLogDoseData].self, forKey: .quickLogDoses)
        routineOccurrences = try c.decodeIfPresent([PiruRoutineOccurrenceData].self, forKey: .routineOccurrences)
        profile = try c.decodeIfPresent(PiruProfileData.self, forKey: .profile)
        notificationPreferences = try c.decodeIfPresent(PiruNotificationPreferencesData.self, forKey: .notificationPreferences)
        settings = try c.decodeIfPresent(PiruSettingsData.self, forKey: .settings)
        profiles = try c.decodeIfPresent(PiruProfilesSection.self, forKey: .profiles)
        publishedShares = try c.decodeIfPresent([PiruPublishedShareData].self, forKey: .publishedShares)
    }
}

nonisolated struct PiruSessionData: Codable {
    var id: UUID
    var startDate: Int64
    var title: String?
    var note: String?
    var doses: [PiruDoseData]
    /// Timestamped notes. Optional on decode so files written before session
    /// notes still import (they decode as `nil`, treated as none).
    var notes: [PiruSessionNoteData]?
    /// Check-in cadence (see ``Session/checkInIntervalMinutes``); optional for
    /// the same back-compat reason.
    var checkInIntervalMinutes: Double?
    /// Custom check-in times (``Session/checkInOffsetMinutes``) and whether the
    /// check-in offer was already shown; optional for the same reason.
    var checkInOffsetMinutes: [Int]?
    var checkInOffered: Bool?
    /// Whether the times follow the doses (``Session/checkInFollowsDoses``);
    /// optional for the same reason.
    var checkInFollowsDoses: Bool?
    /// The shared experience this session is part of across profiles
    /// (``Session/sharedExperienceID``); absent for a session only this
    /// profile had, and in files written before profiles.
    var sharedExperienceID: UUID?
    /// The linked people the session is shared with (``Session/audiencePeople``),
    /// by pairing id; absent when it is shared with nobody.
    var audience: [UUID]?
}

/// Wire shape of one ``SessionNote``. `kind` is the raw `SessionNote.Kind`;
/// `descriptors` are SubFxOnEx concept ids exactly as stored.
nonisolated struct PiruSessionNoteData: Codable {
    var id: UUID
    var timestamp: Int64
    var text: String
    var shulgin: Int?
    var mood: Int?
    var energy: Int?
    var social: Int?
    var worked: Int?
    var descriptors: [String]
    var heartRate: Double?
    var kind: String

    init(_ note: SessionNote) {
        id = note.id
        timestamp = note.timestamp.msSince1970
        text = note.text
        shulgin = note.shulgin
        mood = note.mood
        energy = note.energy
        social = note.social
        worked = note.worked
        descriptors = note.descriptors
        heartRate = note.heartRate
        kind = note.kindRaw
    }
}

nonisolated struct PiruDoseData: Codable {
    /// The dose's stable ``DoseEntry/id``. Always emitted on export; optional
    /// on decode so files written before schema V4 still import (those doses
    /// get fresh UUIDs). Not the dedup key — that stays content-based
    /// (see ``DataExportImport/doseDedupKey``).
    var id: UUID?
    var substance: String
    var amount: Double
    var unit: String
    var route: RouteOfAdministration
    /// The salt/ester form logged (Magnesium Glycinate, Lithium Orotate…).
    /// Optional on both encode and decode — omitted for the vast majority of
    /// doses, and absent from files written before salt-form support, which
    /// import with `saltForm == nil` unchanged.
    var saltForm: String?
    /// PSID identity + the user's product word, carried so a backup→restore keeps
    /// a Concerta dose Concerta. All optional on both sides: omitted for a plain
    /// dose, and absent from files written before PSID (which import unresolved and
    /// self-heal via the launch backfill). `productName` especially must ride
    /// along — the backfill can recover the facets from the canonical name but not
    /// the brand word, which is gone once `substance` is canonical.
    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var productName: String?
    var displayNameSnapshot: String?
    var timestamp: Int64
    /// ``DoseEntry/endTime`` in epoch milliseconds, for a dose consumed over a
    /// span. Optional on both sides: omitted for point-in-time doses and absent
    /// from older files.
    var endTime: Int64?
    /// ``DoseEntry/timeZoneIdentifier``: the zone the dose was logged in.
    /// Optional on both sides: omitted when unknown, absent from older files,
    /// which import with no zone and read on the current one.
    var timeZone: String?
    /// ``DoseEntry/medSlotMinutes``: the med reminder slot the dose was
    /// checked off for. Omitted for every other dose and absent from older files.
    var medSlotMinutes: Int?
    var notes: String?
    var tags: [String]
    var isBackgroundMed: Bool
    var locationName: String?
    var latitude: Double?
    var longitude: Double?
    /// The dose's amount qualifiers. Always emitted; optional on decode so files
    /// written before either flag existed import with both `false`.
    var isApproximate: Bool?
    var isUnknownDose: Bool?
    /// ``DoseEntry/isExcludedFromInventory``: keeps the dose out of tracked
    /// stock. Optional on decode so older files import as `false`.
    var isExcludedFromInventory: Bool?
    /// ``DoseEntry/amountDeviation``: the ± on an estimated amount. Optional on
    /// both sides: omitted for a dose without one, absent from older files.
    var amountDeviation: Double?
    /// ``RelativeAmount`` raw value of an unmeasured dose. Optional on both
    /// sides: omitted for a dose without one, absent from older files.
    var relativeAmount: Int?
    /// The grapefruit flag and a by-volume drink's detail. Optional on both
    /// sides: omitted for an ordinary dose, absent from older files.
    var hadGrapefruit: Bool?
    /// ``MealState`` raw value; absent when no meal was recorded.
    var meal: String?
    var volumeML: Double?
    var abv: Double?
    var drinkName: String?
    /// The combination product the dose was logged as part of. Optional on
    /// both sides: omitted for a dose logged on its own, absent from older files.
    var combinationName: String?
    /// ``InjectionSite/rawValue`` (`"thigh.left"`); absent when no site was
    /// recorded and from older files.
    var injectionSite: String?
}

nonisolated struct PiruDailyDoseData: Codable {
    var substance: String
    var amount: Double
    var unit: String
    var route: RouteOfAdministration
    var sortOrder: Int
    var category: String
    var isBackgroundMed: Bool
    var frequencyRaw: String
    var frequencyDays: [Int]
    var startDate: Int64
    /// PSID identity and the reminder model. Optional on decode, so an older
    /// file imports with the model's defaults.
    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    var productName: String?
    var reminderTimesMinutes: [Int]?
    var remind: Bool?
    var useAlarm: Bool?
    /// `nil` follows the global Ask Again default; `[]` opts out.
    var askAgainOverrideMinutes: [Int]?
    var isQuiet: Bool?
    var isAsNeeded: Bool?
    var maxPerDay: Int?
    /// Daily-window bounds and pre-cutoff reminder lead time (minutes). Optional
    /// on decode so older files import with `nil`.
    var windowStartMinutes: Int?
    var cutoffMinutes: Int?
    var preCutoffReminderMinutes: Int?
    /// Hourly interval cadence and shift-from-last-dose behavior. Optional on
    /// decode so older files import with `nil` / `false`.
    var intervalHours: Int?
    var shiftsFromLastDose: Bool?
    /// The N of an every-N-days schedule. Optional on decode, so an older
    /// file imports with the model's default.
    var frequencyIntervalDays: Int?
}

/// One picked color. Format 2 writes `p3`; format 1 files carry `hexColor`, an
/// sRGB hex, for every substance the exporting device had met.
nonisolated struct PiruColorData: Codable {
    var substance: String
    var p3: P3Color?
    var hexColor: String?
    /// Which life of this color's key it is, so a restore keeps the sync id
    /// derived from it. Optional on decode, so an older file imports at 0.
    var syncGeneration: Int?

    var tint: P3Color? {
        p3 ?? hexColor.map(LegacyColorImport.p3(fromSRGBHex:))
    }
}

nonisolated struct PiruFavoriteData: Codable {
    var substance: String
    var createdAt: Int64
    /// Position and PSID identity; optional on decode for older files.
    var sortOrder: Int?
    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    var productName: String?
    /// Which life of this favorite's key it is, so a restore keeps the sync id
    /// derived from it. Optional on decode, so an older file imports at 0.
    var syncGeneration: Int?
}

/// Everything needed to reconstruct an inventory item's stock. `currentQuantity`
/// and `lowStockNotified` are intentionally omitted — both are derived/transient
/// and rebuilt by `recomputeAll` after import. `trackingStart` is preserved so
/// the dose-consumption window matches the source device exactly.
nonisolated struct PiruInventoryData: Codable {
    /// Stable id and manual list position; optional on decode, so an older
    /// file's item gets a fresh id at position 0.
    var id: UUID?
    var sortOrder: Int?
    var substance: String
    var saltForm: String?
    /// The item's isomer, product, and form-title snapshot; absent from a file
    /// written before inventory items could name a form, which is a plain item.
    var isomer: String?
    var productName: String?
    var displayNameSnapshot: String?
    var unit: String
    var trackingStart: Int64
    var lowStockThreshold: Double?
    var baselineQuantity: Double?
    var doseSize: Double?
    var unitStrengthMG: Double?
    var packSize: Double?
    var createdAt: Int64
    var manualEvents: [PiruManualEventData]
    /// The other profiles that draw from this item; absent when it is shared
    /// with nobody, and in files written before profiles.
    var sharedWith: [UUID]?
}

nonisolated struct PiruManualEventData: Codable {
    var id: UUID
    var kind: String
    var amount: Double
    var date: Int64
    var note: String?
    var setsBaseline: Bool
}

// MARK: - Imported Number Rules

/// What a number in a file must be before it is stored, for the fields whose
/// readers add to it with no check of their own.
extension DataExportImport {
    /// A reminder slot in minutes from midnight; `nil` for a minute no day
    /// has. The schedule, the slot matching and the notification requests all
    /// add to a slot.
    nonisolated static func importedSlot(_ minutes: Int) -> Int? {
        (0 ..< 1_440).contains(minutes) ? minutes : nil
    }

    /// An Ask Again cadence, keeping the re-asks within a day of their
    /// reminder: each is added to the reminder's slot.
    nonisolated static func importedCadence(_ minutes: [Int]) -> [Int] {
        minutes.filter { (0 ... 1_440).contains($0) }
    }

    /// A list position, at most a million so the next row's `max + 1` cannot
    /// overflow.
    nonisolated static func importedPosition(_ sortOrder: Int?) -> Int {
        min(sortOrder ?? 0, 1_000_000)
    }
}

// MARK: - Piru Native Export / Import

extension DataExportImport {
    private nonisolated static var appVersionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Piru \(version) (\(build))"
    }

    @MainActor
    static func makePiruFile(
        context: ModelContext,
        customStore: CustomSubstanceStore,
        settings: SettingsScope,
    ) throws -> PiruFile {
        try makePiruFile(context: context, stores: ExportStoresSnapshot(customStore: customStore, settings: settings))
    }

    /// Builds the file from `context` and the out-of-store values already read
    /// into `stores`. Runs on whatever isolation owns `context`, so a
    /// background context gathers the graph off the main actor.
    nonisolated static func makePiruFile(context: ModelContext, stores: ExportStoresSnapshot) throws -> PiruFile {
        let sessions = try context.fetch(FetchDescriptor<Session>(sortBy: [SortDescriptor(\.startDate)]))
        let allEntries = try context.fetch(FetchDescriptor<DoseEntry>())
        let dailyDoses = try context.fetch(FetchDescriptor<DailyDoseItem>())
        let colors = try context.fetch(FetchDescriptor<SubstanceColor>())
        let favorites = try context.fetch(FetchDescriptor<FavoriteSubstance>())
        let inventoryItems = try context.fetch(FetchDescriptor<InventoryItem>())

        func doseData(_ e: DoseEntry) -> PiruDoseData {
            PiruDoseData(
                id: e.id,
                substance: e.substance, amount: e.amount, unit: e.unit, route: e.route,
                saltForm: e.saltForm,
                substanceUID: e.substanceUID, isomer: e.isomer, releaseForm: e.releaseForm,
                productName: e.productName, displayNameSnapshot: e.displayNameSnapshot,
                timestamp: e.timestamp.msSince1970,
                endTime: e.endTime.flatMap { $0 > e.timestamp ? $0.msSince1970 : nil },
                timeZone: e.timeZoneIdentifier, medSlotMinutes: e.medSlotMinutes,
                notes: e.notes, tags: e.tags,
                isBackgroundMed: e.isBackgroundMed,
                locationName: e.locationName, latitude: e.latitude, longitude: e.longitude,
                isApproximate: e.isApproximate, isUnknownDose: e.isUnknownDose,
                isExcludedFromInventory: e.isExcludedFromInventory,
                amountDeviation: e.amountDeviation, relativeAmount: e.relativeAmount?.rawValue,
                hadGrapefruit: e.hadGrapefruit, meal: e.mealRaw,
                volumeML: e.volumeML, abv: e.abv, drinkName: e.drinkName,
                combinationName: e.combinationName, injectionSite: e.injectionSiteRaw,
            )
        }

        // Every dose and note is read once and grouped by session here: each session's own
        // relationship read is another fetch. Ordered as `orderedDoses` and `orderedNotes`.
        let dosesBySession = Dictionary(grouping: allEntries.filter { !$0.isGone }) { $0.session?.persistentModelID }
        let notesBySession = try Dictionary(grouping: context.fetch(FetchDescriptor<SessionNote>()).filter { !$0.isGone }) {
            $0.session?.persistentModelID
        }
        let sessionData = sessions.map { session in
            PiruSessionData(
                id: session.id, startDate: session.startDate.msSince1970,
                title: session.title, note: session.note,
                doses: (dosesBySession[session.persistentModelID] ?? []).sorted { $0.timestamp < $1.timestamp }.map(doseData),
                notes: (notesBySession[session.persistentModelID] ?? []).sorted { $0.timestamp < $1.timestamp }
                    .map(PiruSessionNoteData.init),
                checkInIntervalMinutes: session.checkInIntervalMinutes,
                checkInOffsetMinutes: session.checkInOffsetMinutes,
                checkInOffered: session.checkInOffered,
                checkInFollowsDoses: session.checkInFollowsDoses,
                sharedExperienceID: session.sharedExperienceID,
                audience: session.audiencePeople.isEmpty ? nil : session.audiencePeople.sorted { $0.uuidString < $1.uuidString },
            )
        }
        let orphans = allEntries
            .filter { $0.session == nil }
            .sorted { $0.timestamp < $1.timestamp }
            .map(doseData)

        let daily = dailyDoses.map { item in
            PiruDailyDoseData(
                substance: item.substance, amount: item.amount, unit: item.unit, route: item.route,
                sortOrder: item.sortOrder, category: item.category, isBackgroundMed: item.isBackgroundMed,
                frequencyRaw: item.frequencyRaw, frequencyDays: item.frequencyDays,
                startDate: item.startDate.msSince1970,
                substanceUID: item.substanceUID, isomer: item.isomer, releaseForm: item.releaseForm,
                saltForm: item.saltForm, productName: item.productName,
                reminderTimesMinutes: item.reminderTimesMinutes, remind: item.remind,
                useAlarm: item.useAlarm,
                askAgainOverrideMinutes: item.askAgainOverrideMinutes,
                isQuiet: item.isQuiet, isAsNeeded: item.isAsNeeded, maxPerDay: item.maxPerDay,
                windowStartMinutes: item.windowStartMinutes,
                cutoffMinutes: item.cutoffMinutes,
                preCutoffReminderMinutes: item.preCutoffReminderMinutes,
                intervalHours: item.intervalHours,
                shiftsFromLastDose: item.shiftsFromLastDose,
                frequencyIntervalDays: item.frequencyIntervalDays,
            )
        }
        let records = try makeNativeRecords(context: context)

        return PiruFile(
            piruExportVersion: DataExportImport.piruExportVersion,
            appVersion: appVersionString,
            exportedAt: Date.now.msSince1970,
            sessions: sessionData,
            orphanDoses: orphans,
            dailyDoseItems: daily,
            substanceColors: colors
                .filter { !$0.usesDefault || $0.isLegacy }
                .map { PiruColorData(substance: $0.substance, p3: $0.tint, syncGeneration: $0.syncGeneration) },
            favorites: favorites.map {
                PiruFavoriteData(
                    substance: $0.substance, createdAt: $0.createdAt.msSince1970, sortOrder: $0.sortOrder,
                    substanceUID: $0.substanceUID, isomer: $0.isomer, releaseForm: $0.releaseForm,
                    saltForm: $0.saltForm, productName: $0.productName, syncGeneration: $0.syncGeneration,
                )
            },
            customSubstances: stores.customSubstances,
            inventory: inventoryItems.map { item in
                PiruInventoryData(
                    id: item.id,
                    sortOrder: item.sortOrder,
                    substance: item.substance,
                    saltForm: item.saltForm,
                    isomer: item.isomer,
                    productName: item.productName,
                    displayNameSnapshot: item.displayNameSnapshot,
                    unit: item.unit,
                    trackingStart: item.trackingStart.msSince1970,
                    lowStockThreshold: item.lowStockThreshold,
                    baselineQuantity: item.baselineQuantity,
                    doseSize: item.doseSize,
                    unitStrengthMG: item.unitStrengthMG,
                    packSize: item.packSize,
                    createdAt: item.createdAt.msSince1970,
                    manualEvents: item.manualEvents.map { event in
                        PiruManualEventData(
                            id: event.id,
                            kind: event.kind.rawValue,
                            amount: event.amount,
                            date: event.date.msSince1970,
                            note: event.note,
                            setsBaseline: event.setsBaseline,
                        )
                    },
                    sharedWith: item.sharedWith.isEmpty ? nil : item.sharedWith,
                )
            },
            labMeasurements: records.labMeasurements,
            diaryPages: records.diaryPages,
            appointments: records.appointments,
            customUnits: records.customUnits,
            drinkPresets: records.drinkPresets,
            quickLogDoses: records.quickLogDoses,
            routineOccurrences: records.routineOccurrences,
            profile: records.profile,
            notificationPreferences: records.notificationPreferences,
            settings: stores.settings,
        )
    }

    /// Merge exported notes into `session`, keyed by note id so a re-import is
    /// idempotent. A session that had no `.summary` note but carries a summary
    /// text gets one from ``SessionNoteService/ensureSummaryNote(for:)``.
    @MainActor
    @discardableResult
    static func importNotes(_ notes: [PiruSessionNoteData], into session: Session, context: ModelContext) -> Int {
        var existing = Set((session.notes ?? []).map(\.id))
        var inserted = 0
        for data in notes where !existing.contains(data.id) {
            existing.insert(data.id)
            inserted += 1
            context.insert(SessionNote(
                id: data.id,
                timestamp: Date(ms: data.timestamp),
                text: data.text,
                shulgin: data.shulgin, mood: data.mood, energy: data.energy,
                social: data.social, worked: data.worked,
                descriptors: data.descriptors, heartRate: data.heartRate,
                kind: SessionNote.Kind(rawValue: data.kind) ?? .observation,
                session: session,
            ))
        }
        SessionNoteService.ensureSummaryNote(for: session)
        return inserted
    }

    /// Restores every store section of a Piru-native file and returns its
    /// settings section plus structured import counts.
    /// Store rows always merge: a replace runs this against a store it has
    /// just emptied, so the merge restores exactly. Public links are taken
    /// only under `links` (``importNativeRecords(_:context:links:)``).
    @MainActor
    static func importPiruNative(
        data: Data,
        context: ModelContext,
        customStore: CustomSubstanceStore,
        links: PublicShareRestorePolicy? = nil,
    ) throws -> (settings: PiruSettingsData?, summary: ImportSummary) {
        let file = try JSONDecoder().decode(PiruFile.self, from: data)
        var summary = ImportSummary()
        summary.customSubstancesImported = importCustomSubstances(file.customSubstances, into: customStore)

        // Dedup doses by content against what's already stored and within the
        // file, so a re-import (or merge) stays idempotent.
        let existingDoses = (try? context.fetch(FetchDescriptor<DoseEntry>())) ?? []
        var doseIndex = ImportedDoseIndex(existingDoses)
        // Stable-id bookkeeping, seeded with the store's ids: an imported dose
        // keeps its exported id (so references like ramp-down keys survive a
        // wipe-and-restore) unless that id is already taken — a merge where the
        // dose's content was edited on one side — in which case the fresh UUID
        // from the initializer stands. Pre-V4 files carry no ids at all and get
        // fresh UUIDs throughout.
        var seenIDs = Set(existingDoses.map(\.id))

        func makeDose(_ d: PiruDoseData) -> DoseEntry? {
            let timestamp = Date(ms: d.timestamp)
            let key = doseDedupKey(
                substance: d.substance, timestamp: timestamp, amount: d.isUnknownDose == true ? nil : d.amount, unit: d.unit, route: d.route,
            )
            guard case .new = doseIndex.claim(key) else {
                summary.duplicatesSkipped += 1
                return nil
            }
            let entry = DoseEntry(
                substance: d.substance, amount: d.amount, unit: d.unit, route: d.route,
                saltForm: d.saltForm,
                isomer: d.isomer, releaseForm: d.releaseForm, productName: d.productName,
                substanceUID: d.substanceUID, displayNameSnapshot: d.displayNameSnapshot,
                timestamp: timestamp, endTime: d.endTime.map(Date.init(ms:)),
                timeZoneIdentifier: d.timeZone, medSlotMinutes: d.medSlotMinutes, notes: d.notes, tags: d.tags, isBackgroundMed: d.isBackgroundMed,
                locationName: d.locationName, latitude: d.latitude, longitude: d.longitude,
                hadGrapefruit: d.hadGrapefruit,
                meal: d.meal.flatMap(MealState.init(rawValue:)),
                isApproximate: d.isApproximate ?? false, amountDeviation: d.amountDeviation,
                isUnknownDose: d.isUnknownDose ?? false,
                isExcludedFromInventory: d.isExcludedFromInventory ?? false,
                relativeAmount: d.relativeAmount.flatMap(RelativeAmount.init(rawValue:)),
                volumeML: d.volumeML, abv: d.abv, drinkName: d.drinkName,
                combinationName: d.combinationName,
                injectionSite: d.injectionSite.flatMap(InjectionSite.init(rawValue:)),
            )
            if let id = d.id, seenIDs.insert(id).inserted {
                entry.id = id
            } else {
                seenIDs.insert(entry.id)
            }
            context.insert(entry)
            summary.recordDose(substance: d.substance, timestamp: timestamp)
            return entry
        }

        // Recreate sessions with their original id/title/note; reuse an existing
        // session row if one already carries that id (merge-safe). On a reused
        // row the file fills only what this install left empty, so an edit made
        // here survives a merge.
        let existingSessions = (try? context.fetch(FetchDescriptor<Session>())) ?? []
        var sessionsByID = Dictionary(existingSessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for sessionData in file.sessions {
            let doses = sessionData.doses.compactMap(makeDose)
            let session: Session
            let heldHere = sessionsByID[sessionData.id] != nil
            if let existing = sessionsByID[sessionData.id] {
                session = existing
                if session.title == nil { session.title = sessionData.title }
                if session.note == nil { session.note = sessionData.note }
            } else {
                session = Session(
                    id: sessionData.id,
                    startDate: Date(ms: sessionData.startDate),
                    title: sessionData.title,
                    note: sessionData.note,
                )
                context.insert(session)
                sessionsByID[sessionData.id] = session
            }
            for dose in doses {
                dose.session = session
            }
            session.refreshDoseBounds()
            summary.notesImported += importNotes(sessionData.notes ?? [], into: session, context: context)
            if session.checkInIntervalMinutes == nil {
                session.checkInIntervalMinutes = sessionData.checkInIntervalMinutes
                session.checkInFollowsDoses = sessionData.checkInFollowsDoses ?? false
            }
            if session.checkInOffsetMinutes.isEmpty, let offsets = sessionData.checkInOffsetMinutes, !offsets.isEmpty {
                session.checkInOffsetMinutes = offsets
            }
            if sessionData.checkInOffered == true { session.checkInOffered = true }
            if session.sharedExperienceID == nil {
                session.sharedExperienceID = sessionData.sharedExperienceID
            }
            // A file never widens who sees a session this install already holds: its audience is
            // the one chosen here. Only a session the file brings comes with the file's audience.
            if !heldHere {
                for person in sessionData.audience ?? [] {
                    session.addToAudience(person)
                }
            }
        }

        // Session-less doses (defensive) are left unassigned; importJSON's
        // clustering pass groups them afterwards.
        for orphan in file.orphanDoses {
            _ = makeDose(orphan)
        }

        // Colors — skip substances that already have one.
        var importedColors = Set(((try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []).map { $0.substance.lowercased() })
        for color in file.substanceColors {
            guard let tint = color.tint, importedColors.insert(color.substance.lowercased()).inserted else { continue }
            let record = SubstanceColor(substance: color.substance, tint: tint, usesDefault: false)
            if let generation = color.syncGeneration { record.syncGeneration = generation }
            context.insert(record)
        }

        // Favorites — dedup by substance.
        let existingFavs = Set(((try? context.fetch(FetchDescriptor<FavoriteSubstance>())) ?? []).map { $0.substance.lowercased() })
        for fav in file.favorites where !existingFavs.contains(fav.substance.lowercased()) {
            let favorite = FavoriteSubstance(
                substance: fav.substance, sortOrder: importedPosition(fav.sortOrder),
                substanceUID: fav.substanceUID, isomer: fav.isomer, releaseForm: fav.releaseForm,
                saltForm: fav.saltForm, productName: fav.productName,
            )
            favorite.createdAt = Date(ms: fav.createdAt)
            if let generation = fav.syncGeneration { favorite.syncGeneration = generation }
            context.insert(favorite)
        }

        // Daily-dose items — dedup by substance, restoring the full schedule.
        let existingDailyNames = Set(((try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []).map { $0.substance.lowercased() })
        for item in file.dailyDoseItems where !existingDailyNames.contains(item.substance.lowercased()) {
            let med = DailyDoseItem(
                substance: item.substance, amount: item.amount, unit: item.unit, route: item.route,
                sortOrder: item.sortOrder, category: item.category,
                frequency: DoseFrequency(rawValue: item.frequencyRaw) ?? .daily,
                frequencyDays: item.frequencyDays,
                frequencyIntervalDays: item.frequencyIntervalDays ?? DoseFrequency.defaultIntervalDays,
                startDate: Date(ms: item.startDate),
                isBackgroundMed: item.isBackgroundMed,
                substanceUID: item.substanceUID, isomer: item.isomer, releaseForm: item.releaseForm,
                saltForm: item.saltForm, productName: item.productName,
                reminderTimesMinutes: (item.reminderTimesMinutes ?? []).compactMap(importedSlot), remind: item.remind ?? true,
                useAlarm: item.useAlarm ?? false,
                isQuiet: item.isQuiet ?? item.isBackgroundMed, isAsNeeded: item.isAsNeeded ?? false, maxPerDay: item.maxPerDay,
                windowStartMinutes: item.windowStartMinutes.flatMap(importedSlot),
                cutoffMinutes: item.cutoffMinutes.flatMap(importedSlot),
                preCutoffReminderMinutes: item.preCutoffReminderMinutes.flatMap { (0 ... 1_440).contains($0) ? $0 : nil },
                intervalHours: item.intervalHours.flatMap { (1 ... 168).contains($0) ? $0 : nil },
                shiftsFromLastDose: item.shiftsFromLastDose ?? false,
            )
            med.askAgainOverrideMinutes = item.askAgainOverrideMinutes.map(importedCadence)
            context.insert(med)
            summary.dailyMedsImported += 1
        }

        // Inventory — merge by substance identity + salt + form (the same key
        // `InventoryService.find` uses, so an alias and its canonical name are
        // one item): union manual events by id so a re-import is idempotent,
        // keep the earliest trackingStart, and fill any missing scalar
        // settings. Rows inserted here join the match set, so a file that
        // carries two rows for one identity still lands as one item. Then
        // recompute caches now that doses and inventory are both in —
        // silently, so a restore doesn't fire a low-stock alert per item.
        if let importedInventory = file.inventory, !importedInventory.isEmpty {
            var existingItems = (try? context.fetch(FetchDescriptor<InventoryItem>())) ?? []
            var takenIDs = Set(existingItems.map(\.id))
            for inv in importedInventory {
                let importedEvents = inv.manualEvents.map { event in
                    ManualEvent(
                        id: event.id,
                        kind: ManualEvent.Kind(rawValue: event.kind) ?? .restock,
                        amount: event.amount,
                        date: Date(ms: event.date),
                        note: event.note,
                        setsBaseline: event.setsBaseline,
                    )
                }
                if let item = InventoryService.find(
                    substance: inv.substance, saltForm: inv.saltForm,
                    isomer: inv.isomer, productName: inv.productName,
                    unit: inv.unit, unitStrengthMG: inv.unitStrengthMG,
                    among: existingItems,
                ) {
                    var byID = Dictionary(item.manualEvents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    for event in importedEvents where byID[event.id] == nil {
                        byID[event.id] = event
                    }
                    item.manualEvents = byID.values.sorted { $0.date < $1.date }
                    let importedStart = Date(ms: inv.trackingStart)
                    if importedStart < item.trackingStart { item.trackingStart = importedStart }
                    if item.lowStockThreshold == nil { item.lowStockThreshold = inv.lowStockThreshold }
                    if item.baselineQuantity == nil { item.baselineQuantity = inv.baselineQuantity }
                    if item.doseSize == nil { item.doseSize = inv.doseSize }
                    if item.unitStrengthMG == nil, item.unit == inv.unit { item.unitStrengthMG = inv.unitStrengthMG }
                    if item.packSize == nil, item.unit == inv.unit { item.packSize = inv.packSize }
                    if let sharedWith = inv.sharedWith { item.sharedWith += sharedWith }
                } else {
                    let id = inv.id.flatMap { takenIDs.contains($0) ? nil : $0 } ?? UUID()
                    takenIDs.insert(id)
                    let item = InventoryItem(
                        id: id,
                        substance: inv.substance,
                        saltForm: inv.saltForm,
                        isomer: inv.isomer,
                        productName: inv.productName,
                        displayNameSnapshot: inv.displayNameSnapshot,
                        unit: inv.unit,
                        trackingStart: Date(ms: inv.trackingStart),
                        lowStockThreshold: inv.lowStockThreshold,
                        baselineQuantity: inv.baselineQuantity,
                        doseSize: inv.doseSize,
                        unitStrengthMG: inv.unitStrengthMG,
                        packSize: inv.packSize,
                        manualEvents: importedEvents,
                        createdAt: Date(ms: inv.createdAt),
                        sortOrder: importedPosition(inv.sortOrder),
                    )
                    item.sharedWith = inv.sharedWith ?? []
                    context.insert(item)
                    existingItems.append(item)
                }
            }
        }
        InventoryService.recomputeAll(in: context, notify: false)

        try importNativeRecords(file, context: context, links: links)
        return (file.settings, summary)
    }
}
