import CryptoKit
import Foundation
import Testing
@testable import Piru

/// The worked examples of the public protocol documents (`docs/protocol` in the piru-relay
/// repository), pinned in `Fixtures/protocol-doc-vectors.json`, which is published beside the
/// documents as `vectors/protocol-doc-vectors.json`. Change the two copies together. Each test runs a group of
/// examples through the app's own types, so a client written from the documents is checked
/// against the bytes the app reads and writes.
@Suite("Sync protocol document vectors")
struct SyncProtocolDocVectorTests {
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

    // MARK: Values, the batch, authorship, catch-up

    @Test
    func `Values and a reading are written as the documented canonical JSON`() throws {
        let vector = try Fixture.group("values", as: Values.self)
        let device = SyncDeviceID(vector.reading.device)
        let reading = HybridTimestamp(millis: vector.reading.millis, counter: vector.reading.counter, device: device)
        #expect(try JSONDecoder().decode(HybridTimestamp.self, from: Data(vector.reading.json.utf8)) == reading)

        var expected: [(name: String, json: String)] = []
        var fields: [String: SyncFieldWrite] = [:]
        for (index, example) in vector.examples.enumerated() {
            let value = try example.syncValue()
            #expect(try JSONDecoder().decode(SyncValue.self, from: Data(example.json.utf8)) == value, "\(example.kind)")
            fields["value\(index)"] = SyncFieldWrite(value: value, stamp: reading)
            expected.append(("value\(index)", example.json))
        }
        for (index, pattern) in vector.floatPatterns.enumerated() {
            let value = try #require(Double(pattern.value))
            guard case let .double(decoded) = try JSONDecoder().decode(SyncValue.self, from: Data(pattern.json.utf8)) else {
                Issue.record("\(pattern.json) is no float")
                continue
            }
            #expect(decoded.bitPattern == value.bitPattern, "\(pattern.value)")
            fields["float\(index)"] = SyncFieldWrite(value: .double(value), stamp: reading)
            expected.append(("float\(index)", pattern.json))
        }

        let batch = SyncBatch(
            journal: UUID(), device: device, sequence: 1,
            changes: [SyncChange(record: SyncRecordKey(type: "dose", id: UUID()), fields: fields, created: reading)],
        )
        let payload = try #require(batch.encodedPayload().text)
        #expect(payload.contains("\"created\":\(vector.reading.json)"))
        for entry in expected {
            #expect(payload.contains("\"\(entry.name)\":{\"stamp\":\(vector.reading.json),\"value\":\(entry.json)}"), "\(entry.json)")
        }
    }

    @Test
    func `The batch payload example is canonical and verifies under its signature`() throws {
        let vector = try Fixture.group("batch", as: Batch.self)
        let bytes = Data(vector.payload.utf8)
        #expect(bytes.count == vector.payloadBytes)
        #expect(Data(SHA256.hash(data: bytes)).hex == vector.payloadSHA256)
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(hex: vector.signingSeed)).publicKey
        #expect(key.rawRepresentation.hex == vector.signingPublicKey)
        let device = SyncDeviceID(vector.device)

        let signed = SignedSyncBatch(device: device, payload: bytes, signature: vector.signature)
        let batch = try signed.open { $0 == device ? key : nil }.batch
        #expect(batch.journal == vector.journal)
        #expect(batch.device == device)
        #expect(batch.sequence == vector.sequence)
        #expect(batch.changes.count == vector.changeCount)
        #expect(try batch.encodedPayload() == bytes)
        #expect(throws: SignedSyncBatch.OpenError.badSignature) {
            try SignedSyncBatch(device: device, payload: bytes + Data(" ".utf8), signature: vector.signature).open { _ in key }
        }

        let sealed = Data(vector.sealed.json.utf8)
        #expect(sealed.count == vector.sealed.bytes)
        guard case let .batch(inner) = try JSONDecoder().decode(SyncEnvelope.self, from: sealed) else {
            Issue.record("the sealed form is no batch")
            return
        }
        #expect(inner.device == device)
        #expect(inner.payload == bytes)
        #expect(try inner.open { $0 == device ? key : nil }.batch == batch)
    }

    @Test
    func `A record id bound to a person carries the documented tag`() throws {
        let vector = try Fixture.group("boundRecordId", as: BoundRecordID.self)
        #expect(SyncAuthorship.id(for: vector.person, random: vector.random) == vector.id)
        #expect(SyncAuthorship.isBound(vector.id, to: vector.person))
        #expect(!SyncAuthorship.isBound(vector.random, to: vector.person))
        #expect(SyncAuthorship.author(of: vector.id, among: [vector.random, vector.person]) == vector.person)

        let id = Array(withUnsafeBytes(of: vector.id.uuid) { Data($0) })
        let tag = Array(Data(hex: vector.tag))
        #expect(tag.count == 8)
        #expect(id[0 ..< 6] == tag[0 ..< 6])
        #expect(id[6] == 0x80 | (tag[6] & 0x0F))
        #expect(id[7] == tag[7])
    }

    @Test
    func `The value digest, the bucket and both record fingerprints match the documented values`() throws {
        let vector = try Fixture.group("catchUp", as: CatchUp.self)
        let digested = try #require(Double(vector.valueDigest.value))
        #expect(try JSONDecoder().decode(SyncValue.self, from: Data(vector.valueDigest.json.utf8)) == .double(digested))
        #expect(String(SyncValue.double(digested).digest, radix: 16) == vector.valueDigest.digest)

        let key = SyncRecordKey(type: vector.record.type, id: vector.record.id)
        #expect(SyncReconcile.bucket(of: key) == vector.bucket)
        let stamp = HybridTimestamp(
            millis: vector.live.created.millis, counter: vector.live.created.counter, device: SyncDeviceID(vector.live.created.device),
        )
        let value = try #require(Double(vector.live.value))
        let live = SyncLedger.Entry(
            fields: [vector.live.field: .init(SyncFieldWrite(value: .double(value), stamp: stamp))], created: stamp,
            author: vector.live.author,
        )
        let deleted = SyncLedger.Entry(deleted: stamp)
        #expect(SyncFingerprint(live.fingerprint(of: key)).description == vector.live.fingerprint)
        #expect(SyncFingerprint(deleted.fingerprint(of: key)).description == vector.deletedFingerprint)

        // A fingerprint travels as that hex text.
        let travelling = try JSONEncoder().encode([SyncFingerprint(live.fingerprint(of: key))])
        #expect(travelling.text == "[\"\(vector.live.fingerprint)\"]")
    }

    @Test
    func `Canonical JSON orders mixed-case keys by their bytes`() throws {
        let vector = try Fixture.group("canonicalKeyOrder", as: KeyOrder.self)
        #expect(vector.fields == vector.fields.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
        let device = SyncDeviceID(UUID())
        let stamp = HybridTimestamp(millis: 1_800_000_000_000, counter: 0, device: device)
        let fields = Dictionary(uniqueKeysWithValues: vector.fields.shuffled().map { ($0, SyncFieldWrite(value: .null, stamp: stamp)) })
        let batch = SyncBatch(
            journal: UUID(), device: device, sequence: 1,
            changes: [SyncChange(record: SyncRecordKey(type: "dose", id: UUID()), fields: fields, created: stamp)],
        )
        let bytes = try batch.encodedPayload()
        let payload = try #require(bytes.text)
        let places = try vector.fields.map { name in
            try #require(payload.range(of: "\"\(name)\":{\"stamp\"")?.lowerBound, "the payload has no field \(name)")
        }
        #expect(places == places.sorted(), "\(payload)")
        #expect(try SyncBatch.decodePayload(bytes).encodedPayload() == bytes)
    }

    // MARK: Pairing

    @Test
    func `Names from another phone clean as documented`() throws {
        let vector = try Fixture.group("pairing", as: PairingNames.self)
        for example in vector.nameCleaning.examples {
            #expect(PairingCode.cleanName(example.name) == example.cleaned, "\(example.name.unicodeScalars.map { String($0.value, radix: 16) })")
        }
    }

    @Test
    func `Server marks are the documented bytes, and Piru's relay has none`() throws {
        let vector = try Fixture.group("pairing", as: PairingMarks.self)
        for example in vector.serverMarks.examples {
            let mark = try #require(PairingCode.serverMark(serverChoice(example.server)), "\(example.server)")
            #expect(mark.hex == example.mark, "\(example.server)")
            #expect(mark.base64URLEncoded == example.field, "\(example.server)")
        }
        #expect(PairingCode.serverMark(.piru) == nil)
    }

    @Test
    func `The pairing keys, the shared secret and every mailbox derive as documented`() throws {
        let vector = try Fixture.group("pairing", as: PairingKeys.self)
        let a = try vector.personA.identity(), b = try vector.personB.identity()
        for (person, identity) in [(vector.personA, a), (vector.personB, b)] {
            #expect(identity.publicKey.rawRepresentation.hex == person.publicKey)
            #expect(identity.publicKey.rawRepresentation.base64URLEncoded == person.publicKeyBase64URL)
        }
        let secret = try a.privateKey.sharedSecretFromKeyAgreement(with: b.publicKey).withUnsafeBytes { Data($0) }
        #expect(secret.hex == vector.sharedSecret)

        func check(_ key: Curve25519.Signing.PrivateKey, _ box: PairingKeys.Box, _ label: String) {
            #expect(key.rawRepresentation.hex == box.seed, "\(label)")
            #expect(key.publicKey.rawRepresentation.hex == box.publicKey, "\(label)")
            #expect(RelayRequestSigner.mailbox(of: key.publicKey.rawRepresentation) == box.mailbox, "\(label)")
        }
        for relay in vector.mailboxes.relays {
            let server = try serverChoice(relay.server)
            try check(SyncPersonLink.helloKey(of: a, on: server), relay.helloToA, "hello to A, \(relay.name)")
            let toB = try SyncPersonLink.mailboxKey(to: b.personID, identity: a, peerKey: b.publicKey, on: server)
            check(toB, relay.linkToB, "link to B, \(relay.name)")
            let toA = try SyncPersonLink.mailboxKey(to: a.personID, identity: a, peerKey: b.publicKey, on: server)
            check(toA, relay.linkToA, "link to A, \(relay.name)")
            // Both people derive the same two keys.
            #expect(try SyncPersonLink.mailboxKey(to: b.personID, identity: b, peerKey: a.publicKey, on: server).rawRepresentation == toB.rawRepresentation)
            #expect(try SyncPersonLink.mailboxKey(to: a.personID, identity: b, peerKey: a.publicKey, on: server).rawRepresentation == toA.rawRepresentation)
        }

        let pinned = try ShareIdentity(
            personID: vector.pinnedHelloMailbox.person,
            privateKey: .init(rawRepresentation: Data(hex: vector.pinnedHelloMailbox.privateKey)),
        )
        let hello = try SyncPersonLink.helloKey(of: pinned, on: .piru)
        #expect(RelayRequestSigner.mailbox(of: hello.publicKey.rawRepresentation) == vector.pinnedHelloMailbox.mailbox)
    }

    @Test
    func `Pairing links read to the documented fields and are written back the same`() throws {
        let vector = try Fixture.group("pairing", as: PairingLinks.self)
        for example in vector.inviteLinks.examples {
            let url = try #require(URL(string: example.link))
            let code = try #require(PairingCode(url: url), "\(example.link)")
            let mark = try example.server.flatMap { try PairingCode.serverMark(serverChoice($0)) }
            #expect(code.personID == example.person)
            #expect(code.publicKey.hex == example.publicKey)
            #expect(code.name == example.name)
            #expect(code.avatar.kind.rawValue == example.avatarKind)
            #expect(code.avatar.text == example.avatarText)
            #expect(code.shownTo == example.shownTo)
            #expect(code.hello == example.hello)
            #expect(code.server == mark)

            let avatar = try example.avatarKind == "emoji"
                ? #require(ProfileAvatar.emoji(example.avatarText))
                : ProfileAvatar.monogram(text: example.avatarText)
            let built = PairingCode(
                personID: example.person, publicKey: Data(hex: example.publicKey), name: example.name, avatar: avatar,
                shownTo: example.shownTo, hello: example.hello, server: mark,
            )
            for written in [code, built] {
                #expect((example.form == "app" ? written.appURL : written.url).absoluteString == example.link)
            }
        }
    }

    @Test
    func `The sealed hello opens to the documented plaintext and card`() throws {
        let vector = try Fixture.group("pairing", as: PairingHello.self)
        let hello = vector.sealedHello
        let a = try vector.personA.identity()
        #expect(hello.blob.count == hello.blobBytes)
        #expect(Data(SHA256.hash(data: hello.blob)).hex == hello.blobSHA256)
        #expect(Data(hello.envelope.utf8).count == hello.envelopeBytes)
        #expect(try RelayRequestSigner.mailbox(of: SyncPersonLink.helloKey(of: a, on: .piru).publicKey.rawRepresentation) == hello.mailbox)

        let card = try SyncPersonCard(
            name: hello.name, avatarKind: #require(ProfileAvatar.Kind(rawValue: hello.avatarKind)), avatarText: hello.avatarText, photo: nil,
        )
        let opened = try SyncPersonLink.openHello(hello.blob, with: a)
        #expect(opened.person == hello.sender)
        #expect(opened.key.hex == hello.senderKey)
        #expect(opened.card == card)

        let envelope = try ShareEnvelope.decode(Data(hello.envelope.utf8))
        #expect(envelope.sender.id == hello.sender)
        #expect(envelope.sender.key.hex == hello.senderKey)
        #expect(envelope.recipients.map(\.id) == [a.personID])
        let plaintext = try envelope.open(with: a)
        #expect(plaintext.text == hello.plaintext)
        let wrapped = try JSONDecoder().decode(LinkPlaintext.self, from: plaintext)
        #expect(wrapped.purpose == SyncPersonLink.purpose)
        #expect(wrapped.message == .hello(card))
    }

    @Test
    func `Check codes are the documented digits, in the same order for both people`() throws {
        let vector = try Fixture.group("pairing", as: PairingChecks.self).checkCodes
        let parties = vector.identities.map { PairingCheck.Party(key: Data(hex: $0.key), id: $0.person) }
        for (identity, party) in zip(vector.identities, parties) {
            #expect(PairingCheck.fingerprint(party) == identity.groups)
        }
        let first = try #require(parties.first), last = try #require(parties.last)
        #expect(PairingCheck.code(first, last) == vector.pair)
        #expect(PairingCheck.code(last, first) == vector.pair)
    }

    // MARK: Joining

    @Test
    func `Join links read to the documented code, secret and relay, and are written back the same`() throws {
        let vector = try Fixture.group("joining", as: Joining.self)
        for example in vector.links {
            let invite = try #require(SyncJoinInvite(parsing: example.link), "\(example.link)")
            #expect(invite.code.text == example.code)
            #expect(invite.secret?.hex == example.secret)
            #expect(try invite.server == serverChoice(example.relay))
            #expect(invite.url.absoluteString == example.link)
            #expect(SyncJoinCode(parsing: example.link) == invite.code)
            #expect(SyncJoinCode(parsing: example.code) == invite.code)
        }
        for link in vector.refused {
            #expect(SyncJoinCode(parsing: link) == nil, "\(link)")
            #expect(SyncJoinInvite(parsing: link) == nil, "\(link)")
        }
    }

    // MARK: Messages

    @Test
    func `Join slot samples are read, and are the bytes the app writes`() throws {
        let vector = try Fixture.group("messages", as: Messages.self)
        let samples = vector.samples.filter { $0.carried == "joinSlot" }
        #expect(!samples.isEmpty)
        for sample in samples {
            #expect(sample.canonical)
            let message = try #require(SyncJoinMessage.decode(Data(sample.json.utf8)), "\(sample.name)")
            #expect(try message.encoded.text == sample.json, "\(sample.name)")
            #expect(try Self.kind(of: Data(sample.json.utf8)).wrapsContent, "\(sample.name)")
        }
    }

    @Test
    func `The sealed holdings sample is read, and survives the app's seal`() throws {
        let vector = try Fixture.group("messages", as: Messages.self)
        let samples = vector.samples.filter { $0.carried == "joinHoldings" }
        #expect(!samples.isEmpty)
        for sample in samples {
            let bytes = Data(sample.json.utf8)
            let opened = try JSONDecoder().decode(SyncJoinOpenedHoldings.self, from: bytes)
            #expect(opened.isWellFormed)
            #expect(opened.holdings.sharing?.pairingCode != nil)

            let old = Curve25519.KeyAgreement.PrivateKey(), new = Curve25519.KeyAgreement.PrivateKey()
            let oldNonce = SyncJoinMessage.freshNonce(), newNonce = SyncJoinMessage.freshNonce()
            let sealer = try #require(SyncJoinHoldingsSeal(
                mine: old, theirs: new.publicKey.rawRepresentation, oldNonce: oldNonce, newNonce: newNonce, secret: nil,
            ))
            let opener = try #require(SyncJoinHoldingsSeal(
                mine: new, theirs: old.publicKey.rawRepresentation, oldNonce: oldNonce, newNonce: newNonce, secret: nil,
            ))
            let sealed = try sealer.seal(opened, .fromOld)
            #expect(opener.open(sealed, .fromOld) == opened)
            #expect(opener.open(sealed, .fromNew) == nil)
            // The app pads every box it seals to one length, whatever the sample holds.
            #expect(sealed.count == SyncJoinHoldingsSeal.paddedLength)
            // A box with no pad, as builds before it seal the sample, still opens.
            let shared = try old.sharedSecretFromKeyAgreement(with: new.publicKey)
            let key = HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: shared.withUnsafeBytes { Data($0) }), salt: oldNonce + newNonce,
                info: Data("glass.kagerou.piru.sync.join.holdings.seal.v1\nold".utf8), outputByteCount: 32,
            )
            let unpadded = try ChaChaPoly.seal(bytes, using: key).combined
            #expect(unpadded.count == bytes.count + 28)
            #expect(opener.open(unpadded, .fromOld) == opened)
        }
    }

    @Test
    func `Link message samples are read, written back as the same JSON, and survive the app's seal`() throws {
        let vector = try Fixture.group("messages", as: Messages.self)
        let samples = vector.samples.filter { $0.carried == "link" }
        #expect(!samples.isEmpty)
        let sender = ShareIdentity.make(), recipient = ShareIdentity.make()
        for sample in samples {
            let bytes = Data(sample.json.utf8)
            let kind = try Self.kind(of: bytes)
            #expect(kind.wrapsContent, "\(sample.name)")
            let message = try JSONDecoder().decode(SyncPersonLink.Message.self, from: bytes)
            let written = try JSONEncoder().encode(message)
            #expect(written.starts(with: Data("{\"\(kind.name)\":{\"_0\":".utf8)), "\(sample.name)")
            #expect(try Self.sameJSON(written, bytes), "\(sample.name)")

            let blob = try SyncPersonLink.seal(message, from: sender, to: recipient.personID, key: recipient.publicKey)
            let opened = try SyncPersonLink.open(blob, with: recipient, from: sender.personID, key: sender.publicKey.rawRepresentation)
            #expect(opened == message, "\(sample.name)")
        }
    }

    @Test
    func `Control and engine samples are read, and written back as the same JSON`() throws {
        let vector = try Fixture.group("messages", as: Messages.self)
        let control = vector.samples.filter { $0.carried == "control" }
        let engine = vector.samples.filter { $0.carried == "engine" }
        #expect(!control.isEmpty)
        #expect(!engine.isEmpty)
        for sample in control {
            let bytes = Data(sample.json.utf8)
            let kind = try Self.kind(of: bytes)
            #expect(kind.wrapsContent, "\(sample.name)")
            #expect(SyncControlEnvelope.isControl(bytes), "\(sample.name)")
            let envelope = try #require(SyncControlEnvelope.peek(bytes), "\(sample.name)")
            let written = try envelope.encoded
            #expect(written.starts(with: Data("{\"\(kind.name)\":{\"_0\":".utf8)), "\(sample.name)")
            #expect(try Self.sameJSON(written, bytes), "\(sample.name)")
            #expect(SyncControlEnvelope.peek(written) != nil, "\(sample.name)")
        }
        for sample in engine {
            let bytes = Data(sample.json.utf8)
            let kind = try Self.kind(of: bytes)
            #expect(kind.wrapsContent, "\(sample.name)")
            #expect(!SyncControlEnvelope.isControl(bytes), "\(sample.name)")
            let envelope = try JSONDecoder().decode(SyncEnvelope.self, from: bytes)
            let written = try JSONEncoder().encode(envelope)
            #expect(written.starts(with: Data("{\"\(kind.name)\":{\"_0\":".utf8)), "\(sample.name)")
            #expect(try Self.sameJSON(written, bytes), "\(sample.name)")
        }
    }

    @Test
    func `The messages that carry whole records are written in the documented shape`() throws {
        let vector = try Fixture.group("messages", as: Messages.self)
        let home = try Home()
        #expect(!vector.shapes.isEmpty)
        for shape in vector.shapes {
            let written = try home.written(shape.kind)
            #expect(written.starts(with: Data(shape.prefix.utf8)), "\(shape.kind)")
            #expect(SyncControlEnvelope.isControl(written) == (shape.carried == "control"), "\(shape.kind)")
            let kind = try Self.kind(of: written)
            #expect(kind.name == shape.kind)
            #expect(kind.wrapsContent, "\(shape.kind)")
            let content = try #require(kind.content as? [String: Any], "\(shape.kind)")
            #expect(Set(content.keys) == Set(shape.members), "\(shape.kind)")
            for member in shape.base64Members {
                let text = try #require(content[member] as? String, "\(shape.kind).\(member)")
                #expect(Self.isPaddedBase64(text), "\(shape.kind).\(member)")
            }

            let payload: [String: Any]? = switch shape.kind {
            case "reconcile":
                try (Self.object(in: Self.bytes(content["payload"]))["summary"] as? [String: Any])?["_0"] as? [String: Any]
            case "linked", "welcome":
                try Self.object(in: Self.bytes(content["payload"]))
            case "rotation":
                content["rotation"] as? [String: Any]
            default:
                nil
            }
            #expect(payload.map { Set($0.keys) } == shape.payloadMembers.map { Set($0) }, "\(shape.kind)")

            switch shape.kind {
            case "links":
                // Statements travel keyed by id, each with its payload and signature in base64.
                let statements = try #require(content["statements"] as? [String: [String: String]])
                #expect(!statements.isEmpty)
                for (id, statement) in statements {
                    #expect(Set(statement.keys) == ["payload", "signature"])
                    let signed = try SignedSyncMembershipStatement(
                        payload: Self.bytes(statement["payload"]), signature: Self.bytes(statement["signature"]),
                    )
                    #expect(signed.id == id)
                    #expect(signed.signature.count == 64)
                }
            case "reconcile":
                // A summary holds 256 fingerprints, each lowercase hex with no leading zeros.
                let buckets = try #require(payload?["buckets"] as? [String])
                #expect(buckets.count == SyncReconcile.bucketCount)
                #expect(buckets.first == "0")
                #expect(buckets.allSatisfy { text in UInt64(text, radix: 16).map { String($0, radix: 16) } == text })
            case "welcome":
                // The welcome is canonical JSON: a `/` in base64 is written as it is.
                let text = try #require(Self.bytes(content["payload"]).text)
                #expect(!text.contains("\\/"))
            default:
                break
            }
        }
    }

    // MARK: Helpers

    /// Each stored statement's payload as text, by the time it was signed at.
    private static func payloadsByTime(_ record: SyncMembershipRecord) -> [Int64: String] {
        Dictionary(
            record.statements.values.compactMap { signed in
                signed.statement.flatMap { statement in signed.payload.text.map { (statement.at, $0) } }
            },
            uniquingKeysWith: { first, _ in first },
        )
    }

    /// The one member of a message: the name of its kind, and what it holds under `_0`.
    private struct Kind {
        let name: String
        let members: Set<String>
        let content: Any?

        /// The value under the kind's name is an object that holds the content under `_0`.
        var wrapsContent: Bool {
            members.contains("_0") && content != nil
        }
    }

    private static func kind(of message: Data) throws -> Kind {
        let object = try object(in: message)
        #expect(object.count == 1)
        let name = try #require(object.keys.first)
        let wrapper = try #require(object[name] as? [String: Any])
        return Kind(name: name, members: Set(wrapper.keys), content: wrapper["_0"])
    }

    private static func object(in data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The bytes of a JSON member that holds standard base64.
    private static func bytes(_ member: Any?) throws -> Data {
        try #require((member as? String).flatMap { Data(base64Encoded: $0) })
    }

    /// Standard base64 with padding: the alphabet with `+` and `/`, a multiple of four characters.
    private static func isPaddedBase64(_ text: String) -> Bool {
        text.count.isMultiple(of: 4) && Data(base64Encoded: text) != nil
    }

    /// Whether two JSON objects hold the same members and values, whatever their order and escaping.
    private static func sameJSON(_ one: Data, _ other: Data) throws -> Bool {
        let first = try JSONSerialization.jsonObject(with: one) as? NSDictionary
        let second = try JSONSerialization.jsonObject(with: other) as? NSDictionary
        return first != nil && first == second
    }
}

// MARK: - A journal to write messages from

/// An owner's journal with one device, shared with one reader: what the record-carrying messages
/// are built from.
private struct Home {
    let owner = SyncIdentity(signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey())
    let pairing = ShareIdentity.make()
    let reader = UUID()
    let record: SyncMembershipRecord
    let links: SyncLinksRecord
    let share: String

    init() throws {
        record = try .found(journal: UUID(), person: UUID(), identity: owner, name: "Mac", platform: "macOS", now: 1)
        var links = SyncLinksRecord(journal: record.journal)
        share = try links.share(with: reader, scope: .everything, by: owner, own: record.resolve(), now: 2)
        self.links = links
    }

    /// The message of `kind` as the app writes it.
    func written(_ kind: String) throws -> Data {
        switch kind {
        case "batch":
            return try owner.codec.seal(SyncBatch(journal: record.journal, device: owner.device, sequence: 1, changes: []))
        case "reconcile":
            let summary = SyncReconcile.Summary(
                journal: record.journal, device: owner.device, types: ["dose", "session", "sessionNote"],
                buckets: (0 ..< SyncReconcile.bucketCount).map { SyncFingerprint(UInt64($0) &* 0x0123_4567_89AB_CDEF) },
                recipient: SyncDeviceID(UUID()),
            )
            return try owner.codec.seal(SyncReconcile.Message.summary(summary))
        case "links":
            return try SyncControlEnvelope.links(links).encoded
        case "linked":
            let link = SyncLinkedJournal(
                journal: record.journal, sharer: UUID(), me: reader, sharerName: "Sam", sharerKey: pairing.publicKey.rawRepresentation,
            )
            let notice = SignedSyncLinkNotice.Notice(journal: UUID(), link: link, record: record, links: links)
            return try SyncControlEnvelope.linked(SignedSyncLinkNotice.sign(notice, identity: owner)).encoded
        case "welcome":
            let welcome = try SyncJoinWelcome(
                journal: record.journal, owner: record.resolve().owner, host: owner.device, guest: SyncDeviceID(UUID()),
                transcript: Data(repeating: 0xFB, count: 32), record: record,
            )
            return try SyncControlEnvelope.welcome(SignedSyncJoinWelcome.seal(welcome, with: owner.signingKey)).encoded
        case "rotation":
            let rotation = try SyncPairingRotation(pairing: pairing, epoch: 1, journal: record.journal, device: owner)
            return try SyncControlEnvelope.rotation(SyncPairingRotation.Announcement(rotation: rotation, record: record)).encoded
        case "invite":
            let invite = SyncPersonLink.Invite(
                id: UUID(), journal: record.journal, record: record, links: links, share: share, scope: .everything,
            )
            return try JSONEncoder().encode(SyncPersonLink.Message.invite(invite))
        case "accept":
            let accept = try SyncPersonLink.Accept(invite: UUID(), journal: UUID(), share: share, record: record, identity: owner)
            #expect(accept.isSigned)
            return try JSONEncoder().encode(SyncPersonLink.Message.accept(accept))
        default:
            throw FixtureError.unknown(kind)
        }
    }
}

// MARK: - Fixture

private enum FixtureError: Error {
    case unknown(String)
}

private enum Fixture {
    /// One member of `Fixtures/protocol-doc-vectors.json`, decoded on its own, so a group that
    /// fails to decode fails only the tests that read it.
    static func group<Group: Decodable>(_ name: String, as _: Group.Type = Group.self) throws -> Group {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/protocol-doc-vectors.json")
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let member = try #require(fixture?[name], "the fixture has no \(name)")
        return try JSONDecoder().decode(Group.self, from: JSONSerialization.data(withJSONObject: member))
    }
}

/// The relay a fixture names, Piru's when it names none.
private func serverChoice(_ name: String?) throws -> SyncServerChoice {
    guard let name else { return .piru }
    return try .own(#require(RelayHost(canonicalizing: name), "\(name) is no relay name"))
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

private struct Values: Decodable {
    struct Example: Decodable {
        let kind: String
        let json: String
        let value: String?
        let strings: [String]?

        func syncValue() throws -> SyncValue {
            switch kind {
            case "null": .null
            case "bool": try .bool(#require(value.flatMap { Bool($0) } as Bool?))
            case "int": try .int(#require(value.flatMap { Int64($0) }))
            case "double": try .double(#require(value.flatMap { Double($0) }))
            case "string": try .string(#require(value))
            case "date": try .date(Date(timeIntervalSinceReferenceDate: #require(value.flatMap { Double($0) })))
            case "uuid": try .uuid(#require(value.flatMap { UUID(uuidString: $0) }))
            case "data": try .data(Data(hex: #require(value)))
            case "strings": try .strings(#require(strings))
            default: throw FixtureError.unknown(kind)
            }
        }
    }

    struct FloatPattern: Decodable {
        let value: String
        let json: String
    }

    struct Reading: Decodable {
        let json: String
        let counter: UInt32
        let device: UUID
        let millis: Int64
    }

    let examples: [Example]
    let floatPatterns: [FloatPattern]
    let reading: Reading
}

private struct Batch: Decodable {
    struct Sealed: Decodable {
        let json: String
        let bytes: Int
    }

    let device: UUID
    let journal: UUID
    let sequence: UInt64
    let changeCount: Int
    let signingSeed: String
    let signingPublicKey: String
    let payload: String
    let payloadBytes: Int
    let payloadSHA256: String
    let signature: Data
    let sealed: Sealed
}

private struct BoundRecordID: Decodable {
    let person: UUID
    let tag: String
    let random: UUID
    let id: UUID
}

private struct CatchUp: Decodable {
    struct ValueDigest: Decodable {
        let value: String
        let json: String
        let digest: String
    }

    struct Record: Decodable {
        let type: String
        let id: UUID
    }

    struct Reading: Decodable {
        let millis: Int64
        let counter: UInt32
        let device: UUID
    }

    struct Live: Decodable {
        let created: Reading
        let author: UUID
        let field: String
        let value: String
        let fingerprint: String
    }

    let valueDigest: ValueDigest
    let record: Record
    let bucket: Int
    let deletedFingerprint: String
    let live: Live
}

private struct KeyOrder: Decodable {
    let fields: [String]
}

private struct PairingPerson: Decodable {
    let id: UUID
    let privateKey: String
    let publicKey: String
    let publicKeyBase64URL: String

    func identity() throws -> ShareIdentity {
        try ShareIdentity(personID: id, privateKey: .init(rawRepresentation: Data(hex: privateKey)))
    }
}

private struct PairingNames: Decodable {
    struct NameCleaning: Decodable {
        struct Example: Decodable {
            let name: String
            let cleaned: String
        }

        let examples: [Example]
    }

    let nameCleaning: NameCleaning
}

private struct PairingMarks: Decodable {
    struct ServerMarks: Decodable {
        struct Example: Decodable {
            let server: String
            let mark: String
            let field: String
        }

        let examples: [Example]
    }

    let serverMarks: ServerMarks
}

private struct PairingKeys: Decodable {
    struct Box: Decodable {
        let seed: String
        let publicKey: String
        let mailbox: String
    }

    struct Relay: Decodable {
        let name: String
        let server: String?
        let helloToA: Box
        let linkToB: Box
        let linkToA: Box
    }

    struct Mailboxes: Decodable {
        let relays: [Relay]
    }

    struct PinnedHello: Decodable {
        let person: UUID
        let privateKey: String
        let mailbox: String
    }

    let personA: PairingPerson
    let personB: PairingPerson
    let sharedSecret: String
    let mailboxes: Mailboxes
    let pinnedHelloMailbox: PinnedHello
}

private struct PairingLinks: Decodable {
    struct InviteLinks: Decodable {
        struct Example: Decodable {
            let link: String
            let form: String
            let person: UUID
            let publicKey: String
            let name: String
            let avatarKind: String
            let avatarText: String
            let shownTo: UUID?
            let hello: String?
            let server: String?
        }

        let examples: [Example]
    }

    let inviteLinks: InviteLinks
}

private struct PairingHello: Decodable {
    struct SealedHello: Decodable {
        let blob: Data
        let blobBytes: Int
        let blobSHA256: String
        let envelopeBytes: Int
        let envelope: String
        let mailbox: String
        let plaintext: String
        let sender: UUID
        let senderKey: String
        let name: String
        let avatarKind: String
        let avatarText: String
    }

    let personA: PairingPerson
    let sealedHello: SealedHello
}

/// What a link mailbox message opens to: the purpose and the message.
private struct LinkPlaintext: Decodable {
    let purpose: String
    let message: SyncPersonLink.Message
}

private struct PairingChecks: Decodable {
    struct CheckCodes: Decodable {
        struct Identity: Decodable {
            let key: String
            let person: UUID
            let groups: [String]
        }

        let identities: [Identity]
        let pair: [String]
    }

    let checkCodes: CheckCodes
}

private struct Joining: Decodable {
    struct Link: Decodable {
        let link: String
        let code: String
        let secret: String
        let relay: String?
    }

    let links: [Link]
    let refused: [String]
}

private struct Messages: Decodable {
    struct Sample: Decodable {
        let name: String
        let carried: String
        let canonical: Bool
        let json: String
    }

    struct Shape: Decodable {
        let kind: String
        let carried: String
        let prefix: String
        let members: [String]
        let base64Members: [String]
        let payloadMembers: [String]?
    }

    let samples: [Sample]
    let shapes: [Shape]
}

private extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index ..< next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }

    var hex: String {
        map { String(format: "%02x", $0) }.joined()
    }

    /// The bytes as UTF-8 text.
    var text: String? {
        String(bytes: self, encoding: .utf8)
    }
}
