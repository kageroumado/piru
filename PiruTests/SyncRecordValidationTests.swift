import CryptoKit
import Foundation
import Testing
@testable import Piru

private func makeIdentity() -> SyncIdentity {
    SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
}

/// A links record as it travels, holding statements the record's own initializer would drop.
private struct WireLinks: Encodable {
    let journal: UUID
    var statements: [String: SignedSyncMembershipStatement] = [:]
    var tombstones: [String: Int64]?
}

@Suite("Sync records: statement shape, size and tombstones")
struct SyncRecordValidationTests {
    private let mac = makeIdentity()
    private let journal = UUID()
    private let sam = UUID()

    // MARK: Links statements

    private func share(_ edit: (inout SyncMembershipStatement) -> Void = { _ in }) -> SyncMembershipStatement {
        var statement = SyncMembershipStatement(
            kind: .share, journal: journal, device: mac.device, signer: mac.device, person: sam,
            scope: SyncShareScope.everything.rawValue, epoch: 1, at: 1, seen: [],
        )
        edit(&statement)
        return statement
    }

    private func admission(_ edit: (inout SyncMembershipStatement) -> Void = { _ in }) -> SyncMembershipStatement {
        let device = makeIdentity()
        var statement = SyncMembershipStatement(
            kind: .admit, journal: journal, device: device.device, signer: mac.device, person: sam,
            signingKey: device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "Phone", platform: "iOS",
            under: String(repeating: "A", count: 43), at: 1, seen: [],
        )
        edit(&statement)
        return statement
    }

    /// Whether a links record keeps `statement`, signed by the Mac under the links context.
    private func keeps(_ statement: SyncMembershipStatement) throws -> Bool {
        let signed = try SignedSyncMembershipStatement.sign(
            statement, with: mac.signingKey, context: SignedSyncMembershipStatement.linksContext,
        )
        return SyncLinksRecord(journal: journal, statements: [signed.id: signed]).statements[signed.id] != nil
    }

    @Test
    func `Links statements keep plain names and platforms`() throws {
        #expect(try keeps(share()))
        #expect(try keeps(admission()))
        for name in ["Ki\"ri", "Ki\\ri", "Ki\u{7}ri", "Ki\nri", "Ki\u{7F}ri", "Ki\u{85}ri"] {
            #expect(try !keeps(admission { $0.name = name }), "\(name.debugDescription)")
            #expect(try !keeps(admission { $0.platform = name }), "\(name.debugDescription)")
        }
    }

    @Test
    func `Links statements set only the fields of their kind`() throws {
        let key = makeIdentity().signingKey.publicKey.rawRepresentation
        #expect(try !keeps(share { $0.name = "Mac" }))
        #expect(try !keeps(share { $0.agreementKey = key }))
        #expect(try !keeps(share { $0.under = "A" }))
        #expect(try !keeps(share { $0.links = [] }))
        let stop = SyncMembershipStatement(
            kind: .stop, journal: journal, device: mac.device, signer: mac.device, person: sam, epoch: 2, at: 2, seen: [],
        )
        #expect(try keeps(stop))
        var scoped = stop
        scoped.scope = SyncShareScope.everything.rawValue
        #expect(try !keeps(scoped))
        var following = stop
        following.follows = "A"
        #expect(try !keeps(following))
        #expect(try !keeps(admission { $0.scope = SyncShareScope.everything.rawValue }))
        #expect(try !keeps(admission { $0.epoch = 1 }))
        #expect(try !keeps(admission { $0.admissionKey = key }))
        let removal = SyncMembershipStatement(
            kind: .remove, journal: journal, device: SyncDeviceID(), signer: mac.device, person: sam,
            under: String(repeating: "A", count: 43), at: 2, seen: [],
        )
        #expect(try keeps(removal))
        var stamped = removal
        stamped.epoch = 1
        #expect(try !keeps(stamped))
        var named = removal
        named.name = "Phone"
        #expect(try !keeps(named))
    }

    @Test
    func `Links statements name statements by id`() throws {
        #expect(try keeps(share { $0.follows = String(repeating: "a-_9", count: 16) }))
        #expect(try !keeps(share { $0.follows = String(repeating: "a", count: 65) }))
        #expect(try !keeps(share { $0.prior = "a\"b" }))
        #expect(try !keeps(share { $0.prior = "a/b" }))
        #expect(try !keeps(admission { $0.under = "a=" }))
    }

    // MARK: Membership statements

    @Test
    func `Membership statements set only the fields of their kind`() throws {
        let device = makeIdentity()
        let admit = SyncMembershipStatement(
            kind: .admit, journal: journal, device: device.device, signer: mac.device, person: sam,
            signingKey: device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "Phone", platform: "iOS", at: 1, seen: [],
        )
        func keepsLimits(_ edit: (inout SyncMembershipStatement) -> Void) throws -> Bool {
            var statement = admit
            edit(&statement)
            return try SignedSyncMembershipStatement.sign(statement, with: mac.signingKey).keepsLimits(statement)
        }
        #expect(try keepsLimits { _ in })
        #expect(try !keepsLimits { $0.links = [] })
        #expect(try !keepsLimits { $0.scope = SyncShareScope.everything.rawValue })
        #expect(try !keepsLimits { $0.epoch = 1 })
        let removal = SyncMembershipStatement(
            kind: .remove, journal: journal, device: device.device, signer: mac.device, links: ["A"], at: 1, seen: [],
        )
        let signed = try SignedSyncMembershipStatement.sign(removal, with: mac.signingKey)
        #expect(signed.keepsLimits(removal))
        var named = removal
        named.name = "Phone"
        #expect(try !SignedSyncMembershipStatement.sign(named, with: mac.signingKey).keepsLimits(named))
        let present = SyncMembershipStatement(
            kind: .present, journal: journal, device: mac.device, signer: mac.device, links: ["A"], at: 1, seen: [],
        )
        #expect(try !SignedSyncMembershipStatement.sign(present, with: mac.signingKey).keepsLimits(present))
        #expect(!signed.keepsLimits(removal, context: SignedSyncMembershipStatement.linksContext))
    }

    // MARK: Size

    /// Every field at its longest, `at` at `Int64.min`: the ceilings ``SyncLinksRecord/maxRecordBytes``
    /// adds up.
    @Test
    func `The largest well-formed links record fits the record limit`() throws {
        let id = String(repeating: "A", count: 43), longID = String(repeating: "A", count: SyncMembershipRecord.maxSeenIDBytes)
        let device = makeIdentity()
        let statements = [
            SyncMembershipStatement(
                kind: .admit, journal: journal, device: device.device, signer: mac.device, person: sam,
                signingKey: device.signingKey.publicKey.rawRepresentation,
                agreementKey: device.agreementKey.publicKey.rawRepresentation,
                name: String(repeating: "n", count: SyncMembershipRecord.maxNameBytes),
                platform: String(repeating: "p", count: SyncMembershipRecord.maxPlatformBytes),
                under: id, prior: id, at: .min, seen: [],
            ),
            SyncMembershipStatement(
                kind: .remove, journal: journal, device: device.device, signer: mac.device, person: sam,
                under: id, prior: id, at: .min, seen: [],
            ),
            SyncMembershipStatement(
                kind: .share, journal: journal, device: mac.device, signer: mac.device, person: sam,
                scope: SyncShareScope.everything.rawValue, follows: longID, epoch: SyncLinksRecord.maxEpoch,
                prior: longID, at: .min, seen: [],
            ),
            SyncMembershipStatement(
                kind: .stop, journal: journal, device: mac.device, signer: mac.device, person: sam,
                epoch: SyncLinksRecord.maxEpoch, prior: longID, at: .min, seen: [],
            ),
        ]
        var sizes: [Int] = []
        for statement in statements {
            #expect(try keeps(statement))
            let signed = try SignedSyncMembershipStatement.sign(
                statement, with: mac.signingKey, context: SignedSyncMembershipStatement.linksContext,
            )
            sizes.append(signed.size)
        }
        #expect(sizes == [659, 418, 504, 405])
        let admit = sizes[0], share = sizes[2]
        let largest = SyncLinksRecord.maxKeptPeople * SyncLinksRecord.maxLatest * share
            + SyncLinksRecord.maxPeopleWithDevices * (share + SyncLinksRecord.maxChain * admit)
        #expect(largest == 405_952)
        #expect(largest <= SyncLinksRecord.maxRecordBytes)
    }

    @Test
    func `A links record past the limit is refused whole when decoded`() throws {
        func decode(payloadBytes: Int) throws -> SyncLinksRecord {
            let signed = SignedSyncMembershipStatement(payload: Data(count: payloadBytes), signature: Data(count: 64))
            let wire = WireLinks(journal: journal, statements: [signed.id: signed])
            return try JSONDecoder().decode(SyncLinksRecord.self, from: JSONEncoder().encode(wire))
        }
        let atLimit = try decode(payloadBytes: SyncLinksRecord.maxRecordBytes - 64)
        #expect(atLimit.statements.isEmpty)
        #expect(throws: DecodingError.self) { try decode(payloadBytes: SyncLinksRecord.maxRecordBytes - 63) }
    }

    // MARK: Tombstones

    /// A links record of the journal holding only `tombstones`, as a decoded record would.
    private func seeded(_ tombstones: [UUID: Int64]) throws -> SyncLinksRecord {
        let wire = WireLinks(
            journal: journal,
            tombstones: Dictionary(uniqueKeysWithValues: tombstones.map { ($0.key.uuidString, $0.value) }),
        )
        return try JSONDecoder().decode(SyncLinksRecord.self, from: JSONEncoder().encode(wire))
    }

    /// Sam was stopped once, long ago, at a high epoch, and forgotten; shared again and stopped
    /// again, then forgotten again behind 32 people stopped since. The tombstone keeps the new
    /// stop whole, on this device and on one that held only the old tombstone, so the share
    /// before it never counts again.
    @Test
    func `A stopped person stays stopped through compaction and an older replica`() throws {
        let record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: mac, name: "Mac", platform: "macOS", now: 1,
        )
        let own = try record.resolve()
        let old = 3 * SyncLinksRecord.maxEpochStep
        var links = try seeded([sam: old])
        try links.share(with: sam, scope: .everything, by: mac, own: own, now: 10)
        let older = links
        #expect(older.resolve(own).shared == [sam])
        try links.stop(sharingWith: sam, by: mac, own: own, now: 11)
        for index in 0 ..< Int64(SyncLinksRecord.maxKeptPeople) {
            let other = UUID()
            try links.share(with: other, scope: .everything, by: mac, own: own, now: 20 + 2 * index)
            try links.stop(sharingWith: other, by: mac, own: own, now: 21 + 2 * index)
        }
        #expect(!links.persons.contains(sam))
        #expect(links.tombstones[sam] == old + 2)

        var peer = try seeded([sam: old])
        peer.merge(links, own: own)
        #expect(peer.tombstones[sam] == old + 2)

        for var replica in [links, peer] {
            replica.merge(older, own: own)
            #expect(!replica.resolve(own).shared.contains(sam))
            #expect(replica.tombstones[sam] == old + 2)
        }
    }

    // MARK: Names

    @Test
    func `Names are cleaned before they are cut`() {
        let overrides = String(repeating: "\u{202E}", count: SyncMembershipRecord.maxNameBytes)
        #expect(SyncMembershipRecord.fitted(overrides + "Mac", SyncMembershipRecord.maxNameBytes) == "Mac")
        let sanitized = SyncLinksRecord.sanitized("Ki\"ri\u{202E}\\Pad\u{7}", SyncMembershipRecord.maxNameBytes)
        #expect(sanitized == "KiriPad")
        #expect(SyncLinksRecord.isPlain(sanitized))
        #expect(SyncLinksRecord.sanitized(overrides + "iPadOS", SyncMembershipRecord.maxPlatformBytes) == "iPadOS")
    }

    // MARK: Inflate

    @Test
    func `Raw inflate grows its buffer up to the limit`() throws {
        func deflated(_ data: Data) throws -> Data {
            try (data as NSData).compressed(using: .zlib) as Data
        }
        let body = Data((0 ..< 300_000).map { UInt8(truncatingIfNeeded: ($0 * 31) >> 7) })
        let compressed = try deflated(body)
        #expect(RawInflate.inflate(compressed, limit: body.count) == body)
        #expect(RawInflate.inflate(compressed, limit: body.count - 1) == nil)
        #expect(RawInflate.inflate(compressed, limit: 1 << 20) == body)
        let small = Data("a small body".utf8)
        #expect(try RawInflate.inflate(deflated(small), limit: 1 << 20) == small)
        #expect(RawInflate.inflate(Data([0xFF, 0xFF, 0xFF, 0xFF]), limit: 1 << 20) == nil)
        #expect(RawInflate.inflate(Data(), limit: 1 << 20) == nil)
    }
}
