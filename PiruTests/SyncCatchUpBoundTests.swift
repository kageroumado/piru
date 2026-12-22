import Foundation
import SwiftData
import Testing
@testable import Piru

/// A verified peer that answers every catch-up with `more`, against one real engine.
@Suite("Sync: catch-up rounds are bounded")
struct SyncCatchUpBoundTests {
    private let now: Int64 = 1_800_000_000_000
    private let me: SyncIdentity
    private let peer: SyncIdentity
    private let engine: SyncEngine
    private let types = SyncStore.syncTypes.sorted()

    init() throws {
        me = try SyncIdentity.load(from: InMemorySecretStorage())
        peer = try SyncIdentity.load(from: InMemorySecretStorage())
        let owner = UUID()
        var membership = SyncMembership(owner: owner)
        membership.devices[me.device] = me.member(person: owner)
        membership.devices[peer.device] = peer.member(person: owner)
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        engine = try SyncEngine(
            container: container, state: SyncStateStore(url: nil), codec: me.codec,
            membership: membership, journal: UUID(), device: me.device,
        )
    }

    /// A record this device lacks, in `bucket`.
    private func record(in bucket: Int) -> SyncRecordKey {
        while true {
            let key = SyncRecordKey(type: types[0], id: UUID())
            if SyncReconcile.bucket(of: key) == bucket { return key }
        }
    }

    /// Prints that claim more buckets differ, from the peer.
    private func prints(_ buckets: [Int], records: [SyncRecordKey]) throws -> Data {
        try peer.codec.seal(.prints(SyncReconcile.Prints(
            journal: engine.replica.journal, device: peer.device, types: types, buckets: buckets,
            records: records.map { .init(record: $0, fingerprint: SyncFingerprint(1)) }, recipient: me.device, more: true,
        )))
    }

    /// An empty answer to what this device asked for.
    private func emptyState() throws -> Data {
        try peer.codec.seal(.state(SyncReconcile.State(
            journal: engine.replica.journal, device: peer.device, changes: [], requested: [], recipient: me.device,
        )))
    }

    /// Rounds of prints the engine takes in one catch-up before it stops asking for more.
    private func rounds(advancing: Bool) throws -> Int {
        _ = try engine.startReconciliation(with: peer.device, now: now)
        var rounds = 0
        while rounds < 1000 {
            rounds += 1
            let bucket = advancing ? rounds % SyncReconcile.bucketCount : 7
            let asked = try engine.receive(prints([bucket], records: [record(in: bucket)]), now: now)
            #expect(asked.count == 1)
            guard try !engine.receive(emptyState(), now: now).isEmpty else { break }
        }
        return rounds
    }

    @Test
    func `A peer that always answers more stops at the round limit`() throws {
        #expect(try rounds(advancing: true) == SyncEngine.maxRounds)
        // The next scheduled catch-up starts a fresh count.
        #expect(try rounds(advancing: true) == SyncEngine.maxRounds)
    }

    @Test
    func `A round that settles none of the last round's buckets ends the catch-up`() throws {
        #expect(try rounds(advancing: false) == 2)
    }

    @Test
    func `More with nothing asked of the peer waits for the next scheduled catch-up`() throws {
        _ = try engine.startReconciliation(with: peer.device, now: now)
        #expect(try engine.receive(prints([3], records: []), now: now).isEmpty)
    }
}
