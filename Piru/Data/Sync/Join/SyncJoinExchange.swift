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
    /// A scanned code's proof does not check out: the other side saw other keys, or never held
    /// the QR code's secret. The screens treat it as They Don't Match.
    case proofMismatch
    case expired
}

/// What both devices show once the keys are exchanged: who is on each side, and either the three
/// words or, when the new device scanned the code and both proofs checked out, nothing to compare.
nonisolated struct SyncJoinConfirmation: Hashable, Sendable {
    let host: SyncJoinParty
    let guest: SyncJoinParty
    let journal: UUID
    let transcript: Data
    /// Both sides proved they hold the QR code's secret over this transcript, so the words have
    /// nothing left to check.
    let scanned: Bool
    /// What each side holds, when both sent it: `nil` on both after an exchange with a device
    /// that sends none. Both are in the transcript, so they are what the other device signed for.
    let hostHoldings: SyncJoinHoldings?
    let guestHoldings: SyncJoinHoldings?

    var words: [String] {
        SyncJoinCheck.wordNumbers(transcript: transcript).map { SyncJoinWords.all[$0] }
    }

    /// The new device holds records of its own, so admitting it makes two journals one. `false`
    /// when it holds none or did not say.
    var mergesJournals: Bool {
        guestHoldings?.hasRecords == true
    }

    /// Both journals name an owner and the names differ: the sign of two people, where a join
    /// is for one person's devices.
    var ownersDiffer: Bool {
        SyncJoinHoldings.ownersDiffer(hostHoldings, guestHoldings)
    }

    init(
        host: SyncJoinParty, guest: SyncJoinParty, journal: UUID, hostNonce: Data, guestNonce: Data, scanned: Bool = false,
        holdings: (host: SyncJoinHoldings, guest: SyncJoinHoldings)? = nil,
    ) {
        self.host = host
        self.guest = guest
        self.journal = journal
        self.scanned = scanned
        hostHoldings = holdings?.host
        guestHoldings = holdings?.guest
        transcript = SyncJoinCheck.transcript(
            old: host, new: guest, journal: journal, oldNonce: hostNonce, nonce: guestNonce,
            holdings: holdings.map { (old: $0.host, new: $0.guest) },
        )
    }

    private init(_ confirmation: Self, scanned: Bool) {
        host = confirmation.host
        guest = confirmation.guest
        journal = confirmation.journal
        transcript = confirmation.transcript
        hostHoldings = confirmation.hostHoldings
        guestHoldings = confirmation.guestHoldings
        self.scanned = scanned
    }

    func provedByScan() -> Self {
        Self(self, scanned: true)
    }
}

/// What a side does after taking a message.
nonisolated enum SyncJoinStep: Hashable, Sendable {
    case wait
    case post(Data)
    /// The words are known and the person may compare them while this side waits for more: a
    /// new device that scanned the code, waiting for the old device's proof.
    case show(SyncJoinConfirmation)
    case confirm(SyncJoinConfirmation)
    case fail(SyncJoinFailure)
}

/// The device that has the journal. The slot must read, in order: the new device's commit, this
/// device's offer, the new device's reveal, and after a reveal that carries a proof, this
/// device's own proof. Anything else fails.
///
/// With `holdings` the offer says what this device's journal holds. A reveal that answers with
/// the new device's own must open its nonce to them, and both then go into the transcript; a
/// reveal that answers with none (an earlier build) leaves the transcript without either.
nonisolated struct SyncJoinHost: Sendable {
    enum State: Hashable, Sendable {
        case waitingForCommit
        case waitingForOwnOffer(commit: Data, guest: String)
        case waitingForReveal(commit: Data, guest: String)
        case waitingForOwnProof(SyncJoinConfirmation, guest: String)
        case confirming(SyncJoinConfirmation)
        case failed(SyncJoinFailure)
    }

    let me: SyncJoinParty
    let journal: UUID
    /// Sent in the offer, after the new device's commit has fixed its own nonce.
    private let nonce: Data
    /// The secret the QR code holds beside the code, which a new device that scanned it proves.
    private let secret: Data?
    private let holdings: SyncJoinHoldings?
    private(set) var state = State.waitingForCommit
    /// The number of the last message taken.
    private(set) var seen = 0
    private var offer: Data?
    private var proof: Data?

    init(me: SyncJoinParty, journal: UUID, nonce: Data, secret: Data? = nil, holdings: SyncJoinHoldings? = nil) {
        self.me = me
        self.journal = journal
        self.nonce = nonce
        self.secret = secret
        self.holdings = holdings
    }

    init(me: SyncJoinParty, journal: UUID, secret: Data? = nil, holdings: SyncJoinHoldings? = nil) {
        self.init(me: me, journal: journal, nonce: SyncJoinMessage.freshNonce(), secret: secret, holdings: holdings)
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
            guard let offer = try? SyncJoinMessage.offer(me, journal: journal, nonce: nonce, holdings: holdings).encoded else {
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
            guard case let .reveal(party, nonce, guestProof, opened) = SyncJoinMessage.decode(message.body) else {
                return fail(.malformed)
            }
            guard party.mailbox == guest else { return fail(.wrongSender) }
            guard SyncJoinMessage.commitment(party, nonce: nonce) == commit else { return fail(.commitMismatch) }
            guard party.device != me.device, party.signingKey != me.signingKey else { return fail(.wrongSender) }
            var exchanged: (host: SyncJoinHoldings, guest: SyncJoinHoldings)?
            if let opened {
                // Holdings answer holdings, and the nonce the commit fixed must open to them.
                guard let holdings else { return fail(.malformed) }
                guard SyncJoinHoldings.nonce(seed: opened.seed, holdings: opened.holdings) == nonce else {
                    return fail(.commitMismatch)
                }
                exchanged = (host: holdings, guest: opened.holdings)
            }
            let confirmation = SyncJoinConfirmation(
                host: me, guest: party, journal: journal, hostNonce: self.nonce, guestNonce: nonce, holdings: exchanged,
            )
            // A reveal without a proof is a typed code: the words decide.
            guard let guestProof else {
                state = .confirming(confirmation)
                return .confirm(confirmation)
            }
            guard let secret, SyncJoinScanProof.verify(
                guestProof, .guest, transcript: confirmation.transcript, secret: secret,
            ) else { return fail(.proofMismatch) }
            let proof = SyncJoinScanProof.proof(.host, transcript: confirmation.transcript, secret: secret)
            guard let body = try? SyncJoinMessage.proof(proof).encoded else { return fail(.malformed) }
            self.proof = body
            state = .waitingForOwnProof(confirmation.provedByScan(), guest: guest)
            return .post(body)
        case let .waitingForOwnProof(confirmation, guest):
            guard message.from == me.mailbox else { return fail(message.from == guest ? .outOfOrder : .thirdSender) }
            guard message.body == proof else { return fail(.malformed) }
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
/// the offer from the other device; then it reveals its keys and nonce. A device that scanned
/// the code puts its proof in the reveal and waits for the other device's proof after it.
///
/// With `holdings` its nonce is made from a seed and what this device holds
/// (``SyncJoinHoldings/nonce(seed:holdings:)``). After an offer that says what the old device
/// holds, the reveal carries both, and the transcript takes both sides' holdings; after an offer
/// that says nothing (an earlier build) the reveal says nothing either.
nonisolated struct SyncJoinGuest: Sendable {
    enum State: Hashable, Sendable {
        case waitingForOwnCommit
        case waitingForOffer
        case waitingForOwnReveal(
            host: SyncJoinParty, journal: UUID, hostNonce: Data, mailbox: String, hostHoldings: SyncJoinHoldings?,
        )
        case waitingForProof(SyncJoinConfirmation, mailbox: String)
        case confirming(SyncJoinConfirmation)
        case failed(SyncJoinFailure)
    }

    let me: SyncJoinParty
    private let nonce: Data
    /// The secret from the scanned QR code; `nil` for a typed code.
    private let secret: Data?
    /// What this device holds and the seed its nonce opens to them with.
    private let opened: SyncJoinOpenedHoldings?
    private(set) var state = State.waitingForOwnCommit
    private(set) var seen = 0
    private var reveal: Data?

    init(me: SyncJoinParty, nonce: Data, secret: Data? = nil) {
        self.me = me
        self.nonce = nonce
        self.secret = secret
        opened = nil
    }

    /// A new device that says what it holds, its nonce made from `seed` and `holdings`.
    init(me: SyncJoinParty, seed: Data, holdings: SyncJoinHoldings, secret: Data? = nil) {
        self.me = me
        nonce = SyncJoinHoldings.nonce(seed: seed, holdings: holdings)
        self.secret = secret
        opened = SyncJoinOpenedHoldings(holdings: holdings, seed: seed)
    }

    init(me: SyncJoinParty, secret: Data? = nil, holdings: SyncJoinHoldings? = nil) {
        if let holdings {
            self.init(me: me, seed: SyncJoinMessage.freshNonce(), holdings: holdings, secret: secret)
        } else {
            self.init(me: me, nonce: SyncJoinMessage.freshNonce(), secret: secret)
        }
    }

    /// The first message: posted before reading anything.
    var commit: Data {
        get throws {
            try SyncJoinMessage.commit(SyncJoinMessage.commitment(me, nonce: nonce)).encoded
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
            guard case let .offer(party, journal, hostNonce, hostHoldings) = SyncJoinMessage.decode(message.body) else {
                return fail(.malformed)
            }
            guard party.mailbox == message.from else { return fail(.wrongSender) }
            guard party.device != me.device, party.signingKey != me.signingKey else { return fail(.wrongSender) }
            // Holdings are exchanged or left out together, so both sides hash the same transcript.
            let answered = hostHoldings == nil ? nil : opened
            let exchanged = Self.exchanged(host: hostHoldings, guest: answered?.holdings)
            let proof = secret.map { secret in
                SyncJoinScanProof.proof(
                    .guest,
                    transcript: SyncJoinCheck.transcript(
                        old: party, new: me, journal: journal, oldNonce: hostNonce, nonce: nonce,
                        holdings: exchanged.map { (old: $0.host, new: $0.guest) },
                    ),
                    secret: secret,
                )
            }
            guard let reveal = try? SyncJoinMessage.reveal(me, nonce: nonce, proof: proof, holdings: answered).encoded else {
                return fail(.malformed)
            }
            self.reveal = reveal
            state = .waitingForOwnReveal(
                host: party, journal: journal, hostNonce: hostNonce, mailbox: message.from,
                hostHoldings: answered == nil ? nil : hostHoldings,
            )
            return .post(reveal)
        case let .waitingForOwnReveal(party, journal, hostNonce, mailbox, hostHoldings):
            guard message.from == me.mailbox else { return fail(message.from == mailbox ? .outOfOrder : .thirdSender) }
            guard message.body == reveal else { return fail(.malformed) }
            let confirmation = SyncJoinConfirmation(
                host: party, guest: me, journal: journal, hostNonce: hostNonce, guestNonce: nonce,
                holdings: Self.exchanged(host: hostHoldings, guest: opened?.holdings),
            )
            guard secret != nil else {
                state = .confirming(confirmation)
                return .confirm(confirmation)
            }
            // The old device cannot tell a reveal whose proof the relay stripped from a typed
            // code's, and then shows the words; so this side has the same words ready to show.
            state = .waitingForProof(confirmation, mailbox: mailbox)
            return .show(confirmation)
        case let .waitingForProof(confirmation, mailbox):
            guard message.from == mailbox else { return fail(message.from == me.mailbox ? .outOfOrder : .thirdSender) }
            guard case let .proof(proof) = SyncJoinMessage.decode(message.body) else { return fail(.malformed) }
            guard let secret, SyncJoinScanProof.verify(proof, .host, transcript: confirmation.transcript, secret: secret)
            else { return fail(.proofMismatch) }
            let proved = confirmation.provedByScan()
            state = .confirming(proved)
            return .confirm(proved)
        case .confirming, .failed:
            return fail(.outOfOrder)
        }
    }

    private static func exchanged(
        host: SyncJoinHoldings?, guest: SyncJoinHoldings?,
    ) -> (host: SyncJoinHoldings, guest: SyncJoinHoldings)? {
        guard let host, let guest else { return nil }
        return (host: host, guest: guest)
    }

    private mutating func fail(_ failure: SyncJoinFailure) -> SyncJoinStep {
        state = .failed(failure)
        return .fail(failure)
    }
}

/// Runs a side over a rendezvous until both devices can confirm. A failure, an expiry or a
/// cancellation spends the slot before it throws.
nonisolated enum SyncJoinExchange {
    /// The old device: waits for the new device, answers it, and returns the confirmation to show.
    /// `secret` is the one its QR code holds beside the code. After the person's answer the caller
    /// spends the slot (``SyncJoinRendezvous/spend(_:)``).
    static func host(
        code: SyncJoinCode, secret: Data? = nil, me: SyncJoinParty, journal: UUID,
        holdings: SyncJoinHoldings? = nil, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant,
    ) async throws -> SyncJoinConfirmation {
        var machine = SyncJoinHost(me: me, journal: journal, secret: secret, holdings: holdings)
        return try await run(
            slot: code.slot, rendezvous: rendezvous, deadline: deadline, seen: { machine.seen }, show: { _ in },
        ) {
            machine.receive($0)
        }
    }

    /// The new device: commits, reads the offer, reveals, and returns the confirmation to show.
    /// The old device spends the slot once the person answers; the welcome follows by mailbox.
    ///
    /// A device that scanned the code calls `showWords` with the words confirmation as soon as
    /// its reveal is in the slot, then keeps waiting for the old device's proof and returns the
    /// proved confirmation. The old device shows words whenever the reveal it reads has no proof,
    /// which the relay can arrange, so the person must be able to compare them here too.
    static func guest(
        code: SyncJoinCode, machine: SyncJoinGuest, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant, showWords: (SyncJoinConfirmation) -> Void = { _ in },
    ) async throws -> SyncJoinConfirmation {
        var machine = machine
        do {
            try await rendezvous.post(machine.commit, to: code.slot)
        } catch {
            try? await rendezvous.spend(code.slot)
            throw error
        }
        return try await run(
            slot: code.slot, rendezvous: rendezvous, deadline: deadline, seen: { machine.seen }, show: showWords,
        ) {
            machine.receive($0)
        }
    }

    private static func run(
        slot: String, rendezvous: some SyncJoinRendezvous, deadline: ContinuousClock.Instant,
        seen: () -> Int, show: (SyncJoinConfirmation) -> Void, receive: (SyncJoinSlotMessage) -> SyncJoinStep,
    ) async throws -> SyncJoinConfirmation {
        do {
            while true {
                try Task.checkCancellation()
                let left = ContinuousClock.now.duration(to: deadline)
                guard left > .zero else { throw SyncJoinFailure.expired }
                let remainingSeconds = Int(left.components.seconds) + (left.components.attoseconds > 0 ? 1 : 0)
                let wait = min(25, max(1, remainingSeconds))
                for message in try await rendezvous.messages(in: slot, after: seen(), wait: wait) {
                    switch receive(message) {
                    case .wait: continue
                    case let .post(body): try await rendezvous.post(body, to: slot)
                    case let .show(confirmation): show(confirmation)
                    case let .confirm(confirmation): return confirmation
                    case let .fail(failure): throw failure
                    }
                }
            }
        } catch {
            // Spend in an uncancelled task so a user cancel (which cancels this task) still sends
            // `DELETE /v1/join/{slot}` instead of aborting with `CancellationError`.
            if Task.isCancelled {
                Task.detached(name: "Spend cancelled join slot") { try? await rendezvous.spend(slot) }
            } else {
                try? await rendezvous.spend(slot)
            }
            throw error
        }
    }
}
