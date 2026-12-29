import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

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
