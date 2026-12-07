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

    func transport(_ journal: UUID) throws -> SyncRelayTransport {
        var transport = try SyncRelayTransport(base: relay.base, identity: identity, membership: membership(journal))
        transport.session = RelayStub.session()
        transport.held = held
        return transport
    }

    var join: SyncRelayJoin {
        var transport = SyncRelayTransport(base: relay.base, identity: identity, membership: SyncMembership(owner: UUID()))
        transport.session = RelayStub.session()
        transport.held = held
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
            changed = try SyncMembershipGossip.take(
                SyncControlEnvelope.peek(item.envelope), journal: journal, members: members, identity: identity,
            ) || changed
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
            code: code, me: host.party, journal: journal, rendezvous: host.join, until: deadline,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: guest.party), rendezvous: guest.join, until: deadline,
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
            host: host.party, guest: guest.party, journal: journal, hostNonce: Data(count: 32), guestNonce: Data(count: 32),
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
        #expect(SyncMembershipGossip.removal(of: phone.identity, journal: journal, members: phone.members) == "Mac")
        #expect(try await tablet.pass(journal))
        #expect(SyncMembershipGossip.removal(of: tablet.identity, journal: journal, members: tablet.members) == nil)

        // Told once: the next passes seal nothing more to it.
        let told = relay.items(in: phone.mailbox).count
        try await mac.pass(journal)
        try await tablet.pass(journal)
        #expect(relay.items(in: phone.mailbox).count == told)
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
            code: code, me: mac.party, journal: journal, rendezvous: mac.join, until: deadline,
        )
        async let guestSide = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: phone.party), rendezvous: phone.join, until: deadline,
        )
        let (hosted, _) = try await (hostSide, guestSide)
        var record = try #require(try mac.members.record(for: journal))
        let error = #expect(throws: SyncMembershipRecord.SignError.deviceTaken) {
            try SyncJoinAdmission.admit(hosted, into: &record, identity: mac.identity, now: 6)
        }
        #expect(SyncJoinProblem.admitting(try #require(error), guest: hosted.guest.name) == .removedBefore(name: "Phone"))
        #expect(SyncJoinProblem.admitting(SyncJoinFailure.malformed, guest: "Phone") == .failed)
    }
}
