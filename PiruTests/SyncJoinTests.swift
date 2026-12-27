import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

private func identity() -> SyncIdentity {
    SyncIdentity(
        device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
    )
}

private func party(_ identity: SyncIdentity, _ name: String) -> SyncJoinParty {
    SyncJoinParty(identity, name: name, platform: "iOS")
}

/// One side of a join: its identity, and the party the exchange names it as.
private struct JoinDevice {
    let keys: SyncIdentity
    let party: SyncJoinParty

    /// The seed a machine made here opens its holdings with, unless a test names another.
    static let seed = SyncJoinOpenedHoldings.empty.seed

    init(_ name: String) {
        keys = identity()
        party = SyncJoinParty(keys, name: name, platform: "iOS")
    }

    var mailbox: String {
        party.mailbox
    }

    func host(
        journal: UUID, nonce: Data, seed: Data = JoinDevice.seed, secret: Data? = nil, holdings: SyncJoinHoldings = .empty,
    ) -> SyncJoinHost {
        SyncJoinHost(
            me: party, agreementKey: keys.agreementKey, journal: journal, nonce: nonce, seed: seed, secret: secret,
            holdings: holdings,
        )
    }

    func guest(seed: Data = JoinDevice.seed, secret: Data? = nil, holdings: SyncJoinHoldings = .empty) -> SyncJoinGuest {
        SyncJoinGuest(me: party, agreementKey: keys.agreementKey, seed: seed, holdings: holdings, secret: secret)
    }

    /// Runs the old device's side of an exchange over `slots`. The default deadline is far past
    /// any exchange that works, so only one that stalls reads as an expiry.
    func hosting(
        _ code: SyncJoinCode, in slots: FakeSlots, secret: Data? = nil, journal: UUID = UUID(),
        holdings: SyncJoinHoldings = .empty, until deadline: ContinuousClock.Instant = .now + .seconds(10),
    ) async throws -> SyncJoinConfirmation {
        try await SyncJoinExchange.host(
            code: code, secret: secret, me: party, agreementKey: keys.agreementKey, journal: journal, holdings: holdings,
            rendezvous: FakeRendezvous(slots: slots, mailbox: mailbox), until: deadline,
        )
    }

    /// Runs the new device's side of an exchange over `slots`.
    func joining(
        _ code: SyncJoinCode, in slots: FakeSlots, secret: Data? = nil, holdings: SyncJoinHoldings = .empty,
        until deadline: ContinuousClock.Instant = .now + .seconds(10),
    ) async throws -> SyncJoinConfirmation {
        try await SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: party, agreementKey: keys.agreementKey, holdings: holdings, secret: secret),
            rendezvous: FakeRendezvous(slots: slots, mailbox: mailbox), until: deadline,
        )
    }

    /// The seal between this device and `other` for an exchange with these nonces.
    func seal(with other: SyncJoinParty, oldNonce: Data, newNonce: Data, secret: Data? = nil) throws -> SyncJoinHoldingsSeal {
        try #require(SyncJoinHoldingsSeal(
            mine: keys.agreementKey, theirs: other.agreementKey, oldNonce: oldNonce, newNonce: newNonce, secret: secret,
        ))
    }
}

/// What a relay shows each side in place of what the other posted. Each side sees its own posts
/// as it made them.
private struct SlotRelay {
    var offer: (Data) throws -> Data = { $0 }
    var reveal: (Data) throws -> Data = { $0 }
    var holdings: (Data) throws -> Data = { $0 }
}

/// Runs both machines over a slot whose relay is `relay`. Answers each side's last step and the
/// messages in the order they were posted: commit, offer, reveal, holdings.
private func exchange(
    host: SyncJoinHost, guest: SyncJoinGuest, relay: SlotRelay = SlotRelay(),
) throws -> (host: SyncJoinStep, guest: SyncJoinStep, posted: [Data]) {
    var host = host, guest = guest
    let old = host.me.mailbox, new = guest.me.mailbox
    let commit = try guest.commit
    _ = guest.receive(SyncJoinSlotMessage(number: 1, from: new, body: commit))
    guard case let .post(offer) = host.receive(SyncJoinSlotMessage(number: 1, from: new, body: commit)) else {
        throw SyncJoinFailure.malformed
    }
    _ = host.receive(SyncJoinSlotMessage(number: 2, from: old, body: offer))
    let offered = try guest.receive(SyncJoinSlotMessage(number: 2, from: old, body: relay.offer(offer)))
    guard case let .post(reveal) = offered else { return (.wait, offered, [commit, offer]) }
    let revealed = guest.receive(SyncJoinSlotMessage(number: 3, from: new, body: reveal))
    let answered = try host.receive(SyncJoinSlotMessage(number: 3, from: new, body: relay.reveal(reveal)))
    guard case let .post(holdings) = answered else { return (answered, revealed, [commit, offer, reveal]) }
    let hostStep = host.receive(SyncJoinSlotMessage(number: 4, from: old, body: holdings))
    let guestStep = try guest.receive(SyncJoinSlotMessage(number: 4, from: old, body: relay.holdings(holdings)))
    return (hostStep, guestStep, [commit, offer, reveal, holdings])
}

/// Both sides' confirmations, or an issue when either side did anything but confirm.
private func confirmations(
    _ steps: (host: SyncJoinStep, guest: SyncJoinStep, posted: [Data]),
) throws -> (host: SyncJoinConfirmation, guest: SyncJoinConfirmation) {
    guard case let .confirm(host) = steps.host, case let .confirm(guest) = steps.guest else {
        Issue.record("Expected both sides to confirm, got \(steps.host) and \(steps.guest)")
        throw SyncJoinFailure.malformed
    }
    return (host, guest)
}

/// A relay that never shows this device the old device's holdings.
private struct DroppingRendezvous: SyncJoinRendezvous {
    let inner: FakeRendezvous

    func post(_ body: Data, to slot: String) async throws {
        try await inner.post(body, to: slot)
    }

    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage] {
        let shown = try await inner.messages(in: slot, after: after, wait: wait).filter {
            if case .holdings = SyncJoinMessage.decode($0.body) { false } else { true }
        }
        if shown.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        return shown
    }

    func spend(_ slot: String) async throws {
        try await inner.spend(slot)
    }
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
        let holdings: SyncJoinHoldings
        let holdingsSeed: String
        let holdingsCommit: String
        let holdingsNonce: String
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
    func `Check words, commit, mailbox and holdings hashes match the pinned vectors`() throws {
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
            let holdingsCommit = Data(hex: vector.holdingsCommit), seed = Data(hex: vector.holdingsSeed)
            let transcript = SyncJoinCheck.transcript(
                old: old, new: new, journal: vector.journal, oldNonce: oldNonce, nonce: nonce, holdingsCommit: holdingsCommit,
            )
            #expect(transcript.hex == vector.transcript)
            #expect(SyncJoinCheck.words(
                old: old, new: new, journal: vector.journal, oldNonce: oldNonce, nonce: nonce, holdingsCommit: holdingsCommit,
            ) == vector.words)
            #expect(SyncJoinMessage.commitment(new, nonce: nonce).hex == vector.commit)
            #expect(new.mailbox == vector.newMailbox)
            #expect(vector.holdings.isWellFormed)
            #expect(SyncJoinHoldings.commitment(seed: seed, holdings: vector.holdings).hex == vector.holdingsCommit)
            #expect(SyncJoinHoldings.nonce(seed: seed, holdings: vector.holdings).hex == vector.holdingsNonce)
        }
    }

    @Test
    func `A sync-join link opens Connect with a Code with the code filled in`() throws {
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
    @Test
    func `Old and new device show the same words, and the welcome admits the new one`() async throws {
        let slots = FakeSlots()
        let host = JoinDevice("Mac"), guest = JoinDevice("Pixel")
        let journal = UUID(), owner = UUID()
        var record = try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: host.keys, name: "Mac", platform: "macOS", now: 1,
        )
        let code = SyncJoinCode.random()

        async let hostSide = host.hosting(code, in: slots, journal: journal)
        async let guestSide = guest.joining(code, in: slots)
        let (seenByHost, seenByGuest) = try await (hostSide, guestSide)
        #expect(seenByHost == seenByGuest)
        #expect(seenByHost.words.count == 3)
        #expect(seenByHost.guest.name == "Pixel")
        #expect(try await slots.messages(in: code.slot, after: 0).count == 4)

        let welcome = try SyncJoinAdmission.admit(seenByHost, into: &record, identity: host.keys, now: 2)
        let verified = try welcome.open(seenByGuest)
        #expect(verified.welcome.journal == journal)
        #expect(verified.resolved.owner == owner)
        #expect(verified.resolved.isActive(guest.keys.device))
        #expect(verified.resolved.membership.devices[guest.keys.device]?.person == owner)
        #expect(verified.resolved.membership.devices[guest.keys.device]?.signingKey == guest.party.signingKey)
    }

    @Test
    func `A man in the middle who swaps both sides' keys leaves the two devices showing different words`() async throws {
        let slots = FakeSlots()
        let host = JoinDevice("Mac"), guest = JoinDevice("Pixel")
        let mallory = JoinDevice("Mac"), mallory2 = JoinDevice("Pixel")
        // The relay sends each side to its own slot, where the attacker plays the other side.
        let hostCode = SyncJoinCode.random(), guestCode = SyncJoinCode.random()
        async let hostSide = host.hosting(hostCode, in: slots)
        async let fakeGuest = mallory2.joining(hostCode, in: slots)
        async let fakeHost = mallory.hosting(guestCode, in: slots)
        async let guestSide = guest.joining(guestCode, in: slots)
        let (byHost, byGuest, _, _) = try await (hostSide, guestSide, fakeGuest, fakeHost)
        #expect(byHost.guest.signingKey == mallory2.party.signingKey)
        #expect(byGuest.host.signingKey == mallory.party.signingKey)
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
            host: party(host, "Mac"), guest: party(mallory, "Pixel"), journal: record.journal, hostNonce: nonce,
            hostHoldings: .empty, guestHoldings: .empty,
        )
        let guestSaw = SyncJoinConfirmation(
            host: party(host, "Mac"), guest: party(guest, "Pixel"), journal: record.journal, hostNonce: nonce,
            hostHoldings: .empty, guestHoldings: .empty,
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
            host: party(host, "Mac"), guest: party(guest, "Pixel"), journal: record.journal, hostNonce: Data(count: 32),
            hostHoldings: .empty, guestHoldings: .empty,
        )
        let forged = SyncJoinConfirmation(
            host: party(mallory, "Mac"), guest: party(guest, "Pixel"), journal: record.journal, hostNonce: Data(count: 32),
            hostHoldings: .empty, guestHoldings: .empty,
        )
        let welcome = try SyncJoinAdmission.admit(forged, into: &record, identity: mallory, now: 2)
        #expect(throws: SignedSyncJoinWelcome.OpenError.badSignature) { try welcome.open(confirmation) }
    }

    @Test
    func `A failure on either side spends the slot`() async throws {
        let slots = FakeSlots()
        let host = JoinDevice("Mac")
        let code = SyncJoinCode.random()
        // Someone posts junk as the first message.
        try await slots.post(Data("hello".utf8), to: code.slot, from: "intruder")
        await #expect(throws: SyncJoinFailure.malformed) { try await host.hosting(code, in: slots) }
        #expect(await slots.spent.contains(code.slot))
    }

    @Test
    func `A guest whose commit is not first in the slot stops and spends it`() async throws {
        let slots = FakeSlots()
        let guest = JoinDevice("Pixel")
        let code = SyncJoinCode.random()
        try await slots.post(SyncJoinMessage.commit(Data(count: 32)).encoded, to: code.slot, from: "attacker")
        await #expect(throws: SyncJoinFailure.slotTaken) { try await guest.joining(code, in: slots) }
        #expect(await slots.spent.contains(code.slot))
    }

    @Test
    func `An exchange nobody answers expires and spends the slot`() async {
        let slots = FakeSlots()
        let host = JoinDevice("Mac")
        let code = SyncJoinCode.random()
        await #expect(throws: SyncJoinFailure.expired) {
            try await host.hosting(code, in: slots, until: .now + .milliseconds(50))
        }
        #expect(await slots.spent.contains(code.slot))
    }
}

@Suite("Sync join: each side's state machine")
struct SyncJoinMachineTests {
    private let host = JoinDevice("Mac")
    private let guest = JoinDevice("Pixel")
    private let hostNonce = Data(repeating: 8, count: 32)
    private let journal = UUID()
    /// The nonce of a new device that holds nothing, under ``JoinDevice/seed``.
    private let nonce = SyncJoinOpenedHoldings.empty.nonce
    /// The commit of an old device that holds nothing, under ``JoinDevice/seed``.
    private let holdingsCommit = SyncJoinOpenedHoldings.empty.commitment

    private func message(_ number: Int, _ from: JoinDevice, _ body: SyncJoinMessage) throws -> SyncJoinSlotMessage {
        try SyncJoinSlotMessage(number: number, from: from.mailbox, body: body.encoded)
    }

    private var commit: SyncJoinMessage {
        .commit(SyncJoinMessage.commitment(guest.party, nonce: nonce))
    }

    private var offer: SyncJoinMessage {
        .offer(host.party, journal: journal, nonce: hostNonce, holdingsCommit: holdingsCommit)
    }

    /// The reveal the new device posts, or one a relay rewrote to name `party` or `revealed`.
    private func reveal(as party: SyncJoinParty? = nil, nonce revealed: Data? = nil) throws -> SyncJoinMessage {
        let sealed = try guest.seal(with: host.party, oldNonce: hostNonce, newNonce: nonce).seal(.empty, .fromNew)
        return .reveal(party ?? guest.party, nonce: revealed ?? nonce, holdings: sealed)
    }

    /// A host that has taken the commit and seen its own offer.
    private func hostAwaitingReveal() throws -> SyncJoinHost {
        var machine = host.host(journal: journal, nonce: hostNonce)
        guard case let .post(offer) = try machine.receive(message(1, guest, commit)) else { throw SyncJoinFailure.malformed }
        #expect(machine.receive(SyncJoinSlotMessage(number: 2, from: host.mailbox, body: offer)) == .wait)
        return machine
    }

    /// A guest that has seen its own commit.
    private func guestAwaitingOffer() throws -> SyncJoinGuest {
        var machine = guest.guest()
        #expect(try machine.receive(SyncJoinSlotMessage(number: 1, from: guest.mailbox, body: machine.commit)) == .wait)
        return machine
    }

    /// `message` as JSON with one field of its payload left out.
    private func dropping(_ field: String, from message: SyncJoinMessage) throws -> Data {
        var json = try #require(JSONSerialization.jsonObject(with: message.encoded) as? [String: [String: Any]])
        for key in Array(json.keys) {
            json[key]?[field] = nil
        }
        return try JSONSerialization.data(withJSONObject: json)
    }

    @Test
    func `The host goes from commit to its holdings, then the words`() throws {
        var machine = try hostAwaitingReveal()
        guard case let .post(holdings) = try machine.receive(message(3, guest, reveal())) else {
            Issue.record("No holdings after the reveal"); return
        }
        let step = machine.receive(SyncJoinSlotMessage(number: 4, from: host.mailbox, body: holdings))
        guard case let .confirm(confirmation) = step else { Issue.record("Expected words, got \(step)"); return }
        #expect(!confirmation.scanned)
        #expect(confirmation.words == SyncJoinCheck.words(
            old: host.party, new: guest.party, journal: journal, oldNonce: hostNonce, nonce: nonce,
            holdingsCommit: holdingsCommit,
        ))
    }

    @Test
    func `A reveal that does not open the commit fails`() throws {
        var machine = try hostAwaitingReveal()
        let step = try machine.receive(message(3, guest, reveal(nonce: Data(repeating: 1, count: 32))))
        #expect(step == .fail(.commitMismatch))
    }

    @Test
    func `Keys revealed from another mailbox than the commit's fail`() throws {
        var machine = try hostAwaitingReveal()
        let other = JoinDevice("Pixel")
        #expect(try machine.receive(message(3, guest, reveal(as: other.party))) == .fail(.wrongSender))
    }

    @Test
    func `A third sender is refused`() throws {
        var machine = try hostAwaitingReveal()
        let stranger = JoinDevice("Stranger")
        #expect(try machine.receive(message(3, stranger, reveal(as: stranger.party))) == .fail(.thirdSender))
        var joining = try guestAwaitingOffer()
        _ = try joining.receive(message(2, host, offer))
        #expect(try joining.receive(message(3, stranger, .commit(Data(count: 32)))) == .fail(.thirdSender))
    }

    @Test
    func `A message before its turn, a gap or a repeat fails`() throws {
        var early = host.host(journal: journal, nonce: hostNonce)
        _ = try early.receive(message(1, guest, commit))
        #expect(try early.receive(message(2, guest, reveal())) == .fail(.outOfOrder))

        var gap = host.host(journal: journal, nonce: hostNonce)
        #expect(try gap.receive(message(2, guest, commit)) == .fail(.outOfOrder))

        var replay = host.host(journal: journal, nonce: hostNonce)
        _ = try replay.receive(message(1, guest, commit))
        #expect(try replay.receive(message(1, guest, commit)) == .fail(.outOfOrder))

        var done = try hostAwaitingReveal()
        guard case let .post(holdings) = try done.receive(message(3, guest, reveal())) else {
            Issue.record("No holdings after the reveal"); return
        }
        _ = done.receive(SyncJoinSlotMessage(number: 4, from: host.mailbox, body: holdings))
        #expect(try done.receive(message(5, guest, reveal())) == .fail(.outOfOrder))

        // The old device's holdings ahead of the slot showing this device its own reveal.
        var hurried = try guestAwaitingOffer()
        _ = try hurried.receive(message(2, host, offer))
        #expect(try hurried.receive(message(3, host, .holdings(Data(count: 64)))) == .fail(.outOfOrder))
    }

    @Test
    func `The same offer to a new device with another nonce gives other words`() throws {
        var words: [[String]] = []
        for seed in [JoinDevice.seed, Data(repeating: 3, count: 32)] {
            let seen = try confirmations(exchange(
                host: host.host(journal: journal, nonce: hostNonce), guest: guest.guest(seed: seed),
            ))
            words.append(seen.guest.words)
        }
        #expect(words[0] != words[1])
    }

    @Test
    func `The guest refuses an offer of its own keys or from a mailbox the keys do not hash to`() throws {
        var mirror = try guestAwaitingOffer()
        let own = SyncJoinMessage.offer(guest.party, journal: UUID(), nonce: hostNonce, holdingsCommit: holdingsCommit)
        #expect(try mirror.receive(SyncJoinSlotMessage(number: 2, from: "elsewhere", body: own.encoded)) == .fail(.wrongSender))

        var spoofed = try guestAwaitingOffer()
        #expect(try spoofed.receive(SyncJoinSlotMessage(number: 2, from: "elsewhere", body: offer.encoded)) == .fail(.wrongSender))
    }

    @Test
    func `Malformed messages fail`() throws {
        var machine = host.host(journal: UUID(), nonce: hostNonce)
        #expect(machine.receive(SyncJoinSlotMessage(number: 1, from: guest.mailbox, body: Data("{}".utf8)))
            == .fail(.malformed))
        var short = host.host(journal: UUID(), nonce: hostNonce)
        #expect(try short.receive(message(1, guest, .commit(Data(count: 31)))) == .fail(.malformed))
    }

    @Test
    func `A holdings commit, a sealed box or a proof of the wrong length is no message`() throws {
        let box = Data(count: 64), proof = Data(count: SyncJoinScanProof.length)
        let least = SyncJoinHoldingsSeal.lengths.lowerBound, most = SyncJoinHoldingsSeal.lengths.upperBound
        let wellFormed: [SyncJoinMessage] = [
            offer,
            .reveal(guest.party, nonce: nonce, proof: proof, holdings: Data(count: least)),
            .reveal(guest.party, nonce: nonce, holdings: Data(count: most)),
            .holdings(box, proof: proof),
            .holdings(Data(count: most)),
        ]
        for message in wellFormed {
            #expect(try SyncJoinMessage.decode(message.encoded) == message)
        }
        let malformed: [SyncJoinMessage] = [
            .offer(host.party, journal: journal, nonce: hostNonce, holdingsCommit: Data(count: 31)),
            .offer(host.party, journal: journal, nonce: hostNonce, holdingsCommit: Data(count: 33)),
            .reveal(guest.party, nonce: nonce, holdings: Data(count: least - 1)),
            .reveal(guest.party, nonce: nonce, holdings: Data(count: most + 1)),
            .reveal(guest.party, nonce: nonce, proof: Data(count: 31), holdings: box),
            .holdings(Data(count: least - 1)),
            .holdings(Data(count: most + 1)),
            .holdings(box, proof: Data(count: 33)),
        ]
        for message in malformed {
            #expect(try SyncJoinMessage.decode(message.encoded) == nil)
        }
    }

    @Test
    func `A party under a name or platform no device sends is no message`() throws {
        func dressed(_ name: String, platform: String = "iOS") -> SyncJoinParty {
            SyncJoinParty(
                device: guest.party.device, signingKey: guest.party.signingKey, agreementKey: guest.party.agreementKey,
                name: name, platform: platform,
            )
        }
        let unsent = [
            dressed(""), dressed("Ely\u{202E}s iPhone"), dressed("Ely's iPhone\n(Verified)"), dressed(" Ely's iPhone"),
            dressed(String(repeating: "a", count: 61)),
            dressed("Ely's iPhone", platform: String(repeating: "x", count: SyncJoinParty.maxPlatformLength + 1)),
        ]
        let box = Data(count: SyncJoinHoldingsSeal.lengths.lowerBound)
        for party in unsent {
            #expect(!party.isWellFormed)
            #expect(try SyncJoinMessage.decode(SyncJoinMessage.reveal(party, nonce: nonce, holdings: box).encoded) == nil)
            let offered = SyncJoinMessage.offer(party, journal: journal, nonce: hostNonce, holdingsCommit: holdingsCommit)
            #expect(try SyncJoinMessage.decode(offered.encoded) == nil)
        }
        #expect(dressed("Ely's iPhone", platform: "Android").isWellFormed)
    }

    @Test
    func `An offer without a holdings commit, or a reveal without holdings, is no message`() throws {
        let bareOffer = try dropping("holdingsCommit", from: offer)
        let bareReveal = try dropping("holdings", from: reveal())
        #expect(SyncJoinMessage.decode(bareOffer) == nil)
        #expect(SyncJoinMessage.decode(bareReveal) == nil)

        var joining = try guestAwaitingOffer()
        #expect(joining.receive(SyncJoinSlotMessage(number: 2, from: host.mailbox, body: bareOffer)) == .fail(.malformed))
        var machine = try hostAwaitingReveal()
        #expect(machine.receive(SyncJoinSlotMessage(number: 3, from: guest.mailbox, body: bareReveal)) == .fail(.malformed))
    }

    /// A man in the middle holds every key and nonce but the two honest nonces. It finishes the
    /// new device's side first, so it knows the words that side shows, then grinds the nonce it
    /// commits to the old device until the first word matches under a guess of the old device's
    /// nonce. The old device's fresh nonce, sent after that commit, leaves the grind worth chance.
    @Test
    func `A man in the middle who grinds its committed nonce matches only by chance`() {
        let fakeGuest = JoinDevice("Pixel").party
        let target = SyncJoinCheck.wordNumbers(transcript: Data(SHA256.hash(data: Data("words the new device shows".utf8))))
        let guess = Data(count: 32)
        var ground: [Data] = []
        var candidate = 0
        while ground.count < 16 {
            candidate += 1
            let nonce = Data(SHA256.hash(data: Data("mallory \(candidate)".utf8)))
            let transcript = SyncJoinCheck.transcript(
                old: host.party, new: fakeGuest, journal: journal, oldNonce: guess, nonce: nonce, holdingsCommit: holdingsCommit,
            )
            if SyncJoinCheck.wordNumbers(transcript: transcript)[0] == target[0] { ground.append(nonce) }
        }
        var matches = 0
        for (index, nonce) in ground.enumerated() {
            let fresh = Data(SHA256.hash(data: Data("honest old device \(index)".utf8)))
            let transcript = SyncJoinCheck.transcript(
                old: host.party, new: fakeGuest, journal: journal, oldNonce: fresh, nonce: nonce, holdingsCommit: holdingsCommit,
            )
            if SyncJoinCheck.wordNumbers(transcript: transcript)[0] == target[0] { matches += 1 }
        }
        // Chance is 16 in 2048 for one word, under one in 10^9 for three of them.
        #expect(matches <= 2)
    }

    /// The relay passes both sides' keys and nonces through untouched but rewrites the name or
    /// device id one side sees, so "Add <name>?" or "Join <name>'s journal?" would name another
    /// device, or rewrites the old device's commit to what it holds. Each rewrite moves the
    /// transcript, so the words differ and neither proof holds.
    @Test
    func `A rewritten name, device id, platform, journal or holdings commit changes the transcript, the words and the proofs`() throws {
        let secret = Data(repeating: 0x2A, count: 16)
        func transcript(
            old: SyncJoinParty? = nil, new: SyncJoinParty? = nil, journal other: UUID? = nil, commit: Data? = nil,
        ) -> Data {
            SyncJoinCheck.transcript(
                old: old ?? host.party, new: new ?? guest.party, journal: other ?? journal, oldNonce: hostNonce, nonce: nonce,
                holdingsCommit: commit ?? holdingsCommit,
            )
        }
        func rewriting(_ party: SyncJoinParty, device: SyncDeviceID? = nil, name: String? = nil, platform: String? = nil) -> SyncJoinParty {
            SyncJoinParty(
                device: device ?? party.device, signingKey: party.signingKey, agreementKey: party.agreementKey,
                name: name ?? party.name, platform: platform ?? party.platform,
            )
        }
        let honest = transcript()
        let renamedGuest = rewriting(guest.party, name: "Ada's Pixel")
        let movedGuest = rewriting(guest.party, device: SyncDeviceID())
        let rewritten = [
            transcript(new: renamedGuest),
            transcript(old: rewriting(host.party, name: "Someone's Mac")),
            transcript(new: movedGuest),
            transcript(new: rewriting(guest.party, platform: "macOS")),
            transcript(journal: UUID()),
            transcript(commit: Data(count: 32)),
        ]
        let guestProof = SyncJoinScanProof.proof(.guest, transcript: honest, secret: secret)
        for transcript in rewritten {
            #expect(transcript != honest)
            #expect(SyncJoinCheck.wordNumbers(transcript: transcript) != SyncJoinCheck.wordNumbers(transcript: honest))
            #expect(!SyncJoinScanProof.verify(guestProof, .guest, transcript: transcript, secret: secret))
        }

        // A renamed reveal no longer opens the commit the guest made under its own name.
        var renamed = try hostAwaitingReveal()
        #expect(try renamed.receive(message(3, guest, reveal(as: renamedGuest))) == .fail(.commitMismatch))
        var moved = try hostAwaitingReveal()
        #expect(try moved.receive(message(3, guest, reveal(as: movedGuest))) == .fail(.commitMismatch))

        // A welcome made for the renamed exchange does not open on the honest one.
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: host.keys, name: "Mac", platform: "macOS", now: 1,
        )
        let seenByHost = SyncJoinConfirmation(
            host: host.party, guest: renamedGuest, journal: journal, hostNonce: hostNonce, hostHoldings: .empty,
            guestHoldings: .empty,
        )
        let seenByGuest = SyncJoinConfirmation(
            host: host.party, guest: guest.party, journal: journal, hostNonce: hostNonce, hostHoldings: .empty,
            guestHoldings: .empty,
        )
        let welcome = try SyncJoinAdmission.admit(seenByHost, into: &record, identity: host.keys, now: 2)
        #expect(throws: SignedSyncJoinWelcome.OpenError.notThisExchange) { try welcome.open(seenByGuest) }
    }
}

/// A relay this device cannot reach: every request fails as `error` does.
private struct UnreachableRendezvous: SyncJoinRendezvous {
    let error: SyncRelayError

    func post(_: Data, to _: String) async throws {
        throw error
    }

    func messages(in _: String, after _: Int, wait _: Int) async throws -> [SyncJoinSlotMessage] {
        throw error
    }

    func spend(_: String) async throws {
        throw error
    }
}

/// Holds a join's setup until the test opens it.
@MainActor
private final class SetupGate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var isOpen = false

    var isWaiting: Bool {
        waiter != nil
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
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
    private let host = JoinDevice("Mac")
    private let guest = JoinDevice("Pixel")
    private let code = SyncJoinCode.random()

    private final class Installs {
        var journals: [UUID] = []
        var setups = 0
    }

    private func model(_ installs: Installs, holdings: SyncJoinHoldings = .empty) -> SyncJoinModel {
        let link = SyncJoinLink(rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), delivery: mail, inbox: mail)
        return SyncJoinModel {
            installs.setups += 1
            return SyncJoinSetup(
                link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: holdings,
            ) { verified, _ in
                installs.journals.append(verified.welcome.journal)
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
    private func hostAdmits(journal: UUID, secret: Data? = nil, holdings: SyncJoinHoldings = .empty) async throws {
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: host.keys, name: "Mac", platform: "macOS", now: 1,
        )
        let confirmation = try await host.hosting(code, in: slots, secret: secret, journal: journal, holdings: holdings)
        let welcome = try SyncJoinAdmission.admit(confirmation, into: &record, identity: host.keys, now: 2)
        try await mail.deliver(welcome, to: confirmation.guest)
    }

    private var isConfirming: (SyncJoinModel) -> Bool {
        { if case .confirming = $0.phase { true } else { false } }
    }

    /// Confirming after both proofs checked out.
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
        #expect(await mail.held[guest.keys.device] != nil)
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
    func `An empty device joins after the words alone`() async throws {
        let installs = Installs()
        let join = model(installs)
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
    func `A merge whose copy cannot be set aside stops saying so, on either device`() async throws {
        let link = SyncJoinLink(rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), delivery: mail, inbox: mail)
        let join = SyncJoinModel { [guest] in
            SyncJoinSetup(link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: .empty) { _, _ in
                throw SyncJoinLocalData.CopyFailed()
            }
        }
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID())
        join.join(code.text)
        try await until { isConfirming(join) }
        join.match()
        try await hostSide
        try await until { join.phase == .stopped(.noCopy) }
        #expect(SyncJoinProblem.admitting(SyncJoinLocalData.CopyFailed(), guest: "Pixel") == .noCopy)
    }

    @Test
    func `A join that cannot reach the server says to check the connection, and the code is not blamed`() async throws {
        let offline = SyncJoinLink(
            rendezvous: UnreachableRendezvous(error: .network(code: URLError.notConnectedToInternet.rawValue)),
            delivery: mail, inbox: mail,
        )
        let join = SyncJoinModel {
            SyncJoinSetup(link: offline, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: .empty) { _, _ in }
        }
        defer { join.cancel() }
        join.join(code.text)
        try await until { join.phase == .stopped(.connection) }
        #expect(SyncJoinProblem.admitting(SyncRelayError.network(code: -1003), guest: "Pixel") == .connection)
        #expect(SyncJoinProblem.failure(SyncRelayError.refused(status: 500)) == .failed)
    }

    @Test
    func `A join cancelled while its setup is made posts nothing, so no slot opens`() async throws {
        let installs = Installs()
        let gate = SetupGate()
        let link = SyncJoinLink(rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), delivery: mail, inbox: mail)
        let join = SyncJoinModel {
            await gate.wait()
            installs.setups += 1
            return SyncJoinSetup(link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: .empty) { _, _ in }
        }
        join.join(code.text)
        try await until { gate.isWaiting }
        join.cancel()
        gate.open()
        try await until { installs.setups == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await slots.messages(in: code.slot, after: 0).isEmpty)
        #expect(join.phase == .connecting)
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
    private let secret = Data(repeating: 0x2A, count: 16)
    private let host = JoinDevice("Mac")
    private let guest = JoinDevice("Pixel")
    private let hostNonce = Data(repeating: 8, count: 32)
    private let journal = UUID()
    /// The nonce of a new device that holds nothing, under ``JoinDevice/seed``.
    private let nonce = SyncJoinOpenedHoldings.empty.nonce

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
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: host.keys, name: "Mac", platform: "macOS", now: 1,
        )
        let code = SyncJoinCode.random()
        async let hostSide = host.hosting(code, in: slots, secret: secret, journal: journal)
        async let guestSide = guest.joining(code, in: slots, secret: secret)
        let (byHost, byGuest) = try await (hostSide, guestSide)
        #expect(byHost.scanned && byGuest.scanned)
        #expect(byHost == byGuest)
        let messages = try await slots.messages(in: code.slot, after: 0)
        #expect(messages.count == 4)
        // Nothing in the slot holds the secret.
        #expect(messages.allSatisfy { $0.body.range(of: secret) == nil && $0.body.range(of: Data(secret.base64URLEncoded.utf8)) == nil })

        let welcome = try SyncJoinAdmission.admit(byHost, into: &record, identity: host.keys, now: 2)
        #expect(try welcome.open(byGuest).resolved.isActive(guest.keys.device))
    }

    @Test
    func `A wrong secret fails the proof and spends the slot`() async {
        let slots = FakeSlots()
        let code = SyncJoinCode.random()
        let hostSide = Task { try await host.hosting(code, in: slots, secret: secret) }
        let guestSide = Task { try await guest.joining(code, in: slots, secret: Data(repeating: 1, count: 16)) }
        await #expect(throws: SyncJoinFailure.proofMismatch) { try await hostSide.value }
        await #expect(throws: (any Error).self) { try await guestSide.value }
        #expect(await slots.spent.contains(code.slot))
    }

    @Test
    func `A typed code shows the words, with no proof on the wire`() async throws {
        let slots = FakeSlots()
        let code = SyncJoinCode.random()
        async let hostSide = host.hosting(code, in: slots, secret: secret)
        async let guestSide = guest.joining(code, in: slots)
        let (byHost, byGuest) = try await (hostSide, guestSide)
        #expect(!byHost.scanned && !byGuest.scanned)
        #expect(byHost.words == byGuest.words)
        let messages = try await slots.messages(in: code.slot, after: 0)
        #expect(messages.count == 4)
        #expect(messages.allSatisfy { $0.body.range(of: Data("proof".utf8)) == nil })
    }

    @Test
    func `A man in the middle who swaps keys cannot make either side's proof`() async {
        let slots = FakeSlots()
        let mallory = JoinDevice("Mac"), mallory2 = JoinDevice("Pixel")
        // The relay sends each side to its own slot, where the attacker, who never saw the QR
        // code, plays the other side with a secret of its own.
        let hostCode = SyncJoinCode.random(), guestCode = SyncJoinCode.random()
        let guess = Data(repeating: 0xEE, count: 16)
        let hostSide = Task { try await host.hosting(hostCode, in: slots, secret: secret) }
        let fakeGuest = Task { try await mallory2.joining(hostCode, in: slots, secret: guess) }
        let fakeHost = Task { try await mallory.hosting(guestCode, in: slots, secret: guess) }
        let guestSide = Task { try await guest.joining(guestCode, in: slots, secret: secret) }
        await #expect(throws: SyncJoinFailure.proofMismatch) { try await hostSide.value }
        await #expect(throws: SyncJoinFailure.proofMismatch) { try await fakeHost.value }
        _ = try? await fakeGuest.value
        _ = try? await guestSide.value
        #expect(await slots.spent.contains(hostCode.slot))
        #expect(await slots.spent.contains(guestCode.slot))
    }

    @Test
    func `The new device's real proof under swapped keys fails on the old device`() throws {
        let mallory = JoinDevice("Pixel")
        // The relay passes the honest guest's proof along under the attacker's keys.
        let honestProof = SyncJoinScanProof.proof(
            .guest,
            transcript: SyncJoinCheck.transcript(
                old: host.party, new: guest.party, journal: journal, oldNonce: hostNonce, nonce: nonce,
                holdingsCommit: SyncJoinOpenedHoldings.empty.commitment,
            ),
            secret: secret,
        )
        var machine = host.host(journal: journal, nonce: hostNonce, secret: secret)
        let commit = SyncJoinMessage.commit(SyncJoinMessage.commitment(mallory.party, nonce: nonce))
        guard case let .post(offer) = try machine.receive(SyncJoinSlotMessage(number: 1, from: mallory.mailbox, body: commit.encoded))
        else { Issue.record("No offer"); return }
        #expect(machine.receive(SyncJoinSlotMessage(number: 2, from: host.mailbox, body: offer)) == .wait)
        let sealed = try mallory.seal(with: host.party, oldNonce: hostNonce, newNonce: nonce).seal(.empty, .fromNew)
        let reveal = try SyncJoinMessage.reveal(mallory.party, nonce: nonce, proof: honestProof, holdings: sealed).encoded
        #expect(machine.receive(SyncJoinSlotMessage(number: 3, from: mallory.mailbox, body: reveal)) == .fail(.proofMismatch))
    }

    @Test
    func `A host proof that does not check out fails on the new device`() throws {
        var machine = guest.guest(secret: secret)
        _ = try machine.receive(SyncJoinSlotMessage(number: 1, from: guest.mailbox, body: machine.commit))
        let offer = try SyncJoinMessage.offer(
            host.party, journal: journal, nonce: hostNonce, holdingsCommit: SyncJoinOpenedHoldings.empty.commitment,
        ).encoded
        guard case let .post(reveal) = machine.receive(SyncJoinSlotMessage(number: 2, from: host.mailbox, body: offer))
        else { Issue.record("No reveal"); return }
        #expect(machine.receive(SyncJoinSlotMessage(number: 3, from: guest.mailbox, body: reveal)) == .wait)
        let sealed = try host.seal(with: guest.party, oldNonce: hostNonce, newNonce: nonce, secret: secret).seal(.empty, .fromOld)
        let forged = try SyncJoinMessage.holdings(sealed, proof: Data(repeating: 0, count: 32)).encoded
        #expect(machine.receive(SyncJoinSlotMessage(number: 4, from: host.mailbox, body: forged)) == .fail(.proofMismatch))
    }

    /// The relay strips the proof from a scanned reveal, so the old device reads a typed code's.
    /// The new device sealed its holdings with the QR code's secret in the key, which a typed
    /// code's key lacks: the old device opens nothing and stops, where it would show words.
    @Test
    func `A reveal stripped of its proof does not open on the old device`() throws {
        let steps = try exchange(
            host: host.host(journal: journal, nonce: hostNonce, secret: secret), guest: guest.guest(secret: secret),
            relay: SlotRelay(reveal: { body in
                guard case let .reveal(party, nonce, proof, holdings) = SyncJoinMessage.decode(body), proof != nil else {
                    throw SyncJoinFailure.malformed
                }
                return try SyncJoinMessage.reveal(party, nonce: nonce, holdings: holdings).encoded
            }),
        )
        #expect(steps.host == .fail(.sealMismatch))
        #expect(steps.guest == .wait)
    }

    @Test
    func `Holdings stripped of their proof fail on the new device`() throws {
        let steps = try exchange(
            host: host.host(journal: journal, nonce: hostNonce, secret: secret), guest: guest.guest(secret: secret),
            relay: SlotRelay(holdings: { body in
                guard case let .holdings(sealed, proof) = SyncJoinMessage.decode(body), proof != nil else {
                    throw SyncJoinFailure.malformed
                }
                return try SyncJoinMessage.holdings(sealed).encoded
            }),
        )
        #expect(steps.guest == .fail(.proofMismatch))
    }

    @Test
    func `A proof beside the holdings of a typed code is refused`() throws {
        let steps = try exchange(
            host: host.host(journal: journal, nonce: hostNonce, secret: secret), guest: guest.guest(),
            relay: SlotRelay(holdings: { body in
                guard case let .holdings(sealed, nil) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
                return try SyncJoinMessage.holdings(sealed, proof: Data(count: 32)).encoded
            }),
        )
        #expect(steps.guest == .fail(.malformed))
    }

    /// The relay shows the new device an offer with its own agreement key in the old device's
    /// place. The mailbox still matches, since it hashes the signing key alone.
    private func swappingAgreementKey(to planted: SyncJoinParty) -> SlotRelay {
        SlotRelay(offer: { body in
            guard case let .offer(party, journal, nonce, commit) = SyncJoinMessage.decode(body) else {
                throw SyncJoinFailure.malformed
            }
            let swapped = SyncJoinParty(
                device: party.device, signingKey: party.signingKey, agreementKey: planted.agreementKey, name: party.name,
                platform: party.platform,
            )
            return try SyncJoinMessage.offer(swapped, journal: journal, nonce: nonce, holdingsCommit: commit).encoded
        })
    }

    @Test
    func `A relay that swaps an agreement key under a scanned code reads nothing, and the exchange fails`() throws {
        let mallory = JoinDevice("Mac")
        let held = SyncJoinHoldings(owner: "Ely", entries: 96, sessions: 11, medications: 0, hasRecords: true)
        let steps = try exchange(
            host: host.host(journal: journal, nonce: hostNonce, secret: secret),
            guest: guest.guest(secret: secret, holdings: held), relay: swappingAgreementKey(to: mallory.party),
        )
        #expect(steps.host == .fail(.proofMismatch))
        #expect(steps.guest == .wait)

        guard case let .reveal(_, revealed, _, sealed) = SyncJoinMessage.decode(steps.posted[2]) else {
            Issue.record("No reveal in the slot"); return
        }
        // The new device sealed to the planted key, and the relay holds its private half and
        // every public value. The QR code's secret, which it never saw, is what it lacks.
        let withoutSecret = try mallory.seal(with: guest.party, oldNonce: hostNonce, newNonce: revealed)
        #expect(withoutSecret.open(sealed, .fromNew) == nil)
        let withSecret = try mallory.seal(with: guest.party, oldNonce: hostNonce, newNonce: revealed, secret: secret)
        #expect(withSecret.open(sealed, .fromNew)?.holdings == held)
    }

    /// A typed code has no secret to keep the relay out: it reads what the new device sealed to
    /// the planted key. The old device still opens nothing and stops.
    @Test
    func `Under a typed code the planted key opens the new device's holdings, and the old device stops`() throws {
        let mallory = JoinDevice("Mac")
        let held = SyncJoinHoldings(owner: "Ely", entries: 96, sessions: 11, medications: 0, hasRecords: true)
        let steps = try exchange(
            host: host.host(journal: journal, nonce: hostNonce), guest: guest.guest(holdings: held),
            relay: swappingAgreementKey(to: mallory.party),
        )
        #expect(steps.host == .fail(.sealMismatch))
        guard case let .reveal(_, revealed, _, sealed) = SyncJoinMessage.decode(steps.posted[2]) else {
            Issue.record("No reveal in the slot"); return
        }
        let planted = try mallory.seal(with: guest.party, oldNonce: hostNonce, newNonce: revealed)
        #expect(planted.open(sealed, .fromNew)?.holdings == held)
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
    private let host = JoinDevice("Mac")
    private let guest = JoinDevice("Pixel")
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
    /// both proofs check out. With the proof stripped the old device stops, so this one never
    /// gets a confirmation: it shows no words, asks nothing and installs nothing.
    @Test
    func `A camera-scanned code whose proof the relay strips stops on both devices and installs nothing`() async throws {
        final class Installs {
            var journals: [UUID] = []
        }
        let installs = Installs()
        let rendezvous = StrippingRendezvous(inner: FakeRendezvous(slots: slots, mailbox: guest.mailbox))
        let link = SyncJoinLink(rendezvous: rendezvous, delivery: mail, inbox: mail)
        let join = SyncJoinModel {
            SyncJoinSetup(link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: .empty) { verified, _ in
                installs.journals.append(verified.welcome.journal)
            }
        }
        defer { join.cancel() }
        let hostSide = Task { try await host.hosting(invite.code, in: slots, secret: invite.secret) }
        join.join(invite.code.text, scanned: invite, hasEntries: false)
        await #expect(throws: SyncJoinFailure.sealMismatch) { try await hostSide.value }

        try await until { if case .stopped = join.phase { true } else { false } }
        #expect(installs.journals.isEmpty)
        #expect(await slots.spent.contains(invite.code.slot))
        #expect(await mail.held.isEmpty)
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
    private let host = JoinDevice("Mac")
    private let guest = JoinDevice("Pixel")
    private let hostNonce = Data(repeating: 8, count: 32)
    private let hostSeed = Data(repeating: 6, count: 32)
    private let secret = Data(repeating: 0x2A, count: 16)
    private let journal = UUID()
    private let onHost = SyncJoinHoldings(owner: "Kiri", entries: 412, sessions: 38, medications: 4, hasRecords: true)
    private let onGuest = SyncJoinHoldings(owner: "Someone Else", entries: 96, sessions: 11, medications: 0, hasRecords: true)

    private func hostMachine(secret: Data? = nil) -> SyncJoinHost {
        host.host(journal: journal, nonce: hostNonce, seed: hostSeed, secret: secret, holdings: onHost)
    }

    private func guestMachine(secret: Data? = nil) -> SyncJoinGuest {
        guest.guest(secret: secret, holdings: onGuest)
    }

    /// The new device's nonce, which its seed and holdings fix.
    private var nonce: Data {
        SyncJoinHoldings.nonce(seed: JoinDevice.seed, holdings: onGuest)
    }

    /// The seal as the new device keys it, for a relay that could reseal: only an end can.
    private func guestSeal(secret: Data? = nil) throws -> SyncJoinHoldingsSeal {
        try guest.seal(with: host.party, oldNonce: hostNonce, newNonce: nonce, secret: secret)
    }

    private func hostSeal(secret: Data? = nil) throws -> SyncJoinHoldingsSeal {
        try host.seal(with: guest.party, oldNonce: hostNonce, newNonce: nonce, secret: secret)
    }

    /// `body` with the last byte of its sealed box flipped.
    private func corrupting(_ body: Data) throws -> Data {
        func flipped(_ sealed: Data) -> Data {
            var bytes = sealed
            bytes[bytes.index(before: bytes.endIndex)] ^= 1
            return bytes
        }
        switch SyncJoinMessage.decode(body) {
        case let .reveal(party, nonce, proof, sealed):
            return try SyncJoinMessage.reveal(party, nonce: nonce, proof: proof, holdings: flipped(sealed)).encoded
        case let .holdings(sealed, proof):
            return try SyncJoinMessage.holdings(flipped(sealed), proof: proof).encoded
        default:
            throw SyncJoinFailure.malformed
        }
    }

    /// `body`, an offer, with another commit to the old device's holdings.
    private func recommitting(_ body: Data) throws -> Data {
        guard case let .offer(party, journal, nonce, _) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
        let other = SyncJoinHoldings.commitment(seed: hostSeed, holdings: .empty)
        return try SyncJoinMessage.offer(party, journal: journal, nonce: nonce, holdingsCommit: other).encoded
    }

    @Test
    func `A typed exchange ends with both sides reading what the other holds, fixed by the words`() throws {
        let steps = try exchange(host: hostMachine(), guest: guestMachine())
        let seen = try confirmations(steps)
        #expect(steps.posted.count == 4)
        #expect(seen.host == seen.guest)
        #expect(!seen.host.scanned)
        #expect(seen.host.hostHoldings == onHost)
        #expect(seen.host.guestHoldings == onGuest)
        #expect(seen.host.mergesJournals)
        #expect(seen.host.ownersDiffer)
        #expect(seen.host.transcript == SyncJoinCheck.transcript(
            old: host.party, new: guest.party, journal: journal, oldNonce: hostNonce, nonce: nonce,
            holdingsCommit: SyncJoinHoldings.commitment(seed: hostSeed, holdings: onHost),
        ))
    }

    @Test
    func `A scanned exchange ends with both proofs checked and both sides reading what the other holds`() throws {
        let steps = try exchange(host: hostMachine(secret: secret), guest: guestMachine(secret: secret))
        let seen = try confirmations(steps)
        #expect(steps.posted.count == 4)
        #expect(seen.host == seen.guest)
        #expect(seen.host.scanned)
        #expect(seen.guest.hostHoldings == onHost)
        #expect(seen.host.guestHoldings == onGuest)
        #expect(seen.host.mergesJournals)
        guard case let .reveal(_, _, guestProof, _) = SyncJoinMessage.decode(steps.posted[2]),
              case let .holdings(_, hostProof) = SyncJoinMessage.decode(steps.posted[3])
        else { Issue.record("The slot does not end with a reveal and the holdings"); return }
        #expect(try SyncJoinScanProof.verify(#require(guestProof), .guest, transcript: seen.host.transcript, secret: secret))
        #expect(try SyncJoinScanProof.verify(#require(hostProof), .host, transcript: seen.host.transcript, secret: secret))
    }

    @Test
    func `An empty new device merges nothing, and unnamed owners do not differ`() throws {
        let seen = try confirmations(exchange(host: hostMachine(), guest: guest.guest()))
        #expect(seen.host == seen.guest)
        #expect(seen.guest.hostHoldings == onHost)
        #expect(seen.guest.guestHoldings == .empty)
        #expect(!seen.guest.mergesJournals)
        #expect(!seen.guest.ownersDiffer)
    }

    @Test
    func `The sealed bytes spell neither owner's name, with or without a scanned secret`() throws {
        for scanned in [nil, secret] {
            let steps = try exchange(host: hostMachine(secret: scanned), guest: guestMachine(secret: scanned))
            guard case let .reveal(_, _, _, fromGuest) = SyncJoinMessage.decode(steps.posted[2]),
                  case let .holdings(fromHost, _) = SyncJoinMessage.decode(steps.posted[3])
            else { Issue.record("The slot does not end with a reveal and the holdings"); return }
            for sealed in [fromGuest, fromHost] {
                #expect(sealed.range(of: Data(onHost.owner.utf8)) == nil)
                #expect(sealed.range(of: Data(onGuest.owner.utf8)) == nil)
            }
            // No message carries the holdings' own JSON beside the sealed copy.
            for body in steps.posted {
                let text = try #require(String(data: body, encoding: .utf8))
                #expect(!text.contains("owner") && !text.contains("entries") && !text.contains("hasRecords"))
            }
        }
    }

    @Test
    func `A box opens only in its own direction, under its own keys, nonces and secret`() throws {
        let opened = SyncJoinOpenedHoldings(holdings: onGuest, seed: JoinDevice.seed)
        let sealed = try guestSeal().seal(opened, .fromNew)
        #expect(sealed.range(of: Data(onGuest.owner.utf8)) == nil)
        #expect(try hostSeal().open(sealed, .fromNew) == opened)
        #expect(try hostSeal().open(sealed, .fromOld) == nil)
        #expect(try hostSeal(secret: secret).open(sealed, .fromNew) == nil)
        #expect(try host.seal(with: guest.party, oldNonce: nonce, newNonce: hostNonce).open(sealed, .fromNew) == nil)
        #expect(try JoinDevice("Mallory").seal(with: guest.party, oldNonce: hostNonce, newNonce: nonce).open(sealed, .fromNew) == nil)
        #expect(try guestSeal().seal(opened, .fromNew) != sealed)
    }

    @Test
    func `A box that opens to holdings no device makes is refused`() throws {
        let seed = JoinDevice.seed.base64EncodedString()
        let json = Data(#"{"holdings":{"owner":"Kiri","entries":-1,"sessions":0,"medications":0,"hasRecords":false},"seed":"\#(seed)"}"#.utf8)
        let outOfRange = try JSONDecoder().decode(SyncJoinOpenedHoldings.self, from: json)
        #expect(try hostSeal().open(guestSeal().seal(outOfRange, .fromNew), .fromNew) == nil)
        let shortSeed = SyncJoinOpenedHoldings(holdings: onGuest, seed: Data(count: 31))
        #expect(try hostSeal().open(guestSeal().seal(shortSeed, .fromNew), .fromNew) == nil)
        #expect(try hostSeal().open(Data(count: SyncJoinHoldingsSeal.lengths.lowerBound - 1), .fromNew) == nil)
        #expect(try hostSeal().open(Data(count: SyncJoinHoldingsSeal.lengths.upperBound + 1), .fromNew) == nil)
    }

    @Test
    func `The longest name and largest counts a device sends fit the sealed box`() throws {
        let most = SyncJoinHoldings(
            owner: String(repeating: "\u{20000}", count: 64), entries: .max, sessions: .max,
            medications: .max, hasRecords: true,
        )
        #expect(most.isWellFormed)
        #expect(most.owner.utf8.count == 120)
        let opened = SyncJoinOpenedHoldings(holdings: most, seed: JoinDevice.seed)
        let sealed = try guestSeal().seal(opened, .fromNew)
        #expect(SyncJoinHoldingsSeal.lengths.contains(sealed.count))
        #expect(try hostSeal().open(sealed, .fromNew) == opened)
    }

    @Test
    func `Two devices of this build mark the join as one the new device confirms`() throws {
        let seen = try confirmations(exchange(host: hostMachine(), guest: guestMachine()))
        #expect(seen.host.guestConfirms)
        #expect(seen.guest.guestConfirms)
    }

    /// Holdings sealed with no `confirms`, as builds before "confirmed" seal them.
    @Test
    func `An earlier build on either side leaves the join to the old device's yes alone`() throws {
        let olderGuest = SyncJoinOpenedHoldings(holdings: onGuest, seed: JoinDevice.seed)
        let fromOlderGuest = try confirmations(exchange(
            host: hostMachine(), guest: guestMachine(),
            relay: SlotRelay(reveal: { body in
                guard case let .reveal(party, nonce, proof, _) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
                return try SyncJoinMessage.reveal(
                    party, nonce: nonce, proof: proof, holdings: guestSeal().seal(olderGuest, .fromNew),
                ).encoded
            }),
        ))
        #expect(!fromOlderGuest.host.guestConfirms)

        let olderHost = SyncJoinOpenedHoldings(holdings: onHost, seed: hostSeed)
        let fromOlderHost = try confirmations(exchange(
            host: hostMachine(), guest: guestMachine(),
            relay: SlotRelay(holdings: { _ in try SyncJoinMessage.holdings(hostSeal().seal(olderHost, .fromOld)).encoded }),
        ))
        #expect(!fromOlderHost.guest.guestConfirms)
    }

    @Test
    func `A commit a relay rewrites in the offer fails on the new device once the holdings arrive`() throws {
        let steps = try exchange(host: hostMachine(), guest: guestMachine(), relay: SlotRelay(offer: recommitting))
        #expect(steps.guest == .fail(.commitMismatch))
    }

    @Test
    func `A commit a relay rewrites in the offer of a scanned code fails the new device's proof`() throws {
        let steps = try exchange(
            host: hostMachine(secret: secret), guest: guestMachine(secret: secret), relay: SlotRelay(offer: recommitting),
        )
        #expect(steps.host == .fail(.proofMismatch))
        #expect(steps.guest == .wait)
    }

    @Test
    func `A sealed box a relay alters in the reveal does not open on the old device`() throws {
        let steps = try exchange(host: hostMachine(), guest: guestMachine(), relay: SlotRelay(reveal: corrupting))
        #expect(steps.host == .fail(.sealMismatch))
        #expect(steps.guest == .wait)
    }

    @Test
    func `A sealed box a relay alters in the old device's holdings does not open on the new device`() throws {
        let steps = try exchange(host: hostMachine(), guest: guestMachine(), relay: SlotRelay(holdings: corrupting))
        #expect(steps.guest == .fail(.sealMismatch))
        let scanned = try exchange(
            host: hostMachine(secret: secret), guest: guestMachine(secret: secret), relay: SlotRelay(holdings: corrupting),
        )
        #expect(scanned.guest == .fail(.sealMismatch))
    }

    /// The new device's box turned back at it as the old device's: the two directions use two keys.
    @Test
    func `The new device's own box sent back as the old device's holdings does not open`() throws {
        let honest = try exchange(host: hostMachine(), guest: guestMachine())
        guard case let .reveal(_, _, _, fromGuest) = SyncJoinMessage.decode(honest.posted[2]) else {
            Issue.record("No reveal in the slot"); return
        }
        let steps = try exchange(
            host: hostMachine(), guest: guestMachine(),
            relay: SlotRelay(holdings: { _ in try SyncJoinMessage.holdings(fromGuest).encoded }),
        )
        #expect(steps.guest == .fail(.sealMismatch))
    }

    @Test
    func `Holdings that do not open the new device's nonce fail the commit`() throws {
        let other = SyncJoinOpenedHoldings(
            holdings: SyncJoinHoldings(owner: onGuest.owner, entries: 0, sessions: 0, medications: 0, hasRecords: false),
            seed: JoinDevice.seed,
        )
        let steps = try exchange(
            host: hostMachine(), guest: guestMachine(),
            relay: SlotRelay(reveal: { body in
                guard case let .reveal(party, nonce, proof, _) = SyncJoinMessage.decode(body) else { throw SyncJoinFailure.malformed }
                return try SyncJoinMessage.reveal(
                    party, nonce: nonce, proof: proof, holdings: guestSeal().seal(other, .fromNew),
                ).encoded
            }),
        )
        #expect(steps.host == .fail(.commitMismatch))
    }

    @Test
    func `Holdings that do not open the old device's commit fail on the new device`() throws {
        let other = SyncJoinOpenedHoldings(
            holdings: SyncJoinHoldings(owner: "Kiri", entries: 1, sessions: 0, medications: 0, hasRecords: true), seed: hostSeed,
        )
        let steps = try exchange(
            host: hostMachine(), guest: guestMachine(),
            relay: SlotRelay(holdings: { _ in try SyncJoinMessage.holdings(hostSeal().seal(other, .fromOld)).encoded }),
        )
        #expect(steps.guest == .fail(.commitMismatch))
    }

    @Test
    func `Another message where the old device's holdings belong is refused`() throws {
        let steps = try exchange(
            host: hostMachine(), guest: guestMachine(),
            relay: SlotRelay(holdings: { _ in try SyncJoinMessage.commit(Data(count: 32)).encoded }),
        )
        #expect(steps.guest == .fail(.malformed))
    }

    @Test
    func `A new device that never gets the old device's holdings confirms nothing and spends the slot`() async {
        let slots = FakeSlots()
        let code = SyncJoinCode.random()
        let hostSide = Task { try await host.hosting(code, in: slots, journal: journal, holdings: onHost) }
        let rendezvous = DroppingRendezvous(inner: FakeRendezvous(slots: slots, mailbox: guest.mailbox))
        await #expect(throws: SyncJoinFailure.expired) {
            try await SyncJoinExchange.guest(
                code: code, machine: guestMachine(), rendezvous: rendezvous, until: .now + .seconds(1),
            )
        }
        _ = try? await hostSide.value
        #expect(await slots.spent.contains(code.slot))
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
    }

    @Test
    func `Holdings are cleaned as they are made, and counts or names outside their range are malformed`() throws {
        let made = SyncJoinHoldings(owner: "  Kiri\u{202E} ", entries: -4, sessions: 2, medications: .max, hasRecords: true)
        #expect(made.owner == "Kiri")
        #expect(made.entries == 0)
        #expect(made.medications == SyncJoinHoldings.maxCount)
        #expect(made.isWellFormed)

        let json = Data(#"{"owner":"Kiri","entries":-1,"sessions":0,"medications":0,"hasRecords":false}"#.utf8)
        #expect(try !JSONDecoder().decode(SyncJoinHoldings.self, from: json).isWellFormed)
        let long = String(repeating: "a", count: 61)
        let named = Data(#"{"owner":"\#(long)","entries":0,"sessions":0,"medications":0,"hasRecords":false}"#.utf8)
        #expect(try !JSONDecoder().decode(SyncJoinHoldings.self, from: named).isWellFormed)
        // Few enough characters, too many bytes: each family is one character of 25 bytes.
        let heavy = String(repeating: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}", count: 11)
        let weighed = Data(#"{"owner":"\#(heavy)","entries":0,"sessions":0,"medications":0,"hasRecords":false}"#.utf8)
        #expect(try !JSONDecoder().decode(SyncJoinHoldings.self, from: weighed).isWellFormed)
        #expect(SyncJoinHoldings(owner: heavy, entries: 0, sessions: 0, medications: 0, hasRecords: false).isWellFormed)
        // A name a screen would show as two lines, or right to left.
        for spoofed in [#"Kiri\n(Verified)"#, #"\u202EiriK"#, " Kiri"] {
            let dressed = Data(#"{"owner":"\#(spoofed)","entries":0,"sessions":0,"medications":0,"hasRecords":false}"#.utf8)
            #expect(try !JSONDecoder().decode(SyncJoinHoldings.self, from: dressed).isWellFormed)
        }
        // Entries in a store that says it holds nothing would skip the merge question.
        let hidden = Data(#"{"owner":"Kiri","entries":500,"sessions":0,"medications":0,"hasRecords":false}"#.utf8)
        #expect(try !JSONDecoder().decode(SyncJoinHoldings.self, from: hidden).isWellFormed)
        let stocked = Data(#"{"owner":"Kiri","entries":0,"sessions":0,"medications":0,"hasRecords":true}"#.utf8)
        #expect(try JSONDecoder().decode(SyncJoinHoldings.self, from: stocked).isWellFormed)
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
