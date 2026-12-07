import CryptoKit
import Foundation

/// One signed statement about a journal's devices: the journal founded by its first device, a
/// device admitted, or a device removed. Each is signed by the device that makes it, under the
/// membership context, and names every statement that device held when it signed (`seen`), which
/// is what lets a removal say which of the removed device's statements stand. An admission may
/// instead be signed by the journal's admission key (``SyncAdmissionKey``), which the founding
/// statement and each `rekey` name, and every removal retires.
nonisolated struct SyncMembershipStatement: Hashable, Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// The journal's first device, signed by itself. A record trusts exactly one: its anchor.
        case found
        case admit
        case remove
        /// A fresh admission key, signed by an active device about itself: Turn On Automatic
        /// Joining, after a removal retired the journal's key.
        case rekey
    }

    let kind: Kind
    let journal: UUID
    /// The device the statement is about.
    let device: SyncDeviceID
    /// The signing device. For `found` it is `device` itself; for an admission signed by an
    /// admission key it is that key's ``SyncDeviceID/admission(_:)`` id.
    let signer: SyncDeviceID
    /// The person the device belongs to (`found`, `admit`).
    var person: UUID?
    /// Ed25519, raw representation (`found`, `admit`).
    var signingKey: Data?
    /// X25519, raw representation (`found`, `admit`).
    var agreementKey: Data?
    /// The device's own name for itself, as its owner sees it in the device list.
    var name: String?
    /// `iOS`, `macOS`, `Android`, …: what the device list shows beside the name.
    var platform: String?
    /// The admission key that `found` or `rekey` makes current: Ed25519, raw
    /// representation.
    var admissionKey: Data?
    /// X25519 beside ``admissionKey``, raw representation: what a device joining with the key
    /// seals its admission from.
    var admissionAgreementKey: Data?
    /// The signer's wall clock in milliseconds. Shown as the added date; never ordered by.
    let at: Int64
    /// Ids of the statements the signer's record held when it signed, sorted.
    let seen: [String]
}

/// A statement as it travels and is stored: the canonical encoding and the signer's signature
/// over the membership context and those bytes.
nonisolated struct SignedSyncMembershipStatement: Hashable, Codable, Sendable {
    static let signingContext = Data("glass.kagerou.piru.sync.membership.v1\n".utf8)

    let payload: Data
    let signature: Data

    /// The statement's name in `seen` lists: base64url SHA-256 of the payload.
    var id: String {
        Data(SHA256.hash(data: payload)).base64URLEncoded
    }

    static func sign(_ statement: SyncMembershipStatement, with key: Curve25519.Signing.PrivateKey) throws -> Self {
        let payload = try canonicalEncoder.encode(statement)
        return try Self(payload: payload, signature: key.signature(for: signingContext + payload))
    }

    /// The statement, when the payload is the one encoding of what it decodes to. The signature is
    /// checked by ``isSigned(by:)`` once the signer's key is known from the record.
    var statement: SyncMembershipStatement? {
        guard let statement = try? JSONDecoder().decode(SyncMembershipStatement.self, from: payload),
              (try? Self.canonicalEncoder.encode(statement)) == payload
        else { return nil }
        return statement
    }

    /// What the statement counts for against ``SyncMembershipRecord/maxRecordBytes``.
    var size: Int {
        payload.count + signature.count
    }

    /// Whether `statement`, which this payload decodes to, keeps the statement limits: its name
    /// and platform within ``SyncMembershipRecord/maxNameBytes`` and
    /// ``SyncMembershipRecord/maxPlatformBytes``, each `seen` id within
    /// ``SyncMembershipRecord/maxSeenIDBytes``, and the payload beside its `seen` ids within
    /// ``SyncMembershipRecord/maxStatementBytes``.
    func keepsLimits(_ statement: SyncMembershipStatement) -> Bool {
        typealias Record = SyncMembershipRecord
        guard (statement.name?.utf8.count ?? 0) <= Record.maxNameBytes,
              (statement.platform?.utf8.count ?? 0) <= Record.maxPlatformBytes,
              signature.count == 64
        else { return false }
        var seenBytes = 0
        for id in statement.seen {
            guard id.utf8.count <= Record.maxSeenIDBytes else { return false }
            // The id, its quotes and its comma.
            seenBytes += id.utf8.count + 3
        }
        return payload.count - seenBytes <= Record.maxStatementBytes
    }

    func isSigned(by key: Data) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: key) else { return false }
        return key.isValidSignature(signature, for: Self.signingContext + payload)
    }

    static var canonicalEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

/// The signed, versioned record of a journal's devices: a set of statements that only grows.
/// Devices exchange it whole or in part and merge by union, so every device holding the same
/// statements resolves the same members, whatever order they arrived in.
///
/// Resolution starts from the anchor (the journal's founding statement, which a device learns
/// when it founds the journal or from its welcome) and admits a device only on the signature of a
/// device already admitted. A removal is final: a removed device id never returns, and a removed
/// device's statements stand only if every removal of it had seen them. ``resolve()`` states the
/// rules and their accepted limit.
nonisolated struct SyncMembershipRecord: Hashable, Codable, Sendable {
    enum ResolveError: Error, Equatable {
        case noAnchor
    }

    enum SignError: Error, Equatable {
        /// The signer is not an active member of the record.
        case notAMember
        /// The device id is already in the record with other keys, or was removed.
        case deviceTaken
        case unknownDevice
        /// The record refused the signed statement: it is full.
        case refused
    }

    /// One device as the record resolves it.
    struct Member: Hashable, Sendable {
        let device: SyncDeviceID
        let person: UUID
        let signingKey: Data
        let agreementKey: Data
        let name: String
        let platform: String
        /// The device that admitted it; itself for the founder.
        let addedBy: SyncDeviceID
        let addedAt: Int64
        var removed: Bool
        /// The signer of the first standing removal of it, in causal order.
        var removedBy: SyncDeviceID?
    }

    /// An admission key as a statement names it.
    struct AdmissionKey: Hashable, Sendable {
        let signingKey: Data
        let agreementKey: Data
        /// The statement that named it: the founding statement or a removal.
        let introducedBy: String
        var retired = false
    }

    /// The record resolved from its anchor.
    struct Resolved: Hashable, Sendable {
        let journal: UUID
        let owner: UUID
        /// Every device ever admitted, removed ones included.
        let members: [SyncDeviceID: Member]
        /// Ids of the statements whose signature verified in their own past: what a new
        /// statement lists as `seen`, so it never waits on one that cannot count.
        let verified: Set<String>
        /// Ids of the counting statements that stand (rule 5), whoever signed them.
        let standing: Set<String>
        /// The admission keys no counting removal has retired, by their signer id: usually one,
        /// two after concurrent removals.
        let admissionKeys: [SyncDeviceID: AdmissionKey]
        /// The signer ids of the admission keys a standing removal retired.
        let retiredKeys: Set<SyncDeviceID>

        var active: [Member] {
            members.values.filter { !$0.removed }.sorted { ($0.addedAt, $0.device) < ($1.addedAt, $1.device) }
        }

        func isActive(_ device: SyncDeviceID) -> Bool {
            members[device].map { !$0.removed } ?? false
        }

        /// What the engine merges under: every device ever admitted, a removed one as `retired`,
        /// so the writes it made before removal still merge when another device forwards them.
        var membership: SyncMembership {
            var membership = SyncMembership(owner: owner)
            for member in members.values {
                membership.devices[member.device] = SyncMembership.Device(
                    person: member.person, signingKey: member.signingKey, agreementKey: member.agreementKey,
                    retired: member.removed,
                )
            }
            return membership
        }
    }

    /// What every stored statement was found to be when it was inserted, so neither inserting
    /// nor resolving decodes or verifies a statement twice, and an insert reads only its own
    /// statement's entries.
    private struct Index: Sendable {
        var decoded: [String: SyncMembershipStatement] = [:]
        /// The key each statement's signature verified with.
        var signedWith: [String: Data] = [:]
        /// The one signing key that stored admissions, and the anchor, name for each device.
        var keys: [SyncDeviceID: Data] = [:]
        /// For each held statement, how many ids in its `seen` are absent.
        var missing: [String: Int] = [:]
        /// For each absent id, the held statements that list it.
        var waiters: [String: [String]] = [:]
        /// The stored statements' sizes (``SignedSyncMembershipStatement/size``), all together.
        var bytes = 0
        /// The active members' keys in the last resolution.
        var active: [SyncDeviceID: Data] = [:]
        /// The devices the last resolution marks removed, and the admission keys it retires.
        var retired: Set<SyncDeviceID> = []
        /// Every device the last resolution admits, removed ones included.
        var admitted: Set<SyncDeviceID> = []
        /// The verified statements of the last resolution that stand or are signed by an active
        /// member, and those inserted since, signed by an active member with their whole past
        /// present. Every other stored statement is unsettled.
        var settled: Set<String> = []
        /// How many unsettled statements each signer has stored.
        var unsettledPerSigner: [SyncDeviceID: Int] = [:]
    }

    let journal: UUID
    /// The id of the founding statement this record trusts.
    let anchor: String
    private(set) var statements: [String: SignedSyncMembershipStatement] = [:]
    private var index = Index()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.journal == rhs.journal && lhs.anchor == rhs.anchor && lhs.statements == rhs.statements
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(journal)
        hasher.combine(anchor)
        hasher.combine(statements)
    }

    private enum CodingKeys: String, CodingKey {
        case journal
        case anchor
        case statements
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let list = try container.decode([SignedSyncMembershipStatement].self, forKey: .statements)
        do {
            try self.init(
                journal: container.decode(UUID.self, forKey: .journal),
                anchor: container.decode(String.self, forKey: .anchor),
                statements: Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            )
        } catch is RecordError {
            throw DecodingError.dataCorruptedError(
                forKey: .statements, in: container, debugDescription: "Over a record limit",
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(journal, forKey: .journal)
        try container.encode(anchor, forKey: .anchor)
        try container.encode(statements.keys.sorted().compactMap { statements[$0] }, forKey: .statements)
    }

    /// A new journal's record, founded by `identity` for `person`, naming `admission` as the key
    /// a device signed into the same account admits itself with.
    static func found(
        journal: UUID, person: UUID, identity: SyncIdentity, name: String, platform: String,
        admission: SyncAdmissionKey.Public? = nil, now: Int64,
    ) throws -> Self {
        let statement = SyncMembershipStatement(
            kind: .found, journal: journal, device: identity.device, signer: identity.device, person: person,
            signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation,
            name: fitted(name, maxNameBytes), platform: fitted(platform, maxPlatformBytes),
            admissionKey: admission?.signingKey, admissionAgreementKey: admission?.agreementKey, at: now, seen: [],
        )
        let signed = try SignedSyncMembershipStatement.sign(statement, with: identity.signingKey)
        return try Self(journal: journal, anchor: signed.id, statements: [signed.id: signed])
    }

    /// `text` cut to at most `bytes` UTF-8 bytes on a character boundary: how a long device name
    /// fits a statement.
    static func fitted(_ text: String, _ bytes: Int) -> String {
        var fitted = ""
        var count = 0
        for character in text {
            count += character.utf8.count
            guard count <= bytes else { break }
            fitted.append(character)
        }
        return fitted
    }

    enum RecordError: Error, Equatable {
        /// Over ``maxRecordBytes`` across its statements. Insert keeps the limit, so a record this
        /// device saved always decodes again.
        case tooLarge
    }

    private struct Pending {
        let id: String
        let signed: SignedSyncMembershipStatement
        let statement: SyncMembershipStatement
    }

    /// The record of those of `statements` that ``insert(_:)`` takes in from `anchor`, keeping at
    /// most ``maxUnsettledPerSigner`` statements per signer that wait on absent predecessors.
    /// Throws ``RecordError/tooLarge`` before verifying any signature when the statements pass
    /// ``maxRecordBytes``. Each statement is verified once its
    /// signer's key is known, and waits at most once, until an admission names its signer's key.
    /// A statement naming a second key for a device is refused on its own, as insert refuses it,
    /// and only a verified statement ever names a device's key.
    init(journal: UUID, anchor: String, statements: [String: SignedSyncMembershipStatement]) throws {
        self.journal = journal
        self.anchor = anchor
        guard statements.values.reduce(0, { $0 + $1.size }) <= Self.maxRecordBytes else { throw RecordError.tooLarge }
        var pending: [Pending] = []
        var heldBySigner: [SyncDeviceID: Int] = [:]
        for (id, signed) in statements {
            guard signed.id == id, let statement = signed.statement else { continue }
            // Past the cap, a signer's statements that wait on absent predecessors are left out:
            // only statements that wait too can cite them, and gossip brings them again.
            if statement.seen.contains(where: { statements[$0] == nil }) {
                heldBySigner[statement.signer, default: 0] += 1
                guard heldBySigner[statement.signer, default: 0] <= Self.maxUnsettledPerSigner else { continue }
            }
            if id != anchor {
                pending.append(Pending(id: id, signed: signed, statement: statement))
            }
        }
        if let founding = statements[anchor] {
            storeAnchor(founding)
        }
        var waiting: [SyncDeviceID: [Pending]] = [:]
        // Popped from the end: predecessors first.
        var ready = pending.sorted { ($0.statement.seen.count, $0.id) > ($1.statement.seen.count, $1.id) }
        while let next = ready.popLast() {
            let named = next.statement.namedSigners.filter { index.keys[$0] == nil }
            switch insert(next.signed, id: next.id, next.statement, capped: false, cited: true) {
            case .stored:
                for signer in named where index.keys[signer] != nil {
                    ready += waiting.removeValue(forKey: signer) ?? []
                }
            case .unknownKey:
                waiting[next.statement.signer, default: []].append(next)
            case .refused:
                break
            }
        }
        refresh()
    }

    private mutating func storeAnchor(_ founding: SignedSyncMembershipStatement) {
        guard founding.id == anchor, let statement = founding.statement, statement.kind == .found,
              statement.journal == journal, statement.seen.isEmpty, statement.signer == statement.device,
              let key = statement.signingKey, founding.keepsLimits(statement), founding.isSigned(by: key)
        else { return }
        store(founding, id: anchor, statement, key: key, absent: [], counts: true)
    }

    // MARK: Merging

    /// The most bytes a record's statements take, all together
    /// (``SignedSyncMembershipStatement/size``). The record travels whole in one sealed envelope,
    /// whose largest padded size is 1 MiB; its JSON is at most 4/3 of this plus a few dozen bytes
    /// a statement, which leaves room for the envelope's header and wraps even when compression
    /// gains nothing.
    static let maxRecordBytes = 512 * 1024
    /// The most bytes a statement's payload takes beside the ids in its `seen` list, each of
    /// which takes at most ``maxSeenIDBytes``.
    static let maxStatementBytes = 2048
    static let maxSeenIDBytes = 64
    /// The most UTF-8 bytes of a statement's `name`, and of its `platform`.
    static let maxNameBytes = 64
    static let maxPlatformBytes = 32
    /// The most unsettled statements one signer may have stored: held ones, waiting on
    /// predecessors, and ones by a signer the last resolution leaves inactive. At this many the
    /// record refuses that signer's next, unless a statement names it in `seen`.
    static let maxUnsettledPerSigner = 16

    /// Takes in every statement of `other` for the same journal and anchor that ``insert(_:)``
    /// accepts, predecessors first, then resolves once. A statement that a statement of `other`
    /// names in `seen` goes in past the limits on unsettled statements, since that one cannot
    /// count without it. Answers whether any was new.
    @discardableResult
    mutating func merge(_ other: Self) -> Bool {
        guard other.journal == journal, other.anchor == anchor else { return false }
        let cited = Set(other.index.decoded.values.flatMap(\.seen))
        let incoming = other.statements.filter { statements[$0.key] == nil }
            .compactMap { id, signed in other.index.decoded[id].map { (id: id, signed: signed, statement: $0) } }
            .sorted { ($0.statement.seen.count, $0.id) < ($1.statement.seen.count, $1.id) }
        var changed = false
        for item in incoming {
            let outcome = insert(item.signed, id: item.id, item.statement, capped: true, cited: cited.contains(item.id))
            changed = changed || outcome == .stored
        }
        if changed {
            refresh()
        }
        return changed
    }

    /// Stores one statement as it arrived, keyed by its own hash, when it could count: it
    /// decodes, names this journal, founds nothing, keeps the statement limits
    /// (``SignedSyncMembershipStatement/keepsLimits(_:)``), its `seen` holds the anchor and
    /// everything a present predecessor saw, and it is signed by the key that a statement in the
    /// record already names for its signer. An admission naming a second key for a device is
    /// refused, and so is any statement that takes the record past ``maxRecordBytes``. A
    /// statement by a member active in the last resolution, with its whole past present, goes
    /// in. Any other is unsettled: it goes in while its signer has fewer than
    /// ``maxUnsettledPerSigner`` stored, or when a stored statement waits on it. Resolving drops
    /// the unsettled statements of a signer it finds removed or retired that no statement left
    /// names in `seen` (``droppable()``). A statement by a removed device is still taken in up to
    /// the cap: a concurrent removal it signed can win (``resolve()``, rule 5), and then it and
    /// what it stands on count. The caller resolves after its inserts.
    @discardableResult
    mutating func insert(_ statement: SignedSyncMembershipStatement) -> Bool {
        guard let decoded = statement.statement else { return false }
        return insert(statement, id: statement.id, decoded, capped: true, cited: false) == .stored
    }

    private enum InsertOutcome {
        case stored
        /// No key the record names for the signer verifies the signature.
        case unknownKey
        case refused
    }

    private mutating func insert(
        _ statement: SignedSyncMembershipStatement, id: String, _ decoded: SyncMembershipStatement, capped: Bool,
        cited: Bool,
    ) -> InsertOutcome {
        guard statements[id] == nil, decoded.journal == journal, decoded.kind != .found,
              decoded.seen.contains(anchor), statement.keepsLimits(decoded),
              index.bytes + statement.size <= Self.maxRecordBytes
        else { return .refused }
        // An admission key signs admissions only.
        guard !decoded.signer.isAdmissionKey || decoded.kind == .admit else { return .refused }
        guard let key = index.keys[decoded.signer] else { return .unknownKey }
        guard statement.isSigned(by: key) else { return .refused }
        if decoded.kind != .remove, let named = decoded.signingKey,
           let existing = index.keys[decoded.device], existing != named {
            return .refused
        }
        let seen = Set(decoded.seen)
        // Rule 1 never grounds a `seen` that leaves out what a present predecessor saw.
        guard seen.allSatisfy({ index.decoded[$0].map { $0.seen.allSatisfy(seen.contains) } ?? true }) else {
            return .refused
        }
        let absent = seen.filter { statements[$0] == nil }
        let counts = absent.isEmpty && index.active[decoded.signer] == key
        if capped, !counts, !cited, index.waiters[id] == nil,
           index.unsettledPerSigner[decoded.signer, default: 0] >= Self.maxUnsettledPerSigner {
            return .refused
        }
        store(statement, id: id, decoded, key: key, absent: absent, counts: counts)
        return .stored
    }

    private mutating func store(
        _ signed: SignedSyncMembershipStatement, id: String, _ statement: SyncMembershipStatement, key: Data,
        absent: Set<String>, counts: Bool,
    ) {
        statements[id] = signed
        index.decoded[id] = statement
        index.signedWith[id] = key
        index.bytes += signed.size
        if statement.kind != .remove, let named = statement.signingKey {
            index.keys[statement.device] = named
        }
        if statement.kind == .found || statement.kind == .rekey, let admission = statement.admissionKey {
            index.keys[.admission(admission)] = admission
        }
        if counts {
            index.settled.insert(id)
        } else {
            index.unsettledPerSigner[statement.signer, default: 0] += 1
        }
        if !absent.isEmpty {
            index.missing[id] = absent.count
            for predecessor in absent {
                index.waiters[predecessor, default: []].append(id)
            }
        }
        for waiter in index.waiters.removeValue(forKey: id) ?? [] {
            index.missing[waiter, default: 1] -= 1
            if index.missing[waiter] == 0 {
                index.missing[waiter] = nil
            }
        }
    }

    /// Settles the statements that count in a fresh resolution, by the members it leaves active,
    /// then drops what ``droppable()`` finds.
    private mutating func refresh() {
        guard let resolved = try? resolve() else {
            index.active = [:]
            index.retired = []
            index.settled = []
            index.unsettledPerSigner = unsettledPerSigner(settled: [])
            return
        }
        var active = Dictionary(uniqueKeysWithValues: resolved.active.map { ($0.device, $0.signingKey) })
        for (signer, key) in resolved.admissionKeys {
            active[signer] = key.signingKey
        }
        let index = index
        let settled = resolved.verified.filter { id in
            resolved.standing.contains(id) || index.decoded[id].map { active[$0.signer] == index.signedWith[id] } == true
        }
        self.index.settled = settled
        self.index.active = active
        self.index.retired = Set(resolved.members.values.filter(\.removed).map(\.device)).union(resolved.retiredKeys)
        self.index.admitted = Set(resolved.members.keys)
        self.index.unsettledPerSigner = unsettledPerSigner(settled: settled)
        let dropped = droppable()
        if !dropped.isEmpty, let kept = try? Self(
            journal: journal, anchor: anchor, statements: statements.filter { !dropped.contains($0.key) },
        ) {
            self = kept
        }
    }

    private func unsettledPerSigner(settled: Set<String>) -> [SyncDeviceID: Int] {
        statements.keys.reduce(into: [:]) { counts, id in
            if !settled.contains(id), let signer = index.decoded[id]?.signer {
                counts[signer, default: 0] += 1
            }
        }
    }

    /// The unsettled statements by a removed device or a retired admission key that no statement
    /// left names in `seen`: none of them counts now, and nothing waits on them. Should a later
    /// statement make one count, its signer, or a device that kept it, sends it again, and what
    /// an active signer sends goes in settled. A removal of an admitted device stays: a removal
    /// of its signer that arrives later can put the two on a ring, where both stand.
    private func droppable() -> Set<String> {
        var remaining = Set(statements.keys.filter { id in
            guard !index.settled.contains(id), let statement = index.decoded[id] else { return false }
            return index.retired.contains(statement.signer)
                && !(statement.kind == .remove && index.admitted.contains(statement.device))
        })
        guard !remaining.isEmpty else { return [] }
        var cited = Set(statements.keys.filter { !remaining.contains($0) }.flatMap { index.decoded[$0]?.seen ?? [] })
        var named = remaining.intersection(cited)
        while !named.isEmpty {
            remaining.subtract(named)
            for id in named {
                cited.formUnion(index.decoded[id]?.seen ?? [])
            }
            named = remaining.intersection(cited)
        }
        return remaining
    }

    /// What a device that `remover` removed is sent to learn it is out: `remover`'s removal of it
    /// and the statements that removal saw, the lowest id when there are several. `nil` when the
    /// record holds no such removal.
    func removalNotice(of device: SyncDeviceID, by remover: SyncDeviceID) -> Self? {
        guard let id = index.decoded.filter({ $0.value.kind == .remove && $0.value.device == device && $0.value.signer == remover })
            .keys.min(),
            let seen = index.decoded[id]?.seen
        else { return nil }
        let past = Set(seen + [id])
        return try? Self(journal: journal, anchor: anchor, statements: statements.filter { past.contains($0.key) })
    }

    // MARK: Signing

    /// Admits `device` with its keys on `identity`'s signature. Throws when `identity` is not an
    /// active member, when the id is removed or held by other keys, or when the record is full.
    mutating func admit(
        _ device: SyncDeviceID, person: UUID, signingKey: Data, agreementKey: Data, name: String, platform: String,
        by identity: SyncIdentity, now: Int64,
    ) throws {
        let resolved = try resolve()
        guard resolved.isActive(identity.device),
              resolved.members[identity.device]?.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        if let existing = resolved.members[device] {
            guard !existing.removed, existing.signingKey == signingKey, existing.agreementKey == agreementKey else {
                throw SignError.deviceTaken
            }
            return
        }
        try sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: device, signer: identity.device, person: person,
            signingKey: signingKey, agreementKey: agreementKey, name: Self.fitted(name, Self.maxNameBytes), platform: Self.fitted(platform, Self.maxPlatformBytes), at: now,
            seen: resolved.verified.sorted(),
        ), with: identity)
    }

    /// Names `admission` as a current admission key on `identity`'s signature, retiring none:
    /// Turn On Automatic Joining. Throws when `identity` is not an active member, or the record
    /// is full.
    mutating func rekey(to admission: SyncAdmissionKey.Public, by identity: SyncIdentity, now: Int64) throws {
        let resolved = try resolve()
        guard resolved.isActive(identity.device),
              resolved.members[identity.device]?.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        try sign(SyncMembershipStatement(
            kind: .rekey, journal: journal, device: identity.device, signer: identity.device,
            admissionKey: admission.signingKey, admissionAgreementKey: admission.agreementKey, at: now,
            seen: resolved.verified.sorted(),
        ), with: identity)
    }

    /// Removes `device` on `identity`'s signature. Nothing is wrapped to it from then on. The
    /// removal retires every admission key this device knows of and names none, so a removed
    /// device holding a key cannot admit itself again until a rekey names a fresh one.
    mutating func remove(_ device: SyncDeviceID, by identity: SyncIdentity, now: Int64) throws {
        let resolved = try resolve()
        guard resolved.isActive(identity.device) else { throw SignError.notAMember }
        guard let member = resolved.members[device] else { throw SignError.unknownDevice }
        guard !member.removed else { return }
        try sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: device, signer: identity.device, at: now,
            seen: resolved.verified.sorted(),
        ), with: identity.signingKey)
    }

    /// Admits `identity` as one of the owner's devices on the signature of `admission`, which must
    /// be a current admission key of the record: how a device signed into the same account joins.
    /// Throws when the key is not current, or when the id is removed or held by other keys.
    mutating func admit(
        _ identity: SyncIdentity, name: String, platform: String, with admission: SyncAdmissionKey, now: Int64,
    ) throws {
        let resolved = try resolve()
        let key = admission.publicKeys
        guard resolved.admissionKeys[key.signer]?.signingKey == key.signingKey else { throw SignError.notAMember }
        let signingKey = identity.signingKey.publicKey.rawRepresentation
        let agreementKey = identity.agreementKey.publicKey.rawRepresentation
        if let existing = resolved.members[identity.device] {
            guard !existing.removed, existing.signingKey == signingKey, existing.agreementKey == agreementKey else {
                throw SignError.deviceTaken
            }
            return
        }
        try sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: identity.device, signer: key.signer, person: resolved.owner,
            signingKey: signingKey, agreementKey: agreementKey, name: Self.fitted(name, Self.maxNameBytes), platform: Self.fitted(platform, Self.maxPlatformBytes), at: now,
            seen: resolved.verified.sorted(),
        ), with: admission.signingKey)
    }

    private mutating func sign(_ statement: SyncMembershipStatement, with identity: SyncIdentity) throws {
        try sign(statement, with: identity.signingKey)
    }

    private mutating func sign(_ statement: SyncMembershipStatement, with key: Curve25519.Signing.PrivateKey) throws {
        guard try insert(SignedSyncMembershipStatement.sign(statement, with: key)) else {
            throw SignError.refused
        }
        refresh()
    }

    // MARK: Resolution

    private struct Entry {
        let id: String
        let statement: SyncMembershipStatement
        /// The key the signature verified with on insert.
        let key: Data
        let seen: Set<String>
    }

    /// The members the statements establish from the anchor, decided by the set of statements
    /// alone, whatever order they arrived in, in one pass over them in causal order:
    ///
    /// 1. **Grounding.** A statement takes part only once every id in its `seen` is present and
    ///    verified, and its `seen` holds the anchor and everything each of those statements saw,
    ///    so `seen` is its whole causal past. Until then it waits. Statements are taken in causal
    ///    order, layer by layer, each layer by id.
    /// 2. **Verified.** A statement is verified when its signer is admitted in the state its past
    ///    builds (rule 5) and its signature verifies with the key the signer was admitted under.
    /// 3. **Admission.** A verified admission counts when its signer is active in that state and
    ///    the state has never admitted the id.
    /// 4. **Removal.** A verified removal counts when its signer is active in that state and the
    ///    state has admitted the target. Any device can be removed this way, the founder too.
    /// 5. **State.** The state of a set of statements is built from the counting statements that
    ///    stand. A statement stands when its signer's admission (the anchor, for the founder)
    ///    stands in its past, and no standing removal of its signer had not seen it, whatever its
    ///    kind and however it is dated: a removed device's statements stand only if every removal
    ///    of it had seen them, and so does everything down a chain from them. Removals that
    ///    defeat each other (A and B remove each other, neither having seen the other, or a
    ///    longer ring) all stand, so every device on the ring is removed, and each one's
    ///    concurrent statements fall as any removed device's do. A conflict that runs through a
    ///    support instead (a removal of the device that admitted another removal's signer) has
    ///    every removal in it stand. Conflicts are settled earliest
    ///    first, from the statements alone (``Standing``). The state's devices are those its
    ///    standing admissions admit (the first in causal order, for an id two admit at once),
    ///    with every device a standing removal names marked removed. A removed id never returns.
    /// 6. **Admission keys.** The state also holds the admission keys that the anchor, its
    ///    standing removals and its standing `rekey` statements name. Every standing removal
    ///    retires each admission key named in its past. An admission signed by an admission key
    ///    is verified when the key is held and not retired in the state its past builds, and
    ///    counts as rule 3 says when it admits a device of the journal's owner. Rule 5 treats the
    ///    key as a device that each retiring removal removes: an admission the key signed that a
    ///    retiring removal had not seen does not stand. A key signs nothing else, and its
    ///    admissions are never removals' signers.
    ///
    /// Each rule reads a statement's own past alone, so concurrent statements never decide each
    /// other, except as rule 5 lets a removal void what its target signed concurrently.
    ///
    /// Accepted limit: with no trusted clock, a removed device can backdate a removal of the
    /// device that removed it, and that counts as a concurrent mutual removal, in which both
    /// devices go. A thief on a stolen device is out once any device removes it, and so is the
    /// device that removed it; its removals of every other device fall, since the removal of it
    /// had not seen them. The remover resets as any removed device does (sync off, a new
    /// identity, its data kept) and joins again with a code from a device still in. Should a
    /// fight leave no device standing, Reset Sync on any device starts a fresh journal from that
    /// device's data, and the others join it with a code.
    func resolve() throws -> Resolved {
        guard let founding = index.decoded[anchor], founding.kind == .found, index.signedWith[anchor] != nil,
              let owner = founding.person, SyncMembershipRecord.member(from: founding) != nil
        else { throw ResolveError.noAnchor }
        var entries: [String: Entry] = [:]
        for (id, statement) in index.decoded {
            guard let key = index.signedWith[id] else { continue }
            entries[id] = Entry(id: id, statement: statement, key: key, seen: Set(statement.seen))
        }

        let order = causalOrder(entries)
        var judge = Judge(
            entries: entries, anchor: anchor, owner: owner,
            position: Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, $0) }),
        )
        for entry in order {
            judge.judge(entry)
        }
        let state = judge.state(of: judge.verified)
        return Resolved(
            journal: journal, owner: owner, members: state.members, verified: judge.verified,
            standing: state.standing, admissionKeys: state.admissionKeys.filter { !$0.value.retired },
            retiredKeys: Set(state.admissionKeys.filter(\.value.retired).keys),
        )
    }

    /// The grounded statements in causal order: each layer holds the statements whose whole past
    /// is in earlier layers, taken by id.
    private func causalOrder(_ entries: [String: Entry]) -> [Entry] {
        let grounded = Self.grounded(
            entries.compactMapValues { $0.statement.kind == .found ? nil : $0.seen }, anchor: anchor,
        )
        let ids = entries.keys.filter { grounded.contains($0) }
        var waitingOn: [String: Int] = [:]
        var dependents: [String: [String]] = [:]
        for id in ids {
            let seen = entries[id]?.seen ?? []
            waitingOn[id] = seen.count
            for predecessor in seen {
                dependents[predecessor, default: []].append(id)
            }
        }
        var layer = ids.filter { waitingOn[$0] == 0 }.sorted()
        var order: [Entry] = []
        while !layer.isEmpty {
            var next: [String] = []
            for id in layer {
                if let entry = entries[id] {
                    order.append(entry)
                }
                for dependent in dependents[id] ?? [] {
                    waitingOn[dependent, default: 1] -= 1
                    if waitingOn[dependent] == 0 {
                        next.append(dependent)
                    }
                }
            }
            layer = next.sorted()
        }
        return order
    }

    /// Rule 1 over `seen`, each statement's `seen` by id: the anchor and every statement whose
    /// `seen` holds the anchor, is present and grounded throughout, and holds what each of its
    /// predecessors saw. Walks with an explicit stack, so a chain of any depth costs no call
    /// stack.
    static func grounded(_ seen: [String: Set<String>], anchor: String) -> Set<String> {
        var result: [String: Bool] = [anchor: true]
        var onPath: Set<String> = []
        for start in seen.keys where result[start] == nil {
            var stack: [(id: String, expanded: Bool)] = [(start, false)]
            while let (id, expanded) = stack.popLast() {
                guard result[id] == nil else { continue }
                guard let past = seen[id], past.contains(anchor) else {
                    result[id] = false
                    continue
                }
                if expanded {
                    onPath.remove(id)
                    // A predecessor still on the path is a cycle: it never grounds.
                    result[id] = past.allSatisfy { predecessor in
                        result[predecessor] == true && seen[predecessor].map { $0.isSubset(of: past) } != false
                    }
                    continue
                }
                onPath.insert(id)
                stack.append((id, true))
                for predecessor in past where result[predecessor] == nil && !onPath.contains(predecessor) {
                    stack.append((predecessor, false))
                }
            }
        }
        return Set(result.filter(\.value).keys)
    }

    /// The devices and admission keys a set of statements establishes.
    private struct State {
        var members: [SyncDeviceID: Member] = [:]
        var admissionKeys: [SyncDeviceID: AdmissionKey] = [:]
        var standing: Set<String> = []
    }

    private struct Judge {
        let entries: [String: Entry]
        let anchor: String
        let owner: UUID
        let position: [String: Int]
        /// Rule 2.
        private(set) var verified: Set<String> = []
        /// Rules 3 and 4.
        private(set) var counting: Set<String> = []

        /// Rules 2 to 4 for one statement, whose predecessors have all been judged.
        mutating func judge(_ entry: Entry) {
            if entry.id == anchor {
                verified.insert(entry.id)
                counting.insert(entry.id)
                return
            }
            guard entry.seen.isSubset(of: verified) else { return }
            let past = state(of: entry.seen)
            let statement = entry.statement
            let admits = past.members[statement.device] == nil && SyncMembershipRecord.member(from: statement) != nil
            if statement.signer.isAdmissionKey {
                // Rule 6.
                guard statement.kind == .admit, let key = past.admissionKeys[statement.signer], !key.retired,
                      entry.key == key.signingKey
                else { return }
                verified.insert(entry.id)
                if admits, statement.person == owner {
                    counting.insert(entry.id)
                }
                return
            }
            guard let signer = past.members[statement.signer], entry.key == signer.signingKey else { return }
            verified.insert(entry.id)
            guard !signer.removed else { return }
            let counts = switch statement.kind {
            case .found: false
            case .admit: admits
            case .remove: past.members[statement.device] != nil
            case .rekey: statement.device == statement.signer
            }
            if counts {
                counting.insert(entry.id)
            }
        }

        /// Rules 5 and 6: the members and admission keys a set of judged statements establishes.
        func state(of ids: Set<String>) -> State {
            let taken = ids.filter { counting.contains($0) }
                .compactMap { entries[$0] }
                .sorted { (position[$0.id] ?? .max) < (position[$1.id] ?? .max) }
            let standing = Standing(taken: taken, anchor: anchor).decide()
            var state = State(standing: standing)
            for entry in taken where standing.contains(entry.id) && entry.statement.kind != .admit {
                if let key = SyncMembershipRecord.admissionKey(named: entry.statement, id: entry.id) {
                    state.admissionKeys[.admission(key.signingKey)] = key
                }
            }
            for entry in taken where standing.contains(entry.id) {
                let statement = entry.statement
                guard entry.id == anchor || statement.kind == .admit, state.members[statement.device] == nil else { continue }
                state.members[statement.device] = SyncMembershipRecord.member(from: statement)
            }
            for entry in taken where standing.contains(entry.id) && entry.statement.kind == .remove {
                state.members[entry.statement.device]?.removed = true
                if state.members[entry.statement.device]?.removedBy == nil {
                    state.members[entry.statement.device]?.removedBy = entry.statement.signer
                }
                for (signer, key) in state.admissionKeys where entry.seen.contains(key.introducedBy) {
                    state.admissionKeys[signer]?.retired = true
                }
            }
            return state
        }
    }

    /// Rule 5's standing over a causally ordered set of counting statements. A statement depends
    /// on its supports (the statements in its past that admit its signer, or name the admission
    /// key that signed it) and on its defeaters (the removals of its signer, or retirements of
    /// its key, that had not seen it). It stands when one support stands and no defeater does.
    /// Supports lie in a statement's past, so only removals that defeat each other can leave
    /// statements undecided; ``settle(_:graph:)`` decides those conflicts, and the rest follows.
    private struct Standing {
        let taken: [Entry]
        let anchor: String

        /// Who depends on whom among `taken`, by index.
        private struct Graph {
            var anchorIndex = 0
            var founder: SyncDeviceID?
            var admissionsOf: [SyncDeviceID: [Int]] = [:]
            var removals: [Int] = []
            var isRemoval: [Bool] = []
            var supports: [[Int]] = []
            /// For a removal these are all removals: the ones that remove its signer and had not
            /// seen it.
            var defeaters: [[Int]] = []
        }

        private enum Label {
            case undecided
            case stands
            case falls
        }

        private func graph() -> Graph? {
            guard let anchorIndex = taken.firstIndex(where: { $0.id == anchor }) else { return nil }
            var graph = Graph(anchorIndex: anchorIndex, founder: taken[anchorIndex].statement.device)
            var introducersOf: [SyncDeviceID: [Int]] = [:]
            var removalsOf: [SyncDeviceID: [Int]] = [:]
            graph.isRemoval = taken.map { $0.statement.kind == .remove }
            for (index, entry) in taken.enumerated() {
                let statement = entry.statement
                if statement.kind == .admit {
                    graph.admissionsOf[statement.device, default: []].append(index)
                } else if statement.kind == .remove {
                    graph.removals.append(index)
                    removalsOf[statement.device, default: []].append(index)
                }
                if let key = SyncMembershipRecord.admissionKey(named: statement, id: entry.id) {
                    introducersOf[.admission(key.signingKey), default: []].append(index)
                }
            }
            graph.supports = [[Int]](repeating: [], count: taken.count)
            graph.defeaters = graph.supports
            for (index, entry) in taken.enumerated() where index != anchorIndex {
                let signer = entry.statement.signer
                if signer.isAdmissionKey {
                    let introducers = introducersOf[signer] ?? []
                    graph.supports[index] = introducers.filter { entry.seen.contains(taken[$0].id) }
                    let named = Set(introducers.map { taken[$0].id })
                    graph.defeaters[index] = graph.removals.filter { removal in
                        !taken[removal].seen.contains(entry.id) && !taken[removal].seen.isDisjoint(with: named)
                    }
                } else {
                    let admitting = (graph.admissionsOf[signer] ?? []) + (signer == graph.founder ? [anchorIndex] : [])
                    graph.supports[index] = admitting.filter { entry.seen.contains(taken[$0].id) }
                    graph.defeaters[index] = (removalsOf[signer] ?? []).filter { removal in
                        removal != index && !taken[removal].seen.contains(entry.id)
                    }
                }
            }
            return graph
        }

        /// The ids of the statements that stand.
        func decide() -> Set<String> {
            guard let graph = graph() else { return [] }
            var labels = Labels(graph: graph)
            labels.set(graph.anchorIndex, .stands)
            for index in taken.indices {
                labels.check(index)
            }
            labels.propagate()
            while labels.label.contains(.undecided) {
                let picks = Self.settle(labels.label, graph: graph)
                guard !picks.isEmpty else { break }
                for pick in picks {
                    labels.set(pick, .stands)
                }
                labels.propagate()
            }
            return Set(taken.indices.filter { labels.label[$0] == .stands }.map { taken[$0].id })
        }

        /// The removals that stand to settle the conflicts propagation leaves open. The undecided
        /// statements form cycles, each through a removal, since supports point into the past.
        /// Every conflict that waits on no other open one (a strongly connected component of the
        /// undecided statements with no dependency outside it) is settled at once:
        ///
        /// - Every removal on a ring of removals that each defeat the next (A removes B and B
        ///   removes A, neither having seen the other, or a longer ring) stands, so every device
        ///   on the ring is removed.
        /// - A conflict with no such ring runs through a support: a removal of the device that
        ///   admitted another removal's signer, which had not seen that admission. Then every
        ///   removal in it stands. The two sides of such a conflict are the same shape whichever
        ///   is honest, so any choice of a winner would hand some attacker the journal; this one
        ///   removes every device in the fight and leaves the rest.
        ///
        /// The answer depends on the statements alone, never on who was admitted first, so every
        /// device that holds the same statements settles the same way, whatever order they
        /// arrived in.
        private static func settle(_ label: [Label], graph: Graph) -> [Int] {
            let open = label.indices.filter { label[$0] == .undecided }
            var isOpen = [Bool](repeating: false, count: label.count)
            for index in open {
                isOpen[index] = true
            }
            let dependencies: (Int) -> [Int] = { index in
                (graph.supports[index] + graph.defeaters[index]).filter { isOpen[$0] }
            }
            var picks: [Int] = []
            for component in SyncMembershipRecord.stronglyConnected(open, edges: dependencies) where component.count > 1 {
                let members = Set(component)
                guard component.allSatisfy({ dependencies($0).allSatisfy(members.contains) }) else { continue }
                let removals = component.filter { graph.isRemoval[$0] }
                let rings = SyncMembershipRecord.stronglyConnected(removals) { removal in
                    graph.defeaters[removal].filter(members.contains)
                }.filter { $0.count > 1 }.flatMap(\.self)
                picks += rings.isEmpty ? removals : rings
            }
            return picks
        }

        /// Each statement's label, settled by propagation from the decided ones.
        private struct Labels {
            private(set) var label: [Label]
            private var supporting: [[Int]]
            private var defeating: [[Int]]
            private var supported: [Bool]
            private var pendingSupports: [Int]
            private var pendingDefeaters: [Int]
            private var decided: [Int] = []

            init(graph: Graph) {
                let count = graph.supports.count
                label = Array(repeating: .undecided, count: count)
                supporting = Array(repeating: [], count: count)
                defeating = supporting
                for index in 0 ..< count {
                    for support in graph.supports[index] {
                        supporting[support].append(index)
                    }
                    for defeater in graph.defeaters[index] {
                        defeating[defeater].append(index)
                    }
                }
                supported = Array(repeating: false, count: count)
                pendingSupports = graph.supports.map(\.count)
                pendingDefeaters = graph.defeaters.map(\.count)
            }

            mutating func set(_ index: Int, _ value: Label) {
                guard label[index] == .undecided else { return }
                label[index] = value
                decided.append(index)
            }

            /// A statement stands once a support stands and every defeater fell, and falls once
            /// every support fell.
            mutating func check(_ index: Int) {
                guard label[index] == .undecided else { return }
                if supported[index], pendingDefeaters[index] == 0 {
                    set(index, .stands)
                } else if !supported[index], pendingSupports[index] == 0 {
                    set(index, .falls)
                }
            }

            mutating func propagate() {
                while let index = decided.popLast() {
                    let stands = label[index] == .stands
                    for dependent in supporting[index] {
                        pendingSupports[dependent] -= 1
                        supported[dependent] = supported[dependent] || stands
                        check(dependent)
                    }
                    for dependent in defeating[index] {
                        pendingDefeaters[dependent] -= 1
                        if stands {
                            set(dependent, .falls)
                        } else {
                            check(dependent)
                        }
                    }
                }
            }
        }
    }

    /// The strongly connected components of `nodes` under `edges` (Tarjan's algorithm, with an
    /// explicit stack, so a long chain costs no call stack). Edges to nodes outside `nodes` are
    /// left out.
    fileprivate static func stronglyConnected(_ nodes: [Int], edges: (Int) -> [Int]) -> [[Int]] {
        let included = Set(nodes)
        var order: [Int: Int] = [:]
        var low: [Int: Int] = [:]
        var onStack: Set<Int> = []
        var stack: [Int] = []
        var components: [[Int]] = []
        var work: [(node: Int, next: Int, successors: [Int])] = []
        func visit(_ node: Int) {
            order[node] = order.count
            low[node] = order[node]
            stack.append(node)
            onStack.insert(node)
            work.append((node, 0, edges(node).filter(included.contains)))
        }
        for root in nodes where order[root] == nil {
            visit(root)
            while let top = work.last {
                if top.next < top.successors.count {
                    work[work.count - 1].next += 1
                    let successor = top.successors[top.next]
                    if order[successor] == nil {
                        visit(successor)
                    } else if onStack.contains(successor), let reached = order[successor] {
                        low[top.node] = min(low[top.node] ?? reached, reached)
                    }
                    continue
                }
                work.removeLast()
                if let parent = work.last?.node, let reached = low[top.node] {
                    low[parent] = min(low[parent] ?? reached, reached)
                }
                guard low[top.node] == order[top.node] else { continue }
                var component: [Int] = []
                while let member = stack.popLast() {
                    onStack.remove(member)
                    component.append(member)
                    if member == top.node { break }
                }
                components.append(component)
            }
        }
        return components
    }

    /// The admission key a founding statement or a rekey names, when it names a whole one.
    fileprivate static func admissionKey(named statement: SyncMembershipStatement, id: String) -> AdmissionKey? {
        guard statement.kind == .found || statement.kind == .rekey, let signingKey = statement.admissionKey, signingKey.count == 32,
              let agreementKey = statement.admissionAgreementKey, agreementKey.count == 32
        else { return nil }
        return AdmissionKey(signingKey: signingKey, agreementKey: agreementKey, introducedBy: id)
    }

    fileprivate static func member(from statement: SyncMembershipStatement) -> Member? {
        guard !statement.device.isAdmissionKey, let person = statement.person,
              let signingKey = statement.signingKey, signingKey.count == 32,
              let agreementKey = statement.agreementKey, agreementKey.count == 32
        else { return nil }
        return Member(
            device: statement.device, person: person, signingKey: signingKey, agreementKey: agreementKey,
            name: statement.name ?? "", platform: statement.platform ?? "", addedBy: statement.signer,
            addedAt: statement.at, removed: false,
        )
    }
}
