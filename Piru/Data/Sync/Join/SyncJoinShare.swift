import CryptoKit
import Foundation
import os

nonisolated extension SyncJoinConfirmation {
    /// The other journal's owner as the pairing code a scan of theirs would give, when the join
    /// can end as a share between two people: both devices sent a sharing identity
    /// (``SyncJoinHoldings/sharing``) and the two differ. `isHost` says which side this device is.
    ///
    /// `verified` is a join whose code was scanned or whose words the person confirmed: the
    /// transcript then fixes both identities, so the code says it was shown back to this
    /// device's owner, as one scanned in person right after theirs does.
    func otherOwner(isHost: Bool, verified: Bool = false) -> PairingCode? {
        let mine = isHost ? hostHoldings.sharing : guestHoldings.sharing
        let theirs = isHost ? guestHoldings.sharing : hostHoldings.sharing
        guard let mine, let theirs, mine.personID != theirs.personID, mine.publicKey != theirs.publicKey,
              let code = theirs.pairingCode
        else { return nil }
        return PairingCode(
            personID: code.personID, publicKey: code.publicKey, name: code.name, avatar: code.avatar,
            shownTo: verified ? mine.personID : nil,
        )
    }
}

/// One device's part in "share instead", for a join both devices confirmed: the two owners pair
/// as people, and no device is admitted.
struct SyncJoinShare {
    let confirmation: SyncJoinConfirmation
    let isHost: Bool
    private let seal: SyncJoinShareSeal
    private let slot: String
    private let rendezvous: any SyncJoinRendezvous

    /// `nil` when the join cannot end as a share: a side sent no sharing identity, or both sent
    /// the same one. Two devices of one person hold different identities until they share a
    /// journal, so the screens offer Share Instead on every merge.
    init?(
        _ confirmation: SyncJoinConfirmation, isHost: Bool, agreementKey: Curve25519.KeyAgreement.PrivateKey,
        secret: Data?, slot: String, rendezvous: any SyncJoinRendezvous,
    ) {
        // The old device always holds its QR code's secret and a device that typed the code holds
        // none, so the secret goes into the boxes only when the exchange proved both hold it.
        guard confirmation.otherOwner(isHost: isHost) != nil,
              let seal = SyncJoinShareSeal(
                  confirmation, isHost: isHost, mine: agreementKey, secret: confirmation.scanned ? secret : nil,
              )
        else { return nil }
        self.confirmation = confirmation
        self.isHost = isHost
        self.seal = seal
        self.slot = slot
        self.rendezvous = rendezvous
    }

    /// The other owner's name, as they wrote it.
    var name: String {
        confirmation.otherOwner(isHost: isHost)?.name ?? ""
    }

    /// The other owner's pairing code as an authenticated exchange gives it: shown back to this
    /// device's owner (``SyncJoinConfirmation/otherOwner(isHost:verified:)``).
    var code: PairingCode? {
        confirmation.otherOwner(isHost: isHost, verified: true)
    }

    private var other: SyncJoinParty {
        isHost ? confirmation.guest : confirmation.host
    }

    /// Tells the other device. The slot stays open for it to read.
    func send() async throws {
        try await SyncJoinExchange.shareInstead(seal, slot: slot, rendezvous: rendezvous)
    }

    /// Returns once the other device has sent its own; throws when the slot is spent or
    /// `deadline` passes.
    func arrives(until deadline: ContinuousClock.Instant) async throws {
        try await SyncJoinExchange.awaitShareInstead(seal, from: other, slot: slot, rendezvous: rendezvous, until: deadline)
    }

    /// One read of the slot: whether the other device's own is there now.
    func hasArrived() async throws -> Bool {
        try await SyncJoinExchange.holdsShareInstead(seal, from: other, slot: slot, rendezvous: rendezvous)
    }

    /// Tells the other device what this device's owner said to its "share instead". The slot
    /// stays open for it to read.
    func reply(_ answer: SyncJoinShareAnswer) async throws {
        try await SyncJoinExchange.shareAnswer(answer, seal, slot: slot, rendezvous: rendezvous)
    }

    /// The other owner's answer to this device's "share instead"; throws when the slot is spent
    /// or `deadline` passes.
    func answer(until deadline: ContinuousClock.Instant) async throws -> SyncJoinShareAnswer {
        try await SyncJoinExchange.awaitShareAnswer(seal, from: other, slot: slot, rendezvous: rendezvous, until: deadline)
    }

    /// Ends the slot, once nothing more is read from it.
    func spend() async {
        try? await rendezvous.spend(slot)
    }
}

/// What a join that ends as a share asks before it saves anyone: the other journal's owner looks
/// like someone already paired on this device (``ShareReceiver/Prompt``).
nonisolated enum SyncJoinShareQuestion: Hashable, Sendable {
    /// Someone paired here under the same id comes with another key: the person replaces the key
    /// (``SyncJoinShareResponse/replaceKey``) or stops.
    case keyChanged(PiruPerson)
    /// Another person paired here has the same name, emoji or key: the person gives the new one
    /// a name of their own on this device (``SyncJoinShareResponse/named(_:)``) or stops.
    case lookalike(PiruPerson)
}

/// The person's answer to a ``SyncJoinShareQuestion``.
nonisolated enum SyncJoinShareResponse: Hashable, Sendable {
    case replaceKey
    /// The name this device shows the new person under (``PiruPerson/localName``).
    case named(String)
    case stop
}

/// What a join that ends as a share reads and writes of the people paired on this device.
struct SyncJoinPeople {
    /// What pairing with a code's person asks first.
    var prompt: @MainActor (PairingCode) -> ShareReceiver.Prompt
    /// Whether someone paired here already shows under a name that reads as `name`.
    var isNameTaken: @MainActor (String) -> Bool
    /// Throws what ``pair`` would refuse for the same code, and saves nothing: this device's own
    /// code, a name that cleans to nothing, someone paired in the other journal.
    var check: @MainActor (PairingCode, _ replacingKey: Bool) throws -> Void
    /// Saves the code's person the way a code scanned in person is saved, under `localName`
    /// when the person gave one. `replacingKey` after the person said to replace a paired
    /// person's key.
    var pair: @MainActor (PairingCode, _ replacingKey: Bool, _ localName: String?) throws -> PiruPerson

    /// `directory` and `identities` are read when a join first asks about people.
    init(
        directory: @escaping @autoclosure @MainActor () -> ProfileDirectory = .shared,
        identities: @escaping @autoclosure @MainActor () -> ShareIdentityStore = .shared,
    ) {
        prompt = { ShareReceiver.prompt(for: $0, directory: directory()) }
        isNameTaken = { directory().isPersonNameTaken($0) }
        check = { code, replacingKey in
            try ShareReceiver.checkPairing(
                with: code, replacingKey: replacingKey, scanned: true, directory: directory(), identities: identities(),
            )
        }
        pair = { code, replacingKey, localName in
            try ShareReceiver.pair(
                with: code, replacingKey: replacingKey, scanned: true, localName: localName,
                directory: directory(), identities: identities(),
            )
        }
    }
}

/// One device's side of a join that ends as a share, from the confirmed exchange on: whether it
/// may pair, what the person answers first, the other owner's answer, and the pairing.
///
/// A person is saved only once both owners have said yes: the device that asks saves the other
/// owner when their acceptance arrives, and the device that accepts saves the asker once its
/// acceptance is sent. An ask that is declined, or never answered, leaves no one saved.
///
/// It pairs only on an authenticated exchange (``isAuthenticated``): under a typed code the relay
/// can stand between the two devices until the words are compared, and the owner it names is then
/// the relay's.
@Observable
final class SyncJoinShareFlow {
    /// What a call to ``pair(answering:)`` came to.
    enum Step: Hashable {
        /// Nothing was sent or saved: the exchange is not authenticated on this device, a pairing
        /// is under way or done, or the person stopped at a question about their own request.
        case refused
        /// Nothing was sent or saved: the person answers ``question`` first.
        case asks
        /// The other device was asked to share with `name`'s owner. No one is saved until they
        /// accept (``outcome``).
        case asked(name: String)
        /// The other owner asked, this device accepted and told them so: they are a paired
        /// person here, under `name`.
        case paired(name: String)
        /// The person stopped at a question about the other owner's request, which was told so.
        case declined
        /// The other device could not be told, or the person could not be saved.
        case failed
    }

    /// How this device's own "share instead" ended.
    enum Outcome: Hashable {
        /// The other owner accepted, and is a paired person here under `name`.
        case accepted(name: String)
        /// The other owner declined, or the code ended with no answer read. No one was saved.
        case declined
        /// The other owner accepted and could not be saved here.
        case failed
    }

    let share: SyncJoinShare
    /// The person compared the check words on this device's screen and went on.
    private(set) var wordsConfirmed = false
    /// The other device sent "share instead": pairing here is the answer to it.
    private(set) var theyAsked = false
    /// What the person answers before anyone is saved.
    private(set) var question: SyncJoinShareQuestion?
    /// The other device is being told, or the person saved.
    private(set) var isPairing = false
    /// How this device's "share instead" ended, once it has.
    private(set) var outcome: Outcome?
    /// Called with ``outcome`` when it is set.
    var answered: ((Outcome) -> Void)?

    private let people: SyncJoinPeople
    private let deadline: ContinuousClock.Instant
    /// This device sent "share instead" and waits for, or has, the answer.
    private var hasAsked = false
    private var isPaired = false
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    init(_ share: SyncJoinShare, people: SyncJoinPeople, until deadline: ContinuousClock.Instant) {
        self.share = share
        self.people = people
        self.deadline = deadline
    }

    /// The code was scanned and the proofs checked, or this device showed the check words and
    /// the person went on from them.
    var isAuthenticated: Bool {
        share.confirmation.scanned || wordsConfirmed
    }

    /// The exchange whose check words the person compares before this device pairs; `nil` once
    /// it is authenticated.
    var wordsToConfirm: SyncJoinConfirmation? {
        isAuthenticated ? nil : share.confirmation
    }

    /// The screen that shows the check words calls this when the person goes on from it having
    /// compared them.
    func confirmWords() {
        wordsConfirmed = true
    }

    /// Waits for the other device's "share instead". `true` when it arrived before this device
    /// sent its own.
    func theirRequest() async -> Bool {
        guard await (try? share.arrives(until: deadline)) != nil, !Task.isCancelled, isOpen else { return false }
        theyAsked = true
        return true
    }

    /// One read of the slot, with no wait: whether the other device's "share instead" is there
    /// already. What a device about to admit the other checks last, so it does not admit a
    /// device whose owner has just asked to share.
    func theirRequestArrived() async -> Bool {
        guard isOpen, await (try? share.hasArrived()) == true, isOpen else { return false }
        theyAsked = true
        return true
    }

    /// Nothing was sent from this device and no one saved, so the other device's request can
    /// still be taken up.
    private var isOpen: Bool {
        !isPairing && !isPaired && !hasAsked
    }

    /// Pairs with the other journal's owner: answers their "share instead" when it arrived
    /// first, which saves them as a person, or sends this device's own, which saves them once
    /// they accept. Refuses on an exchange that is not authenticated. An owner who looks like
    /// someone already paired sets ``question``, and nothing is sent or saved until a call
    /// brings its `response`.
    func pair(answering response: SyncJoinShareResponse? = nil) async -> Step {
        guard isAuthenticated, isOpen, let code = share.code else { return .refused }
        if response == .stop {
            question = nil
            guard theyAsked else { return .refused }
            await decline()
            return .declined
        }
        guard let terms = terms(for: code, answering: response) else { return .asks }
        question = nil
        isPairing = true
        defer { isPairing = false }
        do {
            // Whatever would refuse the save refuses it before the other device hears a yes, so
            // neither side is left holding an owner who has not paired back.
            try people.check(code, terms.replacingKey)
            guard theyAsked else {
                try await share.send()
                hasAsked = true
                awaitAnswer(to: code, on: terms)
                return .asked(name: terms.localName ?? code.name)
            }
            // Told first: an acceptance that does not go out saves no one here, so this device
            // never holds a person whose device still waits for an answer. Only a save that
            // fails writing after the check passed leaves their device holding this owner.
            try await share.reply(.accepted)
            let person = try people.pair(code, terms.replacingKey, terms.localName)
            isPaired = true
            return .paired(name: person.profile.name)
        } catch {
            log.error("Share instead not paired: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// Declines the other device's "share instead": nothing is saved, and it is told so.
    func decline() async {
        guard theyAsked, isOpen else { return }
        question = nil
        do {
            try await share.reply(.declined)
        } catch {
            // Their device reads no answer, which saves no one there either.
            log.error("Share instead not declined: \(String(describing: error), privacy: .public)")
        }
    }

    /// How a pairing saves the other owner.
    private struct Terms {
        var replacingKey = false
        var localName: String?
    }

    /// How `code`'s person is saved once the person's `response` settles what pairing with them
    /// asks; `nil` with ``question`` set while it does not.
    private func terms(for code: PairingCode, answering response: SyncJoinShareResponse?) -> Terms? {
        switch people.prompt(code) {
        case .new, .alreadyPaired:
            return Terms()
        case let .keyChanged(person):
            guard response == .replaceKey else {
                question = .keyChanged(person)
                return nil
            }
            return Terms(replacingKey: true)
        case let .lookalike(person):
            guard case let .named(given)? = response, let name = ownName(given) else {
                question = .lookalike(person)
                return nil
            }
            return Terms(localName: name)
        }
    }

    /// `name` as a local name sets someone apart: cleaned, and reading as no name a paired
    /// person shows under. `nil` otherwise.
    private func ownName(_ name: String) -> String? {
        let cleaned = PairingCode.cleanName(name)
        return cleaned.isEmpty || people.isNameTaken(cleaned) ? nil : cleaned
    }

    /// Reads the other owner's answer until the code ends, with the join's screen open or
    /// closed, and saves them when it is a yes. A no, a spent slot and a code that ends
    /// unanswered all save no one. Sets ``outcome`` and spends the slot.
    private func awaitAnswer(to code: PairingCode, on terms: Terms) {
        Task(name: "Await the answer to share instead") {
            let outcome: Outcome
            if await theirAnswer() == .accepted {
                do {
                    let person = try people.pair(code, terms.replacingKey, terms.localName)
                    isPaired = true
                    outcome = .accepted(name: person.profile.name)
                } catch {
                    log.error("Accepted share not saved: \(String(describing: error), privacy: .public)")
                    outcome = .failed
                }
            } else {
                outcome = .declined
            }
            self.outcome = outcome
            await share.spend()
            answered?(outcome)
        }
    }

    /// The other owner's answer, read again after a failure the relay or the network recovers
    /// from, until the code ends. `nil` when none was read.
    private func theirAnswer() async -> SyncJoinShareAnswer? {
        while ContinuousClock.now < deadline {
            do {
                return try await share.answer(until: deadline)
            } catch let error as SyncRelayError where error.isTransient {
                try? await Task.sleep(for: Self.answerRetry)
            } catch {
                return nil
            }
        }
        return nil
    }

    private static let answerRetry: Duration = .seconds(2)
}
