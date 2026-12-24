import Foundation
import SwiftData

// The journal's records. Every stored attribute and to-one relationship of each model is listed
// here; the coverage test in `SyncStoreTests` fails when a model gains one that is not. Inverse to-many
// sides (`Session.doses`, `Session.notes`, `Session.audience`) follow from their to-one side and are
// not synced.

extension DoseEntry: SyncRecord {
    nonisolated static let syncType = "dose"

    nonisolated var syncID: UUID {
        id
    }

    nonisolated static let syncFields: [SyncField<DoseEntry>] = [
        .string("substance", \.substance),
        .double("amount", \.amount, min: 0),
        .string("unit", \.unit),
        .raw("route", \.route),
        .string("saltForm", \.saltForm),
        .string("isomer", \.isomer),
        .string("releaseForm", \.releaseForm),
        .string("substanceUID", \.substanceUID),
        .string("productName", \.productName),
        .string("displayNameSnapshot", \.displayNameSnapshot),
        .date("timestamp", \.timestamp),
        .date("endTime", \.endTime),
        .string("timeZoneIdentifier", \.timeZoneIdentifier),
        .int("medSlotMinutes", \.medSlotMinutes, range: 0 ... 1439),
        .string("notes", \.notes),
        .string("tagsRaw", \.tagsRaw),
        .bool("isBackgroundMed", \.isBackgroundMed),
        .string("locationName", \.locationName),
        .double("latitude", \.latitude),
        .double("longitude", \.longitude),
        .bool("hadGrapefruit", \.hadGrapefruit),
        .string("mealRaw", \.mealRaw),
        .bool("isApproximate", \.isApproximate),
        .double("amountDeviation", \.amountDeviation, min: 0),
        .bool("isUnknownDose", \.isUnknownDose),
        .bool("isExcludedFromInventory", \.isExcludedFromInventory),
        .int("relativeAmountRaw", \.relativeAmountRaw, range: 1 ... 5),
        .double("volumeML", \.volumeML, min: 0),
        .double("abv", \.abv, min: 0),
        .string("drinkName", \.drinkName),
        .string("combinationName", \.combinationName),
        .string("injectionSiteRaw", \.injectionSiteRaw),
    ]

    nonisolated static let syncReferences: [SyncReference<DoseEntry>] = [
        SyncReference(name: "session", targetType: Session.syncType, read: { $0.session?.id }, write: { entry, target in
            guard target == nil || target is Session else { return false }
            entry.session = target as? Session
            return true
        }),
    ]

    nonisolated static func makeForSync(id: UUID) -> DoseEntry {
        let entry = DoseEntry(substance: "", amount: 0, timestamp: .distantPast, timeZoneIdentifier: nil)
        entry.id = id
        return entry
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [DoseEntry] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [DoseEntry] {
        try context.fetch(FetchDescriptor())
    }
}

extension Session: SyncRecord {
    nonisolated static let syncType = "session"

    nonisolated var syncID: UUID {
        id
    }

    /// The latest dose's time, which ``SyncStore/refreshSessionBounds(_:)`` and
    /// ``Session/refreshDoseBounds()`` keep from the session's doses on each device.
    nonisolated static let syncLocalAttributeNames: Set<String> = ["lastDoseDate"]

    nonisolated static let syncFields: [SyncField<Session>] = [
        .date("startDate", \.startDate),
        .string("title", \.title),
        .string("note", \.note),
        .double("checkInIntervalMinutes", \.checkInIntervalMinutes),
        .data("checkInOffsetsData", \.checkInOffsetsData),
        .bool("checkInOffered", \.checkInOffered),
        .bool("checkInFollowsDoses", \.checkInFollowsDoses),
        .uuid("sharedExperienceID", \.sharedExperienceID),
    ]

    nonisolated static let syncReferences: [SyncReference<Session>] = []

    nonisolated var syncDependents: [SyncDependent] {
        (doses ?? []).map { SyncDependent(record: $0, field: "session") }
            + (notes ?? []).map { SyncDependent(record: $0, field: "session") }
            + (audience ?? []).map { SyncDependent(record: $0, field: "session") }
    }

    nonisolated static func makeForSync(id: UUID) -> Session {
        Session(id: id, startDate: .distantPast)
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [Session] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [Session] {
        try context.fetch(FetchDescriptor())
    }
}

extension SessionNote: SyncRecord {
    nonisolated static let syncType = "sessionNote"

    nonisolated var syncID: UUID {
        id
    }

    nonisolated static let syncFields: [SyncField<SessionNote>] = [
        .date("timestamp", \.timestamp),
        .string("text", \.text),
        .int("shulgin", \.shulgin, range: 0 ... 4),
        .int("mood", \.mood, range: -3 ... 3),
        .int("energy", \.energy, range: -3 ... 3),
        .int("social", \.social, range: -3 ... 3),
        .int("worked", \.worked, range: -1 ... 1),
        .strings("descriptors", \.descriptors),
        .double("heartRate", \.heartRate),
        .string("kindRaw", \.kindRaw),
    ]

    nonisolated static let syncReferences: [SyncReference<SessionNote>] = [
        SyncReference(name: "session", targetType: Session.syncType, read: { $0.session?.id }, write: { note, target in
            guard target == nil || target is Session else { return false }
            note.session = target as? Session
            return true
        }),
    ]

    nonisolated static func makeForSync(id: UUID) -> SessionNote {
        SessionNote(id: id, timestamp: .distantPast)
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [SessionNote] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [SessionNote] {
        try context.fetch(FetchDescriptor())
    }
}

/// The owner's own: outside ``SyncMembership/linkedRecordTypes``, so it syncs between the owner's
/// devices, a linked person's share never carries it, and their devices may not write it.
extension SessionAudienceMember: SyncRecord {
    nonisolated static let syncType = "sessionAudience"

    nonisolated var syncID: UUID {
        id
    }

    nonisolated static let syncFields: [SyncField<SessionAudienceMember>] = [
        .uuid("person", \.person),
    ]

    nonisolated static let syncReferences: [SyncReference<SessionAudienceMember>] = [
        SyncReference(name: "session", targetType: Session.syncType, read: { $0.session?.id }, write: { member, target in
            guard target == nil || target is Session else { return false }
            member.session = target as? Session
            return true
        }),
    ]

    nonisolated static func makeForSync(id: UUID) -> SessionAudienceMember {
        SessionAudienceMember(id: id, person: UUID())
    }

    nonisolated static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [SessionAudienceMember] {
        try context.fetch(FetchDescriptor(predicate: #Predicate { ids.contains($0.id) }))
    }

    nonisolated static func fetchAllForSync(in context: ModelContext) throws -> [SessionAudienceMember] {
        try context.fetch(FetchDescriptor())
    }
}
