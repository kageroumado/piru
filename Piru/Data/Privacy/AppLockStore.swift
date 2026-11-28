import Foundation
import Observation
import os

/// App Lock: whether Piru is locked, what opens it, and when it locks again.
///
/// The lock screen draws over the journal without replacing it
/// (``PrivacyShield``), so locking never rebuilds the tree underneath.
///
/// - Face ID, then the Piru passcode. The device passcode never opens Piru.
/// - A cold launch always locks. After that Piru locks ``lockDelay`` after
///   moving to the background.
/// - Five wrong codes start a delay that grows (1, 5, 15, 60 minutes). Nothing
///   is ever wiped.
@Observable
@MainActor
final class AppLockStore {
    static let shared = AppLockStore()

    enum LockDelay: Int, CaseIterable, Identifiable, Sendable {
        case immediately = 0
        case oneMinute = 60
        case fifteenMinutes = 900

        var id: Int {
            rawValue
        }
    }

    enum Attempt: Equatable, Sendable {
        case accepted
        case wrong
        /// Too many wrong codes: nothing is checked until `until`.
        case delayed(until: Date)
    }

    /// Wrong codes allowed before the first delay.
    static let freeAttempts = 4
    /// The delay after the 5th, 6th, 7th and every later wrong code.
    static let delays: [TimeInterval] = [60, 300, 900, 3_600]

    private static let usesBiometricsKey = "privacy.appLock.usesBiometrics"
    private static let lockDelayKey = "privacy.appLock.lockDelay"
    private static let failedAttemptsKey = "privacy.appLock.failedAttempts"
    private static let delayStartKey = "privacy.appLock.delayStart"

    /// Seconds since boot, counting sleep. Setting the date in Settings
    /// leaves it alone, so neither a wrong-code delay nor Lock After can be
    /// skipped that way; a restart begins it again from zero.
    nonisolated static func secondsSinceBoot() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }

    // MARK: - State

    /// App Lock is on.
    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    /// The lock screen starts Face ID by itself. Set by a lock on Piru's own
    /// clock and by a cold launch; Lock Now leaves Face ID to a tap, which
    /// gives the keypad to someone who came to type a passcode.
    private(set) var startsBiometrics = true
    /// Wrong codes are refused until this time.
    private(set) var retryAfter: Date?
    /// The sensor Piru can be opened with now.
    private(set) var biometry: BiometryKind?
    private(set) var usesBiometrics: Bool
    private(set) var lockDelay: LockDelay
    /// A biometric prompt is up.
    private(set) var isAuthenticating = false

    /// Runs before the lock screen lifts: `lens` is the journal the code that
    /// was typed opens, `nil` when biometrics opened whichever one is showing.
    @ObservationIgnored var opening: @MainActor (JournalLens?) async -> Void = { _ in }
    /// Runs as Piru locks.
    @ObservationIgnored var locking: @MainActor () -> Void = {}
    /// Runs after App Lock was turned on or off.
    @ObservationIgnored var enabledChanged: @MainActor () -> Void = {}
    /// Runs once the lock screen has lifted.
    @ObservationIgnored var unlocked: @MainActor () -> Void = {}

    @ObservationIgnored private let vault: PasscodeVault
    @ObservationIgnored private let biometrics: @Sendable (JournalLens) -> (any BiometricUnlocking)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let uptime: () -> TimeInterval
    /// A code is answered no sooner than this, so opening the journal that is
    /// showing and switching to the other one look alike.
    @ObservationIgnored private let answerDuration: Duration
    @ObservationIgnored private var backgroundedAt: TimeInterval?

    init(
        vault: PasscodeVault = .shared,
        biometrics: @escaping @Sendable (JournalLens) -> (any BiometricUnlocking)? = AppLockStore.keychainBiometrics,
        defaults: UserDefaults = PrivacySettings.defaults,
        now: @escaping () -> Date = Date.init,
        uptime: @escaping () -> TimeInterval = AppLockStore.secondsSinceBoot,
        answerDuration: Duration = .milliseconds(450),
    ) {
        self.answerDuration = answerDuration
        self.vault = vault
        self.biometrics = biometrics
        self.defaults = defaults
        self.now = now
        self.uptime = uptime
        let enabled = PrivacySettings.appLockEnabled(defaults: defaults)
        isEnabled = enabled
        isLocked = enabled
        usesBiometrics = Self.readUsesBiometrics(defaults)
        lockDelay = Self.readLockDelay(defaults)
        biometry = biometrics(PrivacySettings.lens(defaults: defaults))?.available()
        retryAfter = currentDelayEnd()
    }

    /// The Keychain-held key for each journal. Two keys, so a face added with
    /// the device passcode and the decoy passcode never opens the real journal.
    nonisolated static func keychainBiometrics(_ lens: JournalLens) -> (any BiometricUnlocking)? {
        #if canImport(LocalAuthentication)
            KeychainBiometricUnlock(
                service: "\(AppIdentity.bundleID).applock",
                account: lens == .real ? "biometric.v1" : "biometric.v1.\(lens.rawValue)",
            )
        #else
            nil
        #endif
    }

    private var lens: JournalLens {
        PrivacySettings.lens(defaults: defaults)
    }

    private var biometricKey: (any BiometricUnlocking)? {
        biometrics(lens)
    }

    /// Face ID can be offered on the lock screen now.
    var offersBiometrics: Bool {
        usesBiometrics && biometry != nil
    }

    // MARK: - Launch

    /// Bring the mirror in the defaults in line with the Keychain.
    ///
    /// - The passcode item is gone though App Lock reads as on (a restore onto
    ///   another device, which the item never follows): App Lock is off.
    /// - The item is there though App Lock reads as off (Piru was deleted and
    ///   installed again; Keychain items outlive the app): the item goes.
    /// - The device is locked, so the item cannot be read: nothing changes.
    func reconcile() async {
        switch await vault.presence() {
        case .present where !isEnabled:
            try? await vault.remove()
            forgetBiometricKeys()
        case .absent where isEnabled:
            Logger.privacy.notice("App Lock passcode is gone from the Keychain; App Lock is off")
            turnedOff()
        default:
            break
        }
    }

    // MARK: - Locking

    /// Lock now. `manual` is the Lock Now row.
    func lock(manual: Bool) {
        guard isEnabled, !isLocked else { return }
        isLocked = true
        startsBiometrics = !manual
        locking()
    }

    /// The app moved to the background: the Lock After clock starts.
    func movedToBackground() {
        guard isEnabled else { return }
        backgroundedAt = uptime()
        if lockDelay == .immediately {
            lock(manual: false)
        }
    }

    /// The app is coming back: lock if it was away for Lock After or longer.
    func returningToForeground() {
        guard let backgroundedAt else { return }
        self.backgroundedAt = nil
        let away = uptime() - backgroundedAt
        if away < 0 || away >= TimeInterval(lockDelay.rawValue) {
            lock(manual: false)
        }
        refreshBiometry()
    }

    // MARK: - Opening

    /// Check a code typed at the lock screen and open the journal it names.
    @discardableResult
    func submit(_ code: String) async -> Attempt {
        let started = ContinuousClock.now
        let attempt = await check(code) { match in
            await self.opening(match == .decoy ? .decoy : .real)
            if match == .passcode { self.renewBiometricKey() }
        }
        try? await Task.sleep(until: started + answerDuration)
        if attempt == .accepted {
            lift()
        }
        return attempt
    }

    /// Check a code typed in Settings, to change or remove the passcode.
    /// Accepts the passcode of the journal that is showing.
    func confirm(_ code: String) async -> Attempt {
        let showing: PasscodeVault.Match = lens == .real ? .passcode : .decoy
        return await check(code, accepting: [showing]) { _ in }
    }

    private func check(
        _ code: String,
        accepting accepted: Set<PasscodeVault.Match> = [.passcode, .decoy],
        then open: (PasscodeVault.Match) async -> Void,
    ) async -> Attempt {
        if let until = currentDelayEnd() {
            retryAfter = until
            return .delayed(until: until)
        }
        retryAfter = nil
        let match = await vault.match(code)
        guard accepted.contains(match) else {
            return registerFailure()
        }
        clearFailures()
        await open(match)
        return .accepted
    }

    /// Open with Face ID, Touch ID or Optic ID: whichever journal is showing.
    func unlockWithBiometrics() async {
        guard isLocked, offersBiometrics, !isAuthenticating, let key = biometricKey else { return }
        isAuthenticating = true
        startsBiometrics = false
        defer { isAuthenticating = false }
        switch await key.authenticate(reason: String(localized: "Open Piru")) {
        case .unlocked:
            await opening(nil)
            lift()
        case .invalidated:
            // The enrolled faces or fingers changed: the passcode is needed,
            // and the key is made again after it.
            biometry = nil
        case .declined:
            break
        }
    }

    private func lift() {
        isLocked = false
        startsBiometrics = true
        unlocked()
    }

    // MARK: - Wrong codes

    private func registerFailure() -> Attempt {
        let failures = defaults.integer(forKey: Self.failedAttemptsKey) + 1
        defaults.set(failures, forKey: Self.failedAttemptsKey)
        guard failures > Self.freeAttempts else { return .wrong }
        defaults.set(uptime(), forKey: Self.delayStartKey)
        let until = currentDelayEnd() ?? now()
        retryAfter = until
        return .delayed(until: until)
    }

    private func clearFailures() {
        defaults.removeObject(forKey: Self.failedAttemptsKey)
        defaults.removeObject(forKey: Self.delayStartKey)
        retryAfter = nil
    }

    /// When the running delay ends, or `nil` when codes are being checked.
    ///
    /// The delay is measured in seconds since boot, which the date in
    /// Settings does not move. After a restart that clock starts over, and
    /// so does the delay.
    private func currentDelayEnd() -> Date? {
        let failures = defaults.integer(forKey: Self.failedAttemptsKey)
        guard failures > Self.freeAttempts, defaults.object(forKey: Self.delayStartKey) != nil else { return nil }
        let length = Self.delays[min(failures - Self.freeAttempts - 1, Self.delays.count - 1)]
        var start = defaults.double(forKey: Self.delayStartKey)
        if uptime() < start {
            start = uptime()
            defaults.set(start, forKey: Self.delayStartKey)
        }
        let remaining = length - (uptime() - start)
        return remaining > 0 ? now().addingTimeInterval(remaining) : nil
    }

    /// Drop a delay that has run out, so the keypad comes back.
    func refreshDelay() {
        retryAfter = currentDelayEnd()
    }

    // MARK: - Settings

    /// Turn App Lock on with a first passcode. Piru stays open.
    func enable(passcode: String) async throws {
        try await vault.setPasscode(passcode)
        PrivacySettings.setAppLockEnabled(true, defaults: defaults)
        isEnabled = true
        clearFailures()
        refreshBiometry()
        setUsesBiometrics(biometry != nil)
        enabledChanged()
    }

    /// Turn App Lock off and forget both codes.
    func disable() async throws {
        try await vault.remove()
        turnedOff()
    }

    func changePasscode(to passcode: String) async throws {
        try await vault.setPasscode(passcode)
        clearFailures()
    }

    func setUsesBiometrics(_ uses: Bool) {
        var uses = uses
        if uses {
            do {
                try biometricKey?.enroll()
            } catch {
                Logger.privacy.error("Biometric key could not be made: \(error.localizedDescription, privacy: .public)")
                uses = false
            }
        } else {
            biometricKey?.unenroll()
        }
        usesBiometrics = uses
        defaults.set(uses, forKey: PrivacySettings.key(Self.usesBiometricsKey, defaults: defaults))
    }

    func setLockDelay(_ delay: LockDelay) {
        lockDelay = delay
        defaults.set(delay.rawValue, forKey: PrivacySettings.key(Self.lockDelayKey, defaults: defaults))
    }

    /// Read the choices kept per journal again, after the journal changed.
    func journalChanged() {
        usesBiometrics = Self.readUsesBiometrics(defaults)
        lockDelay = Self.readLockDelay(defaults)
        refreshBiometry()
    }

    private func refreshBiometry() {
        biometry = biometricKey?.available()
    }

    /// The passcode was just typed, so whoever holds the phone is its owner:
    /// make the biometric key again for the faces or fingers enrolled now.
    private func renewBiometricKey() {
        refreshBiometry()
        guard usesBiometrics, biometry != nil else { return }
        try? biometricKey?.enroll()
    }

    private func turnedOff() {
        PrivacySettings.setAppLockEnabled(false, defaults: defaults)
        forgetBiometricKeys()
        isEnabled = false
        clearFailures()
        if isLocked { lift() }
        enabledChanged()
    }

    private func forgetBiometricKeys() {
        for lens in [JournalLens.real, .decoy] {
            biometrics(lens)?.unenroll()
        }
    }

    private static func readUsesBiometrics(_ defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: PrivacySettings.key(usesBiometricsKey, defaults: defaults))
    }

    private static func readLockDelay(_ defaults: UserDefaults) -> LockDelay {
        LockDelay(rawValue: defaults.integer(forKey: PrivacySettings.key(lockDelayKey, defaults: defaults))) ?? .immediately
    }
}
