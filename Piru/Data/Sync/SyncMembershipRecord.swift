import CryptoKit
import Foundation

/// One signed statement about a journal's devices: the journal founded by its first device, a
/// device admitted, or a device removed. Each is signed by the device that makes it, under the
/// membership context, and names every statement that device held when it signed (`seen`), which
/// is what lets a removal say which of the removed device's statements stand. An admission may
/// instead be signed by the journal's admission key (``SyncAdmissionKey``), which the founding
/// statement names and every removal replaces.
nonisolated struct SyncMembershipStatement: Hashable, Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// The journal's first device, signed by itself. A record trusts exactly one: its anchor.
        case found
        case admit
        case remove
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
    /// The admission key that `found` or `remove` makes current: Ed25519, raw representation.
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
/// device's admissions stand only if its remover had seen them. ``resolve()`` states the rules
/// and their accepted limit.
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
        /// The admission keys no counting removal has retired, by their signer id: usually one,
        /// two after concurrent removals.
        let admissionKeys: [SyncDeviceID: AdmissionKey]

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
        var heldPerSigner: [SyncDeviceID: Int] = [:]
        /// How many ids the stored statements list in `seen`, all together.
        var seenTotal = 0
        /// The active members' keys in the last resolution.
        var active: [SyncDeviceID: Data] = [:]
        /// The statements that count in the last resolution, or were inserted signed by an active
        /// member with their whole past present. Every other stored statement is unsettled.
        var settled: Set<String> = []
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
        guard list.count <= Self.maxStored else {
            throw DecodingError.dataCorruptedError(
                forKey: .statements, in: container, debugDescription: "More than \(Self.maxStored) statements",
            )
        }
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
            name: name, platform: platform, admissionKey: admission?.signingKey,
            admissionAgreementKey: admission?.agreementKey, at: now, seen: [],
        )
        let signed = try SignedSyncMembershipStatement.sign(statement, with: identity.signingKey)
        return try Self(journal: journal, anchor: signed.id, statements: [signed.id: signed])
    }

    enum RecordError: Error, Equatable {
        /// Over ``maxStored`` statements, over ``maxSeen`` ids across their `seen` lists, over
        /// ``maxHeldPerSigner`` statements by one signer that wait on predecessors the record
        /// lacks. Insert keeps every one of these limits, so a record this device saved always
        /// decodes again.
        case tooLarge
    }

    /// The most ids a record's statements list in `seen`, all together.
    static let maxSeen = 200_000

    private struct Pending {
        let id: String
        let signed: SignedSyncMembershipStatement
        let statement: SyncMembershipStatement
    }

    /// The record of those of `statements` that ``insert(_:)`` takes in from `anchor`, with no
    /// cap on unsettled statements. Throws ``RecordError/tooLarge`` before verifying any
    /// signature when the statements pass a size limit. Each statement is verified once its
    /// signer's key is known, and waits at most once, until an admission names its signer's key.
    /// A statement naming a second key for a device is refused on its own, as insert refuses it,
    /// and only a verified statement ever names a device's key.
    init(journal: UUID, anchor: String, statements: [String: SignedSyncMembershipStatement]) throws {
        self.journal = journal
        self.anchor = anchor
        guard statements.count <= Self.maxStored else { throw RecordError.tooLarge }
        var pending: [Pending] = []
        var seenTotal = 0
        var heldBySigner: [SyncDeviceID: Int] = [:]
        for (id, signed) in statements {
            guard signed.id == id, let statement = signed.statement else { continue }
            seenTotal += statement.seen.count
            guard seenTotal <= Self.maxSeen else { throw RecordError.tooLarge }
            if statement.seen.contains(where: { statements[$0] == nil }) {
                heldBySigner[statement.signer, default: 0] += 1
                guard heldBySigner[statement.signer, default: 0] <= Self.maxHeldPerSigner else {
                    throw RecordError.tooLarge
                }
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
            switch insert(next.signed, id: next.id, next.statement, capped: false) {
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
              let key = statement.signingKey, founding.isSigned(by: key)
        else { return }
        store(founding, id: anchor, statement, key: key, absent: [], counts: true)
    }

    // MARK: Merging

    /// The most unsettled statements a record stores: held ones, and ones whose signer is not
    /// active. At this many it refuses another, and statements by active members still go in.
    static let maxUnsettled = 10000
    /// The most statements a record stores of every kind; at this many it refuses all.
    static let maxStored = 50000
    /// The most statements one signer may have held, waiting on predecessors; at this many
    /// it refuses that signer's next held statement.
    static let maxHeldPerSigner = 64

    /// Takes in every statement of `other` for the same journal and anchor that ``insert(_:)``
    /// accepts, predecessors first, then resolves once. Answers whether any was new.
    @discardableResult
    mutating func merge(_ other: Self) -> Bool {
        guard other.journal == journal, other.anchor == anchor else { return false }
        let incoming = other.statements.filter { statements[$0.key] == nil }
            .map { (id: $0.key, signed: $0.value, seen: other.index.decoded[$0.key]?.seen.count ?? .max) }
            .sorted { ($0.seen, $0.id) < ($1.seen, $1.id) }
        var changed = false
        for statement in incoming where insert(statement.signed) {
            changed = true
        }
        if changed {
            refresh()
        }
        return changed
    }

    /// Stores one statement as it arrived, keyed by its own hash, when it could count: it
    /// decodes, names this journal, admits or removes, its `seen` holds the anchor, and it is
    /// signed by the key that an admission in the record already names for its signer; an
    /// admission naming a second key for a device is refused, and so is any statement that takes
    /// the record past ``maxSeen``. A statement by a member active in the last resolution, with its whole past present, goes in until
    /// ``maxStored``. Any other is unsettled and goes in while fewer than ``maxUnsettled`` are
    /// stored, and, when it waits on predecessors, fewer than ``maxHeldPerSigner`` of its signer's.
    /// The record never drops what it stores. The caller resolves after its inserts.
    @discardableResult
    mutating func insert(_ statement: SignedSyncMembershipStatement) -> Bool {
        guard let decoded = statement.statement else { return false }
        return insert(statement, id: statement.id, decoded, capped: true) == .stored
    }

    private enum InsertOutcome {
        case stored
        /// No key the record names for the signer verifies the signature.
        case unknownKey
        case refused
    }

    private mutating func insert(
        _ statement: SignedSyncMembershipStatement, id: String, _ decoded: SyncMembershipStatement, capped: Bool,
    ) -> InsertOutcome {
        guard statements.count < Self.maxStored, statements[id] == nil,
              decoded.journal == journal, decoded.kind != .found,
              decoded.seen.count < Self.maxStored, decoded.seen.contains(anchor)
        else { return .refused }
        // An admission key signs admissions only.
        guard !decoded.signer.isAdmissionKey || decoded.kind == .admit else { return .refused }
        guard let key = index.keys[decoded.signer] else { return .unknownKey }
        guard statement.isSigned(by: key), index.seenTotal + decoded.seen.count <= Self.maxSeen else { return .refused }
        if decoded.kind != .remove, let named = decoded.signingKey,
           let existing = index.keys[decoded.device], existing != named {
            return .refused
        }
        let absent = Set(decoded.seen).filter { statements[$0] == nil }
        let counts = absent.isEmpty && index.active[decoded.signer] == key
        if capped, !counts {
            guard statements.count - index.settled.count < Self.maxUnsettled,
                  absent.isEmpty || index.heldPerSigner[decoded.signer, default: 0] < Self.maxHeldPerSigner
            else { return .refused }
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
        index.seenTotal += statement.seen.count
        if statement.kind != .remove, let named = statement.signingKey {
            index.keys[statement.device] = named
        }
        if statement.kind != .admit, let admission = statement.admissionKey {
            index.keys[.admission(admission)] = admission
        }
        if counts {
            index.settled.insert(id)
        }
        if !absent.isEmpty {
            index.missing[id] = absent.count
            for predecessor in absent {
                index.waiters[predecessor, default: []].append(id)
            }
            index.heldPerSigner[statement.signer, default: 0] += 1
        }
        for waiter in index.waiters.removeValue(forKey: id) ?? [] {
            index.missing[waiter, default: 1] -= 1
            guard index.missing[waiter] == 0 else { continue }
            index.missing[waiter] = nil
            if let signer = index.decoded[waiter]?.signer {
                index.heldPerSigner[signer, default: 1] -= 1
            }
        }
    }

    /// Settles the statements that count in a fresh resolution, by the members it leaves active.
    private mutating func refresh() {
        guard let resolved = try? resolve() else {
            index.active = [:]
            index.settled = []
            return
        }
        var active = Dictionary(uniqueKeysWithValues: resolved.active.map { ($0.device, $0.signingKey) })
        for (signer, key) in resolved.admissionKeys {
            active[signer] = key.signingKey
        }
        let index = index
        self.index.settled = resolved.verified.filter { id in
            id == anchor || index.decoded[id].map { active[$0.signer] == index.signedWith[id] } == true
        }
        self.index.active = active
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
            signingKey: signingKey, agreementKey: agreementKey, name: name, platform: platform, at: now,
            seen: resolved.verified.sorted(),
        ), with: identity)
    }

    /// Removes `device` on `identity`'s signature. Nothing is wrapped to it from then on. The
    /// removal retires every admission key this device knows of and makes `rotatingTo` current,
    /// so a removed device holding the old key cannot admit itself again.
    mutating func remove(
        _ device: SyncDeviceID, by identity: SyncIdentity, rotatingTo admission: SyncAdmissionKey.Public? = nil,
        now: Int64,
    ) throws {
        let resolved = try resolve()
        guard resolved.isActive(identity.device) else { throw SignError.notAMember }
        guard let member = resolved.members[device] else { throw SignError.unknownDevice }
        guard !member.removed else { return }
        try sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: device, signer: identity.device,
            admissionKey: admission?.signingKey, admissionAgreementKey: admission?.agreementKey, at: now,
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
            signingKey: signingKey, agreementKey: agreementKey, name: name, platform: platform, at: now,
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
    /// 5. **State.** The state of a set of statements is the devices its counting admissions
    ///    admit (the first in causal order, for an id two admit at once), with every device a
    ///    counting removal names marked removed. An admission signed by a device that a counting
    ///    removal removes, and that removal had not seen, is left out however it is dated, and so
    ///    is every admission down a chain from it. A removed id never returns.
    /// 6. **Admission keys.** The state also holds the admission keys that the anchor and its
    ///    counting removals name. Every counting removal retires each admission key named in its
    ///    past. An admission signed by an admission key is verified when the key is held and not
    ///    retired in the state its past builds, and counts as rule 3 says when it admits a device
    ///    of the journal's owner. Rule 5 treats the key as a device that each retiring removal
    ///    removes: an admission the key signed that a retiring removal had not seen is left out.
    ///    A key signs nothing else, and its admissions are never removals' signers.
    ///
    /// Each rule reads a statement's own past alone, so concurrent statements never decide each
    /// other.
    ///
    /// Accepted limit: with no trusted clock, a removed device can backdate removals of other
    /// devices, and those count as concurrent removals. A device holding such a removal can
    /// still be unlocked and in a thief's hands, and such a device already holds the whole
    /// journal. Should a fight leave no device standing, Reset Sync on any device starts a fresh
    /// journal from that device's data, under a new identity, and the others join it with a code.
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
            admissionKeys: state.admissionKeys.filter { !$0.value.retired },
        )
    }

    /// The grounded statements in causal order: each layer holds the statements whose whole past
    /// is in earlier layers, taken by id.
    private func causalOrder(_ entries: [String: Entry]) -> [Entry] {
        var grounded: [String: Bool] = [anchor: true]
        func isGrounded(_ id: String, depth: Int) -> Bool {
            if let known = grounded[id] { return known }
            guard depth < 4096, let entry = entries[id], entry.statement.kind != .found,
                  entry.seen.contains(anchor)
            else { return false }
            grounded[id] = false
            let result = entry.seen.allSatisfy { predecessor in
                isGrounded(predecessor, depth: depth + 1)
                    && entries[predecessor].map { $0.seen.isSubset(of: entry.seen) } == true
            }
            grounded[id] = result
            return result
        }
        let ids = entries.keys.filter { isGrounded($0, depth: 0) }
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

    /// The devices and admission keys a set of statements establishes.
    private struct State {
        var members: [SyncDeviceID: Member] = [:]
        var admissionKeys: [SyncDeviceID: AdmissionKey] = [:]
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
            var state = State()
            for entry in taken where entry.statement.kind != .admit {
                if let key = SyncMembershipRecord.admissionKey(named: entry.statement, id: entry.id) {
                    state.admissionKeys[.admission(key.signingKey)] = key
                }
            }
            var removalsOf: [SyncDeviceID: [Entry]] = [:]
            for entry in taken where entry.statement.kind == .remove {
                removalsOf[entry.statement.device, default: []].append(entry)
                for (signer, key) in state.admissionKeys where entry.seen.contains(key.introducedBy) {
                    removalsOf[signer, default: []].append(entry)
                }
            }
            for entry in taken where entry.statement.kind != .remove {
                let statement = entry.statement
                if entry.id != anchor {
                    let unseenByRemover = removalsOf[statement.signer, default: []].contains { !$0.seen.contains(entry.id) }
                    let signerHeld = statement.signer.isAdmissionKey
                        ? state.admissionKeys[statement.signer] != nil
                        : state.members[statement.signer] != nil
                    guard signerHeld, !unseenByRemover else { continue }
                }
                if state.members[statement.device] == nil {
                    state.members[statement.device] = SyncMembershipRecord.member(from: statement)
                }
            }
            for target in removalsOf.keys {
                state.members[target]?.removed = true
                state.admissionKeys[target]?.retired = true
            }
            return state
        }
    }

    /// The admission key a founding statement or a removal names, when it names a whole one.
    fileprivate static func admissionKey(named statement: SyncMembershipStatement, id: String) -> AdmissionKey? {
        guard statement.kind != .admit, let signingKey = statement.admissionKey, signingKey.count == 32,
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
