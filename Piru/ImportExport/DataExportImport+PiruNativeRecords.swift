import Foundation
import os
import SwiftData

// MARK: - Wire types

/// One serum lab result (``LabMeasurement``). Keyed by `id` on import.
nonisolated struct PiruLabMeasurementData: Codable {
    var id: UUID
    var date: Int64
    var analyteKey: String
    var value: Double
    var inputUnit: String
    var esterID: String?
    var excludedFromCalibration: Bool
    var note: String?
    var createdAt: Int64
}

/// One day of the Diary (``DiaryPage``). Keyed by its day on import.
nonisolated struct PiruDiaryPageData: Codable {
    var day: String
    var writtenAt: Int64
    var starting: Int?
    var focus: Int?
    var energy: Int?
    var mood: Int?
    var appetite: Int?
    var sleep: Int?
    var note: String?
    var routineReviewed: Bool?
    var syncGeneration: Int?
}

/// One appointment and its questions (``Appointment``). Keyed by `id` on import.
nonisolated struct PiruAppointmentData: Codable {
    var id: UUID
    var date: Int64
    var who: String?
    var questions: [String]?
    var createdAt: Int64
}

/// One public link (``PublishedShare``), in a sealed backup alone. Keyed by `id` and by
/// `shareID` on import.
nonisolated struct PiruPublishedShareData: Codable {
    var id: UUID
    var sessionID: UUID
    var shareID: String
    var host: String
    var key: Data
    var manageToken: Data
    var state: String
    var createdAt: Int64
    var updatedAt: Int64
    var expiresAt: Int64?
    var timeMode: String
    var includeNotes: Bool
    var includeBackgroundMeds: Bool
    var includeHeartRate: Bool
    var autoUpdateWhileLive: Bool
    var titleMode: String
    var customTitle: String?
    var contentDigest: Data?
    var shownSnapshot: Data?
}

/// One user-defined colloquial unit (``CustomUnitPreset``). Keyed by
/// substance + label on import.
nonisolated struct PiruCustomUnitData: Codable {
    var substanceName: String
    var label: String
    var amountPerUnit: Double
    var unit: String
    var sortOrder: Double
    var createdAt: Int64
}

/// One drink preset (``CustomDrinkPreset``). Keyed by substance + name on
/// import, so the curated seeds an install already made are not doubled.
nonisolated struct PiruDrinkPresetData: Codable {
    var name: String
    var emoji: String
    var strengthABV: Double
    var volumeML: Double?
    var substanceName: String
    var sortOrder: Double
    var createdAt: Int64
}

/// One curated quick-log chip (``QuickLogDose``). Keyed by ``QuickLogDose/key``
/// on import.
nonisolated struct PiruQuickLogDoseData: Codable {
    var substance: String
    var route: RouteOfAdministration
    var amount: Double
    var unit: String
    var sortOrder: Double
    var lastUsedAt: Int64
    var volumeML: Double?
    var abv: Double?
    var drinkName: String?
    var emoji: String?
    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    var productName: String?
}

/// One med-slot occurrence (``RoutineOccurrence``). Past days are history the
/// reconcile never re-derives — a Skip is a user choice, a miss is a record —
/// so every row travels. Keyed by routine, item identity, route, day and slot.
nonisolated struct PiruRoutineOccurrenceData: Codable {
    var routineName: String
    var substance: String
    var substanceUID: String?
    var route: String
    var dueDay: Int64
    var state: String
    var satisfyingEntryID: UUID?
    var slotMinutes: Int?
    /// Which life of this record's key it is, so a restore keeps the sync id
    /// derived from it. Optional on decode, so an older file imports at 0.
    var syncGeneration: Int?
}

/// The profile singleton (``UserProfileRecord``).
nonisolated struct PiruProfileData: Codable, Equatable {
    var disclosureTier: String
    var bodyWeightKg: Double?
    var weightSource: String
    var grapefruitLoggingEnabled: Bool
    var aldh2Deficient: Bool
    /// Optional on decode, so backups created before Medical Library mode import as `"standard"`.
    var libraryMode: String?
    /// Optional pharmacogenetic metabolizer statuses; absent in older backups.
    var cyp2d6Status: String?
    var cyp2c19Status: String?
    var cyp2c9Status: String?
    /// Usual bedtime in minutes from midnight (`0...1439`); absent in older backups.
    var bedtimeMinutes: Int?
    /// Usual wake time in minutes from midnight (`0...1439`); absent in older backups.
    var wakeMinutes: Int?
    /// Sleep-schedule provenance wire value (`"estimated"`, `"manual"`, `"healthKit"`); absent in older backups.
    var sleepScheduleSource: String?
    /// Which life of this record's key it is, so a restore keeps the sync id
    /// derived from it. Optional on decode, so an older file imports at 0.
    var syncGeneration: Int?
}

/// The notification-preferences singleton (``NotificationPreferences``).
nonisolated struct PiruNotificationPreferencesData: Codable, Equatable {
    var masterEnabled: Bool
    var hydrationEnabled: Bool
    var sleepEnabled: Bool
    var phaseEnabled: Bool
    var cumulativeEnabled: Bool
    var routineEnabled: Bool
    var routineFollowUpEnabled: Bool
    var inventoryEnabled: Bool
    var checkInEnabled: Bool
    var quietHoursEnabled: Bool
    var quietHoursStartMinutes: Int
    var quietHoursEndMinutes: Int
    var routineTimeSensitive: Bool
    var routineFollowUpTimeSensitive: Bool
    var cumulativeTimeSensitive: Bool
    /// `nil` when the cadence was never edited, so the importing install keeps
    /// reading the built-in default rather than a frozen copy of it.
    var askAgainDefaultMinutes: [Int]?
    /// Which life of this record's key it is, so a restore keeps the sync id
    /// derived from it. Optional on decode, so an older file imports at 0.
    var syncGeneration: Int?
}

// MARK: - Mapping

extension PiruProfileData {
    nonisolated init(_ record: UserProfileRecord) {
        disclosureTier = record.disclosureTierRaw
        bodyWeightKg = record.bodyWeightKg
        weightSource = record.weightSourceRaw
        grapefruitLoggingEnabled = record.grapefruitLoggingEnabled
        aldh2Deficient = record.aldh2Deficient
        libraryMode = record.libraryModeRaw
        cyp2d6Status = record.cyp2d6StatusRaw
        cyp2c19Status = record.cyp2c19StatusRaw
        cyp2c9Status = record.cyp2c9StatusRaw
        bedtimeMinutes = record.bedtimeMinutes
        wakeMinutes = record.wakeMinutes
        sleepScheduleSource = record.sleepScheduleSourceRaw
        syncGeneration = record.syncGeneration
    }

    func apply(to record: UserProfileRecord) {
        record.disclosureTierRaw = disclosureTier
        record.bodyWeightKg = bodyWeightKg
        record.weightSourceRaw = weightSource
        record.grapefruitLoggingEnabled = grapefruitLoggingEnabled
        record.aldh2Deficient = aldh2Deficient
        if let libraryMode { record.libraryModeRaw = libraryMode }
        record.cyp2d6StatusRaw = cyp2d6Status
        record.cyp2c19StatusRaw = cyp2c19Status
        record.cyp2c9StatusRaw = cyp2c9Status
        record.bedtimeMinutes = bedtimeMinutes.flatMap(DataExportImport.importedSlot)
        record.wakeMinutes = wakeMinutes.flatMap(DataExportImport.importedSlot)
        if let sleepScheduleSource { record.sleepScheduleSourceRaw = sleepScheduleSource }
        if let syncGeneration { record.syncGeneration = syncGeneration }
    }
}

extension PiruNotificationPreferencesData {
    nonisolated init(_ record: NotificationPreferences) {
        masterEnabled = record.masterEnabled
        hydrationEnabled = record.hydrationEnabled
        sleepEnabled = record.sleepEnabled
        phaseEnabled = record.phaseEnabled
        cumulativeEnabled = record.cumulativeEnabled
        routineEnabled = record.routineEnabled
        routineFollowUpEnabled = record.routineFollowUpEnabled
        inventoryEnabled = record.inventoryEnabled
        checkInEnabled = record.checkInEnabled
        quietHoursEnabled = record.quietHoursEnabled
        quietHoursStartMinutes = record.quietHoursStartMinutes
        quietHoursEndMinutes = record.quietHoursEndMinutes
        routineTimeSensitive = record.routineTimeSensitive
        routineFollowUpTimeSensitive = record.routineFollowUpTimeSensitive
        cumulativeTimeSensitive = record.cumulativeTimeSensitive
        askAgainDefaultMinutes = record.askAgainDefaultData.isEmpty ? nil : record.askAgainDefaultMinutes
        syncGeneration = record.syncGeneration
    }

    func apply(to record: NotificationPreferences) {
        record.masterEnabled = masterEnabled
        record.hydrationEnabled = hydrationEnabled
        record.sleepEnabled = sleepEnabled
        record.phaseEnabled = phaseEnabled
        record.cumulativeEnabled = cumulativeEnabled
        record.routineEnabled = routineEnabled
        record.routineFollowUpEnabled = routineFollowUpEnabled
        record.inventoryEnabled = inventoryEnabled
        record.checkInEnabled = checkInEnabled
        record.quietHoursEnabled = quietHoursEnabled
        record.quietHoursStartMinutes = quietHoursStartMinutes
        record.quietHoursEndMinutes = quietHoursEndMinutes
        record.routineTimeSensitive = routineTimeSensitive
        record.routineFollowUpTimeSensitive = routineFollowUpTimeSensitive
        record.cumulativeTimeSensitive = cumulativeTimeSensitive
        if let askAgainDefaultMinutes {
            record.askAgainDefaultMinutes = DataExportImport.importedCadence(askAgainDefaultMinutes)
        } else {
            record.askAgainDefaultData = Data()
        }
        if let syncGeneration { record.syncGeneration = syncGeneration }
    }
}

// MARK: - Export / import

extension DataExportImport {
    /// The per-record sections of ``PiruFile`` beyond the journal itself.
    nonisolated struct NativeRecords {
        var labMeasurements: [PiruLabMeasurementData]
        var diaryPages: [PiruDiaryPageData]
        var appointments: [PiruAppointmentData]
        var customUnits: [PiruCustomUnitData]
        var drinkPresets: [PiruDrinkPresetData]
        var quickLogDoses: [PiruQuickLogDoseData]
        var routineOccurrences: [PiruRoutineOccurrenceData]
        var profile: PiruProfileData?
        var notificationPreferences: PiruNotificationPreferencesData?
    }

    nonisolated static func makeNativeRecords(context: ModelContext) throws -> NativeRecords {
        let labs = try context.fetch(FetchDescriptor<LabMeasurement>(sortBy: [SortDescriptor(\.date)]))
        let units = try context.fetch(FetchDescriptor<CustomUnitPreset>(sortBy: [SortDescriptor(\.sortOrder)]))
        let drinks = try context.fetch(FetchDescriptor<CustomDrinkPreset>(sortBy: [SortDescriptor(\.sortOrder)]))
        let chips = try context.fetch(FetchDescriptor<QuickLogDose>(sortBy: [SortDescriptor(\.sortOrder)]))
        let occurrences = try context.fetch(FetchDescriptor<RoutineOccurrence>(sortBy: [SortDescriptor(\.dueDay)]))
        let profile = try context.fetch(FetchDescriptor<UserProfileRecord>()).first
        let notifications = try context.fetch(FetchDescriptor<NotificationPreferences>()).first

        let pages = try context.fetch(FetchDescriptor<DiaryPage>(sortBy: [SortDescriptor(\.dayKey)]))
        let appointments = try context.fetch(FetchDescriptor<Appointment>(sortBy: [SortDescriptor(\.date)]))

        return NativeRecords(
            labMeasurements: labs.map {
                PiruLabMeasurementData(
                    id: $0.id, date: $0.date.msSince1970, analyteKey: $0.analyteKey, value: $0.value,
                    inputUnit: $0.inputUnit, esterID: $0.esterID,
                    excludedFromCalibration: $0.excludedFromCalibration, note: $0.note,
                    createdAt: $0.createdAt.msSince1970,
                )
            },
            diaryPages: pages.map {
                PiruDiaryPageData(
                    day: $0.dayKey, writtenAt: $0.writtenAt.msSince1970, starting: $0.starting, focus: $0.focus,
                    energy: $0.energy, mood: $0.mood, appetite: $0.appetite, sleep: $0.sleep, note: $0.note,
                    routineReviewed: $0.routineReviewed, syncGeneration: $0.syncGeneration,
                )
            },
            appointments: appointments.map {
                PiruAppointmentData(
                    id: $0.id, date: $0.date.msSince1970, who: $0.who, questions: $0.questions,
                    createdAt: $0.createdAt.msSince1970,
                )
            },
            customUnits: units.map {
                PiruCustomUnitData(
                    substanceName: $0.substanceName, label: $0.label, amountPerUnit: $0.amountPerUnit,
                    unit: $0.unit, sortOrder: $0.sortOrder, createdAt: $0.createdAt.msSince1970,
                )
            },
            drinkPresets: drinks.map {
                PiruDrinkPresetData(
                    name: $0.name, emoji: $0.emoji, strengthABV: $0.strengthABV, volumeML: $0.volumeML,
                    substanceName: $0.substanceName, sortOrder: $0.sortOrder, createdAt: $0.createdAt.msSince1970,
                )
            },
            quickLogDoses: chips.map {
                PiruQuickLogDoseData(
                    substance: $0.substance, route: $0.route, amount: $0.amount, unit: $0.unit,
                    sortOrder: $0.sortOrder, lastUsedAt: $0.lastUsedAt.msSince1970,
                    volumeML: $0.volumeML, abv: $0.abv, drinkName: $0.drinkName, emoji: $0.emoji,
                    substanceUID: $0.substanceUID, isomer: $0.isomer, releaseForm: $0.releaseForm,
                    saltForm: $0.saltForm, productName: $0.productName,
                )
            },
            routineOccurrences: occurrences.map {
                PiruRoutineOccurrenceData(
                    routineName: $0.routineName, substance: $0.substance, substanceUID: $0.substanceUID,
                    route: $0.routeRaw, dueDay: $0.dueDay.msSince1970, state: $0.stateRaw,
                    satisfyingEntryID: $0.satisfyingEntryID, slotMinutes: $0.slotMinutes,
                    syncGeneration: $0.syncGeneration,
                )
            },
            profile: profile.map(PiruProfileData.init),
            notificationPreferences: notifications.map(PiruNotificationPreferencesData.init),
        )
    }

    /// Restores the per-record sections. Collections merge by their natural
    /// key, so a re-import adds nothing. The two singletons take the file's
    /// values only while this install's record is absent or untouched (every
    /// field at its default) — a replace has just deleted it, a fresh install
    /// has only the default one — so a merge never overwrites a choice made
    /// on this device.
    ///
    /// The public links (``PiruFile/publishedShares``) are taken only under
    /// `links`: the restore of a backup sealed with this device's own key
    /// passes it, and any other file has the section dropped, whatever it holds.
    @MainActor
    static func importNativeRecords(_ file: PiruFile, context: ModelContext, links: PublicShareRestorePolicy? = nil) throws {
        try importLabMeasurements(file.labMeasurements ?? [], context: context)
        try importDiaryPages(file.diaryPages ?? [], context: context)
        try importAppointments(file.appointments ?? [], context: context)
        try importCustomUnits(file.customUnits ?? [], context: context)
        try importDrinkPresets(file.drinkPresets ?? [], context: context)
        try importQuickLogDoses(file.quickLogDoses ?? [], context: context)
        try importRoutineOccurrences(file.routineOccurrences ?? [], context: context)
        if let links {
            try importPublishedShares(file.publishedShares ?? [], policy: links, context: context)
        } else if let dropped = file.publishedShares, !dropped.isEmpty {
            PublicShareLog.logger.notice("A file not sealed with this device's key carried \(dropped.count, privacy: .public) public links; none were taken")
        }

        if let profile = file.profile {
            let existing = try context.fetch(FetchDescriptor<UserProfileRecord>()).first
            if let existing {
                if PiruProfileData(existing) == PiruProfileData(UserProfileRecord()) { profile.apply(to: existing) }
            } else {
                let record = UserProfileRecord()
                profile.apply(to: record)
                context.insert(record)
            }
        }
        if let preferences = file.notificationPreferences {
            let existing = try context.fetch(FetchDescriptor<NotificationPreferences>()).first
            if let existing {
                if PiruNotificationPreferencesData(existing) == PiruNotificationPreferencesData(NotificationPreferences()) {
                    preferences.apply(to: existing)
                }
            } else {
                let record = NotificationPreferences()
                preferences.apply(to: record)
                context.insert(record)
            }
        }
    }

    private static func importLabMeasurements(_ list: [PiruLabMeasurementData], context: ModelContext) throws {
        var seen = try Set(context.fetch(FetchDescriptor<LabMeasurement>()).map(\.id))
        for lab in list where seen.insert(lab.id).inserted {
            context.insert(LabMeasurement(
                id: lab.id, date: Date(ms: lab.date), analyteKey: lab.analyteKey, value: lab.value,
                inputUnit: lab.inputUnit, esterID: lab.esterID,
                excludedFromCalibration: lab.excludedFromCalibration, note: lab.note,
                createdAt: Date(ms: lab.createdAt),
            ))
        }
    }

    private static func importDiaryPages(_ list: [PiruDiaryPageData], context: ModelContext) throws {
        func answer(_ value: Int?) -> Int? {
            value.flatMap { (1 ... 5).contains($0) ? $0 : nil }
        }
        var seen = try Set(context.fetch(FetchDescriptor<DiaryPage>()).map(\.dayKey))
        for data in list where seen.insert(data.day).inserted {
            let page = DiaryPage(dayKey: data.day, writtenAt: Date(ms: data.writtenAt))
            page.starting = answer(data.starting)
            page.focus = answer(data.focus)
            page.energy = answer(data.energy)
            page.mood = answer(data.mood)
            page.appetite = answer(data.appetite)
            page.sleep = answer(data.sleep)
            page.note = data.note ?? ""
            page.routineReviewed = data.routineReviewed ?? false
            page.syncGeneration = data.syncGeneration ?? 0
            context.insert(page)
        }
    }

    /// The journal's public links as a sealed backup carries them, `nil` when it has none, so
    /// a journal without a link backs up to the bytes it always did.
    nonisolated static func publishedShareRecords(in context: ModelContext) throws -> [PiruPublishedShareData]? {
        let shares = try context.fetch(FetchDescriptor<PublishedShare>(sortBy: [SortDescriptor(\.createdAt)]))
        guard !shares.isEmpty else { return nil }
        return shares.map {
            PiruPublishedShareData(
                id: $0.id, sessionID: $0.sessionID, shareID: $0.shareID, host: $0.host, key: $0.keyData,
                manageToken: $0.manageTokenData, state: $0.stateRaw, createdAt: $0.createdAt.msSince1970,
                updatedAt: $0.updatedAt.msSince1970, expiresAt: $0.expiresAt?.msSince1970, timeMode: $0.timeModeRaw,
                includeNotes: $0.includeNotes, includeBackgroundMeds: $0.includeBackgroundMeds,
                includeHeartRate: $0.includeHeartRate, autoUpdateWhileLive: $0.autoUpdateWhileLive,
                titleMode: $0.titleModeRaw, customTitle: $0.customTitle, contentDigest: $0.contentDigest,
                shownSnapshot: $0.shownSnapshot,
            )
        }
    }

    /// Takes the links a backup sealed with this device's own key carries, as `policy` admits
    /// them: a row is taken only when its link parts have a link's shapes, its state and
    /// choices read, its server is one `policy` names and its deletion is not owed. One the
    /// journal already holds, by row or by link, is left as it is. Two more are not restored
    /// and have their deletion owed (``PublicShareRestorePolicy/supersede``), so the link does
    /// not stay public with nothing left to revoke it: a row made after `policy.now`, which
    /// would outrank every link made since, and a live row for a session that already has a
    /// live link. A restored link never follows its session by itself: a file decides nothing
    /// that uploads without the owner asking.
    @MainActor
    private static func importPublishedShares(
        _ list: [PiruPublishedShareData], policy: PublicShareRestorePolicy, context: ModelContext,
    ) throws {
        guard !list.isEmpty else { return }
        let held = try context.fetch(FetchDescriptor<PublishedShare>())
        var ids = Set(held.map(\.id))
        var links = Set(held.map(\.shareID))
        let liveSessions = Set(held.filter { $0.state == .live }.map(\.sessionID))
        var foreign = 0
        var superseded: [PublicShareOwedRevocations.Entry] = []
        for data in list {
            guard PublicShareLink.isWellFormed(shareID: data.shareID, key: data.key, manageToken: data.manageToken, host: data.host),
                  let state = PublishedShare.State(rawValue: data.state),
                  let timeMode = PublishedShare.TimeMode(rawValue: data.timeMode),
                  let titleMode = PublishedShare.TitleMode(rawValue: data.titleMode),
                  !ids.contains(data.id), !links.contains(data.shareID), !policy.owed.contains(data.shareID)
            else { continue }
            guard policy.hosts.contains(data.host) else {
                foreign += 1
                continue
            }
            guard Date(ms: data.createdAt) <= policy.now, state != .live || !liveSessions.contains(data.sessionID) else {
                links.insert(data.shareID)
                superseded.append(.init(host: data.host, shareID: data.shareID, manageToken: data.manageToken))
                continue
            }
            ids.insert(data.id)
            links.insert(data.shareID)
            context.insert(PublishedShare(
                id: data.id, sessionID: data.sessionID, shareID: data.shareID, host: data.host, keyData: data.key,
                manageTokenData: data.manageToken, state: state, createdAt: Date(ms: data.createdAt),
                updatedAt: min(Date(ms: data.updatedAt), policy.now), expiresAt: data.expiresAt.map { Date(ms: $0) },
                timeMode: timeMode,
                includeNotes: data.includeNotes, includeBackgroundMeds: data.includeBackgroundMeds,
                includeHeartRate: data.includeHeartRate, autoUpdateWhileLive: false, titleMode: titleMode,
                customTitle: data.customTitle, contentDigest: data.contentDigest, shownSnapshot: data.shownSnapshot,
            ))
        }
        if foreign > 0 {
            PublicShareLog.logger.notice("\(foreign, privacy: .public) public links on another share server were not restored")
        }
        if !superseded.isEmpty {
            PublicShareLog.logger.notice("\(superseded.count, privacy: .public) public links in the backup were not restored; deleting them")
            policy.supersede(superseded)
        }
    }

    private static func importAppointments(_ list: [PiruAppointmentData], context: ModelContext) throws {
        var seen = try Set(context.fetch(FetchDescriptor<Appointment>()).map(\.id))
        for data in list where seen.insert(data.id).inserted {
            context.insert(Appointment(
                id: data.id, date: Date(ms: data.date), who: data.who ?? "", questions: data.questions ?? [],
                createdAt: Date(ms: data.createdAt),
            ))
        }
    }

    private static func importCustomUnits(_ list: [PiruCustomUnitData], context: ModelContext) throws {
        func key(_ substance: String, _ label: String) -> String {
            "\(substance.lowercased())|\(label.lowercased())"
        }
        var seen = try Set(context.fetch(FetchDescriptor<CustomUnitPreset>()).map { key($0.substanceName, $0.label) })
        for unit in list where seen.insert(key(unit.substanceName, unit.label)).inserted {
            context.insert(CustomUnitPreset(
                substanceName: unit.substanceName, label: unit.label, amountPerUnit: unit.amountPerUnit,
                unit: unit.unit, sortOrder: unit.sortOrder, createdAt: Date(ms: unit.createdAt),
            ))
        }
    }

    private static func importDrinkPresets(_ list: [PiruDrinkPresetData], context: ModelContext) throws {
        func key(_ substance: String, _ name: String) -> String {
            "\(substance.lowercased())|\(name.lowercased())"
        }
        var seen = try Set(context.fetch(FetchDescriptor<CustomDrinkPreset>()).map { key($0.substanceName, $0.name) })
        for preset in list where seen.insert(key(preset.substanceName, preset.name)).inserted {
            context.insert(CustomDrinkPreset(
                name: preset.name, emoji: preset.emoji, strengthABV: preset.strengthABV, volumeML: preset.volumeML,
                substanceName: preset.substanceName, sortOrder: preset.sortOrder, createdAt: Date(ms: preset.createdAt),
            ))
        }
    }

    private static func importQuickLogDoses(_ list: [PiruQuickLogDoseData], context: ModelContext) throws {
        var seen = try Set(context.fetch(FetchDescriptor<QuickLogDose>()).map(\.key))
        for chip in list {
            let dose = QuickLogDose(
                substance: chip.substance, route: chip.route, amount: chip.amount, unit: chip.unit,
                sortOrder: chip.sortOrder, lastUsedAt: Date(ms: chip.lastUsedAt),
                volumeML: chip.volumeML, abv: chip.abv, drinkName: chip.drinkName, emoji: chip.emoji,
                substanceUID: chip.substanceUID, isomer: chip.isomer, releaseForm: chip.releaseForm,
                saltForm: chip.saltForm, productName: chip.productName,
            )
            guard seen.insert(dose.key).inserted else { continue }
            context.insert(dose)
        }
    }

    private static func importRoutineOccurrences(_ list: [PiruRoutineOccurrenceData], context: ModelContext) throws {
        func key(routine: String, substance: String, uid: String?, route: String, day: Date, slot: Int?) -> String {
            let identity = uid.flatMap { $0.isEmpty ? nil : $0 } ?? substance.lowercased()
            return "\(routine)|\(identity)|\(route)|\(day.msSince1970)|\(slot.map(String.init) ?? "-")"
        }
        var seen = try Set(context.fetch(FetchDescriptor<RoutineOccurrence>()).map {
            key(routine: $0.routineName, substance: $0.substance, uid: $0.substanceUID, route: $0.routeRaw, day: $0.dueDay, slot: $0.slotMinutes)
        })
        for data in list {
            let day = Date(ms: data.dueDay)
            let slot = data.slotMinutes.flatMap(importedSlot)
            let occurrenceKey = key(
                routine: data.routineName, substance: data.substance, uid: data.substanceUID,
                route: data.route, day: day, slot: slot,
            )
            guard seen.insert(occurrenceKey).inserted else { continue }
            let occurrence = RoutineOccurrence(
                routineName: data.routineName, substance: data.substance, substanceUID: data.substanceUID,
                route: .oral, dueDay: day, slotMinutes: slot,
            )
            occurrence.routeRaw = data.route
            occurrence.stateRaw = data.state
            occurrence.satisfyingEntryID = data.satisfyingEntryID
            if let syncGeneration = data.syncGeneration { occurrence.syncGeneration = syncGeneration }
            context.insert(occurrence)
        }
    }
}
