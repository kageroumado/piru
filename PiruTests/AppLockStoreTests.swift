import Foundation
import Synchronization
import Testing
@testable import Piru

/// A sensor whose answer the test sets.
final class FakeBiometrics: BiometricUnlocking {
    struct State {
        var kind: BiometryKind? = .faceID
        var outcome: BiometricOutcome = .unlocked
        var enrolled = false
        var prompts = 0
    }

    let state = Mutex(State())

    func available() -> BiometryKind? {
        state.withLock { $0.kind }
    }

    func enroll() throws {
        state.withLock { $0.enrolled = true }
    }

    func unenroll() {
        state.withLock { $0.enrolled = false }
    }

    func authenticate(reason _: String) async -> BiometricOutcome {
        state.withLock { state in
            state.prompts += 1
            return state.enrolled ? state.outcome : .invalidated
        }
    }
}

/// An App Lock over scratch defaults, an in-memory vault and a clock the test
/// moves.
@MainActor
final class AppLockFixture {
    let defaults: UserDefaults
    let storage = InMemorySecretStorage()
    let vault: PasscodeVault
    let biometrics = [JournalLens.real: FakeBiometrics(), .decoy: FakeBiometrics()]
    /// The wall clock, which someone holding the phone can set.
    var clock = Date(timeIntervalSinceReferenceDate: 800_000_000)
    /// Seconds since boot, which they cannot.
    var uptime: TimeInterval = 5_000

    /// Let `seconds` pass on both clocks.
    func wait(_ seconds: TimeInterval) {
        clock += seconds
        uptime += seconds
    }

    let suiteName = "piru.tests.app-lock.\(UUID().uuidString)"

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        vault = PasscodeVault(storage: storage, rounds: 1_000)
        // The choices kept on this device alone, in a container of the test's own.
        DeviceOnlyDefaults.pair(
            defaults, in: FileManager.default.temporaryDirectory.appendingPathComponent("app-lock-\(UUID().uuidString)"),
        )
    }

    /// A store over this fixture's state, as a launch would make it.
    func launch() -> AppLockStore {
        let biometrics = biometrics
        return AppLockStore(
            vault: vault, biometrics: { biometrics[$0] }, defaults: defaults, now: { [unowned self] in clock },
            uptime: { [unowned self] in uptime }, answerDuration: .zero,
        )
    }
}

@Suite("Privacy — App Lock")
@MainActor
struct AppLockStoreTests {
    @Test
    func `Off until a passcode is set, and a cold launch then always locks`() async throws {
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        #expect(!lock.isEnabled)
        #expect(!lock.isLocked)
        lock.lock(manual: true)
        #expect(!lock.isLocked)

        try await lock.enable(passcode: "111111")
        #expect(lock.isEnabled)
        #expect(!lock.isLocked)

        let relaunched = fixture.launch()
        #expect(relaunched.isLocked)
        #expect(relaunched.startsBiometrics)
    }

    @Test
    func `A launch before the first unlock comes up locked once the choices can be read`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")

        // Before the first unlock the preferences answer as if nothing were set.
        let stored = try #require(fixture.defaults.persistentDomain(forName: fixture.suiteName))
        fixture.defaults.removePersistentDomain(forName: fixture.suiteName)
        let lock = fixture.launch()
        #expect(!lock.isEnabled)
        #expect(!lock.isLocked)

        // The unlock: the files can be read, and the store reads them again.
        fixture.defaults.setPersistentDomain(stored, forName: fixture.suiteName)
        lock.reloadAfterLockedLaunch()
        #expect(lock.isEnabled)
        #expect(lock.isLocked)
        #expect(await lock.submit("111111") == .accepted)
        #expect(!lock.isLocked)
    }

    @Test
    func `A code that is still being checked when Piru leaves opens nothing`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        let biometrics = fixture.biometrics
        let lock = AppLockStore(
            vault: fixture.vault, biometrics: { biometrics[$0] }, defaults: fixture.defaults,
            now: { fixture.clock }, uptime: { fixture.uptime }, answerDuration: .milliseconds(400),
        )
        #expect(lock.isLocked)

        // The right code, and Piru leaves the screen before the answer.
        let answer = Task { await lock.submit("111111") }
        try await Task.sleep(for: .milliseconds(100))
        lock.movedToBackground()
        #expect(await answer.value == .accepted)
        #expect(lock.isLocked, "whoever comes back finds Piru locked")

        // Typed again with Piru on screen, it opens.
        lock.returningToForeground()
        #expect(await lock.submit("111111") == .accepted)
        #expect(!lock.isLocked)
    }

    @Test
    func `The passcode opens Piru and a wrong one does not`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        let lock = fixture.launch()
        #expect(await lock.submit("222222") == .wrong)
        #expect(lock.isLocked)
        #expect(await lock.submit("111111") == .accepted)
        #expect(!lock.isLocked)
    }

    @Test
    func `Lock After counts from the move to the background`() async throws {
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        try await lock.enable(passcode: "111111")

        // Immediately: locked the moment the app is in the background.
        lock.movedToBackground()
        #expect(lock.isLocked)
        #expect(await lock.submit("111111") == .accepted)

        lock.setLockDelay(.oneMinute)
        lock.movedToBackground()
        #expect(!lock.isLocked)
        fixture.wait(59)
        lock.returningToForeground()
        #expect(!lock.isLocked)

        lock.movedToBackground()
        fixture.wait(60)
        lock.returningToForeground()
        #expect(lock.isLocked)
        #expect(lock.startsBiometrics)
    }

    @Test
    func `Setting the date forward while away does not lock sooner or skip the lock`() async throws {
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        try await lock.enable(passcode: "111111")
        lock.setLockDelay(.fifteenMinutes)
        lock.movedToBackground()
        fixture.clock += 86_400
        fixture.uptime += 30
        lock.returningToForeground()
        #expect(!lock.isLocked)

        lock.movedToBackground()
        fixture.clock -= 86_400
        fixture.uptime += 900
        lock.returningToForeground()
        #expect(lock.isLocked)
    }

    @Test
    func `Lock Now leaves Face ID to a tap`() async throws {
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        try await lock.enable(passcode: "111111")
        lock.lock(manual: true)
        #expect(lock.isLocked)
        #expect(!lock.startsBiometrics)
        #expect(lock.offersBiometrics)
        await lock.unlockWithBiometrics()
        #expect(!lock.isLocked)
    }

    @Test
    func `The fifth wrong code starts a delay that grows, and the passcode clears it`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        let lock = fixture.launch()
        for _ in 0 ..< 4 {
            #expect(await lock.submit("000000") == .wrong)
        }
        let first = fixture.clock.addingTimeInterval(60)
        #expect(await lock.submit("000000") == .delayed(until: first))
        #expect(lock.retryAfter == first)
        // The right code is refused too while the delay runs.
        #expect(await lock.submit("111111") == .delayed(until: first))
        #expect(lock.isLocked)

        // The delay outlives the process.
        #expect(fixture.launch().retryAfter == first)

        fixture.wait(61)
        lock.refreshDelay()
        #expect(lock.retryAfter == nil)
        #expect(await lock.submit("000000") == .delayed(until: fixture.clock.addingTimeInterval(300)))
        fixture.wait(301)
        #expect(await lock.submit("000000") == .delayed(until: fixture.clock.addingTimeInterval(900)))
        fixture.wait(901)
        #expect(await lock.submit("000000") == .delayed(until: fixture.clock.addingTimeInterval(3_600)))
        fixture.wait(3_601)
        #expect(await lock.submit("000000") == .delayed(until: fixture.clock.addingTimeInterval(3_600)))

        fixture.wait(3_601)
        #expect(await lock.submit("111111") == .accepted)
        #expect(lock.retryAfter == nil)
        lock.lock(manual: true)
        #expect(await lock.submit("000000") == .wrong)
    }

    @Test
    func `Setting the date forward does not end a delay, and a restart begins it again`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        let lock = fixture.launch()
        for _ in 0 ..< 5 {
            await lock.submit("000000")
        }
        fixture.clock += 86_400
        #expect(await lock.submit("111111") == .delayed(until: fixture.clock.addingTimeInterval(60)))

        // After a restart the boot clock reads less than when the delay began.
        fixture.uptime = 12
        #expect(await fixture.launch().submit("111111") == .delayed(until: fixture.clock.addingTimeInterval(60)))
        fixture.wait(61)
        #expect(await lock.submit("111111") == .accepted)
    }

    @Test
    func `Changed biometrics need the passcode, which makes the key again`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        let sensor = try #require(fixture.biometrics[.real])
        #expect(sensor.state.withLock { $0.enrolled })

        // A face was added with the device passcode: the key is gone.
        sensor.unenroll()
        let lock = fixture.launch()
        await lock.unlockWithBiometrics()
        #expect(lock.isLocked)
        #expect(!lock.offersBiometrics)

        #expect(await lock.submit("111111") == .accepted)
        #expect(sensor.state.withLock { $0.enrolled })
        lock.lock(manual: true)
        await lock.unlockWithBiometrics()
        #expect(!lock.isLocked)
    }

    @Test
    func `A declined Face ID leaves Piru locked`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        try #require(fixture.biometrics[.real]).state.withLock { $0.outcome = .declined }
        let lock = fixture.launch()
        await lock.unlockWithBiometrics()
        #expect(lock.isLocked)
        #expect(!lock.startsBiometrics)
        #expect(lock.offersBiometrics)
    }

    @Test
    func `Turning App Lock off forgets the codes and unlocks`() async throws {
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        try await lock.enable(passcode: "111111")
        #expect(await lock.confirm("222222") == .wrong)
        #expect(await lock.confirm("111111") == .accepted)
        try await lock.disable()
        #expect(!lock.isEnabled)
        #expect(fixture.storage.stored == nil)
        #expect(!fixture.launch().isLocked)
        #expect(try #require(fixture.biometrics[.real]).state.withLock { !$0.enrolled })
    }

    @Test
    func `Turned on again, App Lock tells the decoy journal its passcode went with the last one`() async throws {
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        try await lock.enable(passcode: "111111")
        try await fixture.vault.setDecoyPasscode("000000")
        try await lock.disable()

        var decoyPasscode: [Bool] = []
        lock.decoyPasscodeChanged = { decoyPasscode.append($0) }
        try await lock.enable(passcode: "222222")
        #expect(decoyPasscode == [false])
        #expect(await fixture.vault.match("000000") == .none)
    }

    @Test
    func `A passcode item that outlived the app is removed`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.vault.setPasscode("111111")
        let lock = fixture.launch()
        #expect(!lock.isEnabled)
        await lock.reconcile()
        #expect(fixture.storage.stored == nil)
    }

    @Test
    func `A passcode item found while the decoy journal shows turns App Lock back on`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.vault.setPasscode("111111")
        PrivacySettings.setLens(.decoy, defaults: fixture.defaults)
        let lock = fixture.launch()
        #expect(!lock.isEnabled)
        await lock.reconcile()
        #expect(lock.isEnabled)
        #expect(await fixture.vault.match("111111") == .passcode)
    }

    @Test
    func `A restore without the passcode item opens with App Lock off`() async throws {
        let fixture = try AppLockFixture()
        PrivacySettings.setAppLockEnabled(true, defaults: fixture.defaults)
        let lock = fixture.launch()
        #expect(lock.isLocked)
        await lock.reconcile()
        #expect(!lock.isEnabled)
        #expect(!lock.isLocked)
    }

    @Test
    func `A Keychain that cannot be read keeps App Lock on`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        fixture.storage.setDeviceLocked(true)
        let lock = fixture.launch()
        await lock.reconcile()
        #expect(lock.isEnabled)
        #expect(lock.isLocked)
    }

    @Test
    func `Past Lock After in the background, Piru is locked before it comes back`() async throws {
        let fixture = try AppLockFixture()
        let lock = fixture.launch()
        try await lock.enable(passcode: "111111")
        lock.setLockDelay(.oneMinute)
        lock.movedToBackground()

        fixture.wait(30)
        #expect(!lock.lockIfDue())
        #expect(!lock.isLocked)

        // A shortcut runs in the background with the time up: the lock is
        // due, and asking takes it.
        fixture.wait(31)
        #expect(lock.lockIfDue())
        #expect(lock.isLocked)
        lock.returningToForeground()
        #expect(lock.isLocked)
    }

    @Test
    func `Hide Details follows App Lock until chosen`() throws {
        let fixture = try AppLockFixture()
        #expect(!PrivacySettings.hidesDetails(defaults: fixture.defaults))
        PrivacySettings.setAppLockEnabled(true, defaults: fixture.defaults)
        #expect(PrivacySettings.hidesDetails(defaults: fixture.defaults))
        PrivacySettings.setHidesDetails(false, defaults: fixture.defaults)
        #expect(!PrivacySettings.hidesDetails(defaults: fixture.defaults))
        #expect(PrivacySettings.blursAppSwitcher(defaults: fixture.defaults))
    }
}
