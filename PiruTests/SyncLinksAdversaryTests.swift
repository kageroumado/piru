import CryptoKit
import Foundation
import Testing
@testable import Piru

/// The suites of each part are nested here, in `SyncLinksAdversaryTests+<Part>.swift`, and share these
/// helpers.
@Suite("Sync linked people against a thief and a malicious reader")
nonisolated enum SyncLinksAdversaryTests {
    /// SplitMix64: every key, id and choice below comes from it, so a seed replays the same history
    /// byte for byte.
    nonisolated struct Mix: RandomNumberGenerator {
        var state: UInt64

        init(seed: UInt64) {
            state = seed &* 0x2545_F491_4F6C_DD1D &+ 1
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }

        mutating func bytes(_ count: Int) -> Data {
            Data((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &self) })
        }

        mutating func uuid() -> UUID {
            var raw = Array(bytes(16))
            raw[6] = (raw[6] & 0x0F) | 0x40
            raw[8] = (raw[8] & 0x3F) | 0x80
            return UUID(uuid: (
                raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
                raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15],
            ))
        }

        /// A device whose id derives from its signing key, as every real device's does.
        mutating func identity() -> SyncIdentity {
            // swiftlint:disable:next force_try
            try! SyncIdentity(signingKey: .init(rawRepresentation: bytes(32)), agreementKey: .init(rawRepresentation: bytes(32)))
        }

        /// A device that claims `device` as its id under keys of its own.
        mutating func squatting(_ device: SyncDeviceID) -> SyncIdentity {
            // swiftlint:disable:next force_try
            try! SyncIdentity(device: device, signingKey: .init(rawRepresentation: bytes(32)), agreementKey: .init(rawRepresentation: bytes(32)))
        }

        mutating func admissionKey() -> SyncAdmissionKey {
            // swiftlint:disable:next force_try
            try! SyncAdmissionKey(signingKey: .init(rawRepresentation: bytes(32)), agreementKey: .init(rawRepresentation: bytes(32)))
        }
    }

    /// Kiri's journal on her owner devices, shared with Sam, whose own journal is on his phone and
    /// tablet, and with Alex, on his phone.
    nonisolated struct World {
        var mix: Mix
        let kiri: UUID, sam: UUID, alex: UUID
        let owners: [SyncIdentity]
        var record: SyncMembershipRecord
        let samPhone: SyncIdentity, samTablet: SyncIdentity, alexPhone: SyncIdentity
        var sams: SyncMembershipRecord
        var alexs: SyncMembershipRecord

        init(seed: UInt64, owners count: Int = 2) throws {
            var mix = Mix(seed: seed)
            kiri = mix.uuid()
            sam = mix.uuid()
            alex = mix.uuid()
            var owners: [SyncIdentity] = []
            for _ in 0 ..< count {
                owners.append(mix.identity())
            }
            self.owners = owners
            record = try .found(journal: mix.uuid(), person: kiri, identity: owners[0], name: "Mac", platform: "macOS", now: 1)
            for owner in owners.dropFirst() {
                try record.admit(
                    owner.device, signingKey: owner.signingKey.publicKey.rawRepresentation,
                    agreementKey: owner.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: owners[0], now: 2,
                )
            }
            samPhone = mix.identity()
            samTablet = mix.identity()
            alexPhone = mix.identity()
            sams = try .found(journal: mix.uuid(), person: mix.uuid(), identity: samPhone, name: "Phone", platform: "iOS", now: 1)
            try sams.join(samTablet, name: "Tablet", by: samPhone, now: 2)
            alexs = try .found(journal: mix.uuid(), person: mix.uuid(), identity: alexPhone, name: "Phone", platform: "iOS", now: 1)
            self.mix = mix
        }

        var own: SyncMembershipRecord.Resolved {
            get throws {
                try record.resolve()
            }
        }

        /// A links record shared with Sam and Alex from the first owner device, which follows both.
        func shared() throws -> SyncLinksRecord {
            let own = try own
            var links = SyncLinksRecord(journal: record.journal)
            try links.share(with: sam, scope: .everything, follows: sams.anchor, by: owners[0], own: own, now: 3)
            try links.share(with: alex, scope: .sessions, follows: alexs.anchor, by: owners[0], own: own, now: 3)
            SyncLinkedFollow.follow(sam, links: &links, own: own, followed: sams, by: owners[0], now: 4)
            SyncLinkedFollow.follow(alex, links: &links, own: own, followed: alexs, by: owners[0], now: 4)
            return links
        }
    }

    /// Every replica among `indices` takes every other's statements, twice round.
    nonisolated static func gossip(_ replicas: inout [SyncLinksRecord], among indices: [Int], own: SyncMembershipRecord.Resolved) {
        gossip(&replicas, among: indices, owns: replicas.map { _ in own })
    }

    /// Every replica among `indices` takes every other's statements, twice round, each under its own
    /// view of the membership record, `owns[index]`.
    nonisolated static func gossip(_ replicas: inout [SyncLinksRecord], among indices: [Int], owns: [SyncMembershipRecord.Resolved]) {
        for _ in 0 ..< 2 {
            for from in indices {
                for to in indices where to != from {
                    replicas[to].merge(replicas[from], own: owns[to])
                }
            }
        }
    }

    /// The helpers below on the app's records, declared on a protocol only those records adopt, so
    /// another file's private helper of the same name still wins in that file.
    nonisolated protocol RecordHelpers {}
}

nonisolated extension SyncMembershipRecord: SyncLinksAdversaryTests.RecordHelpers {}

nonisolated extension SyncLinksRecord: SyncLinksAdversaryTests.RecordHelpers {}

nonisolated extension SyncLinksAdversaryTests.RecordHelpers where Self == SyncMembershipRecord {
    /// Admits `device` as one of the owner's devices on `signer`'s signature, then signs its
    /// `present`: a device that joined and showed its key.
    mutating func join(_ device: SyncIdentity, name: String = "", by signer: SyncIdentity, now: Int64) throws {
        try self.admit(
            device.device, signingKey: device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: name, platform: "iOS", by: signer, now: now,
        )
        try self.present(by: device, now: now)
    }

    /// Admits `device` without its `present`: what a person can put in their own record about a
    /// device whose key they do not hold.
    mutating func claim(_ device: SyncIdentity, by signer: SyncIdentity, now: Int64) throws {
        try self.admit(
            device.device, signingKey: device.signingKey.publicKey.rawRepresentation,
            agreementKey: device.agreementKey.publicKey.rawRepresentation, name: "", platform: "iOS", by: signer, now: now,
        )
    }
}

nonisolated extension SyncLinksAdversaryTests.RecordHelpers where Self == SyncLinksRecord {
    /// `statement` signed by `signer` under the links context, as a device that ignores the app's
    /// checks signs it.
    static func forged(_ statement: SyncMembershipStatement, by signer: SyncIdentity) throws -> Self {
        let signed = try SignedSyncMembershipStatement.sign(statement, with: signer.signingKey, context: SignedSyncMembershipStatement.linksContext)
        return Self(journal: statement.journal, statements: [signed.id: signed])
    }

    func active(_ person: UUID, own: SyncMembershipRecord.Resolved) -> Set<SyncDeviceID> {
        Set(self.resolve(own).people[person]?.activeDevices.map(\.device) ?? [])
    }
}
