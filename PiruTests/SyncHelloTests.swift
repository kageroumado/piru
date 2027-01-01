import CryptoKit
import Foundation
import Testing
@testable import Piru

/// A hello store in a folder of its own.
private func scratchHelloStore() -> SyncHelloStore {
    SyncHelloStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("hello-\(UUID().uuidString)"))
}

private func hello(from identity: ShareIdentity, name: String = "Sam", emoji: String? = nil) -> SyncPersonLink.Hello {
    SyncPersonLink.Hello(
        person: identity.personID, key: identity.publicKey.rawRepresentation,
        card: SyncPersonCard(
            name: name, avatarKind: emoji == nil ? .monogram : .emoji, avatarText: emoji ?? String(name.prefix(1)), photo: nil,
        ),
    )
}

@Suite("Sync linked people: one invite, then a hello", .serialized)
@MainActor
struct SyncHelloTests {
    // MARK: The invite

    @Test
    func `An invite carries its hello mailbox through both link forms`() throws {
        let kiri = ShareIdentity.make()
        let mailbox = try SyncPersonLink.helloMailbox(of: kiri)
        #expect(PairingCode.isMailbox(mailbox))
        let code = PairingCode(
            personID: kiri.personID, publicKey: kiri.publicKey.rawRepresentation, name: "Kiri", avatar: .monogram(for: "Kiri"),
            hello: mailbox,
        )
        #expect(PairingCode(url: code.url) == code)
        #expect(PairingCode(url: code.appURL) == code)
        #expect(PairingCode(url: code.url)?.hello == mailbox)
    }

    @Test
    func `An invite without a hello mailbox, or with one that is no mailbox id, names none`() throws {
        let kiri = ShareIdentity.make()
        let plain = PairingCode(
            personID: kiri.personID, publicKey: kiri.publicKey.rawRepresentation, name: "Kiri", avatar: .monogram(for: "Kiri"),
        )
        #expect(!plain.url.absoluteString.contains("h="))
        #expect(PairingCode(url: plain.url)?.hello == nil)
        let forged = try #require(URL(string: plain.appURL.absoluteString + "&h=not-a-mailbox"))
        let read = try #require(PairingCode(url: forged))
        #expect(read.hello == nil)
        #expect(read.personID == kiri.personID)
    }

    @Test
    func `The hello mailbox is the identity's own, and none of its pair mailboxes`() throws {
        let kiri = ShareIdentity.make(), sam = ShareIdentity.make()
        let mailbox = try SyncPersonLink.helloMailbox(of: kiri)
        #expect(try SyncPersonLink.helloMailbox(of: kiri) == mailbox)
        #expect(try SyncPersonLink.helloMailbox(of: sam) != mailbox)
        #expect(try SyncPersonLink.mailbox(to: kiri.personID, identity: kiri, peerKey: sam.publicKey) != mailbox)
        let key = try SyncPersonLink.helloKey(of: kiri)
        #expect(RelayRequestSigner.mailbox(of: key.publicKey.rawRepresentation) == mailbox)
    }

    @Test
    func `The hello mailbox of a known key is the pinned one, which every invite shared so far names`() throws {
        // HKDF-SHA256(ikm: the X25519 private key, salt: empty,
        // info: "glass.kagerou.piru.sync.hello.mailbox.v1\n" ‖ person id) as an Ed25519 seed;
        // the id is base64url(SHA-256(public key)).
        let key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data([0x08] + Array(2 ... 31) + [0x45]))
        let person = try #require(UUID(uuidString: "11111111-2222-4333-8444-555555555555"))
        let identity = ShareIdentity(personID: person, privateKey: key)
        #expect(try SyncPersonLink.helloMailbox(of: identity) == "DSBtAtdJYWCe4qY2EsnDb3wV17fUrV9wAdouG8_-iPY")
    }

    // MARK: The message

    @Test
    func `A hello opens for the invite's owner and proves who sealed it`() throws {
        let kiri = ShareIdentity.make(), sam = ShareIdentity.make(), mallory = ShareIdentity.make()
        let card = SyncPersonCard(name: "Sam", avatarKind: .emoji, avatarText: "🐱", photo: nil)
        let blob = try SyncPersonLink.seal(.hello(card), from: sam, to: kiri.personID, key: kiri.publicKey)
        #expect(SyncSealedEnvelope.bucket(for: blob.count) == blob.count)
        #expect(blob.count <= 4096)
        let opened = try SyncPersonLink.openHello(blob, with: kiri)
        #expect(opened.person == sam.personID)
        #expect(opened.key == sam.publicKey.rawRepresentation)
        #expect(opened.card == card)
        #expect(throws: (any Error).self) { try SyncPersonLink.openHello(blob, with: mallory) }
    }

    @Test
    func `A hello mailbox takes nothing but a hello, and none from its own owner`() throws {
        let kiri = ShareIdentity.make(), sam = ShareIdentity.make()
        let card = SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: nil)
        let asCard = try SyncPersonLink.seal(.card(card), from: sam, to: kiri.personID, key: kiri.publicKey)
        #expect(throws: SyncPersonLink.LinkError.malformed) { try SyncPersonLink.openHello(asCard, with: kiri) }
        let own = try SyncPersonLink.seal(.hello(card), from: kiri, to: kiri.personID, key: kiri.publicKey)
        #expect(throws: SyncPersonLink.LinkError.wrongSender) { try SyncPersonLink.openHello(own, with: kiri) }
        #expect(throws: SyncPersonLink.LinkError.malformed) { try SyncPersonLink.openHello(Data("PIRULINK".utf8), with: kiri) }
    }

    // MARK: What is kept

    @Test
    func `A hello is owed until it is sent, once per person, for thirty days`() {
        let store = scratchHelloStore()
        let sam = UUID(), ely = UUID()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.owe(sam, mailbox: "first", now: start)
        store.owe(ely, mailbox: "elys", now: start.addingTimeInterval(60))
        store.owe(sam, mailbox: "second", now: start.addingTimeInterval(120))
        #expect(store.owed(now: start.addingTimeInterval(180)).map(\.mailbox) == ["elys", "second"])
        store.settle(ely)
        #expect(store.owed(now: start.addingTimeInterval(180)).map(\.person) == [sam])
        #expect(store.owed(now: start.addingTimeInterval(SyncHelloStore.lifetime + 180)).isEmpty)
    }

    @Test
    func `An introduction is kept once per person, the newest eight, until answered`() {
        let store = scratchHelloStore()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func introduction(_ person: UUID, name: String, at offset: TimeInterval) -> SyncIntroduction {
            SyncIntroduction(
                person: person, key: Data(repeating: 1, count: 32), name: name, avatar: .monogram(for: name),
                receivedAt: start.addingTimeInterval(offset),
            )
        }
        let sam = UUID()
        #expect(store.introduce(introduction(sam, name: "Sam", at: 0)))
        #expect(!store.introduce(introduction(sam, name: "Sam", at: 10)))
        store.markAsked(sam)
        #expect(store.introductions(now: start).first?.asked == true)
        // The same hello again leaves the answer pending as it was; a new name asks again.
        #expect(!store.introduce(introduction(sam, name: "Sam", at: 20)))
        #expect(store.introductions(now: start).first?.asked == true)
        #expect(store.introduce(introduction(sam, name: "Samantha", at: 30)))
        #expect(store.introductions(now: start).map(\.name) == ["Samantha"])
        #expect(store.introductions(now: start).first?.asked == false)

        let others = (0 ..< SyncHelloStore.maxIntroductions).map { _ in UUID() }
        for (index, person) in others.enumerated() {
            store.introduce(introduction(person, name: "P\(index)", at: 40 + TimeInterval(index)))
        }
        #expect(store.introductions(now: start.addingTimeInterval(60)).map(\.person) == others)
        store.removeIntroduction(others[0])
        #expect(store.introductions(now: start.addingTimeInterval(60)).count == SyncHelloStore.maxIntroductions - 1)
        #expect(store.introductions(now: start.addingTimeInterval(SyncHelloStore.lifetime + 60)).isEmpty)
    }

    @Test
    func `A person id stays with the first key it arrived under, and a full list gives up the asked first`() {
        let store = scratchHelloStore()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func introduction(_ person: UUID, key: UInt8 = 1, at offset: TimeInterval) -> SyncIntroduction {
            SyncIntroduction(
                person: person, key: Data(repeating: key, count: 32), name: "Sam", avatar: .monogram(for: "Sam"),
                receivedAt: start.addingTimeInterval(offset),
            )
        }
        let sam = UUID()
        #expect(store.introduce(introduction(sam, at: 0)))
        // Someone else's key under Sam's id says nothing and replaces nothing.
        #expect(!store.introduce(introduction(sam, key: 2, at: 10)))
        #expect(store.introductions(now: start).map(\.key) == [Data(repeating: 1, count: 32)])

        let others = (1 ..< SyncHelloStore.maxIntroductions).map { _ in UUID() }
        for (index, person) in others.enumerated() {
            store.introduce(introduction(person, at: 20 + TimeInterval(index)))
        }
        // The list is full. The one the owner was asked about goes before an older one still unasked.
        store.markAsked(others[2])
        let late = UUID()
        #expect(store.introduce(introduction(late, at: 60)))
        var expected = [sam] + others + [late]
        expected.removeAll { $0 == others[2] }
        #expect(store.introductions(now: start.addingTimeInterval(60)).map(\.person) == expected)
    }

    @Test
    func `A question is raised unasked three times a day at most`() {
        let store = scratchHelloStore()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for offset in 0 ..< SyncHelloStore.maxRaises {
            #expect(store.takeRaise(now: start.addingTimeInterval(TimeInterval(offset))))
        }
        #expect(!store.takeRaise(now: start.addingTimeInterval(3600)))
        #expect(store.takeRaise(now: start.addingTimeInterval(SyncHelloStore.raiseWindow + 1)))
    }

    @Test
    func `The hello mailbox is read for thirty days after the invite was on screen`() {
        let store = scratchHelloStore()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(!store.awaitsHellos(now: start))
        store.inviteShown(now: start)
        #expect(store.awaitsHellos(now: start.addingTimeInterval(86400)))
        #expect(!store.awaitsHellos(now: start.addingTimeInterval(SyncHelloStore.lifetime + 1)))
    }

    // MARK: Taking a hello

    @Test
    func `A hello from someone new waits for the owner, and one from someone added asks for nothing`() throws {
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let (kiri, _) = try makeScratchProfileDirectory(identities: identities)
        let store = scratchHelloStore()
        let sam = ShareIdentity.make()
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let first = SyncHelloIntake.take(hello(from: sam), directory: kiri, identities: identities, store: store, now: now)
        #expect(first == .introduced(isNew: true))
        let waiting = try #require(store.introductions(now: now).first)
        #expect(waiting.person == sam.personID)
        #expect(waiting.code.publicKey == sam.publicKey.rawRepresentation)
        #expect(waiting.code.name == "Sam")
        let again = SyncHelloIntake.take(hello(from: sam), directory: kiri, identities: identities, store: store, now: now)
        #expect(again == .introduced(isNew: false))

        try kiri.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
        )
        let known = SyncHelloIntake.take(hello(from: sam), directory: kiri, identities: identities, store: store, now: now)
        #expect(known == .known)
        #expect(store.introductions(now: now).isEmpty)
    }

    @Test
    func `A hello under the id of someone added with another key, from this device, or with no name is dropped`() throws {
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let (kiri, _) = try makeScratchProfileDirectory(identities: identities)
        let store = scratchHelloStore()
        let sam = ShareIdentity.make()
        try kiri.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
        )
        // Sam's person id under a key that is not the one Sam was added with: anyone holding the
        // owner's invite can send it, so it neither replaces Sam nor asks to.
        let rekeyed = ShareIdentity(personID: sam.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        #expect(SyncHelloIntake.take(hello(from: rekeyed), directory: kiri, identities: identities, store: store) == .dropped)
        #expect(kiri.person(id: sam.personID)?.publicKey == sam.publicKey.rawRepresentation)

        let own = try identities.identity(for: kiri.owner.id)
        #expect(SyncHelloIntake.take(hello(from: own), directory: kiri, identities: identities, store: store) == .dropped)
        let blank = ShareIdentity.make()
        #expect(SyncHelloIntake.take(hello(from: blank, name: "\u{200B}"), directory: kiri, identities: identities, store: store)
            == .dropped)
        #expect(store.introductions().isEmpty)
    }

    @Test
    func `An introduction cleans the name and avatar as an invite's are`() throws {
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let (kiri, _) = try makeScratchProfileDirectory(identities: identities)
        let store = scratchHelloStore()
        let sam = ShareIdentity.make()
        let dressed = SyncPersonLink.Hello(
            person: sam.personID, key: sam.publicKey.rawRepresentation,
            card: SyncPersonCard(name: "  Sam\u{202E}  ", avatarKind: .emoji, avatarText: "not an emoji", photo: Data([1, 2, 3])),
        )
        #expect(SyncHelloIntake.take(dressed, directory: kiri, identities: identities, store: store) == .introduced(isNew: true))
        let waiting = try #require(store.introductions().first)
        #expect(waiting.name == "Sam")
        #expect(waiting.avatar == .monogram(for: "Sam"))
        #expect(waiting.avatar.photo == nil)
    }

    // MARK: Owing a hello

    @Test
    func `Adding someone from an invite that names a hello mailbox owes them a hello`() throws {
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let (sam, _) = try makeScratchProfileDirectory(identities: identities)
        let store = scratchHelloStore()
        let kiri = ShareIdentity.make()
        let mailbox = try SyncPersonLink.helloMailbox(of: kiri)
        let person = try sam.savePerson(
            personID: kiri.personID, name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: kiri.publicKey.rawRepresentation,
        )
        let plain = PairingCode(identity: kiri, profile: PiruProfile.defaultOwner(name: "Kiri"))
        #expect(!SyncHelloIntake.owe(for: plain, person: person, directory: sam, store: store))
        #expect(store.owed().isEmpty)
        let code = PairingCode(identity: kiri, profile: PiruProfile.defaultOwner(name: "Kiri"), hello: mailbox)
        // A build with no relay shares nothing, and owes nobody a hello.
        let shares = SyncCoordinator.isConfigured
        #expect(SyncHelloIntake.owe(for: code, person: person, directory: sam, store: store) == shares)
        #expect(store.owed().map(\.mailbox) == (shares ? [mailbox] : []))
        #expect(store.owed().map(\.person) == (shares ? [kiri.personID] : []))
    }

    @Test
    func `An invite taken again says hello only at the mailbox the add used`() throws {
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let (sam, _) = try makeScratchProfileDirectory(identities: identities)
        let store = scratchHelloStore()
        let kiri = ShareIdentity.make()
        let mailbox = try SyncPersonLink.helloMailbox(of: kiri)
        let person = try sam.savePerson(
            personID: kiri.personID, name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: kiri.publicKey.rawRepresentation,
        )
        let code = PairingCode(identity: kiri, profile: PiruProfile.defaultOwner(name: "Kiri"), hello: mailbox)
        // Added another way, with no hello sent: a link naming them is answered nowhere.
        #expect(!SyncHelloIntake.oweAgain(for: code, person: person, directory: sam, store: store))
        #expect(store.owed().isEmpty)

        let shares = SyncCoordinator.isConfigured
        #expect(SyncHelloIntake.owe(for: code, person: person, directory: sam, store: store) == shares)
        store.settle(person.id)
        #expect(store.greeted(person.id) == (shares ? mailbox : nil))
        #expect(SyncHelloIntake.oweAgain(for: code, person: person, directory: sam, store: store) == shares)
        store.settle(person.id)

        // Their id and key with a mailbox of someone else's choosing: no hello goes there. The
        // mailbox is recorded by hand, so the comparison is what refuses on a build with no relay too.
        store.greet(person.id, mailbox: mailbox)
        let other = try SyncPersonLink.helloMailbox(of: ShareIdentity.make())
        let crafted = PairingCode(identity: kiri, profile: PiruProfile.defaultOwner(name: "Kiri"), hello: other)
        #expect(store.answers(mailbox, for: person.id))
        #expect(!store.answers(other, for: person.id))
        #expect(!store.answers(nil, for: person.id))
        #expect(!SyncHelloIntake.oweAgain(for: crafted, person: person, directory: sam, store: store))
        #expect(store.owed().isEmpty)
        #expect(store.greeted(person.id) == mailbox)

        // Removed here: nothing is kept for them, and a link naming them is answered nowhere.
        store.forget(person.id)
        #expect(store.greeted(person.id) == nil)
        #expect(!store.answers(mailbox, for: person.id))
    }

    @Test
    func `Only a change this device made asks for a pass`() {
        var gate = SyncLocalChangeGate(revision: 10, announced: 4)
        // In order: a merge from elsewhere moves both totals; three merges behind one coalesced
        // tick; a dose logged here; a dose logged here and a merge behind one tick; merges
        // announced while no tick was read; a tick with nothing moved.
        let steps: [(revision: Int, announced: Int, isLocal: Bool)] = [
            (11, 5, false), (14, 8, false), (15, 8, true), (17, 9, true), (20, 12, false), (20, 12, false),
        ]
        for step in steps {
            let isLocal = gate.takeLocalChange(revision: step.revision, announced: step.announced)
            #expect(isLocal == step.isLocal, "revision \(step.revision), announced \(step.announced)")
        }
    }

    @Test
    func `A switch of journal is no change this device made`() {
        let log = DoseLogService.shared
        var gate = SyncLocalChangeGate(revision: log.revision, announced: SyncLocalChangeGate.announced)
        log.storeSwitched()
        let local1 = gate.takeLocalChange(revision: log.revision, announced: SyncLocalChangeGate.announced)
        #expect(!local1)
        log.changed()
        let local2 = gate.takeLocalChange(revision: log.revision, announced: SyncLocalChangeGate.announced)
        #expect(local2)
    }

    @Test
    func `A person who says hello again is sent the owner's card again`() throws {
        let members = SyncMembershipStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent("hello-members-\(UUID().uuidString)"),
        )
        let sam = UUID(), ely = UUID()
        try members.setCardsSent([sam: Data([1]), ely: Data([2])])
        try members.forgetCardsSent(to: [sam])
        #expect(members.cardsSent() == [ely: Data([2])])
        try members.forgetCardsSent(to: [])
        #expect(members.cardsSent() == [ely: Data([2])])
    }
}
