import CryptoKit
import Foundation
import Synchronization

/// What the old device sends the new one after "They Match": the membership record with the new
/// device admitted, the journal, and its owner, bound to the exchange by its transcript. A device
/// that admitted itself with the account's admission key gets one too, bound to that admission.
nonisolated struct SyncJoinWelcome: Hashable, Codable, Sendable {
    let journal: UUID
    let owner: UUID
    let host: SyncDeviceID
    let guest: SyncDeviceID
    /// ``SyncJoinConfirmation/transcript``: the hash both devices drew the check words from. For
    /// a device on the same account, the id of the statement that admitted it, decoded.
    let transcript: Data
    let record: SyncMembershipRecord
}

/// A welcome as it travels: signed by the old device under the join context. Sealing it to the
/// new device's agreement key is the transport's (``SyncJoinWelcomeDelivery``).
nonisolated struct SignedSyncJoinWelcome: Hashable, Codable, Sendable {
    enum OpenError: Error, Hashable {
        case badSignature
        case malformed
        /// For another exchange, journal or device than the one this device confirmed.
        case notThisExchange
        /// The record does not hold the old device as an active member with the keys it offered,
        /// or does not admit this device with its own keys on the old device's signature.
        case notAdmitted
    }

    static let signingContext = Data("glass.kagerou.piru.sync.join.v1\n".utf8)

    let payload: Data
    let signature: Data

    static func seal(_ welcome: SyncJoinWelcome, with key: Curve25519.Signing.PrivateKey) throws -> Self {
        let payload = try canonicalEncoder.encode(welcome)
        return try Self(payload: payload, signature: key.signature(for: signingContext + payload))
    }

    /// The welcome, once it checks out against the exchange this device confirmed: signed by the
    /// old device's key from the slot, for this transcript, journal and device, and with a record
    /// that resolves to both devices active under their exchanged keys.
    func open(_ confirmation: SyncJoinConfirmation) throws(OpenError) -> VerifiedSyncJoinWelcome {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: confirmation.host.signingKey),
              key.isValidSignature(signature, for: Self.signingContext + payload)
        else { throw .badSignature }
        guard let welcome = try? JSONDecoder().decode(SyncJoinWelcome.self, from: payload),
              (try? Self.canonicalEncoder.encode(welcome)) == payload
        else { throw .malformed }
        guard welcome.transcript == confirmation.transcript, welcome.journal == confirmation.journal,
              welcome.host == confirmation.host.device, welcome.guest == confirmation.guest.device,
              welcome.record.journal == welcome.journal
        else { throw .notThisExchange }
        guard let resolved = try? welcome.record.resolve(), resolved.owner == welcome.owner,
              let host = resolved.members[welcome.host], !host.removed,
              host.signingKey == confirmation.host.signingKey, host.agreementKey == confirmation.host.agreementKey,
              let guest = resolved.members[welcome.guest], !guest.removed,
              guest.signingKey == confirmation.guest.signingKey, guest.agreementKey == confirmation.guest.agreementKey,
              // A device that admitted itself with the account's key and then joined by code
              // was already in the record when the old device signed.
              guest.addedBy == welcome.host || guest.addedBy.isAdmissionKey
        else { throw .notAdmitted }
        return VerifiedSyncJoinWelcome(welcome: welcome, resolved: resolved)
    }

    /// The record a welcome brings a device that admitted itself with the account's admission key
    /// (statement `admission`), merged into `record`, the one it joined with: signed by a device
    /// active in `record`, for this journal, this device and that admission, and with a record
    /// that keeps this device active under its own keys.
    func openSameAccount(
        record: SyncMembershipRecord, identity: SyncIdentity, admission: String,
    ) throws(OpenError) -> SyncMembershipRecord {
        guard let welcome = try? JSONDecoder().decode(SyncJoinWelcome.self, from: payload),
              (try? Self.canonicalEncoder.encode(welcome)) == payload
        else { throw .malformed }
        guard welcome.journal == record.journal, welcome.record.journal == record.journal,
              welcome.guest == identity.device, welcome.transcript == Data(base64URLEncoded: admission)
        else { throw .notThisExchange }
        guard let resolved = try? record.resolve(), let host = resolved.members[welcome.host], !host.removed,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: host.signingKey),
              key.isValidSignature(signature, for: Self.signingContext + payload)
        else { throw .badSignature }
        var merged = record
        merged.merge(welcome.record)
        guard let after = try? merged.resolve(), after.owner == welcome.owner, let me = after.members[identity.device],
              !me.removed, me.signingKey == identity.signingKey.publicKey.rawRepresentation,
              me.agreementKey == identity.agreementKey.publicKey.rawRepresentation
        else { throw .notAdmitted }
        return merged
    }

    private static var canonicalEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

/// A welcome checked against the confirmed exchange. Made only by ``SignedSyncJoinWelcome/open(_:)``.
nonisolated struct VerifiedSyncJoinWelcome: Sendable {
    let welcome: SyncJoinWelcome
    let resolved: SyncMembershipRecord.Resolved

    fileprivate init(welcome: SyncJoinWelcome, resolved: SyncMembershipRecord.Resolved) {
        self.welcome = welcome
        self.resolved = resolved
    }
}

/// Carries a welcome to the new device's mailbox, sealed to its agreement key. The relay
/// transport fills this in; until then the development folder does.
nonisolated protocol SyncJoinWelcomeDelivery: Sendable {
    func deliver(_ welcome: SignedSyncJoinWelcome, to guest: SyncJoinParty) async throws
}

nonisolated enum SyncJoinAdmission {
    /// Admissions saved to the record whose welcome is still on its way to the new device.
    /// Membership goes to the other devices only while none is, so an admission that a failed
    /// delivery takes back never leaves this device.
    private static let inFlight = Mutex(0)

    /// Whether an admission's welcome is on its way now.
    static var isDelivering: Bool {
        inFlight.withLock { $0 > 0 }
    }

    /// Marks an admission's welcome on its way for as long as `body` runs.
    static func delivering<T>(_ body: () async throws -> T) async rethrows -> T {
        inFlight.withLock { $0 += 1 }
        defer { inFlight.withLock { $0 -= 1 } }
        return try await body()
    }

    /// The welcome for `guest`, which admitted itself with the account's admission key in the
    /// statement `admission` that `record` holds. `identity` must be an active member.
    static func welcome(
        _ guest: SyncDeviceID, admission: String, record: SyncMembershipRecord, identity: SyncIdentity,
    ) throws -> SignedSyncJoinWelcome {
        guard let transcript = Data(base64URLEncoded: admission) else { throw AdmitError.otherJournal }
        return try SignedSyncJoinWelcome.seal(SyncJoinWelcome(
            journal: record.journal, owner: record.resolve().owner, host: identity.device, guest: guest,
            transcript: transcript, record: record,
        ), with: identity.signingKey)
    }

    enum AdmitError: Error, Equatable {
        /// The confirmation is for another journal than the record's.
        case otherJournal
    }

    /// "They Match": signs the new device into `record` as one of the owner's devices and makes
    /// its welcome. The record must already hold `identity` as an active member.
    static func admit(
        _ confirmation: SyncJoinConfirmation, into record: inout SyncMembershipRecord, identity: SyncIdentity,
        now: Int64,
    ) throws -> SignedSyncJoinWelcome {
        guard confirmation.journal == record.journal, confirmation.host.device == identity.device else {
            throw AdmitError.otherJournal
        }
        let owner = try record.resolve().owner
        let guest = confirmation.guest
        try record.admit(
            guest.device, signingKey: guest.signingKey, agreementKey: guest.agreementKey,
            name: guest.name, platform: guest.platform, by: identity, now: now,
        )
        return try SignedSyncJoinWelcome.seal(SyncJoinWelcome(
            journal: record.journal, owner: owner, host: identity.device, guest: guest.device,
            transcript: confirmation.transcript, record: record,
        ), with: identity.signingKey)
    }
}
