import CryptoKit
import Foundation
import Testing
@testable import Piru

/// The suites of each part are nested here, in `SyncMembershipRecordTests+<Part>.swift`, and share these
/// helpers.
@Suite("Sync membership record")
enum SyncMembershipRecordTests {
    static func makeIdentity() -> SyncIdentity {
        SyncIdentity(
            device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
        )
    }

    /// A suite whose records are founded for `owner` in `journal`, both fresh for each test.
    protocol Founding {
        var owner: UUID { get }
        var journal: UUID { get }
    }

    /// The forging helpers below, declared on a protocol that only ``SyncMembershipRecord`` adopts, so
    /// another file's private helper of the same name still wins in that file.
    protocol RecordHelpers {}
}

extension SyncMembershipRecordTests.Founding {
    func founded(by founder: SyncIdentity) throws -> SyncMembershipRecord {
        try SyncMembershipRecord.found(journal: journal, person: owner, identity: founder, name: "Mac", platform: "macOS", now: 1)
    }
}

extension SyncMembershipRecord: SyncMembershipRecordTests.RecordHelpers {}

extension SyncMembershipRecordTests.RecordHelpers where Self == SyncMembershipRecord {
    mutating func admit(_ identity: SyncIdentity, by admitter: SyncIdentity, now: Int64) throws {
        try self.admit(
            identity.device, signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS",
            by: admitter, now: now,
        )
    }

    /// Signs a statement directly, as a device that ignores the app's checks would, and offers
    /// it to the record. Answers whether the record stored it.
    @discardableResult
    mutating func forge(
        _ kind: SyncMembershipStatement.Kind, about device: SyncDeviceID, keys: SyncIdentity?, signer: SyncIdentity,
        seen: [String]? = nil, person: UUID? = nil,
    ) throws -> Bool {
        try self.insert(self.forged(kind, about: device, keys: keys, signer: signer, seen: seen, person: person))
    }

    func forged(
        _ kind: SyncMembershipStatement.Kind, about device: SyncDeviceID, keys: SyncIdentity?, signer: SyncIdentity,
        seen: [String]? = nil, person: UUID? = nil,
    ) throws -> SignedSyncMembershipStatement {
        let statement = try SyncMembershipStatement(
            kind: kind, journal: self.journal, device: device, signer: signer.device,
            person: keys == nil ? nil : person ?? self.resolve().owner, signingKey: keys?.signingKey.publicKey.rawRepresentation,
            agreementKey: keys?.agreementKey.publicKey.rawRepresentation, name: keys.map { _ in "" },
            platform: keys.map { _ in "iOS" }, at: 9,
            seen: seen ?? self.statements.keys.sorted(),
        )
        return try SignedSyncMembershipStatement.sign(statement, with: signer.signingKey)
    }

    func id(admitting device: SyncDeviceID) -> String? {
        self.statements.first { $0.value.statement?.kind == .admit && $0.value.statement?.device == device }?.key
    }
}
