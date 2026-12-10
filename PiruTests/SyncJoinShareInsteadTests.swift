import CryptoKit
import Foundation
import Testing
@testable import Piru

/// One owner's device in a join that can end as a share: its sync identity, and the owner's
/// sharing identity as its holdings carry it.
private struct ShareDevice {
    let keys = SyncIdentity(
        device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
    )
    let party: SyncJoinParty
    let code: PairingCode
    let holdings: SyncJoinHoldings

    init(_ device: String, owner: String, hasRecords: Bool = false, identity: ShareIdentity = .make()) {
        self.init(device, hasRecords: hasRecords, code: PairingCode(
            personID: identity.personID, publicKey: identity.publicKey.rawRepresentation, name: owner,
            avatar: .monogram(for: owner),
        ))
    }

    init(_ device: String, hasRecords: Bool = false, code: PairingCode) {
        party = SyncJoinParty(keys, name: device, platform: "iOS")
        self.code = code
        holdings = SyncJoinHoldings(
            owner: code.name, entries: hasRecords ? 3 : 0, sessions: 0, medications: 0, hasRecords: hasRecords,
            sharing: SyncJoinSharing(code),
        )
    }

    func rendezvous(_ slots: FakeSlots) -> FakeRendezvous {
        FakeRendezvous(slots: slots, mailbox: party.mailbox)
    }

    /// Runs the old device's side of an exchange over `slots`.
    func hosting(_ code: SyncJoinCode, in slots: FakeSlots, secret: Data? = nil) async throws -> SyncJoinConfirmation {
        try await SyncJoinExchange.host(
            code: code, secret: secret, me: party, agreementKey: keys.agreementKey, journal: UUID(), holdings: holdings,
            rendezvous: rendezvous(slots), until: .now + .seconds(10),
        )
    }

    /// Runs the new device's side of an exchange over `slots`.
    func joining(_ code: SyncJoinCode, in slots: FakeSlots, secret: Data? = nil) async throws -> SyncJoinConfirmation {
        try await SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: party, agreementKey: keys.agreementKey, holdings: holdings, secret: secret),
            rendezvous: rendezvous(slots), until: .now + .seconds(10),
        )
    }

    func seal(_ confirmation: SyncJoinConfirmation, isHost: Bool, secret: Data? = nil) throws -> SyncJoinShareSeal {
        try #require(SyncJoinShareSeal(confirmation, isHost: isHost, mine: keys.agreementKey, secret: secret))
    }
}

/// A relay that shows this device every message after the exchange as `alter` rewrites it.
private struct TamperingRendezvous: SyncJoinRendezvous {
    let inner: FakeRendezvous
    let alter: @Sendable (SyncJoinSlotMessage) -> SyncJoinSlotMessage

    func post(_ body: Data, to slot: String) async throws {
        try await inner.post(body, to: slot)
    }

    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage] {
        try await inner.messages(in: slot, after: after, wait: wait).map {
            $0.number > SyncJoinMessage.exchangeLength ? alter($0) : $0
        }
    }

    func spend(_ slot: String) async throws {
        try await inner.spend(slot)
    }
}

/// A link whose mailbox never holds a welcome: these joins end before one is sent.
private struct NoMail: SyncJoinWelcomeDelivery, SyncJoinWelcomeInbox {
    func deliver(_: SignedSyncJoinWelcome, to _: SyncJoinParty) async throws {}

    func takeWelcome(for _: SyncJoinConfirmation) async throws -> SignedSyncJoinWelcome? {
        nil
    }
}

@Suite("Sync join: share instead, the exchange")
struct SyncJoinShareExchangeTests {
    private let slots = FakeSlots()
    private let code = SyncJoinCode.random()
    private let host = ShareDevice("Kiri's iPhone", owner: "Kiri")
    private let guest = ShareDevice("Ely's iPhone", owner: "Ely", hasRecords: true)
    private let secret = Data(repeating: 0x2A, count: 16)

    private func confirmed(secret: Data? = nil) async throws -> (host: SyncJoinConfirmation, guest: SyncJoinConfirmation) {
        async let hostSide = host.hosting(code, in: slots, secret: secret)
        let guestSide = try await guest.joining(code, in: slots, secret: secret)
        return try await (hostSide, guestSide)
    }

    @Test
    func `Each side reads the other owner's pairing code from the holdings it confirmed`() async throws {
        let seen = try await confirmed()
        #expect(seen.host == seen.guest)
        #expect(seen.host.otherOwner(isHost: true) == guest.code)
        #expect(seen.guest.otherOwner(isHost: false) == host.code)
        // A verified join says the code was shown back to this side's owner, as a scan in person does.
        #expect(seen.host.otherOwner(isHost: true, verified: true)?.shownTo == host.code.personID)
        #expect(seen.guest.otherOwner(isHost: false, verified: true)?.shownTo == guest.code.personID)
    }

    @Test
    func `A rewritten sharing identity changes the nonce and the commit, so the transcript and the words`() {
        let other = ShareDevice("Ely's iPhone", owner: "Ely", hasRecords: true)
        let seed = Data(repeating: 7, count: 32)
        #expect(guest.holdings.isWellFormed)
        #expect(SyncJoinHoldings.nonce(seed: seed, holdings: guest.holdings) != SyncJoinHoldings.nonce(seed: seed, holdings: other.holdings))
        #expect(
            SyncJoinHoldings.commitment(seed: seed, holdings: guest.holdings)
                != SyncJoinHoldings.commitment(seed: seed, holdings: other.holdings),
        )
        let bare = SyncJoinHoldings(owner: "Ely", entries: 3, sessions: 0, medications: 0, hasRecords: true)
        #expect(SyncJoinHoldings.nonce(seed: seed, holdings: guest.holdings) != SyncJoinHoldings.nonce(seed: seed, holdings: bare))
    }

    @Test
    func `Sealed holdings with the longest name, avatar and counts fit the box and open to the same identity`() throws {
        let long = PairingCode(
            personID: UUID(), publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation,
            name: String(repeating: "\u{20000}", count: 60), avatar: .monogram(text: "\u{20000}\u{20000}"),
        )
        let most = SyncJoinHoldings(
            owner: String(repeating: "\u{20000}", count: SyncJoinMessage.maxNameLength), entries: .max, sessions: .max,
            medications: .max, hasRecords: true, sharing: SyncJoinSharing(long),
        )
        #expect(most.isWellFormed)
        let opened = SyncJoinOpenedHoldings(holdings: most, seed: Data(repeating: 7, count: 32))
        let nonces = (old: Data(repeating: 8, count: 32), new: opened.nonce)
        let sealing = try #require(SyncJoinHoldingsSeal(
            mine: guest.keys.agreementKey, theirs: host.party.agreementKey, oldNonce: nonces.old, newNonce: nonces.new, secret: nil,
        ))
        let opening = try #require(SyncJoinHoldingsSeal(
            mine: host.keys.agreementKey, theirs: guest.party.agreementKey, oldNonce: nonces.old, newNonce: nonces.new, secret: nil,
        ))
        let sealed = try sealing.seal(opened, .fromNew)
        #expect(SyncJoinHoldingsSeal.lengths.contains(sealed.count))
        #expect(opening.open(sealed, .fromNew)?.holdings.sharing?.pairingCode?.personID == long.personID)
    }

    @Test
    func `An identity with a key that is no key, or a name no device sends, is malformed`() throws {
        let sharing = SyncJoinSharing(host.code)
        let plain = try JSONEncoder().encode(sharing)
        var fields = try #require(JSONSerialization.jsonObject(with: plain) as? [String: Any])
        fields["publicKey"] = Data(count: 31).base64EncodedString()
        let shortKey = try JSONDecoder().decode(SyncJoinSharing.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(!shortKey.isWellFormed)
        #expect(shortKey.pairingCode == nil)
        fields["publicKey"] = host.code.publicKey.base64EncodedString()
        fields["name"] = " "
        let unnamed = try JSONDecoder().decode(SyncJoinSharing.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(!unnamed.isWellFormed)
    }

    @Test
    func `Two devices of one person, or a side that sent no identity, cannot share instead`() async throws {
        let twin = ShareDevice("Kiri's iPad", hasRecords: true, code: host.code)
        async let hostSide = host.hosting(code, in: slots)
        let same = try await twin.joining(code, in: slots)
        _ = try await hostSide
        #expect(same.otherOwner(isHost: false) == nil)
        #expect(SyncJoinShare(
            same, isHost: false, agreementKey: twin.keys.agreementKey, secret: nil, slot: code.slot,
            rendezvous: twin.rendezvous(slots),
        ) == nil)

        let bare = SyncJoinOpenedHoldings(holdings: .empty, seed: Data(repeating: 7, count: 32))
        let theirs = SyncJoinOpenedHoldings(holdings: guest.holdings, seed: Data(repeating: 7, count: 32))
        let oneSided = SyncJoinConfirmation(
            host: host.party, guest: guest.party, journal: UUID(), hostNonce: Data(repeating: 8, count: 32),
            hostHoldings: bare, guestHoldings: theirs,
        )
        #expect(oneSided.otherOwner(isHost: true) == nil)
        #expect(oneSided.otherOwner(isHost: false) == nil)
    }

    @Test
    func `Share instead from either device reaches the other, and only the other`() async throws {
        let seen = try await confirmed()
        let hostSeal = try host.seal(seen.host, isHost: true), guestSeal = try guest.seal(seen.guest, isHost: false)
        let fromGuest = try guestSeal.sealed(), fromHost = try hostSeal.sealed()
        #expect(fromGuest.count == SyncJoinShareSeal.length)
        #expect(hostSeal.opens(fromGuest))
        #expect(guestSeal.opens(fromHost))
        #expect(!guestSeal.opens(fromGuest))
        #expect(!hostSeal.opens(fromHost))

        try await SyncJoinExchange.shareInstead(guestSeal, slot: code.slot, rendezvous: guest.rendezvous(slots))
        try await SyncJoinExchange.awaitShareInstead(
            hostSeal, from: guest.party, slot: code.slot, rendezvous: host.rendezvous(slots), until: .now + .seconds(5),
        )
        let posted = try await slots.messages(in: code.slot, after: SyncJoinMessage.exchangeLength)
        #expect(posted.count == 1)
        #expect(await !slots.spent.contains(code.slot))
    }

    @Test
    func `A box from another exchange, another secret or a third key opens on neither side`() async throws {
        let seen = try await confirmed()
        let hostSeal = try host.seal(seen.host, isHost: true)

        let again = SyncJoinCode.random()
        async let hostSide = host.hosting(again, in: slots)
        let later = try await guest.joining(again, in: slots)
        _ = try await hostSide
        #expect(later.transcript != seen.guest.transcript)
        #expect(try !hostSeal.opens(guest.seal(later, isHost: false).sealed()))

        #expect(try !hostSeal.opens(guest.seal(seen.guest, isHost: false, secret: secret).sealed()))
        let relay = ShareDevice("Relay", owner: "Ely")
        #expect(try !hostSeal.opens(relay.seal(seen.guest, isHost: false).sealed()))
        let short = try SyncJoinMessage.shareInstead(Data(count: SyncJoinShareSeal.length - 1)).encoded
        #expect(SyncJoinMessage.decode(short) == nil)
    }

    @Test
    func `Under a scanned code a relay without the secret makes no box either side opens`() async throws {
        let seen = try await confirmed(secret: secret)
        #expect(seen.host.scanned)
        let hostSeal = try host.seal(seen.host, isHost: true, secret: secret)
        #expect(try hostSeal.opens(guest.seal(seen.guest, isHost: false, secret: secret).sealed()))
        #expect(try !hostSeal.opens(guest.seal(seen.guest, isHost: false).sealed()))
    }

    @Test
    func `A relay that alters the box, or shows a device its own box as the other's, surfaces nothing`() async throws {
        let seen = try await confirmed()
        let hostSeal = try host.seal(seen.host, isHost: true), guestSeal = try guest.seal(seen.guest, isHost: false)
        try await SyncJoinExchange.shareInstead(guestSeal, slot: code.slot, rendezvous: guest.rendezvous(slots))

        let flipping = TamperingRendezvous(inner: host.rendezvous(slots)) { message in
            guard case let .shareInstead(sealed) = SyncJoinMessage.decode(message.body) else { return message }
            var bytes = sealed
            bytes[bytes.index(before: bytes.endIndex)] ^= 1
            let body = (try? SyncJoinMessage.shareInstead(bytes).encoded) ?? message.body
            return SyncJoinSlotMessage(number: message.number, from: message.from, body: body)
        }
        let hostMailbox = host.party.mailbox
        let reflecting = TamperingRendezvous(inner: guest.rendezvous(slots)) { message in
            SyncJoinSlotMessage(number: message.number, from: hostMailbox, body: message.body)
        }
        let slot = code.slot, old = host.party, new = guest.party
        await #expect(throws: SyncJoinFailure.expired) {
            try await SyncJoinExchange.awaitShareInstead(
                hostSeal, from: new, slot: slot, rendezvous: flipping, until: .now + .milliseconds(300),
            )
        }
        await #expect(throws: SyncJoinFailure.expired) {
            try await SyncJoinExchange.awaitShareInstead(
                guestSeal, from: old, slot: slot, rendezvous: reflecting, until: .now + .milliseconds(300),
            )
        }
        #expect(await !slots.spent.contains(code.slot))
    }
}

@MainActor
@Suite("Sync join: share instead, both outcomes", .serialized)
struct SyncJoinShareFlowTests {
    private let slots = FakeSlots()
    private let code = SyncJoinCode.random()
    private let host = ShareDevice("Kiri's iPhone", owner: "Kiri")
    private let fixture: LensFixture
    private let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
    /// This device: the new one, whose owner is the fixture directory's.
    private let guest: ShareDevice

    private final class Installs {
        var journals: [UUID] = []
    }

    init() throws {
        fixture = try LensFixture()
        let owner = fixture.directory.owner
        guest = try ShareDevice("Ely's iPhone", hasRecords: true, code: PairingCode(
            identity: identities.identity(for: owner.id), profile: owner,
        ))
    }

    private func model(_ installs: Installs) -> SyncJoinModel {
        let link = SyncJoinLink(rendezvous: guest.rendezvous(slots), delivery: NoMail(), inbox: NoMail())
        let directory = fixture.directory, identities = identities
        return SyncJoinModel { [guest] in
            var setup = SyncJoinSetup(link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: guest.holdings) {
                installs.journals.append($0.welcome.journal)
            }
            setup.pair = { code, verified in
                _ = try ShareReceiver.pair(with: code, scanned: verified, directory: directory, identities: identities)
            }
            return setup
        }
    }

    private func until(_ condition: () async -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while await !condition() {
            guard ContinuousClock.now < end else { throw SyncJoinFailure.expired }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// The old device's part in "share instead", once its side of the exchange confirmed.
    private func hostShare() async throws -> SyncJoinShare {
        let confirmation = try await host.hosting(code, in: slots)
        return try #require(SyncJoinShare(
            confirmation, isHost: true, agreementKey: host.keys.agreementKey, secret: nil, slot: code.slot,
            rendezvous: host.rendezvous(slots),
        ))
    }

    private var isConfirming: (SyncJoinModel) -> Bool {
        { if case .confirming = $0.phase { true } else { false } }
    }

    @Test
    func `The other owner's share instead asks here, and accepting pairs back and spends the code`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await until { isConfirming(join) }
        #expect(join.shareInsteadName == "Kiri")

        try await share.send()
        try await until { join.phase == .asksToShare(name: "Kiri") }
        #expect(join.shareInsteadName == nil)
        #expect(fixture.directory.people.isEmpty)

        join.acceptShare()
        #expect(join.phase == .sharedInstead(name: "Kiri"))
        let person = try #require(fixture.directory.person(id: host.code.personID))
        #expect(person.publicKey == host.code.publicKey)
        #expect(person.theirName == "Kiri")
        // The words were never confirmed here, so nothing says the other side holds this key.
        #expect(person.pairedAs == nil)
        #expect(installs.journals.isEmpty)
        try await until { await slots.spent.contains(code.slot) }
    }

    @Test
    func `Declining the other owner's share instead saves no one and spends the code`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await until { isConfirming(join) }
        join.match()
        try await share.send()
        try await until { join.phase == .asksToShare(name: "Kiri") }

        join.declineShare()
        #expect(join.phase == .declined)
        #expect(fixture.directory.people.isEmpty)
        #expect(installs.journals.isEmpty)
        try await until { await slots.spent.contains(code.slot) }
    }

    @Test
    func `Share instead sent from here after the words pairs as verified and leaves the code for the other device`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await until { isConfirming(join) }
        join.match()
        guard case .confirmingMerge = join.phase else {
            Issue.record("Expected the merge question, got \(join.phase)")
            return
        }

        await join.shareInstead()
        #expect(join.phase == .sharedInstead(name: "Kiri"))
        let person = try #require(fixture.directory.person(id: host.code.personID))
        #expect(person.publicKey == host.code.publicKey)
        #expect(person.pairedAs == fixture.directory.owner.id)
        #expect(installs.journals.isEmpty)

        try await share.arrives(until: .now + .seconds(5))
        join.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await !slots.spent.contains(code.slot))
        #expect(share.code(verified: true)?.personID == guest.code.personID)
    }

    @Test
    func `A share instead that reaches the new device while it waits for the welcome ends the wait`() async throws {
        let installs = Installs()
        let link = SyncJoinLink(rendezvous: guest.rendezvous(slots), delivery: NoMail(), inbox: NoMail())
        let empty = ShareDevice("Ely's iPhone", code: guest.code)
        let join = SyncJoinModel { [guest] in
            SyncJoinSetup(link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: empty.holdings) {
                installs.journals.append($0.welcome.journal)
            }
        }
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await until { isConfirming(join) }
        join.match()
        guard case .joining = join.phase else {
            Issue.record("Expected the wait for the welcome, got \(join.phase)")
            return
        }
        try await share.send()
        try await until { join.phase == .asksToShare(name: "Kiri") }
        #expect(installs.journals.isEmpty)
    }
}
