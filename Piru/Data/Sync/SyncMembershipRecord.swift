import CryptoKit
import Foundation

/// One signed statement about a journal's devices: the journal founded by its first device, a
/// device admitted, or a device removed. Each is signed by the device that makes it, under the
/// membership context, and names every statement that device held when it signed (`seen`), which
/// is what lets a removal say which of the removed device's statements stand.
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
    /// The signing device. For `found` it is `device` itself.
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
        /// More than ``maxStatements``.
        case tooLarge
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

    /// The record resolved from its anchor.
    struct Resolved: Hashable, Sendable {
        let journal: UUID
        let owner: UUID
        /// Every device ever admitted, removed ones included.
        let members: [SyncDeviceID: Member]
        /// Ids of the statements whose signature verified in their own past: what a new
        /// statement lists as `seen`, so it never waits on one that cannot count.
        let verified: Set<String>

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

    let journal: UUID
    /// The id of the founding statement this record trusts.
    let anchor: String
    private(set) var statements: [String: SignedSyncMembershipStatement]

    private enum CodingKeys: String, CodingKey {
        case journal
        case anchor
        case statements
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        journal = try container.decode(UUID.self, forKey: .journal)
        anchor = try container.decode(String.self, forKey: .anchor)
        let list = try container.decode([SignedSyncMembershipStatement].self, forKey: .statements)
        guard list.count <= Self.maxStatements else {
            throw DecodingError.dataCorruptedError(
                forKey: .statements, in: container, debugDescription: "More than \(Self.maxStatements) statements",
            )
        }
        statements = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(journal, forKey: .journal)
        try container.encode(anchor, forKey: .anchor)
        try container.encode(statements.keys.sorted().compactMap { statements[$0] }, forKey: .statements)
    }

    /// A new journal's record, founded by `identity` for `person`.
    static func found(
        journal: UUID, person: UUID, identity: SyncIdentity, name: String, platform: String, now: Int64,
    ) throws -> Self {
        let statement = SyncMembershipStatement(
            kind: .found, journal: journal, device: identity.device, signer: identity.device, person: person,
            signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation,
            name: name, platform: platform, at: now, seen: [],
        )
        let signed = try SignedSyncMembershipStatement.sign(statement, with: identity.signingKey)
        return Self(journal: journal, anchor: signed.id, statements: [signed.id: signed])
    }

    init(journal: UUID, anchor: String, statements: [String: SignedSyncMembershipStatement]) {
        self.journal = journal
        self.anchor = anchor
        self.statements = statements
    }

    // MARK: Merging

    /// The most statements a record stores; at this many it refuses new ones.
    static let maxStatements = 10000
    /// The most statements one signer key may have held, waiting on predecessors; at this many
    /// it refuses that key's next held statement.
    static let maxHeldPerKey = 64

    /// Takes in every statement of `other` for the same journal and anchor that ``insert(_:)``
    /// accepts, predecessors first. Answers whether any was new.
    @discardableResult
    mutating func merge(_ other: Self) -> Bool {
        guard other.journal == journal, other.anchor == anchor else { return false }
        let incoming = other.statements.filter { statements[$0.key] == nil }
            .map { (id: $0.key, signed: $0.value, seen: $0.value.statement?.seen.count ?? .max) }
            .sorted { ($0.seen, $0.id) < ($1.seen, $1.id) }
        var changed = false
        for statement in incoming where insert(statement.signed) {
            changed = true
        }
        return changed
    }

    /// Stores one statement as it arrived, keyed by its own hash, when it could count: it
    /// decodes, names this journal, admits or removes, its `seen` holds the anchor, and it is
    /// signed by a key that an admission in the record already names for its signer. One that
    /// waits on predecessors is held, up to ``maxHeldPerKey`` per key. At either cap the record
    /// refuses; it never drops what it stores.
    @discardableResult
    mutating func insert(_ statement: SignedSyncMembershipStatement) -> Bool {
        guard statements.count < Self.maxStatements, statements[statement.id] == nil,
              let decoded = statement.statement, decoded.journal == journal, decoded.kind != .found,
              decoded.seen.contains(anchor), decoded.seen.count < Self.maxStatements,
              let key = knownKey(of: decoded.signer, for: statement)
        else { return false }
        if !isGrounded(decoded) {
            let held = statements.values.count {
                guard let other = $0.statement else { return false }
                return other.signer == decoded.signer && !isGrounded(other) && $0.isSigned(by: key)
            }
            guard held < Self.maxHeldPerKey else { return false }
        }
        statements[statement.id] = statement
        return true
    }

    /// The key an admission in the record names for `signer` that signed `statement`.
    private func knownKey(of signer: SyncDeviceID, for statement: SignedSyncMembershipStatement) -> Data? {
        statements.values.lazy
            .compactMap(\.statement)
            .filter { $0.kind != .remove && $0.device == signer }
            .compactMap(\.signingKey)
            .first { statement.isSigned(by: $0) }
    }

    private func isGrounded(_ statement: SyncMembershipStatement) -> Bool {
        statement.seen.allSatisfy { statements[$0] != nil }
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

    /// Removes `device` on `identity`'s signature. Nothing is wrapped to it from then on.
    mutating func remove(_ device: SyncDeviceID, by identity: SyncIdentity, now: Int64) throws {
        let resolved = try resolve()
        guard resolved.isActive(identity.device) else { throw SignError.notAMember }
        guard let member = resolved.members[device] else { throw SignError.unknownDevice }
        guard !member.removed else { return }
        try sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: device, signer: identity.device, at: now,
            seen: resolved.verified.sorted(),
        ), with: identity)
    }

    private mutating func sign(_ statement: SyncMembershipStatement, with identity: SyncIdentity) throws {
        guard try insert(SignedSyncMembershipStatement.sign(statement, with: identity.signingKey)) else {
            throw SignError.refused
        }
    }

    // MARK: Resolution

    private struct Entry {
        let id: String
        let signed: SignedSyncMembershipStatement
        let statement: SyncMembershipStatement
        let seen: Set<String>
    }

    /// The members the statements establish from the anchor, decided by the set of statements
    /// alone, whatever order they arrived in, in one pass over them in causal order:
    ///
    /// 1. **Grounding.** A statement takes part only once every id in its `seen` is present and
    ///    verified, and its `seen` holds the anchor and everything each of those statements saw,
    ///    so `seen` is its whole causal past. Until then it waits. Statements are taken in causal
    ///    order, ties broken by id.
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
        guard statements.count <= Self.maxStatements else { throw ResolveError.tooLarge }
        var entries: [String: Entry] = [:]
        for (id, signed) in statements {
            guard let statement = signed.statement, statement.journal == journal else { continue }
            entries[id] = Entry(id: id, signed: signed, statement: statement, seen: Set(statement.seen))
        }
        guard let founding = entries[anchor], founding.statement.kind == .found, founding.seen.isEmpty,
              founding.statement.signer == founding.statement.device,
              let founderKey = founding.statement.signingKey, founding.signed.isSigned(by: founderKey),
              let owner = founding.statement.person,
              SyncMembershipRecord.member(from: founding.statement) != nil
        else { throw ResolveError.noAnchor }

        let order = causalOrder(entries)
        var judge = Judge(
            entries: entries, anchor: anchor,
            position: Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, $0) }),
        )
        for entry in order {
            judge.judge(entry)
        }
        return Resolved(
            journal: journal, owner: owner, members: judge.state(of: judge.verified), verified: judge.verified,
        )
    }

    /// The grounded statements in causal order, ties broken by id.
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
        var waiting = entries.keys.filter { isGrounded($0, depth: 0) }.sorted()
        var placed: Set<String> = []
        var order: [Entry] = []
        while let next = waiting.firstIndex(where: { entries[$0]?.seen.isSubset(of: placed) == true }) {
            guard let entry = entries[waiting.remove(at: next)] else { continue }
            placed.insert(entry.id)
            order.append(entry)
        }
        return order
    }

    private struct Judge {
        let entries: [String: Entry]
        let anchor: String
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
            guard let signer = past[statement.signer], entry.signed.isSigned(by: signer.signingKey) else { return }
            verified.insert(entry.id)
            guard !signer.removed else { return }
            let counts = switch statement.kind {
            case .found: false
            case .admit: past[statement.device] == nil && SyncMembershipRecord.member(from: statement) != nil
            case .remove: past[statement.device] != nil
            }
            if counts {
                counting.insert(entry.id)
            }
        }

        /// Rule 5: the members a set of judged statements establishes.
        func state(of ids: Set<String>) -> [SyncDeviceID: Member] {
            let taken = ids.filter { counting.contains($0) }
                .compactMap { entries[$0] }
                .sorted { (position[$0.id] ?? .max) < (position[$1.id] ?? .max) }
            var removalsOf: [SyncDeviceID: [Entry]] = [:]
            for entry in taken where entry.statement.kind == .remove {
                removalsOf[entry.statement.device, default: []].append(entry)
            }
            var members: [SyncDeviceID: Member] = [:]
            for entry in taken where entry.statement.kind != .remove {
                let statement = entry.statement
                if entry.id != anchor {
                    let unseenByRemover = removalsOf[statement.signer, default: []].contains { !$0.seen.contains(entry.id) }
                    guard members[statement.signer] != nil, !unseenByRemover else { continue }
                }
                if members[statement.device] == nil {
                    members[statement.device] = SyncMembershipRecord.member(from: statement)
                }
            }
            for target in removalsOf.keys {
                members[target]?.removed = true
            }
            return members
        }
    }

    fileprivate static func member(from statement: SyncMembershipStatement) -> Member? {
        guard let person = statement.person,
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
