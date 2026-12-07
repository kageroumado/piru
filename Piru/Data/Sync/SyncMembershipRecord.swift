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
/// wins over any concurrent admission of the same id. A removed device's own statements stand
/// only if its remover had seen them, so it cannot sign itself, or a new key, back in.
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
        /// Ids of the statements that took effect.
        let effective: Set<String>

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

    /// Takes in every statement of `other` for the same journal and anchor. Answers whether any
    /// was new. Statements are judged when the record resolves, so a forged one is held but has
    /// no effect.
    @discardableResult
    mutating func merge(_ other: Self) -> Bool {
        guard other.journal == journal, other.anchor == anchor else { return false }
        var changed = false
        for (id, statement) in other.statements where statements[id] == nil {
            statements[id] = statement
            changed = true
        }
        return changed
    }

    /// Adds one statement as it arrived, keyed by its own hash.
    @discardableResult
    mutating func insert(_ statement: SignedSyncMembershipStatement) -> Bool {
        guard statements[statement.id] == nil else { return false }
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
            seen: statements.keys.sorted(),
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
            seen: statements.keys.sorted(),
        ), with: identity)
    }

    private mutating func sign(_ statement: SyncMembershipStatement, with identity: SyncIdentity) throws {
        try insert(SignedSyncMembershipStatement.sign(statement, with: identity.signingKey))
    }

    // MARK: Resolution

    /// The members the statements establish from the anchor. Deterministic in the set of
    /// statements alone: they are taken in causal order (fewer statements seen first, then by id),
    /// and a removed device's statements its remover had not seen are set aside until nothing
    /// more changes. The set aside only grows, so this ends.
    func resolve() throws -> Resolved {
        var decoded: [(id: String, signed: SignedSyncMembershipStatement, statement: SyncMembershipStatement)] = []
        for (id, signed) in statements {
            guard let statement = signed.statement, statement.journal == journal else { continue }
            decoded.append((id, signed, statement))
        }
        decoded.sort { ($0.statement.seen.count, $0.id) < ($1.statement.seen.count, $1.id) }
        guard let founding = decoded.first(where: { $0.id == anchor }),
              founding.statement.kind == .found, founding.statement.signer == founding.statement.device,
              let founderKey = founding.statement.signingKey, founding.signed.isSigned(by: founderKey),
              let owner = founding.statement.person
        else { throw ResolveError.noAnchor }

        var setAside: Set<String> = []
        while true {
            let pass = Self.apply(decoded, anchor: anchor, skipping: setAside)
            var more: Set<String> = []
            for entry in decoded where entry.id != anchor && !setAside.contains(entry.id) {
                if let seen = pass.removalSeen[entry.statement.signer], !seen.contains(entry.id) {
                    more.insert(entry.id)
                }
            }
            if more.isEmpty {
                return Resolved(journal: journal, owner: owner, members: pass.members, effective: pass.effective)
            }
            setAside.formUnion(more)
        }
    }

    private struct Pass {
        var members: [SyncDeviceID: Member] = [:]
        /// For each removed device, the statements its (first) remover had seen.
        var removalSeen: [SyncDeviceID: Set<String>] = [:]
        var effective: Set<String> = []
    }

    private static func apply(
        _ decoded: [(id: String, signed: SignedSyncMembershipStatement, statement: SyncMembershipStatement)],
        anchor: String, skipping: Set<String>,
    ) -> Pass {
        var pass = Pass()
        for (id, signed, statement) in decoded where !skipping.contains(id) {
            switch statement.kind {
            case .found:
                guard id == anchor, let member = member(from: statement) else { continue }
                pass.members[statement.device] = member
                pass.effective.insert(id)
            case .admit:
                guard let signer = pass.members[statement.signer], !signer.removed,
                      signed.isSigned(by: signer.signingKey),
                      let member = member(from: statement)
                else { continue }
                // An id already in the record keeps its first keys: a second admission changes
                // nothing, other keys never take it over, and a removed id never comes back.
                guard pass.members[statement.device] == nil else { continue }
                pass.members[statement.device] = member
                pass.effective.insert(id)
            case .remove:
                guard let signer = pass.members[statement.signer], !signer.removed,
                      signed.isSigned(by: signer.signingKey),
                      pass.members[statement.device] != nil
                else { continue }
                if pass.removalSeen[statement.device] == nil {
                    pass.removalSeen[statement.device] = Set(statement.seen)
                }
                pass.members[statement.device]?.removed = true
                pass.effective.insert(id)
            }
        }
        return pass
    }

    private static func member(from statement: SyncMembershipStatement) -> Member? {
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
