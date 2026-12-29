import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncProtocolDocVectorTests {
    @Suite("Messages")
    struct MessageTests {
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
            throw SyncProtocolDocVectorTests.FixtureError.unknown(kind)
        }
    }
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
