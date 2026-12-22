import Foundation

/// Two devices find and repair what one has that the other lacks, whatever was lost on the way:
/// a batch the relay dropped after 30 days, one scoped to someone else, or a device that is new.
///
/// The exchange is hash-based anti-entropy, as in Dynamo (DeCandia et al., SOSP 2007) and
/// Cassandra's repair, two levels deep: every record has a fingerprint of its key and merged
/// state, and records fall into 256 buckets by key, each printed as the XOR of its records.
/// 1. The initiator sends its 256 bucket fingerprints.
/// 2. The responder answers with per-record fingerprints for the buckets that differ.
/// 3. The initiator sends the full state of the records that differ, and asks for the
///    responder's.
/// 4. The responder sends those.
///
/// Merging is idempotent and order-free, so state crosses as ordinary changes carrying their
/// original readings. A device in sync with its peer sends one message and gets an empty answer.
nonisolated enum SyncReconcile {
    static let bucketCount = 256
    /// Records per state message, so a first copy to a new device travels in pieces.
    static let recordsPerMessage = 200

    enum Message: Hashable, Codable, Sendable {
        case summary(Summary)
        case prints(Prints)
        case state(State)
    }

    /// Step 1: the sender's bucket fingerprints over the record types both sides compare.
    struct Summary: Hashable, Codable, Sendable {
        let journal: UUID
        let device: SyncDeviceID
        /// The record types the sender syncs. Each side compares only the types both sync, so an
        /// older build's missing types never read as a difference.
        let types: [String]
        let buckets: [SyncFingerprint]
        /// The one device this is for. A device refuses a step addressed to another.
        var recipient: SyncDeviceID?
    }

    /// Step 2: per-record fingerprints for the buckets that differ.
    struct Prints: Hashable, Codable, Sendable {
        let journal: UUID
        let device: SyncDeviceID
        let types: [String]
        let buckets: [Int]
        let records: [RecordPrint]
        var recipient: SyncDeviceID?
        /// Set when more buckets differ than one message holds: these are the first of them, and
        /// the initiator starts another round once this one is done.
        var more: Bool?
    }

    struct RecordPrint: Hashable, Codable, Sendable {
        let record: SyncRecordKey
        let fingerprint: SyncFingerprint
    }

    /// Steps 3 and 4: records' full state as changes, and the records the sender wants back.
    struct State: Hashable, Codable, Sendable {
        let journal: UUID
        let device: SyncDeviceID
        let changes: [SyncChange]
        let requested: [SyncRecordKey]
        var recipient: SyncDeviceID?
        /// Set on every piece of a reply but the last.
        var more: Bool?
    }

    /// The bucket a record falls in: the top byte of its key's FNV-1a.
    static func bucket(of key: SyncRecordKey) -> Int {
        Int(fnv(keyBytes(key)) >> 56)
    }

    static func keyBytes(_ key: SyncRecordKey) -> Data {
        var bytes = Data()
        bytes.appendLengthPrefixed(Data(key.type.utf8))
        bytes.appendUUID(key.id)
        return bytes
    }

    static func fnv(_ bytes: Data) -> UInt64 {
        bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }
}

/// A 64-bit fingerprint. It travels as hex, since a JSON number past 2^53 is not read back
/// exactly everywhere.
nonisolated struct SyncFingerprint: Hashable, Codable, Sendable, CustomStringConvertible {
    let rawValue: UInt64

    init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let value = UInt64(text, radix: 16), text == String(value, radix: 16) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a fingerprint"))
        }
        rawValue = value
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(String(rawValue, radix: 16))
    }

    var description: String {
        String(rawValue, radix: 16)
    }
}

nonisolated extension SyncReconcile.Message {
    var sender: SyncDeviceID {
        switch self {
        case let .summary(summary): summary.device
        case let .prints(prints): prints.device
        case let .state(state): state.device
        }
    }

    var recipient: SyncDeviceID? {
        switch self {
        case let .summary(summary): summary.recipient
        case let .prints(prints): prints.recipient
        case let .state(state): state.recipient
        }
    }
}

// MARK: - Fingerprints

nonisolated extension SyncLedger.Entry {
    /// The fingerprint of the record's key and of what two devices that merged the same changes
    /// agree on. The key is in every print, so two records never cancel out in their bucket's XOR.
    /// A deleted record prints its key and the fact of deletion alone: two owner devices can delete
    /// it at different readings, and one device may never have seen its creation. What could not
    /// be written to this device's store (``unapplied``) is local and left out.
    func fingerprint(of key: SyncRecordKey) -> UInt64 {
        var bytes = SyncReconcile.keyBytes(key)
        guard deleted == nil else {
            bytes.append(0xDE)
            return SyncReconcile.fnv(bytes)
        }
        bytes.append(0x01)
        bytes.appendStamp(created)
        bytes.appendUUID(author)
        bytes.appendStamp(hidden)
        for (name, state) in fields.sorted(by: { $0.key < $1.key }) {
            bytes.appendLengthPrefixed(Data(name.utf8))
            bytes.appendBigEndian(state.digest)
            bytes.appendStamp(state.stamp)
        }
        for (person, writes) in writes.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            bytes.append(0x02)
            bytes.appendUUID(person)
            for (name, write) in writes.sorted(by: { $0.key < $1.key }) {
                bytes.appendLengthPrefixed(Data(name.utf8))
                bytes.appendBigEndian(write.value.digest)
                bytes.appendStamp(write.stamp)
            }
        }
        for (person, stamp) in deletions.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            bytes.append(0x03)
            bytes.appendUUID(person)
            bytes.appendStamp(stamp)
        }
        return SyncReconcile.fnv(bytes)
    }
}

nonisolated extension SyncLedger {
    /// Every record of these types with its fingerprint.
    func fingerprints(types: Set<String>) -> [SyncRecordKey: UInt64] {
        var prints: [SyncRecordKey: UInt64] = [:]
        for (key, entry) in records where types.contains(key.type) && (entry.created != nil || entry.deleted != nil) {
            prints[key] = entry.fingerprint(of: key)
        }
        return prints
    }

    /// The XOR of each bucket's record fingerprints.
    func bucketPrints(types: Set<String>) -> [UInt64] {
        var buckets = [UInt64](repeating: 0, count: SyncReconcile.bucketCount)
        for (key, print) in fingerprints(types: types) {
            buckets[SyncReconcile.bucket(of: key)] ^= print
        }
        return buckets
    }
}

// MARK: - The exchange

nonisolated extension SyncReconcile {
    /// Step 1, from the device starting a reconciliation with `peer`.
    static func summary(of replica: SyncReplica, to peer: SyncDeviceID?, types: Set<String>) -> Message {
        .summary(Summary(
            journal: replica.journal, device: replica.device, types: types.sorted(),
            buckets: replica.ledger.bucketPrints(types: types).map(SyncFingerprint.init), recipient: peer,
        ))
    }

    /// Step 2: the per-record fingerprints of the buckets that differ: none when the two agree,
    /// which tells the sender so.
    /// When the two sides sync different record types, the sender's buckets cover types this
    /// device cannot compare, so the answer is this device's own summary over the types both
    /// sync, and the exchange goes on from there the other way round.
    static func answer(_ summary: Summary, from replica: SyncReplica, types: Set<String>) -> Message? {
        guard summary.journal == replica.journal, summary.buckets.count == bucketCount else { return nil }
        let common = types.intersection(summary.types)
        guard common == Set(summary.types) else {
            return .summary(Summary(
                journal: replica.journal, device: replica.device, types: common.sorted(),
                buckets: replica.ledger.bucketPrints(types: common).map(SyncFingerprint.init), recipient: summary.device,
            ))
        }
        let mine = replica.ledger.bucketPrints(types: common)
        let differing = (0 ..< bucketCount).filter { mine[$0] != summary.buckets[$0].rawValue }
        let wanted = Set(differing)
        var byBucket: [Int: [RecordPrint]] = [:]
        for (key, print) in replica.ledger.fingerprints(types: common) where wanted.contains(bucket(of: key)) {
            byBucket[bucket(of: key), default: []].append(RecordPrint(record: key, fingerprint: SyncFingerprint(print)))
        }
        // Whole buckets, lowest first, as many as one message holds; at least one.
        var buckets: [Int] = []
        var records: [RecordPrint] = []
        var used = 0
        for bucket in differing {
            let prints = byBucket[bucket] ?? []
            let size = prints.reduce(4) { $0 + SyncPayloadBudget.size(of: $1) }
            if !buckets.isEmpty, used + size > SyncPayloadBudget.bytes - SyncPayloadBudget.margin { break }
            buckets.append(bucket)
            records += prints
            used += size
        }
        return .prints(Prints(
            journal: replica.journal, device: replica.device, types: common.sorted(), buckets: buckets,
            records: records.sorted { $0.record < $1.record }, recipient: summary.device,
            more: buckets.count < differing.count ? true : nil,
        ))
    }

    /// Step 3: which records differ between this device and the peer's prints. This device sends
    /// its state of each and asks for the peer's.
    static func differences(_ prints: Prints, from replica: SyncReplica, types: Set<String>) -> (send: [SyncRecordKey], request: [SyncRecordKey]) {
        guard prints.journal == replica.journal else { return ([], []) }
        let common = types.intersection(prints.types)
        let buckets = Set(prints.buckets.filter { (0 ..< bucketCount).contains($0) })
        let mine = replica.ledger.fingerprints(types: common).filter { buckets.contains(bucket(of: $0.key)) }
        var theirs: [SyncRecordKey: UInt64] = [:]
        for print in prints.records where common.contains(print.record.type) && buckets.contains(bucket(of: print.record)) {
            theirs[print.record] = print.fingerprint.rawValue
        }
        let send = mine.filter { theirs[$0.key] != $0.value }.keys.sorted()
        let request = theirs.filter { mine[$0.key] != $0.value }.keys.sorted()
        return (send, request)
    }

    /// The state messages carrying `keys`, in pieces of at most ``recordsPerMessage`` records
    /// and ``SyncPayloadBudget/bytes``. `requested` rides on the last piece, or on one of its own
    /// when it would not fit there, so the peer answers once it has everything.
    static func stateMessages(
        for keys: [SyncRecordKey], requested: [SyncRecordKey], replica: SyncReplica,
        observed: [SyncRecordKey: [String: SyncValue]?], to peer: SyncDeviceID? = nil,
    ) -> [Message] {
        let changes = keys.flatMap { replica.ledger.stateChanges(of: $0, storeValues: observed[$0] ?? nil) }
        let budget = SyncPayloadBudget.bytes - SyncPayloadBudget.margin
        var pieces = SyncPayloadBudget.pieces(changes, budget: budget, count: recordsPerMessage)
        let requestedSize = requested.reduce(0) { $0 + SyncPayloadBudget.size(of: $1) }
        let lastSize = pieces.last?.reduce(0) { $0 + SyncPayloadBudget.size(of: $1) } ?? 0
        if pieces.isEmpty || (!requested.isEmpty && lastSize + requestedSize > budget) { pieces.append([]) }
        return pieces.enumerated().map { index, piece in
            let last = index == pieces.count - 1
            return .state(State(
                journal: replica.journal, device: replica.device, changes: piece,
                requested: last ? requested : [], recipient: peer, more: last ? nil : true,
            ))
        }
    }
}

// MARK: - A record's state as changes

nonisolated extension SyncLedger {
    /// A record's merged state as changes that, merged anywhere, rebuild it: one per person whose
    /// writes it keeps, each with its original readings. Values come from the store; a field whose
    /// stored value no longer matches the ledger is left out, unless the ledger kept the merged
    /// value. A record created by the owner keeps only the owner's writes, as digests, so its
    /// values must come from `storeValues`.
    func stateChanges(of key: SyncRecordKey, storeValues: [String: SyncValue]?) -> [SyncChange] {
        guard let entry = records[key] else { return [] }
        if let deleted = entry.deleted {
            return [SyncChange(record: key, deleted: deleted)]
        }
        guard entry.created != nil else { return [] }
        if entry.writes.isEmpty, entry.deletions.isEmpty {
            var fields: [String: SyncFieldWrite] = [:]
            for (name, state) in entry.fields {
                if let value = mergedValue(of: name, in: entry, storeValue: storeValues?[name]), value.digest == state.digest {
                    fields[name] = SyncFieldWrite(value: value, stamp: state.stamp)
                }
            }
            return [SyncChange(record: key, fields: fields, created: entry.created)]
        }
        let people = Set(entry.writes.keys).union(entry.deletions.keys).union([entry.author].compactMap(\.self))
        return people.sorted { $0.uuidString < $1.uuidString }.map { person in
            SyncChange(
                record: key, fields: entry.writes[person] ?? [:],
                created: entry.author == person ? entry.created : nil, deleted: entry.deletions[person],
            )
        }
    }

    private func mergedValue(of field: String, in entry: Entry, storeValue: SyncValue?) -> SyncValue? {
        if let unapplied = entry.unapplied[field] {
            if let target = unapplied.target { return .uuid(target.id) }
            return unapplied.value
        }
        return storeValue
    }
}

// MARK: - Merging state from a peer

nonisolated extension SyncReplica {
    /// What merging a peer's state did.
    struct StateOutcome: Hashable, Sendable {
        var applications: [SyncApplication] = []
        /// Changes from a device not admitted yet, or with a reading too far ahead: keep the
        /// message and try again later.
        var deferred = 0
        /// Changes the forwarding or write rule refused.
        var refused = 0
    }

    /// Merges a peer's state. Each change must carry the writes of one person. An owner device
    /// may forward anyone's writes, since the owner may change anything anyway; a linked person's
    /// device forwards only their own, so it can never pass off a write as the owner's. A change
    /// an owner device forwards whose devices are all unknown here, a linked person's devices the
    /// links record no longer lists, is the writer's its record id is bound to
    /// (``SyncAuthorship``).
    mutating func mergeState(_ state: SyncReconcile.State, from forwarder: SyncDeviceID, membership: SyncMembership, now: Int64) -> StateOutcome {
        var outcome = StateOutcome()
        guard state.journal == journal, state.device == forwarder, forwarder != device,
              membership.devices[forwarder]?.retired != true
        else {
            outcome.refused = state.changes.count
            return outcome
        }
        guard let forwardedBy = membership.devices[forwarder]?.person else {
            outcome.deferred = state.changes.count
            return outcome
        }
        for change in state.changes {
            var people = Set(change.stamps.map { membership.devices[$0.device]?.person })
            if people.contains(nil), forwardedBy == membership.owner,
               let writer = SyncAuthorship.author(of: change.record.id, among: membership.writers),
               people.allSatisfy({ $0 == nil || $0 == writer }) {
                people = [writer]
            }
            guard people.count == 1, let only = people.first, let person = only else {
                if people.contains(nil) { outcome.deferred += 1 } else { outcome.refused += 1 }
                continue
            }
            guard forwardedBy == membership.owner || forwardedBy == person,
                  change.stamps.allSatisfy({ $0.counter < HybridClock.maxCounter })
            else {
                outcome.refused += 1
                continue
            }
            switch merge(change, by: person, membership: membership, now: now) {
            case nil: outcome.deferred += 1
            case .refused: outcome.refused += 1
            case let .applied(application): outcome.applications += [application].compactMap(\.self)
            }
        }
        return outcome
    }
}

nonisolated extension Data {
    mutating func appendUUID(_ uuid: UUID?) {
        guard let uuid else {
            append(0)
            return
        }
        append(1)
        Swift.withUnsafeBytes(of: uuid.uuid) { append(contentsOf: $0) }
    }

    mutating func appendStamp(_ stamp: HybridTimestamp?) {
        guard let stamp else {
            append(0)
            return
        }
        append(1)
        appendBigEndian(UInt64(bitPattern: stamp.millis))
        appendBigEndian(UInt64(stamp.counter))
        appendUUID(stamp.device.rawValue)
    }
}
