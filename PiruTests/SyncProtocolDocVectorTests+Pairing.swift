import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncProtocolDocVectorTests {
    @Suite("Pairing and joining")
    struct PairingTests {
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
    }
}

/// The relay a fixture names, Piru's when it names none.
private func serverChoice(_ name: String?) throws -> SyncServerChoice {
    guard let name else { return .piru }
    return try .own(#require(RelayHost(canonicalizing: name), "\(name) is no relay name"))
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
