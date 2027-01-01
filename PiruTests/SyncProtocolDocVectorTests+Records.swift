import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncProtocolDocVectorTests {
    @Suite("Device ids, membership and links")
    struct RecordTests {
        // MARK: Device ids, mailbox ids, the admission key id

        @Test
        func `Device ids, mailbox ids and the admission key id derive as documented`() throws {
            let devices = try Fixture.group("deviceIds", as: DeviceIDs.self)
            for example in devices.examples {
                let key = Data(hex: example.signingPublicKey)
                #expect(SyncDeviceID.derived(from: key).rawValue == example.deviceId, "\(example.name)")
                #expect(Data(SHA256.hash(data: Data(devices.context.utf8) + key)).hex == example.sha256, "\(example.name)")
            }

            for example in try Fixture.group("mailboxIds", as: MailboxIDs.self).examples {
                let signing = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(hex: example.signingSeed)).publicKey.rawRepresentation
                let agreement = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(hex: example.agreementSeed))
                #expect(signing.hex == example.signingPublicKey, "\(example.name)")
                #expect(agreement.publicKey.rawRepresentation.hex == example.agreementPublicKey, "\(example.name)")
                #expect(RelayRequestSigner.mailbox(of: signing) == example.mailbox, "\(example.name)")
                #expect(SyncJoinParty.mailbox(signingKey: signing) == example.mailbox, "\(example.name)")
            }

            let admission = try Fixture.group("admissionKeyId", as: AdmissionKeyID.self)
            let key = try admission.key().publicKeys
            #expect(key.signingKey.hex == admission.signingPublicKey)
            #expect(key.agreementKey.hex == admission.agreementPublicKey)
            #expect(key.signer.rawValue == admission.id)
            #expect(SyncDeviceID.admission(Data(hex: admission.signingPublicKey)).rawValue == admission.id)
            #expect(key.signer.isAdmissionKey)
        }

        // MARK: Membership

        @Test
        func `Each membership statement is the canonical encoding of what it says, has its id, and verifies under its signer's key`() throws {
            let vector = try Fixture.group("membership", as: Membership.self)
            for statement in vector.statements + [vector.foundWithAdmissionKey, vector.rekey] {
                let signer = try vector.device(statement.signer)
                let signed = statement.signed
                let bytes = Data(statement.payload.utf8)
                #expect(bytes.count == statement.bytes, "\(statement.kind)")
                #expect(signed.id == statement.id, "\(statement.kind)")
                let decoded = try #require(signed.statement, "the \(statement.kind) payload is not canonical")
                #expect(try SignedSyncMembershipStatement.canonicalEncoder.encode(decoded) == bytes)
                #expect(decoded.kind.rawValue == statement.kind)
                #expect(decoded.journal == vector.journal)
                #expect(decoded.signer.rawValue == signer.deviceId)
                #expect(decoded.at == statement.at)
                #expect(signed.keepsLimits(decoded), "\(statement.kind)")
                #expect(signed.isSigned(by: Data(hex: signer.signingPublicKey)), "\(statement.kind)")
                // The links context signs another record's statements.
                #expect(!signed.isSigned(by: Data(hex: signer.signingPublicKey), context: SignedSyncMembershipStatement.linksContext))
            }
        }

        @Test
        func `The app signs the membership vector's statements byte for byte`() throws {
            let vector = try Fixture.group("membership", as: Membership.self)
            let one = try vector.device1.identity(), two = try vector.device2.identity()
            #expect(one.device.rawValue == vector.device1.deviceId)
            #expect(two.device.rawValue == vector.device2.deviceId)

            let found = try vector.statement("found")
            var record = try SyncMembershipRecord.found(
                journal: vector.journal, person: vector.owner, identity: one, name: vector.device1.name,
                platform: vector.device1.platform, now: found.at,
            )
            try record.admit(
                two.device, signingKey: two.signingKey.publicKey.rawRepresentation,
                agreementKey: two.agreementKey.publicKey.rawRepresentation, name: vector.device2.name,
                platform: vector.device2.platform, by: one, now: vector.statement("admit").at,
            )
            let shown = try record.present(by: two, now: vector.statement("present").at)
            #expect(shown)
            try record.remove(two.device, by: one, now: vector.statement("remove").at)
            #expect(record.anchor == found.id)
            #expect(Set(record.statements.keys) == Set(vector.statements.map(\.id)))
            let written = Self.payloadsByTime(record)
            for statement in vector.statements {
                #expect(written[statement.at] == statement.payload, "\(statement.kind)")
            }

            let admission = try Fixture.group("admissionKeyId", as: AdmissionKeyID.self).key().publicKeys
            let named = vector.foundWithAdmissionKey
            let founded = try SyncMembershipRecord.found(
                journal: vector.journal, person: vector.owner, identity: one, name: #require(named.deviceName),
                platform: #require(named.platform), admission: admission, now: named.at,
            )
            #expect(founded.anchor == named.id)
            #expect(Self.payloadsByTime(founded)[named.at] == named.payload)

            var rekeyed = try SyncMembershipRecord.found(
                journal: vector.journal, person: vector.owner, identity: one, name: vector.device1.name,
                platform: vector.device1.platform, now: found.at,
            )
            try rekeyed.rekey(to: admission, by: one, now: vector.rekey.at)
            #expect(rekeyed.statements[vector.rekey.id] != nil)
            #expect(Self.payloadsByTime(rekeyed)[vector.rekey.at] == vector.rekey.payload)
        }

        @Test
        func `The membership record resolves to the documented table`() throws {
            let vector = try Fixture.group("membership", as: Membership.self)
            let anchor = try vector.statement(vector.resolution.anchor).id
            func ids(_ names: [String]) throws -> Set<String> {
                try Set(names.map { try vector.statement($0).id })
            }
            func devices(_ names: [String]) throws -> Set<SyncDeviceID> {
                try Set(names.map { try SyncDeviceID(vector.device($0).deviceId) })
            }
            for row in vector.resolution.rows {
                let offered = try Dictionary(uniqueKeysWithValues: row.offered.map { name in
                    let statement = try vector.statement(name)
                    return (statement.id, statement.signed)
                })
                let record = try SyncMembershipRecord(journal: vector.journal, anchor: anchor, statements: offered)
                #expect(try Set(record.statements.keys) == ids(row.stored), "stored, offered \(row.offered)")
                let resolved = try record.resolve()
                #expect(resolved.journal == vector.journal)
                #expect(resolved.owner == vector.owner)
                #expect(try Set(resolved.active.map(\.device)) == devices(row.active), "active, offered \(row.offered)")
                let removed = resolved.members.values.filter(\.removed)
                #expect(try Set(removed.map(\.device)) == devices(row.removed.map(\.device)), "removed, offered \(row.offered)")
                for entry in row.removed {
                    let device = try SyncDeviceID(vector.device(entry.device).deviceId)
                    #expect(try resolved.members[device]?.removedBy?.rawValue == vector.device(entry.removedBy).deviceId)
                }
                #expect(try resolved.standing == ids(row.standing), "standing, offered \(row.offered)")
                #expect(try resolved.provers == devices(row.provers), "provers, offered \(row.offered)")
                #expect(try Set(resolved.heads.map(\.id)) == ids(row.heads), "heads, offered \(row.offered)")
            }
        }

        @Test
        func `The membership record as it travels decodes, and is written with its statements ordered by id`() throws {
            let vector = try Fixture.group("membership", as: Membership.self)
            let printed = try Fixture.group("membership", as: Carried<TravellingRecord>.self).record.json
            let record = try Fixture.group("membership", as: Carried<SyncMembershipRecord>.self).record.json
            #expect(record.journal == vector.journal)
            #expect(try record.anchor == vector.statement("found").id)
            #expect(Set(record.statements.keys) == Set(vector.statements.map(\.id)))
            for statement in vector.statements {
                #expect(record.statements[statement.id] == statement.signed, "\(statement.kind)")
            }
            #expect(try record.resolve().active.map(\.device.rawValue) == [vector.device1.deviceId])

            let written = try JSONDecoder().decode(TravellingRecord.self, from: JSONEncoder().encode(record))
            #expect(written == printed)
            #expect(written.statements.map(\.id) == vector.statements.map(\.id).sorted())
        }

        @Test
        func `A found statement that names an admission key, and a rekey, resolve to that key`() throws {
            let vector = try Fixture.group("membership", as: Membership.self)
            let admission = try Fixture.group("admissionKeyId", as: AdmissionKeyID.self)
            let signer = SyncDeviceID(admission.id)

            let named = vector.foundWithAdmissionKey
            let founded = try SyncMembershipRecord(journal: vector.journal, anchor: named.id, statements: [named.id: named.signed]).resolve()
            let key = try #require(founded.admissionKeys[signer])
            #expect(key.signingKey.hex == admission.signingPublicKey)
            #expect(key.agreementKey.hex == admission.agreementPublicKey)
            #expect(key.introducedBy == named.id)
            #expect(!key.retired)
            #expect(try founded.active.map(\.name) == [#require(named.deviceName)])
            #expect(try founded.active.map(\.platform) == [#require(named.platform)])

            let found = try vector.statement("found")
            let record = try SyncMembershipRecord(
                journal: vector.journal, anchor: found.id, statements: [found.id: found.signed, vector.rekey.id: vector.rekey.signed],
            )
            #expect(record.statements[vector.rekey.id] != nil)
            let rekeyed = try #require(record.resolve().admissionKeys[signer])
            #expect(rekeyed.signingKey.hex == admission.signingPublicKey)
            #expect(rekeyed.agreementKey.hex == admission.agreementPublicKey)
            #expect(rekeyed.introducedBy == vector.rekey.id)
        }

        // MARK: Links

        @Test
        func `Each links statement is the canonical encoding of what it says, has its id, and a links record keeps it`() throws {
            let vector = try Fixture.group("links", as: Links.self)
            #expect(SyncDeviceID.derived(from: Data(hex: vector.ownerDevice.signingPublicKey)).rawValue == vector.ownerDevice.deviceId)
            #expect(SyncDeviceID.derived(from: Data(hex: vector.readerDevice.signingPublicKey)).rawValue == vector.readerDevice.deviceId)
            for statement in vector.statements {
                let bytes = Data(statement.payload.utf8)
                // The documents give these payloads no signature. A links record keeps a statement by
                // its shape and counts it by its signature, so 64 zero bytes stand in here.
                let signed = SignedSyncMembershipStatement(payload: bytes, signature: Data(count: 64))
                #expect(signed.id == statement.id, "\(statement.name)")
                let decoded = try #require(signed.statement, "the \(statement.name) payload is not canonical")
                #expect(try SignedSyncMembershipStatement.canonicalEncoder.encode(decoded) == bytes)
                #expect(decoded.kind.rawValue == statement.kind)
                #expect(decoded.journal == vector.journal)
                #expect(decoded.person == vector.person)
                #expect(decoded.signer.rawValue == vector.ownerDevice.deviceId)
                #expect(decoded.at == statement.at)
                let record = SyncLinksRecord(journal: vector.journal, statements: [statement.id: signed])
                #expect(record.statements[statement.id] == signed, "\(statement.name)")
            }
        }

        @Test
        func `The app signs the links chain byte for byte, and it resolves as documented`() throws {
            let vector = try Fixture.group("links", as: Links.self)
            // The owner device's public key in the documents has no private half, and no links payload
            // carries the owner's key: a fresh key under the documented device id signs the same bytes.
            let owner = SyncIdentity(
                device: SyncDeviceID(vector.ownerDevice.deviceId), signingKey: Curve25519.Signing.PrivateKey(),
                agreementKey: Curve25519.KeyAgreement.PrivateKey(),
            )
            let own = try SyncMembershipRecord.found(
                journal: vector.journal, person: UUID(), identity: owner, name: "Mac", platform: "macOS", now: 1,
            ).resolve()
            let reader = SyncMembershipRecord.Member(
                device: SyncDeviceID(vector.readerDevice.deviceId), person: vector.person,
                signingKey: Data(hex: vector.readerDevice.signingPublicKey), agreementKey: Data(hex: vector.readerDevice.agreementPublicKey),
                name: vector.readerDevice.name, platform: vector.readerDevice.platform, addedBy: owner.device, addedAt: 0, removed: false,
            )
            let ids = Dictionary(uniqueKeysWithValues: vector.statements.map { ($0.name, $0.id) })
            var links = SyncLinksRecord(journal: vector.journal)
            for statement in vector.statements {
                let held = Set(links.statements.keys)
                switch statement.name {
                case "share":
                    try links.share(with: vector.person, scope: .everything, by: owner, own: own, now: statement.at)
                case "shareAgain":
                    try links.share(with: vector.person, scope: .everything, follows: vector.follows, by: owner, own: own, now: statement.at)
                case "admit":
                    try links.admit(reader, person: vector.person, by: owner, own: own, now: statement.at)
                case "remove":
                    try links.remove(reader.device, person: vector.person, by: owner, own: own, now: statement.at)
                case "stop":
                    try links.stop(sharingWith: vector.person, by: owner, own: own, now: statement.at)
                default:
                    Issue.record("no step for the statement \(statement.name)")
                }
                let added = Set(links.statements.keys).subtracting(held)
                #expect(added == [statement.id], "\(statement.name)")
                let written = added.first.flatMap { links.statements[$0]?.payload.text }
                #expect(written == statement.payload, "\(statement.name)")

                let person = try #require(links.resolve(own).people[vector.person], "after \(statement.name)")
                #expect(person.scope?.rawValue == statement.after.scope, "after \(statement.name)")
                #expect(person.epoch == statement.after.epoch, "after \(statement.name)")
                #expect(Set(person.activeDevices.map(\.device.rawValue)) == Set(statement.after.activeDevices), "after \(statement.name)")
                if let share = statement.after.shareInForce {
                    #expect(person.share == ids[share], "after \(statement.name)")
                    #expect(person.steward == owner.device, "after \(statement.name)")
                    #expect(person.follows == statement.after.follows, "after \(statement.name)")
                }
            }
        }

        /// Each stored statement's payload as text, by the time it was signed at.
        private static func payloadsByTime(_ record: SyncMembershipRecord) -> [Int64: String] {
            Dictionary(
                record.statements.values.compactMap { signed in
                    signed.statement.flatMap { statement in signed.payload.text.map { (statement.at, $0) } }
                },
                uniquingKeysWith: { first, _ in first },
            )
        }
    }
}

private struct DeviceIDs: Decodable {
    struct Example: Decodable {
        let name: String
        let signingPublicKey: String
        let sha256: String
        let deviceId: UUID
    }

    let context: String
    let examples: [Example]
}

private struct MailboxIDs: Decodable {
    struct Example: Decodable {
        let name: String
        let signingSeed: String
        let signingPublicKey: String
        let agreementSeed: String
        let agreementPublicKey: String
        let mailbox: String
    }

    let examples: [Example]
}

private struct AdmissionKeyID: Decodable {
    let signingSeed: String
    let signingPublicKey: String
    let agreementSeed: String
    let agreementPublicKey: String
    let id: UUID

    func key() throws -> SyncAdmissionKey {
        try SyncAdmissionKey(
            signingKey: .init(rawRepresentation: Data(hex: signingSeed)),
            agreementKey: .init(rawRepresentation: Data(hex: agreementSeed)),
        )
    }
}

private struct Membership: Decodable {
    struct Device: Decodable {
        let signingSeed: String
        let signingPublicKey: String
        let agreementSeed: String
        let agreementPublicKey: String
        let deviceId: UUID
        let name: String
        let platform: String

        func identity() throws -> SyncIdentity {
            try SyncIdentity(
                signingKey: .init(rawRepresentation: Data(hex: signingSeed)),
                agreementKey: .init(rawRepresentation: Data(hex: agreementSeed)),
            )
        }
    }

    struct Statement: Decodable {
        /// The name the resolution table calls it by; the two layout payloads have none.
        let name: String?
        let kind: String
        let signer: String
        let at: Int64
        let bytes: Int
        let id: String
        let payload: String
        let signature: Data
        let deviceName: String?
        let platform: String?

        var signed: SignedSyncMembershipStatement {
            SignedSyncMembershipStatement(payload: Data(payload.utf8), signature: signature)
        }
    }

    struct Resolution: Decodable {
        struct Removed: Decodable {
            let device: String
            let removedBy: String
        }

        struct Row: Decodable {
            let offered: [String]
            let stored: [String]
            let active: [String]
            let removed: [Removed]
            let standing: [String]
            let provers: [String]
            let heads: [String]
        }

        let anchor: String
        let rows: [Row]
    }

    let journal: UUID
    let owner: UUID
    let device1: Device
    let device2: Device
    let statements: [Statement]
    let resolution: Resolution
    let foundWithAdmissionKey: Statement
    let rekey: Statement

    func statement(_ name: String) throws -> Statement {
        try #require(statements.first { $0.name == name }, "the vector has no statement named \(name)")
    }

    func device(_ name: String) throws -> Device {
        try #require(["device1": device1, "device2": device2][name], "the vector has no device named \(name)")
    }
}

/// The membership group's record as it travels, read as `Value`.
private struct Carried<Value: Decodable>: Decodable {
    struct Record: Decodable {
        let json: Value
    }

    let record: Record
}

/// A membership record's travelling form, member for member.
private struct TravellingRecord: Decodable, Equatable {
    let journal: UUID
    let anchor: String
    let statements: [SignedSyncMembershipStatement]
}

private struct Links: Decodable {
    struct Owner: Decodable {
        let signingPublicKey: String
        let deviceId: UUID
    }

    struct Reader: Decodable {
        let signingPublicKey: String
        let agreementPublicKey: String
        let deviceId: UUID
        let name: String
        let platform: String
    }

    struct After: Decodable {
        let scope: String?
        let epoch: Int64
        let shareInForce: String?
        let follows: String?
        let activeDevices: [UUID]
    }

    struct Statement: Decodable {
        let name: String
        let kind: String
        let at: Int64
        let id: String
        let payload: String
        let after: After
    }

    let journal: UUID
    let person: UUID
    let ownerDevice: Owner
    let readerDevice: Reader
    let follows: String
    let statements: [Statement]
}
