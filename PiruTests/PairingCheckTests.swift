import CoreImage
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Piru

@Suite("Pairing check code")
struct PairingCheckTests {
    private let alice = PairingCheck.Party(
        key: Data(repeating: 0x01, count: 32), id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
    )
    private let bob = PairingCheck.Party(
        key: Data(repeating: 0x02, count: 32), id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!,
    )

    @Test
    func `Both phones show the same code, whichever key is their own`() {
        #expect(PairingCheck.code(alice, bob) == PairingCheck.code(bob, alice))
    }

    @Test
    func `The code is twelve groups of five digits`() {
        let code = PairingCheck.code(alice, bob)
        #expect(code.count == 12)
        for group in code {
            #expect(group.wholeMatch(of: /\d{5}/) != nil)
        }
    }

    @Test
    func `A swapped key changes its half and leaves the other`() {
        let mallory = PairingCheck.Party(key: Data(repeating: 0x03, count: 32), id: bob.id)
        let swapped = PairingCheck.code(alice, mallory)
        let halves = [Array(swapped.prefix(6)), Array(swapped.suffix(6))]
        #expect(swapped != PairingCheck.code(alice, bob))
        #expect(halves.contains(PairingCheck.fingerprint(alice)))
        #expect(!halves.contains(PairingCheck.fingerprint(bob)))
    }

    @Test
    func `The person id is part of the fingerprint`() {
        let renamed = PairingCheck.Party(key: alice.key, id: bob.id)
        #expect(PairingCheck.fingerprint(renamed) != PairingCheck.fingerprint(alice))
    }

    @Test
    func `Real keys give distinct fingerprints`() {
        let parties = (0 ..< 20).map { _ in
            PairingCheck.Party(key: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation, id: UUID())
        }
        #expect(Set(parties.map { PairingCheck.fingerprint($0).joined() }).count == parties.count)
    }

    /// Pinned, from an independent Python reading of the derivation (SHA-512
    /// of version 0, key and id bytes, then 5,200 rounds over hash and key): a
    /// phone on another build or platform has to show the same code.
    @Test
    func `The fingerprint is stable`() {
        #expect(PairingCheck.fingerprint(alice) == ["31610", "38132", "71187", "71755", "45765", "18520"])
        #expect(PairingCheck.fingerprint(bob) == ["23501", "99856", "20079", "67607", "22347", "33779"])
        #expect(PairingCheck.code(alice, bob) == [
            "23501", "99856", "20079", "67607", "22347", "33779",
            "31610", "38132", "71187", "71755", "45765", "18520",
        ])
    }

    /// A phone with two profiles checks with the key of the profile the other
    /// person holds, whichever profile is active.
    @Test @MainActor
    func `The check uses the profile that paired`() throws {
        let directory = try makeScratchProfileDirectory().0
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
        let first = directory.activeProfileID
        let second = try directory.addProfile(name: "Second").id
        let shown = try identities.identity(for: second)
        func code(for other: ShareIdentity, name: String, shownTo: UUID?) -> PairingCode {
            PairingCode(
                personID: other.personID, publicKey: other.publicKey.rawRepresentation, name: name,
                avatar: .monogram(for: name), shownTo: shownTo,
            )
        }

        let bo = try ShareReceiver.pair(
            with: code(for: .make(), name: "Bo", shownTo: shown.personID), scanned: true, directory: directory,
            identities: identities,
        )
        #expect(directory.activeProfileID == first)
        #expect(bo.pairedAs == second)

        let cy = try ShareReceiver.pair(with: code(for: .make(), name: "Cy", shownTo: nil), directory: directory, identities: identities)
        #expect(cy.pairedAs == first)

        let rescanned = try directory.savePerson(personID: bo.id, name: "Bo", avatar: .monogram(for: "Bo"), publicKey: bo.publicKey)
        #expect(rescanned.pairedAs == second)
    }
}

@Suite("Pairing from a link or a photo")
struct PairingImportTests {
    private var code: PairingCode {
        PairingCode(
            personID: UUID(), publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation,
            name: "Bo", avatar: .monogram(for: "Bo"),
        )
    }

    @Test
    func `A pairing link is found inside a message`() {
        let url = code.url
        #expect(PairingCode.link(in: url.absoluteString) == url)
        #expect(PairingCode.link(in: "Here's mine:\n\(url.absoluteString) see you") == url)
        #expect(PairingCode.link(in: "<\(url.absoluteString)>") == url)
    }

    @Test
    func `Text without a pairing link finds nothing`() {
        #expect(PairingCode.link(in: "piru://session/123 and https://kagerou.glass/piru") == nil)
        #expect(PairingCode.link(in: "") == nil)
    }

    @Test
    func `A picture of a code reads as its link`() async throws {
        let url = code.url
        let data = try #require(Self.png(qr: url.absoluteString))
        #expect(await PairingImageReader.link(in: data) == url)
    }

    @Test
    func `A picture of another QR code reads as nothing`() async throws {
        let data = try #require(Self.png(qr: "https://kagerou.glass/piru"))
        #expect(await PairingImageReader.link(in: data) == nil)
    }

    /// A QR code for `text` drawn eight pixels a module with a white margin,
    /// as a screenshot of the pairing screen holds it.
    private static func png(qr text: String) -> Data? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let scaled = code.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let margin = scaled.extent.insetBy(dx: -64, dy: -64)
        let image = scaled.composited(over: CIImage(color: .white).cropped(to: margin))
        guard let cgImage = CIContext().createCGImage(image, from: margin) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

@Suite("Pairing from a link anyone could have written")
@MainActor
struct PairingLinkTrustTests {
    private struct Phone {
        let directory: ProfileDirectory
        let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())

        init() throws {
            directory = try makeScratchProfileDirectory().0
        }

        func ownID() throws -> UUID {
            try identities.identity(for: directory.activeProfileID).personID
        }

        @discardableResult
        func pair(_ code: PairingCode, scanned: Bool = false) throws -> PiruPerson {
            try ShareReceiver.pair(with: code, scanned: scanned, directory: directory, identities: identities)
        }

        func prompt(_ code: PairingCode) -> ShareReceiver.Prompt {
            ShareReceiver.prompt(for: code, directory: directory)
        }

        func reach(_ code: PairingCode, scanned: Bool) -> ShareReceiver.Reach {
            ShareReceiver.reach(of: code, scanned: scanned, directory: directory, identities: identities)
        }
    }

    private func code(
        id: UUID = UUID(), key: Data = ShareIdentity.make().publicKey.rawRepresentation, name: String,
        avatar: ProfileAvatar? = nil, shownTo: UUID? = nil,
    ) -> PairingCode {
        PairingCode(personID: id, publicKey: key, name: name, avatar: avatar ?? .monogram(for: name), shownTo: shownTo)
    }

    @Test
    func `A link that looks like someone already paired is a lookalike`() throws {
        let phone = try Phone()
        let cat = try #require(ProfileAvatar.emoji("🐱"))
        let ely = try phone.pair(code(name: "Ely", avatar: cat))

        #expect(phone.prompt(code(name: "Zoe")) == .new)
        #expect(phone.prompt(code(name: "ÉLY")) == .lookalike(ely))
        #expect(phone.prompt(code(name: "Zoe", avatar: cat)) == .lookalike(ely))
        #expect(phone.prompt(code(key: ely.publicKey, name: "Zoe")) == .lookalike(ely))
        #expect(phone.prompt(code(id: ely.id, name: "Ely")) == .keyChanged(ely))
        #expect(phone.prompt(code(id: ely.id, key: ely.publicKey, name: "Mallory")) == .alreadyPaired(ely))
    }

    @Test
    func `Pairing again with the same key changes nothing`() throws {
        let phone = try Phone()
        let ely = try phone.pair(code(name: "Ely"))
        let devil = try #require(ProfileAvatar.emoji("😈"))
        let again = try phone.pair(code(id: ely.id, key: ely.publicKey, name: "Mallory", avatar: devil))
        #expect(again == ely)
        #expect(phone.directory.people == [ely])
    }

    @Test
    func `Only a camera scan is believed when a code says it was shown back`() throws {
        let phone = try Phone()
        let shownBack = try code(name: "Ely", shownTo: phone.ownID())
        #expect(phone.reach(shownBack, scanned: true) == .bothWays)
        #expect(phone.reach(shownBack, scanned: false) == .claimedBothWays)
        #expect(phone.reach(code(name: "Ely"), scanned: true) == .oneWay)
    }

    @Test
    func `A link's shown-to names no profile`() throws {
        let phone = try Phone()
        let first = phone.directory.activeProfileID
        let second = try phone.directory.addProfile(name: "Second").id
        let secondID = try phone.identities.identity(for: second).personID

        let linked = try phone.pair(code(name: "Ely", shownTo: secondID))
        #expect(linked.pairedAs == first)
        let scanned = try phone.pair(code(name: "Bo", shownTo: secondID), scanned: true)
        #expect(scanned.pairedAs == second)
    }

    @Test
    func `A check code waits for a share when the paired profile is unknown`() {
        let one = UUID()
        let two = UUID()
        var person = PiruPerson.new(
            personID: UUID(), name: "Ely", avatar: .monogram(for: "Ely"), color: .allCases[0], publicKey: Data(count: 32),
        )
        #expect(PairingCheckSection.profile(for: person, among: [one], active: one) == one)
        #expect(PairingCheckSection.profile(for: person, among: [one, two], active: one) == nil)
        person.pairedAs = two
        #expect(PairingCheckSection.profile(for: person, among: [one, two], active: one) == two)
        #expect(PairingCheckSection.profile(for: person, among: [one], active: one) == nil)
    }

    @Test
    func `Names lose format characters and stay short`() throws {
        #expect(PairingCode.cleanName("E\u{202E}ly\u{200B}") == "Ely")
        #expect(PairingCode.cleanName("\u{200D} Ely \u{2066}") == "Ely")
        let stacked = "E" + String(repeating: "\u{0301}", count: 500) + "ly"
        #expect(PairingCode.cleanName(stacked).isEmpty)
        #expect(PairingCode.cleanName(String(repeating: "é", count: 100)).utf8.count <= 120)
        #expect(PairingCode.foldedName("Élý") == PairingCode.foldedName("ely"))

        let key = ShareIdentity.make().publicKey.rawRepresentation.base64URLEncoded
        let link = try #require(URL(string: "piru://pair?v=1&id=\(UUID().uuidString)&k=\(key)&n=E%E2%80%AEly&m=E"))
        #expect(PairingCode(url: link)?.name == "Ely")
    }
}
