import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncJoinHoldings {
    /// A journal with nothing in it and no owner named.
    static let empty = SyncJoinHoldings(owner: "", entries: 0, sessions: 0, medications: 0, hasRecords: false)
}

extension SyncJoinOpenedHoldings {
    /// ``SyncJoinHoldings/empty`` under a fixed seed, for an exchange whose holdings a test does not read.
    static let empty = SyncJoinOpenedHoldings(holdings: .empty, seed: Data(repeating: 7, count: 32))
}

/// The relay's join slots in memory: numbered from 1, at most two senders and eight messages,
/// and gone once spent. Each device reaches it through a ``FakeRendezvous`` naming its mailbox.
actor FakeSlots {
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

struct FakeRendezvous: SyncJoinRendezvous {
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

func identity() -> SyncIdentity {
    SyncIdentity(
        device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
    )
}

func party(_ identity: SyncIdentity, _ name: String) -> SyncJoinParty {
    SyncJoinParty(identity, name: name, platform: "iOS")
}

/// One side of a join: its identity, and the party the exchange names it as.
struct JoinDevice {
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
struct SlotRelay {
    var offer: (Data) throws -> Data = { $0 }
    var reveal: (Data) throws -> Data = { $0 }
    var holdings: (Data) throws -> Data = { $0 }
}

/// Runs both machines over a slot whose relay is `relay`. Answers each side's last step and the
/// messages in the order they were posted: commit, offer, reveal, holdings.
func exchange(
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
func confirmations(
    _ steps: (host: SyncJoinStep, guest: SyncJoinStep, posted: [Data]),
) throws -> (host: SyncJoinConfirmation, guest: SyncJoinConfirmation) {
    guard case let .confirm(host) = steps.host, case let .confirm(guest) = steps.guest else {
        Issue.record("Expected both sides to confirm, got \(steps.host) and \(steps.guest)")
        throw SyncJoinFailure.malformed
    }
    return (host, guest)
}

/// Welcomes held by device, as the relay's mailboxes would.
actor FakeMail: SyncJoinWelcomeDelivery, SyncJoinWelcomeInbox {
    private(set) var held: [SyncDeviceID: SignedSyncJoinWelcome] = [:]

    func deliver(_ welcome: SignedSyncJoinWelcome, to guest: SyncJoinParty) {
        held[guest.device] = welcome
    }

    func takeWelcome(for confirmation: SyncJoinConfirmation) -> SignedSyncJoinWelcome? {
        held.removeValue(forKey: confirmation.guest.device)
    }
}
