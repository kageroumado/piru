import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncProtocolDocVectorTests {
    @Suite("Values, the batch, authorship and catch-up")
    struct ValueTests {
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
    }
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
            default: throw SyncProtocolDocVectorTests.FixtureError.unknown(kind)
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
