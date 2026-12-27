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
    func `The old device waits for the new device's "confirmed", and passes over a box that is not it`() async throws {
        let seen = try await confirmed()
        #expect(seen.host.guestConfirms && seen.guest.guestConfirms)
        let mine = try host.seal(seen.host, isHost: true)
        let theirs = try guest.seal(seen.guest, isHost: false)
        let fromGuest = guest.rendezvous(slots)
        // The old device's own direction, and a "share instead" box where "confirmed" belongs.
        try await fromGuest.post(SyncJoinMessage.confirmed(mine.sealedConfirmation()).encoded, to: code.slot)
        try await fromGuest.post(SyncJoinMessage.confirmed(theirs.sealed()).encoded, to: code.slot)
        await #expect(throws: SyncJoinFailure.expired) {
            try await SyncJoinExchange.awaitConfirmation(
                mine, from: seen.host.guest, slot: code.slot, rendezvous: host.rendezvous(slots), until: .now + .milliseconds(100),
            )
        }

        try await SyncJoinExchange.confirm(theirs, slot: code.slot, rendezvous: fromGuest)
        let answer = try await SyncJoinExchange.awaitConfirmation(
            mine, from: seen.host.guest, slot: code.slot, rendezvous: host.rendezvous(slots), until: .now + .seconds(10),
        )
        #expect(answer == .confirmed)
    }

    @Test
    func `The new device's "share instead" ends the wait for its "confirmed", and its no ends it with the slot`() async throws {
        let seen = try await confirmed()
        let mine = try host.seal(seen.host, isHost: true)
        try await SyncJoinExchange.shareInstead(guest.seal(seen.guest, isHost: false), slot: code.slot, rendezvous: guest.rendezvous(slots))
        let answer = try await SyncJoinExchange.awaitConfirmation(
            mine, from: seen.host.guest, slot: code.slot, rendezvous: host.rendezvous(slots), until: .now + .seconds(10),
        )
        #expect(answer == .sharesInstead)

        try await guest.rendezvous(slots).spend(code.slot)
        await #expect(throws: (any Error).self) {
            try await SyncJoinExchange.awaitConfirmation(
                mine, from: seen.host.guest, slot: code.slot, rendezvous: host.rendezvous(slots), until: .now + .seconds(10),
            )
        }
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
            owner: String(repeating: "\u{20000}", count: 64), entries: .max, sessions: .max,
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
        #expect(sealed.count == SyncJoinHoldingsSeal.paddedLength)
        #expect(opening.open(sealed, .fromNew)?.holdings.sharing?.pairingCode?.personID == long.personID)
        // The fewest holdings are padded to the same box: its length tells the relay nothing.
        let fewest = SyncJoinOpenedHoldings(holdings: .empty, seed: Data(repeating: 7, count: 32))
        let small = try sealing.seal(fewest, .fromNew)
        #expect(small.count == SyncJoinHoldingsSeal.paddedLength)
        #expect(opening.open(small, .fromNew) == fewest)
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
    func `Two devices that send one sharing identity, or a side that sent none, cannot share instead`() async throws {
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

    @Test
    func `The answer opens only on the device that asked, as what the other owner said`() async throws {
        let seen = try await confirmed()
        let hostSeal = try host.seal(seen.host, isHost: true), guestSeal = try guest.seal(seen.guest, isHost: false)
        let accepted = try guestSeal.sealed(.accepted), declined = try guestSeal.sealed(.declined)
        #expect(accepted.count == SyncJoinShareSeal.answerLength)
        #expect(hostSeal.answer(in: accepted) == .accepted)
        #expect(hostSeal.answer(in: declined) == .declined)
        #expect(guestSeal.answer(in: accepted) == nil)
        // The two boxes never stand for each other.
        #expect(!hostSeal.opens(accepted))
        #expect(try hostSeal.answer(in: guestSeal.sealed()) == nil)

        try await SyncJoinExchange.shareInstead(hostSeal, slot: code.slot, rendezvous: host.rendezvous(slots))
        try await SyncJoinExchange.shareAnswer(.declined, guestSeal, slot: code.slot, rendezvous: guest.rendezvous(slots))
        let read = try await SyncJoinExchange.awaitShareAnswer(
            hostSeal, from: guest.party, slot: code.slot, rendezvous: host.rendezvous(slots), until: .now + .seconds(5),
        )
        #expect(read == .declined)
        #expect(await !slots.spent.contains(code.slot))
    }

    @Test
    func `Both devices asking at once reads as accepted on each`() async throws {
        let seen = try await confirmed()
        let hostSeal = try host.seal(seen.host, isHost: true), guestSeal = try guest.seal(seen.guest, isHost: false)
        try await SyncJoinExchange.shareInstead(hostSeal, slot: code.slot, rendezvous: host.rendezvous(slots))
        try await SyncJoinExchange.shareInstead(guestSeal, slot: code.slot, rendezvous: guest.rendezvous(slots))
        let atHost = try await SyncJoinExchange.awaitShareAnswer(
            hostSeal, from: guest.party, slot: code.slot, rendezvous: host.rendezvous(slots), until: .now + .seconds(5),
        )
        let atGuest = try await SyncJoinExchange.awaitShareAnswer(
            guestSeal, from: host.party, slot: code.slot, rendezvous: guest.rendezvous(slots), until: .now + .seconds(5),
        )
        #expect(atHost == .accepted)
        #expect(atGuest == .accepted)
    }

    @Test
    func `An answer from another exchange, another secret or a third key reads as none`() async throws {
        let seen = try await confirmed()
        let hostSeal = try host.seal(seen.host, isHost: true)

        let again = SyncJoinCode.random()
        async let hostSide = host.hosting(again, in: slots)
        let later = try await guest.joining(again, in: slots)
        _ = try await hostSide
        #expect(try hostSeal.answer(in: guest.seal(later, isHost: false).sealed(.accepted)) == nil)

        #expect(try hostSeal.answer(in: guest.seal(seen.guest, isHost: false, secret: secret).sealed(.accepted)) == nil)
        let relay = ShareDevice("Relay", owner: "Ely")
        #expect(try hostSeal.answer(in: relay.seal(seen.guest, isHost: false).sealed(.accepted)) == nil)
        var flipped = try guest.seal(seen.guest, isHost: false).sealed(.declined)
        flipped[flipped.index(before: flipped.endIndex)] ^= 1
        #expect(hostSeal.answer(in: flipped) == nil)
        let short = try SyncJoinMessage.shareAnswer(Data(count: SyncJoinShareSeal.answerLength - 1)).encoded
        #expect(SyncJoinMessage.decode(short) == nil)
    }

    @Test
    func `A relay that replays an old answer, or shows a device its own request as the other's, surfaces no answer`() async throws {
        // An earlier exchange between the same two devices, which the other owner declined.
        let earlier = try await confirmed()
        let old = try SyncJoinMessage.shareAnswer(guest.seal(earlier.guest, isHost: false).sealed(.declined)).encoded

        let again = SyncJoinCode.random()
        async let hostSide = host.hosting(again, in: slots)
        let guestSeen = try await guest.joining(again, in: slots)
        let hostSeen = try await hostSide
        let hostSeal = try host.seal(hostSeen, isHost: true), guestSeal = try guest.seal(guestSeen, isHost: false)
        try await SyncJoinExchange.shareInstead(hostSeal, slot: again.slot, rendezvous: host.rendezvous(slots))
        try await SyncJoinExchange.shareAnswer(.accepted, guestSeal, slot: again.slot, rendezvous: guest.rendezvous(slots))

        let replaying = TamperingRendezvous(inner: host.rendezvous(slots)) { message in
            guard case .shareAnswer = SyncJoinMessage.decode(message.body) else { return message }
            return SyncJoinSlotMessage(number: message.number, from: message.from, body: old)
        }
        let guestMailbox = guest.party.mailbox
        let reflecting = TamperingRendezvous(inner: host.rendezvous(slots)) { message in
            guard case .shareInstead = SyncJoinMessage.decode(message.body) else {
                return SyncJoinSlotMessage(number: message.number, from: message.from, body: Data())
            }
            return SyncJoinSlotMessage(number: message.number, from: guestMailbox, body: message.body)
        }
        let slot = again.slot, new = guest.party
        await #expect(throws: SyncJoinFailure.expired) {
            try await SyncJoinExchange.awaitShareAnswer(
                hostSeal, from: new, slot: slot, rendezvous: replaying, until: .now + .milliseconds(300),
            )
        }
        await #expect(throws: SyncJoinFailure.expired) {
            try await SyncJoinExchange.awaitShareAnswer(
                hostSeal, from: new, slot: slot, rendezvous: reflecting, until: .now + .milliseconds(300),
            )
        }
        #expect(await !slots.spent.contains(again.slot))
    }
}

/// A profile directory over a scratch folder, which unpairs with no sync to ask.
@MainActor
private func scratchDirectory(identities: ShareIdentityStore) throws -> ProfileDirectory {
    let folder = FileManager.default.temporaryDirectory.appending(path: "share-instead-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let defaults = try #require(UserDefaults(suiteName: "piru.tests.share-instead.\(UUID().uuidString)"))
    let directory = ProfileDirectory(
        directory: folder, defaults: defaults, identities: identities,
        opener: { _, url in StoreRecovery.openContainer(at: url).container }, unpairing: { _ in },
    )
    directory.openActiveStore()
    return directory
}

@MainActor
private func eventually(_ condition: () async -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(10)
    while await !condition() {
        guard ContinuousClock.now < end else { throw SyncJoinFailure.expired }
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
@Suite("Sync join: share instead, who may pair and what it asks", .serialized)
struct SyncJoinSharePairingTests {
    private let slots = FakeSlots()
    private let code = SyncJoinCode.random()
    private let host = ShareDevice("Kiri's iPhone", owner: "Kiri")
    private let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
    private let directory: ProfileDirectory
    /// This device: the new one, whose owner is the directory's.
    private let guest: ShareDevice

    init() throws {
        directory = try scratchDirectory(identities: identities)
        let owner = directory.owner
        guest = try ShareDevice("Ely's iPhone", hasRecords: true, code: PairingCode(
            identity: identities.identity(for: owner.id), profile: owner,
        ))
    }

    /// A confirmed exchange: this device's side of "share instead", and the other device's. The
    /// old device holds its QR code's `secret` either way; this device holds it unless the code
    /// was `typed`.
    private func exchanged(
        secret: Data? = nil, typed: Bool = false,
    ) async throws -> (flow: SyncJoinShareFlow, theirs: SyncJoinShare) {
        let scanned = typed ? nil : secret
        async let hostSide = host.hosting(code, in: slots, secret: secret)
        let mine = try await guest.joining(code, in: slots, secret: scanned)
        let hostSeen = try await hostSide
        let theirs = try #require(SyncJoinShare(
            hostSeen, isHost: true, agreementKey: host.keys.agreementKey, secret: secret, slot: code.slot,
            rendezvous: host.rendezvous(slots),
        ))
        let share = try #require(SyncJoinShare(
            mine, isHost: false, agreementKey: guest.keys.agreementKey, secret: scanned, slot: code.slot,
            rendezvous: guest.rendezvous(slots),
        ))
        let people = SyncJoinPeople(directory: directory, identities: identities)
        return (SyncJoinShareFlow(share, people: people, until: .now + .seconds(10)), theirs)
    }

    private func sent() async throws -> Int {
        try await slots.messages(in: code.slot, after: SyncJoinMessage.exchangeLength).count
    }

    private var otherKey: Data {
        Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
    }

    @Test
    func `A typed code pairs both ways though only the old device holds the QR code's secret`() async throws {
        let (flow, theirs) = try await exchanged(secret: Data(repeating: 0x2A, count: 16), typed: true)
        #expect(!flow.share.confirmation.scanned)
        try await theirs.send()
        #expect(await flow.theirRequest())
        flow.confirmWords()
        #expect(await flow.pair() == .paired(name: "Kiri"))
        #expect(try await theirs.answer(until: .now + .seconds(5)) == .accepted)
    }

    @Test
    func `Under a typed code nothing is sent or saved until the words are confirmed`() async throws {
        let (flow, theirs) = try await exchanged()
        #expect(!flow.isAuthenticated)
        #expect(flow.wordsToConfirm == flow.share.confirmation)
        #expect(await flow.pair() == .refused)
        #expect(try await sent() == 0)

        try await theirs.send()
        #expect(await flow.theirRequest())
        #expect(await flow.pair() == .refused)
        #expect(directory.people.isEmpty)
        #expect(try await sent() == 1)

        flow.confirmWords()
        #expect(flow.wordsToConfirm == nil)
        #expect(await flow.pair() == .paired(name: "Kiri"))
        let person = try #require(directory.person(id: host.code.personID))
        #expect(person.publicKey == host.code.publicKey)
        #expect(person.pairedAs == directory.owner.id)
        #expect(try await theirs.answer(until: .now + .seconds(5)) == .accepted)
    }

    @Test
    func `A scanned code that proved itself asks with no words to confirm`() async throws {
        let (flow, theirs) = try await exchanged(secret: Data(repeating: 0x2A, count: 16))
        #expect(flow.isAuthenticated)
        #expect(flow.wordsToConfirm == nil)
        #expect(await flow.pair() == .asked(name: "Kiri"))
        #expect(directory.people.isEmpty)
        try await theirs.arrives(until: .now + .seconds(5))
        try await theirs.reply(.accepted)
        try await eventually { flow.outcome == .accepted(name: "Kiri") }
        #expect(directory.person(id: host.code.personID)?.pairedAs == directory.owner.id)
    }

    @Test
    func `Declining the other owner's request saves no one and tells their device`() async throws {
        let (flow, theirs) = try await exchanged()
        try await theirs.send()
        #expect(await flow.theirRequest())
        await flow.decline()
        #expect(directory.people.isEmpty)
        #expect(try await theirs.answer(until: .now + .seconds(5)) == .declined)
        #expect(await !slots.spent.contains(code.slot))
    }

    @Test
    func `The other owner is saved only once they accept, and the code is spent`() async throws {
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        #expect(await flow.pair() == .asked(name: "Kiri"))
        #expect(flow.outcome == nil)
        try await theirs.arrives(until: .now + .seconds(5))
        #expect(directory.people.isEmpty)
        try await theirs.reply(.accepted)
        try await eventually { flow.outcome == .accepted(name: "Kiri") }
        let person = try #require(directory.person(id: host.code.personID))
        #expect(person.publicKey == host.code.publicKey)
        #expect(person.pairedAs == directory.owner.id)
        try await eventually { await slots.spent.contains(code.slot) }
    }

    @Test
    func `The other owner declining saves no one`() async throws {
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        var told: [SyncJoinShareFlow.Outcome] = []
        flow.answered = { told.append($0) }
        #expect(await flow.pair() == .asked(name: "Kiri"))
        try await theirs.reply(.declined)
        try await eventually { flow.outcome == .declined }
        #expect(directory.people.isEmpty)
        try await eventually { told == [.declined] }
    }

    @Test
    func `An ask the other device never answers saves no one`() async throws {
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        #expect(await flow.pair() == .asked(name: "Kiri"))
        // Their device admitted this one, or closed, and spent the code: no answer will come.
        await theirs.spend()
        try await eventually { flow.outcome == .declined }
        #expect(directory.people.isEmpty)
        // Asked once: nothing more goes out, and their late request is not taken up.
        #expect(await flow.pair() == .refused)
        #expect(await !flow.theirRequestArrived())
    }

    @Test
    func `Both owners asking at once pairs them`() async throws {
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        #expect(await flow.pair() == .asked(name: "Kiri"))
        try await theirs.send()
        try await eventually { flow.outcome == .accepted(name: "Kiri") }
        #expect(directory.person(id: host.code.personID) != nil)
    }

    @Test
    func `One last read finds a request that arrived, and none before it did`() async throws {
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        #expect(await !flow.theirRequestArrived())
        #expect(!flow.theyAsked)
        try await theirs.send()
        #expect(await flow.theirRequestArrived())
        #expect(flow.theyAsked)
        #expect(await flow.pair() == .paired(name: "Kiri"))
        #expect(try await theirs.answer(until: .now + .seconds(5)) == .accepted)
    }

    @Test
    func `An acceptance that cannot be sent saves no one`() async throws {
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        try await theirs.send()
        #expect(await flow.theirRequest())
        await theirs.spend()
        #expect(await flow.pair() == .failed)
        #expect(directory.people.isEmpty)
    }

    @Test
    func `An owner this device would refuse to save is refused before the other device hears anything`() async throws {
        // The other journal's owner is a second profile on this device: its code is this device's own.
        let profile = try directory.addProfile(name: "Sam")
        let other = try ShareDevice("Sam's iPad", code: PairingCode(identity: identities.identity(for: profile.id), profile: profile))
        async let hostSide = other.hosting(code, in: slots)
        let mine = try await guest.joining(code, in: slots)
        let hostSeen = try await hostSide
        let theirs = try #require(SyncJoinShare(
            hostSeen, isHost: true, agreementKey: other.keys.agreementKey, secret: nil, slot: code.slot,
            rendezvous: other.rendezvous(slots),
        ))
        let share = try #require(SyncJoinShare(
            mine, isHost: false, agreementKey: guest.keys.agreementKey, secret: nil, slot: code.slot,
            rendezvous: guest.rendezvous(slots),
        ))
        let flow = SyncJoinShareFlow(
            share, people: SyncJoinPeople(directory: directory, identities: identities), until: .now + .seconds(10),
        )
        flow.confirmWords()

        #expect(await flow.pair() == .failed)
        #expect(try await sent() == 0)

        try await theirs.send()
        #expect(await flow.theirRequest())
        #expect(await flow.pair() == .failed)
        // Their own request is all the slot holds: no acceptance went out.
        #expect(try await sent() == 1)
        #expect(directory.people.isEmpty)
    }

    @Test
    func `Someone paired before goes through unasked and stays paired when they decline`() async throws {
        let before = try ShareReceiver.pair(with: host.code, directory: directory, identities: identities)
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        #expect(await flow.pair() == .asked(name: "Kiri"))
        #expect(flow.question == nil)
        try await theirs.reply(.declined)
        try await eventually { flow.outcome == .declined }
        #expect(directory.person(id: before.id)?.publicKey == host.code.publicKey)
    }

    @Test
    func `A paired person's new key is asked about, and nothing is sent or saved until the key is replaced`() async throws {
        let stale = otherKey
        let known = try directory.savePerson(
            personID: host.code.personID, name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: stale,
        )
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        #expect(await flow.pair() == .asks)
        #expect(flow.question == .keyChanged(known))
        #expect(await flow.pair(answering: .named("Kiri again")) == .asks)
        #expect(try await sent() == 0)
        #expect(directory.person(id: known.id)?.publicKey == stale)

        // Stopping at a question about this device's own request leaves the join where it was.
        #expect(await flow.pair(answering: .stop) == .refused)
        #expect(flow.question == nil)
        #expect(try await sent() == 0)

        #expect(await flow.pair(answering: .replaceKey) == .asked(name: "Kiri"))
        #expect(directory.person(id: known.id)?.publicKey == stale)
        #expect(try await sent() == 1)
        try await theirs.reply(.accepted)
        try await eventually { flow.outcome == .accepted(name: "Kiri") }
        #expect(directory.person(id: known.id)?.publicKey == host.code.publicKey)
    }

    @Test
    func `Stopping at the question about the other owner's request declines it`() async throws {
        let stale = otherKey
        let known = try directory.savePerson(
            personID: host.code.personID, name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: stale,
        )
        let (flow, theirs) = try await exchanged()
        try await theirs.send()
        #expect(await flow.theirRequest())
        flow.confirmWords()
        #expect(await flow.pair() == .asks)
        #expect(await flow.pair(answering: .stop) == .declined)
        #expect(directory.person(id: known.id)?.publicKey == stale)
        #expect(try await theirs.answer(until: .now + .seconds(5)) == .declined)
    }

    @Test
    func `Someone who looks like a paired person is saved only under a name of their own`() async throws {
        let known = try directory.savePerson(
            personID: UUID(), name: "Kiri", avatar: .monogram(for: "Kiri"), publicKey: otherKey,
        )
        let (flow, theirs) = try await exchanged()
        flow.confirmWords()
        #expect(await flow.pair() == .asks)
        #expect(flow.question == .lookalike(known))
        for unusable in [SyncJoinShareResponse.replaceKey, .named("  "), .named("KIRI")] {
            #expect(await flow.pair(answering: unusable) == .asks)
        }
        #expect(directory.people == [known])
        #expect(try await sent() == 0)

        #expect(await flow.pair(answering: .named("Kiri from the lab")) == .asked(name: "Kiri from the lab"))
        #expect(flow.question == nil)
        #expect(directory.people == [known])
        try await theirs.reply(.accepted)
        try await eventually { flow.outcome == .accepted(name: "Kiri from the lab") }
        let person = try #require(directory.person(id: host.code.personID))
        #expect(person.localName == "Kiri from the lab")
        #expect(person.theirName == "Kiri")
        #expect(directory.people.count == 2)
    }
}

@MainActor
@Suite("Sync join: share instead, both outcomes", .serialized)
struct SyncJoinShareFlowTests {
    private let slots = FakeSlots()
    private let code = SyncJoinCode.random()
    private let host = ShareDevice("Kiri's iPhone", owner: "Kiri")
    private let identities = ShareIdentityStore(storage: InMemoryShareIdentityStorage())
    private let directory: ProfileDirectory
    /// This device: the new one, whose owner is the directory's.
    private let guest: ShareDevice

    private final class Installs {
        var journals: [UUID] = []
    }

    init() throws {
        directory = try scratchDirectory(identities: identities)
        let owner = directory.owner
        guest = try ShareDevice("Ely's iPhone", hasRecords: true, code: PairingCode(
            identity: identities.identity(for: owner.id), profile: owner,
        ))
    }

    private func model(_ installs: Installs) -> SyncJoinModel {
        let link = SyncJoinLink(rendezvous: guest.rendezvous(slots), delivery: NoMail(), inbox: NoMail())
        let people = SyncJoinPeople(directory: directory, identities: identities)
        return SyncJoinModel { [guest] in
            var setup = SyncJoinSetup(
                link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: guest.holdings,
            ) { verified, _ in
                installs.journals.append(verified.welcome.journal)
            }
            setup.people = people
            return setup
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

    private func sent() async throws -> Int {
        try await slots.messages(in: code.slot, after: SyncJoinMessage.exchangeLength).count
    }

    @Test
    func `The other owner's request pairs back only once the words are confirmed, and tells their device`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        #expect(join.shareInsteadName == "Kiri")

        try await share.send()
        try await eventually { join.phase == .asksToShare(name: "Kiri") }
        #expect(join.shareInsteadName == nil)

        // The words were never confirmed here: the owner this exchange names could be a relay's.
        await join.acceptShare()
        #expect(join.phase == .asksToShare(name: "Kiri"))
        #expect(join.shareWordsToConfirm != nil)
        #expect(directory.people.isEmpty)

        join.confirmWords()
        #expect(join.shareWordsToConfirm == nil)
        await join.acceptShare()
        #expect(join.phase == .sharedInstead(name: "Kiri"))
        let person = try #require(directory.person(id: host.code.personID))
        #expect(person.publicKey == host.code.publicKey)
        #expect(person.theirName == "Kiri")
        #expect(person.pairedAs == directory.owner.id)
        #expect(installs.journals.isEmpty)
        #expect(try await share.answer(until: .now + .seconds(5)) == .accepted)
        // The code is the asking device's to spend, once it has read the answer.
        #expect(await !slots.spent.contains(code.slot))
    }

    @Test
    func `Share instead from the words screen does nothing before the words are confirmed`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        _ = try await hostSide
        try await eventually { isConfirming(join) }

        await join.shareInstead()
        #expect(isConfirming(join))
        #expect(join.shareWordsToConfirm != nil)
        #expect(directory.people.isEmpty)
        #expect(try await sent() == 0)
    }

    @Test
    func `Declining the other owner's request saves no one and tells their device`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        join.match()
        try await share.send()
        try await eventually { join.phase == .asksToShare(name: "Kiri") }

        await join.declineShare()
        #expect(join.phase == .declined)
        #expect(directory.people.isEmpty)
        #expect(installs.journals.isEmpty)
        #expect(try await share.answer(until: .now + .seconds(5)) == .declined)
    }

    @Test
    func `Closing the screen on the other owner's request declines it`() async throws {
        let installs = Installs()
        let join = model(installs)
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        try await share.send()
        try await eventually { join.phase == .asksToShare(name: "Kiri") }

        join.cancel()
        #expect(join.phase == .declined)
        #expect(try await share.answer(until: .now + .seconds(5)) == .declined)
        #expect(directory.people.isEmpty)
    }

    @Test
    func `Share instead sent from here after the words waits, and the other owner accepting pairs them`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        join.match()
        guard case .confirmingMerge = join.phase else {
            Issue.record("Expected the merge question, got \(join.phase)")
            return
        }

        await join.shareInstead()
        #expect(join.phase == .askedToShare(name: "Kiri"))
        #expect(directory.people.isEmpty)
        #expect(installs.journals.isEmpty)

        try await share.arrives(until: .now + .seconds(5))
        // Closing the screen leaves the code for the other device to read and answer, and
        // the wait for that answer running.
        join.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await !slots.spent.contains(code.slot))
        #expect(join.phase == .askedToShare(name: "Kiri"))
        #expect(share.code?.personID == guest.code.personID)

        try await share.reply(.accepted)
        try await eventually { join.phase == .sharedInstead(name: "Kiri") }
        let person = try #require(directory.person(id: host.code.personID))
        #expect(person.publicKey == host.code.publicKey)
        #expect(person.pairedAs == directory.owner.id)
        #expect(installs.journals.isEmpty)
        try await eventually { await slots.spent.contains(code.slot) }
    }

    @Test
    func `The other owner declining share instead saves no one here and shows it`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        join.match()
        await join.shareInstead()
        #expect(join.phase == .askedToShare(name: "Kiri"))
        #expect(directory.people.isEmpty)

        try await share.reply(.declined)
        try await eventually { join.phase == .shareDeclined(name: "Kiri") }
        #expect(directory.people.isEmpty)
        #expect(installs.journals.isEmpty)
    }

    @Test
    func `A share instead the other device never answers ends with no one saved`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        join.match()
        await join.shareInstead()
        #expect(join.phase == .askedToShare(name: "Kiri"))

        // The other device added this one in the same moment and spent the code.
        await share.spend()
        try await eventually { join.phase == .shareDeclined(name: "Kiri") }
        #expect(directory.people.isEmpty)
        #expect(installs.journals.isEmpty)
    }

    @Test
    func `A look-alike is asked about on the model, and stopping leaves the join where it was`() async throws {
        let known = try directory.savePerson(
            personID: UUID(), name: "Kiri", avatar: .monogram(for: "Kiri"),
            publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation,
        )
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        join.match()

        await join.shareInstead()
        #expect(join.shareQuestion == .lookalike(known))
        #expect(directory.people == [known])
        #expect(try await sent() == 0)

        await join.answerShare(.stop)
        #expect(join.shareQuestion == nil)
        guard case .confirmingMerge = join.phase else {
            Issue.record("Expected the merge question, got \(join.phase)")
            return
        }
        await join.shareInstead()
        await join.answerShare(.named("Kiri from the lab"))
        #expect(join.phase == .askedToShare(name: "Kiri from the lab"))
        #expect(directory.people == [known])
        try await share.reply(.accepted)
        try await eventually { join.phase == .sharedInstead(name: "Kiri from the lab") }
        #expect(directory.person(id: host.code.personID)?.localName == "Kiri from the lab")
    }

    @Test
    func `A share instead that reaches the new device while it waits for the welcome ends the wait`() async throws {
        let installs = Installs()
        let link = SyncJoinLink(rendezvous: guest.rendezvous(slots), delivery: NoMail(), inbox: NoMail())
        let empty = ShareDevice("Ely's iPhone", code: guest.code)
        let join = SyncJoinModel { [guest] in
            SyncJoinSetup(
                link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: empty.holdings,
            ) { verified, _ in
                installs.journals.append(verified.welcome.journal)
            }
        }
        defer { join.cancel() }
        async let hostSide = hostShare()
        join.join(code.text)
        let share = try await hostSide
        try await eventually { isConfirming(join) }
        join.match()
        guard case .joining = join.phase else {
            Issue.record("Expected the wait for the welcome, got \(join.phase)")
            return
        }
        try await share.send()
        try await eventually { join.phase == .asksToShare(name: "Kiri") }
        #expect(installs.journals.isEmpty)
    }
}
