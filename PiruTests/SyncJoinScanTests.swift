import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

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
