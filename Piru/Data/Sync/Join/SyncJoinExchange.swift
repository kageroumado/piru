import CryptoKit
import Foundation

/// One message as the rendezvous slot holds it: its number (from 1, in arrival order), the
/// mailbox that posted it, and its bytes.
nonisolated struct SyncJoinSlotMessage: Hashable, Sendable {
    let number: Int
    let from: String
    let body: Data
}

/// The rendezvous a join code points at: the relay's `/v1/join/{slot}`. The slot holds at most
/// two senders and eight messages for ten minutes, and is gone once spent.
nonisolated protocol SyncJoinRendezvous: Sendable {
    /// Posts `body` to `slot` as this device's mailbox.
    func post(_ body: Data, to slot: String) async throws
    /// Messages numbered above `after`, oldest first, waiting up to `wait` seconds while there are none.
    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage]
    /// Ends the slot for both sides.
    func spend(_ slot: String) async throws
}

/// Why a join stopped. Every one spends the slot, so a code works once.
nonisolated enum SyncJoinFailure: Error, Hashable, Sendable {
    /// A message out of its place: a gap, a repeat, or one side posting out of turn.
    case outOfOrder
    /// A message from a mailbox that is neither side.
    case thirdSender
    /// Bytes that are not the message expected there.
    case malformed
    /// A message whose keys do not hash to the mailbox that posted it.
    case wrongSender
    /// The new device's keys and nonce do not open its commit.
    case commitMismatch
    /// Someone else posted to the slot before this device's commit.
    case slotTaken
    case expired
}

/// What both devices show once the keys are exchanged: the three words, and who is on each side.
nonisolated struct SyncJoinConfirmation: Hashable, Sendable {
    let host: SyncJoinParty
    let guest: SyncJoinParty
    let journal: UUID
    let transcript: Data

    var words: [String] {
        SyncJoinCheck.wordNumbers(transcript: transcript).map { SyncJoinWords.all[$0] }
    }

    init(host: SyncJoinParty, guest: SyncJoinParty, journal: UUID, hostNonce: Data, guestNonce: Data) {
        self.host = host
        self.guest = guest
        self.journal = journal
        transcript = SyncJoinCheck.transcript(old: host, new: guest, oldNonce: hostNonce, nonce: guestNonce)
    }
}

/// What a side does after taking a message.
nonisolated enum SyncJoinStep: Hashable, Sendable {
    case wait
    case post(Data)
    case confirm(SyncJoinConfirmation)
    case fail(SyncJoinFailure)
}

/// The device that has the journal. The slot must read, in order: the new device's commit, this
/// device's offer, the new device's reveal. Anything else fails.
nonisolated struct SyncJoinHost: Sendable {
    enum State: Hashable, Sendable {
        case waitingForCommit
        case waitingForOwnOffer(commit: Data, guest: String)
        case waitingForReveal(commit: Data, guest: String)
        case confirming(SyncJoinConfirmation)
        case failed(SyncJoinFailure)
    }

    let me: SyncJoinParty
    let journal: UUID
    /// Sent in the offer, after the new device's commit has fixed its own nonce.
    private let nonce: Data
    private(set) var state = State.waitingForCommit
    /// The number of the last message taken.
    private(set) var seen = 0
    private var offer: Data?

    init(me: SyncJoinParty, journal: UUID, nonce: Data) {
        self.me = me
        self.journal = journal
        self.nonce = nonce
    }

    init(me: SyncJoinParty, journal: UUID) {
        self.init(me: me, journal: journal, nonce: SyncJoinMessage.freshNonce())
    }

    var isDone: Bool {
        switch state {
        case .confirming, .failed: true
        default: false
        }
    }

    mutating func receive(_ message: SyncJoinSlotMessage) -> SyncJoinStep {
        guard !isDone else { return fail(.outOfOrder) }
        guard message.number == seen + 1 else { return fail(.outOfOrder) }
        seen = message.number
        switch state {
        case .waitingForCommit:
            guard message.from != me.mailbox else { return fail(.outOfOrder) }
            guard case let .commit(commit) = SyncJoinMessage.decode(message.body) else { return fail(.malformed) }
            guard let offer = try? SyncJoinMessage.offer(me, journal: journal, nonce: nonce).encoded else {
                return fail(.malformed)
            }
            self.offer = offer
            state = .waitingForOwnOffer(commit: commit, guest: message.from)
            return .post(offer)
        case let .waitingForOwnOffer(commit, guest):
            guard message.from == me.mailbox else { return fail(message.from == guest ? .outOfOrder : .thirdSender) }
            guard message.body == offer else { return fail(.malformed) }
            state = .waitingForReveal(commit: commit, guest: guest)
            return .wait
        case let .waitingForReveal(commit, guest):
            guard message.from == guest else { return fail(message.from == me.mailbox ? .outOfOrder : .thirdSender) }
            guard case let .reveal(party, nonce) = SyncJoinMessage.decode(message.body) else { return fail(.malformed) }
            guard party.mailbox == guest else { return fail(.wrongSender) }
            guard SyncJoinMessage.commitment(signingKey: party.signingKey, agreementKey: party.agreementKey, nonce: nonce)
                == commit
            else { return fail(.commitMismatch) }
            guard party.device != me.device, party.signingKey != me.signingKey else { return fail(.wrongSender) }
            let confirmation = SyncJoinConfirmation(
                host: me, guest: party, journal: journal, hostNonce: self.nonce, guestNonce: nonce,
            )
            state = .confirming(confirmation)
            return .confirm(confirmation)
        case .confirming, .failed:
            return fail(.outOfOrder)
        }
    }

    private mutating func fail(_ failure: SyncJoinFailure) -> SyncJoinStep {
        state = .failed(failure)
        return .fail(failure)
    }
}

/// The new device. It posts its commit first and must find it as the slot's first message; then
/// the offer from the other device; then it reveals its keys and nonce.
nonisolated struct SyncJoinGuest: Sendable {
    enum State: Hashable, Sendable {
        case waitingForOwnCommit
        case waitingForOffer
        case waitingForOwnReveal(host: SyncJoinParty, journal: UUID, hostNonce: Data, mailbox: String)
        case confirming(SyncJoinConfirmation)
        case failed(SyncJoinFailure)
    }

    let me: SyncJoinParty
    private let nonce: Data
    private(set) var state = State.waitingForOwnCommit
    private(set) var seen = 0
    private var reveal: Data?

    init(me: SyncJoinParty, nonce: Data) {
        self.me = me
        self.nonce = nonce
    }

    init(me: SyncJoinParty) {
        self.init(me: me, nonce: SyncJoinMessage.freshNonce())
    }

    /// The first message: posted before reading anything.
    var commit: Data {
        get throws {
            try SyncJoinMessage.commit(SyncJoinMessage.commitment(
                signingKey: me.signingKey, agreementKey: me.agreementKey, nonce: nonce,
            )).encoded
        }
    }

    var isDone: Bool {
        switch state {
        case .confirming, .failed: true
        default: false
        }
    }

    mutating func receive(_ message: SyncJoinSlotMessage) -> SyncJoinStep {
        guard !isDone else { return fail(.outOfOrder) }
        guard message.number == seen + 1 else { return fail(.outOfOrder) }
        seen = message.number
        switch state {
        case .waitingForOwnCommit:
            guard message.from == me.mailbox, message.body == (try? commit) else { return fail(.slotTaken) }
            state = .waitingForOffer
            return .wait
        case .waitingForOffer:
            guard message.from != me.mailbox else { return fail(.outOfOrder) }
            guard case let .offer(party, journal, hostNonce) = SyncJoinMessage.decode(message.body) else {
                return fail(.malformed)
            }
            guard party.mailbox == message.from else { return fail(.wrongSender) }
            guard party.device != me.device, party.signingKey != me.signingKey else { return fail(.wrongSender) }
            guard let reveal = try? SyncJoinMessage.reveal(me, nonce: nonce).encoded else { return fail(.malformed) }
            self.reveal = reveal
            state = .waitingForOwnReveal(host: party, journal: journal, hostNonce: hostNonce, mailbox: message.from)
            return .post(reveal)
        case let .waitingForOwnReveal(party, journal, hostNonce, mailbox):
            guard message.from == me.mailbox else { return fail(message.from == mailbox ? .outOfOrder : .thirdSender) }
            guard message.body == reveal else { return fail(.malformed) }
            let confirmation = SyncJoinConfirmation(
                host: party, guest: me, journal: journal, hostNonce: hostNonce, guestNonce: nonce,
            )
            state = .confirming(confirmation)
            return .confirm(confirmation)
        case .confirming, .failed:
            return fail(.outOfOrder)
        }
    }

    private mutating func fail(_ failure: SyncJoinFailure) -> SyncJoinStep {
        state = .failed(failure)
        return .fail(failure)
    }
}

/// Runs a side over a rendezvous until both devices can show the check words. A failure, an
/// expiry or a cancellation spends the slot before it throws.
nonisolated enum SyncJoinExchange {
    /// The old device: waits for the new device, answers it, and returns the confirmation to show.
    /// After the person's answer the caller spends the slot (``SyncJoinRendezvous/spend(_:)``).
    static func host(
        code: SyncJoinCode, me: SyncJoinParty, journal: UUID, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant,
    ) async throws -> SyncJoinConfirmation {
        var machine = SyncJoinHost(me: me, journal: journal)
        return try await run(slot: code.slot, rendezvous: rendezvous, deadline: deadline, seen: { machine.seen }) {
            machine.receive($0)
        }
    }

    /// The new device: commits, reads the offer, reveals, and returns the confirmation to show.
    /// The old device spends the slot once the person answers; the welcome follows by mailbox.
    static func guest(
        code: SyncJoinCode, machine: SyncJoinGuest, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant,
    ) async throws -> SyncJoinConfirmation {
        var machine = machine
        do {
            try await rendezvous.post(machine.commit, to: code.slot)
        } catch {
            try? await rendezvous.spend(code.slot)
            throw error
        }
        return try await run(slot: code.slot, rendezvous: rendezvous, deadline: deadline, seen: { machine.seen }) {
            machine.receive($0)
        }
    }

    private static func run(
        slot: String, rendezvous: some SyncJoinRendezvous, deadline: ContinuousClock.Instant,
        seen: () -> Int, receive: (SyncJoinSlotMessage) -> SyncJoinStep,
    ) async throws -> SyncJoinConfirmation {
        do {
            while true {
                try Task.checkCancellation()
                let left = ContinuousClock.now.duration(to: deadline)
                guard left > .zero else { throw SyncJoinFailure.expired }
                let wait = min(25, max(0, Int(left.components.seconds)))
                for message in try await rendezvous.messages(in: slot, after: seen(), wait: wait) {
                    switch receive(message) {
                    case .wait: continue
                    case let .post(body): try await rendezvous.post(body, to: slot)
                    case let .confirm(confirmation): return confirmation
                    case let .fail(failure): throw failure
                    }
                }
            }
        } catch {
            try? await rendezvous.spend(slot)
            throw error
        }
    }
}
