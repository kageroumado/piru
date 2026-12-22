import CryptoKit
import Foundation
import Testing
@testable import Piru

/// Runs against a real Go relay, so the client and the server cannot drift apart the way a fake
/// can. Enabled by `PIRU_RELAY_URL` in the test process (`TEST_RUNNER_PIRU_RELAY_URL=http://127.0.0.1:8797`
/// for `xcodebuild test`), with the relay started by `go run ./cmd/piru-relay -data <dir>` in
/// `piru-relay`.
@Suite(
    "Sync relay: against a running relay",
    .enabled(if: ProcessInfo.processInfo.environment["PIRU_RELAY_URL"] != nil),
)
struct SyncRelayLiveTests {
    private let base = URL(string: ProcessInfo.processInfo.environment["PIRU_RELAY_URL"] ?? "http://127.0.0.1:8797")!

    private func identity() -> SyncIdentity {
        SyncIdentity(
            device: SyncDeviceID(), signingKey: Curve25519.Signing.PrivateKey(), agreementKey: Curve25519.KeyAgreement.PrivateKey(),
        )
    }

    private func transport(_ me: SyncIdentity, members: [SyncIdentity]) -> SyncRelayTransport {
        let owner = UUID()
        var membership = SyncMembership(owner: owner)
        for device in members {
            membership.devices[device.device] = device.member(person: owner)
        }
        var transport = SyncRelayTransport(base: base, identity: me, membership: membership)
        transport.held = SyncRelayHeldItems()
        transport.clockOffset = SyncRelayClockOffset()
        return transport
    }

    @Test
    func `An envelope sent through the relay arrives opened, once, and goes when acknowledged`() async throws {
        let mac = identity(), phone = identity()
        let sender = transport(mac, members: [mac, phone])
        let receiver = transport(phone, members: [mac, phone])
        // The receiver reads first, so its mailbox exists, as a device turning sync on does.
        #expect(try await receiver.incoming().isEmpty)

        let payload = Data(#"{"batch":"through the real relay"}"#.utf8)
        try await sender.send(payload, to: [phone.device])
        let arrived = try await receiver.incoming()
        #expect(arrived.map(\.envelope) == [payload])
        try await receiver.acknowledge(arrived.map(\.id))
        #expect(try await receiver.incoming().isEmpty)
    }

    @Test
    func `A device signing ten minutes ahead learns the relay's clock in one retry`() async throws {
        let mac = identity()
        var ahead = transport(mac, members: [mac])
        ahead.clock = { Date().addingTimeInterval(600) }
        #expect(try await ahead.incoming().isEmpty)
        #expect(abs((ahead.clockOffset?.seconds ?? -1) + 600) <= 30)
        #expect(try await ahead.incoming().isEmpty)
    }

    @Test
    func `Two devices meet at a join slot, and the welcome reaches the new one's mailbox`() async throws {
        let mac = identity(), phone = identity()
        let host = SyncRelayJoin(relay: transport(mac, members: [mac]))
        let guest = SyncRelayJoin(relay: transport(phone, members: [phone]))
        let code = SyncJoinCode.random()
        let deadline = ContinuousClock.now + .seconds(60)
        let hostParty = SyncJoinParty(mac, name: "Mac", platform: "macOS")
        let guestParty = SyncJoinParty(phone, name: "Phone", platform: "iOS")
        let journal = UUID()

        async let hosted = SyncJoinExchange.host(
            code: code, me: hostParty, agreementKey: mac.agreementKey, journal: journal, holdings: .empty, rendezvous: host,
            until: deadline,
        )
        async let joined = SyncJoinExchange.guest(
            code: code, machine: SyncJoinGuest(me: guestParty, agreementKey: phone.agreementKey, holdings: .empty),
            rendezvous: guest, until: deadline,
        )
        let (confirmed, confirmation) = try await (hosted, joined)
        #expect(confirmed.words == confirmation.words)

        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: mac, name: "Mac", platform: "macOS", now: 1,
        )
        let welcome = try SyncJoinAdmission.admit(confirmed, into: &record, identity: mac, now: 2)
        try await host.deliver(welcome, to: confirmed.guest)
        try await host.spend(code.slot)
        await #expect(throws: SyncRelayError.refused(status: 409)) { try await guest.post(Data([1]), to: code.slot) }

        let taken = try #require(try await guest.takeWelcome(for: confirmation))
        _ = try taken.open(confirmation)
    }
}
