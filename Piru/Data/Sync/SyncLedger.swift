import Foundation

/// What a merged change asks of the local store.
nonisolated enum SyncApplication: Hashable, Codable, Sendable {
    /// Make the record with these values: every field it has.
    case create(SyncRecordKey, [String: SyncValue])
    /// Set these fields on the existing record.
    case update(SyncRecordKey, [String: SyncValue])
    /// Remove the record. The store's own side effects (a cascade, a cleared reference) are
    /// captured at `stamp`, so they never outrank a write made after the deletion.
    case delete(SyncRecordKey, HybridTimestamp)

    var record: SyncRecordKey {
        switch self {
        case let .create(key, _), let .update(key, _), let .delete(key, _): key
        }
    }
}

/// The local writes one capture pass found.
nonisolated struct SyncCapture: Hashable, Sendable {
    var changes: [SyncChange] = []
    /// Records still in the local store that a merged deletion removed. The store deletes them;
    /// they are never sent as new records.
    var staleRecords: [SyncRecordKey] = []
    /// Records edited here that this device's person may not change. Nothing is sent for them.
    var refusedRecords: [SyncRecordKey] = []
}

/// A reference cleared because a merged deletion removed its target, and that deletion's reading.
nonisolated struct SyncCause: Hashable, Codable, Sendable {
    let stamp: HybridTimestamp
    let field: String
}

/// One field of one record.
nonisolated struct SyncFieldRef: Hashable, Codable, Sendable {
    let record: SyncRecordKey
    let field: String
}

/// This device's account of every synced record: per field, the digest of the value it holds and
/// the clock reading that wrote it. Capture compares the store against it to find local writes;
/// merge compares incoming writes against it to pick each field's winner: the latest reading,
/// then the larger digest for one reading, so devices that have seen the same changes hold the
/// same values whatever order the changes arrived in.
///
/// Who may write a record follows from its creation: the owner's devices may change anything; a
/// linked person may change a record only while it is theirs, and only one whose id is bound to
/// them (``SyncAuthorship``), so no linked writer takes another's record. Until an owner device has created a
/// record, every write to it is kept per person with its value, and the values the store holds are
/// rebuilt from the writes the current author allows. An owner's creation outranks a linked
/// person's claim and selects the owner's writes for the ledger.
nonisolated struct SyncLedger: Hashable, Codable, Sendable {
    struct FieldState: Hashable, Codable, Sendable {
        var digest: UInt64
        var stamp: HybridTimestamp

        init(_ write: SyncFieldWrite) {
            digest = write.value.digest
            stamp = write.stamp
        }
    }

    /// A merged value the store could not take: a reference to a record not here yet, or a
    /// value this build cannot represent (a route a newer build added). Capture compares the
    /// store against what it held after the attempt rather than the merged value, so the stand-in
    /// is sent only once someone edits it, and never reverts the merged value on other devices.
    struct Unapplied: Hashable, Codable, Sendable {
        var storeDigest: UInt64
        /// The merged value, for a later build that can hold it.
        var value: SyncValue?
        /// The record a reference names; the field is set once that record arrives.
        var target: SyncRecordKey?
    }

    struct Entry: Hashable, Codable, Sendable {
        /// The values the store holds, as digests.
        var fields: [String: FieldState] = [:]
        /// The creation that makes the author: an owner's beats a linked person's whatever the
        /// readings say, since a device picks its own readings; between equals the earlier wins.
        var created: HybridTimestamp?
        /// The person whose device made ``created``.
        var author: UUID?
        /// The owner's deletion: final, since record ids are never reused.
        var deleted: HybridTimestamp?
        /// A linked person's deletion of their own record. It stands while they are the author.
        var hidden: HybridTimestamp?
        /// Every write per person, kept while no owner device has created the record.
        var writes: [UUID: [String: SyncFieldWrite]] = [:]
        /// Every deletion per person, kept on the same terms.
        var deletions: [UUID: HybridTimestamp] = [:]
        /// Fields whose merged value the store could not take, by field name.
        var unapplied: [String: Unapplied] = [:]

        var isLive: Bool {
            created != nil && deleted == nil && hidden == nil
        }

        var isGone: Bool {
            deleted != nil || hidden != nil
        }
    }

    private(set) var records: [SyncRecordKey: Entry] = [:]
    /// The reference fields waiting on each target, from every entry's ``Entry/unapplied``.
    private(set) var waiting: [SyncRecordKey: Set<SyncFieldRef>] = [:]
    /// Records changed since the last ``takeChanged()``: what a save of the ledger must write.
    private var changed: Set<SyncRecordKey> = []

    init() {}

    /// A ledger holding `records`, as a save left them.
    init(records: [SyncRecordKey: Entry]) {
        self.records = records
        for (key, entry) in records {
            for (field, unapplied) in entry.unapplied {
                if let target = unapplied.target {
                    waiting[target, default: []].insert(SyncFieldRef(record: key, field: field))
                }
            }
        }
    }

    subscript(key: SyncRecordKey) -> Entry? {
        records[key]
    }

    /// The ids among `ids` whose record of one of `types` was deleted: a tombstone, which
    /// outlasts the record and every later write to it.
    func gone(_ ids: some Sequence<UUID>, of types: [String]) -> Set<UUID> {
        Set(ids.filter { id in types.contains { records[SyncRecordKey(type: $0, id: id)]?.isGone == true } })
    }

    /// The records changed since the last call, each with its entry now.
    mutating func takeChanged() -> [SyncRecordKey: Entry] {
        defer { changed = [] }
        return Dictionary(uniqueKeysWithValues: changed.compactMap { key in records[key].map { (key, $0) } })
    }

    /// Marks records as changed again, after a save of them failed.
    mutating func restoreChanged(_ keys: some Sequence<SyncRecordKey>) {
        changed.formUnion(keys)
    }

    private mutating func put(_ entry: Entry, at key: SyncRecordKey) {
        records[key] = entry
        changed.insert(key)
    }

    // The ledger is its records: the waiting index follows from them, and which records changed
    // since the last save is bookkeeping that never travels.
    private enum CodingKeys: String, CodingKey {
        case records
    }

    init(from decoder: any Decoder) throws {
        try self.init(records: decoder.container(keyedBy: CodingKeys.self).decode([SyncRecordKey: Entry].self, forKey: .records))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(records, forKey: .records)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.records == rhs.records
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(records)
    }

    /// Live records of these types, for telling which ones a full scan of the store no longer finds.
    func liveRecords(ofTypes types: Set<String>) -> Set<SyncRecordKey> {
        Set(records.lazy.filter { types.contains($0.key.type) && $0.value.isLive }.map(\.key))
    }
}

// MARK: - Merge

nonisolated extension SyncLedger {
    enum MergeResult: Hashable, Sendable {
        case applied(SyncApplication?)
        /// The sender's person may not make this change, now or later.
        case refused
    }

    /// Folds a change by `person` into the ledger and says what the store must do: `nil` when
    /// nothing it holds changes (every write lost to a later one, the record is gone, or its
    /// creation has not arrived).
    mutating func merge(_ change: SyncChange, by person: UUID, in membership: SyncMembership) -> MergeResult {
        let key = change.record
        var entry = records[key] ?? Entry()
        guard entry.deleted == nil else { return .applied(nil) }
        let before = entry
        let isOwner = person == membership.owner
        guard isOwner || membership.writers.contains(person) else { return .refused }
        guard isOwner || SyncMembership.linkedRecordTypes.contains(key.type) else { return .refused }
        // A linked person writes only records whose id is bound to them (``SyncAuthorship``).
        guard isOwner || SyncAuthorship.isBound(key.id, to: person) else { return .refused }
        if entry.author == membership.owner {
            guard isOwner else { return .refused }
            return .applied(mergeOwned(change, into: &entry, key))
        }
        if let created = change.created, Self.outranks(created, by: person, entry, owner: membership.owner) {
            entry.created = created
            entry.author = person
        }
        if let deleted = change.deleted {
            entry.deletions[person] = min(entry.deletions[person] ?? deleted, deleted)
        }
        for (name, write) in change.fields where entry.writes[person]?[name].map({ write.outranks(stamp: $0.stamp, digest: $0.value.digest) }) ?? true {
            entry.writes[person, default: [:]][name] = write
        }
        return .applied(rebuild(&entry, key, from: before, owner: membership.owner))
    }

    private static func outranks(_ created: HybridTimestamp, by person: UUID, _ entry: Entry, owner: UUID) -> Bool {
        guard let current = entry.created, let author = entry.author else { return true }
        let isOwner = person == owner, currentIsOwner = author == owner
        return isOwner == currentIsOwner ? created < current : isOwner
    }

    /// A record the owner created: only owner devices write it, latest reading per field wins.
    private mutating func mergeOwned(_ change: SyncChange, into entry: inout Entry, _ key: SyncRecordKey) -> SyncApplication? {
        if let deleted = change.deleted {
            let wasLive = entry.isLive
            markDeleted(key, at: deleted)
            return wasLive ? .delete(key, deleted) : nil
        }
        if let created = change.created, let current = entry.created, created < current {
            entry.created = created
        }
        let winners = change.fields.filter { name, write in entry.fields[name].map { write.outranks(stamp: $0.stamp, digest: $0.digest) } ?? true }
        for (name, write) in winners {
            entry.fields[name] = FieldState(write)
            clearUnapplied(&entry, key, field: name)
        }
        put(entry, at: key)
        return winners.isEmpty ? nil : .update(key, winners.mapValues(\.value))
    }

    /// Recomputes what the store holds from the writes the author allows: the owner's and the
    /// author's own.
    private mutating func rebuild(
        _ entry: inout Entry, _ key: SyncRecordKey, from previous: Entry, owner: UUID,
    ) -> SyncApplication? {
        let wasLive = previous.isLive
        let before = previous.fields
        if let ownerDeletion = entry.deletions[owner] {
            markDeleted(key, at: ownerDeletion)
            return wasLive ? .delete(key, ownerDeletion) : nil
        }
        guard let author = entry.author else {
            put(entry, at: key)
            return nil
        }
        var view: [String: SyncFieldWrite] = [:]
        for person in Set([owner, author]) {
            for (name, write) in entry.writes[person] ?? [:] where view[name].map({ write.outranks(stamp: $0.stamp, digest: $0.value.digest) }) ?? true {
                view[name] = write
            }
        }
        entry.fields = view.mapValues(FieldState.init)
        entry.hidden = author == owner ? nil : entry.deletions[author]
        for (name, state) in before where entry.fields[name] != state {
            let storeDigest = entry.unapplied[name]?.storeDigest ?? state.digest
            clearUnapplied(&entry, key, field: name)
            if entry.fields[name] == nil, wasLive {
                entry.unapplied[name] = Unapplied(storeDigest: storeDigest)
            }
        }
        if author == owner {
            entry.writes = [:]
            entry.deletions = [:]
        }
        put(entry, at: key)
        if !entry.isLive {
            return wasLive ? entry.hidden.map { .delete(key, $0) } : nil
        }
        guard wasLive else { return .create(key, view.mapValues(\.value)) }
        let changed = view.filter { before[$0.key] != FieldState($0.value) }
        return changed.isEmpty ? nil : .update(key, changed.mapValues(\.value))
    }

    /// The fields a tombstone keeps, by record type: what routes a deletion to the `.sessions`
    /// readers who hold the record (``SyncEngine/sharedSessionRecords(for:includeDeleted:)``). A
    /// deleted entry's fingerprint reads none of its fields, so keeping these changes no catch-up.
    static let routingFields: [String: Set<String>] = [
        "session": ["sharedExperienceID"],
        "dose": ["session"],
        "sessionNote": ["session"],
        "sessionAudience": ["session", "person"],
    ]

    private mutating func markDeleted(_ key: SyncRecordKey, at stamp: HybridTimestamp) {
        var entry = records[key] ?? Entry()
        for name in Array(entry.unapplied.keys) {
            clearUnapplied(&entry, key, field: name)
        }
        var tombstone = Entry(created: entry.created, author: entry.author, deleted: stamp)
        let routing = Self.routingFields[key.type] ?? []
        tombstone.fields = entry.fields.filter { routing.contains($0.key) }
        put(tombstone, at: key)
    }
}

// MARK: - Capture

nonisolated extension SyncLedger {
    /// Turns the store's current state of some records into the changes to send. `observed`
    /// holds each record's fields, or `nil` for a record no longer in the store. A record the
    /// ledger does not know is a creation; a known one sends only the fields whose value changed,
    /// all stamped with one reading. Each change is merged here as if received, so the write rule
    /// applies to this device's own edits too.
    ///
    /// A record in `causes` had a reference cleared by a merged deletion. That field is stamped
    /// with the deletion's reading, so it never outranks a write made after the deletion; every
    /// other field it changed is the user's own edit and gets a new reading.
    mutating func capture(
        _ observed: [SyncRecordKey: [String: SyncValue]?], membership: SyncMembership, clock: inout HybridClock,
        now: Int64, causes: [SyncRecordKey: SyncCause] = [:],
    ) -> SyncCapture {
        var capture = SyncCapture()
        guard let person = membership.devices[clock.device]?.person else { return capture }
        for key in observed.keys.sorted() {
            let entry = records[key] ?? Entry()
            let fields = observed[key] ?? nil
            if entry.isGone {
                if fields != nil { capture.staleRecords.append(key) }
                continue
            }
            guard var change = localChange(key, fields, entry: entry, stamp: clock.tick(now: now)) else { continue }
            if let cause = causes[key], let write = change.fields[cause.field] {
                let stamp = HybridTimestamp(millis: cause.stamp.millis, counter: cause.stamp.counter, device: clock.device)
                change.fields[cause.field] = SyncFieldWrite(value: write.value, stamp: stamp)
            }
            switch merge(change, by: person, in: membership) {
            case .refused:
                capture.refusedRecords.append(key)
                holdLocal(change)
            case .applied:
                capture.changes.append(change)
                holdLosers(of: change)
            }
        }
        return capture
    }

    private func localChange(
        _ key: SyncRecordKey, _ fields: [String: SyncValue]?, entry: Entry, stamp: @autoclosure () -> HybridTimestamp,
    ) -> SyncChange? {
        guard let fields else {
            return entry.isLive ? SyncChange(record: key, deleted: stamp()) : nil
        }
        let isCreation = entry.created == nil
        let changed = fields.filter { name, value in
            isCreation || value.digest != (entry.unapplied[name]?.storeDigest ?? entry.fields[name]?.digest)
        }
        guard !changed.isEmpty else { return nil }
        let stamp = stamp()
        return SyncChange(
            record: key, fields: changed.mapValues { SyncFieldWrite(value: $0, stamp: stamp) },
            created: isCreation ? stamp : nil,
        )
    }

    /// Keeps a refused local edit from being found again on every pass.
    private mutating func holdLocal(_ change: SyncChange) {
        for (name, write) in change.fields {
            markUnapplied(change.record, field: name, storeValue: write.value, mergedValue: nil, target: nil)
        }
    }

    /// A side-effect write stamped with an older reading can lose to a later write already
    /// merged; the store keeps its value as a stand-in rather than sending it again.
    private mutating func holdLosers(of change: SyncChange) {
        for (name, write) in change.fields where records[change.record]?.fields[name] != FieldState(write) {
            markUnapplied(change.record, field: name, storeValue: write.value, mergedValue: nil, target: nil)
        }
    }
}

// MARK: - Values the store could not take

nonisolated extension SyncLedger {
    /// Notes that the store holds `storeValue` in place of the merged value of `field`: because
    /// it names `target`, which the store does not have yet, or because this build cannot
    /// represent `mergedValue`.
    mutating func markUnapplied(
        _ record: SyncRecordKey, field: String, storeValue: SyncValue, mergedValue: SyncValue?, target: SyncRecordKey?,
    ) {
        guard var entry = records[record], entry.isLive else { return }
        clearUnapplied(&entry, record, field: field)
        entry.unapplied[field] = Unapplied(storeDigest: storeValue.digest, value: mergedValue, target: target)
        put(entry, at: record)
        if let target {
            waiting[target, default: []].insert(SyncFieldRef(record: record, field: field))
        }
    }

    /// The reference fields waiting on `target`, now that the store has it, cleared from the
    /// ledger. The caller sets each one.
    mutating func takeWaiting(on target: SyncRecordKey) -> [SyncFieldRef] {
        let refs = waiting.removeValue(forKey: target) ?? []
        for ref in refs {
            if var entry = records[ref.record] {
                entry.unapplied[ref.field] = nil
                put(entry, at: ref.record)
            }
        }
        return refs.sorted { ($0.record, $0.field) < ($1.record, $1.field) }
    }

    /// Merged values the store could not hold, for a build that may now hold them.
    var unappliedValues: [(ref: SyncFieldRef, value: SyncValue)] {
        records.flatMap { key, entry in
            entry.unapplied.compactMap { name, unapplied in
                unapplied.value.map { (SyncFieldRef(record: key, field: name), $0) }
            }
        }
    }

    /// Forgets that `ref` was unapplied, once the store holds its merged value.
    mutating func clearUnapplied(_ ref: SyncFieldRef) {
        guard var entry = records[ref.record] else { return }
        clearUnapplied(&entry, ref.record, field: ref.field)
        put(entry, at: ref.record)
    }

    private mutating func clearUnapplied(_ entry: inout Entry, _ record: SyncRecordKey, field: String) {
        guard let target = entry.unapplied.removeValue(forKey: field)?.target else { return }
        waiting[target]?.remove(SyncFieldRef(record: record, field: field))
        if waiting[target]?.isEmpty == true { waiting[target] = nil }
    }
}
