import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

/// A journal shared with the owner is mirrored into the sharer's profile store, which is the
/// active journal only while the owner switches to it (`LinkedProfileTests`). Every path that reads the owner's doses (curves,
/// interactions, insights, widgets and the Live Activity through the dose log of the active
/// store; check-ins, reminders and inventory through a logged batch's bookkeeping) is checked
/// here against a dose in the mirror.
@Suite("Sync linked people: the mirror", .serialized, .ownLinkedSharers)
@MainActor
struct SyncLinkedMirrorTests {
    private func pairedDirectory() throws -> (ProfileDirectory, SyncLinkedJournal) {
        let (directory, _) = try makeScratchProfileDirectory()
        let sam = ShareIdentity.make()
        let person = try directory.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
            pairedAs: directory.owner.id,
        )
        let link = SyncLinkedJournal(
            journal: UUID(), sharer: person.id, me: UUID(), sharerName: "Sam", sharerKey: sam.publicKey.rawRepresentation,
        )
        return (directory, link)
    }

    @Test
    func `A paired person's store stays out of the profiles, and the owner's dose log never holds its doses`() throws {
        let (directory, link) = try pairedDirectory()
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        mirror.mainContext.insert(DoseEntry(substance: "Sam's", amount: 1))
        try mirror.mainContext.save()
        let own = directory.activeContainer.mainContext
        own.insert(DoseEntry(substance: "Kiri's", amount: 1))
        try own.save()

        // Unshared, the person's store activates for nobody.
        #expect(directory.activate(link.sharer) == nil)
        #expect(!directory.profiles.map(\.id).contains(link.sharer))
        #expect(DoseLogEntries.shared.entries(in: own).map(\.substance) == ["Kiri's"])
        #expect(try own.fetch(FetchDescriptor<DoseEntry>()).map(\.substance) == ["Kiri's"])
    }

    @Test
    func `A dose logged into a mirror takes no check-in, reminder, inventory or Live Activity`() {
        let sharer = UUID()
        let link = SyncLinkedJournal(journal: UUID(), sharer: sharer, me: UUID(), sharerName: "Sam", sharerKey: Data())
        SyncLinkedSharers.record([link])
        #expect(!DoseLogService.takesBookkeeping(sharer))
        #expect(DoseLogService.takesBookkeeping(UUID()))
        #expect(ProfileScope.$pinned.withValue(sharer) { !ProfileScope.isActive })
    }

    @Test
    func `Starting a mirror empties the sessions shared one at a time`() throws {
        let (directory, link) = try pairedDirectory()
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        mirror.mainContext.insert(Session(startDate: .now, title: "Shared once"))
        mirror.mainContext.insert(DoseEntry(substance: "Caffeine", amount: 1))
        try mirror.mainContext.save()
        try SyncLinkedMirror.startMirror(link, directory: directory)
        let check = ModelContext(mirror)
        #expect(try check.fetch(FetchDescriptor<Session>()).isEmpty)
        #expect(try check.fetch(FetchDescriptor<DoseEntry>()).isEmpty)
    }

    @Test
    func `Ending a mirror keeps the owner's own entries as a local profile`() throws {
        let (directory, link) = try pairedDirectory()
        let mirror = try #require(SyncLinkedMirror.container(for: link, directory: directory))
        let mine = DoseEntry(substance: "Mine", amount: 1)
        mine.id = SyncAuthorship.id(for: link.me)
        mirror.mainContext.insert(mine)
        mirror.mainContext.insert(DoseEntry(substance: "Sam's", amount: 1))
        try mirror.mainContext.save()

        let kept = try #require(try SyncLinkedMirror.endMirror(link, directory: directory))
        #expect(kept.name == "Sam")
        #expect(directory.profiles.contains { $0.id == kept.id })
        let keptStore = try #require(directory.container(for: kept.id, writable: true))
        #expect(try ModelContext(keptStore).fetch(FetchDescriptor<DoseEntry>()).map(\.substance) == ["Mine"])
        #expect(try ModelContext(mirror).fetch(FetchDescriptor<DoseEntry>()).isEmpty)
    }
}

@Suite("Sync linked people: shuffled runs")
struct SyncLinkedShuffleTests {
    /// Two owner devices and a linked person write in a random order for each seed, the linked
    /// person also trying the owner's records and unbound ids; every batch reaches every device
    /// in a shuffled order. All three end with the same records, and the person's refused writes
    /// are refused the same way everywhere.
    @Test(arguments: 0 ..< 20)
    func `Two owner devices and a linked person converge`(seed: UInt64) {
        let owner = UUID(), person = UUID(), journal = UUID()
        let devices = [SyncDeviceID(), SyncDeviceID(), SyncDeviceID()]
        var membership = SyncMembership(owner: owner)
        membership.devices[devices[0]] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        membership.devices[devices[1]] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        membership.devices[devices[2]] = .init(person: person, signingKey: Data(), agreementKey: Data())
        membership.writers = [person]
        var replicas = devices.map { SyncReplica(journal: journal, device: $0) }
        var batches: [SyncBatch] = []
        var random = LinkedSeededRandom(seed: seed)
        var keys: [SyncRecordKey] = []
        var now: Int64 = 1_800_000_000_000
        for _ in 0 ..< 40 {
            now += 1
            let index = Int(random.next() % 3)
            let isPerson = index == 2
            let key: SyncRecordKey
            if keys.isEmpty || random.next() % 3 == 0 {
                let id = isPerson && random.next() % 4 != 0 ? SyncAuthorship.id(for: person) : UUID()
                key = SyncRecordKey(type: "dose", id: id)
                keys.append(key)
            } else {
                key = keys[Int(random.next() % UInt64(keys.count))]
            }
            let observed: [SyncRecordKey: [String: SyncValue]?] = [key: ["amount": .int(Int64(random.next() % 1000))]]
            if let batch = replicas[index].capture(observed, membership: membership, now: now).batch {
                batches.append(batch)
            }
        }
        for index in replicas.indices {
            for batch in batches.shuffled(using: &random) where batch.device != replicas[index].device {
                _ = replicas[index].merge(batch, membership: membership, now: now + 1)
            }
        }
        let ledgers = replicas.map { $0.ledger.records.mapValues(\.author) }
        #expect(ledgers[0] == ledgers[1], "seed \(seed)")
        #expect(ledgers[1] == ledgers[2], "seed \(seed)")
        for (key, author) in ledgers[0] where author == person {
            #expect(SyncAuthorship.isBound(key.id, to: person), "seed \(seed)")
        }
    }
}

/// SplitMix64, so a failing shuffle replays from its seed.
private struct LinkedSeededRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

@Suite("Adding a person and the journal switch")
struct AddedPersonSwitchTests {
    @Test
    func `Off and never turned off by hand: adding someone turns it on`() {
        #expect(AddedPersonSwitch.step(offersSync: true, isOn: false, turnedOffByHand: false) == .turnOn)
    }

    @Test
    func `Turned off by hand while the journal had other devices: the owner is asked`() {
        #expect(AddedPersonSwitch.step(offersSync: true, isOn: false, turnedOffByHand: true) == .ask)
    }

    @Test
    func `On already: nothing changes, whatever was recorded when it was last off`() {
        #expect(AddedPersonSwitch.step(offersSync: true, isOn: true, turnedOffByHand: true) == .leave)
    }

    @Test
    func `The decoy and other profiles never turn it on`() {
        #expect(AddedPersonSwitch.step(offersSync: false, isOn: false, turnedOffByHand: false) == .leave)
        #expect(AddedPersonSwitch.step(offersSync: false, isOn: false, turnedOffByHand: true) == .leave)
    }
}
