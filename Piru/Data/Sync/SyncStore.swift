import Foundation
import SwiftData

/// Reads the synced records out of a model context for capture and writes merged changes back
/// into it. Local edits are checkpointed before applying remote changes.
nonisolated struct SyncStore {
    /// Every synced model, targets before the records that refer to them, so a batch that
    /// creates a session and its doses links them in one pass.
    static let recordTypes: [any SyncRecord.Type] = [
        Session.self,
        DoseEntry.self,
        SessionNote.self,
        SessionAudienceMember.self,
        DailyDoseItem.self,
        DoseRoutine.self,
        RoutineOccurrence.self,
        InventoryItem.self,
        CustomSubstanceRecord.self,
        LabMeasurement.self,
        DiaryPage.self,
        Appointment.self,
        PublishedShare.self,
        UserProfileRecord.self,
        NotificationPreferences.self,
        SubstanceColor.self,
        FavoriteSubstance.self,
        QuickLogDose.self,
        CustomDrinkPreset.self,
        CustomUnitPreset.self,
    ]

    /// `PiruSchema.models` entries intentionally excluded from sync. Every model in `PiruSchema`
    /// must appear in either `recordTypes` or `excludedRecordTypes` (enforced by `SyncStoreTests`).
    /// - `ToleranceState`: purely derived cache recomputed from `DoseEntry` replay.
    static let excludedRecordTypes: [any PersistentModel.Type] = [
        ToleranceState.self,
    ]

    // A key path on an existential metatype crashes SILGen (Swift 6.4.2), so keep the closure.
    // swiftformat:disable:next preferKeyPath
    static let syncTypes = Set(recordTypes.map { $0.syncType })

    let context: ModelContext

    /// The current fields of these records, `nil` for each one the store no longer has. A record
    /// of a type this build does not sync is left out: the store never held it, and reporting
    /// it as missing would send its deletion.
    func observe(_ keys: Set<SyncRecordKey>) throws -> [SyncRecordKey: [String: SyncValue]?] {
        var observed: [SyncRecordKey: [String: SyncValue]?] = [:]
        let syncTypes = Self.syncTypes
        for key in keys where syncTypes.contains(key.type) {
            observed[key] = .some(nil)
        }
        for type in Self.recordTypes {
            let ids = keys.filter { $0.type == type.syncType }.map(\.id)
            guard !ids.isEmpty else { continue }
            for record in try type.fetchForSync(ids, in: context) {
                observed[record.syncKey] = record.syncValues
            }
        }
        return observed
    }

    /// Every synced record in the store, plus `nil` for each record the ledger holds live that
    /// the store no longer has: the capture to run when the store's change history cannot say
    /// what changed.
    func observeAll(ledger: SyncLedger) throws -> [SyncRecordKey: [String: SyncValue]?] {
        var observed: [SyncRecordKey: [String: SyncValue]?] = [:]
        for key in ledger.liveRecords(ofTypes: Self.syncTypes) {
            observed[key] = .some(nil)
        }
        for type in Self.recordTypes {
            for record in try type.fetchAllForSync(in: context) {
                observed[record.syncKey] = record.syncValues
            }
        }
        return observed
    }

    /// Writes merged values that an older build could not hold, now that this one may.
    func retryUnapplied(in replica: inout SyncReplica) throws {
        var next = replica
        for (ref, value) in next.ledger.unappliedValues {
            guard let record = try fetch(ref.record) else { continue }
            func open<Model: SyncRecord>(_ model: Model) {
                guard let field = Model.syncFields.first(where: { $0.name == ref.field }), field.write(model, value) else {
                    return
                }
                next.clearUnapplied(ref)
            }
            open(record)
        }
        do {
            try context.save()
            replica = next
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Deletes records a merged deletion removed that the store still holds, as a merged deletion
    /// does: dependents are detached, never cascaded. Answers the references cleared, for capture.
    func removeStale(_ keys: [SyncRecordKey], from replica: inout SyncReplica) throws -> [SyncRecordKey: SyncCause] {
        var causes: [SyncRecordKey: SyncCause] = [:]
        for key in keys {
            guard let entry = replica.ledger[key], let stamp = entry.deleted ?? entry.hidden else { continue }
            try delete(key, stamp: stamp, replica: &replica, causes: &causes)
        }
        if context.hasChanges { try context.save() }
        return causes
    }

    /// Writes merged changes into the context, targets first, without saving it. Answers the
    /// records whose reference to a deleted record was cleared, each with the deletion's reading.
    func applyWithoutSaving(_ applications: [SyncApplication], to replica: inout SyncReplica) throws -> [SyncRecordKey: SyncCause] {
        let order = Dictionary(uniqueKeysWithValues: Self.recordTypes.enumerated().map { ($1.syncType, $0) })
        let sorted = applications.enumerated().sorted { lhs, rhs in
            let left = order[lhs.element.record.type] ?? .max, right = order[rhs.element.record.type] ?? .max
            return (left, lhs.offset) < (right, rhs.offset)
        }
        var causes: [SyncRecordKey: SyncCause] = [:]
        for (_, application) in sorted {
            try apply(application, to: &replica, causes: &causes)
        }
        return causes
    }

    private func apply(
        _ application: SyncApplication, to replica: inout SyncReplica, causes: inout [SyncRecordKey: SyncCause],
    ) throws {
        guard let type = Self.recordTypes.first(where: { $0.syncType == application.record.type }) else { return }
        switch application {
        case let .delete(key, stamp):
            try delete(key, stamp: stamp, replica: &replica, causes: &causes)
        case let .create(key, values):
            guard let record = try fetch(key) ?? insertNew(type, id: key.id, values: values) else { return }
            try write(values, into: record, key: key, replica: &replica)
            try linkWaiting(on: key, to: record, replica: &replica)
        case let .update(key, values):
            guard let record = try fetch(key) else { return }
            try write(values, into: record, key: key, replica: &replica)
        }
    }

    private func delete(
        _ key: SyncRecordKey, stamp: HybridTimestamp, replica: inout SyncReplica, causes: inout [SyncRecordKey: SyncCause],
    ) throws {
        guard let record = try fetch(key) else { return }
        let isFinal = replica.ledger[key]?.deleted != nil
        for dependent in record.syncDependents {
            detach(dependent)
            let dependentKey = dependent.record.syncKey
            if !isFinal, replica.ledger[dependentKey]?.fields[dependent.field]?.digest == SyncValue.uuid(key.id).digest {
                // A linked person's deletion stands only while the record is theirs, and its
                // reading is theirs to pick. Never send the cleared reference as this device's
                // write: it would outlive the deletion on every device. The reference waits for
                // the record instead, as one that has not arrived.
                replica.markUnapplied(dependentKey, field: dependent.field, storeValue: .null, mergedValue: nil, target: key)
            } else if causes[dependentKey] == nil {
                causes[dependentKey] = SyncCause(stamp: stamp, field: dependent.field)
            }
        }
        context.delete(record)
    }

    /// Clears a dependent's reference before a merged deletion, so the model's cascade never
    /// runs here: the device where the deletion was made sends its cascade as deletions of its
    /// own, under its own person's rights. Cascading here would delete records the deleting
    /// person may not, as this device's owner.
    private func detach(_ dependent: SyncDependent) {
        func open<Model: SyncRecord>(_ model: Model) {
            _ = Model.syncReferences.first { $0.name == dependent.field }?.write(model, nil)
        }
        open(dependent.record)
    }

    private func insertNew(_ type: any SyncRecord.Type, id: UUID, values: [String: SyncValue]) -> any SyncRecord? {
        guard let record = type.makeForSync(id: id, values: values) else { return nil }
        context.insert(record)
        return record
    }

    /// The sessions a merge of `applications` can change the dose bounds of: each session record,
    /// and the session each dose record is attached to. Called before the merge too, so a session
    /// that loses a dose to a deletion or a move is counted.
    func sessionsTouched(by applications: [SyncApplication]) throws -> Set<UUID> {
        var sessionIDs: Set<UUID> = []
        var doseIDs: [UUID] = []
        for application in applications {
            switch application.record.type {
            case Session.syncType:
                sessionIDs.insert(application.record.id)
            case DoseEntry.syncType:
                doseIDs.append(application.record.id)
            default:
                break
            }
        }
        if !doseIDs.isEmpty {
            for dose in try DoseEntry.fetchForSync(doseIDs, in: context) {
                if let id = dose.session?.id { sessionIDs.insert(id) }
            }
        }
        return sessionIDs
    }

    /// Sets each touched session's bounds from its live doses after a remote merge. `startDate` is
    /// synced, so it only widens: min-widening converges and never overwrites a narrower start a
    /// device chose. `lastDoseDate` is local, so it is the latest live dose exactly; a session with
    /// no live dose here keeps both, as ``Session/refreshDoseBounds()`` does.
    func refreshSessionBounds(_ sessionIDs: Set<UUID>) throws {
        guard !sessionIDs.isEmpty else { return }
        for session in try Session.fetchForSync(Array(sessionIDs), in: context) {
            let live = (session.doses ?? []).filter { !$0.isDeleted }
            guard let earliest = live.map(\.timestamp).min(), let latest = live.map(\.timestamp).max() else { continue }
            if earliest < session.startDate { session.startDate = earliest }
            if session.lastDoseDate != latest { session.lastDoseDate = latest }
        }
    }

    private func write(
        _ values: [String: SyncValue], into record: any SyncRecord, key: SyncRecordKey, replica: inout SyncReplica,
    ) throws {
        func open<Model: SyncRecord>(_ model: Model) throws {
            for field in Model.syncFields {
                guard let value = values[field.name], !field.write(model, value) else { continue }
                replica.markUnapplied(key, field: field.name, storeValue: field.read(model), mergedValue: value, target: nil)
            }
            for reference in Model.syncReferences {
                guard let value = values[reference.name] else { continue }
                try write(value, to: reference, of: model, key: key, replica: &replica)
            }
        }
        try open(record)
    }

    private func write<Model: SyncRecord>(
        _ value: SyncValue, to reference: SyncReference<Model>, of model: Model, key: SyncRecordKey,
        replica: inout SyncReplica,
    ) throws {
        let target = value.uuidValue.map { SyncRecordKey(type: reference.targetType, id: $0) }
        let found = try target.flatMap(fetch)
        guard reference.write(model, found) else {
            replica.markUnapplied(
                key, field: reference.name, storeValue: storeValue(of: reference, in: model), mergedValue: nil, target: nil,
            )
            return
        }
        if let target, found == nil {
            replica.markUnapplied(key, field: reference.name, storeValue: .null, mergedValue: nil, target: target)
        } else if target == nil, value != .null {
            replica.markUnapplied(key, field: reference.name, storeValue: .null, mergedValue: nil, target: nil)
        }
    }

    /// Sets every reference that was waiting for `target`, now that it is in the store.
    private func linkWaiting(on target: SyncRecordKey, to record: any SyncRecord, replica: inout SyncReplica) throws {
        for ref in replica.takeWaiting(on: target) {
            guard let waiting = try fetch(ref.record) else { continue }
            func open<Model: SyncRecord>(_ model: Model) {
                guard let reference = Model.syncReferences.first(where: { $0.name == ref.field }) else { return }
                if !reference.write(model, record) {
                    replica.markUnapplied(
                        ref.record, field: ref.field, storeValue: storeValue(of: reference, in: model), mergedValue: nil,
                        target: nil,
                    )
                }
            }
            open(waiting)
        }
    }

    private func storeValue<Model>(of reference: SyncReference<Model>, in model: Model) -> SyncValue {
        reference.read(model).map(SyncValue.uuid) ?? .null
    }

    private func fetch(_ key: SyncRecordKey) throws -> any SyncRecord? {
        guard let type = Self.recordTypes.first(where: { $0.syncType == key.type }) else { return nil }
        return try type.fetchForSync([key.id], in: context).first
    }
}
