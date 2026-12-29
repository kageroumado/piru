import Foundation
import Testing
@testable import Piru

@Suite("Sync push: token registration and waking")
struct SyncPushTests {
    private nonisolated func transport(relay: FakeRelay) throws -> SyncRelayTransport {
        let me = try SyncIdentity.load(from: InMemorySecretStorage())
        var transport = SyncRelayTransport(base: relay.base, identity: me, membership: SyncMembership(owner: UUID()))
        transport.session = RelayStub.session()
        transport.retry = .init(attempts: 1, delay: .milliseconds(1), maxDelay: .milliseconds(5))
        transport.held = SyncRelayHeldItems()
        transport.clockOffset = SyncRelayClockOffset()
        return transport
    }

    private nonisolated static let tokenBytes = Data((0 ..< 32).map { UInt8($0 * 7 & 0xFF) })

    // MARK: Registration

    @Test
    func `An APNs token goes to the relay as lowercase hex`() {
        let token = SyncPushRegistration.Token.apns(Data([0x0A, 0xFF, 0x00, 0xB1]), sandbox: true)
        #expect(token.value == "0aff00b1")
        #expect(token.platform == .apns)
        #expect(token.sandbox)
    }

    @Test @DatabaseActor
    func `The relay accepts the token, which is sent once per launch`() async throws {
        let relay = FakeRelay()
        let transport = try transport(relay: relay)
        let registration = SyncPushRegistration()

        #expect(try await registration.register(over: transport) == false, "nothing to send before the system issues a token")
        registration.tokenArrived(.apns(Self.tokenBytes, sandbox: true))
        #expect(try await registration.register(over: transport))
        #expect(try await registration.register(over: transport) == false)
        registration.tokenArrived(.apns(Self.tokenBytes, sandbox: true))
        #expect(try await registration.register(over: transport) == false, "the same token again is not resent")

        #expect(relay.pushRegistrations == 1)
        let held = try #require(relay.pushToken(of: transport.mailbox))
        #expect(held == FakeRelay.PushToken(platform: "apns", token: SyncPushRegistration.Token.apns(Self.tokenBytes, sandbox: true).value, sandbox: true))
    }

    @Test @DatabaseActor
    func `A new token is sent at once, and a new launch sends the same token once more`() async throws {
        let relay = FakeRelay()
        let transport = try transport(relay: relay)
        let registration = SyncPushRegistration()
        registration.tokenArrived(.apns(Self.tokenBytes, sandbox: false))
        try await registration.register(over: transport)

        var changed = Self.tokenBytes
        changed[0] ^= 0xFF
        registration.tokenArrived(.apns(changed, sandbox: false))
        #expect(try await registration.register(over: transport))
        #expect(relay.pushToken(of: transport.mailbox)?.token == SyncPushRegistration.Token.apns(changed, sandbox: false).value)

        let nextLaunch = SyncPushRegistration()
        nextLaunch.tokenArrived(.apns(changed, sandbox: false))
        #expect(try await nextLaunch.register(over: transport))
        #expect(try await nextLaunch.register(over: transport) == false)
        #expect(relay.pushRegistrations == 3)
    }

    @Test @DatabaseActor
    func `Turning sync off clears the token, and turning it on again resends it`() async throws {
        let relay = FakeRelay()
        let transport = try transport(relay: relay)
        let registration = SyncPushRegistration()
        registration.tokenArrived(.apns(Self.tokenBytes, sandbox: true))
        try await registration.register(over: transport)

        // Off: the mailbox goes, its token with it.
        try await transport.deleteMailbox()
        registration.forget()
        #expect(relay.pushToken(of: transport.mailbox) == nil)

        #expect(try await registration.register(over: transport))
        #expect(relay.pushToken(of: transport.mailbox) != nil)

        // Reset: the old mailbox's token is deleted.
        try await registration.unregister(over: transport)
        #expect(relay.pushToken(of: transport.mailbox) == nil)
        #expect(try await registration.register(over: transport), "after unregistering, the next mailbox gets it again")
    }

    @Test
    func `The fake relay refuses a push body the contract refuses`() async throws {
        let relay = FakeRelay()
        let transport = try transport(relay: relay)
        await #expect(throws: SyncRelayError.refused(status: 400)) {
            try await transport.registerPush(token: "not hex at all, sorry", platform: .apns, sandbox: true)
        }
        await #expect(throws: SyncRelayError.refused(status: 400)) {
            try await transport.request("PUT", "/v1/push", body: Data(#"{"platform":"apns","token":"00112233445566778899"}"#.utf8))
        }
        #expect(relay.pushRegistrations == 0)
    }

    // MARK: Waking

    /// Rounds of a pass run through ``SyncPasses``, and a push as the coordinator makes it. A
    /// round lasts until ``open`` is set, so a test decides when it ends.
    @DatabaseActor
    private final class Rounds {
        let passes = SyncPasses()
        var asked = 0
        var started = 0
        var running = 0
        var mostAtOnce = 0
        var open: Bool

        init(open: Bool = true) {
            self.open = open
        }

        func pass() async {
            asked += 1
            await passes.run { await self.round() }
        }

        /// A push: one pass, then wait until none runs.
        func push() async {
            await pass()
            await passes.waitUntilIdle()
        }

        private func round() async {
            started += 1
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            while !open {
                try? await Task.sleep(for: .milliseconds(1))
            }
            running -= 1
        }
    }

    /// Waits until `condition` holds, for at most `limit`; answers whether it held.
    @DatabaseActor
    private func eventually(within limit: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return true
    }

    @Test @DatabaseActor
    func `A push runs one pass and waits for it`() async {
        let rounds = Rounds()
        await rounds.push()
        #expect(rounds.started == 1)
        #expect(!rounds.passes.isRunning)
    }

    @Test @DatabaseActor
    func `A push during a pass joins it, and pushes never run passes side by side`() async {
        let rounds = Rounds(open: false)
        let running = Task { @DatabaseActor in await rounds.pass() }
        let began = await eventually { rounds.running == 1 }
        #expect(began)

        async let first: Void = rounds.push()
        async let second: Void = rounds.push()
        let joined = await eventually { rounds.asked == 3 }
        #expect(joined, "both pushes asked while the first pass ran")
        rounds.open = true
        _ = await (first, second)
        await running.value

        #expect(rounds.mostAtOnce == 1)
        #expect(rounds.started == 2, "the running pass went round once more for both pushes")
        #expect(!rounds.passes.isRunning)
    }

    @Test @DatabaseActor
    func `Cancelling the caller that started a pass cancels the pass`() async {
        let passes = SyncPasses()
        let (entered, enter) = AsyncStream<Void>.makeStream()
        let starter = Task { @DatabaseActor in
            await passes.run {
                enter.yield()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        for await _ in entered {
            break
        }
        starter.cancel()
        await starter.value
        #expect(!passes.isRunning)
    }

    @Test
    func `A wake past its limit answers nil and lets the work finish`() async {
        let finished = await SyncWake.within(.seconds(10)) { true }
        #expect(finished == true)

        let (released, release) = AsyncStream<Void>.makeStream()
        let late = await SyncWake.within(.milliseconds(20)) {
            for await _ in released {}
            return true
        }
        #expect(late == nil)
        release.finish()
    }

    // MARK: APNs environment

    @Test
    func `The APNs environment is read from the profile's plist`() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict>\
        <key>aps-environment</key><string>development</string></dict></dict></plist>
        """
        let profile = Data([0x30, 0x82, 0x01]) + Data(plist.utf8) + Data([0xA0, 0x00])
        #expect(PushEnvironment.environment(inProfile: profile) == "development")
        #expect(PushEnvironment.environment(inProfile: Data([1, 2, 3])) == nil)
    }
}
