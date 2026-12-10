import CryptoKit
import Foundation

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

    /// `nil` when the join cannot end as a share: a side sent no sharing identity, or both
    /// journals are the same person's.
    init?(
        _ confirmation: SyncJoinConfirmation, isHost: Bool, agreementKey: Curve25519.KeyAgreement.PrivateKey,
        secret: Data?, slot: String, rendezvous: any SyncJoinRendezvous,
    ) {
        guard confirmation.otherOwner(isHost: isHost) != nil,
              let seal = SyncJoinShareSeal(confirmation, isHost: isHost, mine: agreementKey, secret: secret)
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

    /// The other owner's pairing code (``SyncJoinConfirmation/otherOwner(isHost:verified:)``).
    func code(verified: Bool) -> PairingCode? {
        confirmation.otherOwner(isHost: isHost, verified: verified)
    }

    /// Tells the other device. The slot stays open for it to read.
    func send() async throws {
        try await SyncJoinExchange.shareInstead(seal, slot: slot, rendezvous: rendezvous)
    }

    /// Returns once the other device has sent its own; throws when the slot is spent or
    /// `deadline` passes.
    func arrives(until deadline: ContinuousClock.Instant) async throws {
        try await SyncJoinExchange.awaitShareInstead(
            seal, from: isHost ? confirmation.guest : confirmation.host, slot: slot, rendezvous: rendezvous, until: deadline,
        )
    }

    /// Ends the slot, once this device's person answered what the other sent.
    func spend() async {
        try? await rendezvous.spend(slot)
    }
}
