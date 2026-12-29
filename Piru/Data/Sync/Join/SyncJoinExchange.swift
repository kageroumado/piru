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
/// two senders and eight messages for ten minutes, and is gone once spent. An exchange takes
/// four of the messages and each side's "share instead" one more.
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
    /// What a side opened does not match what it sent first: the new device's keys and nonce
    /// against its commit, its holdings against its nonce, or the old device's holdings against
    /// the commit in its offer.
    case commitMismatch
    /// Someone else posted to the slot before this device's commit.
    case slotTaken
    /// A scanned code's proof does not check out: the other side saw other keys, or never held
    /// the QR code's secret. The screens treat it as They Don't Match.
    case proofMismatch
    /// The other side's sealed holdings do not open: it agreed a key with other keys, or one
    /// side mixed in a QR code's secret the other did not. The screens treat it as They Don't Match.
    case sealMismatch
    case expired
}

/// What both devices show once the keys and holdings are exchanged: who is on each side, what
/// each journal holds, and either the three words or, when the new device scanned the code and
/// both proofs checked out, nothing to compare.
nonisolated struct SyncJoinConfirmation: Hashable, Sendable {
    let host: SyncJoinParty
    let guest: SyncJoinParty
    let journal: UUID
    let transcript: Data
    /// Both sides proved they hold the QR code's secret over this transcript, so the words have
    /// nothing left to check.
    let scanned: Bool
    /// What each side holds. The transcript fixes both, so they are what the other device
    /// signed for.
    let hostHoldings: SyncJoinHoldings
    let guestHoldings: SyncJoinHoldings
    /// Both devices know the new device's "confirmed" (``SyncJoinOpenedHoldings/confirms``):
    /// the new device posts it after its person's yes, and the old device admits it only once it
    /// has read it. With a build before it on either side, the old device admits on its own
    /// person's yes.
    let guestConfirms: Bool

    var words: [String] {
        SyncJoinCheck.wordNumbers(transcript: transcript).map { SyncJoinWords.all[$0] }
    }

    /// The new device holds records of its own, so admitting it makes two journals one.
    var mergesJournals: Bool {
        guestHoldings.hasRecords
    }

    /// Both journals name an owner and the names differ: the sign of two people, where a join
    /// is for one person's devices.
    var ownersDiffer: Bool {
        SyncJoinHoldings.ownersDiffer(hostHoldings, guestHoldings)
    }

    /// The transcript takes the old device's commit and the new device's nonce from the opened
    /// holdings themselves, so it fixes exactly the holdings this confirmation shows.
    init(
        host: SyncJoinParty, guest: SyncJoinParty, journal: UUID, hostNonce: Data,
        hostHoldings: SyncJoinOpenedHoldings, guestHoldings: SyncJoinOpenedHoldings, scanned: Bool = false,
    ) {
        self.host = host
        self.guest = guest
        self.journal = journal
        self.scanned = scanned
        self.hostHoldings = hostHoldings.holdings
        self.guestHoldings = guestHoldings.holdings
        guestConfirms = hostHoldings.confirms == true && guestHoldings.confirms == true
        transcript = SyncJoinCheck.transcript(
            old: host, new: guest, journal: journal, oldNonce: hostNonce, nonce: guestHoldings.nonce,
            holdingsCommit: hostHoldings.commitment,
        )
    }
}

/// What the new device's person answered, as the old device reads it from the slot before it
/// admits the new device (``SyncJoinExchange/awaitConfirmation(_:from:slot:rendezvous:until:)``).
nonisolated enum SyncJoinGuestAnswer: Hashable, Sendable {
    /// They said yes: the old device may admit it.
    case confirmed
    /// Its owner asked to share journals in place of the join.
    case sharesInstead
}

/// What a side does after taking a message.
nonisolated enum SyncJoinStep: Hashable, Sendable {
    case wait
    case post(Data)
    case confirm(SyncJoinConfirmation)
    case fail(SyncJoinFailure)
}

/// The device that has the journal. The slot must read, in order: the new device's commit, this
/// device's offer, the new device's reveal, and this device's holdings. Anything else fails.
///
/// The offer commits to what this device's journal holds. The reveal carries the new device's
/// holdings sealed to this device (``SyncJoinHoldingsSeal``); they must open, and its nonce must
/// open to them. This device then posts its own, sealed to the new device, and confirms once the
/// slot shows them. A reveal with a proof is a scanned code: the QR code's secret is then in
/// both seals' key, and this device's proof goes out beside its holdings.
nonisolated struct SyncJoinHost: Sendable {
    enum State: Hashable, Sendable {
        case waitingForCommit
        case waitingForOwnOffer(commit: Data, guest: String)
        case waitingForReveal(commit: Data, guest: String)
        case waitingForOwnHoldings(SyncJoinConfirmation, guest: String)
        case confirming(SyncJoinConfirmation)
        case failed(SyncJoinFailure)
    }

    let me: SyncJoinParty
    let journal: UUID
    /// The private half of `me`'s agreement key, which opens what the new device seals.
    private let agreementKey: Curve25519.KeyAgreement.PrivateKey
    /// Sent in the offer, after the new device's commit has fixed its own nonce.
    private let nonce: Data
    /// The secret the QR code holds beside the code, which a new device that scanned it proves.
    private let secret: Data?
    /// What this device holds and the seed its offer's commit opens to them with.
    private let opened: SyncJoinOpenedHoldings
    private(set) var state = State.waitingForCommit
    /// The number of the last message taken.
    private(set) var seen = 0
    /// This device's last post, which the slot must show back unchanged.
    private var posted: Data?

    init(
        me: SyncJoinParty, agreementKey: Curve25519.KeyAgreement.PrivateKey, journal: UUID, nonce: Data, seed: Data,
        secret: Data? = nil, holdings: SyncJoinHoldings,
    ) {
        self.me = me
        self.agreementKey = agreementKey
        self.journal = journal
        self.nonce = nonce
        self.secret = secret
        opened = SyncJoinOpenedHoldings(holdings: holdings, seed: seed, confirms: true)
    }

    init(
        me: SyncJoinParty, agreementKey: Curve25519.KeyAgreement.PrivateKey, journal: UUID, secret: Data? = nil,
        holdings: SyncJoinHoldings,
    ) {
        self.init(
            me: me, agreementKey: agreementKey, journal: journal, nonce: SyncJoinMessage.freshNonce(),
            seed: SyncJoinMessage.freshNonce(), secret: secret, holdings: holdings,
        )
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
            let offer = SyncJoinMessage.offer(me, journal: journal, nonce: nonce, holdingsCommit: opened.commitment)
            guard let body = try? offer.encoded else { return fail(.malformed) }
            posted = body
            state = .waitingForOwnOffer(commit: commit, guest: message.from)
            return .post(body)
        case let .waitingForOwnOffer(commit, guest):
            guard message.from == me.mailbox else { return fail(message.from == guest ? .outOfOrder : .thirdSender) }
            guard message.body == posted else { return fail(.malformed) }
            state = .waitingForReveal(commit: commit, guest: guest)
            return .wait
        case let .waitingForReveal(commit, guest):
            guard message.from == guest else { return fail(message.from == me.mailbox ? .outOfOrder : .thirdSender) }
            return answer(message.body, commit: commit, guest: guest)
        case let .waitingForOwnHoldings(confirmation, guest):
            guard message.from == me.mailbox else { return fail(message.from == guest ? .outOfOrder : .thirdSender) }
            guard message.body == posted else { return fail(.malformed) }
            state = .confirming(confirmation)
            return .confirm(confirmation)
        case .confirming, .failed:
            return fail(.outOfOrder)
        }
    }

    /// Checks the reveal against the commit, its proof and its nonce, and answers with this
    /// device's holdings.
    private mutating func answer(_ reveal: Data, commit: Data, guest: String) -> SyncJoinStep {
        guard case let .reveal(party, nonce, guestProof, sealed) = SyncJoinMessage.decode(reveal) else {
            return fail(.malformed)
        }
        guard party.mailbox == guest else { return fail(.wrongSender) }
        guard SyncJoinMessage.commitment(party, nonce: nonce) == commit else { return fail(.commitMismatch) }
        guard party.device != me.device, party.signingKey != me.signingKey else { return fail(.wrongSender) }
        let transcript = SyncJoinCheck.transcript(
            old: me, new: party, journal: journal, oldNonce: self.nonce, nonce: nonce, holdingsCommit: opened.commitment,
        )
        // A reveal without a proof is a typed code: no secret is in the seal, and the words decide.
        var proof: Data?
        var sealSecret: Data?
        if let guestProof {
            guard let secret, SyncJoinScanProof.verify(guestProof, .guest, transcript: transcript, secret: secret) else {
                return fail(.proofMismatch)
            }
            proof = SyncJoinScanProof.proof(.host, transcript: transcript, secret: secret)
            sealSecret = secret
        }
        guard let seal = SyncJoinHoldingsSeal(
            mine: agreementKey, theirs: party.agreementKey, oldNonce: self.nonce, newNonce: nonce, secret: sealSecret,
        ) else { return fail(.malformed) }
        guard let theirs = seal.open(sealed, .fromNew) else { return fail(.sealMismatch) }
        guard theirs.nonce == nonce else { return fail(.commitMismatch) }
        guard let mine = try? seal.seal(opened, .fromOld),
              let body = try? SyncJoinMessage.holdings(mine, proof: proof).encoded
        else { return fail(.malformed) }
        let confirmation = SyncJoinConfirmation(
            host: me, guest: party, journal: journal, hostNonce: self.nonce, hostHoldings: opened, guestHoldings: theirs,
            scanned: proof != nil,
        )
        posted = body
        state = .waitingForOwnHoldings(confirmation, guest: guest)
        return .post(body)
    }

    private mutating func fail(_ failure: SyncJoinFailure) -> SyncJoinStep {
        state = .failed(failure)
        return .fail(failure)
    }
}

/// The new device. It posts its commit first and must find it as the slot's first message; then
/// the offer from the other device; then it reveals its keys and nonce with what it holds, sealed
/// to the other device (``SyncJoinHoldingsSeal``); then the other device's holdings, sealed to
/// this one, which must open and match the commit in the offer. Only then does it confirm.
///
/// Its nonce is made from a seed and what it holds (``SyncJoinHoldings/nonce(seed:holdings:)``).
/// A device that scanned the code puts its proof in the reveal, mixes the QR code's secret into
/// both seals' key, and takes the other device's proof beside its holdings.
nonisolated struct SyncJoinGuest: Sendable {
    /// What the offer fixed, kept until the old device's holdings arrive.
    struct Offered: Hashable, Sendable {
        let host: SyncJoinParty
        let journal: UUID
        let hostNonce: Data
        let holdingsCommit: Data
        /// The mailbox that posted the offer.
        let mailbox: String
    }

    enum State: Hashable, Sendable {
        case waitingForOwnCommit
        case waitingForOffer
        case waitingForOwnReveal(Offered)
        case waitingForHoldings(Offered)
        case confirming(SyncJoinConfirmation)
        case failed(SyncJoinFailure)
    }

    let me: SyncJoinParty
    /// The private half of `me`'s agreement key, which opens what the old device seals.
    private let agreementKey: Curve25519.KeyAgreement.PrivateKey
    /// The secret from the scanned QR code; `nil` for a typed code.
    private let secret: Data?
    /// What this device holds and the seed its nonce opens to them with.
    private let opened: SyncJoinOpenedHoldings
    private(set) var state = State.waitingForOwnCommit
    private(set) var seen = 0
    private var reveal: Data?

    init(
        me: SyncJoinParty, agreementKey: Curve25519.KeyAgreement.PrivateKey, seed: Data, holdings: SyncJoinHoldings,
        secret: Data? = nil,
    ) {
        self.me = me
        self.agreementKey = agreementKey
        self.secret = secret
        opened = SyncJoinOpenedHoldings(holdings: holdings, seed: seed, confirms: true)
    }

    init(
        me: SyncJoinParty, agreementKey: Curve25519.KeyAgreement.PrivateKey, holdings: SyncJoinHoldings, secret: Data? = nil,
    ) {
        self.init(me: me, agreementKey: agreementKey, seed: SyncJoinMessage.freshNonce(), holdings: holdings, secret: secret)
    }

    /// The first message: posted before reading anything.
    var commit: Data {
        get throws {
            try SyncJoinMessage.commit(SyncJoinMessage.commitment(me, nonce: opened.nonce)).encoded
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
            return answer(message)
        case let .waitingForOwnReveal(offered):
            guard message.from == me.mailbox else { return fail(message.from == offered.mailbox ? .outOfOrder : .thirdSender) }
            guard message.body == reveal else { return fail(.malformed) }
            state = .waitingForHoldings(offered)
            return .wait
        case let .waitingForHoldings(offered):
            guard message.from == offered.mailbox else { return fail(message.from == me.mailbox ? .outOfOrder : .thirdSender) }
            return finish(message.body, offered)
        case .confirming, .failed:
            return fail(.outOfOrder)
        }
    }

    /// Checks the offer and answers with the reveal.
    private mutating func answer(_ message: SyncJoinSlotMessage) -> SyncJoinStep {
        guard case let .offer(party, journal, hostNonce, holdingsCommit) = SyncJoinMessage.decode(message.body) else {
            return fail(.malformed)
        }
        guard party.mailbox == message.from else { return fail(.wrongSender) }
        guard party.device != me.device, party.signingKey != me.signingKey else { return fail(.wrongSender) }
        let offered = Offered(
            host: party, journal: journal, hostNonce: hostNonce, holdingsCommit: holdingsCommit, mailbox: message.from,
        )
        let proof = secret.map { SyncJoinScanProof.proof(.guest, transcript: transcript(offered), secret: $0) }
        guard let sealed = try? seal(offered)?.seal(opened, .fromNew),
              let reveal = try? SyncJoinMessage.reveal(me, nonce: opened.nonce, proof: proof, holdings: sealed).encoded
        else { return fail(.malformed) }
        self.reveal = reveal
        state = .waitingForOwnReveal(offered)
        return .post(reveal)
    }

    /// Takes the old device's holdings: its proof when this device scanned the code, the seal,
    /// and the commit its offer made.
    private mutating func finish(_ body: Data, _ offered: Offered) -> SyncJoinStep {
        guard case let .holdings(sealed, proof) = SyncJoinMessage.decode(body) else { return fail(.malformed) }
        if let secret {
            guard let proof, SyncJoinScanProof.verify(proof, .host, transcript: transcript(offered), secret: secret) else {
                return fail(.proofMismatch)
            }
        } else if proof != nil {
            return fail(.malformed)
        }
        guard let theirs = seal(offered)?.open(sealed, .fromOld) else { return fail(.sealMismatch) }
        guard theirs.commitment == offered.holdingsCommit else { return fail(.commitMismatch) }
        let confirmation = SyncJoinConfirmation(
            host: offered.host, guest: me, journal: offered.journal, hostNonce: offered.hostNonce, hostHoldings: theirs,
            guestHoldings: opened, scanned: secret != nil,
        )
        state = .confirming(confirmation)
        return .confirm(confirmation)
    }

    private func transcript(_ offered: Offered) -> Data {
        SyncJoinCheck.transcript(
            old: offered.host, new: me, journal: offered.journal, oldNonce: offered.hostNonce, nonce: opened.nonce,
            holdingsCommit: offered.holdingsCommit,
        )
    }

    private func seal(_ offered: Offered) -> SyncJoinHoldingsSeal? {
        SyncJoinHoldingsSeal(
            mine: agreementKey, theirs: offered.host.agreementKey, oldNonce: offered.hostNonce, newNonce: opened.nonce,
            secret: secret,
        )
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
    /// `secret` is the one its QR code holds beside the code, `agreementKey` the private half of
    /// `me`'s, and `holdings` what its journal holds. After the person's answer the caller spends
    /// the slot (``SyncJoinRendezvous/spend(_:)``).
    static func host(
        code: SyncJoinCode, secret: Data? = nil, me: SyncJoinParty, agreementKey: Curve25519.KeyAgreement.PrivateKey,
        journal: UUID, holdings: SyncJoinHoldings, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant,
    ) async throws -> SyncJoinConfirmation {
        var machine = SyncJoinHost(me: me, agreementKey: agreementKey, journal: journal, secret: secret, holdings: holdings)
        return try await run(slot: code.slot, rendezvous: rendezvous, deadline: deadline, seen: { machine.seen }) {
            machine.receive($0)
        }
    }

    /// The new device: commits, reads the offer, reveals, takes the old device's holdings, and
    /// returns the confirmation to show. The old device spends the slot once the person answers;
    /// the welcome follows by mailbox.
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
                for message in try await rendezvous.messages(in: slot, after: seen(), wait: longPoll(until: deadline)) {
                    switch receive(message) {
                    case .wait: continue
                    case let .post(body): try await rendezvous.post(body, to: slot)
                    case let .confirm(confirmation): return confirmation
                    case let .fail(failure): throw failure
                    }
                }
            }
        } catch {
            // A new unstructured task is never born cancelled, so after a user cancel (which
            // cancels this task) the spend still sends `DELETE /v1/join/{slot}` instead of aborting
            // with `CancellationError`.
            if Task.isCancelled {
                Task(name: "Spend cancelled join slot") { try? await rendezvous.spend(slot) }
            } else {
                try? await rendezvous.spend(slot)
            }
            throw error
        }
    }

    /// Seconds one read of the slot waits: up to 25, and no longer than `deadline` leaves.
    private static func longPoll(until deadline: ContinuousClock.Instant) throws -> Int {
        let left = ContinuousClock.now.duration(to: deadline)
        guard left > .zero else { throw SyncJoinFailure.expired }
        let remainingSeconds = Int(left.components.seconds) + (left.components.attoseconds > 0 ? 1 : 0)
        return min(25, max(1, remainingSeconds))
    }

    /// Posts this device's "share instead" to the slot of an exchange both devices confirmed.
    /// The slot stays open for the other device to read it, which spends it once its person
    /// answers.
    static func shareInstead(_ seal: SyncJoinShareSeal, slot: String, rendezvous: some SyncJoinRendezvous) async throws {
        try await rendezvous.post(SyncJoinMessage.shareInstead(seal.sealed()).encoded, to: slot)
    }

    /// Returns once `other`'s "share instead" for this exchange is in the slot. A message from
    /// any other mailbox, or one `seal` does not open, is passed over: a relay that alters or
    /// forges one surfaces nothing. Throws when the slot is spent or `deadline` passes, and
    /// spends nothing itself.
    static func awaitShareInstead(
        _ seal: SyncJoinShareSeal, from other: SyncJoinParty, slot: String, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant,
    ) async throws {
        var seen = SyncJoinMessage.exchangeLength
        while true {
            try Task.checkCancellation()
            for message in try await rendezvous.messages(in: slot, after: seen, wait: longPoll(until: deadline)) {
                seen = max(seen, message.number)
                guard message.from == other.mailbox, case let .shareInstead(sealed) = SyncJoinMessage.decode(message.body),
                      seal.opens(sealed)
                else { continue }
                return
            }
        }
    }

    /// One read of the slot, with no wait: whether `other`'s "share instead" for this exchange
    /// is in it. Passes over what ``awaitShareInstead(_:from:slot:rendezvous:until:)`` does.
    static func holdsShareInstead(
        _ seal: SyncJoinShareSeal, from other: SyncJoinParty, slot: String, rendezvous: some SyncJoinRendezvous,
    ) async throws -> Bool {
        try await rendezvous.messages(in: slot, after: SyncJoinMessage.exchangeLength, wait: 0).contains { message in
            guard message.from == other.mailbox, case let .shareInstead(sealed) = SyncJoinMessage.decode(message.body)
            else { return false }
            return seal.opens(sealed)
        }
    }

    /// One read of the slot, with no wait: whether `own` posted a "confirmed" in it. Only this
    /// device posts from its mailbox, so one there is the post whose answer was lost.
    static func holdsOwnConfirmation(
        from own: SyncJoinParty, slot: String, rendezvous: some SyncJoinRendezvous,
    ) async throws -> Bool {
        try await rendezvous.messages(in: slot, after: SyncJoinMessage.exchangeLength, wait: 0).contains { message in
            guard message.from == own.mailbox, case .confirmed = SyncJoinMessage.decode(message.body) else { return false }
            return true
        }
    }

    /// Posts the new device's "confirmed": its person said yes. The slot stays open for the old
    /// device to read it.
    static func confirm(_ seal: SyncJoinShareSeal, slot: String, rendezvous: some SyncJoinRendezvous) async throws {
        try await rendezvous.post(SyncJoinMessage.confirmed(seal.sealedConfirmation()).encoded, to: slot)
    }

    /// Returns what the new device answered once it is in the slot: its "confirmed" for this
    /// exchange, or its "share instead". A message from any other mailbox, or a box `seal` does
    /// not open, is passed over. Throws when the slot is spent (the new device declined or
    /// stopped) or `deadline` passes, and spends nothing itself.
    static func awaitConfirmation(
        _ seal: SyncJoinShareSeal, from other: SyncJoinParty, slot: String, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant,
    ) async throws -> SyncJoinGuestAnswer {
        var seen = SyncJoinMessage.exchangeLength
        while true {
            try Task.checkCancellation()
            for message in try await rendezvous.messages(in: slot, after: seen, wait: longPoll(until: deadline)) {
                seen = max(seen, message.number)
                guard message.from == other.mailbox else { continue }
                switch SyncJoinMessage.decode(message.body) {
                case let .confirmed(sealed) where seal.opensConfirmation(sealed):
                    return .confirmed
                case let .shareInstead(sealed) where seal.opens(sealed):
                    return .sharesInstead
                default:
                    continue
                }
            }
        }
    }

    /// Posts this device's owner's answer to the other device's "share instead". The slot stays
    /// open for the other device to read it.
    static func shareAnswer(
        _ answer: SyncJoinShareAnswer, _ seal: SyncJoinShareSeal, slot: String, rendezvous: some SyncJoinRendezvous,
    ) async throws {
        try await rendezvous.post(SyncJoinMessage.shareAnswer(seal.sealed(answer)).encoded, to: slot)
    }

    /// Returns `other`'s answer to this device's "share instead" once it is in the slot. Its own
    /// "share instead" for this exchange counts as accepted: both owners asked for the same
    /// pairing. A message from any other mailbox, or a box `seal` does not open, is passed over.
    /// Throws when the slot is spent or `deadline` passes, and spends nothing itself.
    static func awaitShareAnswer(
        _ seal: SyncJoinShareSeal, from other: SyncJoinParty, slot: String, rendezvous: some SyncJoinRendezvous,
        until deadline: ContinuousClock.Instant,
    ) async throws -> SyncJoinShareAnswer {
        var seen = SyncJoinMessage.exchangeLength
        while true {
            try Task.checkCancellation()
            for message in try await rendezvous.messages(in: slot, after: seen, wait: longPoll(until: deadline)) {
                seen = max(seen, message.number)
                guard message.from == other.mailbox else { continue }
                switch SyncJoinMessage.decode(message.body) {
                case let .shareAnswer(sealed):
                    if let answer = seal.answer(in: sealed) { return answer }
                case let .shareInstead(sealed) where seal.opens(sealed):
                    return .accepted
                default:
                    continue
                }
            }
        }
    }
}
