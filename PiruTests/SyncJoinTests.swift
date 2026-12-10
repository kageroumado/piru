import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

/// The relay's join slots in memory: numbered from 1, at most two senders and eight messages,
/// and gone once spent. Each device reaches it through a ``FakeRendezvous`` naming its mailbox.
private actor FakeSlots {
    private var slots: [String: [SyncJoinSlotMessage]] = [:]
    private(set) var spent: Set<String> = []

    enum SlotError: Error {
        case closed
    }

    func post(_ body: Data, to slot: String, from mailbox: String) throws {
        guard !spent.contains(slot) else { throw SlotError.closed }
        var messages = slots[slot, default: []]
        let senders = Set(messages.map(\.from))
        guard messages.count < 8, senders.count < 2 || senders.contains(mailbox) else { throw SlotError.closed }
        messages.append(SyncJoinSlotMessage(number: messages.count + 1, from: mailbox, body: body))
        slots[slot] = messages
    }

    func messages(in slot: String, after: Int) throws -> [SyncJoinSlotMessage] {
        guard !spent.contains(slot) else { throw SlotError.closed }
        return slots[slot, default: []].filter { $0.number > after }
    }

    func spend(_ slot: String) {
        spent.insert(slot)
    }
}

private struct FakeRendezvous: SyncJoinRendezvous {
    let slots: FakeSlots
    let mailbox: String

    func post(_ body: Data, to slot: String) async throws {
        try await slots.post(body, to: slot, from: mailbox)
    }

    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage] {
        let deadline = ContinuousClock.now + .seconds(wait)
        repeat {
            let found = try await slots.messages(in: slot, after: after)
            if !found.isEmpty { return found }
            try await Task.sleep(for: .milliseconds(2))
        } while ContinuousClock.now < deadline
        return []
    }

    func spend(_ slot: String) async throws {
        await slots.spend(slot)
    }
}

private func identity() -> SyncIdentity {
    SyncIdentity(
        device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
    )
}

private func party(_ identity: SyncIdentity, _ name: String) -> SyncJoinParty {
    SyncJoinParty(identity, name: name, platform: "iOS")
}

private struct Vectors: Decodable {
    struct Code: Decodable {
        let text: String
        let number: Int
        let words: [Int]
        let slot: String
    }

    struct Check: Decodable {
        let oldSigningKey: String
        let oldAgreementKey: String
        let newSigningKey: String
        let newAgreementKey: String
        let oldNonce: String
        let nonce: String
        let transcript: String
        let words: [String]
        let commit: String
        let newMailbox: String
        let oldDevice: UUID
        let oldName: String
        let oldPlatform: String
        let newDevice: UUID
        let newName: String
        let newPlatform: String
        let journal: UUID
    }

    let wordListSHA256: String
    let codes: [Code]
    let checks: [Check]

    static func load() throws -> Self {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "Fixtures").appending(path: "join-vectors.json")
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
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
}

@Suite("Sync join: code, slot and check words")
struct SyncJoinCodeTests {
    @Test
    func `The word list is BIP-39 English: 2,048 words, each told apart by its first four letters`() throws {
        let vectors = try Vectors.load()
        #expect(SyncJoinWords.all.count == 2048)
        let file = Data((SyncJoinWords.all.joined(separator: "\n") + "\n").utf8)
        #expect(Data(SHA256.hash(data: file)).hex == vectors.wordListSHA256)
        #expect(Set(SyncJoinWords.all.map { $0.prefix(4) }).count == 2048)
    }

    @Test
    func `Codes spell, parse and give their slot as the pinned vectors say`() throws {
        for vector in try Vectors.load().codes {
            let code = try #require(SyncJoinCode(number: vector.number, words: vector.words))
            #expect(code.text == vector.text)
            #expect(code.slot == vector.slot)
            #expect(code.slot.count == 43)
            #expect(SyncJoinCode(parsing: vector.text) == code)
            #expect(SyncJoinCode(parsing: code.url.absoluteString) == code)
        }
    }

    @Test(arguments: [
        "4 orange tiger lemon", "  4   Orange TIGER lemon ", "4-orange-tiger-lemon", "04 orange tiger lemon",
        "4 orange\ttiger\nlemon", "piru://sync-join?code=4%20orange%20tiger%20lemon",
        "piru://sync-join?profile=A1&code=4%20orange%20tiger%20lemon",
    ])
    func `A typed code may differ in case, spacing and hyphens`(_ input: String) throws {
        let code = try #require(SyncJoinCode(parsing: input))
        #expect(code.text == "4 orange tiger lemon")
    }

    @Test(arguments: [
        "", "4 orange tiger", "4 orange tiger lemon apple", "100 orange tiger lemon", "4.5 orange tiger lemon",
        "+4 orange tiger lemon", "4 orange tiger amber", "orange tiger lemon 4", "piru://pair?code=4%20orange%20tiger%20lemon",
        "piru://sync-join", "٤ orange tiger lemon",
        "piru://sync-join?code=+4%20orange%20tiger%20lemon", "piru://sync-join?code=4+orange+tiger+lemon",
        "piru://sync-join?code=%2B4%20orange%20tiger%20lemon",
    ])
    func `Anything else is not a code`(_ input: String) {
        #expect(SyncJoinCode(parsing: input) == nil)
    }

    @Test
    func `Random codes round-trip through their text and link`() {
        for _ in 0 ..< 200 {
            let code = SyncJoinCode.random()
            #expect(SyncJoinCode(parsing: code.text) == code)
            #expect(SyncJoinCode(parsing: code.url.absoluteString) == code)
        }
    }

    @Test
    func `Check words, commit and mailbox match the pinned vectors`() throws {
        for vector in try Vectors.load().checks {
            let old = SyncJoinParty(
                device: SyncDeviceID(vector.oldDevice), signingKey: Data(hex: vector.oldSigningKey),
                agreementKey: Data(hex: vector.oldAgreementKey), name: vector.oldName, platform: vector.oldPlatform,
            )
            let new = SyncJoinParty(
                device: SyncDeviceID(vector.newDevice), signingKey: Data(hex: vector.newSigningKey),
                agreementKey: Data(hex: vector.newAgreementKey), name: vector.newName, platform: vector.newPlatform,
            )
            let oldNonce = Data(hex: vector.oldNonce), nonce = Data(hex: vector.nonce)
            let transcript = SyncJoinCheck.transcript(
                old: old, new: new, journal: vector.journal, oldNonce: oldNonce, nonce: nonce,
            )
            #expect(transcript.hex == vector.transcript)
            #expect(SyncJoinCheck.words(old: old, new: new, journal: vector.journal, oldNonce: oldNonce, nonce: nonce)
                == vector.words)
            #expect(SyncJoinMessage.commitment(new, nonce: nonce).hex == vector.commit)
            #expect(new.mailbox == vector.newMailbox)
        }
    }

    @Test
    func `A sync-join link opens Join with a Code with the code filled in`() throws {
        let code = try #require(SyncJoinCode(parsing: "42 piano wrist echo"))
        let outcome = try #require(DeepLink.decode(code.url))
        #expect(outcome.sheet == .syncJoin(code: "42 piano wrist echo"))
        #expect(try DeepLink.decode(#require(URL(string: "piru://sync-join?code=nonsense")))?.sheet == .syncJoin(code: nil))
    }

    @Test
    func `A plus in a sync-join link stays a plus, never a space`() throws {
        let plus = try #require(URL(string: "piru://sync-join?code=+42%20piano%20wrist%20echo"))
        #expect(DeepLink.decode(plus)?.sheet == .syncJoin(code: nil))
        let joined = try #require(URL(string: "piru://sync-join?code=42+piano+wrist+echo"))
        #expect(DeepLink.decode(joined)?.sheet == .syncJoin(code: nil))
    }
}

@Suite("Sync join: the exchange")
struct SyncJoinExchangeTests {
    /// Far past any exchange that works, so only one that stalls reads as an expiry.
    private var soon: ContinuousClock.Instant {
        .now + .seconds(10)
    }

    @Test
    func `Old and new device show the same words, and the welcome admits the new one`() async throws {
        let slots = FakeSlots()
        let host = identity(), guest = identity()
        let journal = UUID(), owner = UUID()
        var record = try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: host, name: "Mac", platform: "macOS", now: 1,
        )
        let code = SyncJoinCode.random()
        let hostParty = party(host, "Mac"), guestParty = party(guest, "Pixel")

        async let hostSide = SyncJoinExchange.host(
            code: code, me: hostParty, journal: journal,
            rendezvous: FakeRendezvous(slots: slots, mailbox: hostParty.mailbox), until: soon,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: guestParty),
            rendezvous: FakeRendezvous(slots: slots, mailbox: guestParty.mailbox), until: soon,
        )
        let (seenByHost, seenByGuest) = try await (hostSide, guestSide)
        #expect(seenByHost == seenByGuest)
        #expect(seenByHost.words.count == 3)
        #expect(seenByHost.guest.name == "Pixel")

        let welcome = try SyncJoinAdmission.admit(seenByHost, into: &record, identity: host, now: 2)
        let verified = try welcome.open(seenByGuest)
        #expect(verified.welcome.journal == journal)
        #expect(verified.resolved.owner == owner)
        #expect(verified.resolved.isActive(guest.device))
        #expect(verified.resolved.membership.devices[guest.device]?.person == owner)
        #expect(verified.resolved.membership.devices[guest.device]?.signingKey == guestParty.signingKey)
    }

    @Test
    func `A man in the middle who swaps both sides' keys leaves the two devices showing different words`() async throws {
        let slots = FakeSlots()
        let host = party(identity(), "Mac"), guest = party(identity(), "Pixel")
        let mallory = party(identity(), "Mac"), mallory2 = party(identity(), "Pixel")
        // The relay sends each side to its own slot, where the attacker plays the other side.
        let hostCode = SyncJoinCode.random(), guestCode = SyncJoinCode.random()
        async let hostSide = SyncJoinExchange.host(
            code: hostCode, me: host, journal: UUID(),
            rendezvous: FakeRendezvous(slots: slots, mailbox: host.mailbox), until: soon,
        )
        async let fakeGuest = SyncJoinExchange.guest(
            code: hostCode, machine: SyncJoinGuest(me: mallory2),
            rendezvous: FakeRendezvous(slots: slots, mailbox: mallory2.mailbox), until: soon,
        )
        async let fakeHost = SyncJoinExchange.host(
            code: guestCode, me: mallory, journal: UUID(),
            rendezvous: FakeRendezvous(slots: slots, mailbox: mallory.mailbox), until: soon,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: guestCode, machine: SyncJoinGuest(me: guest),
            rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), until: soon,
        )
        let (byHost, byGuest, _, _) = try await (hostSide, guestSide, fakeGuest, fakeHost)
        #expect(byHost.guest.signingKey == mallory2.signingKey)
        #expect(byGuest.host.signingKey == mallory.signingKey)
        #expect(byHost.words != byGuest.words)
    }

    @Test
    func `A welcome signed after a man in the middle never opens on the new device`() throws {
        let host = identity(), guest = identity(), mallory = identity()
        var record = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: host, name: "Mac", platform: "macOS", now: 1,
        )
        let nonce = Data(repeating: 7, count: 32)
        let hostSaw = SyncJoinConfirmation(
            host: party(host, "Mac"), guest: party(mallory, "Pixel"), journal: record.journal,
            hostNonce: nonce, guestNonce: nonce,
        )
        let guestSaw = SyncJoinConfirmation(
            host: party(host, "Mac"), guest: party(guest, "Pixel"), journal: record.journal,
            hostNonce: nonce, guestNonce: nonce,
        )
        let welcome = try SyncJoinAdmission.admit(hostSaw, into: &record, identity: host, now: 2)
        #expect(throws: SignedSyncJoinWelcome.OpenError.notThisExchange) { try welcome.open(guestSaw) }
    }

    @Test
    func `A welcome signed by any key but the old device's from the slot is refused`() throws {
        let host = identity(), guest = identity(), mallory = identity()
        var record = try SyncMembershipRecord.found(
            journal: UUID(), person: UUID(), identity: mallory, name: "Mac", platform: "macOS", now: 1,
        )
        let confirmation = SyncJoinConfirmation(
            host: party(host, "Mac"), guest: party(guest, "Pixel"), journal: record.journal,
            hostNonce: Data(count: 32), guestNonce: Data(count: 32),
        )
        let forged = SyncJoinConfirmation(
            host: party(mallory, "Mac"), guest: party(guest, "Pixel"), journal: record.journal,
            hostNonce: Data(count: 32), guestNonce: Data(count: 32),
        )
        let welcome = try SyncJoinAdmission.admit(forged, into: &record, identity: mallory, now: 2)
        #expect(throws: SignedSyncJoinWelcome.OpenError.badSignature) { try welcome.open(confirmation) }
    }

    @Test
    func `A failure on either side spends the slot`() async throws {
        let slots = FakeSlots()
        let host = party(identity(), "Mac")
        let code = SyncJoinCode.random()
        // Someone posts junk as the first message.
        try await slots.post(Data("hello".utf8), to: code.slot, from: "intruder")
        await #expect(throws: SyncJoinFailure.malformed) {
            try await SyncJoinExchange.host(
                code: code, me: host, journal: UUID(),
                rendezvous: FakeRendezvous(slots: slots, mailbox: host.mailbox), until: soon,
            )
        }
        #expect(await slots.spent.contains(code.slot))
    }

    @Test
    func `A guest whose commit is not first in the slot stops and spends it`() async throws {
        let slots = FakeSlots()
        let guest = party(identity(), "Pixel")
        let code = SyncJoinCode.random()
        try await slots.post(SyncJoinMessage.commit(Data(count: 32)).encoded, to: code.slot, from: "attacker")
        await #expect(throws: SyncJoinFailure.slotTaken) {
            try await SyncJoinExchange.guest(
                code: code, machine: SyncJoinGuest(me: guest),
                rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), until: soon,
            )
        }
        #expect(await slots.spent.contains(code.slot))
    }

    @Test
    func `An exchange nobody answers expires and spends the slot`() async throws {
        let slots = FakeSlots()
        let host = party(identity(), "Mac")
        let code = SyncJoinCode.random()
        await #expect(throws: SyncJoinFailure.expired) {
            try await SyncJoinExchange.host(
                code: code, me: host, journal: UUID(), rendezvous: FakeRendezvous(slots: slots, mailbox: host.mailbox),
                until: .now + .milliseconds(50),
            )
        }
        #expect(await slots.spent.contains(code.slot))
    }
}

@Suite("Sync join: each side's state machine")
struct SyncJoinMachineTests {
    private let hostParty = party(identity(), "Mac")
    private let guestParty = party(identity(), "Pixel")
    private let nonce = Data(repeating: 9, count: 32)
    private let hostNonce = Data(repeating: 8, count: 32)
    private let journal = UUID()

    private func message(_ number: Int, _ from: SyncJoinParty, _ body: SyncJoinMessage) throws -> SyncJoinSlotMessage {
        try SyncJoinSlotMessage(number: number, from: from.mailbox, body: body.encoded)
    }

    private var commit: SyncJoinMessage {
        .commit(SyncJoinMessage.commitment(guestParty, nonce: nonce))
    }

    /// A host that has taken the commit and seen its own offer.
    private func hostAwaitingReveal() throws -> (SyncJoinHost, offer: Data) {
        var host = SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce)
        guard case let .post(offer) = try host.receive(message(1, guestParty, commit)) else { throw SyncJoinFailure.malformed }
        #expect(host.receive(SyncJoinSlotMessage(number: 2, from: hostParty.mailbox, body: offer)) == .wait)
        return (host, offer)
    }

    @Test
    func `The host goes from commit to the words`() throws {
        var (host, _) = try hostAwaitingReveal()
        let step = try host.receive(message(3, guestParty, .reveal(guestParty, nonce: nonce)))
        guard case let .confirm(confirmation) = step else { Issue.record("Expected words, got \(step)"); return }
        #expect(confirmation.words == SyncJoinCheck.words(
            old: hostParty, new: guestParty, journal: journal, oldNonce: hostNonce, nonce: nonce,
        ))
    }

    @Test
    func `A reveal that does not open the commit fails`() throws {
        var (host, _) = try hostAwaitingReveal()
        let step = try host.receive(message(3, guestParty, .reveal(guestParty, nonce: Data(repeating: 1, count: 32))))
        #expect(step == .fail(.commitMismatch))
    }

    @Test
    func `Keys revealed from another mailbox than the commit's fail`() throws {
        var (host, _) = try hostAwaitingReveal()
        let other = party(identity(), "Pixel")
        let step = try host.receive(SyncJoinSlotMessage(
            number: 3, from: guestParty.mailbox, body: SyncJoinMessage.reveal(other, nonce: nonce).encoded,
        ))
        #expect(step == .fail(.wrongSender))
    }

    @Test
    func `A third sender is refused`() throws {
        var (host, _) = try hostAwaitingReveal()
        let stranger = party(identity(), "Stranger")
        #expect(try host.receive(message(3, stranger, .reveal(stranger, nonce: nonce))) == .fail(.thirdSender))
        var guest = SyncJoinGuest(me: guestParty, nonce: nonce)
        _ = try guest.receive(SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: guest.commit))
        _ = try guest.receive(message(2, hostParty, .offer(hostParty, journal: UUID(), nonce: hostNonce)))
        #expect(try guest.receive(message(3, stranger, .commit(Data(count: 32)))) == .fail(.thirdSender))
    }

    @Test
    func `A reveal before the host's offer, a gap or a repeat fails`() throws {
        var early = SyncJoinHost(me: hostParty, journal: UUID(), nonce: hostNonce)
        _ = try early.receive(message(1, guestParty, commit))
        #expect(try early.receive(message(2, guestParty, .reveal(guestParty, nonce: nonce))) == .fail(.outOfOrder))

        var gap = SyncJoinHost(me: hostParty, journal: UUID(), nonce: hostNonce)
        #expect(try gap.receive(message(2, guestParty, commit)) == .fail(.outOfOrder))

        var replay = SyncJoinHost(me: hostParty, journal: UUID(), nonce: hostNonce)
        _ = try replay.receive(message(1, guestParty, commit))
        #expect(try replay.receive(message(1, guestParty, commit)) == .fail(.outOfOrder))

        var (done, _) = try hostAwaitingReveal()
        _ = try done.receive(message(3, guestParty, .reveal(guestParty, nonce: nonce)))
        #expect(try done.receive(message(4, guestParty, .reveal(guestParty, nonce: nonce))) == .fail(.outOfOrder))
    }

    @Test
    func `A replayed offer from an earlier exchange gives other words`() throws {
        let first = SyncJoinGuest(me: guestParty, nonce: nonce)
        let second = SyncJoinGuest(me: guestParty, nonce: Data(repeating: 3, count: 32))
        var words: [[String]] = []
        for guest in [first, second] {
            var guest = guest
            _ = try guest.receive(SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: guest.commit))
            guard case let .post(reveal) = try guest.receive(message(2, hostParty, .offer(hostParty, journal: UUID(), nonce: hostNonce))) else {
                Issue.record("No reveal"); return
            }
            guard case let .confirm(confirmation) = guest.receive(
                SyncJoinSlotMessage(number: 3, from: guestParty.mailbox, body: reveal),
            ) else { Issue.record("No words"); return }
            words.append(confirmation.words)
        }
        #expect(words[0] != words[1])
    }

    @Test
    func `The guest refuses an offer of its own keys or from a mailbox the keys do not hash to`() throws {
        var mirror = SyncJoinGuest(me: guestParty, nonce: nonce)
        _ = try mirror.receive(SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: mirror.commit))
        #expect(try mirror.receive(SyncJoinSlotMessage(
            number: 2, from: "elsewhere", body: SyncJoinMessage.offer(guestParty, journal: UUID(), nonce: hostNonce).encoded,
        )) == .fail(.wrongSender))

        var spoofed = SyncJoinGuest(me: guestParty, nonce: nonce)
        _ = try spoofed.receive(SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: spoofed.commit))
        #expect(try spoofed.receive(SyncJoinSlotMessage(
            number: 2, from: "elsewhere", body: SyncJoinMessage.offer(hostParty, journal: UUID(), nonce: hostNonce).encoded,
        )) == .fail(.wrongSender))
    }

    @Test
    func `Malformed messages fail`() throws {
        var host = SyncJoinHost(me: hostParty, journal: UUID(), nonce: hostNonce)
        #expect(host.receive(SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: Data("{}".utf8)))
            == .fail(.malformed))
        var short = SyncJoinHost(me: hostParty, journal: UUID(), nonce: hostNonce)
        #expect(try short.receive(message(1, guestParty, .commit(Data(count: 31)))) == .fail(.malformed))
    }

    /// A man in the middle holds every key and nonce but the two honest nonces. It finishes the
    /// new device's side first, so it knows the words that side shows, then grinds the nonce it
    /// commits to the old device until the first word matches under a guess of the old device's
    /// nonce. The old device's fresh nonce, sent after that commit, leaves the grind worth chance.
    @Test
    func `A man in the middle who grinds its committed nonce matches only by chance`() {
        let host = party(identity(), "Mac"), fakeGuest = party(identity(), "Pixel")
        let target = SyncJoinCheck.wordNumbers(transcript: Data(SHA256.hash(data: Data("words the new device shows".utf8))))
        let guess = Data(count: 32)
        var ground: [Data] = []
        var candidate = 0
        while ground.count < 16 {
            candidate += 1
            let nonce = Data(SHA256.hash(data: Data("mallory \(candidate)".utf8)))
            let transcript = SyncJoinCheck.transcript(
                old: host, new: fakeGuest, journal: journal, oldNonce: guess, nonce: nonce,
            )
            if SyncJoinCheck.wordNumbers(transcript: transcript)[0] == target[0] { ground.append(nonce) }
        }
        var matches = 0
        for (index, nonce) in ground.enumerated() {
            let fresh = Data(SHA256.hash(data: Data("honest old device \(index)".utf8)))
            let transcript = SyncJoinCheck.transcript(
                old: host, new: fakeGuest, journal: journal, oldNonce: fresh, nonce: nonce,
            )
            if SyncJoinCheck.wordNumbers(transcript: transcript)[0] == target[0] { matches += 1 }
        }
        // Chance is 16 in 2048 for one word, under one in 10^9 for three of them.
        #expect(matches <= 2)
    }

    /// The relay passes both sides' keys and nonces through untouched but rewrites the name or
    /// device id one side sees, so "Add <name>?" or "Join <name>'s journal?" would name another
    /// device. Each rewrite moves the transcript, so the words differ and neither proof holds.
    @Test
    func `A rewritten name, device id, platform or journal changes the transcript, the words and the proofs`() throws {
        let secret = Data(repeating: 0x2A, count: 16)
        let honest = SyncJoinCheck.transcript(
            old: hostParty, new: guestParty, journal: journal, oldNonce: hostNonce, nonce: nonce,
        )
        let renamedGuest = SyncJoinParty(
            device: guestParty.device, signingKey: guestParty.signingKey, agreementKey: guestParty.agreementKey,
            name: "Ada's Pixel", platform: guestParty.platform,
        )
        let renamedHost = SyncJoinParty(
            device: hostParty.device, signingKey: hostParty.signingKey, agreementKey: hostParty.agreementKey,
            name: "Someone's Mac", platform: hostParty.platform,
        )
        let movedGuest = SyncJoinParty(
            device: SyncDeviceID(), signingKey: guestParty.signingKey, agreementKey: guestParty.agreementKey,
            name: guestParty.name, platform: guestParty.platform,
        )
        let otherPlatform = SyncJoinParty(
            device: guestParty.device, signingKey: guestParty.signingKey, agreementKey: guestParty.agreementKey,
            name: guestParty.name, platform: "macOS",
        )
        let rewritten = [
            SyncJoinCheck.transcript(old: hostParty, new: renamedGuest, journal: journal, oldNonce: hostNonce, nonce: nonce),
            SyncJoinCheck.transcript(old: renamedHost, new: guestParty, journal: journal, oldNonce: hostNonce, nonce: nonce),
            SyncJoinCheck.transcript(old: hostParty, new: movedGuest, journal: journal, oldNonce: hostNonce, nonce: nonce),
            SyncJoinCheck.transcript(old: hostParty, new: otherPlatform, journal: journal, oldNonce: hostNonce, nonce: nonce),
            SyncJoinCheck.transcript(old: hostParty, new: guestParty, journal: UUID(), oldNonce: hostNonce, nonce: nonce),
        ]
        let guestProof = SyncJoinScanProof.proof(.guest, transcript: honest, secret: secret)
        for transcript in rewritten {
            #expect(transcript != honest)
            #expect(SyncJoinCheck.wordNumbers(transcript: transcript) != SyncJoinCheck.wordNumbers(transcript: honest))
            #expect(!SyncJoinScanProof.verify(guestProof, .guest, transcript: transcript, secret: secret))
        }

        // A renamed reveal no longer opens the commit the guest made under its own name.
        var (host, _) = try hostAwaitingReveal()
        #expect(try host.receive(message(3, guestParty, .reveal(renamedGuest, nonce: nonce))) == .fail(.commitMismatch))
        var (moved, _) = try hostAwaitingReveal()
        #expect(try moved.receive(message(3, guestParty, .reveal(movedGuest, nonce: nonce))) == .fail(.commitMismatch))

        // A welcome made for the renamed exchange does not open on the honest one.
        let hostIdentity = identity(), guestIdentity = identity()
        let realHost = party(hostIdentity, "Mac"), realGuest = party(guestIdentity, "Pixel")
        let fakeName = SyncJoinParty(
            device: realGuest.device, signingKey: realGuest.signingKey, agreementKey: realGuest.agreementKey,
            name: "Ada's Pixel", platform: realGuest.platform,
        )
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: hostIdentity, name: "Mac", platform: "macOS", now: 1,
        )
        let seenByHost = SyncJoinConfirmation(
            host: realHost, guest: fakeName, journal: journal, hostNonce: hostNonce, guestNonce: nonce,
        )
        let seenByGuest = SyncJoinConfirmation(
            host: realHost, guest: realGuest, journal: journal, hostNonce: hostNonce, guestNonce: nonce,
        )
        let welcome = try SyncJoinAdmission.admit(seenByHost, into: &record, identity: hostIdentity, now: 2)
        #expect(throws: SignedSyncJoinWelcome.OpenError.notThisExchange) { try welcome.open(seenByGuest) }
    }
}

/// Welcomes held by device, as the relay's mailboxes would.
private actor FakeMail: SyncJoinWelcomeDelivery, SyncJoinWelcomeInbox {
    private(set) var held: [SyncDeviceID: SignedSyncJoinWelcome] = [:]

    func deliver(_ welcome: SignedSyncJoinWelcome, to guest: SyncJoinParty) {
        held[guest.device] = welcome
    }

    func takeWelcome(for confirmation: SyncJoinConfirmation) -> SignedSyncJoinWelcome? {
        held.removeValue(forKey: confirmation.guest.device)
    }
}

@MainActor
@Suite("Sync join: the new device's confirmation", .serialized)
struct SyncJoinGuestFlowTests {
    private let slots = FakeSlots()
    private let mail = FakeMail()
    private let host = identity(), guest = identity()
    private let code = SyncJoinCode.random()

    private final class Installs {
        var journals: [UUID] = []
        var setups = 0
    }

    private func model(_ installs: Installs, holdings: SyncJoinHoldings? = nil) -> SyncJoinModel {
        let link = SyncJoinLink(
            rendezvous: FakeRendezvous(slots: slots, mailbox: party(guest, "Pixel").mailbox), delivery: mail, inbox: mail,
        )
        return SyncJoinModel {
            installs.setups += 1
            return SyncJoinSetup(link: link, me: party(guest, "Pixel"), holdings: holdings) {
                installs.journals.append($0.welcome.journal)
            }
        }
    }

    private func until(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < end else { throw SyncJoinFailure.expired }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Runs the old device's side through the words, admits the new device and sends the welcome.
    private func hostAdmits(journal: UUID, secret: Data? = nil, holdings: SyncJoinHoldings? = nil) async throws {
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: host, name: "Mac", platform: "macOS", now: 1,
        )
        let confirmation = try await SyncJoinExchange.host(
            code: code, secret: secret, me: party(host, "Mac"), journal: journal, holdings: holdings,
            rendezvous: FakeRendezvous(slots: slots, mailbox: party(host, "Mac").mailbox),
            until: .now + .seconds(10),
        )
        let welcome = try SyncJoinAdmission.admit(confirmation, into: &record, identity: host, now: 2)
        try await mail.deliver(welcome, to: confirmation.guest)
    }

    private var isConfirming: (SyncJoinModel) -> Bool {
        { if case .confirming = $0.phase { true } else { false } }
    }

    /// Confirming after both proofs checked out. A scanned code shows the words first, while it
    /// waits for the old device's proof.
    private var isProved: (SyncJoinModel) -> Bool {
        { if case let .confirming(confirmation) = $0.phase { confirmation.scanned } else { false } }
    }

    private var isAskingToMerge: (SyncJoinModel) -> Bool {
        { if case .confirmingMerge = $0.phase { true } else { false } }
    }

    @Test
    func `A code from a link starts nothing until Join`() async throws {
        let installs = Installs()
        let link = try #require(DeepLink.decode(code.url))
        #expect(link.sheet == .syncJoin(code: code.text))
        let join = model(installs)
        defer { join.cancel() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(join.phase == .entering)
        #expect(installs.setups == 0)
        #expect(try await slots.messages(in: code.slot, after: 0).isEmpty)
    }

    @Test
    func `The new device shows the host's name and words, and installs nothing before They Match`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal)
        join.join(code.text)
        try await hostSide
        try await until { isConfirming(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(confirmation.host.name == "Mac")
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
        #expect(isConfirming(join))

        join.match()
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `They Don't Match installs nothing and leaves the welcome unread`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID())
        join.join(code.text)
        try await hostSide
        try await until { isConfirming(join) }
        join.decline()
        try await Task.sleep(for: .milliseconds(100))
        #expect(join.phase == .declined)
        #expect(installs.journals.isEmpty)
        #expect(await mail.held[guest.device] != nil)
    }

    @Test
    func `A code this device's camera scanned joins without the words once the old device adds it`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: code, secret: Data(repeating: 5, count: 16), source: .camera)
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal, secret: invite.secret)
        join.join(code.text, scanned: invite)
        try await hostSide
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `A link with a secret, opened on an empty device, still asks whose journal before joining`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: code, secret: Data(repeating: 5, count: 16))
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal, secret: invite.secret)
        join.join(code.text, scanned: invite, hasEntries: false)
        try await hostSide
        try await until { isProved(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(confirmation.scanned)
        #expect(confirmation.host.name == "Mac")
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
        #expect(isConfirming(join))

        join.match()
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `A scanned code on a device with entries asks before joining`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: code, secret: Data(repeating: 5, count: 16), source: .camera)
        async let hostSide: Void = hostAdmits(journal: UUID(), secret: invite.secret)
        join.join(code.text, scanned: invite, hasEntries: true)
        try await hostSide
        try await until { isAskingToMerge(join) }
        guard case let .confirmingMerge(confirmation) = join.phase else { return }
        #expect(confirmation.scanned)
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
        #expect(isAskingToMerge(join))
    }

    @Test
    func `A typed code on a device with entries asks about the merge after the words, then joins`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal)
        join.join(code.text, hasEntries: true)
        try await until { isConfirming(join) }

        join.match()
        #expect(isAskingToMerge(join))
        try await hostSide
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)

        join.match()
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `Declining the merge installs nothing`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID())
        join.join(code.text, hasEntries: true)
        try await until { isConfirming(join) }
        join.match()
        #expect(isAskingToMerge(join))

        join.decline()
        #expect(join.phase == .declined)
        _ = try? await hostSide
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
    }

    @Test
    func `A device whose own holdings say it has records asks about the merge, with both sides' holdings`() async throws {
        let installs = Installs()
        let mine = SyncJoinHoldings(owner: "Kiri", entries: 12, sessions: 3, medications: 2, hasRecords: true)
        let theirs = SyncJoinHoldings(owner: "Ely", entries: 40, sessions: 9, medications: 0, hasRecords: true)
        let join = model(installs, holdings: mine)
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID(), holdings: theirs)
        join.join(code.text)
        try await until { isConfirming(join) }
        join.match()
        try await hostSide

        guard case let .confirmingMerge(confirmation) = join.phase else {
            Issue.record("Expected the merge question, got \(join.phase)"); return
        }
        #expect(confirmation.guestHoldings == mine)
        #expect(confirmation.hostHoldings == theirs)
        #expect(confirmation.mergesJournals)
        #expect(confirmation.ownersDiffer)
        #expect(installs.journals.isEmpty)
    }

    @Test
    func `An empty device with holdings joins after the words alone`() async throws {
        let installs = Installs()
        let join = model(installs, holdings: SyncJoinHoldings(owner: "", entries: 0, sessions: 0, medications: 0, hasRecords: false))
        defer { join.cancel() }
        let journal = UUID()
        let theirs = SyncJoinHoldings(owner: "Kiri", entries: 40, sessions: 9, medications: 1, hasRecords: true)
        async let hostSide: Void = hostAdmits(journal: journal, holdings: theirs)
        join.join(code.text)
        try await until { isConfirming(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(!confirmation.mergesJournals)
        #expect(!confirmation.ownersDiffer)

        join.match()
        try await hostSide
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `A scanned secret counts only while the field holds its code`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: .random(), secret: Data(repeating: 5, count: 16))
        async let hostSide: Void = hostAdmits(journal: UUID(), secret: invite.secret)
        join.join(code.text, scanned: invite)
        try await hostSide
        try await until { isConfirming(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(!confirmation.scanned)
    }
}

@Suite("Sync join: a scanned code")
struct SyncJoinScanTests {
    /// Far past any exchange that works, so only one that stalls reads as an expiry.
    private var soon: ContinuousClock.Instant {
        .now + .seconds(10)
    }

    private let secret = Data(repeating: 0x2A, count: 16)

    @Test
    func `The QR link carries the secret in its fragment and parses back`() throws {
        let invite = SyncJoinInvite.random()
        let secret = try #require(invite.secret)
        #expect(secret.count == 16)
        #expect(invite.url.fragment == "k=" + secret.base64URLEncoded)
        #expect(invite.url.query?.contains(secret.base64URLEncoded) == false)
        #expect(SyncJoinInvite(parsing: invite.url.absoluteString) == invite)
        #expect(SyncJoinInvite(parsing: invite.code.text) == SyncJoinInvite(code: invite.code, secret: nil))
        let outcome = try #require(DeepLink.decode(invite.url))
        #expect(outcome.sheet == .syncJoin(code: invite.code.text, secret: secret))
        // A fragment that is not a whole secret falls back to the code alone, and so the words.
        let short = try #require(URL(string: invite.code.url.absoluteString + "#k=AAAA"))
        #expect(SyncJoinInvite(parsing: short.absoluteString)?.secret == nil)
    }

    @Test
    func `Both sides prove the secret and confirm without words, and the welcome admits the new device`() async throws {
        let slots = FakeSlots()
        let host = identity(), guest = identity()
        let journal = UUID()
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: host, name: "Mac", platform: "macOS", now: 1,
        )
        let code = SyncJoinCode.random()
        let hostParty = party(host, "Mac"), guestParty = party(guest, "Pixel")
        async let hostSide = SyncJoinExchange.host(
            code: code, secret: secret, me: hostParty, journal: journal,
            rendezvous: FakeRendezvous(slots: slots, mailbox: hostParty.mailbox), until: soon,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: guestParty, secret: secret),
            rendezvous: FakeRendezvous(slots: slots, mailbox: guestParty.mailbox), until: soon,
        )
        let (byHost, byGuest) = try await (hostSide, guestSide)
        #expect(byHost.scanned && byGuest.scanned)
        #expect(byHost == byGuest)
        let messages = try await slots.messages(in: code.slot, after: 0)
        #expect(messages.count == 4)
        // Nothing in the slot holds the secret.
        #expect(messages.allSatisfy { $0.body.range(of: secret) == nil && $0.body.range(of: Data(secret.base64URLEncoded.utf8)) == nil })

        let welcome = try SyncJoinAdmission.admit(byHost, into: &record, identity: host, now: 2)
        #expect(try welcome.open(byGuest).resolved.isActive(guest.device))
    }

    @Test
    func `A wrong secret fails the proof and spends the slot`() async throws {
        let slots = FakeSlots()
        let hostParty = party(identity(), "Mac"), guestParty = party(identity(), "Pixel")
        let code = SyncJoinCode.random()
        let hostSide = Task { try await SyncJoinExchange.host(
            code: code, secret: secret, me: hostParty, journal: UUID(),
            rendezvous: FakeRendezvous(slots: slots, mailbox: hostParty.mailbox), until: soon,
        ) }
        let guestSide = Task { try await SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: guestParty, secret: Data(repeating: 1, count: 16)),
            rendezvous: FakeRendezvous(slots: slots, mailbox: guestParty.mailbox), until: soon,
        ) }
        await #expect(throws: SyncJoinFailure.proofMismatch) { try await hostSide.value }
        await #expect(throws: (any Error).self) { try await guestSide.value }
        #expect(await slots.spent.contains(code.slot))
    }

    @Test
    func `A typed code keeps the three messages and the words, with no proof on the wire`() async throws {
        let slots = FakeSlots()
        let hostParty = party(identity(), "Mac"), guestParty = party(identity(), "Pixel")
        let code = SyncJoinCode.random()
        async let hostSide = SyncJoinExchange.host(
            code: code, secret: secret, me: hostParty, journal: UUID(),
            rendezvous: FakeRendezvous(slots: slots, mailbox: hostParty.mailbox), until: soon,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: guestParty),
            rendezvous: FakeRendezvous(slots: slots, mailbox: guestParty.mailbox), until: soon,
        )
        let (byHost, byGuest) = try await (hostSide, guestSide)
        #expect(!byHost.scanned && !byGuest.scanned)
        #expect(byHost.words == byGuest.words)
        let messages = try await slots.messages(in: code.slot, after: 0)
        #expect(messages.count == 3)
        let reveal = try #require(messages.last)
        #expect(reveal.body.range(of: Data("proof".utf8)) == nil)
    }

    @Test
    func `A man in the middle who swaps keys cannot make either side's proof`() async throws {
        let slots = FakeSlots()
        let host = party(identity(), "Mac"), guest = party(identity(), "Pixel")
        let mallory = party(identity(), "Mac"), mallory2 = party(identity(), "Pixel")
        // The relay sends each side to its own slot, where the attacker, who never saw the QR
        // code, plays the other side with a secret of its own.
        let hostCode = SyncJoinCode.random(), guestCode = SyncJoinCode.random()
        let guess = Data(repeating: 0xEE, count: 16)
        let hostSide = Task { try await SyncJoinExchange.host(
            code: hostCode, secret: secret, me: host, journal: UUID(),
            rendezvous: FakeRendezvous(slots: slots, mailbox: host.mailbox), until: soon,
        ) }
        let fakeGuest = Task { try await SyncJoinExchange.guest(
            code: hostCode, machine: SyncJoinGuest(me: mallory2, secret: guess),
            rendezvous: FakeRendezvous(slots: slots, mailbox: mallory2.mailbox), until: soon,
        ) }
        let fakeHost = Task { try await SyncJoinExchange.host(
            code: guestCode, secret: guess, me: mallory, journal: UUID(),
            rendezvous: FakeRendezvous(slots: slots, mailbox: mallory.mailbox), until: soon,
        ) }
        let guestSide = Task { try await SyncJoinExchange.guest(
            code: guestCode, machine: SyncJoinGuest(me: guest, secret: secret),
            rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), until: soon,
        ) }
        await #expect(throws: SyncJoinFailure.proofMismatch) { try await hostSide.value }
        await #expect(throws: SyncJoinFailure.proofMismatch) { try await fakeHost.value }
        _ = try? await fakeGuest.value
        _ = try? await guestSide.value
        #expect(await slots.spent.contains(hostCode.slot))
        #expect(await slots.spent.contains(guestCode.slot))
    }

    @Test
    func `The new device's real proof under swapped keys fails on the old device`() throws {
        let hostParty = party(identity(), "Mac"), guestParty = party(identity(), "Pixel"), mallory = party(identity(), "Pixel")
        let hostNonce = Data(repeating: 8, count: 32), nonce = Data(repeating: 9, count: 32)
        // The relay passes the honest guest's proof along under the attacker's keys.
        let journal = UUID()
        let honestProof = SyncJoinScanProof.proof(
            .guest,
            transcript: SyncJoinCheck.transcript(
                old: hostParty, new: guestParty, journal: journal, oldNonce: hostNonce, nonce: nonce,
            ),
            secret: secret,
        )
        var host = SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, secret: secret)
        let commit = SyncJoinMessage.commit(SyncJoinMessage.commitment(mallory, nonce: nonce))
        guard case let .post(offer) = try host.receive(SyncJoinSlotMessage(number: 1, from: mallory.mailbox, body: commit.encoded))
        else { Issue.record("No offer"); return }
        #expect(host.receive(SyncJoinSlotMessage(number: 2, from: hostParty.mailbox, body: offer)) == .wait)
        let reveal = try SyncJoinMessage.reveal(mallory, nonce: nonce, proof: honestProof).encoded
        #expect(host.receive(SyncJoinSlotMessage(number: 3, from: mallory.mailbox, body: reveal)) == .fail(.proofMismatch))
    }

    @Test
    func `A host proof that does not check out fails on the new device`() throws {
        let hostParty = party(identity(), "Mac"), guestParty = party(identity(), "Pixel")
        let hostNonce = Data(repeating: 8, count: 32)
        var guest = SyncJoinGuest(me: guestParty, nonce: Data(repeating: 9, count: 32), secret: secret)
        _ = try guest.receive(SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: guest.commit))
        let offer = try SyncJoinMessage.offer(hostParty, journal: UUID(), nonce: hostNonce).encoded
        guard case let .post(reveal) = guest.receive(SyncJoinSlotMessage(number: 2, from: hostParty.mailbox, body: offer))
        else { Issue.record("No reveal"); return }
        guard case .show = guest.receive(SyncJoinSlotMessage(number: 3, from: guestParty.mailbox, body: reveal))
        else { Issue.record("No words while waiting for the proof"); return }
        let forged = try SyncJoinMessage.proof(Data(repeating: 0, count: 32)).encoded
        #expect(guest.receive(SyncJoinSlotMessage(number: 4, from: hostParty.mailbox, body: forged)) == .fail(.proofMismatch))
    }

    /// The relay strips the proof from a scanned reveal (or forges one without it), so the old
    /// device falls back to the words. The new device must have the same words up, never a bare
    /// "Connecting…" that invites a tap on They Match over nothing.
    @Test
    func `A reveal stripped of its proof leaves both devices showing the same words`() throws {
        let hostParty = party(identity(), "Mac"), guestParty = party(identity(), "Pixel")
        let hostNonce = Data(repeating: 8, count: 32), nonce = Data(repeating: 9, count: 32)
        let journal = UUID()
        var guest = SyncJoinGuest(me: guestParty, nonce: nonce, secret: secret)
        var host = SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, secret: secret)
        let commit = try SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: guest.commit)
        _ = guest.receive(commit)
        guard case let .post(offerBody) = host.receive(commit) else { Issue.record("No offer"); return }
        let offer = SyncJoinSlotMessage(number: 2, from: hostParty.mailbox, body: offerBody)
        _ = host.receive(offer)
        guard case let .post(revealBody) = guest.receive(offer) else { Issue.record("No reveal"); return }
        let reveal = SyncJoinSlotMessage(number: 3, from: guestParty.mailbox, body: revealBody)
        guard case let .show(onGuest) = guest.receive(reveal) else { Issue.record("The new device shows no words"); return }

        guard case let .reveal(party, revealedNonce, proof, holdings) = SyncJoinMessage.decode(revealBody), proof != nil else {
            Issue.record("The scanned reveal carries no proof"); return
        }
        let stripped = try SyncJoinMessage.reveal(party, nonce: revealedNonce, holdings: holdings).encoded
        let step = host.receive(SyncJoinSlotMessage(number: 3, from: guestParty.mailbox, body: stripped))
        guard case let .confirm(onHost) = step else { Issue.record("Expected the host's words, got \(step)"); return }
        #expect(!onHost.scanned && !onGuest.scanned)
        #expect(onHost.words == onGuest.words)
        #expect(onHost.transcript == onGuest.transcript)
    }
}

/// Strips the proof from every reveal this device posts, as a relay downgrading a scanned code
/// would, and shows this device its own reveal as it posted it, so only the other side sees the change.
private struct StrippingRendezvous: SyncJoinRendezvous {
    actor Originals {
        var byStripped: [Data: Data] = [:]

        func record(_ original: Data, as stripped: Data) {
            byStripped[stripped] = original
        }
    }

    let inner: FakeRendezvous
    let originals = Originals()

    func post(_ body: Data, to slot: String) async throws {
        guard case let .reveal(party, nonce, proof, holdings) = SyncJoinMessage.decode(body), proof != nil else {
            return try await inner.post(body, to: slot)
        }
        let stripped = try SyncJoinMessage.reveal(party, nonce: nonce, holdings: holdings).encoded
        await originals.record(body, as: stripped)
        try await inner.post(stripped, to: slot)
    }

    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage] {
        let byStripped = await originals.byStripped
        return try await inner.messages(in: slot, after: after, wait: wait).map { message in
            guard let original = byStripped[message.body] else { return message }
            return SyncJoinSlotMessage(number: message.number, from: message.from, body: original)
        }
    }

    func spend(_ slot: String) async throws {
        try await inner.spend(slot)
    }
}

@MainActor
@Suite("Sync join: a scanned code the relay downgrades", .serialized)
struct SyncJoinDowngradeTests {
    private let slots = FakeSlots()
    private let mail = FakeMail()
    private let host = identity(), guest = identity()
    private let invite = SyncJoinInvite(
        code: .random(), secret: Data(repeating: 5, count: 16), source: .camera,
    )

    private func until(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < end else { throw SyncJoinFailure.expired }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The camera read the code on an empty device, the path that joins without a question when
    /// both proofs check out. With the proof stripped, the old device shows words, so this one
    /// must show the same words and wait for They Match before anything is installed.
    @Test
    func `A camera-scanned code whose proof the relay strips stops at the same words on both devices`() async throws {
        final class Installs {
            var journals: [UUID] = []
        }
        let installs = Installs()
        let rendezvous = StrippingRendezvous(inner: FakeRendezvous(slots: slots, mailbox: party(guest, "Pixel").mailbox))
        let link = SyncJoinLink(rendezvous: rendezvous, delivery: mail, inbox: mail)
        let join = SyncJoinModel {
            SyncJoinSetup(link: link, me: party(guest, "Pixel")) { installs.journals.append($0.welcome.journal) }
        }
        defer { join.cancel() }
        let journal = UUID()
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: host, name: "Mac", platform: "macOS", now: 1,
        )
        async let hostSide = SyncJoinExchange.host(
            code: invite.code, secret: invite.secret, me: party(host, "Mac"), journal: journal,
            rendezvous: FakeRendezvous(slots: slots, mailbox: party(host, "Mac").mailbox), until: .now + .seconds(10),
        )
        join.join(invite.code.text, scanned: invite, hasEntries: false)
        let onHost = try await hostSide
        #expect(!onHost.scanned)

        try await until { if case .confirming = join.phase { true } else { false } }
        guard case let .confirming(onGuest) = join.phase else { return }
        #expect(!onGuest.scanned)
        #expect(onGuest.words == onHost.words)
        try await Task.sleep(for: .milliseconds(100))
        #expect(join.phase == .confirming(onGuest))
        #expect(installs.journals.isEmpty)

        // The person compares the words on both screens and confirms on each.
        let welcome = try SyncJoinAdmission.admit(onHost, into: &record, identity: host, now: 2)
        await mail.deliver(welcome, to: onHost.guest)
        await slots.spend(invite.code.slot)
        join.match()
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }
}

@MainActor
@Suite("Sync join: what counts as records before a camera join")
struct SyncJoinLocalDataTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    @Test
    func `An empty store holds no records, so a camera join may skip the last question`() throws {
        #expect(try !SyncJoinLocalData.hasRecords(in: makeContext()))
    }

    /// A session with no doses in it goes to the joined journal like any dose, so the device asks.
    @Test
    func `A device holding only a session is asked before it joins`() throws {
        let context = try makeContext()
        context.insert(Session(startDate: .now))
        try context.save()
        #expect(try SyncJoinLocalData.hasRecords(in: context))
    }

    @Test
    func `A note, a My Meds item, a routine dose or a stock item each count as records`() throws {
        let note = try makeContext()
        note.insert(SessionNote(text: "Note"))
        #expect(try SyncJoinLocalData.hasRecords(in: note))

        let meds = try makeContext()
        meds.insert(DailyDoseItem(substance: "Caffeine", amount: 200))
        #expect(try SyncJoinLocalData.hasRecords(in: meds))

        let routine = try makeContext()
        routine.insert(RoutineOccurrence(substance: "Caffeine", route: .oral, dueDay: .now))
        #expect(try SyncJoinLocalData.hasRecords(in: routine))

        let stock = try makeContext()
        stock.insert(InventoryItem(substance: "Caffeine"))
        #expect(try SyncJoinLocalData.hasRecords(in: stock))
    }
}

@Suite("Sync join: what each side holds")
struct SyncJoinHoldingsTests {
    private let hostParty = party(identity(), "Mac")
    private let guestParty = party(identity(), "Pixel")
    private let hostNonce = Data(repeating: 8, count: 32)
    private let seed = Data(repeating: 7, count: 32)
    private let journal = UUID()
    private let onHost = SyncJoinHoldings(owner: "Kiri", entries: 412, sessions: 38, medications: 4, hasRecords: true)
    private let onGuest = SyncJoinHoldings(owner: "Ely", entries: 96, sessions: 11, medications: 0, hasRecords: true)

    /// Runs both machines over a slot, `offerSeen` and `revealSeen` standing for a relay that
    /// shows one side another message than the other posted. Answers each side's last step.
    private func run(
        host: SyncJoinHost, guest: SyncJoinGuest,
        offerSeen: (Data) throws -> Data = { $0 }, revealSeen: (Data) throws -> Data = { $0 },
    ) throws -> (host: SyncJoinStep, guest: SyncJoinStep) {
        var host = host, guest = guest
        let commit = try SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: guest.commit)
        _ = guest.receive(commit)
        guard case let .post(offer) = host.receive(commit) else { throw SyncJoinFailure.malformed }
        _ = host.receive(SyncJoinSlotMessage(number: 2, from: hostParty.mailbox, body: offer))
        let offered = try guest.receive(SyncJoinSlotMessage(number: 2, from: hostParty.mailbox, body: offerSeen(offer)))
        guard case let .post(reveal) = offered else { return (.wait, offered) }
        let guestStep = guest.receive(SyncJoinSlotMessage(number: 3, from: guestParty.mailbox, body: reveal))
        let hostStep = try host.receive(SyncJoinSlotMessage(number: 3, from: guestParty.mailbox, body: revealSeen(reveal)))
        return (hostStep, guestStep)
    }

    private func confirmations(
        _ steps: (host: SyncJoinStep, guest: SyncJoinStep),
    ) throws -> (host: SyncJoinConfirmation, guest: SyncJoinConfirmation) {
        guard case let .confirm(host) = steps.host, case let .confirm(guest) = steps.guest else {
            Issue.record("Expected both sides' words, got \(steps.host) and \(steps.guest)")
            throw SyncJoinFailure.malformed
        }
        return (host, guest)
    }

    private var plainTranscript: Data {
        SyncJoinCheck.transcript(
            old: hostParty, new: guestParty, journal: journal, oldNonce: hostNonce,
            nonce: SyncJoinHoldings.nonce(seed: seed, holdings: onGuest),
        )
    }

    @Test
    func `Both sides see what the other holds, and it is in the words`() throws {
        let seen = try confirmations(run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, holdings: onHost),
            guest: SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest),
        ))
        #expect(seen.host == seen.guest)
        #expect(seen.host.hostHoldings == onHost)
        #expect(seen.host.guestHoldings == onGuest)
        #expect(seen.host.mergesJournals)
        #expect(seen.host.ownersDiffer)
        #expect(seen.host.transcript != plainTranscript)
        #expect(seen.host.transcript == SyncJoinCheck.transcript(
            old: hostParty, new: guestParty, journal: journal, oldNonce: hostNonce,
            nonce: SyncJoinHoldings.nonce(seed: seed, holdings: onGuest), holdings: (old: onHost, new: onGuest),
        ))
    }

    @Test
    func `An old device that sends no holdings still completes, with both unknown`() throws {
        let seen = try confirmations(run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce),
            guest: SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest),
        ))
        #expect(seen.host == seen.guest)
        #expect(seen.guest.hostHoldings == nil && seen.guest.guestHoldings == nil)
        #expect(!seen.host.mergesJournals && !seen.host.ownersDiffer)
        #expect(seen.host.transcript == plainTranscript)
    }

    @Test
    func `A new device that sends no holdings still completes, with both unknown`() throws {
        let nonce = Data(repeating: 9, count: 32)
        let seen = try confirmations(run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, holdings: onHost),
            guest: SyncJoinGuest(me: guestParty, nonce: nonce),
        ))
        #expect(seen.host == seen.guest)
        #expect(seen.host.hostHoldings == nil && seen.host.guestHoldings == nil)
        #expect(seen.host.transcript == SyncJoinCheck.transcript(
            old: hostParty, new: guestParty, journal: journal, oldNonce: hostNonce, nonce: nonce,
        ))
    }

    @Test
    func `Messages without holdings carry no key for them, so an earlier build reads them`() throws {
        let nonce = Data(repeating: 9, count: 32)
        let offer = try #require(String(
            bytes: SyncJoinMessage.offer(hostParty, journal: journal, nonce: hostNonce).encoded, encoding: .utf8,
        ))
        let reveal = try #require(String(bytes: SyncJoinMessage.reveal(guestParty, nonce: nonce).encoded, encoding: .utf8))
        #expect(!offer.contains("holdings") && !reveal.contains("holdings"))
        let full = try SyncJoinMessage.offer(hostParty, journal: journal, nonce: hostNonce, holdings: onHost)
        #expect(try SyncJoinMessage.decode(full.encoded) == full)
    }

    @Test
    func `Holdings a relay rewrites in the reveal fail the commit`() throws {
        let other = SyncJoinHoldings(owner: "Kiri", entries: 0, sessions: 0, medications: 0, hasRecords: false)
        let steps = try run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, holdings: onHost),
            guest: SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest),
            revealSeen: { body in
                guard case let .reveal(party, nonce, proof, opened) = SyncJoinMessage.decode(body), let opened else {
                    throw SyncJoinFailure.malformed
                }
                return try SyncJoinMessage.reveal(
                    party, nonce: nonce, proof: proof, holdings: SyncJoinOpenedHoldings(holdings: other, seed: opened.seed),
                ).encoded
            },
        )
        #expect(steps.host == .fail(.commitMismatch))
    }

    @Test
    func `Holdings a relay strips from the reveal leave the two devices showing different words`() throws {
        let seen = try confirmations(run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, holdings: onHost),
            guest: SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest),
            revealSeen: { body in
                guard case let .reveal(party, nonce, proof, _) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
                return try SyncJoinMessage.reveal(party, nonce: nonce, proof: proof).encoded
            },
        ))
        #expect(seen.host.guestHoldings == nil)
        #expect(seen.guest.guestHoldings == onGuest)
        #expect(seen.host.transcript != seen.guest.transcript)
    }

    @Test
    func `Holdings a relay rewrites in the offer leave the two devices showing different words`() throws {
        let other = SyncJoinHoldings(owner: "Ely", entries: 1, sessions: 0, medications: 0, hasRecords: true)
        let seen = try confirmations(run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, holdings: onHost),
            guest: SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest),
            offerSeen: { body in
                guard case let .offer(party, journal, nonce, _) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
                return try SyncJoinMessage.offer(party, journal: journal, nonce: nonce, holdings: other).encoded
            },
        ))
        #expect(seen.guest.hostHoldings == other)
        #expect(seen.host.transcript != seen.guest.transcript)
    }

    /// The one thing a relay can do unseen: make a join read as one with an earlier build.
    @Test
    func `Holdings a relay strips from the offer leave both sides with none and the same words`() throws {
        let seen = try confirmations(run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, holdings: onHost),
            guest: SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest),
            offerSeen: { body in
                guard case let .offer(party, journal, nonce, _) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
                return try SyncJoinMessage.offer(party, journal: journal, nonce: nonce).encoded
            },
        ))
        #expect(seen.host == seen.guest)
        #expect(seen.host.hostHoldings == nil && seen.host.guestHoldings == nil)
    }

    @Test
    func `A reveal with holdings the old device never asked for is refused`() throws {
        let steps = try run(
            host: SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce),
            guest: SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest),
            revealSeen: { body in
                guard case let .reveal(party, nonce, proof, _) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
                return try SyncJoinMessage.reveal(
                    party, nonce: nonce, proof: proof, holdings: SyncJoinOpenedHoldings(holdings: onGuest, seed: seed),
                ).encoded
            },
        )
        #expect(steps.host == .fail(.malformed))
    }

    @Test
    func `A scanned code proves itself over the holdings too`() throws {
        let secret = Data(repeating: 0x2A, count: 16)
        var host = SyncJoinHost(me: hostParty, journal: journal, nonce: hostNonce, secret: secret, holdings: onHost)
        var guest = SyncJoinGuest(me: guestParty, seed: seed, holdings: onGuest, secret: secret)
        let commit = try SyncJoinSlotMessage(number: 1, from: guestParty.mailbox, body: guest.commit)
        _ = guest.receive(commit)
        guard case let .post(offer) = host.receive(commit) else { Issue.record("No offer"); return }
        let offered = SyncJoinSlotMessage(number: 2, from: hostParty.mailbox, body: offer)
        _ = host.receive(offered)
        guard case let .post(reveal) = guest.receive(offered) else { Issue.record("No reveal"); return }
        let revealed = SyncJoinSlotMessage(number: 3, from: guestParty.mailbox, body: reveal)
        _ = guest.receive(revealed)
        guard case let .post(proof) = host.receive(revealed) else { Issue.record("No proof"); return }
        let proved = SyncJoinSlotMessage(number: 4, from: hostParty.mailbox, body: proof)
        guard case let .confirm(onHostSide) = host.receive(proved), case let .confirm(onGuestSide) = guest.receive(proved) else {
            Issue.record("The proofs did not check out"); return
        }
        #expect(onHostSide == onGuestSide)
        #expect(onHostSide.scanned && onHostSide.mergesJournals)
        #expect(onGuestSide.hostHoldings == onHost)
    }

    @Test
    func `Owners differ only when both are named and the names do not look alike`() {
        func holdings(_ owner: String) -> SyncJoinHoldings {
            SyncJoinHoldings(owner: owner, entries: 1, sessions: 0, medications: 0, hasRecords: true)
        }
        #expect(SyncJoinHoldings.ownersDiffer(holdings("Kiri"), holdings("Ely")))
        #expect(!SyncJoinHoldings.ownersDiffer(holdings("Kiri"), holdings("kiri")))
        #expect(!SyncJoinHoldings.ownersDiffer(holdings("Kiri"), holdings("")))
        #expect(!SyncJoinHoldings.ownersDiffer(holdings(""), holdings("")))
        #expect(!SyncJoinHoldings.ownersDiffer(holdings("Kiri"), nil))
    }

    @Test
    func `Holdings are cleaned as they are made, and counts outside their range are malformed`() throws {
        let made = SyncJoinHoldings(owner: "  Kiri\u{202E} ", entries: -4, sessions: 2, medications: .max, hasRecords: true)
        #expect(made.owner == "Kiri")
        #expect(made.entries == 0)
        #expect(made.medications == SyncJoinHoldings.maxCount)
        #expect(made.isWellFormed)

        let json = Data(#"{"owner":"Kiri","entries":-1,"sessions":0,"medications":0,"hasRecords":false}"#.utf8)
        #expect(try !JSONDecoder().decode(SyncJoinHoldings.self, from: json).isWellFormed)
    }

    @Test
    func `A store's holdings count its dose entries, sessions and daily medications`() throws {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = ModelContext(container)
        let empty = try SyncJoinLocalData.holdings(in: context, owner: "Kiri")
        #expect(empty == SyncJoinHoldings(owner: "Kiri", entries: 0, sessions: 0, medications: 0, hasRecords: false))

        context.insert(DoseEntry(substance: "Caffeine", amount: 100))
        context.insert(DoseEntry(substance: "Caffeine", amount: 50))
        context.insert(Session(startDate: .now))
        context.insert(DailyDoseItem(substance: "Caffeine", amount: 200))
        try context.save()
        let held = try SyncJoinLocalData.holdings(in: context, owner: "Kiri")
        #expect(held == SyncJoinHoldings(owner: "Kiri", entries: 2, sessions: 1, medications: 1, hasRecords: true))
    }
}
