import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Piru

/// A solid PNG of `width` × `height` pixels.
private func png(width: Int, height: Int) throws -> Data {
    try solid(width: width, height: height, as: .png)
}

/// A solid image of `width` × `height` pixels in `type`: a TIFF is stored uncompressed, 4 bytes a
/// pixel.
private func solid(width: Int, height: Int, as type: UTType) throws -> Data {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue,
    ))
    context.setFillColor(red: 0.8, green: 0.2, blue: 0.4, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    let uncompressed = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]] as CFDictionary
    CGImageDestinationAddImage(destination, image, type == .tiff ? uncompressed : nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

/// The long side of the image in `data`, in pixels.
private func longSide(_ data: Data) throws -> Int {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
    let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)
    return max(width, height)
}

/// Sam's phone, with a photo, and Kiri's phone, which has Sam filed as a paired person.
@MainActor
private struct Pair {
    let sam: ProfileDirectory
    let samFolder: URL
    let samIdentity = ShareIdentity.make()
    let kiri: ProfileDirectory
    let kiriFolder: URL

    init(samPhoto: Data? = nil) throws {
        let samPhone = try makeScratchProfileDirectory()
        let kiriPhone = try makeScratchProfileDirectory()
        sam = samPhone.0
        samFolder = samPhone.1
        kiri = kiriPhone.0
        kiriFolder = kiriPhone.1
        var owner = sam.owner
        owner.name = "Sam"
        owner.avatar = .monogram(for: "Sam")
        if let samPhoto {
            owner.avatar = try owner.avatar.withPhoto(ProfilePhotoStore.write(samPhoto, fileExtension: "png", in: samFolder))
        }
        try sam.update(owner)
        try kiri.savePerson(
            personID: samIdentity.personID, name: "Sam", avatar: .monogram(for: "Sam"),
            publicKey: samIdentity.publicKey.rawRepresentation,
        )
    }

    var samKey: Data {
        samIdentity.publicKey.rawRepresentation
    }

    var samOnKiri: PiruPerson? {
        kiri.person(id: samIdentity.personID)
    }

    /// Kiri's phone takes `card` from Sam's pairing key, its photo checked first.
    @discardableResult
    func take(_ card: SyncPersonCard, key: Data? = nil) async throws -> ProfileDirectory.CardOutcome {
        let photo = await SyncPersonCard.received(card.photo)
        return try kiri.take(card, photo: photo, from: samIdentity.personID, key: key ?? samKey)
    }

    func photoFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: ProfilePhotoStore.folder(in: kiriFolder).path)) ?? []
    }
}

@Suite("Sync linked people: profile cards", .serialized)
@MainActor
struct SyncPersonCardTests {
    @Test
    func `A card opens only for its recipient, from the person paired with`() throws {
        let sam = ShareIdentity.make(), kiri = ShareIdentity.make(), mallory = ShareIdentity.make()
        let card = try SyncPersonCard(name: "Sam", avatarKind: .emoji, avatarText: "🐱", photo: png(width: 64, height: 64))
        let blob = try SyncPersonLink.seal(.card(card), from: sam, to: kiri.personID, key: kiri.publicKey)
        #expect(SyncSealedEnvelope.bucket(for: blob.count) == blob.count)
        let opened = try SyncPersonLink.open(blob, with: kiri, from: sam.personID, key: sam.publicKey.rawRepresentation)
        #expect(opened == .card(card))
        let forged = try SyncPersonLink.seal(.card(card), from: mallory, to: kiri.personID, key: kiri.publicKey)
        #expect(throws: SyncPersonLink.LinkError.wrongSender) {
            try SyncPersonLink.open(forged, with: kiri, from: sam.personID, key: sam.publicKey.rawRepresentation)
        }
    }

    @Test
    func `A card with the largest photo fits the relay's 256 KiB bucket`() throws {
        let sam = ShareIdentity.make(), kiri = ShareIdentity.make()
        var noise = SystemRandomNumberGenerator()
        let photo = Data((0 ..< SyncPersonCard.maxPhotoBytes).map { _ in UInt8.random(in: 0 ... 255, using: &noise) })
        let card = SyncPersonCard(name: String(repeating: "S", count: 60), avatarKind: .monogram, avatarText: "SA", photo: photo)
        let blob = try SyncPersonLink.seal(.card(card), from: sam, to: kiri.personID, key: kiri.publicKey)
        #expect(blob.count <= 256 * 1024)
    }

    @Test
    func `A card round trip carries the name, the avatar and the photo, and keeps the color`() async throws {
        let photo = try png(width: 128, height: 128)
        let pair = try Pair(samPhoto: photo)
        let color = try #require(pair.samOnKiri).profile.color
        let card = try #require(pair.sam.ownerCard())
        #expect(card.name == "Sam")
        #expect(card.photo == photo)

        #expect(try await pair.take(card) == .taken)
        let sam = try #require(pair.samOnKiri)
        #expect(sam.profile.name == "Sam")
        #expect(sam.profile.avatar.text == "S")
        #expect(sam.profile.color == color)
        let file = try #require(sam.profile.avatar.photo)
        #expect(ProfilePhotoStore.data(named: file, in: pair.kiriFolder) == photo)
        #expect(try await pair.take(card) == .unchanged)
        #expect(pair.samOnKiri?.profile.avatar.photo == file)
    }

    @Test
    func `A card from another key changes nothing, and one for nobody filed waits`() async throws {
        let pair = try Pair()
        let card = SyncPersonCard(name: "Mallory", avatarKind: .monogram, avatarText: "M", photo: nil)
        let before = pair.samOnKiri
        #expect(try await pair.take(card, key: ShareIdentity.make().publicKey.rawRepresentation) == .wrongKey)
        #expect(pair.samOnKiri == before)
        #expect(try pair.kiri.take(card, photo: .absent, from: UUID(), key: pair.samKey) == .notFiled)
    }

    @Test
    func `A card is owed once, and again when it changes or the pairing key does`() throws {
        let sam = ShareIdentity.make(), kiri = ShareIdentity.make()
        let peer = SyncPairedPeer(person: kiri.personID, key: kiri.publicKey.rawRepresentation, name: "Kiri", identity: sam)
        let card = SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: nil)
        let members = SyncMembershipStore(
            stateDirectory: FileManager.default.temporaryDirectory.appending(path: "cards-\(UUID().uuidString)"),
        )
        let owed = card.owed(to: [peer], sent: members.cardsSent())
        #expect(owed.map(\.peer.person) == [kiri.personID])
        #expect(owed.first?.card.heard == Data())
        try members.setCardsSent([kiri.personID: #require(owed.first).card.digest(to: peer.key)])
        #expect(card.owed(to: [peer], sent: members.cardsSent()).isEmpty)

        let renamed = SyncPersonCard(name: "Sam R", avatarKind: .monogram, avatarText: "S", photo: nil)
        #expect(renamed.owed(to: [peer], sent: members.cardsSent()).map(\.peer.person) == [kiri.personID])
        let repaired = SyncPairedPeer(
            person: kiri.personID, key: ShareIdentity.make().publicKey.rawRepresentation, name: "Kiri", identity: sam,
        )
        #expect(card.owed(to: [repaired], sent: members.cardsSent()).count == 1)
    }

    @Test
    func `A card their cards say they do not hold is sent again, a few times at most`() throws {
        let sam = ShareIdentity.make(), kiri = ShareIdentity.make()
        let peer = SyncPairedPeer(person: kiri.personID, key: kiri.publicKey.rawRepresentation, name: "Kiri", identity: sam)
        let card = SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: nil)
        let theirs = SyncPersonCard(name: "Kiri", avatarKind: .monogram, avatarText: "K", photo: nil)
        let hour: Int64 = 3600 * 1000
        let first = try #require(card.owed(to: [peer], sent: [:]).first)
        let sent = [kiri.personID: first.card.digest(to: peer.key)]
        var exchange = SyncCardExchange()
        exchange.sent(at: 0, again: first.again)

        // A build whose cards never say counts the card held once the relay took it.
        _ = exchange.heard(theirs, taken: true, at: hour)
        exchange.took = nil
        #expect(card.owed(to: [peer], sent: sent, exchanges: [kiri.personID: exchange], now: 2 * hour).isEmpty)

        // Their card arrives after the owner's went out, holding none of it: sent again at once.
        _ = exchange.heard(theirs.hearing(Data()), taken: false, at: hour)
        let again = card.owed(to: [peer], sent: sent, exchanges: [kiri.personID: exchange], now: 2 * hour)
        #expect(again.map(\.again) == [true])
        exchange.sent(at: 2 * hour, again: true)
        #expect(card.owed(to: [peer], sent: sent, exchanges: [kiri.personID: exchange], now: 3 * hour).isEmpty)

        // Unheard of for a day, it goes once more, and no more after that.
        #expect(card.owed(to: [peer], sent: sent, exchanges: [kiri.personID: exchange], now: 23 * hour).count == 1)
        exchange.sent(at: 23 * hour, again: true)
        #expect(exchange.sends == SyncCardExchange.maxSends)
        #expect(card.owed(to: [peer], sent: sent, exchanges: [kiri.personID: exchange], now: 100 * hour).isEmpty)

        // Their card that says they hold it ends the resends; one from a device of theirs that
        // holds none leaves that as it was.
        var held = SyncCardExchange()
        held.sent(at: 0, again: false)
        _ = held.heard(theirs.hearing(card.content), taken: false, at: hour)
        _ = held.heard(theirs.hearing(Data()), taken: false, at: 2 * hour)
        #expect(held.held == card.content)
        #expect(!held.isOwedAgain(card.content, now: 100 * hour))
    }

    @Test
    func `A card taken is named in the owner's next card to them, which is owed for it`() throws {
        let sam = ShareIdentity.make(), kiri = ShareIdentity.make()
        let peer = SyncPairedPeer(person: kiri.personID, key: kiri.publicKey.rawRepresentation, name: "Kiri", identity: sam)
        let card = SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: nil)
        let first = try #require(card.owed(to: [peer], sent: [:]).first)
        let sent = [kiri.personID: first.card.digest(to: peer.key)]

        let theirs = SyncPersonCard(name: "Kiri", avatarKind: .emoji, avatarText: "🐱", photo: nil).hearing(Data([7]))
        var exchange = SyncCardExchange()
        let untaken = exchange.heard(theirs, taken: false, at: 1)
        #expect(!untaken)
        #expect(card.owed(to: [peer], sent: sent, exchanges: [kiri.personID: exchange]).isEmpty)
        let taken = exchange.heard(theirs, taken: true, at: 2)
        #expect(taken)
        let takenAgain = exchange.heard(theirs, taken: true, at: 3)
        #expect(!takenAgain)
        #expect(theirs.content == theirs.hearing(Data()).content)

        let owed = card.owed(to: [peer], sent: sent, exchanges: [kiri.personID: exchange])
        #expect(owed.map(\.again) == [false])
        #expect(owed.first?.card.heard == theirs.content)
    }

    @Test
    func `A card naming what it holds opens on a build that does not know the field, and one without it opens here`() throws {
        struct EarlierCard: Decodable, Equatable {
            let name: String
            let avatarKind: ProfileAvatar.Kind
            let avatarText: String
            let photo: Data?
        }
        let card = SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: Data([1, 2])).hearing(Data([9]))
        let earlier = try JSONDecoder().decode(EarlierCard.self, from: JSONEncoder().encode(card))
        #expect(earlier == EarlierCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: Data([1, 2])))

        let plain = Data(#"{"name":"Sam","avatarKind":"monogram","avatarText":"S"}"#.utf8)
        let decoded = try JSONDecoder().decode(SyncPersonCard.self, from: plain)
        #expect(decoded.heard == nil)
        #expect(try JSONEncoder().encode(SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: nil))
            .range(of: Data("heard".utf8)) == nil)
    }

    @Test
    func `A photo over the cap, bytes that are no image, or too many pixels are refused, and the photo stays`() async throws {
        let photo = try png(width: 64, height: 64)
        let pair = try Pair(samPhoto: photo)
        try await pair.take(#require(pair.sam.ownerCard()))
        let file = try #require(pair.samOnKiri?.profile.avatar.photo)

        #expect(await SyncPersonCard.received(photo, maxBytes: photo.count - 1) == .refused)
        #expect(await SyncPersonCard.received(Data("not a photo".utf8)) == .refused)
        #expect(await SyncPersonCard.received(photo, maxSide: 32) == .refused)
        #expect(await SyncPersonCard.received(Data(count: SyncPersonCard.maxPhotoBytes + 1)) == .refused)

        let card = SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: Data("not a photo".utf8))
        #expect(try await pair.take(card) == .unchanged)
        #expect(pair.samOnKiri?.profile.avatar.photo == file)
        #expect(ProfilePhotoStore.data(named: file, in: pair.kiriFolder) == photo)
    }

    @Test
    func `A photo larger than the saved size is re-encoded at it`() async throws {
        guard case let .file(data, _) = try await SyncPersonCard.received(png(width: 640, height: 480)) else {
            Issue.record("not taken")
            return
        }
        #expect(try longSide(data) == ProfilePhotoImporter.savedSide)
    }

    @Test
    func `An owner's photo over the cap goes re-encoded at the saved size, and a small one as it is`() async throws {
        let large = try solid(width: 600, height: 400, as: .tiff)
        #expect(large.count > SyncPersonCard.maxPhotoBytes)
        let pair = try Pair(samPhoto: large)
        let card = try #require(pair.sam.ownerCard())
        let fitted = await card.fitted()
        let photo = try #require(fitted.photo)
        #expect(photo.count <= SyncPersonCard.maxPhotoBytes)
        #expect(try longSide(photo) == ProfilePhotoImporter.savedSide)
        #expect(await card.fitted() == fitted)

        #expect(try await pair.take(fitted) == .taken)
        #expect(pair.samOnKiri?.profile.avatar.photo != nil)

        let small = try SyncPersonCard(name: "Sam", avatarKind: .monogram, avatarText: "S", photo: png(width: 64, height: 64))
        #expect(await small.fitted() == small)
    }

    @Test
    func `A card that arrives while a picked photo waits for Save leaves its file`() async throws {
        let pair = try Pair(samPhoto: png(width: 64, height: 64))
        let picked = try png(width: 32, height: 32)
        let name = try pair.kiri.writePickedPhoto(picked, fileExtension: "png")
        #expect(try await pair.take(#require(pair.sam.ownerCard())) == .taken)
        #expect(ProfilePhotoStore.data(named: name, in: pair.kiriFolder) == picked)

        var owner = pair.kiri.owner
        owner.avatar = owner.avatar.withPhoto(name)
        try pair.kiri.update(owner)
        #expect(pair.kiri.ownerCard()?.photo == picked)
    }

    @Test
    func `A card without a photo clears it and sweeps the file`() async throws {
        let pair = try Pair(samPhoto: png(width: 64, height: 64))
        try await pair.take(#require(pair.sam.ownerCard()))
        let file = try #require(pair.samOnKiri?.profile.avatar.photo)
        #expect(pair.photoFiles() == [file])

        let card = SyncPersonCard(name: "Sam", avatarKind: .emoji, avatarText: "🐱", photo: nil)
        #expect(try await pair.take(card) == .taken)
        #expect(pair.samOnKiri?.profile.avatar == ProfileAvatar(kind: .emoji, text: "🐱"))
        #expect(pair.photoFiles().isEmpty)
    }

    @Test
    func `A name given here survives a card, and pairing again keeps the photo`() async throws {
        let pair = try Pair(samPhoto: png(width: 64, height: 64))
        try pair.kiri.setLocalName("Bestie", forPerson: pair.samIdentity.personID)
        try await pair.take(SyncPersonCard(
            name: "Sam R", avatarKind: .monogram, avatarText: "SR", photo: pair.sam.ownerCard()?.photo,
        ))
        let sam = try #require(pair.samOnKiri)
        #expect(sam.profile.name == "Bestie")
        #expect(sam.theirName == "Sam R")
        let file = try #require(sam.profile.avatar.photo)

        try pair.kiri.savePerson(
            personID: pair.samIdentity.personID, name: "Sam R", avatar: .monogram(for: "Sam R"), publicKey: pair.samKey,
        )
        #expect(pair.samOnKiri?.profile.avatar.photo == file)
        #expect(pair.photoFiles() == [file])
    }

    @Test
    func `A card that renames a person to a name another person shows under keeps their name`() async throws {
        let pair = try Pair()
        let alex = ShareIdentity.make()
        try pair.kiri.savePerson(
            personID: alex.personID, name: "Alex", avatar: .monogram(for: "Alex"), publicKey: alex.publicKey.rawRepresentation,
        )
        let card = SyncPersonCard(name: "Alex", avatarKind: .emoji, avatarText: "🦊", photo: nil)
        #expect(try await pair.take(card) == .taken)
        #expect(pair.samOnKiri?.profile.name == "Sam")
        #expect(pair.samOnKiri?.profile.avatar.text == "🦊")
        let renamed = SyncPersonCard(name: "Samantha", avatarKind: .emoji, avatarText: "🦊", photo: nil)
        #expect(try await pair.take(renamed) == .taken)
        #expect(pair.samOnKiri?.profile.name == "Samantha")
    }

    @Test
    func `A card that renames a person to the name of a profile on this device keeps their name`() async throws {
        let pair = try Pair()
        let local = try pair.kiri.addProfile(name: "Robin")
        // Each card brings a new avatar, so it is taken while the name stays.
        for (name, emoji) in [(pair.kiri.owner.name, "🦊"), (local.name, "🐻")] {
            let card = SyncPersonCard(name: name, avatarKind: .emoji, avatarText: emoji, photo: nil)
            #expect(try await pair.take(card) == .taken)
            #expect(pair.samOnKiri?.profile.name == "Sam")
            #expect(pair.samOnKiri?.profile.avatar.text == emoji)
        }
    }
}
