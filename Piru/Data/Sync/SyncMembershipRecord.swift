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
/// device already admitted. A removal is final: a removed device id never returns, and a removal
/// wins over any concurrent admission of the same id. A removed device's admissions stand only
/// if its remover had seen them, so it cannot sign itself, or a new key, back in.
/// ``resolve()`` states the rules and their known limit.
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

    /// Takes in every statement of `other` for the same journal and anchor that ``insert(_:)``
    /// accepts. Answers whether any was new.
    @discardableResult
    mutating func merge(_ other: Self) -> Bool {
        guard other.journal == journal, other.anchor == anchor else { return false }
        var changed = false
        for id in other.statements.keys.sorted() where statements[id] == nil {
            if let statement = other.statements[id], insert(statement) {
                changed = true
            }
        }
        return changed
    }

    /// Adds one statement as it arrived, keyed by its own hash, when it could ever count: it
    /// decodes, names this journal, admits or removes, and its `seen` holds the anchor. A
    /// statement that waits on predecessors is held. At ``maxStatements`` the record first drops
    /// every statement that does not count as things stand, so held junk never locks it.
    @discardableResult
    mutating func insert(_ statement: SignedSyncMembershipStatement) -> Bool {
        guard statements[statement.id] == nil, let decoded = statement.statement, decoded.journal == journal,
              decoded.kind != .found, decoded.seen.contains(anchor), decoded.seen.count < Self.maxStatements
        else { return false }
        if statements.count >= Self.maxStatements {
            guard let resolved = try? resolve() else { return false }
            statements = statements.filter { resolved.verified.contains($0.key) }
            guard statements.count < Self.maxStatements else { return false }
        }
        statements[statement.id] = statement
        return true
    }

    // MARK: Signing

    /// Admits `device` with its keys on `identity`'s signature. Throws when `identity` is not an
    /// active member, or when the id is removed or held by other keys.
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
        try insert(SignedSyncMembershipStatement.sign(statement, with: identity.signingKey))
    }

    // MARK: Resolution

    /// The most statements a record resolves; a larger one is refused.
    static let maxStatements = 10000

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
    ///    valid, and its `seen` holds the anchor and everything each of those statements saw, so
    ///    `seen` is its whole causal past. Until then it waits; a fabricated predecessor keeps it
    ///    waiting for good. Statements are taken in causal order, ties broken by id.
    /// 2. **Validity.** A statement is valid when its signer is admitted in the state its past
    ///    builds (rule 6) and its signature verifies with the key the signer was admitted under.
    /// 3. **Effect.** A valid statement takes effect when its signer is active in that state and:
    ///    an admission names a device id that state has never admitted; a removal names a device
    ///    that state has admitted. A removal of the founder by another device takes effect only
    ///    while that state holds another active device of the owner that the remover did not
    ///    bring in, directly or down a chain of admissions. Whether a statement takes effect
    ///    depends on its own past alone, so concurrent statements never decide each other.
    /// 4. **Removed signers.** A removal sets aside every statement of the device it removes that
    ///    it had not seen, however that statement is dated, except the device's removal of the
    ///    remover itself, so two devices that remove each other concurrently are both removed. A
    ///    removal that is itself open to being set aside this way sets nothing aside, so a ring
    ///    of concurrent removals all take effect.
    /// 5. **Chains.** An admission counts only while its signer's own admission counts, back to
    ///    the founder. A device whose chain holds a set-aside admission is no member, and nothing
    ///    it signs counts.
    /// 6. **State.** The state of a set of statements is every device admitted by a counting
    ///    admission in it (the first in causal order, for an id two admit at once), marked removed
    ///    when a counting removal in it names it. A removed id never returns. The founder rule of
    ///    3 holds again over the whole state: the founder stays unless, after every removal in
    ///    it, an active device of the owner remains outside the remover's admission subtree.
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
            entries: entries, anchor: anchor, owner: owner, founder: founding.statement.device,
            position: Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, $0) }),
        )
        for entry in order {
            judge.judge(entry)
        }
        return Resolved(
            journal: journal, owner: owner, members: judge.state(of: judge.valid), verified: judge.valid,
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
        let owner: UUID
        let founder: SyncDeviceID
        let position: [String: Int]
        /// Statements whose signer was admitted in their past and whose signature verified.
        private(set) var valid: Set<String> = []
        /// Statements that take effect by their own past (rule 3).
        private(set) var effective: Set<String> = []

        /// Rules 2 and 3 for one statement, whose predecessors have all been judged.
        mutating func judge(_ entry: Entry) {
            if entry.id == anchor {
                valid.insert(entry.id)
                effective.insert(entry.id)
                return
            }
            guard entry.seen.isSubset(of: valid) else { return }
            let past = state(of: entry.seen)
            let statement = entry.statement
            guard let signer = past[statement.signer], entry.signed.isSigned(by: signer.signingKey) else { return }
            valid.insert(entry.id)
            guard !signer.removed else { return }
            let takesEffect = switch statement.kind {
            case .found:
                false
            case .admit:
                past[statement.device] == nil && SyncMembershipRecord.member(from: statement) != nil
            case .remove:
                past[statement.device] != nil && mayRemove(statement.device, by: statement.signer, in: past)
            }
            if takesEffect {
                effective.insert(entry.id)
            }
        }

        private func mayRemove(_ device: SyncDeviceID, by remover: SyncDeviceID, in past: [SyncDeviceID: Member]) -> Bool {
            guard device == founder, remover != founder else { return true }
            return past.values.contains {
                !$0.removed && $0.person == owner && $0.device != founder
                    && !Self.descends($0.device, from: remover, in: past)
            }
        }

        /// Whether `device` is `ancestor` or was admitted by it, directly or down a chain of admissions.
        private static func descends(
            _ device: SyncDeviceID, from ancestor: SyncDeviceID, in members: [SyncDeviceID: Member],
        ) -> Bool {
            var current = device
            var visited: Set<SyncDeviceID> = []
            while visited.insert(current).inserted {
                if current == ancestor { return true }
                guard let member = members[current], member.addedBy != current else { return false }
                current = member.addedBy
            }
            return false
        }

        /// Rules 4 to 6: the members a set of judged statements establishes.
        func state(of ids: Set<String>) -> [SyncDeviceID: Member] {
            let taken = ids.filter { effective.contains($0) }
                .compactMap { entries[$0] }
                .sorted { (position[$0.id] ?? .max) < (position[$1.id] ?? .max) }
            var removalsOf: [SyncDeviceID: [Entry]] = [:]
            for entry in taken where entry.statement.kind == .remove {
                removalsOf[entry.statement.device, default: []].append(entry)
            }
            // Whether `removal` sets `entry` aside: it removed the signer without seeing `entry`,
            // and `entry` is not the signer's removal of that remover.
            func setsAside(_ removal: Entry, _ entry: Entry) -> Bool {
                removal.id != entry.id && !removal.seen.contains(entry.id)
                    && !(entry.statement.kind == .remove && entry.statement.device == removal.statement.signer)
            }
            var exposed: [String: Bool] = [:]
            func isExposed(_ removal: Entry) -> Bool {
                if let known = exposed[removal.id] { return known }
                let result = removalsOf[removal.statement.signer, default: []].contains { setsAside($0, removal) }
                exposed[removal.id] = result
                return result
            }
            func isSetAside(_ entry: Entry) -> Bool {
                removalsOf[entry.statement.signer, default: []].contains { setsAside($0, entry) && !isExposed($0) }
            }

            var members: [SyncDeviceID: Member] = [:]
            var removers: [SyncDeviceID: Set<SyncDeviceID>] = [:]
            for entry in taken {
                let statement = entry.statement
                if entry.id == anchor {
                    members[statement.device] = SyncMembershipRecord.member(from: statement)
                    continue
                }
                guard members[statement.signer] != nil, !isSetAside(entry) else { continue }
                switch statement.kind {
                case .found:
                    continue
                case .admit:
                    if members[statement.device] == nil {
                        members[statement.device] = SyncMembershipRecord.member(from: statement)
                    }
                case .remove:
                    removers[statement.device, default: []].insert(statement.signer)
                }
            }
            for (target, signers) in removers where members[target] != nil {
                if target == founder {
                    let stands = signers.contains { remover in
                        remover == founder || members.values.contains {
                            $0.device != founder && $0.person == owner && removers[$0.device] == nil
                                && !Self.descends($0.device, from: remover, in: members)
                        }
                    }
                    guard stands else { continue }
                }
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
