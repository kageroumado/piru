import CryptoKit
import Foundation

/// One signed statement about a journal's devices: the journal founded by its first device, a
/// device admitted, or a device removed. Each is signed by the device that makes it, under the
/// membership context, and names the newest statements that device held when it signed (`seen`):
/// with everything they saw in turn, that is every statement it held, which is what lets a removal
/// say which of the removed device's statements stand. An admission may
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
        /// The journal shared with a linked person (`person`) in a `scope`, signed by an owner
        /// device: Share My Journal (rule 7).
        case share
        /// Sharing with `person` stopped, signed by an owner device: Stop Sharing (rule 7).
        case stop
    }

    let kind: Kind
    let journal: UUID
    /// The device the statement is about.
    let device: SyncDeviceID
    /// The signing device. For `found` it is `device` itself; for an admission signed by an
    /// admission key it is that key's ``SyncDeviceID/admission(_:)`` id.
    let signer: SyncDeviceID
    /// The person the device belongs to (`found`, `admit`), or the person shared with (`share`,
    /// `stop`).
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
    /// What a `share` lets the person read: ``SyncShareScope``'s raw value.
    var scope: String?
    /// On an owner device's admission of a linked person's device: the anchor of that person's
    /// own journal record, the record the admission follows (rule 7).
    var follows: String?
    /// The signer's wall clock in milliseconds. Shown as the added date; never ordered by.
    let at: Int64
    /// The frontier of what the signer's record held when it signed, sorted: the ids of the
    /// statements no other statement it held had seen. The statement's past is these and,
    /// transitively, everything they saw.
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
    /// ``SyncMembershipRecord/maxPlatformBytes``, at most ``SyncMembershipRecord/maxSeenCount``
    /// `seen` ids, each within ``SyncMembershipRecord/maxSeenIDBytes``, and the payload beside
    /// its `seen` ids within ``SyncMembershipRecord/maxStatementBytes``.
    func keepsLimits(_ statement: SyncMembershipStatement) -> Bool {
        typealias Record = SyncMembershipRecord
        guard (statement.name?.utf8.count ?? 0) <= Record.maxNameBytes,
              (statement.platform?.utf8.count ?? 0) <= Record.maxPlatformBytes,
              statement.seen.count <= Record.maxSeenCount,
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
/// device already admitted. Removing an owner device is final: a removed device id never returns, and a removed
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
        /// The person is the owner, or someone the journal is not shared with now.
        case notShared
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
        /// The signer of the first standing removal of it, in causal order. `nil` for a device
        /// removed because two standing admissions name its id with different keys.
        var removedBy: SyncDeviceID?
        /// The id of the standing admission that admitted it: the anchor, for the founder. For a
        /// linked person's device, its latest standing admission.
        var admission = ""
        /// For a linked person's device: the anchor of the person's own record its latest
        /// admission follows (rule 7).
        var follows: String?
    }

    /// A statement a new one may cite in `seen`: one no other citable statement had seen.
    struct Head: Hashable, Sendable {
        let id: String
        let signer: SyncDeviceID
        /// Its signer is an active member or a current admission key.
        let active: Bool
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
        /// Ids of the statements whose signature verified in their own past.
        let verified: Set<String>
        /// The statements a new one may cite: the verified ones that stand or whose signer is
        /// active, leaving out a removed device's standing removals, less those another of them
        /// saw. A new statement cites at most ``maxSeenCount`` of them
        /// (``frontier(for:citing:)``), so it never waits on one that cannot count.
        let heads: [Head]
        /// Ids of the counting statements that stand (rule 5), whoever signed them.
        let standing: Set<String>
        /// The admission keys no counting removal has retired, by their signer id: usually one,
        /// two after concurrent removals.
        let admissionKeys: [SyncDeviceID: AdmissionKey]
        /// The signer ids of the admission keys a standing removal retired.
        let retiredKeys: Set<SyncDeviceID>
        /// Every linked person a standing `share` names, shared now or stopped (rule 7).
        var shares: [UUID: Share] = [:]

        /// The owner's active devices: Your Devices.
        var ownerDevices: [Member] {
            active.filter { $0.person == owner }
        }

        var active: [Member] {
            members.values.filter { !$0.removed }.sorted { ($0.addedAt, $0.device) < ($1.addedAt, $1.device) }
        }

        func isActive(_ device: SyncDeviceID) -> Bool {
            members[device].map { !$0.removed } ?? false
        }

        /// Every head, sorted.
        var frontier: [String] {
            heads.map(\.id).sorted()
        }

        /// What a statement `signer` makes now lists as `seen`, sorted: every head when they fit
        /// in ``maxSeenCount``, since `required` is then in their past. Past that, `required`
        /// whole (what the statement must have in its past to count or to do its work: the
        /// signer's admission, a removal's target's, every current admission key's `found` or
        /// `rekey`), then its own heads, then active signers' heads, then the rest. A head left
        /// out is concurrent with the new statement, which is all it costs, so a flood of
        /// concurrent statements never stops a member from signing, nor cuts what a removal must
        /// retire. `required` is never cut: past ``maxSeenCount`` the statement is refused.
        func frontier(for signer: SyncDeviceID, citing required: [String] = []) -> [String] {
            // Each required statement stands, so a head is it or has it in its past.
            guard heads.count > SyncMembershipRecord.maxSeenCount else { return frontier }
            var picked: [String] = []
            var taken: Set<String> = []
            for id in required where !id.isEmpty && taken.insert(id).inserted {
                picked.append(id)
            }
            let ordered = heads.filter { $0.signer == signer }.map(\.id)
                + heads.filter { $0.active && $0.signer != signer }.map(\.id) + heads.map(\.id)
            for id in ordered where picked.count < SyncMembershipRecord.maxSeenCount && taken.insert(id).inserted {
                picked.append(id)
            }
            return picked.sorted()
        }

        /// What the engine merges under: every device ever admitted, a removed one as `retired`,
        /// so the writes it made before removal still merge when another device forwards them.
        ///
        /// A linked person's devices are retired while sharing with them is stopped: nothing is
        /// sealed to them and nothing they send is taken, but every person ever shared with stays
        /// a writer, so what they wrote before still merges when an owner device forwards it.
        var membership: SyncMembership {
            var membership = SyncMembership(owner: owner)
            for member in members.values {
                let stopped = member.person != owner && shares[member.person]?.scope == nil
                membership.devices[member.device] = SyncMembership.Device(
                    person: member.person, signingKey: member.signingKey, agreementKey: member.agreementKey,
                    retired: member.removed || stopped,
                )
            }
            membership.writers = Set(shares.keys)
            membership.readers = shares.compactMapValues(\.scope)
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
        /// The journal's owner, as the anchor names them.
        var owner: UUID?
        /// The signing keys that stored admissions under the owner, and the anchor, name for each
        /// device, in the order they arrived; which one a device signs with is its standing
        /// admission's (``resolve()``). A linked person's device has none, so nothing it signs is
        /// ever stored (rule 7).
        var keys: [SyncDeviceID: [Data]] = [:]
        /// For each held statement, how many ids in its `seen` are absent.
        var missing: [String: Int] = [:]
        /// For each absent id, the held statements that list it.
        var waiters: [String: [String]] = [:]
        /// The stored statements' sizes (``SignedSyncMembershipStatement/size``), all together.
        var bytes = 0
        /// The sizes of the stored statements outside ``settled``, all together.
        var heldBytes = 0
        /// The active members' keys in the last resolution.
        var active: [SyncDeviceID: Data] = [:]
        /// The devices the last resolution marks removed, and the admission keys it retires.
        var retired: Set<SyncDeviceID> = []
        /// Every device the last resolution admits, removed ones included.
        var admitted: Set<SyncDeviceID> = []
        /// The verified statements of the last resolution that stand or are signed by an active
        /// member, and those inserted since, signed by an active member with their whole past
        /// present and settled. These fill the main budget; every other stored statement is
        /// unsettled and fills the held one, verified or not.
        var settled: Set<String> = []
        /// How many unsettled statements each signer has stored.
        var unsettledPerSigner: [SyncDeviceID: Int] = [:]
        /// Removals, and statements by members active here, taken past the unsettled limits
        /// because they stand in the record they came from, with the past they lacked: the next
        /// resolution keeps those that settle here and what they stand on.
        var provisional: Set<String> = []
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
    /// most ``maxUnsettledPerSigner`` statements per signer that wait on absent predecessors, the
    /// first by id.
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
        // By id, so the cap keeps the same statements in every process.
        for id in statements.keys.sorted() {
            guard let signed = statements[id], signed.id == id, let statement = signed.statement else { continue }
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
        let byID = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
        // Popped from the end: predecessors first.
        var ready = Self.predecessorsFirst(byID.mapValues(\.statement.seen)).reversed().compactMap { byID[$0] }
        while let next = ready.popLast() {
            let named = keyCounts(next.statement.namedSigners)
            switch insert(next.signed, id: next.id, next.statement, capped: false, cited: true) {
            case .stored:
                for (signer, count) in named where keyCount(signer) > count {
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

    /// The ids of `seen` in an order that puts each statement after every predecessor of it that
    /// is there, each layer by id; statements on a cycle come last, by id.
    static func predecessorsFirst(_ seen: [String: [String]]) -> [String] {
        var waitingOn: [String: Int] = [:]
        var dependents: [String: [String]] = [:]
        for (id, predecessors) in seen {
            let present = Set(predecessors).filter { seen[$0] != nil && $0 != id }
            waitingOn[id] = present.count
            for predecessor in present {
                dependents[predecessor, default: []].append(id)
            }
        }
        var order: [String] = []
        var layer = waitingOn.filter { $0.value == 0 }.keys.sorted()
        while !layer.isEmpty {
            order += layer
            var next: [String] = []
            for id in layer {
                for dependent in dependents[id] ?? [] {
                    waitingOn[dependent, default: 1] -= 1
                    if waitingOn[dependent] == 0 {
                        next.append(dependent)
                    }
                }
            }
            layer = next.sorted()
        }
        if order.count < seen.count {
            let placed = Set(order)
            order += seen.keys.filter { !placed.contains($0) }.sorted()
        }
        return order
    }

    private mutating func storeAnchor(_ founding: SignedSyncMembershipStatement) {
        guard founding.id == anchor, let statement = founding.statement, statement.kind == .found,
              statement.journal == journal, statement.seen.isEmpty, statement.signer == statement.device,
              let key = statement.signingKey, founding.keepsLimits(statement), founding.isSigned(by: key)
        else { return }
        index.owner = statement.person
        store(founding, id: anchor, statement, key: key, absent: [], counts: true)
    }

    // MARK: Merging

    /// The most bytes a record's statements take, all together
    /// (``SignedSyncMembershipStatement/size``). The record travels whole in one sealed envelope,
    /// whose largest padded size is 1 MiB; its JSON is at most 4/3 of this plus a few dozen bytes
    /// a statement, which leaves room for the envelope's header and wraps even when compression
    /// gains nothing.
    static let maxRecordBytes = 512 * 1024
    /// The part of ``maxRecordBytes`` that statements outside the last resolution's verified set
    /// may fill: held ones, waiting on predecessors, and ones whose signer was not admitted in
    /// their past. A statement that counts on arrival fills the rest, so what a removed device or
    /// its puppets send never crowds out a member's admission or removal.
    static let maxHeldBytes = 64 * 1024
    /// The most bytes a statement's payload takes beside the ids in its `seen` list, each of
    /// which takes at most ``maxSeenIDBytes``.
    static let maxStatementBytes = 2048
    static let maxSeenIDBytes = 64
    /// The most ids in a statement's `seen`: its frontier, which is one id when its signer had
    /// heard of everything before, and one per concurrent branch it merged otherwise.
    static let maxSeenCount = 64
    /// The most UTF-8 bytes of a statement's `name`, and of its `platform`.
    static let maxNameBytes = 64
    static let maxPlatformBytes = 32
    /// The most unsettled statements one signer may have stored: held ones, waiting on
    /// predecessors, and ones by a signer the last resolution leaves inactive. At this many the
    /// record refuses that signer's next, unless a statement names it in `seen`.
    static let maxUnsettledPerSigner = 16

    /// What the unsettled statements fill, against ``maxHeldBytes``.
    var unsettledBytes: Int {
        index.heldBytes
    }

    /// Takes in every statement of `other` for the same journal and anchor that ``insert(_:)``
    /// accepts, predecessors first, then resolves once. A statement in the past of a statement of
    /// `other` by a member active here goes in past the limits on unsettled statements, since that
    /// one cannot count without it. Answers whether the record changed: a statement taken in
    /// provisionally that does not settle here leaves it as it was.
    @discardableResult
    mutating func merge(_ other: Self) -> Bool {
        guard other.journal == journal, other.anchor == anchor else { return false }
        let held = Set(statements.keys)
        let citers = other.index.decoded.filter { id, statement in
            index.active[statement.signer].map { $0 == other.index.signedWith[id] } == true
        }.keys
        let cited = other.past(of: citers.flatMap { other.index.decoded[$0]?.seen ?? [] })
        let fresh = other.index.decoded.filter { statements[$0.key] == nil }
        var changed = false
        // A statement whose signer's key arrives later in this merge waits for it: its order
        // among the fresh ones says nothing of predecessors that are already here.
        var waiting: [SyncDeviceID: [String]] = [:]
        var ready = Array(Self.predecessorsFirst(fresh.mapValues(\.seen)).reversed())
        while let id = ready.popLast() {
            guard let signed = other.statements[id], let statement = fresh[id] else { continue }
            let named = keyCounts(statement.namedSigners)
            switch insert(signed, id: id, statement, capped: true, cited: cited.contains(id)) {
            case .stored:
                changed = true
                for (signer, count) in named where keyCount(signer) > count {
                    ready += (waiting.removeValue(forKey: signer) ?? []).reversed()
                }
            case .unknownKey:
                waiting[statement.signer, default: []].append(id)
            case .refused:
                break
            }
        }
        // A removal, or a statement by a member active here, that stands in `other` but is
        // refused here, or lacks part of its past here (a signer's limits, filled by statements
        // that never count, refused it or them), goes in provisionally with the past it lacks.
        let lackingPast = other.lackingPast(here: self, among: fresh.keys.filter { id in
            fresh[id]?.kind == .remove || fresh[id].map { index.active[$0.signer] == other.index.signedWith[id] } == true
        })
        let standing = lackingPast.isEmpty ? [] : (try? other.resolve().standing) ?? []
        for id in lackingPast.sorted() where standing.contains(id) {
            let lacking = other.past(of: [id]).filter { statements[$0] == nil }
            for next in Self.predecessorsFirst(other.index.decoded.filter { lacking.contains($0.key) }.mapValues(\.seen)) {
                guard let signed = other.statements[next], let decoded = other.index.decoded[next],
                      index.bytes - index.heldBytes + signed.size <= Self.maxRecordBytes - Self.maxHeldBytes,
                      insert(signed, id: next, decoded, capped: false, cited: false) == .stored
                else { break }
                index.provisional.insert(next)
                changed = true
            }
        }
        if changed {
            refresh()
        }
        return changed && Set(statements.keys) != held
    }

    /// Stores one statement as it arrived, keyed by its own hash, when it could count: it
    /// decodes, names this journal, founds nothing, keeps the statement limits
    /// (``SignedSyncMembershipStatement/keepsLimits(_:)``), names a predecessor, and is signed by
    /// a key that an admission in the record already names for its signer. A `seen` that names
    /// a statement already in the past of another it names is taken as it is: the past is the
    /// same, and ``maxSeenCount`` bounds the bytes. An admission naming another key for a device
    /// already named goes in like any statement: it binds only its own key, so one that never
    /// stands shadows no other (``resolve()``, rule 3). Any statement that takes the record past
    /// ``maxRecordBytes`` is refused.
    ///
    /// A statement counts on arrival when its signer is a member active in the last resolution
    /// and its whole past is present and settled; it goes in while the settled statements stay
    /// within ``maxRecordBytes`` less ``maxHeldBytes``. Any other is unsettled: it goes in while
    /// its signer has fewer than ``maxUnsettledPerSigner`` stored and the unsettled ones stay
    /// within ``maxHeldBytes``, or past both when a statement by an active member that waits on it,
    /// or that arrives beside it, has it in its past. Resolving drops the unsettled statements of
    /// a signer it finds removed, retired or never admitted that no statement left names in
    /// `seen` (``droppable()``). A statement by a removed device is still taken in up to the cap:
    /// a concurrent removal it signed can stand (``resolve()``, rule 5), and then it and what it
    /// stands on count. The caller resolves after its inserts.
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
              !decoded.seen.isEmpty, statement.keepsLimits(decoded),
              index.bytes + statement.size <= Self.maxRecordBytes
        else { return .refused }
        // An admission key signs admissions only.
        guard !decoded.signer.isAdmissionKey || decoded.kind == .admit else { return .refused }
        // Until an admission naming a key that verifies it arrives, the statement waits.
        guard let key = index.keys[decoded.signer]?.first(where: statement.isSigned(by:)) else { return .unknownKey }
        let seen = Set(decoded.seen)
        let absent = seen.filter { statements[$0] == nil }
        let counts = absent.isEmpty && index.active[decoded.signer] == key && seen.isSubset(of: index.settled)
        if capped {
            if counts {
                guard index.bytes - index.heldBytes + statement.size <= Self.maxRecordBytes - Self.maxHeldBytes else {
                    return .refused
                }
            } else if !cited, !isAwaitedByActiveMember(id) {
                let fits = index.unsettledPerSigner[decoded.signer, default: 0] < Self.maxUnsettledPerSigner
                    && index.heldBytes + statement.size <= Self.maxHeldBytes
                guard fits else { return .refused }
            }
        }
        store(statement, id: id, decoded, key: key, absent: absent, counts: counts)
        return .stored
    }

    private func keyCount(_ signer: SyncDeviceID) -> Int {
        index.keys[signer]?.count ?? 0
    }

    /// How many keys the record names for each of `signers`, so a caller can tell which gained one.
    private func keyCounts(_ signers: [SyncDeviceID]) -> [SyncDeviceID: Int] {
        Dictionary(signers.map { ($0, keyCount($0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether a stored statement by a member active in the last resolution waits on `id`, itself
    /// or through other stored statements that wait.
    private func isAwaitedByActiveMember(_ id: String) -> Bool {
        var visited: Set<String> = [id]
        var stack = [id]
        while let next = stack.popLast() {
            for waiter in index.waiters[next] ?? [] where visited.insert(waiter).inserted {
                if let signer = index.decoded[waiter]?.signer, index.active[signer] == index.signedWith[waiter] {
                    return true
                }
                stack.append(waiter)
            }
        }
        return false
    }

    /// Those of `candidates` whose past in this record, themselves included, is not all in `here`.
    private func lackingPast(here: Self, among candidates: [String]) -> Set<String> {
        guard !candidates.isEmpty else { return [] }
        var whole: Set<String> = []
        for id in Self.predecessorsFirst(index.decoded.mapValues(\.seen)) where here.statements[id] != nil
            && index.decoded[id]?.seen.allSatisfy({ statements[$0] == nil || whole.contains($0) }) == true {
            whole.insert(id)
        }
        return Set(candidates.filter { !whole.contains($0) })
    }

    /// The statements of this record in the past of `ids`, `ids` included.
    private func past(of ids: [String]) -> Set<String> {
        var past = Set(ids)
        var stack = ids
        while let next = stack.popLast() {
            for predecessor in index.decoded[next]?.seen ?? [] where statements[predecessor] != nil {
                if past.insert(predecessor).inserted {
                    stack.append(predecessor)
                }
            }
        }
        return past
    }

    private mutating func store(
        _ signed: SignedSyncMembershipStatement, id: String, _ statement: SyncMembershipStatement, key: Data,
        absent: Set<String>, counts: Bool,
    ) {
        statements[id] = signed
        index.decoded[id] = statement
        index.signedWith[id] = key
        index.bytes += signed.size
        if statement.kind == .found || (statement.kind == .admit && statement.person == index.owner),
           let named = statement.signingKey {
            addKey(named, for: statement.device)
        }
        if statement.kind == .found || statement.kind == .rekey, let admission = statement.admissionKey {
            addKey(admission, for: .admission(admission))
        }
        if counts {
            index.settled.insert(id)
            // The device it admits counts as active until the next resolution, so its own
            // statements later in the same merge count on arrival too.
            if statement.kind == .admit, statement.person == index.owner, let named = statement.signingKey,
               index.active[statement.device] == nil, !index.retired.contains(statement.device) {
                index.active[statement.device] = named
            }
        } else {
            index.unsettledPerSigner[statement.signer, default: 0] += 1
            index.heldBytes += signed.size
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

    private mutating func addKey(_ key: Data, for device: SyncDeviceID) {
        if index.keys[device]?.contains(key) != true {
            index.keys[device, default: []].append(key)
        }
    }

    /// Settles the statements that count in a fresh resolution, by the members it leaves active,
    /// then drops what ``droppable()`` finds.
    private mutating func refresh() {
        guard let resolved = try? resolve() else {
            index.active = [:]
            index.retired = []
            index.admitted = []
            index.settled = []
            index.heldBytes = index.bytes
            index.unsettledPerSigner = unsettledPerSigner(settled: [])
            return
        }
        // The signers whose statements count: the owner's active devices and current keys.
        var active = Dictionary(uniqueKeysWithValues: resolved.ownerDevices.map { ($0.device, $0.signingKey) })
        for (signer, key) in resolved.admissionKeys {
            active[signer] = key.signingKey
        }
        let index = index
        let settled = resolved.verified.filter { id in
            resolved.standing.contains(id) || index.decoded[id].map { active[$0.signer] == index.signedWith[id] } == true
        }
        self.index.settled = settled
        self.index.heldBytes = statements.reduce(0) { $0 + (settled.contains($1.key) ? 0 : $1.value.size) }
        self.index.active = active
        self.index.retired = Set(resolved.members.values.filter(\.removed).map(\.device)).union(resolved.retiredKeys)
        self.index.admitted = Set(resolved.members.keys)
        self.index.unsettledPerSigner = unsettledPerSigner(settled: settled)
        let unsettled = self.index.provisional.subtracting(settled)
        let stays = past(of: statements.keys.filter { !unsettled.contains($0) }.flatMap { index.decoded[$0]?.seen ?? [] })
        let dropped = droppable().union(unsettled.subtracting(stays))
        self.index.provisional = []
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

    /// The unsettled statements by a removed device, a retired admission key, or a device no
    /// standing admission admits, that no statement left names in `seen`: none of them counts
    /// now, and nothing waits on them. Should a later statement make one count, its signer, or a
    /// device that kept it, sends it again, and what an active signer sends goes in settled. A
    /// removed device's removal of an admitted device stays: a removal of its signer that arrives
    /// later can put the two on a ring, where both stand.
    private func droppable() -> Set<String> {
        var remaining = Set(statements.keys.filter { id in
            guard !index.settled.contains(id), let statement = index.decoded[id] else { return false }
            let signer = statement.signer
            if !signer.isAdmissionKey, !index.admitted.contains(signer) {
                return true
            }
            return index.retired.contains(signer)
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
    /// and its whole past, the lowest id when there are several. `nil` when the record holds no
    /// such removal.
    func removalNotice(of device: SyncDeviceID, by remover: SyncDeviceID) -> Self? {
        guard let id = index.decoded.filter({ $0.value.kind == .remove && $0.value.device == device && $0.value.signer == remover })
            .keys.min()
        else { return nil }
        let held = past(of: [id])
        return try? Self(journal: journal, anchor: anchor, statements: statements.filter { held.contains($0.key) })
    }

    /// How `device` is out of the journal, or `nil` while it is active or the record has no
    /// verified admission of it yet.
    struct Removal: Equatable, Sendable {
        /// The signer of the first standing removal of it, in causal order. `nil` when no
        /// removal names it: its admission fell, or its id was contested.
        let remover: SyncDeviceID?
        /// It was out in a fight it took part in (``isRemovedMutually(_:)``).
        let mutual: Bool
    }

    /// How `device` is out: a standing removal names it, two standing admissions contest its
    /// id, or its own admission verified and then fell, as a key-signed one does when a removal
    /// it had not seen retires the key. `nil` while it is active, or while no verified admission
    /// of it is here, as for a device still joining.
    func removal(of device: SyncDeviceID) -> Removal? {
        guard let resolved = try? resolve() else { return nil }
        if let member = resolved.members[device] {
            return member.removed ? Removal(remover: member.removedBy, mutual: isRemovedMutually(device)) : nil
        }
        let admitted = resolved.verified.contains { id in
            index.decoded[id].map { $0.kind == .admit && $0.device == device } == true
        }
        return admitted ? Removal(remover: nil, mutual: isRemovedMutually(device)) : nil
    }

    /// Whether `device` is out in a fight it took part in: a removal it signed stands, and no
    /// standing removal of it had seen that removal. That holds on a ring of removals, for the
    /// remover of a device that removed it through a puppet, and for a remover whose own
    /// admission fell in the fight.
    func isRemovedMutually(_ device: SyncDeviceID) -> Bool {
        guard let resolved = try? resolve(), !resolved.isActive(device) else { return false }
        let removals = resolved.standing.filter { index.decoded[$0]?.kind == .remove }
        let byIt = removals.filter { index.decoded[$0]?.signer == device }
        let ofIt = removals.filter { index.decoded[$0]?.device == device }.map { past(of: [$0]) }
        return byIt.contains { id in !ofIt.contains { $0.contains(id) } }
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
        // A linked person's device goes in with ``admitLinked(_:person:follows:by:now:)``.
        guard person == resolved.owner else { throw SignError.notShared }
        if let existing = resolved.members[device] {
            guard !existing.removed, existing.signingKey == signingKey, existing.agreementKey == agreementKey else {
                throw SignError.deviceTaken
            }
            return
        }
        try sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: device, signer: identity.device, person: person,
            signingKey: signingKey, agreementKey: agreementKey, name: Self.fitted(name, Self.maxNameBytes), platform: Self.fitted(platform, Self.maxPlatformBytes), at: now,
            seen: resolved.frontier(for: identity.device, citing: [resolved.members[identity.device]?.admission ?? ""]),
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
        let required = [resolved.members[identity.device]?.admission ?? ""] + keyIntroducers(resolved)
        try sign(SyncMembershipStatement(
            kind: .rekey, journal: journal, device: identity.device, signer: identity.device,
            admissionKey: admission.signingKey, admissionAgreementKey: admission.agreementKey, at: now,
            seen: resolved.frontier(for: identity.device, citing: minimal(required)),
        ), with: identity)
    }

    /// Removes `device` on `identity`'s signature. Nothing is wrapped to it from then on. The
    /// removal of an owner device retires every admission key this device knows of and names none,
    /// so a removed device holding a key cannot admit itself again until a rekey names a fresh
    /// one: its `seen` holds the `found` or `rekey` of every current key whatever a flood of
    /// concurrent heads leaves out, less those `device` signed, which fall with it. The removal of
    /// a linked person's device cites its latest standing admissions and removals instead, so it
    /// is the latest statement about that device (rule 7).
    mutating func remove(_ device: SyncDeviceID, by identity: SyncIdentity, now: Int64) throws {
        let resolved = try resolve()
        guard let me = resolved.members[identity.device], !me.removed,
              me.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        guard let member = resolved.members[device], device != identity.device else { throw SignError.unknownDevice }
        guard !member.removed else { return }
        let required = member.person == resolved.owner
            ? [member.admission] + keyIntroducers(resolved, besides: device)
            : latestLinked(about: device, resolved: resolved)
        try sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: device, signer: identity.device, at: now,
            seen: resolved.frontier(for: identity.device, citing: minimal([me.admission] + required)),
        ), with: identity.signingKey)
    }

    /// The `found` or `rekey` that named each current admission key, less those `signer` signed.
    private func keyIntroducers(_ resolved: Resolved, besides signer: SyncDeviceID? = nil) -> [String] {
        resolved.admissionKeys.values.map(\.introducedBy).filter { index.decoded[$0]?.signer != signer }
    }

    /// `ids` less every one in the past of another, sorted: the same past in fewer ids.
    private func minimal(_ ids: [String]) -> [String] {
        let unique = Set(ids.filter { !$0.isEmpty })
        let earlier = past(of: unique.flatMap { index.decoded[$0]?.seen ?? [] })
        return unique.subtracting(earlier).sorted()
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
            seen: resolved.frontier(for: key.signer, citing: [resolved.admissionKeys[key.signer]?.introducedBy ?? ""]),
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
        /// Its place in causal order.
        let index: Int
        /// Its whole causal past: what its `seen` names and, transitively, everything they saw.
        let past: Positions
    }

    /// A set of grounded statements by their place in causal order, one bit each, so a
    /// statement's whole past costs a bit per statement however deep the record is.
    private struct Positions {
        private var words: [UInt64]

        init(count: Int) {
            words = Array(repeating: 0, count: (count + 63) / 64)
        }

        func contains(_ index: Int) -> Bool {
            words[index >> 6] & (1 << UInt64(index & 63)) != 0
        }

        mutating func insert(_ index: Int) {
            words[index >> 6] |= 1 << UInt64(index & 63)
        }

        mutating func formUnion(_ other: Self) {
            for word in words.indices {
                words[word] |= other.words[word]
            }
        }

        func isSubset(of other: Self) -> Bool {
            zip(words, other.words).allSatisfy { $0 & ~$1 == 0 }
        }

        /// The positions held, in causal order.
        var members: [Int] {
            var members: [Int] = []
            for (word, bits) in words.enumerated() where bits != 0 {
                var rest = bits
                while rest != 0 {
                    members.append(word << 6 + rest.trailingZeroBitCount)
                    rest &= rest - 1
                }
            }
            return members
        }
    }

    /// The members the statements establish from the anchor, decided by the set of statements
    /// alone, whatever order they arrived in, in one pass over them in causal order:
    ///
    /// 1. **Grounding.** A statement takes part only once its `seen` names at least one statement
    ///    and every id in it is present and grounded, down to the anchor. Its past is what `seen`
    ///    names and, transitively, everything those saw; every rule that asks whether a statement
    ///    had seen another asks whether the other is in its past. Until then it waits. Statements
    ///    are taken in causal order, layer by layer, each layer by id.
    /// 2. **Verified.** A statement is verified when its signer is admitted in the state its past
    ///    builds (rule 5) and its signature verifies with the key the signer was admitted under.
    /// 3. **Admission.** A verified admission counts when its signer is active in that state and
    ///    the state has never admitted the id.
    /// 4. **Removal.** A verified removal counts when its signer is active in that state and the
    ///    state has admitted the target, another device than the signer. Any device can be
    ///    removed this way, the founder too. A removal of the signer itself counts for nothing: a
    ///    device leaves by turning sync off, and a removed device's backdated removal of itself
    ///    would otherwise retire the admission key (rule 6) under every device it had not seen.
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
    ///    standing admissions admit, each under the keys its admission names, with every device a
    ///    standing removal names marked removed. Each admission binds only its own keys: an id
    ///    that two standing admissions name with different keys is marked removed, and one
    ///    that a later admission names with the same keys keeps its first. A removed id never
    ///    returns.
    /// 6. **Admission keys.** The state also holds the admission keys that the anchor, its
    ///    standing removals and its standing `rekey` statements name. Every standing removal
    ///    retires each admission key named in its past. An admission signed by an admission key
    ///    is verified when the key is held and not retired in the state its past builds, and
    ///    counts as rule 3 says when it admits a device of the journal's owner. Rule 5 treats the
    ///    key as a device that each retiring removal removes: an admission the key signed that a
    ///    retiring removal had not seen does not stand. A key signs nothing else, and its
    ///    admissions are never removals' signers.
    /// 7. **Linked people.** Only the owner's devices sign: a statement by a device admitted under
    ///    another person counts for nothing. A linked person's device is active while its latest
    ///    statements are admissions (``linkedMember(_:)``), and an owner device's id is never theirs.
    ///
    /// Each rule reads a statement's own past alone, so concurrent statements never decide each
    /// other, except as rule 5 lets a removal void what its target signed concurrently.
    ///
    /// Accepted limit: with no trusted clock, a removed device can backdate a removal of the
    /// device that removed it, and that counts as a concurrent mutual removal, in which both
    /// devices go. A thief on a stolen device is out once any device removes it, and so is the
    /// device that removed it. Its removals of other devices fall, since the removal of it had
    /// not seen them, except those on a conflict with that removal: a removal of a device in
    /// the chain that admitted the remover, or of any device when the remover joined by the
    /// admission key, which every removal retires. Those stand, and take with them what they
    /// void (the protocol spec's accepted limit). The remover resets as any removed device does (sync off, a new
    /// identity, its data kept) and joins again with a code from a device still in. Should a
    /// fight leave no device standing, Reset Sync on any device starts a fresh journal from that
    /// device's data, and the others join it with a code.
    func resolve() throws -> Resolved {
        guard let founding = index.decoded[anchor], founding.kind == .found, index.signedWith[anchor] != nil,
              let owner = founding.person, SyncMembershipRecord.member(from: founding) != nil
        else { throw ResolveError.noAnchor }
        let order = causalOrder()
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        var entries: [Entry] = []
        entries.reserveCapacity(order.count)
        for (place, id) in order.enumerated() {
            guard let statement = index.decoded[id], let key = index.signedWith[id] else { continue }
            var past = Positions(count: order.count)
            for predecessor in statement.seen {
                // Grounding put every predecessor earlier in the order.
                guard let earlier = position[predecessor], earlier < place else { continue }
                past.insert(earlier)
                past.formUnion(entries[earlier].past)
            }
            entries.append(Entry(id: id, statement: statement, key: key, index: place, past: past))
        }

        var judge = Judge(entries: entries, owner: owner, position: position)
        for entry in entries {
            judge.judge(entry)
        }
        let verified = judge.verified.members
        let state = judge.state(of: judge.verified)
        // What a new statement cites: the verified statements that stand or whose signer is
        // active, less those another of them saw. What a removed device or its puppets signed
        // that does not stand never widens an honest frontier, and neither does a standing
        // removal whose signer is out: copies of one removal, each on a ring with the removal of
        // its signer, all stand, and a past holding some of a fight and not the rest could void
        // the signer's own admission there. Both sides of a fight are left out together.
        let active = Set(state.members.values.filter { !$0.removed }.map(\.device))
            .union(state.admissionKeys.filter { !$0.value.retired }.keys)
        let current = verified.filter { place in
            let statement = entries[place].statement
            if active.contains(statement.signer) { return true }
            return state.standing.contains(entries[place].id) && statement.kind != .remove
        }
        var seenByCurrent = Positions(count: entries.count)
        for place in current {
            seenByCurrent.formUnion(entries[place].past)
        }
        let heads = current.filter { !seenByCurrent.contains($0) }.map { place in
            Head(id: entries[place].id, signer: entries[place].statement.signer, active: active.contains(entries[place].statement.signer))
        }
        return Resolved(
            journal: journal, owner: owner, members: state.members, verified: Set(verified.map { entries[$0].id }),
            heads: heads.sorted { $0.id < $1.id },
            standing: state.standing, admissionKeys: state.admissionKeys.filter { !$0.value.retired },
            retiredKeys: Set(state.admissionKeys.filter(\.value.retired).keys), shares: state.shares,
        )
    }

    /// The ids of the grounded statements in causal order, the anchor first: each layer holds the
    /// statements whose whole past is in earlier layers, taken by id.
    private func causalOrder() -> [String] {
        let seen = index.decoded.filter { index.signedWith[$0.key] != nil }
            .compactMapValues { $0.kind == .found ? nil : Set($0.seen) }
        let grounded = Self.grounded(seen, anchor: anchor)
        return Self.predecessorsFirst(
            seen.filter { grounded.contains($0.key) }.mapValues(Array.init).merging([anchor: []]) { first, _ in first },
        )
    }

    /// Rule 1 over `seen`, each statement's `seen` by id: the anchor and every statement whose
    /// `seen` names at least one statement, each present and grounded. Walks with an explicit
    /// stack, so a chain of any depth costs no call stack.
    static func grounded(_ seen: [String: Set<String>], anchor: String) -> Set<String> {
        var result: [String: Bool] = [anchor: true]
        var onPath: Set<String> = []
        for start in seen.keys where result[start] == nil {
            var stack: [(id: String, expanded: Bool)] = [(start, false)]
            while let (id, expanded) = stack.popLast() {
                guard result[id] == nil else { continue }
                guard let past = seen[id], !past.isEmpty else {
                    result[id] = false
                    continue
                }
                if expanded {
                    onPath.remove(id)
                    // A predecessor still on the path is a cycle: it never grounds.
                    result[id] = past.allSatisfy { result[$0] == true }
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
        var shares: [UUID: Share] = [:]
    }

    private struct Judge {
        /// In causal order, the anchor first.
        let entries: [Entry]
        let owner: UUID
        let position: [String: Int]
        /// Rule 2.
        private(set) var verified: Positions
        /// Rules 3 and 4.
        private(set) var counting: Positions

        init(entries: [Entry], owner: UUID, position: [String: Int]) {
            self.entries = entries
            self.owner = owner
            self.position = position
            verified = Positions(count: entries.count)
            counting = verified
        }

        /// Rules 2 to 4 for one statement, whose predecessors have all been judged.
        mutating func judge(_ entry: Entry) {
            if entry.index == 0 {
                verified.insert(entry.index)
                counting.insert(entry.index)
                return
            }
            guard entry.past.isSubset(of: verified) else { return }
            let past = state(of: entry.past)
            let statement = entry.statement
            // Rules 3 and 7: an id is admitted once, and a linked person's device again after its
            // removal; an owner device's id never goes to a linked person.
            let admits = SyncMembershipRecord.member(from: statement) != nil && past.members[statement.device].map { known in
                statement.person != owner && known.person != owner
            } ?? true
            if statement.signer.isAdmissionKey {
                // Rule 6.
                guard statement.kind == .admit, let key = past.admissionKeys[statement.signer], !key.retired,
                      entry.key == key.signingKey
                else { return }
                verified.insert(entry.index)
                if admits, statement.person == owner {
                    counting.insert(entry.index)
                }
                return
            }
            guard let signer = past.members[statement.signer], entry.key == signer.signingKey else { return }
            verified.insert(entry.index)
            // Rule 7: only the owner's devices sign the owner's record.
            guard !signer.removed, signer.person == owner else { return }
            let counts = switch statement.kind {
            case .found: false
            case .admit: admits
            case .remove: past.members[statement.device] != nil && statement.device != statement.signer
            case .rekey: statement.device == statement.signer
            case .share, .stop: statement.person.map { $0 != owner } ?? false
            }
            if counts {
                counting.insert(entry.index)
            }
        }

        /// Rules 5 and 6: the members and admission keys a set of judged statements establishes.
        func state(of places: Positions) -> State {
            let taken = places.members.filter { counting.contains($0) }.map { entries[$0] }
            let standing = Standing(taken: taken).decide()
            var state = State(standing: standing)
            for entry in taken where standing.contains(entry.id) && entry.statement.kind != .admit {
                if let key = SyncMembershipRecord.admissionKey(named: entry.statement, id: entry.id) {
                    state.admissionKeys[.admission(key.signingKey)] = key
                }
            }
            // The owner's devices first: an id that a standing admission of the owner's names is
            // the owner's, and an admission naming it under another person is left out (rule 7).
            for entry in taken where standing.contains(entry.id) && (entry.index == 0 || entry.statement.kind == .admit) {
                let statement = entry.statement
                guard statement.person == owner, var member = SyncMembershipRecord.member(from: statement) else { continue }
                if let first = state.members[statement.device] {
                    // Rule 3: an id that standing admissions name with different keys is taken
                    // by neither.
                    if first.signingKey != member.signingKey || first.agreementKey != member.agreementKey {
                        state.members[statement.device]?.removed = true
                    }
                    continue
                }
                member.admission = entry.id
                state.members[statement.device] = member
            }
            let ownerDevices = Standing.ownerDevices(taken, owner: owner)
            var linked: [SyncDeviceID: [Entry]] = [:]
            for entry in taken where standing.contains(entry.id) && entry.index != 0 {
                let statement = entry.statement
                if statement.kind == .remove, ownerDevices.contains(statement.device) {
                    state.members[statement.device]?.removed = true
                    if state.members[statement.device]?.removedBy == nil {
                        state.members[statement.device]?.removedBy = statement.signer
                    }
                    // Rule 7: only a removal of an owner's device retires a key, the only devices
                    // a key admits.
                    for (signer, key) in state.admissionKeys where position[key.introducedBy].map(entry.past.contains) == true {
                        state.admissionKeys[signer]?.retired = true
                    }
                } else if statement.kind == .remove || (statement.kind == .admit && statement.person != owner),
                          !ownerDevices.contains(statement.device) {
                    linked[statement.device, default: []].append(entry)
                }
            }
            for (device, history) in linked {
                state.members[device] = SyncMembershipRecord.linkedMember(history)
            }
            state.shares = SyncMembershipRecord.shares(from: taken.filter { standing.contains($0.id) })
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
        /// In causal order.
        let taken: [Entry]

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

        /// The founder and every device a counting admission of the owner's names: removals of
        /// these alone retire admission keys (rule 7).
        static func ownerDevices(_ taken: [Entry], owner: UUID) -> Set<SyncDeviceID> {
            Set(taken.filter { $0.index == 0 || ($0.statement.kind == .admit && $0.statement.person == owner) }
                .map(\.statement.device))
        }

        private func graph() -> Graph? {
            guard let anchorIndex = taken.firstIndex(where: { $0.index == 0 }),
                  let owner = taken[anchorIndex].statement.person
            else { return nil }
            var graph = Graph(anchorIndex: anchorIndex, founder: taken[anchorIndex].statement.device)
            let ownerDevices = Self.ownerDevices(taken, owner: owner)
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
                    graph.supports[index] = introducers.filter { entry.past.contains(taken[$0].index) }
                    graph.defeaters[index] = graph.removals.filter { removal in
                        let past = taken[removal].past
                        return ownerDevices.contains(taken[removal].statement.device) && !past.contains(entry.index)
                            && introducers.contains { past.contains(taken[$0].index) }
                    }
                } else {
                    let admitting = (graph.admissionsOf[signer] ?? []) + (signer == graph.founder ? [anchorIndex] : [])
                    // Only an admission under the owner naming the key the statement verified with
                    // supports it: a linked person's devices sign nothing that counts (rule 7).
                    graph.supports[index] = admitting.filter { admission in
                        let statement = taken[admission].statement
                        return entry.past.contains(taken[admission].index) && (admission == anchorIndex
                            || (statement.signingKey == entry.key && statement.person == owner))
                    }
                    graph.defeaters[index] = (removalsOf[signer] ?? []).filter { removal in
                        removal != index && !taken[removal].past.contains(entry.index)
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

// MARK: - Linked people (rule 7)

nonisolated extension SyncMembershipRecord {
    /// Sharing with one linked person, as the standing `share` and `stop` statements leave it.
    struct Share: Hashable, Sendable {
        /// What they read; `nil` once sharing stopped.
        var scope: SyncShareScope?
        /// When the share in force was signed (the signer's clock, milliseconds), or when sharing
        /// stopped.
        var since: Int64
    }

    /// The most devices of one linked person an owner device keeps active in the record.
    static let maxLinkedDevices = 16
    /// The most admissions of one linked person's devices an owner device signs between two
    /// shares with them: what a thief on one of their devices can make the owner sign by churning
    /// their own record, admitting and removing puppets there.
    static let maxLinkedAdmissions = 32

    /// What one person's linked admissions agree on: an id two of them name with other keys or
    /// under other people is taken by neither.
    private struct LinkedIdentity: Hashable {
        let person: UUID
        let signingKey: Data
        let agreementKey: Data
    }

    /// Rule 7: a linked person's device as the standing statements about it leave it, all signed
    /// by owner devices, in causal order. It is active while every latest of them (those no other
    /// has in its past) is an admission, so a re-admission after a removal brings it back and a
    /// removal concurrent with an admission wins. An id its admissions name with other keys or
    /// under other people is removed for good.
    private static func linkedMember(_ history: [Entry]) -> Member? {
        let admissions = history.filter { $0.statement.kind == .admit }
        guard let first = admissions.first, var member = member(from: first.statement) else { return nil }
        let named = Set(admissions.compactMap { entry in
            Self.member(from: entry.statement).map {
                LinkedIdentity(person: $0.person, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
            }
        })
        member.admission = first.id
        member.follows = first.statement.follows
        guard named.count == 1 else {
            member.removed = true
            return member
        }
        let latest = history.filter { entry in
            !history.contains { $0.index != entry.index && $0.past.contains(entry.index) }
        }
        if let last = latest.last(where: { $0.statement.kind == .admit }) ?? admissions.last {
            member.admission = last.id
            member.follows = last.statement.follows
        }
        if let removal = latest.first(where: { $0.statement.kind == .remove }) {
            member.removed = true
            member.removedBy = removal.statement.signer
        }
        return member
    }

    /// Rule 7.5: each linked person's sharing, from the standing `share` and `stop` statements.
    /// The latest of a person's are those no other of theirs has in its past. The person is
    /// shared when every latest one is a `share`; concurrent shares take the narrower scope and
    /// the earlier date. A `stop` concurrent with a `share` wins, so sharing ends.
    private static func shares(from standing: [Entry]) -> [UUID: Share] {
        var byPerson: [UUID: [Entry]] = [:]
        for entry in standing where entry.statement.kind == .share || entry.statement.kind == .stop {
            if let person = entry.statement.person {
                byPerson[person, default: []].append(entry)
            }
        }
        var shares: [UUID: Share] = [:]
        for (person, entries) in byPerson {
            let latest = entries.filter { entry in !entries.contains { $0.past.contains(entry.index) } }
            if latest.allSatisfy({ $0.statement.kind == .share }) {
                let scopes = latest.map { SyncShareScope(rawValue: $0.statement.scope ?? "") ?? .sessions }
                shares[person] = Share(
                    scope: scopes.dropFirst().reduce(scopes[0]) { $0.narrowed(by: $1) },
                    since: latest.map(\.statement.at).min() ?? 0,
                )
            } else {
                let stops = latest.filter { $0.statement.kind == .stop }.map(\.statement.at)
                shares[person] = Share(scope: nil, since: stops.max() ?? 0)
            }
        }
        return shares
    }

    /// Shares the journal with `person` in `scope` on `identity`'s signature, which must be an
    /// active owner device's: Share My Journal.
    mutating func share(with person: UUID, scope: SyncShareScope, by identity: SyncIdentity, now: Int64) throws {
        try signAsOwner(kind: .share, person: person, scope: scope, by: identity, now: now)
    }

    /// Stops sharing with `person` on `identity`'s signature, which must be an active owner
    /// device's: Stop Sharing. Their devices stay in the record, retired until a new `share`.
    mutating func stopSharing(with person: UUID, by identity: SyncIdentity, now: Int64) throws {
        try signAsOwner(kind: .stop, person: person, scope: nil, by: identity, now: now)
    }

    private mutating func signAsOwner(
        kind: SyncMembershipStatement.Kind, person: UUID, scope: SyncShareScope?, by identity: SyncIdentity, now: Int64,
    ) throws {
        let resolved = try resolve()
        guard let me = resolved.members[identity.device], !me.removed, me.person == resolved.owner,
              me.signingKey == identity.signingKey.publicKey.rawRepresentation, person != resolved.owner
        else { throw SignError.notAMember }
        try sign(SyncMembershipStatement(
            kind: kind, journal: journal, device: identity.device, signer: identity.device, person: person,
            scope: scope?.rawValue, at: now, seen: resolved.frontier(for: identity.device, citing: [me.admission]),
        ), with: identity)
    }

    /// What a linked person's devices are sent to learn sharing with them stopped: the latest
    /// standing `stop` naming them and its whole past. `nil` while they are shared.
    func stopNotice(for person: UUID) -> (stop: String, record: Self)? {
        guard let resolved = try? resolve(), resolved.shares[person]?.scope == nil else { return nil }
        let stops = index.decoded.filter { id, statement in
            statement.kind == .stop && statement.person == person && resolved.standing.contains(id)
        }
        guard let id = stops.max(by: { ($0.value.at, $0.key) < ($1.value.at, $1.key) })?.key else { return nil }
        let held = past(of: [id])
        return (try? Self(journal: journal, anchor: anchor, statements: statements.filter { held.contains($0.key) }))
            .map { (id, $0) }
    }

    /// Admits `device`, one of `person`'s own devices as their own record resolves it, on
    /// `identity`'s signature, which must be an active owner device's. `follows` is the anchor of
    /// that record (rule 7). Admits again a device of theirs that a removal took out, when its keys
    /// are the ones it had. Throws when the journal is not shared with `person`, or when the id is
    /// the owner's, another person's, contested or held by other keys.
    mutating func admitLinked(
        _ device: Member, person: UUID, follows: String, by identity: SyncIdentity, now: Int64,
    ) throws {
        let resolved = try resolve()
        guard let me = resolved.members[identity.device], !me.removed, me.person == resolved.owner,
              me.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        guard person != resolved.owner, resolved.shares[person]?.scope != nil else { throw SignError.notShared }
        if let existing = resolved.members[device.device] {
            // A removed device with no remover lost its id to a contest, for good.
            guard existing.person == person, existing.signingKey == device.signingKey,
                  existing.agreementKey == device.agreementKey, !existing.removed || existing.removedBy != nil
            else { throw SignError.deviceTaken }
            guard existing.removed else { return }
        }
        let required = [me.admission] + latestLinked(about: device.device, resolved: resolved)
        try sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: device.device, signer: identity.device, person: person,
            signingKey: device.signingKey, agreementKey: device.agreementKey,
            name: Self.fitted(device.name, Self.maxNameBytes), platform: Self.fitted(device.platform, Self.maxPlatformBytes),
            follows: follows, at: now, seen: resolved.frontier(for: identity.device, citing: minimal(required)),
        ), with: identity)
    }

    /// The latest standing statements about a linked person's `device`: those no other of them
    /// has in its past.
    private func latestLinked(about device: SyncDeviceID, resolved: Resolved) -> [String] {
        minimal(resolved.standing.filter { id in
            guard let statement = index.decoded[id], statement.device == device else { return false }
            return statement.kind == .remove || (statement.kind == .admit && statement.person != resolved.owner)
        }.sorted())
    }

    /// The ids of the standing admissions of `person`'s devices, `nil` for every linked person.
    private func linkedAdmissions(of person: UUID?, resolved: Resolved) -> [String] {
        resolved.standing.filter { id in
            guard let statement = index.decoded[id], statement.kind == .admit, let named = statement.person else { return false }
            return named != resolved.owner && (person.map { $0 == named } ?? true)
        }.sorted()
    }

    /// The anchors of the records `person`'s latest standing admissions follow: their own
    /// journal's, which owner devices keep this record's set of their devices in step with.
    /// Usually one; a share answered from a journal the person started afresh moves it.
    func follows(of person: UUID) -> Set<String> {
        guard let resolved = try? resolve() else { return [] }
        return Set(minimal(linkedAdmissions(of: person, resolved: resolved)).compactMap { index.decoded[$0]?.follows })
    }

    /// Every anchor a standing admission of a linked person's device follows: the records a
    /// device of this journal takes in from the people it is shared with.
    var followedAnchors: Set<String> {
        guard let resolved = try? resolve() else { return [] }
        return Set(linkedAdmissions(of: nil, resolved: resolved).compactMap { index.decoded[$0]?.follows })
    }

    /// How many standing admissions of `person`'s devices no standing `share` with them has in its
    /// past: those signed since the owner last shared with them, against ``maxLinkedAdmissions``.
    func linkedAdmissionsSinceShare(of person: UUID) -> Int {
        guard let resolved = try? resolve() else { return 0 }
        let shares = resolved.standing.filter { id in
            index.decoded[id].map { $0.kind == .share && $0.person == person } == true
        }
        let before = past(of: Array(shares))
        return linkedAdmissions(of: person, resolved: resolved).count { !before.contains($0) }
    }

    /// What the settled statements fill, against ``maxRecordBytes`` less ``maxHeldBytes``.
    var settledBytes: Int {
        index.bytes - index.heldBytes
    }
}
