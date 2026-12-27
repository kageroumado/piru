import CoreTransferable
import CryptoKit
import Foundation
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import Piru

/// One phone: its profiles and stores, and its own Keychain.
@MainActor
private struct Phone {
    let directory: ProfileDirectory
    let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())

    init(ownerName: String) throws {
        directory = try makeScratchProfileDirectory().0
        var owner = directory.owner
        owner.name = ownerName
        try directory.update(owner)
    }

    var context: ModelContext {
        directory.activeContainer.mainContext
    }

    func code() throws -> PairingCode {
        try PairingCode(identity: identities.identity(for: directory.activeProfileID), profile: directory.activeProfile)
    }

    func pair(with other: Phone) throws {
        try ShareReceiver.pair(with: other.code(), directory: directory, identities: identities)
    }

    @discardableResult
    func session(at start: Date, doses: [(String, Double, Double)]) throws -> Session {
        let session = Session(startDate: start)
        context.insert(session)
        for (substance, amount, hours) in doses {
            let entry = DoseEntry(substance: substance, amount: amount, unit: "mg", timestamp: start.addingTimeInterval(hours * 3_600))
            context.insert(entry)
            entry.session = session
        }
        session.refreshDoseBounds()
        try context.save()
        return session
    }

    func send(_ session: Session, to people: [PiruPerson]) async throws -> Data {
        let url = try await ShareSender.prepare(session: session, to: people, directory: directory, identities: identities)
        return try Data(contentsOf: url)
    }

    func open(_ data: Data) throws -> ShareReceiver.Opened {
        try ShareReceiver.open(data, directory: directory, identities: identities)
    }
}

@Suite("Profiles — sharing across phones", .serialized)
@MainActor
struct SessionSharingTests {
    private let night = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Envelope

    @Test
    func `Someone added from an invite link is reached, by a phone that has made no invite yet`() throws {
        let kiri = try Phone(ownerName: "Kiri"), sam = try Phone(ownerName: "Sam")
        let invite = try kiri.code()
        #expect(sam.identities.existingIdentity(for: sam.directory.owner.id) == nil)

        try ShareReceiver.pair(with: invite, directory: sam.directory, identities: sam.identities)

        let none = SyncAdoptedPairings(storage: InMemorySecretStorage())
        let peers = SyncLinkedMirror.pairedPeers(directory: sam.directory, identities: sam.identities, adopted: none)
        #expect(peers.map(\.person) == [invite.personID])
        #expect(try peers.first?.outboxMailbox() != nil)
    }

    @Test
    func `Sharing reaches someone paired before the owner had an identity`() throws {
        let kiri = try Phone(ownerName: "Kiri"), sam = try Phone(ownerName: "Sam")
        let code = try sam.code()
        _ = try kiri.directory.savePerson(personID: code.personID, name: code.name, avatar: code.avatar, publicKey: code.publicKey)
        let none = SyncAdoptedPairings(storage: InMemorySecretStorage())
        #expect(SyncLinkedMirror.pairedPeers(directory: kiri.directory, identities: kiri.identities, adopted: none).isEmpty)

        SyncLinkedMirror.mintOwnerIdentityIfPaired(directory: kiri.directory, identities: kiri.identities)

        let peers = SyncLinkedMirror.pairedPeers(directory: kiri.directory, identities: kiri.identities, adopted: none)
        #expect(peers.map(\.person) == [code.personID])
        #expect(try peers.first?.outboxMailbox() != nil)
    }

    @Test
    func `Pairing again with someone filed from another device's pairing mints no identity for it`() throws {
        let kiri = try Phone(ownerName: "Kiri"), bob = try Phone(ownerName: "Bob")
        let code = try bob.code()
        let adopted = UUID()
        _ = try kiri.directory.savePerson(
            personID: code.personID, name: code.name, avatar: code.avatar, publicKey: code.publicKey, pairedAs: adopted,
        )

        let person = try ShareReceiver.pair(with: code, directory: kiri.directory, identities: kiri.identities)

        #expect(person.pairedAs == adopted)
        #expect(kiri.identities.existingIdentity(for: adopted) == nil)
    }

    @Test
    func `A sealed share opens only for the people it names, and only intact`() throws {
        let sender = ShareIdentity.make()
        let bob = ShareIdentity.make()
        let carol = ShareIdentity.make()
        let mallory = ShareIdentity.make()
        let envelope = try ShareEnvelope.seal(
            Data("hello".utf8), from: sender, to: [(bob.personID, bob.publicKey), (carol.personID, carol.publicKey)],
        )
        let decoded = try ShareEnvelope.decode(envelope.encoded())
        #expect(try decoded.open(with: bob) == Data("hello".utf8))
        #expect(try decoded.open(with: carol) == Data("hello".utf8))
        #expect(throws: ShareEnvelope.EnvelopeError.notForYou) { try decoded.open(with: mallory) }

        var body = decoded.body
        body[body.startIndex + 20] ^= 0x01
        let tampered = ShareEnvelope(format: decoded.format, version: decoded.version, sender: decoded.sender, recipients: decoded.recipients, body: body)
        #expect(throws: ShareEnvelope.EnvelopeError.damaged) { try tampered.open(with: bob) }

        // Claiming someone else's key fails the auth-mode seal.
        let forged = ShareEnvelope(
            format: decoded.format, version: decoded.version,
            sender: .init(id: decoded.sender.id, key: mallory.publicKey.rawRepresentation),
            recipients: decoded.recipients, body: decoded.body,
        )
        #expect(throws: ShareEnvelope.EnvelopeError.damaged) { try forged.open(with: bob) }
    }

    @Test
    func `A recipient cannot pass another recipient a body of their own`() throws {
        let alice = ShareIdentity.make()
        let bob = ShareIdentity.make()
        let carol = ShareIdentity.make()
        let envelope = try ShareEnvelope.seal(
            Data("from alice".utf8), from: alice,
            to: [(bob.personID, bob.publicKey), (carol.personID, carol.publicKey)],
        )
        // Bob opens his own key, as any recipient can, and seals a new body under it.
        let header = ShareEnvelope.header(sender: envelope.sender, version: envelope.version)
        let mine = try #require(envelope.recipients.first { $0.id == bob.personID })
        var hpke = try HPKE.Recipient(
            privateKey: bob.privateKey, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: Data("piru-share/1".utf8),
            encapsulatedKey: mine.enc, authenticatedBy: alice.publicKey,
        )
        let contentKey = try SymmetricKey(
            data: hpke.open(mine.sealedKey, authenticating: ShareEnvelope.keyAAD(header: header, body: envelope.body)),
        )
        let compressed = try (Data("from bob".utf8) as NSData).compressed(using: .zlib) as Data
        let body = try ChaChaPoly.seal(compressed, using: contentKey, authenticating: header).combined
        let forged = ShareEnvelope(
            format: envelope.format, version: envelope.version, sender: envelope.sender,
            recipients: envelope.recipients, body: body,
        )
        #expect(throws: ShareEnvelope.EnvelopeError.damaged) { try forged.open(with: carol) }
        #expect(try envelope.open(with: carol) == Data("from alice".utf8))
    }

    @Test
    func `Only a copy in an Inbox folder is deleted after reading`() throws {
        #expect(ShareInbox.isInboxCopy(URL(filePath: "/var/app/Documents/Inbox/Piru Session.pirushare")))
        #expect(ShareInbox.isInboxCopy(URL(filePath: "/var/app/tmp/glass.kagerou.piru-Inbox/a.pirushare")))
        #expect(ShareInbox.isInboxCopy(URL(filePath: "/data/user/0/app/cache/Inbox/1234/Received.pirushare")))
        #expect(!ShareInbox.isInboxCopy(URL(filePath: "/data/user/0/app/cache/Inbox/../files/keychain/key.sealed")))
        #expect(!ShareInbox.isInboxCopy(URL(filePath: "/var/app/Documents/Piru Session.pirushare")))
        #expect(try !ShareInbox.isInboxCopy(#require(URL(string: "https://example.com/Inbox/a.pirushare"))))
    }

    @Test
    func `Anything that isn't a share is refused before opening`() {
        #expect(throws: ShareEnvelope.EnvelopeError.notAShare) { try ShareEnvelope.decode(Data("{}".utf8)) }
        #expect(throws: ShareEnvelope.EnvelopeError.notAShare) { try ShareEnvelope.decode(Data([0xFF, 0x00])) }
    }

    @Test
    func `A body that inflates past the cap is refused`() throws {
        let sender = ShareIdentity.make()
        let bob = ShareIdentity.make()
        let bomb = Data(count: ShareEnvelope.maxBodyBytes + 1)
        let envelope = try ShareEnvelope.seal(bomb, from: sender, to: [(bob.personID, bob.publicKey)])
        #expect(try envelope.encoded().count < 100_000)
        #expect(throws: ShareEnvelope.EnvelopeError.damaged) { try envelope.open(with: bob) }
        #expect(throws: ShareEnvelope.EnvelopeError.damaged) {
            try ShareEnvelope.decode(Data(count: ShareEnvelope.maxFileBytes + 1))
        }
    }

    /// A share sealed on Android by the app's own envelope code (swift-crypto's HPKE over
    /// BoringSSL, the body deflated by zlib) to a test identity, captured from an Android
    /// emulator. The format is frozen across both apps, so this file must open here unchanged.
    @Test
    func `A share sealed on Android opens on an iPhone`() throws {
        let iphone = try ShareIdentity(
            personID: #require(UUID(uuidString: "9F8E7D6C-5B4A-4321-8FED-CBA987654321")),
            privateKey: Curve25519.KeyAgreement.PrivateKey(
                rawRepresentation: #require(Data(base64Encoded: "PhmvctO4zQK+1BanqrIQWTQlIGaezDdMbELoiwdsQc8=")),
            ),
        )
        let envelope = try ShareEnvelope.decode(Data(Self.androidShare.utf8))
        #expect(envelope.sender.id == UUID(uuidString: "0F1E2D3C-4B5A-4978-8695-A4B3C2D1E0F9"))
        let doses = (0 ..< 80).map { index in
            #"{"dose":\#(index),"substance":"2C-B","amount":\#(index * 5),"unit":"mg","note":"Colors up at the kitchen disco."}"#
        }
        #expect(try envelope.open(with: iphone) == Data("[\(doses.joined(separator: ","))]".utf8))
    }

    private static let androidShare = #"""
    {"body":"\/503K7koeh9ch8ngTN2f3t+39CaQkLCiGfuAc5vkkrqSR+mkxOhywAyMqSYdP1gQnvkFjAPP6AuGWYwJrO07sTdaJYYHLbVpfIBAx8YkFcVJEMyGj4nXqp3PM\/siUqGEKefB3jduC7wb22do3kI5PIXtJfJNXGR4umwrHI7FH5XSI00I1JwM6mu7+UY8CLO+qayoXakoUwDw8EN5+Y\/bJeBne+\/i8CDEN7MmIV7kHZZV\/b5YhK35h3GJcCQ4QKEbrvPeh9xOBkW4z+hnZm0T0gq62SzcOU8A4G35Cpd3yipQ2+z+RtawqoATSRSNmG3PwWYnmLUtUigLldI3eDmYnGFE3JNHSnpxrHvxRnuGgsF\/rkLijFRU2zuS0czufDoRQ\/O07V+WAqa5z3k1AF9L2AprfchqSAtNxtfF8wOc1dhGFoHcSXP4W1Ibs9oPqU0RhJykYnpHNTWSPEsDYb3vXh3\/Gw2ca+MN22tPnDMymKX5XrOFbW37xQqdE6lF0IY06k88SBuG5c608by0oM7y8AuI5HmuhMb68J7olvqJ6mq6iviij31us18WKiZAcg8BwF+xouY2kiUahRd4XhhKUhA+cPrPcftFEpg7uSY\/iFDyPKOd0Lv3RlKnV+pVW3KkCbmw6Y8+3sPlcMEyInA0FX7k32XLwAXezR3WfSySfDOm3czrLEvkW3sNWQ==","format":"piru-share","recipients":[{"enc":"19h4NKfYOuldPin+ldd7\/Dd8ObYntPJtyS8f\/t947G4=","id":"9F8E7D6C-5B4A-4321-8FED-CBA987654321","sealedKey":"x5aFjldexLJK\/m35KlAoP+aG0jxbYtXf9jPT6rIqZyFe75XUCw6suOz\/+8Rv1KHv"}],"sender":{"id":"0F1E2D3C-4B5A-4978-8695-A4B3C2D1E0F9","key":"fCcIuj+UAJqBsz1nCZLbq7biNcv7kkLflIhlRRMc53o="},"version":2}
    """#

    // MARK: - Pairing codes

    @Test
    func `A pairing code survives its link and rejects a broken one`() throws {
        let identity = ShareIdentity.make()
        let profile = PiruProfile.defaultOwner(name: "Kiri")
        let code = PairingCode(identity: identity, profile: profile)
        let parsed = try #require(PairingCode(url: code.url))
        #expect(parsed == code)

        let emoji = try PairingCode(personID: identity.personID, publicKey: code.publicKey, name: "Bo", avatar: #require(ProfileAvatar.emoji("🦊")))
        #expect(PairingCode(url: emoji.url)?.avatar.text == "🦊")

        var fields = URLComponents()
        fields.percentEncodedQuery = code.url.fragment
        fields.queryItems = fields.queryItems?.map { $0.name == "k" ? URLQueryItem(name: "k", value: "AAAA") : $0 }
        var components = try #require(URLComponents(url: code.url, resolvingAgainstBaseURL: false))
        components.percentEncodedFragment = fields.percentEncodedQuery
        #expect(try PairingCode(url: #require(components.url)) == nil)
        #expect(try PairingCode(url: #require(URL(string: "piru://journal"))) == nil)
    }

    @Test
    func `A code shown back after a scan completes the pairing both ways`() throws {
        let kiri = try Phone(ownerName: "Kiri")
        let bob = try Phone(ownerName: "Bob")
        let bobID = try bob.identities.identity(for: bob.directory.activeProfileID).personID

        // Kiri scans Bob, then shows her code back to him.
        try kiri.pair(with: bob)
        let shownBack = try PairingCode(
            identity: kiri.identities.identity(for: kiri.directory.activeProfileID),
            profile: kiri.directory.activeProfile,
            shownTo: bobID,
        )
        let scanned = try #require(PairingCode(url: shownBack.url))
        #expect(scanned.shownTo == bobID)
        #expect(ShareReceiver.completesBothWays(scanned, directory: bob.directory, identities: bob.identities))

        // A first scan, or a code shown back to someone else, says nothing.
        #expect(try !ShareReceiver.completesBothWays(kiri.code(), directory: bob.directory, identities: bob.identities))
        let elsewhere = PairingCode(
            personID: scanned.personID, publicKey: scanned.publicKey, name: scanned.name, avatar: scanned.avatar,
            shownTo: UUID(),
        )
        #expect(!ShareReceiver.completesBothWays(elsewhere, directory: bob.directory, identities: bob.identities))
    }

    @Test
    func `A code that gives a paired person a new key needs the explicit re-pair`() throws {
        let kiri = try Phone(ownerName: "Kiri")
        let bob = try Phone(ownerName: "Bob")
        try kiri.pair(with: bob)
        let original = try #require(kiri.directory.people.first).publicKey

        let real = try bob.code()
        let impostor = PairingCode(
            personID: real.personID, publicKey: ShareIdentity.make().publicKey.rawRepresentation,
            name: "Bob", avatar: real.avatar,
        )
        let paired = try #require(kiri.directory.people.first)
        #expect(ShareReceiver.prompt(for: impostor, directory: kiri.directory) == .keyChanged(paired))
        #expect(throws: SessionSharingError.keyChanged(name: "Bob")) {
            try ShareReceiver.pair(with: impostor, directory: kiri.directory, identities: kiri.identities)
        }
        #expect(kiri.directory.people.first?.publicKey == original)

        try ShareReceiver.pair(with: impostor, replacingKey: true, directory: kiri.directory, identities: kiri.identities)
        #expect(kiri.directory.people.first?.publicKey == impostor.publicKey)
    }

    @Test
    func `Scanning your own code pairs nobody`() throws {
        let phone = try Phone(ownerName: "Kiri")
        #expect(throws: SessionSharingError.ownCode) { try ShareReceiver.pair(with: phone.code(), directory: phone.directory, identities: phone.identities) }
        #expect(phone.directory.people.isEmpty)
    }

    // MARK: - Across two phones

    @Test
    func `A shared night lands beside the receiver's session and replaces itself on a re-send`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let kiri = try Phone(ownerName: "Kiri")
        let bob = try Phone(ownerName: "Bob")
        try kiri.pair(with: bob)
        try bob.pair(with: kiri)
        let bobOnKiri = try #require(kiri.directory.people.first)

        let mine = try kiri.session(at: night, doses: [("2C-B", 15, 0), ("2C-B", 5, 1.5)])
        let his = try bob.session(at: night.addingTimeInterval(600), doses: [("LSD", 0.1, 0)])

        let sent = try await kiri.send(mine, to: [bobOnKiri])
        let opened = try bob.open(sent)
        #expect(opened.recipientProfileID == bob.directory.owner.id)
        guard case let .paired(sender) = opened.sender else { Issue.record("Kiri should be paired"); return }
        #expect(sender.profile.name == "Kiri")
        let outcome = try ShareReceiver.accept(opened, directory: bob.directory)
        #expect(outcome.linkedSessionID == his.id)
        let experience = try #require(mine.sharedExperienceID)
        #expect(his.sharedExperienceID == experience)

        let store = SharedExperienceStore(directory: bob.directory) { _ in Int.random(in: 0 ... .max) }
        var participants = await store.participants(for: experience)
        #expect(participants.map(\.id) == [sender.id])
        #expect(participants.first?.snapshot.doses.map(\.amount) == [15, 5])
        // Their doses stay out of the receiver's own journal.
        #expect(try bob.context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)

        // Kiri deletes the redose and sends again: Bob's copy follows.
        let redose = try #require(mine.orderedDoses.last)
        kiri.context.delete(redose)
        try kiri.context.save()
        let resent = try await kiri.send(mine, to: [bobOnKiri])
        try ShareReceiver.accept(bob.open(resent), directory: bob.directory)
        participants = await store.participants(for: experience)
        #expect(participants.first?.snapshot.doses.map(\.amount) == [15])
        let personStore = try #require(bob.directory.container(for: sender.id, writable: false))
        #expect(try personStore.mainContext.fetchCount(FetchDescriptor<Session>()) == 1)
    }

    @Test
    func `A share from someone unpaired pairs them on accept, so the receiver can share back`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let kiri = try Phone(ownerName: "Kiri")
        let bob = try Phone(ownerName: "Bob")
        try kiri.pair(with: bob)
        let mine = try kiri.session(at: night, doses: [("Caffeine", 100, 0)])
        let bobOnKiri = try #require(kiri.directory.people.first)

        let sent = try await kiri.send(mine, to: [bobOnKiri])
        let opened = try bob.open(sent)
        #expect(opened.sender == .new)
        let outcome = try ShareReceiver.accept(opened, directory: bob.directory)
        #expect(outcome.linkedSessionID == nil)
        #expect(bob.directory.people.map(\.profile.name) == ["Kiri"])

        // Bob can now seal to Kiri.
        let his = try bob.session(at: night, doses: [("Caffeine", 200, 0.2)])
        let reply = try await bob.send(his, to: bob.directory.people)
        let back = try kiri.open(reply)
        if case .paired = back.sender {} else { Issue.record("Bob should be paired on Kiri's phone") }
    }

    @Test
    func `A known person with a new key is refused`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let kiri = try Phone(ownerName: "Kiri")
        let bob = try Phone(ownerName: "Bob")
        try kiri.pair(with: bob)
        try bob.pair(with: kiri)
        let mine = try kiri.session(at: night, doses: [("Caffeine", 100, 0)])
        let bobOnKiri = try #require(kiri.directory.people.first)

        // Kiri's phone forgets its identity and mints a new one under the same person id.
        let identity = try kiri.identities.identity(for: kiri.directory.owner.id)
        let replacement = ShareIdentity(personID: identity.personID, privateKey: Curve25519.KeyAgreement.PrivateKey())
        let envelope = try ShareEnvelope.seal(
            Data("x".utf8), from: replacement, to: [(bobOnKiri.id, #require(bobOnKiri.key))],
        )
        #expect(throws: SessionSharingError.keyChanged(name: "Kiri")) { try bob.open(envelope.encoded()) }
        _ = mine
    }

    @Test
    func `A share sealed to someone else doesn't open`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let kiri = try Phone(ownerName: "Kiri")
        let bob = try Phone(ownerName: "Bob")
        let carol = try Phone(ownerName: "Carol")
        try kiri.pair(with: bob)
        let mine = try kiri.session(at: night, doses: [("Caffeine", 100, 0)])
        let data = try await kiri.send(mine, to: kiri.directory.people)
        #expect(throws: SessionSharingError.notForThisDevice) { try carol.open(data) }
    }

    // MARK: - UTType, Transferable & ShareInbox (F189)

    @Test
    func `Piru Share UTType and document registration claim ownership as openable content`() throws {
        let type = UTType.piruShare
        #expect(type.identifier == "glass.kagerou.piru.share")
        #expect(type.preferredFilenameExtension == "pirushare")
        #expect(type.conforms(to: .data))
        // `public.content` is asserted on the bundle's Info.plist below because LaunchServices on
        // a developer Mac may cache an older Piru.app registration for `glass.kagerou.piru.share`.
        #expect(!type.conforms(to: .json))
        #expect(!type.conforms(to: .plainText))

        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["LSSupportsOpeningDocumentsInPlace"] as? Bool == true)

        let docTypes = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        let piruDoc = try #require(docTypes.first {
            ($0["LSItemContentTypes"] as? [String])?.contains("glass.kagerou.piru.share") == true
        })
        #expect(piruDoc["LSHandlerRank"] as? String == "Owner")
        #expect(piruDoc["CFBundleTypeRole"] as? String == "Editor")

        let exported = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let piruExport = try #require(exported.first {
            $0["UTTypeIdentifier"] as? String == "glass.kagerou.piru.share"
        })
        let conforms = try #require(piruExport["UTTypeConformsTo"] as? [String])
        #expect(conforms.contains("public.data"))
        #expect(conforms.contains("public.content"))
        let tags = try #require(piruExport["UTTypeTagSpecification"] as? [String: Any])
        #expect((tags["public.filename-extension"] as? [String])?.contains("pirushare") == true)
        #expect((tags["public.mime-type"] as? [String])?.contains("application/vnd.kagerou.piru-share") == true)
    }

    @Test
    func `ShareSessionFile sanitizes filenames and exports as glass.kagerou.piru.share`() async throws {
        #expect(ShareSender.fileName(for: nil) == "Piru Session.pirushare")
        #expect(ShareSender.fileName(for: "   ") == "Piru Session.pirushare")
        #expect(ShareSender.fileName(for: "Friday / Night: 2C-B") == "Friday - Night- 2C-B.pirushare")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-file-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let payload = Data("{\"format\":\"piru-share\"}".utf8)
        let url = folder.appendingPathComponent("Friday.pirushare")
        try payload.write(to: url)

        let item = ShareSessionFile(url: url, title: "Friday")
        #expect(item.suggestedFileName == "Friday.pirushare")
        #expect(item.previewTitle == "Friday")
        #expect(ShareSessionFile(url: url, title: " ").previewTitle == String(localized: "Piru Session"))
        let exported = try await item.exported(as: .piruShare)
        #expect(exported == payload)
    }

    @Test
    func `ShareInbox opens a .pirushare file directly, avoids duplicate sheets, and replaces at max depth`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let kiri = try Phone(ownerName: "Kiri")
        let bob = try Phone(ownerName: "Bob")
        try kiri.pair(with: bob)
        try bob.pair(with: kiri)
        let bobOnKiri = try #require(kiri.directory.people.first)

        let session = try kiri.session(at: night, doses: [("2C-B", 15, 0)])
        session.title = "Roof night"
        try kiri.context.save()
        let preparedURL = try await ShareSender.prepare(
            session: session, to: [bobOnKiri], directory: kiri.directory, identities: kiri.identities,
        )
        #expect(preparedURL.lastPathComponent == "Roof night.pirushare")

        let inbox = ShareInbox.shared
        let navigator = AppNavigator.shared
        inbox.item = nil
        navigator.dismissAll()
        defer {
            inbox.item = nil
            navigator.dismissAll()
        }

        // Open directly from a non-inbox location (e.g. Files/iCloud Drive in place): file stays intact.
        #expect(inbox.handle(preparedURL, directory: bob.directory, identities: bob.identities))
        #expect(FileManager.default.fileExists(atPath: preparedURL.path))
        guard case let .share(opened) = inbox.item else {
            Issue.record("Expected opened share in inbox, got \(String(describing: inbox.item))")
            return
        }
        #expect(opened.share.side.title == "Roof night")
        #expect(navigator.sheetStack == [.shareInbox])

        // Opening another .pirushare (uppercase extension) while .shareInbox is already presented
        // updates the sheet in place instead of stacking a duplicate .shareInbox.
        let upperURL = preparedURL.deletingLastPathComponent().appendingPathComponent("SECOND.PIRUSHARE")
        try Data(contentsOf: preparedURL).write(to: upperURL)
        #expect(inbox.handle(upperURL, directory: bob.directory, identities: bob.identities))
        #expect(navigator.sheetStack == [.shareInbox])

        // Opening a share when the modal stack is full replaces the top sheet rather than dropping it.
        navigator.dismissAll()
        navigator.present(.settings)
        navigator.present(.help)
        navigator.present(.profiles)
        #expect(navigator.sheetStack.count == AppNavigator.maxSheetDepth)
        #expect(inbox.handle(preparedURL, directory: bob.directory, identities: bob.identities))
        #expect(navigator.sheetStack.count == AppNavigator.maxSheetDepth)
        #expect(navigator.sheetStack.last == .shareInbox)
    }

    @Test
    func `ShareInbox rejects non-share URLs, caps file size, and deletes only Inbox copies`() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("share-inbox-\(UUID().uuidString)", isDirectory: true)
        let inboxDir = root.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let txt = root.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: txt)
        #expect(!ShareInbox.isShareFile(txt))
        #expect(try !ShareInbox.isShareFile(#require(URL(string: "https://example.com/test.pirushare"))))

        let inboxFile = inboxDir.appendingPathComponent("incoming.pirushare")
        try Data("payload".utf8).write(to: inboxFile)
        #expect(ShareInbox.read(inboxFile) == Data("payload".utf8))
        #expect(!FileManager.default.fileExists(atPath: inboxFile.path))

        let inPlaceFile = root.appendingPathComponent("in-place.pirushare")
        try Data("payload".utf8).write(to: inPlaceFile)
        #expect(ShareInbox.read(inPlaceFile) == Data("payload".utf8))
        #expect(FileManager.default.fileExists(atPath: inPlaceFile.path))

        let oversized = root.appendingPathComponent("too-big.pirushare")
        try Data(count: ShareEnvelope.maxFileBytes + 1).write(to: oversized)
        #expect(ShareInbox.read(oversized) == nil)
    }
}
