import CryptoKit
import Foundation
import Testing
@testable import Piru

@Suite("Sync relay: clock offset and long-poll refusals")
struct SyncRelayClockTests {
    private func identity() throws -> SyncIdentity {
        try SyncIdentity.load(from: InMemorySecretStorage())
    }

    private nonisolated static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private nonisolated static func unixNow() -> Int64 {
        Int64(Date().timeIntervalSince1970)
    }

    private func transport(
        _ me: SyncIdentity, base: URL, maxDelay: Duration = .milliseconds(5),
    ) -> SyncRelayTransport {
        var transport = SyncRelayTransport(base: base, identity: me, membership: SyncMembership(owner: UUID()))
        transport.session = RelayStub.session()
        transport.retry = .init(attempts: 3, delay: .milliseconds(1), maxDelay: maxDelay)
        transport.held = SyncRelayHeldItems()
        transport.clockOffset = SyncRelayClockOffset()
        return transport
    }

    // MARK: Clock

    @Test
    func `A clock the relay refuses recovers in one re-signed try, and later requests use the offset`() async throws {
        let relay = FakeRelay()
        relay.clock = { Date().addingTimeInterval(600) }
        let transport = try transport(identity(), base: relay.base)

        #expect(try await transport.inbox(after: nil, wait: 0).isEmpty)
        #expect(relay.clockRefusals == 1)
        #expect(abs((transport.clockOffset?.seconds ?? -1) - 600) <= 30)

        #expect(try await transport.inbox(after: nil, wait: 0).isEmpty)
        #expect(relay.clockRefusals == 1)
        let requests = RelayStub.requests(for: relay.base)
        #expect(requests.count == 3)
        let signed = try #require(requests.last?.headers["Piru-Time"].flatMap(Int64.init))
        #expect(abs(signed - (Self.unixNow() + 600)) <= 30)
        #expect(Set(requests.compactMap { $0.headers["Piru-Nonce"] }).count == 3)
    }

    @Test
    func `A second clock refusal fails the request`() async throws {
        let base = RelayStub.register { _ in
            (401, Self.json(["error": "clock"]), ["Piru-Server-Time": String(Self.unixNow() + 900)])
        }
        let transport = try transport(identity(), base: base)
        await #expect(throws: SyncRelayError.refused(status: 401)) { try await transport.deleteMailbox() }
        #expect(RelayStub.requests(for: base).count == 2)
    }

    @Test
    func `A plain 401 is not retried and leaves the offset alone`() async throws {
        let base = RelayStub.register { _ in
            (401, Self.json(["error": "unauthorized"]), ["Piru-Server-Time": String(Self.unixNow() + 900)])
        }
        let transport = try transport(identity(), base: base)
        await #expect(throws: SyncRelayError.refused(status: 401)) { try await transport.deleteMailbox() }
        #expect(RelayStub.requests(for: base).count == 1)
        #expect((transport.clockOffset?.seconds ?? -1) == 0)
    }

    @Test
    func `An offset past a day is clamped to one`() throws {
        let offset = SyncRelayClockOffset()
        #expect(offset.learn(server: 1_000_000 + 3 * 86400, local: 1_000_000) == 86400)
        #expect(offset.learn(server: 1_000_000 - 3 * 86400, local: 1_000_000) == -86400)
        #expect(offset.seconds == -86400)
        // A relay other than Piru's moves this device's signed time by ten minutes at most.
        let own = SyncRelayClockOffset(maxMagnitude: SyncRelayClockOffset.ownMagnitude)
        #expect(own.learn(server: 1_000_000 + 86400, local: 1_000_000) == 600)
        #expect(own.learn(server: 1_000_000 - 86400, local: 1_000_000) == -600)
        // A time no clock shows moves it no further, whatever the arithmetic would say.
        #expect(own.learn(server: .min, local: 1_000_000) == -600)
        #expect(own.learn(server: .max, local: -1_000_000) == 600)
        // Each relay keeps its own, so one relay's time never dates requests to another.
        let first = try #require(RelayHost(canonicalizing: "relay-\(UUID().uuidString.lowercased()).test"))
        let second = try #require(RelayHost(canonicalizing: "relay-\(UUID().uuidString.lowercased()).test"))
        SyncRelayClockOffset.kept(for: first).learn(server: 1_000_300, local: 1_000_000)
        #expect(SyncRelayClockOffset.kept(for: first).seconds == 300)
        #expect(SyncRelayClockOffset.kept(for: second).seconds == 0)
        #expect(SyncRelayClockOffset.kept(for: first).maxMagnitude == SyncRelayClockOffset.ownMagnitude)
        #expect(SyncRelayClockOffset.kept(for: .piru).maxMagnitude == SyncRelayClockOffset.piruMagnitude)
        SyncRelayClockOffset.forget(first)
        #expect(SyncRelayClockOffset.kept(for: first).seconds == 0)
    }

    // MARK: Long-poll refusals

    @Test
    func `A 503 to an inbox long-poll is waited out for its Retry-After, then asked again`() async throws {
        let relay = FakeRelay()
        relay.refusePolls(1, retryAfter: 1)
        let transport = try transport(identity(), base: relay.base, maxDelay: .seconds(2))
        let start = ContinuousClock.now
        #expect(try await transport.inbox(after: nil, wait: 5).isEmpty)
        #expect(ContinuousClock.now - start >= .seconds(1))
        #expect(RelayStub.requests(for: relay.base).count == 2)
    }

    @Test
    func `A 503 to a join-slot poll waits its Retry-After and answers no messages`() async throws {
        let relay = FakeRelay()
        relay.refusePolls(1, retryAfter: 1)
        let join = try SyncRelayJoin(relay: transport(identity(), base: relay.base))
        let start = ContinuousClock.now
        #expect(try await join.messages(in: SyncJoinCode.random().slot, after: 0, wait: 5).isEmpty)
        #expect(ContinuousClock.now - start >= .seconds(1))
        #expect(RelayStub.requests(for: relay.base).count == 1)
    }

    @Test
    func `The listener never waits less than the relay's Retry-After`() {
        let busy = SyncRelayError.unavailable(status: 503, retryAfter: .seconds(5))
        #expect(SyncRelayTransport.listenerBackoff(failures: 1, after: busy) == .seconds(5))
        #expect(SyncRelayTransport.listenerBackoff(failures: 1, after: SyncRelayError.network(code: -1001)) == .seconds(2))
        #expect(SyncRelayTransport.listenerBackoff(failures: 9, after: busy) == .seconds(60))
        let full = SyncRelayError.unavailable(status: 503, retryAfter: .seconds(300))
        #expect(SyncRelayTransport.listenerBackoff(failures: 1, after: full) == .seconds(300))
    }
}
