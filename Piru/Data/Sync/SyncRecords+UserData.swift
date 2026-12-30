import Foundation
import SwiftData

// Owner-only user-authored models synced across the owner's own devices (excluded from linked
// readers' scopes by `SyncMembership.linkedRecordTypes`). Every stored attribute is mapped here
// and guarded by the schema- and attribute-coverage tests in `SyncStoreTests`.

extension DailyDoseItem: SyncRecord {
    nonisolated static let syncType = "dailyDoseItem"
    nonisolated static let syncIdentityAttributeNames: Set<String> = ["syncID"]

    nonisolated static let syncFields: [SyncField<DailyDoseItem>] = [
        .string("substance", \.substance),
        .double("amount", \.amount, min: 0),
        .string("unit", \.unit),
        .raw("route", \.route),
        .int("sortOrder", \.sortOrder),
        .string("category", \.category),
        .string("substanceUID", \.substanceUID),
        .string("isomer", \.isomer),
        .string("releaseForm", \.releaseForm),
        .string("saltForm", \.saltForm),
        .string("productName", \.productName),
        .bool("isBackgroundMed", \.isBackgroundMed),
        .data("reminderTimesMinutesData", \.reminderTimesMinutesData),
        .bool("remind", \.remind),
        .data("askAgainOverrideData", \.askAgainOverrideData),
        .bool("isQuiet", \.isQuiet),
        .bool("isAsNeeded", \.isAsNeeded),
        .int("maxPerDay", \.maxPerDay, range: 0 ... 10000),
        .int("windowStartMinutes", \.windowStartMinutes, range: 0 ... 1439),
        .int("cutoffMinutes", \.cutoffMinutes, range: 0 ... 1439),
        .int("preCutoffReminderMinutes", \.preCutoffReminderMinutes, range: 0 ... 1440),
        .int("intervalHours", \.intervalHours, range: 1 ... 168),
        .bool("shiftsFromLastDose", \.shiftsFromLastDose),
        .string("frequencyRaw", \.frequencyRaw),
        .data("frequencyDaysData", \.frequencyDaysData),
        .int("frequencyIntervalDays", \.frequencyIntervalDays, range: 1 ... 3650),
        .date("startDate", \.startDate),
    ]

    nonisolated static let syncReferences: [SyncReference<DailyDoseItem>] = []

    nonisolated static func makeForSync(id: UUID) -> DailyDoseItem {
        let item = DailyDoseItem(substance: "", amount: 0, startDate: .distantPast)
        item.syncID = id
        return item
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [DailyDoseItem] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.syncID) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [DailyDoseItem] {
        try context.fetch(FetchDescriptor())
    }
}

extension DoseRoutine: SyncGenerational {
    nonisolated static let syncType = "doseRoutine"
    nonisolated static let syncIdentityAttributeNames: Set<String> = []

    nonisolated var syncID: UUID {
        SyncDeterministicID.uuid(type: Self.syncType, key: name, generation: syncGeneration)
    }

    nonisolated static let syncFields: [SyncField<DoseRoutine>] = [
        .int("syncGeneration", \.syncGeneration, range: 0 ... Int(Int32.max)),
        .string("name", \.name),
        .int("sortOrder", \.sortOrder),
        .int("timeMinutes", \.timeMinutes, range: 0 ... 1439),
        .bool("remind", \.remind),
        .data("followUpMinutesData", \.followUpMinutesData),
    ]

    nonisolated static let syncReferences: [SyncReference<DoseRoutine>] = []

    nonisolated static func makeForSync(id: UUID) -> DoseRoutine {
        DoseRoutine(name: id.uuidString)
    }

    nonisolated static func makeForSync(id: UUID, values: [String: SyncValue]) -> DoseRoutine? {
        let generation = values.syncGeneration
        guard let name = values["name"]?.stringValue, !name.isEmpty,
              SyncDeterministicID.uuid(type: Self.syncType, key: name, generation: generation) == id
        else { return nil }
        let routine = DoseRoutine(name: name)
        routine.syncGeneration = generation
        return routine
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [DoseRoutine] {
        let wanted = Set(ids)
        return try fetchAllForSync(in: context).filter { wanted.contains($0.syncID) }
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [DoseRoutine] {
        try context.fetch(FetchDescriptor())
    }
}

extension RoutineOccurrence: SyncGenerational {
    nonisolated static let syncType = "routineOccurrence"
    nonisolated static let syncIdentityAttributeNames: Set<String> = []

    private nonisolated static func naturalKey(
        routineName: String, substance: String, routeRaw: String, dueDay: Date, slotMinutes: Int?,
    ) -> String {
        let daySeconds = Int64(dueDay.timeIntervalSince1970.rounded())
        return "\(routineName)\u{1F}\(substance.lowercased())\u{1F}\(routeRaw)\u{1F}\(daySeconds)\u{1F}\(slotMinutes.map(String.init) ?? "")"
    }

    nonisolated var syncID: UUID {
        SyncDeterministicID.uuid(
            type: Self.syncType,
            key: Self.naturalKey(
                routineName: routineName, substance: substance, routeRaw: routeRaw, dueDay: dueDay, slotMinutes: slotMinutes,
            ),
            generation: syncGeneration,
        )
    }

    nonisolated static let syncFields: [SyncField<RoutineOccurrence>] = [
        .int("syncGeneration", \.syncGeneration, range: 0 ... Int(Int32.max)),
        .string("routineName", \.routineName),
        .string("substance", \.substance),
        .string("substanceUID", \.substanceUID),
        .string("routeRaw", \.routeRaw),
        .date("dueDay", \.dueDay),
        .string("stateRaw", \.stateRaw),
        .uuid("satisfyingEntryID", \.satisfyingEntryID),
        .int("slotMinutes", \.slotMinutes, range: 0 ... 1439),
    ]

    nonisolated static let syncReferences: [SyncReference<RoutineOccurrence>] = []

    nonisolated static func makeForSync(id _: UUID) -> RoutineOccurrence {
        RoutineOccurrence(substance: "", route: .oral, dueDay: .distantPast)
    }

    nonisolated static func makeForSync(id: UUID, values: [String: SyncValue]) -> RoutineOccurrence? {
        guard let routineName = values["routineName"]?.stringValue,
              let substance = values["substance"]?.stringValue,
              let routeRaw = values["routeRaw"]?.stringValue,
              let dueDay = values["dueDay"]?.dateValue
        else { return nil }
        let slotMinutes = values["slotMinutes"]?.intValue
        let generation = values.syncGeneration
        guard SyncDeterministicID.uuid(
            type: Self.syncType,
            key: naturalKey(
                routineName: routineName, substance: substance, routeRaw: routeRaw, dueDay: dueDay, slotMinutes: slotMinutes,
            ),
            generation: generation,
        ) == id else { return nil }
        let row = RoutineOccurrence(
            routineName: routineName, substance: substance, route: RouteOfAdministration(rawValue: routeRaw) ?? .oral,
            dueDay: dueDay, slotMinutes: slotMinutes,
        )
        row.routeRaw = routeRaw
        row.syncGeneration = generation
        return row
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [RoutineOccurrence] {
        let wanted = Set(ids)
        return try fetchAllForSync(in: context).filter { wanted.contains($0.syncID) }
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [RoutineOccurrence] {
        try context.fetch(FetchDescriptor())
    }
}

extension InventoryItem: SyncRecord {
    nonisolated static let syncType = "inventoryItem"

    nonisolated var syncID: UUID {
        id
    }

    /// The count `InventoryService.recomputeAll` rebuilds from doses and manual events after every
    /// merge, and the low-stock alert latch each device keeps for its own notification.
    nonisolated static let syncLocalAttributeNames: Set<String> = ["currentQuantity", "lowStockNotified"]

    nonisolated static let syncFields: [SyncField<InventoryItem>] = [
        .string("substance", \.substance),
        .string("saltForm", \.saltForm),
        .string("isomer", \.isomer),
        .string("productName", \.productName),
        .string("displayNameSnapshot", \.displayNameSnapshot),
        .string("unit", \.unit),
        .date("trackingStart", \.trackingStart),
        .double("lowStockThreshold", \.lowStockThreshold, min: 0),
        .double("baselineQuantity", \.baselineQuantity, min: 0),
        .double("doseSize", \.doseSize, min: 0),
        .double("unitStrengthMG", \.unitStrengthMG, min: 0),
        .double("packSize", \.packSize, min: 0),
        .data("restocksData", \.restocksData),
        .date("createdAt", \.createdAt),
        .int("sortOrder", \.sortOrder),
        .data("sharedWithData", \.sharedWithData),
    ]

    nonisolated static let syncReferences: [SyncReference<InventoryItem>] = []

    /// Starts with the low-stock latch set: the device that crossed the threshold already
    /// announced it, so the recompute after the merge acknowledges a low item silently and resets
    /// the latch for one above its threshold.
    nonisolated static func makeForSync(id: UUID) -> InventoryItem {
        let item = InventoryItem(id: id, trackingStart: .distantPast, createdAt: .distantPast)
        item.lowStockNotified = true
        return item
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [InventoryItem] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [InventoryItem] {
        try context.fetch(FetchDescriptor())
    }
}

extension CustomSubstanceRecord: SyncRecord {
    nonisolated static let syncType = "customSubstance"

    nonisolated var syncID: UUID {
        id
    }

    nonisolated static let syncFields: [SyncField<CustomSubstanceRecord>] = [
        .string("name", \.name),
        .string("displayName", \.displayName),
        .string("categoryRaw", \.categoryRaw),
        .string("defaultRouteRaw", \.defaultRouteRaw),
        .string("unit", \.unit),
        .string("notes", \.notes),
        .data("dosesData", \.dosesData),
        .data("durationData", \.durationData),
        .double("halfLifeMinutes", \.halfLifeMinutes, min: 0),
        .data("componentsData", \.componentsData),
        .data("routeOverridesData", \.routeOverridesData),
        .data("interactionClassesData", \.interactionClassesData),
        .date("createdAt", \.createdAt),
    ]

    nonisolated static let syncReferences: [SyncReference<CustomSubstanceRecord>] = []

    nonisolated static func makeForSync(id: UUID) -> CustomSubstanceRecord {
        CustomSubstanceRecord(id: id, createdAt: .distantPast)
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [CustomSubstanceRecord] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [CustomSubstanceRecord] {
        try context.fetch(FetchDescriptor())
    }
}

extension LabMeasurement: SyncRecord {
    nonisolated static let syncType = "labMeasurement"

    nonisolated var syncID: UUID {
        id
    }

    nonisolated static let syncFields: [SyncField<LabMeasurement>] = [
        .date("date", \.date),
        .string("analyteKey", \.analyteKey),
        .double("value", \.value, min: 0),
        .string("inputUnit", \.inputUnit),
        .string("esterID", \.esterID),
        .bool("excludedFromCalibration", \.excludedFromCalibration),
        .string("note", \.note),
        .date("createdAt", \.createdAt),
    ]

    nonisolated static let syncReferences: [SyncReference<LabMeasurement>] = []

    nonisolated static func makeForSync(id: UUID) -> LabMeasurement {
        LabMeasurement(id: id, date: .distantPast, createdAt: .distantPast)
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [LabMeasurement] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [LabMeasurement] {
        try context.fetch(FetchDescriptor())
    }
}

extension DiaryPage: SyncGenerational {
    nonisolated static let syncType = "diaryPage"
    nonisolated static let syncIdentityAttributeNames: Set<String> = []
    nonisolated var syncID: UUID {
        SyncDeterministicID.uuid(type: Self.syncType, key: dayKey, generation: syncGeneration)
    }

    nonisolated static let syncFields: [SyncField<DiaryPage>] = [
        .int("syncGeneration", \.syncGeneration, range: 0 ... Int(Int32.max)),
        .string("dayKey", \.dayKey),
        .date("writtenAt", \.writtenAt),
        .int("starting", \.starting, range: 1 ... 5),
        .int("focus", \.focus, range: 1 ... 5),
        .int("energy", \.energy, range: 1 ... 5),
        .int("mood", \.mood, range: 1 ... 5),
        .int("appetite", \.appetite, range: 1 ... 5),
        .int("sleep", \.sleep, range: 1 ... 5),
        .string("note", \.note),
        .bool("routineReviewed", \.routineReviewed),
    ]

    nonisolated static let syncReferences: [SyncReference<DiaryPage>] = []

    nonisolated static func makeForSync(id _: UUID) -> DiaryPage {
        DiaryPage(dayKey: "", writtenAt: .distantPast)
    }

    nonisolated static func makeForSync(id: UUID, values: [String: SyncValue]) -> DiaryPage? {
        guard let dayKey = values["dayKey"]?.stringValue else { return nil }
        let generation = values.syncGeneration
        guard SyncDeterministicID.uuid(type: Self.syncType, key: dayKey, generation: generation) == id else { return nil }
        let page = DiaryPage(dayKey: dayKey, writtenAt: .distantPast)
        page.syncGeneration = generation
        return page
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [DiaryPage] {
        let wanted = Set(ids)
        return try context.fetch(FetchDescriptor<DiaryPage>()).filter { wanted.contains($0.syncID) }
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [DiaryPage] {
        try context.fetch(FetchDescriptor())
    }
}

extension Appointment: SyncRecord {
    nonisolated static let syncType = "appointment"

    nonisolated var syncID: UUID {
        id
    }

    nonisolated static let syncFields: [SyncField<Appointment>] = [
        .date("date", \.date),
        .string("who", \.who),
        .strings("questions", \.questions),
        .date("createdAt", \.createdAt),
    ]

    nonisolated static let syncReferences: [SyncReference<Appointment>] = []

    nonisolated static func makeForSync(id: UUID) -> Appointment {
        Appointment(id: id, date: .distantPast, createdAt: .distantPast)
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [Appointment] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [Appointment] {
        try context.fetch(FetchDescriptor())
    }
}

/// A public web link travels to the owner's own devices whole, key and manage token included,
/// so any of them can update or revoke it. The four fields that make up the link are written
/// once, when the row is made.
extension PublishedShare: SyncRecord {
    nonisolated static let syncType = "publishedShare"

    nonisolated var syncID: UUID {
        id
    }

    nonisolated static let syncFields: [SyncField<PublishedShare>] = [
        .uuid("sessionID", \.sessionID),
        .string("shareID", \.shareID),
        .string("host", \.host),
        .data("keyData", \.keyData),
        .data("manageTokenData", \.manageTokenData),
        .string("stateRaw", \.stateRaw),
        .date("createdAt", \.createdAt),
        .date("updatedAt", \.updatedAt),
        .date("expiresAt", \.expiresAt),
        .string("timeModeRaw", \.timeModeRaw),
        .bool("includeNotes", \.includeNotes),
        .bool("includeBackgroundMeds", \.includeBackgroundMeds),
        .bool("includeHeartRate", \.includeHeartRate),
        .bool("autoUpdateWhileLive", \.autoUpdateWhileLive),
        .string("titleModeRaw", \.titleModeRaw),
        .string("customTitle", \.customTitle),
        .data("contentDigest", \.contentDigest),
        .data("shownSnapshot", \.shownSnapshot),
    ]

    /// Which removal is still to be looked for or uploaded is the business of the device that
    /// made it.
    nonisolated static let syncLocalAttributeNames: Set<String> = ["removalOwed", "removalCheckOwed", "localChanges", "attemptedRecords"]

    nonisolated static let syncReferences: [SyncReference<PublishedShare>] = []

    nonisolated static func makeForSync(id: UUID) -> PublishedShare {
        PublishedShare(
            id: id, sessionID: id, shareID: "", host: "", keyData: Data(), manageTokenData: Data(),
            createdAt: .distantPast, updatedAt: .distantPast,
        )
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [PublishedShare] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [PublishedShare] {
        try context.fetch(FetchDescriptor())
    }
}

extension UserProfileRecord: SyncGenerational {
    nonisolated static let syncType = "userProfile"
    nonisolated static let syncIdentityAttributeNames: Set<String> = []
    nonisolated var syncID: UUID {
        SyncDeterministicID.uuid(type: Self.syncType, key: "singleton", generation: syncGeneration)
    }

    nonisolated static let syncFields: [SyncField<UserProfileRecord>] = [
        .int("syncGeneration", \.syncGeneration, range: 0 ... Int(Int32.max)),
        .string("disclosureTierRaw", \.disclosureTierRaw),
        .double("bodyWeightKg", \.bodyWeightKg, min: 0),
        .string("weightSourceRaw", \.weightSourceRaw),
        .bool("grapefruitLoggingEnabled", \.grapefruitLoggingEnabled),
        .bool("aldh2Deficient", \.aldh2Deficient),
        .string("libraryModeRaw", \.libraryModeRaw),
        .string("cyp2d6StatusRaw", \.cyp2d6StatusRaw),
        .string("cyp2c19StatusRaw", \.cyp2c19StatusRaw),
        .string("cyp2c9StatusRaw", \.cyp2c9StatusRaw),
        .int("bedtimeMinutes", \.bedtimeMinutes, range: 0 ... 1439),
        .int("wakeMinutes", \.wakeMinutes, range: 0 ... 1439),
        .string("sleepScheduleSourceRaw", \.sleepScheduleSourceRaw),
    ]

    nonisolated static let syncReferences: [SyncReference<UserProfileRecord>] = []

    nonisolated static func makeForSync(id _: UUID) -> UserProfileRecord {
        UserProfileRecord()
    }

    nonisolated static func makeForSync(id: UUID, values: [String: SyncValue]) -> UserProfileRecord? {
        let generation = values.syncGeneration
        guard SyncDeterministicID.uuid(type: syncType, key: "singleton", generation: generation) == id else { return nil }
        let record = UserProfileRecord()
        record.syncGeneration = generation
        return record
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [UserProfileRecord] {
        let wanted = Set(ids)
        return try fetchAllForSync(in: context).filter { wanted.contains($0.syncID) }
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [UserProfileRecord] {
        try context.fetch(FetchDescriptor())
    }
}

extension NotificationPreferences: SyncGenerational {
    nonisolated static let syncType = "notificationPreferences"
    nonisolated static let syncIdentityAttributeNames: Set<String> = []
    nonisolated var syncID: UUID {
        SyncDeterministicID.uuid(type: Self.syncType, key: "singleton", generation: syncGeneration)
    }

    nonisolated static let syncFields: [SyncField<NotificationPreferences>] = [
        .int("syncGeneration", \.syncGeneration, range: 0 ... Int(Int32.max)),
        .bool("masterEnabled", \.masterEnabled),
        .bool("hydrationEnabled", \.hydrationEnabled),
        .bool("sleepEnabled", \.sleepEnabled),
        .bool("phaseEnabled", \.phaseEnabled),
        .bool("cumulativeEnabled", \.cumulativeEnabled),
        .bool("routineEnabled", \.routineEnabled),
        .bool("routineFollowUpEnabled", \.routineFollowUpEnabled),
        .bool("inventoryEnabled", \.inventoryEnabled),
        .bool("checkInEnabled", \.checkInEnabled),
        .bool("quietHoursEnabled", \.quietHoursEnabled),
        .int("quietHoursStartMinutes", \.quietHoursStartMinutes, range: 0 ... 1439),
        .int("quietHoursEndMinutes", \.quietHoursEndMinutes, range: 0 ... 1439),
        .bool("routineTimeSensitive", \.routineTimeSensitive),
        .bool("routineFollowUpTimeSensitive", \.routineFollowUpTimeSensitive),
        .bool("cumulativeTimeSensitive", \.cumulativeTimeSensitive),
        .data("askAgainDefaultData", \.askAgainDefaultData),
    ]

    nonisolated static let syncReferences: [SyncReference<NotificationPreferences>] = []

    nonisolated static func makeForSync(id _: UUID) -> NotificationPreferences {
        NotificationPreferences()
    }

    nonisolated static func makeForSync(id: UUID, values: [String: SyncValue]) -> NotificationPreferences? {
        let generation = values.syncGeneration
        guard SyncDeterministicID.uuid(type: syncType, key: "singleton", generation: generation) == id else { return nil }
        let record = NotificationPreferences()
        record.syncGeneration = generation
        return record
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [NotificationPreferences] {
        let wanted = Set(ids)
        return try fetchAllForSync(in: context).filter { wanted.contains($0.syncID) }
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [NotificationPreferences] {
        try context.fetch(FetchDescriptor())
    }
}

extension SubstanceColor: SyncGenerational {
    nonisolated static let syncType = "substanceColor"
    nonisolated static let syncIdentityAttributeNames: Set<String> = []

    nonisolated var syncID: UUID {
        SyncDeterministicID.uuid(type: Self.syncType, key: substance.lowercased(), generation: syncGeneration)
    }

    nonisolated static let syncFields: [SyncField<SubstanceColor>] = [
        .int("syncGeneration", \.syncGeneration, range: 0 ... Int(Int32.max)),
        .string("substance", \.substance),
        .string("hexColor", \.hexColor),
        .double("red", \.red),
        .double("green", \.green),
        .double("blue", \.blue),
        .bool("usesDefault", \.usesDefault),
    ]

    nonisolated static let syncReferences: [SyncReference<SubstanceColor>] = []

    nonisolated static func makeForSync(id: UUID) -> SubstanceColor {
        SubstanceColor(substance: id.uuidString, tint: .neutral, usesDefault: true)
    }

    nonisolated static func makeForSync(id: UUID, values: [String: SyncValue]) -> SubstanceColor? {
        let generation = values.syncGeneration
        guard let substance = values["substance"]?.stringValue, !substance.isEmpty,
              SyncDeterministicID.uuid(type: Self.syncType, key: substance.lowercased(), generation: generation) == id
        else { return nil }
        let color = SubstanceColor(substance: substance, tint: .neutral, usesDefault: true)
        color.syncGeneration = generation
        return color
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [SubstanceColor] {
        let wanted = Set(ids)
        return try fetchAllForSync(in: context).filter { wanted.contains($0.syncID) }
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [SubstanceColor] {
        try context.fetch(FetchDescriptor())
    }
}

extension FavoriteSubstance: SyncGenerational {
    nonisolated static let syncType = "favoriteSubstance"
    nonisolated static let syncIdentityAttributeNames: Set<String> = []

    nonisolated var syncID: UUID {
        SyncDeterministicID.uuid(type: Self.syncType, key: substance.lowercased(), generation: syncGeneration)
    }

    nonisolated static let syncFields: [SyncField<FavoriteSubstance>] = [
        .int("syncGeneration", \.syncGeneration, range: 0 ... Int(Int32.max)),
        .string("substance", \.substance),
        .date("createdAt", \.createdAt),
        .int("sortOrder", \.sortOrder),
        .string("substanceUID", \.substanceUID),
        .string("isomer", \.isomer),
        .string("releaseForm", \.releaseForm),
        .string("saltForm", \.saltForm),
        .string("productName", \.productName),
    ]

    nonisolated static let syncReferences: [SyncReference<FavoriteSubstance>] = []

    nonisolated static func makeForSync(id: UUID) -> FavoriteSubstance {
        let favorite = FavoriteSubstance(substance: id.uuidString)
        favorite.createdAt = .distantPast
        return favorite
    }

    nonisolated static func makeForSync(id: UUID, values: [String: SyncValue]) -> FavoriteSubstance? {
        let generation = values.syncGeneration
        guard let substance = values["substance"]?.stringValue, !substance.isEmpty,
              SyncDeterministicID.uuid(type: Self.syncType, key: substance.lowercased(), generation: generation) == id
        else { return nil }
        let favorite = FavoriteSubstance(substance: substance)
        favorite.createdAt = .distantPast
        favorite.syncGeneration = generation
        return favorite
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [FavoriteSubstance] {
        let wanted = Set(ids)
        return try fetchAllForSync(in: context).filter { wanted.contains($0.syncID) }
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [FavoriteSubstance] {
        try context.fetch(FetchDescriptor())
    }
}

extension QuickLogDose: SyncRecord {
    nonisolated static let syncType = "quickLogDose"
    nonisolated static let syncIdentityAttributeNames: Set<String> = ["syncID"]

    nonisolated static let syncFields: [SyncField<QuickLogDose>] = [
        .string("substance", \.substance),
        .raw("route", \.route),
        .double("amount", \.amount, min: 0),
        .string("unit", \.unit),
        .double("sortOrder", \.sortOrder),
        .date("lastUsedAt", \.lastUsedAt),
        .double("volumeML", \.volumeML, min: 0),
        .double("abv", \.abv, min: 0),
        .string("drinkName", \.drinkName),
        .string("emoji", \.emoji),
        .string("substanceUID", \.substanceUID),
        .string("isomer", \.isomer),
        .string("releaseForm", \.releaseForm),
        .string("saltForm", \.saltForm),
        .string("productName", \.productName),
    ]

    nonisolated static let syncReferences: [SyncReference<QuickLogDose>] = []

    nonisolated static func makeForSync(id: UUID) -> QuickLogDose {
        let chip = QuickLogDose(substance: "", route: .oral, amount: 0, unit: "mg", sortOrder: 0, lastUsedAt: .distantPast)
        chip.syncID = id
        return chip
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [QuickLogDose] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.syncID) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [QuickLogDose] {
        try context.fetch(FetchDescriptor())
    }
}

extension CustomDrinkPreset: SyncRecord {
    nonisolated static let syncType = "customDrinkPreset"
    nonisolated static let syncIdentityAttributeNames: Set<String> = ["syncID"]

    nonisolated static let syncFields: [SyncField<CustomDrinkPreset>] = [
        .string("name", \.name),
        .string("emoji", \.emoji),
        .double("strengthABV", \.strengthABV, min: 0),
        .double("volumeML", \.volumeML, min: 0),
        .string("substanceName", \.substanceName),
        .double("sortOrder", \.sortOrder),
        .date("createdAt", \.createdAt),
    ]

    nonisolated static let syncReferences: [SyncReference<CustomDrinkPreset>] = []

    nonisolated static func makeForSync(id: UUID) -> CustomDrinkPreset {
        let preset = CustomDrinkPreset(name: "", strengthABV: 0, createdAt: .distantPast)
        preset.syncID = id
        return preset
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [CustomDrinkPreset] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.syncID) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [CustomDrinkPreset] {
        try context.fetch(FetchDescriptor())
    }
}

extension CustomUnitPreset: SyncRecord {
    nonisolated static let syncType = "customUnitPreset"
    nonisolated static let syncIdentityAttributeNames: Set<String> = ["syncID"]

    nonisolated static let syncFields: [SyncField<CustomUnitPreset>] = [
        .string("substanceName", \.substanceName),
        .string("label", \.label),
        .double("amountPerUnit", \.amountPerUnit, min: 0),
        .string("unit", \.unit),
        .double("sortOrder", \.sortOrder),
        .date("createdAt", \.createdAt),
    ]

    nonisolated static let syncReferences: [SyncReference<CustomUnitPreset>] = []

    nonisolated static func makeForSync(id: UUID) -> CustomUnitPreset {
        let preset = CustomUnitPreset(substanceName: "", label: "", amountPerUnit: 0, createdAt: .distantPast)
        preset.syncID = id
        return preset
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [CustomUnitPreset] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.syncID) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [CustomUnitPreset] {
        try context.fetch(FetchDescriptor())
    }
}

private nonisolated extension [String: SyncValue] {
    /// The generation a record's values carry, or the first when they carry none.
    var syncGeneration: Int {
        self["syncGeneration"]?.intValue.flatMap { $0 >= 0 ? $0 : nil } ?? 0
    }
}
