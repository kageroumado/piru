import CryptoKit
import Foundation
import Testing
@testable import Piru

extension SyncLinksAdversaryTests {
    @Suite("Fuzzer")
    nonisolated struct FuzzerTests {
        // MARK: Fuzzer

        /// Random histories: two or three owner devices, each with its own links replica, its own
        /// view of the membership record and its own copy of Sam's and Alex's records; a thief on one
        /// of Sam's devices admitting puppets with junk names, removing his tablet and forking, fed
        /// to each owner device separately; Alex squatting Sam's ids and forging links statements;
        /// steward moves, each taking the accept of its invite or not; and an owner device that,
        /// before its removal, becomes Sam's steward following a journal of its own with a puppet in
        /// it, then is removed on one device while the others learn of it late, and forges after.
        /// 8 × 4 seeds, off the main actor; a failure names its seed.
        @Test(arguments: 0 ..< 8)
        func `Random attacks by a thief on a reader's device and a malicious reader keep the links invariants`(batch: UInt64) throws {
            for seed in batch * 4 ..< (batch + 1) * 4 {
                try Self.fuzz(seed: seed)
            }
        }

        /// One history and its checks:
        /// 1. the owner devices' replicas converge on one links record;
        /// 2. each person's part stays within ``SyncLinksTestBound/perPerson(owners:)``, and the
        ///    record within ``SyncLinksRecord/maxRecordBytes``;
        /// 3. once Sam's phone removes the thief, and each person whose steward is out or who
        ///    follows nothing has answered an invite under the share in force, Sam's active devices
        ///    are his honest ones active in his record, and his part resolves the same on his devices;
        /// 4. Alex's active devices are his phone alone: none of Sam's ids and nothing he squatted;
        /// 5. no statement Alex forged, nor any admission or removal the removed owner device
        ///    signed, is kept anywhere, and no puppet it pinned is listed active;
        /// 6. a stop from any owner device signs, and reaches every replica and Sam's part.
        static func fuzz(seed: UInt64) throws {
            var world = try World(seed: seed, owners: seed.isMultiple(of: 2) ? 3 : 2)
            let sam = world.sam, alex = world.alex
            let owners = world.owners
            let thief = world.mix.identity()
            try world.sams.join(thief, by: world.samPhone, now: 3)
            var views = owners.map { _ in world.record }
            var owns = try views.map { try $0.resolve() }
            var replicas = owners.map { _ in SyncLinksRecord(journal: world.record.journal) }
            replicas[0] = try world.shared()
            var samCopies = owners.map { _ in world.sams }
            var alexCopies = owners.map { _ in world.alexs }
            var honest = Array(owners.indices)
            gossip(&replicas, among: honest, owns: owns)
            var forks = [world.sams]
            var puppets: [SyncIdentity] = []
            var laptops: [SyncIdentity] = []
            var pinned: [SyncIdentity] = []
            var junk: Set<String> = []
            var removedOwner: Int?
            let longName = String(repeating: "\u{1}\"\\é", count: 40)
            var clock: Int64 = 10

            func deliver(_ links: SyncLinksRecord, to index: Int) {
                junk.formUnion(links.statements.keys)
                replicas[index].merge(links, own: owns[index])
            }

            for _ in 0 ..< Int.random(in: 20 ... 40, using: &world.mix) {
                clock += 1
                let index = try #require(honest.randomElement(using: &world.mix))
                switch Int.random(in: 0 ..< 12, using: &world.mix) {
                case 0, 1:
                    let fork = Int.random(in: forks.indices, using: &world.mix)
                    let puppet = world.mix.identity()
                    if (try? forks[fork].join(puppet, name: longName, by: thief, now: clock)) != nil {
                        puppets.append(puppet)
                    }
                case 2:
                    let fork = Int.random(in: forks.indices, using: &world.mix)
                    try? forks[fork].remove(world.samTablet.device, by: thief, now: clock)
                case 3:
                    try forks.append(#require(forks.randomElement(using: &world.mix)))
                case 4:
                    if laptops.count < 2 {
                        let laptop = world.mix.identity()
                        try world.sams.join(laptop, by: world.samPhone, now: clock)
                        laptops.append(laptop)
                    }
                case 5:
                    samCopies[index].merge(world.sams)
                    if Bool.random(using: &world.mix) {
                        try samCopies[index].merge(#require(forks.randomElement(using: &world.mix)))
                    }
                    alexCopies[index].merge(world.alexs)
                case 6:
                    SyncLinkedFollow.follow(sam, links: &replicas[index], own: owns[index], followed: samCopies[index], by: owners[index], now: clock)
                    SyncLinkedFollow.follow(alex, links: &replicas[index], own: owns[index], followed: alexCopies[index], by: owners[index], now: clock)
                case 7:
                    // Share My Journal from this device, whose accept arrives now or later.
                    if let share = try? replicas[index].share(with: sam, scope: .everything, by: owners[index], own: owns[index], now: clock),
                       Bool.random(using: &world.mix) {
                        try? SyncLinkedFollow.accept(
                            samCopies[index], from: sam, answering: share, links: &replicas[index], own: owns[index], followed: nil,
                            by: owners[index], now: clock,
                        )
                    }
                case 8:
                    let to = try #require(honest.randomElement(using: &world.mix))
                    replicas[to].merge(replicas[index], own: owns[to])
                case 9:
                    switch Int.random(in: 0 ..< 3, using: &world.mix) {
                    case 0: try? world.alexs.claim(world.samTablet, by: world.alexPhone, now: clock)
                    case 1: try? world.alexs.join(world.mix.squatting(world.samPhone.device), by: world.alexPhone, now: clock)
                    default:
                        let share = replicas[index].resolve(owns[index]).people[sam]?.share
                        try deliver(.forged(SyncMembershipStatement(
                            kind: .stop, journal: world.record.journal, device: world.alexPhone.device, signer: world.alexPhone.device,
                            person: sam, epoch: 1000, at: clock, seen: [],
                        ), by: world.alexPhone), to: index)
                        try deliver(.forged(SyncMembershipStatement(
                            kind: .remove, journal: world.record.journal, device: world.samPhone.device, signer: world.alexPhone.device,
                            person: sam, under: share ?? "x", prior: share ?? "x", at: clock, seen: [],
                        ), by: world.alexPhone), to: index)
                    }
                case 10:
                    // The membership record reaches another owner device.
                    let to = try #require(honest.randomElement(using: &world.mix))
                    views[to].merge(views[index])
                    owns[to] = try views[to].resolve()
                default:
                    if owners.count == 3, removedOwner == nil {
                        let target = try #require(honest.filter { $0 != index }.randomElement(using: &world.mix))
                        // Before its removal the thief on the target becomes Sam's steward following
                        // a journal of its own, admits the puppet in it, and gossips to the remover.
                        let puppet = world.mix.identity()
                        let fake = try SyncMembershipRecord.found(
                            journal: world.mix.uuid(), person: world.mix.uuid(), identity: puppet, name: "", platform: "iOS", now: clock,
                        )
                        if (try? replicas[target].share(
                            with: sam, scope: .everything, follows: fake.anchor, by: owners[target], own: owns[target], now: clock,
                        )) != nil {
                            SyncLinkedFollow.follow(sam, links: &replicas[target], own: owns[target], followed: fake, by: owners[target], now: clock)
                            pinned.append(puppet)
                        }
                        replicas[index].merge(replicas[target], own: owns[index])
                        try views[index].remove(
                            owners[target].device, by: owners[index], now: clock, links: replicas[index].heads(of: owners[target].device),
                        )
                        owns[index] = try views[index].resolve()
                        honest.removeAll { $0 == target }
                        removedOwner = target
                        // The thief on the removed device signs on: a stop and an admission of a puppet.
                        let share = replicas[index].resolve(owns[index]).people[sam]?.share
                        let head = replicas[target].heads(of: owners[target].device).first
                        let late = world.mix.identity()
                        try deliver(.forged(SyncMembershipStatement(
                            kind: .stop, journal: world.record.journal, device: owners[target].device, signer: owners[target].device,
                            person: sam, epoch: 1000, prior: head, at: clock, seen: [],
                        ), by: owners[target]), to: index)
                        try deliver(.forged(SyncMembershipStatement(
                            kind: .admit, journal: world.record.journal, device: late.device, signer: owners[target].device, person: sam,
                            signingKey: late.signingKey.publicKey.rawRepresentation, agreementKey: late.agreementKey.publicKey.rawRepresentation,
                            name: "", platform: "iOS", under: share ?? "x", prior: share ?? "x", at: clock, seen: [],
                        ), by: owners[target]), to: index)
                    }
                }
            }

            // Every owner device learns of the removal.
            for index in honest {
                for other in honest {
                    views[index].merge(views[other])
                }
            }
            let own = try views[honest[0]].resolve()
            owns = owners.map { _ in own }

            // Everything reaches Sam's phone, which removes the thief and its puppets.
            for fork in forks {
                world.sams.merge(fork)
            }
            clock += 1
            for device in [thief] + puppets {
                guard try world.sams.resolve().isActive(device.device) else { continue }
                try world.sams.remove(device.device, by: world.samPhone, now: clock)
            }
            let theirs = try world.sams.resolve()
            let expectedSam = Set(([world.samPhone, world.samTablet] + laptops).map(\.device).filter { theirs.isActive($0) })
            let expectedAlex: Set = [world.alexPhone.device]
            for index in honest {
                samCopies[index].merge(world.sams)
                alexCopies[index].merge(world.alexs)
            }

            // The owner devices follow and gossip until nothing changes. A person whose steward is
            // out, or whose share in force follows no record of theirs, answers the invite it owes
            // them, and the first owner device takes the accept; the first shares again only when
            // sharing stopped or a share's admissions ran out short of their devices.
            var shares = 0, accepts = 0
            for _ in 0 ..< 8 {
                let before = replicas
                clock += 1
                for index in honest {
                    SyncLinkedFollow.follow(sam, links: &replicas[index], own: own, followed: samCopies[index], by: owners[index], now: clock)
                    SyncLinkedFollow.follow(alex, links: &replicas[index], own: own, followed: alexCopies[index], by: owners[index], now: clock)
                }
                gossip(&replicas, among: honest, own: own)
                let resolved = replicas[honest[0]].resolve(own)
                for (person, expected, record) in [(sam, expectedSam, world.sams), (alex, expectedAlex, world.alexs)] {
                    let scope: SyncShareScope = person == sam ? .everything : .sessions
                    if let current = resolved.people[person], current.scope != nil, let share = current.share,
                       SyncLinkedFollow.needsInvite(current, own: own) || current.follows != record.anchor {
                        try SyncLinkedFollow.accept(
                            record, from: person, answering: share, links: &replicas[honest[0]], own: own, followed: nil,
                            by: owners[honest[0]], now: clock,
                        )
                        accepts += 1
                    } else if resolved.people[person].map({
                        $0.scope == nil || $0.share == nil
                            || ($0.admissions >= SyncLinksRecord.maxAdmissions && Set($0.activeDevices.map(\.device)) != expected)
                    }) ?? true {
                        try replicas[honest[0]].share(
                            with: person, scope: scope, follows: record.anchor, by: owners[honest[0]], own: own, now: clock,
                        )
                        shares += 1
                    }
                }
                if replicas == before {
                    break
                }
            }

            let label = "seed \(seed)"
            let settled = replicas[honest[0]]
            #expect(honest.allSatisfy { replicas[$0] == settled }, "\(label): replicas diverge")
            #expect(shares + accepts <= 4, "\(label): shared again \(shares) times, accepted \(accepts) times")
            for person in [sam, alex] {
                let bytes = settled.projection(for: person).bytes
                #expect(bytes <= SyncLinksTestBound.perPerson(owners: owners.count), "\(label): \(bytes) bytes")
            }
            #expect(settled.bytes <= SyncLinksRecord.maxRecordBytes, "\(label)")
            #expect(settled.active(sam, own: own) == expectedSam, "\(label): Sam's devices")
            #expect(settled.projection(for: sam).active(sam, own: own) == expectedSam, "\(label): Sam's part")
            #expect(settled.active(alex, own: own) == expectedAlex, "\(label): Alex's devices")
            #expect(junk.isDisjoint(with: honest.flatMap { replicas[$0].statements.keys }), "\(label): a forgery kept")
            if let removedOwner {
                let signed = honest.flatMap { replicas[$0].statements.values.compactMap(\.statement) }
                    .filter { $0.signer == owners[removedOwner].device && ($0.kind == .admit || $0.kind == .remove) }
                #expect(signed.isEmpty, "\(label): the removed device's chain kept")
            }
            let membership = settled.resolve(own).membership(over: own)
            #expect(pinned.allSatisfy { membership.devices[$0.device].map(\.retired) ?? true }, "\(label): a pinned puppet listed active")

            let stopper = try #require(honest.randomElement(using: &world.mix))
            try replicas[stopper].stop(sharingWith: sam, by: owners[stopper], own: own, now: clock + 1)
            gossip(&replicas, among: honest, own: own)
            for index in honest {
                let membership = replicas[index].resolve(own).membership(over: own)
                #expect(membership.readers[sam] == nil, "\(label): still shared on \(index)")
                #expect(expectedSam.allSatisfy { membership.devices[$0]?.retired == true }, "\(label): a device not retired")
            }
            var onSam = settled.projection(for: sam)
            onSam.merge(replicas[stopper], own: own, person: sam)
            #expect(onSam.resolve(own).people[sam]?.scope == nil, "\(label): Sam's part still shared")
        }
    }
}
