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

    private func code(named name: String, avatar: ProfileAvatar? = nil, shownTo: UUID? = nil) -> PairingCode {
        PairingCode(
            personID: UUID(), publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation,
            name: name, avatar: avatar ?? .monogram(for: name), shownTo: shownTo,
        )
    }

    /// New links stay on kagerou.glass until most installs read the piruapp.com form.
    @Test
    func `The link is the web page with the code in its fragment`() {
        let url = code.url
        #expect(url.scheme == "https")
        #expect(url.host == "kagerou.glass")
        #expect(url.path == "/piru/pair")
        #expect(url.query == nil)
        #expect(url.fragment?.hasPrefix("v=1&id=") == true)
    }

    @Test
    func `A link reads back as the code that made it`() throws {
        let cat = try #require(ProfileAvatar.emoji("🐱"))
        let original = code(named: "Bo", avatar: cat, shownTo: UUID())
        #expect(PairingCode(url: original.url) == original)
        let plain = code
        #expect(PairingCode(url: plain.url) == plain)
    }

    /// `url` as the same link on piruapp.com.
    private func onPiruApp(_ url: URL) throws -> URL {
        let fragment = try #require(url.fragment(percentEncoded: true))
        return try #require(URL(string: "https://piruapp.com/pair#\(fragment)"))
    }

    @Test
    func `A link on piruapp.com reads as the same code`() throws {
        let original = code(named: "Maíra & 空=1", shownTo: UUID())
        #expect(try PairingCode(url: onPiruApp(original.url)) == original)
    }

    @Test
    func `The piru scheme form from older apps still reads`() throws {
        let original = code(named: "Ely", shownTo: UUID())
        var legacy = try #require(URLComponents(url: original.url, resolvingAgainstBaseURL: false))
        legacy.scheme = "piru"
        legacy.host = "pair"
        legacy.path = ""
        legacy.percentEncodedQuery = legacy.percentEncodedFragment
        legacy.fragment = nil
        #expect(legacy.string?.hasPrefix("piru://pair?v=1") == true)
        #expect(try PairingCode(url: #require(legacy.url)) == original)
    }

    @Test(arguments: ["Ma\u{ED}ra 空", "Ann & Bob", "A#1", "x=y", "Mom 🧑‍🧑‍🧒‍🧒", "a+b %41 ?/"])
    func `Names with spaces, emoji and reserved characters survive the fragment`(name: String) {
        let original = code(named: name)
        #expect(PairingCode(url: original.url)?.name == original.name)
        #expect(PairingCode(url: original.url) == original)
    }

    @Test
    func `A link on another host, path or scheme reads as nothing`() throws {
        let fragment = try #require(code.url.fragment)
        let bad = [
            "https://example.com/piru/pair#\(fragment)",
            "https://kagerou.glass.evil.com/piru/pair#\(fragment)",
            "https://kagerou.glass/piru/log#\(fragment)",
            "https://kagerou.glass/piru/pair/extra#\(fragment)",
            "https://kagerou.glass/pair#\(fragment)",
            "http://kagerou.glass/piru/pair#\(fragment)",
            "https://kagerou.glass/piru/pair?\(fragment)",
            "https://kagerou.glass/piru/pair",
            "https://kagerou.glass/piru/pair#",
            "https://piruapp.com/piru/pair#\(fragment)",
            "https://piruapp.com/log#\(fragment)",
            "https://piruapp.com/pair/extra#\(fragment)",
            "https://piruapp.com.evil.com/pair#\(fragment)",
            "http://piruapp.com/pair#\(fragment)",
            "https://piruapp.com/pair?\(fragment)",
            "https://piruapp.com/pair",
        ]
        for string in bad {
            #expect(try PairingCode(url: #require(URL(string: string))) == nil, "\(string)")
        }
    }

    @Test
    func `The host and path match case-insensitively, with or without a trailing slash`() throws {
        let original = code
        let fragment = try #require(original.url.fragment)
        #expect(try PairingCode(url: #require(URL(string: "https://Kagerou.Glass/piru/pair/#\(fragment)"))) == original)
        #expect(try PairingCode(url: #require(URL(string: "HTTPS://KAGEROU.GLASS/piru/pair#\(fragment)"))) == original)
        #expect(try PairingCode(url: #require(URL(string: "https://kagerou.glass/Piru/Pair/#\(fragment)"))) == original)
        #expect(try PairingCode(url: #require(URL(string: "https://PiruApp.com/Pair/#\(fragment)"))) == original)
    }

    @Test
    func `The QR code holds the piru:// form, which reads back to the same code`() {
        let original = code(named: "Maíra & 空=1", shownTo: UUID())
        let qr = original.appURL
        #expect(qr.scheme == "piru")
        #expect(qr.host == "pair")
        #expect(PairingCode(url: qr) == original)
        #expect(qr.query == original.url.fragment)
    }

    @Test
    func `A link of any form is found in a message`() throws {
        let original = code(named: "Bo", shownTo: UUID())
        let web = original.url
        var legacy = try #require(URLComponents(url: web, resolvingAgainstBaseURL: false))
        legacy.scheme = "piru"
        legacy.host = "pair"
        legacy.path = ""
        legacy.percentEncodedQuery = legacy.percentEncodedFragment
        legacy.fragment = nil
        let old = try #require(legacy.url)
        for link in try [web, onPiruApp(web), old] {
            #expect(PairingCode.link(in: "Pair with me: \(link.absoluteString) thanks") == link)
            #expect(PairingCode.link(in: "<\(link.absoluteString)>") == link)
            #expect(PairingCode.link(in: "\"\(link.absoluteString)\"") == link)
            #expect(PairingCode.link(in: "piru://session/1 https://kagerou.glass/piru \(link.absoluteString)") == link)
        }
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
        let file = try Self.file(#require(Self.png(qr: url.absoluteString)))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await PairingImageReader.link(at: file) == url)
    }

    @Test
    func `A picture of another QR code reads as nothing`() async throws {
        let file = try Self.file(#require(Self.png(qr: "https://kagerou.glass/piru")))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await PairingImageReader.link(at: file) == nil)
    }

    @Test
    func `A picture of a sync join code reads as its link, and never as a pairing link`() async throws {
        let url = SyncJoinCode.random().url
        let file = try Self.file(#require(Self.png(qr: url.absoluteString)))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await PairingImageReader.links(at: file) == [url])
        #expect(await PairingImageReader.link(at: file) == nil)
    }

    @Test
    func `A picture of more pixels than the limit is not read`() async throws {
        let url = code.url
        let file = try Self.file(#require(Self.png(qr: url.absoluteString)))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await PairingImageReader.link(at: file, pixelLimit: 100 * 100) == nil)
        #expect(await PairingImageReader.link(at: file, pixelLimit: 1000 * 1000) == url)
    }

    private static func file(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        try data.write(to: url)
        return url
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

        let second = try phone.directory.addProfile(name: "Second").id
        let toSecond = try code(name: "Bo", shownTo: phone.identities.identity(for: second).personID)
        #expect(phone.reach(toSecond, scanned: true) == .bothWays)
        #expect(phone.reach(toSecond, scanned: false) == .oneWay)
    }

    @Test
    func `A scan of a code already paired records the profile it was shown to`() throws {
        let phone = try Phone()
        let first = phone.directory.activeProfileID
        let second = try phone.directory.addProfile(name: "Second").id
        let shownBack = try code(name: "Ely", shownTo: phone.identities.identity(for: second).personID)

        let linked = try phone.pair(shownBack)
        #expect(linked.pairedAs == first)
        #expect(phone.prompt(shownBack) == .alreadyPaired(linked))
        let scanned = try phone.pair(shownBack, scanned: true)
        #expect(scanned.pairedAs == second)
        #expect(scanned.profile == linked.profile)
    }

    @Test
    func `Pairing again with a new key keeps the name this phone knows`() throws {
        let phone = try Phone()
        let ely = try phone.pair(code(name: "Ely"))
        let devil = try #require(ProfileAvatar.emoji("😈"))
        let newKey = ShareIdentity.make().publicKey.rawRepresentation
        let repaired = try ShareReceiver.pair(
            with: code(id: ely.id, key: newKey, name: "Bo", avatar: devil), replacingKey: true,
            directory: phone.directory, identities: phone.identities,
        )
        #expect(repaired.publicKey == newKey)
        #expect(repaired.profile.name == "Ely")
        #expect(repaired.profile.avatar == ely.profile.avatar)
    }

    @Test
    func `An emoji in another skin tone or presentation is a lookalike`() throws {
        let phone = try Phone()
        let waveAvatar = try #require(ProfileAvatar.emoji("👋"))
        let catAvatar = try #require(ProfileAvatar.emoji("🐱"))
        let wave = try phone.pair(code(name: "Ely", avatar: waveAvatar))
        let cat = try phone.pair(code(name: "Bo", avatar: catAvatar))
        #expect(try phone.prompt(code(name: "Zoe", avatar: #require(ProfileAvatar.emoji("👋🏽")))) == .lookalike(wave))
        #expect(phone.prompt(code(name: "Zoe", avatar: ProfileAvatar(kind: .emoji, text: "🐱\u{FE0F}"))) == .lookalike(cat))
        #expect(try phone.prompt(code(name: "Zoe", avatar: #require(ProfileAvatar.emoji("🐶")))) == .new)
    }

    @Test
    func `Names that look the same to a person are lookalikes`() throws {
        let phone = try Phone()
        let ely = try phone.pair(code(name: "Ely Kagerou"))
        for spoof in ["\u{0415}ly Kagerou", "Ely\u{00A0}Kagerou", "Ely  Kagerou", "E\u{034F}ly Kagerou", "E\u{3164}ly Kagerou", "𝐄ly Kagerou"] {
            #expect(phone.prompt(code(name: spoof)) == .lookalike(ely), "\(spoof.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        #expect(!PairingCode.namesLookAlike("李", "黎"))
        #expect(PairingCode.namesLookAlike("Ρiru", "Piru"))
        #expect(PairingCode.namesLookAlike("Keνin", "Kevin"))
        #expect(PairingCode.namesLookAlike("Lυna", "Luna"))
        #expect(PairingCode.namesLookAlike("ΚΑΤΕ", "Kate"))
        for (spoof, name) in [("Ηυgo", "Hugo"), ("Μυhammad", "Muhammad"), ("Ӏgor", "Igor"), ("Ӏena", "lena")] {
            #expect(PairingCode.namesLookAlike(spoof, name), "\(spoof)")
        }
        #expect(!PairingCode.namesLookAlike("Anna", "Ana"))
    }

    @Test(arguments: [("Тимур", "ТИМУР"), ("Μηνάς", "ΜΗΝΑΣ"), ("Арам", "арам"), ("Νίκος", "νικος")])
    func `A Cyrillic or Greek name matches itself in another case`(name: String, other: String) {
        #expect(PairingCode.namesLookAlike(name, other))
    }

    @Test
    func `A share from someone unpaired is checked like a link`() throws {
        let phone = try Phone()
        let cat = try #require(ProfileAvatar.emoji("🐱"))
        let ely = try phone.pair(code(name: "Ely", avatar: cat))
        let stranger = ShareIdentity.make().publicKey.rawRepresentation
        #expect(ShareReceiver.lookalike(name: "ely", avatar: .monogram(for: "E"), key: stranger, directory: phone.directory) == ely)
        #expect(ShareReceiver.lookalike(name: "Mallory", avatar: cat, key: stranger, directory: phone.directory) == ely)
        #expect(ShareReceiver.lookalike(name: "Mallory", avatar: .monogram(for: "M"), key: stranger, directory: phone.directory) == nil)
    }

    @Test
    func `A paired person's avatar is one emoji or two letters, without a photo`() throws {
        let phone = try Phone()
        let long = ProfileAvatar(kind: .emoji, text: "🐱🐶 and a long caption", photo: "elsewhere.jpg")
        let person = try phone.directory.savePerson(
            personID: UUID(), name: "Ely", avatar: long, publicKey: ShareIdentity.make().publicKey.rawRepresentation,
        )
        #expect(person.profile.avatar == ProfileAvatar(kind: .emoji, text: "🐱"))
        let letters = ProfileAvatar(kind: .monogram, text: "\u{202E}abcdef")
        #expect(PairingCode.cleanAvatar(letters, name: "Ely") == ProfileAvatar(kind: .monogram, text: "AB"))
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
    func `Names keep their emoji and joined letters whole`() {
        for name in ["Ely 🏳️‍🌈", "👩‍💻 Ana", "🏳️‍⚧️", "Mo 🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}", "👋🏽 Kai", "1️⃣ Bo"] {
            #expect(PairingCode.cleanName(name) == name)
        }
        let persian = "\u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}"
        #expect(PairingCode.cleanName(persian) == persian)
        let hindi = "\u{0915}\u{094D}\u{200D}\u{0937}"
        #expect(PairingCode.cleanName(hindi) == hindi)
        #expect(PairingCode.cleanName("🐱\u{202E}\u{200E}Ely") == "🐱Ely")
        #expect(PairingCode.cleanName("\u{200D}Ely\u{200C}") == "Ely")
    }

    @Test
    func `A cleaned name cleans to itself, whatever the cut left at its end`() {
        // The cut falls after a joiner that sat between two letters, and after a space.
        let joined = String(repeating: "a", count: 59) + "a\u{200C}b"
        #expect(joined.count == 61)
        let spaced = String(repeating: "a", count: 59) + " b"
        for name in [joined, spaced, "Ely 🏳️‍🌈", "\u{200D} Ely \u{2066}", String(repeating: "\u{20000}", count: 64)] {
            let cleaned = PairingCode.cleanName(name)
            #expect(PairingCode.cleanName(cleaned) == cleaned)
        }
        #expect(PairingCode.cleanName(joined).unicodeScalars.last != "\u{200C}")
    }

    @Test
    func `Names lose format characters and stay short`() throws {
        #expect(PairingCode.cleanName("E\u{202E}ly\u{200B}") == "Ely")
        #expect(PairingCode.cleanName("\u{200D} Ely \u{2066}") == "Ely")
        #expect(PairingCode.cleanName("\u{3164}\u{115F}\u{FFA0}\u{2800}").isEmpty)
        #expect(PairingCode.cleanName("E\u{3164}l\u{034F}y") == "Ely")
        let stacked = "E" + String(repeating: "\u{0301}", count: 500) + "ly"
        #expect(PairingCode.cleanName(stacked).isEmpty)
        #expect(PairingCode.cleanName(String(repeating: "é", count: 100)).utf8.count <= 120)
        #expect(PairingCode.namesLookAlike("Élý", "ely"))

        let key = ShareIdentity.make().publicKey.rawRepresentation.base64URLEncoded
        let link = try #require(URL(string: "piru://pair?v=1&id=\(UUID().uuidString)&k=\(key)&n=E%E2%80%AEly&m=E"))
        #expect(PairingCode(url: link)?.name == "Ely")
    }
}
