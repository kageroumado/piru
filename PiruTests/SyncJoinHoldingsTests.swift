import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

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
