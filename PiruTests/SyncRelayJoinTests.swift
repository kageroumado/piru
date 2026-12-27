import CryptoKit
import Foundation
import Testing
@testable import Piru

/// One device of a journal on the fake relay: its identity, the membership record it keeps, and
/// the relay it joins and syncs through.
private final class RelayDevice: @unchecked Sendable {
    let identity: SyncIdentity
    let name: String
    let directory: URL
    let members: SyncMembershipStore
    let relay: FakeRelay
    let held = SyncRelayHeldItems()
    let clockOffset = SyncRelayClockOffset()
    /// The statement this device admitted itself with on the account's key, until a welcome answers.
    var awaiting: String?

    init(_ name: String, relay: FakeRelay) {
        identity = SyncIdentity(
            device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(),
            agreementKey: Curve25519.KeyAgreement.PrivateKey(),
        )
        self.name = name
        directory = FileManager.default.temporaryDirectory.appending(path: "relay-join-\(UUID().uuidString)")
        members = SyncMembershipStore(stateDirectory: directory)
        self.relay = relay
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    var party: SyncJoinParty {
        SyncJoinParty(identity, name: name, platform: "iOS")
    }

    var mailbox: String {
        party.mailbox
    }

    /// The membership this device syncs under for `journal`: its record's, or itself alone.
    func membership(_ journal: UUID) throws -> SyncMembership {
        var alone = SyncMembership(owner: UUID())
        alone.devices[identity.device] = identity.member(person: alone.owner)
        return try members.membership(for: journal, link: alone)
    }

    /// As the coordinator makes it: sealing to the members, and opening from them and from the
    /// couriers of the journal's admission keys.
    func transport(_ journal: UUID) throws -> SyncRelayTransport {
        let made = try SyncCoordinator.transport(
            SyncRelayTransport(base: relay.base, identity: identity, membership: membership(journal)),
            membership: membership(journal), couriers: members.couriers(for: journal),
        )
        var transport = try #require(made as? SyncRelayTransport)
        transport.session = RelayStub.session()
        transport.held = held
        transport.clockOffset = clockOffset
        return transport
    }

    var join: SyncRelayJoin {
        var transport = SyncRelayTransport(base: relay.base, identity: identity, membership: SyncMembership(owner: UUID()))
        transport.session = RelayStub.session()
        transport.held = held
        transport.clockOffset = clockOffset
        return SyncRelayJoin(relay: transport)
    }

    /// The membership part of a coordinator pass: share the record if it changed, then take what
    /// arrived. Answers whether the record changed.
    @discardableResult
    func pass(_ journal: UUID) async throws -> Bool {
        let transport = try transport(journal)
        try await SyncMembershipGossip.share(journal: journal, members: members, identity: identity, transport: transport)
        let arrived = try await transport.incoming()
        var changed = false
        var taken: [String] = []
        for item in arrived where SyncControlEnvelope.isControl(item.envelope) {
            let control = SyncControlEnvelope.peek(item.envelope)
            if case let .depart(departure) = control, let sender = item.sender {
                changed = try SyncMembershipGossip.takeDeparture(
                    departure, from: sender, journal: journal, members: members, identity: identity, now: 9,
                ) || changed
            }
            let outcome = try SyncMembershipGossip.take(
                control, journal: journal, members: members, identity: identity, awaiting: awaiting,
            )
            changed = outcome.changed || changed
            if outcome.answered {
                awaiting = nil
            }
            taken.append(item.id)
        }
        try await transport.acknowledge(taken)
        return changed
    }

    /// What the coordinator's outbox sends to: every other device that is not retired.
    func peers(_ journal: UUID) throws -> [SyncDeviceID] {
        try membership(journal).devices.filter { $0.key != identity.device && !$0.value.retired }.map(\.key).sorted()
    }

    func active(_ journal: UUID) throws -> Set<SyncDeviceID> {
        try Set(#require(try members.record(for: journal)).resolve().active.map(\.device))
    }
}

/// A transport whose sends to one device fail with an error the relay never throws.
private struct FailingTo: SyncTransport {
    let base: SyncRelayTransport
    let device: SyncDeviceID

    func send(_ envelope: Data, to devices: [SyncDeviceID]) async throws {
        if devices.contains(device) {
            throw URLError(.timedOut)
        }
        try await base.send(envelope, to: devices)
    }

    func incoming() async throws -> [SyncIncoming] {
        try await base.incoming()
    }

    func acknowledge(_ ids: [String]) async throws {
        try await base.acknowledge(ids)
    }
}

@Suite("Sync relay: joining by code and the membership record")
struct SyncRelayJoinTests {
    let relay = FakeRelay()
    let journal = UUID()
    let owner = UUID()

    private func found(_ device: RelayDevice) throws {
        _ = try device.members.foundIfNeeded(
            journal: journal, owner: owner, identity: device.identity, name: device.name, platform: "iOS", now: 1,
        )
    }

    /// The whole join: both sides meet at the code's slot, the host admits the guest and sends
    /// the welcome, and the guest takes it, checks it against the words and installs it.
    private func join(_ guest: RelayDevice, via host: RelayDevice) async throws {
        let code = SyncJoinCode.random()
        let deadline = ContinuousClock.now + .seconds(30)
        async let hostSide = SyncJoinExchange.host(
            code: code, me: host.party, agreementKey: host.identity.agreementKey, journal: journal, holdings: .empty,
            rendezvous: host.join, until: deadline,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: guest.party, agreementKey: guest.identity.agreementKey, holdings: .empty),
            rendezvous: guest.join, until: deadline,
        )
        let (hosted, joined) = try await (hostSide, guestSide)
        #expect(hosted.words == joined.words)
        #expect(hosted.transcript == joined.transcript)

        var record = try #require(try host.members.record(for: journal))
        let welcome = try SyncJoinAdmission.admit(hosted, into: &record, identity: host.identity, now: 2)
        try host.members.save(record)
        try await host.join.deliver(welcome, to: hosted.guest)
        try await host.join.spend(code.slot)
        await #expect(throws: SyncRelayError.refused(status: 409)) {
            try await guest.join.post(Data("again".utf8), to: code.slot)
        }

        let taken = try await #require(try await guest.join.takeWelcome(for: joined))
        try guest.members.install(taken.open(joined), device: guest.identity.device, stateDirectory: guest.directory)
    }

    @Test
    func `A new device joins over the relay and installs the record its host signed`() async throws {
        let host = RelayDevice("Mac", relay: relay), guest = RelayDevice("Pixel", relay: relay)
        try found(host)
        try await join(guest, via: host)

        #expect(guest.members.joinedJournal == journal)
        #expect(try guest.active(journal) == [host.identity.device, guest.identity.device])
        #expect(try host.active(journal) == [host.identity.device, guest.identity.device])
        // The welcome was taken off the relay.
        #expect(relay.items(in: guest.mailbox).isEmpty)
    }

    @Test
    func `A third mailbox cannot take a seat in a slot both sides hold`() async throws {
        let host = RelayDevice("Mac", relay: relay), guest = RelayDevice("Pixel", relay: relay)
        let mallory = RelayDevice("Mallory", relay: relay)
        let slot = SyncJoinCode.random().slot
        _ = try await host.join.messages(in: slot, after: 0, wait: 0)
        try await guest.join.post(Data("commit".utf8), to: slot)
        await #expect(throws: SyncRelayError.refused(status: 409)) {
            try await mallory.join.post(Data("commit".utf8), to: slot)
        }
        let read = try await host.join.messages(in: slot, after: 0, wait: 0)
        #expect(read.map(\.from) == [guest.mailbox])
        #expect(read.map(\.body) == [Data("commit".utf8)])
    }

    @Test
    func `The welcome is picked out of the inbox, and other items stay for the sync pass`() async throws {
        let host = RelayDevice("Mac", relay: relay), guest = RelayDevice("Pixel", relay: relay)
        let mallory = RelayDevice("Mallory", relay: relay)
        try found(host)
        let journalRecord = try #require(try host.members.record(for: journal))
        let confirmation = SyncJoinConfirmation(
            host: host.party, guest: guest.party, journal: journal, hostNonce: Data(count: 32), hostHoldings: .empty,
            guestHoldings: .empty,
        )
        var record = journalRecord
        let welcome = try SyncJoinAdmission.admit(confirmation, into: &record, identity: host.identity, now: 2)

        // Someone else's item, and a welcome Mallory seals in the host's name, arrive first.
        relay.deliver(Data("not for the join".utf8), to: guest.mailbox, from: mallory.mailbox)
        try await mallory.join.deliver(welcome, to: guest.party)
        #expect(try await guest.join.takeWelcome(for: confirmation) == nil)

        try await host.join.deliver(welcome, to: guest.party)
        let taken = try await #require(try await guest.join.takeWelcome(for: confirmation))
        #expect(taken == welcome)
        _ = try taken.open(confirmation)
        #expect(relay.items(in: guest.mailbox).map(\.from) == [mallory.mailbox, mallory.mailbox])
        #expect(try await guest.join.takeWelcome(for: confirmation) == nil)
    }

    @Test
    func `A device that joined earlier learns of the next one from the relay`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        let tablet = RelayDevice("Tablet", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        try await join(tablet, via: mac)
        #expect(try phone.active(journal) == [mac.identity.device, phone.identity.device])

        try await mac.pass(journal)
        #expect(try await phone.pass(journal))
        try await tablet.pass(journal)
        let all: Set = [mac.identity.device, phone.identity.device, tablet.identity.device]
        #expect(try phone.active(journal) == all)
        #expect(try tablet.active(journal) == all)
        #expect(try phone.peers(journal) == [mac.identity.device, tablet.identity.device].sorted())

        // Converged: after the forwarding settles, a round changes and sends nothing.
        for _ in 0 ..< 2 {
            for device in [mac, phone, tablet] {
                try await device.pass(journal)
            }
        }
        for device in [mac, phone, tablet] {
            #expect(try await !device.pass(journal))
        }
        #expect([mac, phone, tablet].allSatisfy { relay.items(in: $0.mailbox).isEmpty })
    }

    @Test
    func `A removal reaches the removed device's peers, and they stop sending to it`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        let tablet = RelayDevice("Tablet", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        try await join(tablet, via: mac)
        for device in [mac, phone, tablet, mac] {
            try await device.pass(journal)
        }
        #expect(try tablet.peers(journal).contains(phone.identity.device))

        var record = try #require(try mac.members.record(for: journal))
        try record.remove(phone.identity.device, by: mac.identity, now: 5)
        try mac.members.save(record)
        let waiting = relay.items(in: phone.mailbox).count
        try await mac.pass(journal)
        #expect(relay.items(in: phone.mailbox).count == waiting)
        #expect(try await tablet.pass(journal))
        #expect(try tablet.active(journal) == [mac.identity.device, tablet.identity.device])
        #expect(try tablet.peers(journal) == [mac.identity.device])

        // What the tablet sends next reaches the Mac alone.
        let before = (phone: relay.items(in: phone.mailbox).count, mac: relay.items(in: mac.mailbox).count)
        let transport = try tablet.transport(journal)
        try await transport.send(Data("change".utf8), to: tablet.peers(journal))
        #expect(relay.items(in: phone.mailbox).count == before.phone)
        #expect(relay.items(in: mac.mailbox).count == before.mac + 1)
    }

    @Test
    func `The removed device is sent the record that removes it once, and learns who removed it`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        let tablet = RelayDevice("Tablet", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        try await join(tablet, via: mac)
        for device in [mac, phone, tablet, mac] {
            try await device.pass(journal)
        }
        #expect(SyncMembershipGossip.removal(of: phone.identity, journal: journal, members: phone.members) == nil)

        try mac.members.remove(phone.identity.device, journal: journal, by: mac.identity, now: 5)
        let waiting = relay.items(in: phone.mailbox).count
        try await mac.pass(journal)
        #expect(relay.items(in: phone.mailbox).count == waiting + 1)
        #expect(mac.members.removalNotices(journal).isEmpty)

        #expect(try await phone.pass(journal))
        #expect(SyncMembershipGossip.removal(of: phone.identity, journal: journal, members: phone.members)?.remover == "Mac")
        #expect(try await tablet.pass(journal))
        #expect(SyncMembershipGossip.removal(of: tablet.identity, journal: journal, members: tablet.members) == nil)

        // Told once: the next passes seal nothing more to it.
        let told = relay.items(in: phone.mailbox).count
        try await mac.pass(journal)
        try await tablet.pass(journal)
        #expect(relay.items(in: phone.mailbox).count == told)
    }

    @Test
    func `A device that resets tells the others, and the first to hear signs its removal`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        let tablet = RelayDevice("Tablet", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        try await join(tablet, via: mac)
        for device in [mac, phone, tablet, mac] {
            try await device.pass(journal)
        }

        #expect(try await SyncMembershipGossip.announceDeparture(
            journal: journal, members: phone.members, identity: phone.identity, transport: phone.transport(journal),
        ))
        let waiting = relay.items(in: phone.mailbox).count

        #expect(try await mac.pass(journal))
        #expect(try mac.active(journal) == [mac.identity.device, tablet.identity.device])
        // The phone's mailbox went with its reset: no last record is owed to it.
        #expect(mac.members.removalNotices(journal).isEmpty)
        try await mac.pass(journal)
        #expect(relay.items(in: phone.mailbox).count == waiting)

        // The tablet heard it too and signs its own removal; both records agree once they meet.
        #expect(try await tablet.pass(journal))
        try await tablet.pass(journal)
        try await mac.pass(journal)
        #expect(try tablet.active(journal) == [mac.identity.device, tablet.identity.device])
        #expect(try mac.active(journal) == [mac.identity.device, tablet.identity.device])
        #expect(try tablet.peers(journal) == [mac.identity.device])
    }

    @Test
    func `A departure is heard only from another active device of the same journal`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        let stranger = RelayDevice("Stranger", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        try await mac.pass(journal)
        let departure = SyncDeviceDeparture(journal: journal)

        func taken(_ departure: SyncDeviceDeparture, from sender: SyncDeviceID) throws -> Bool {
            try SyncMembershipGossip.takeDeparture(
                departure, from: sender, journal: journal, members: mac.members, identity: mac.identity, now: 9,
            )
        }
        #expect(try !taken(departure, from: stranger.identity.device))
        #expect(try !taken(departure, from: mac.identity.device))
        #expect(try !taken(SyncDeviceDeparture(journal: UUID()), from: phone.identity.device))
        #expect(try mac.active(journal) == [mac.identity.device, phone.identity.device])

        #expect(try taken(departure, from: phone.identity.device))
        #expect(try mac.active(journal) == [mac.identity.device])
        // Said twice, it signs nothing more.
        #expect(try !taken(departure, from: phone.identity.device))

        // A device alone in its journal has no one to tell.
        #expect(try await !SyncMembershipGossip.announceDeparture(
            journal: journal, members: mac.members, identity: mac.identity, transport: mac.transport(journal),
        ))
    }

    @Test
    func `A device that undoes a merge says so as it leaves, and the others learn its name`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        for device in [mac, phone, mac] {
            try await device.pass(journal)
        }

        #expect(try await SyncMembershipGossip.announceDeparture(
            journal: journal, members: phone.members, identity: phone.identity, transport: phone.transport(journal),
            undoingMerge: true,
        ))
        let arrived = try await mac.transport(journal).incoming().compactMap { item -> (SyncDeviceDeparture, SyncDeviceID)? in
            guard case let .depart(departure) = SyncControlEnvelope.peek(item.envelope), let sender = item.sender else { return nil }
            return (departure, sender)
        }
        let (departure, sender) = try #require(arrived.first)
        #expect(departure.undoesMerge == true)
        #expect(sender == phone.identity.device)

        var departed: [String] = []
        #expect(try SyncMembershipGossip.takeDeparture(
            departure, from: sender, journal: journal, members: mac.members, identity: mac.identity, now: 9,
        ) { departed.append($0.name) })
        #expect(departed == ["Phone"])
        #expect(try mac.active(journal) == [mac.identity.device])
        // A plain reset carries no such mark.
        #expect(SyncDeviceDeparture(journal: journal).undoesMerge == nil)
    }

    @Test
    func `A departure travels as a control envelope`() throws {
        let departure = SyncDeviceDeparture(journal: journal)
        let data = try SyncControlEnvelope.depart(departure).encoded
        #expect(SyncControlEnvelope.isControl(data))
        guard case let .depart(read) = SyncControlEnvelope.peek(data) else {
            Issue.record("A departure did not decode as one")
            return
        }
        #expect(read == departure)
    }

    @Test
    func `A failed removal notice still lets the record reach the other devices`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        let tablet = RelayDevice("Tablet", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        try await join(tablet, via: mac)
        for device in [mac, phone, tablet, mac] {
            try await device.pass(journal)
        }

        try mac.members.remove(phone.identity.device, journal: journal, by: mac.identity, now: 5)
        let failing = try FailingTo(base: mac.transport(journal), device: phone.identity.device)
        await #expect(throws: URLError.self) {
            try await SyncMembershipGossip.share(journal: journal, members: mac.members, identity: mac.identity, transport: failing)
        }
        // The notice is still owed, and the record went to the tablet all the same.
        #expect(mac.members.removalNotices(journal) == [phone.identity.device])
        #expect(try await tablet.pass(journal))
        #expect(try tablet.active(journal) == [mac.identity.device, tablet.identity.device])
    }

    @Test
    func `Adding a removed device again says it was removed rather than that the code failed`() async throws {
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        try found(mac)
        try await join(phone, via: mac)
        try mac.members.remove(phone.identity.device, journal: journal, by: mac.identity, now: 5)

        let code = SyncJoinCode.random()
        let deadline = ContinuousClock.now + .seconds(30)
        async let hostSide = SyncJoinExchange.host(
            code: code, me: mac.party, agreementKey: mac.identity.agreementKey, journal: journal, holdings: .empty,
            rendezvous: mac.join, until: deadline,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: phone.party, agreementKey: phone.identity.agreementKey, holdings: .empty),
            rendezvous: phone.join, until: deadline,
        )
        let (hosted, _) = try await (hostSide, guestSide)
        var record = try #require(try mac.members.record(for: journal))
        let error = #expect(throws: SyncMembershipRecord.SignError.deviceTaken) {
            try SyncJoinAdmission.admit(hosted, into: &record, identity: mac.identity, now: 6)
        }
        #expect(try SyncJoinProblem.admitting(#require(error), guest: hosted.guest.name) == .removedBefore(name: "Phone"))
        #expect(SyncJoinProblem.admitting(SyncJoinFailure.malformed, guest: "Phone") == .failed)
    }

    // MARK: The same Apple Account

    /// The account's iCloud Keychain, shared by every device in the test: a simulator cannot sync
    /// a real one between devices.
    private func foundForAccount(_ device: RelayDevice, account: InMemorySecretStorage) throws {
        _ = try SyncSameAccount.foundIfNeeded(
            in: device.members, journal: journal, owner: owner, identity: device.identity, name: device.name,
            platform: "iOS", now: 1, storage: account,
        )
    }

    /// What the coordinator does for a device that turns sync on alone and finds the account's
    /// journal: signs itself in with the key, installs the record, and sends it from the courier.
    private func joinByAccount(_ device: RelayDevice, account: InMemorySecretStorage) async throws {
        let usable = try #require(try SyncSameAccount.usable(in: account))
        let record = try SyncSameAccount.admit(device.identity, into: usable, name: device.name, platform: "iOS", now: 3)
        let admission: String = try #require(SyncSameAccount.admission(of: device.identity.device, in: record))
        device.awaiting = admission
        try device.members.install(record, device: device.identity.device, stateDirectory: device.directory)
        let resolved = try record.resolve()
        var courier = SyncRelayTransport(
            base: relay.base, identity: usable.key.courier, membership: SyncMembership(owner: resolved.owner),
        )
        courier.session = RelayStub.session()
        courier.clockOffset = SyncRelayClockOffset()
        try await courier.send(
            SyncControlEnvelope.membership(record).encoded,
            sealedFor: resolved.active.filter { $0.device != device.identity.device }.map {
                SyncRelayTransport.Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
            },
        )
    }

    @Test
    func `A device on the same account joins with no code, and the journal's device welcomes it`() async throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        try foundForAccount(mac, account: account)
        #expect(SyncSameAccount.otherDevices(in: account, except: [phone.identity.device]) == 1)

        try await joinByAccount(phone, account: account)
        #expect(phone.members.joinedJournal == journal)
        #expect(phone.awaiting != nil)

        // The Mac opens what the courier sealed, merges the admission, and owes the phone a welcome.
        #expect(try await mac.pass(journal))
        #expect(try mac.active(journal) == [mac.identity.device, phone.identity.device])
        #expect(mac.members.welcomesOwed(journal) == [phone.identity.device])
        try await mac.pass(journal)
        #expect(mac.members.welcomesOwed(journal).isEmpty)

        try await phone.pass(journal)
        #expect(phone.awaiting == nil)
        #expect(try phone.active(journal) == [mac.identity.device, phone.identity.device])
        #expect(try phone.peers(journal) == [mac.identity.device])
    }

    @Test
    func `A welcome for another device's admission, or from no member, answers nothing`() async throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        let mallory = RelayDevice("Mallory", relay: relay)
        try foundForAccount(mac, account: account)
        try await joinByAccount(phone, account: account)
        let record = try #require(try phone.members.record(for: journal))
        let admission = try #require(phone.awaiting)

        let forged = try SyncJoinAdmission.welcome(
            phone.identity.device, admission: admission, record: record, identity: mallory.identity,
        )
        #expect(throws: SignedSyncJoinWelcome.OpenError.badSignature) {
            try forged.openSameAccount(record: record, identity: phone.identity, admission: admission)
        }
        let other = try SyncJoinAdmission.welcome(
            mallory.identity.device, admission: admission, record: record, identity: mac.identity,
        )
        #expect(throws: SignedSyncJoinWelcome.OpenError.notThisExchange) {
            try other.openSameAccount(record: record, identity: phone.identity, admission: admission)
        }
        let genuine = try SyncJoinAdmission.welcome(
            phone.identity.device, admission: admission, record: record, identity: mac.identity,
        )
        #expect(try genuine.openSameAccount(record: record, identity: phone.identity, admission: admission) == record)
    }

    @Test
    func `Removing an Android device leaves joining by account on, with a fresh key`() async throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), pixel = RelayDevice("Pixel", relay: relay)
        try foundForAccount(mac, account: account)
        let kept = try #require(try SyncSameAccount.usable(in: account))
        var record = try #require(try mac.members.record(for: journal))
        try record.admit(
            pixel.identity.device, signingKey: pixel.identity.signingKey.publicKey.rawRepresentation,
            agreementKey: pixel.identity.agreementKey.publicKey.rawRepresentation, name: pixel.name,
            platform: SyncSameAccount.platformOutsideTheAccount, by: mac.identity, now: 3,
        )
        try mac.members.save(record)

        try SyncSameAccount.remove(
            pixel.identity.device, journal: journal, in: mac.members, by: mac.identity, now: 5, storage: account,
        )
        let after = try #require(try SyncSameAccount.usable(in: account))
        #expect(!SyncSameAccount.isPaused(after.resolved))
        #expect(after.key.publicKeys != kept.key.publicKeys)
        #expect(!after.resolved.isActive(pixel.identity.device))
        let tablet = RelayDevice("Tablet", relay: relay)
        try await joinByAccount(tablet, account: account)
        try await mac.pass(journal)
        #expect(try mac.active(journal) == [mac.identity.device, tablet.identity.device])
    }

    @Test
    func `A reinstalled phone removes its earlier id and leaves joining by account on`() async throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), before = RelayDevice("Phone", relay: relay)
        try foundForAccount(mac, account: account)
        try await joinByAccount(before, account: account)
        try await mac.pass(journal)
        let kept = try #require(try SyncSameAccount.usable(in: account))

        // The same phone after a reinstall, under a new id, joins again with the account's key.
        let after = RelayDevice("Phone", relay: relay)
        try await joinByAccount(after, account: account)
        // The Mac merges the admission, then sends the welcome with its record.
        try await mac.pass(journal)
        try await mac.pass(journal)
        try await after.pass(journal)
        #expect(try after.active(journal).contains(before.identity.device))

        let removed = try SyncSameAccount.removeFormer(
            [before.identity.device, after.identity.device], journal: journal, in: after.members, by: after.identity,
            now: 5, storage: account,
        )
        #expect(removed == [before.identity.device])
        #expect(try after.active(journal) == [mac.identity.device, after.identity.device])
        let resumed = try #require(try SyncSameAccount.usable(in: account))
        #expect(!SyncSameAccount.isPaused(resumed.resolved))
        #expect(resumed.key.publicKeys != kept.key.publicKeys)
        #expect(!resumed.resolved.isActive(before.identity.device))

        // The Mac takes the removal, and the account's next device still joins with no code.
        try await after.pass(journal)
        try await mac.pass(journal)
        #expect(try mac.active(journal) == [mac.identity.device, after.identity.device])
        let tablet = RelayDevice("Tablet", relay: relay)
        try await joinByAccount(tablet, account: account)
        try await mac.pass(journal)
        #expect(try mac.active(journal) == [mac.identity.device, after.identity.device, tablet.identity.device])

        // Nothing is left to remove the next time.
        #expect(try SyncSameAccount.removeFormer(
            [before.identity.device], journal: journal, in: after.members, by: after.identity, now: 9, storage: account,
        ).isEmpty)
    }

    @Test
    func `Earlier ids stay while joining is on and no fresh key can be left for the account`() async throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), before = RelayDevice("Phone", relay: relay)
        try foundForAccount(mac, account: account)
        try await joinByAccount(before, account: account)
        try await mac.pass(journal)
        let after = RelayDevice("Phone", relay: relay)
        try await joinByAccount(after, account: account)
        // The Mac merges the admission, then sends the welcome with its record.
        try await mac.pass(journal)
        try await mac.pass(journal)
        try await after.pass(journal)
        try #require(try after.active(journal).contains(before.identity.device))

        #expect(try SyncSameAccount.removeFormer(
            [before.identity.device], journal: journal, in: after.members, by: after.identity, now: 5,
            storage: NoSecretStorage(),
        ).isEmpty)
        account.setDeviceLocked(true)
        #expect(throws: SyncSameAccount.ReadError.self) {
            try SyncSameAccount.removeFormer(
                [before.identity.device], journal: journal, in: after.members, by: after.identity, now: 6,
                storage: account,
            )
        }
        account.setDeviceLocked(false)
        let record = try #require(try after.members.record(for: journal)).resolve()
        #expect(record.isActive(before.identity.device))
        #expect(!SyncSameAccount.isPaused(record))
    }

    @Test
    func `An Android device that removes another signs no key it cannot store, so joining pauses`() throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), pixel = RelayDevice("Pixel", relay: relay)
        let second = RelayDevice("Pixel 2", relay: relay)
        try foundForAccount(mac, account: account)
        var record = try #require(try mac.members.record(for: journal))
        for (android, at) in [(pixel, Int64(3)), (second, Int64(4))] {
            try record.admit(
                android.identity.device, signingKey: android.identity.signingKey.publicKey.rawRepresentation,
                agreementKey: android.identity.agreementKey.publicKey.rawRepresentation, name: android.name,
                platform: SyncSameAccount.platformOutsideTheAccount, by: mac.identity, now: at,
            )
        }
        try pixel.members.save(record)

        // The Pixel has no account Keychain to leave a key in.
        try SyncSameAccount.remove(
            second.identity.device, journal: journal, in: pixel.members, by: pixel.identity, now: 6,
            storage: NoSecretStorage(),
        )
        let after = try #require(try pixel.members.record(for: journal)).resolve()
        #expect(!after.isActive(second.identity.device))
        #expect(after.admissionKeys.isEmpty)
        #expect(SyncSameAccount.isPaused(after))
        #expect(throws: SyncSameAccount.NoAccountKeychain.self) {
            try SyncSameAccount.resumeJoining(
                journal: journal, in: pixel.members, by: pixel.identity, now: 7, storage: NoSecretStorage(),
            )
        }
    }

    @Test
    func `A device the account's key admitted pauses joining when removed, whatever platform it named`() throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), liar = RelayDevice("Pixel", relay: relay)
        try foundForAccount(mac, account: account)
        let usable = try #require(try SyncSameAccount.usable(in: account))
        let record = try SyncSameAccount.admit(
            liar.identity, into: usable, name: liar.name, platform: SyncSameAccount.platformOutsideTheAccount, now: 3,
        )
        try mac.members.save(record)

        try SyncSameAccount.remove(
            liar.identity.device, journal: journal, in: mac.members, by: mac.identity, now: 5, storage: account,
        )
        let paused = try #require(try mac.members.record(for: journal)).resolve()
        #expect(SyncSameAccount.isPaused(paused))
        #expect(try SyncSameAccount.usable(in: account) == nil)
    }

    @Test
    func `A removal pauses joining by account until a device turns it back on`() async throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        try foundForAccount(mac, account: account)
        let kept = try #require(try SyncSameAccount.usable(in: account))
        try await joinByAccount(phone, account: account)
        try await mac.pass(journal)

        // Removing retires the key and names none: the item stays, and nothing on it admits.
        try SyncSameAccount.remove(
            phone.identity.device, journal: journal, in: mac.members, by: mac.identity, now: 5, storage: account,
        )
        var current = try #require(try mac.members.record(for: journal))
        let paused = try current.resolve()
        #expect(paused.admissionKeys.isEmpty)
        #expect(SyncSameAccount.isPaused(paused))
        #expect(account.stored != nil)
        #expect(try SyncSameAccount.usable(in: account) == nil)

        // The phone kept the item and tries again as a new device: against the record as it
        // stands now the key admits nothing...
        let again = RelayDevice("Phone again", relay: relay)
        let now = current
        #expect(throws: SyncMembershipRecord.SignError.notAMember) {
            var copy = now
            try copy.admit(again.identity, name: again.name, platform: "iOS", with: kept.key, now: 6)
        }
        // ...and signed against the record it kept, from before the removal, it is left out.
        var stale = kept.account.record
        try stale.admit(again.identity, name: again.name, platform: "iOS", with: kept.key, now: 6)
        current.merge(stale)
        #expect(try !current.resolve().isActive(again.identity.device))

        // Turn On Automatic Joining names a fresh key, and a device on the account joins with it.
        try SyncSameAccount.resumeJoining(journal: journal, in: mac.members, by: mac.identity, now: 7, storage: account)
        let resumed = try #require(try SyncSameAccount.usable(in: account))
        #expect(resumed.key.publicKeys != kept.key.publicKeys)
        #expect(!SyncSameAccount.isPaused(resumed.resolved))
        let tablet = RelayDevice("Tablet", relay: relay)
        try await joinByAccount(tablet, account: account)
        try await mac.pass(journal)
        #expect(try mac.active(journal) == [mac.identity.device, tablet.identity.device])
    }

    @Test
    func `A device kept separate takes the account's joining, and the journal it left can tell`() throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        try foundForAccount(mac, account: account)
        #expect(!SyncSameAccount.joinsAnotherJournal(than: journal, in: account))

        // Keep Them Separate on the phone: the item goes, and the journal it founds is the account's.
        SyncSameAccount.forget(journal, in: account)
        let separate = UUID()
        _ = try SyncSameAccount.foundIfNeeded(
            in: phone.members, journal: separate, owner: owner, identity: phone.identity, name: phone.name,
            platform: "iOS", now: 4, storage: account,
        )

        // The Mac's journal still names a current key, and new devices join the phone's.
        let resolved = try #require(try mac.members.record(for: journal)).resolve()
        #expect(!SyncSameAccount.isPaused(resolved))
        #expect(SyncSameAccount.joinsAnotherJournal(than: journal, in: account))
        #expect(!SyncSameAccount.joinsAnotherJournal(than: separate, in: account))
        #expect(!SyncSameAccount.joinsAnotherJournal(than: journal, in: NoSecretStorage()))
    }

    @Test
    func `Resuming automatic joining checks Keychain lock and handles another journal on the account`() async throws {
        let account = InMemorySecretStorage()
        let mac = RelayDevice("Mac", relay: relay), phone = RelayDevice("Phone", relay: relay)
        try foundForAccount(mac, account: account)
        try await joinByAccount(phone, account: account)
        try await mac.pass(journal)

        // Phone departs and founds a new journal on the same Apple Account.
        try SyncSameAccount.remove(
            phone.identity.device, journal: journal, in: mac.members, by: mac.identity, now: 5, storage: account,
        )
        let otherJournal = UUID()
        let otherMembers = SyncMembershipStore(
            stateDirectory: FileManager.default.temporaryDirectory.appending(path: "other-\(UUID().uuidString)"),
        )
        defer { try? FileManager.default.removeItem(at: otherMembers.directory.deletingLastPathComponent()) }
        _ = try SyncSameAccount.foundIfNeeded(
            in: otherMembers, journal: otherJournal, owner: owner, identity: phone.identity, name: "Phone",
            platform: "iOS", now: 6, storage: account,
        )
        #expect(try SyncSameAccount.usable(in: account)?.account.journal == otherJournal)

        // Locked Keychain fails before signing a rekey so joining stays paused rather than dropping a key.
        account.setDeviceLocked(true)
        #expect(throws: SyncSameAccount.ReadError.self) {
            try SyncSameAccount.resumeJoining(
                journal: journal, in: mac.members, by: mac.identity, now: 7, storage: account,
                replacingOtherJournal: true,
            )
        }
        account.setDeviceLocked(false)
        #expect(try SyncSameAccount.isPaused(#require(try mac.members.record(for: journal)).resolve()))

        // Without replacingOtherJournal, resumeJoining leaves the other account journal intact and does not sign an orphaned key.
        try SyncSameAccount.resumeJoining(
            journal: journal, in: mac.members, by: mac.identity, now: 8, storage: account,
            replacingOtherJournal: false,
        )
        #expect(try SyncSameAccount.usable(in: account)?.account.journal == otherJournal)
        #expect(try SyncSameAccount.isPaused(#require(try mac.members.record(for: journal)).resolve()))

        // Explicit user resume (replacingOtherJournal: true) rekeys and publishes this journal as the account's.
        try SyncSameAccount.resumeJoining(
            journal: journal, in: mac.members, by: mac.identity, now: 9, storage: account,
            replacingOtherJournal: true,
        )
        let active = try #require(try SyncSameAccount.usable(in: account))
        #expect(active.account.journal == journal)
        #expect(!SyncSameAccount.isPaused(active.resolved))
    }

    @Test
    func `Staging a fresh reset state swaps atomically and recordResetCutoff surfaces the removal notice`() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "reset-stage-\(UUID().uuidString)")
        let stateDir = root.appending(path: "Sync")
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let oldStore = SyncMembershipStore(stateDirectory: stateDir)
        try oldStore.startFresh()
        let oldJournal = try #require(oldStore.joinedJournal)

        let staged = try SyncCoordinator.stageFreshState(beside: stateDir)
        let stagedJournal = try #require(SyncMembershipStore(stateDirectory: staged).joinedJournal)
        #expect(stagedJournal != oldJournal)

        try SyncCoordinator.installStagedState(staged, replacing: stateDir)
        #expect(SyncMembershipStore(stateDirectory: stateDir).joinedJournal == stagedJournal)
        #expect(!FileManager.default.fileExists(atPath: staged.path))

        // If the swap itself fails (e.g. missing staged source), the existing state directory stays intact.
        let missingStaged = root.appending(path: ".missing-staged")
        #expect(throws: (any Error).self) {
            try SyncCoordinator.installStagedState(missingStaged, replacing: stateDir)
        }
        #expect(SyncMembershipStore(stateDirectory: stateDir).joinedJournal == stagedJournal)

        // recordResetCutoff turns sync off and sets the removal notice so the user is never left silently cut off.
        let suite = "piru.tests.reset-cutoff.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: SyncCoordinator.enabledKey)
        defaults.set(true, forKey: SyncCoordinator.removedMutuallyKey)

        SyncCoordinator.recordResetCutoff(defaults: defaults)
        #expect(defaults.string(forKey: SyncCoordinator.removedFromKey) == "")
        #expect(!defaults.bool(forKey: SyncCoordinator.removedMutuallyKey))
        #expect(!defaults.bool(forKey: SyncCoordinator.enabledKey))
    }
}
