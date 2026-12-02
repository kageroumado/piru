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
    private static let lastFailureKey = "privacy.appLock.lastFailure"
    /// How long a wrong code counts toward the next delay, in running time.
    static let failureLifetime: TimeInterval = 86_400
    /// App Lock reads as off while the decoy journal shows. Set from the
    /// decoy's own Privacy page; the real passcode is untouched by it.
    private static let suspendedKey = "privacy.appLock.suspended"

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
    /// The decoy passcode was set or removed from the decoy's own Privacy
    /// page, or App Lock started over without one.
    @ObservationIgnored var decoyPasscodeChanged: @MainActor (_ isSet: Bool) -> Void = { _ in }

    enum Event {
        /// Piru locked.
        case locked
        /// The lock screen lifted.
        case unlocked
        /// App Lock was turned on or off.
        case enabledChanged
    }

    @ObservationIgnored private var listeners: [@MainActor (Event) -> Void] = []
    /// The last link or shortcut that asked to open something while Piru was
    /// locked, run as the lock screen lifts.
    @ObservationIgnored private var heldOpening: (@MainActor () -> Void)?

    /// Hear about every lock, unlock and on/off change from now on.
    func listen(_ listener: @escaping @MainActor (Event) -> Void) {
        listeners.append(listener)
    }

    private func announce(_ event: Event) {
        for listener in listeners {
            listener(event)
        }
    }

    @ObservationIgnored private let vault: PasscodeVault
    @ObservationIgnored private let biometrics: @Sendable (JournalLens) -> (any BiometricUnlocking)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let uptime: () -> TimeInterval
    /// A code is answered no sooner than this, so opening the journal that is
    /// showing and switching to the other one look alike.
    @ObservationIgnored private let answerDuration: Duration
    @ObservationIgnored private var backgroundedAt: TimeInterval?
    /// Moves each time Piru leaves the screen. A code or a face checked while
    /// Piru left opens nothing: switching journals can take a moment, and the
    /// person who typed the code and left is not the one who comes back.
    @ObservationIgnored private var departures = 0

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
        let enabled = Self.readEnabled(defaults)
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

    /// Read every choice again and start locked: what ``init`` read came from
    /// files that could not be read yet (``PrivacyEffects/reloadAfterLockedLaunch()``).
    func reloadAfterLockedLaunch() {
        let enabled = Self.readEnabled(defaults)
        isEnabled = enabled
        isLocked = enabled
        startsBiometrics = true
        usesBiometrics = Self.readUsesBiometrics(defaults)
        lockDelay = Self.readLockDelay(defaults)
        biometry = biometricKey?.available()
        retryAfter = currentDelayEnd()
        announce(.enabledChanged)
    }

    /// Bring the mirror in the defaults in line with the Keychain.
    ///
    /// - The passcode item is gone though App Lock reads as on (a restore onto
    ///   another device, which the item never follows): App Lock is off.
    /// - The item is there though App Lock reads as off (Piru was deleted and
    ///   installed again; Keychain items outlive the app): the item goes.
    /// - The item is there though App Lock reads as off while the decoy
    ///   journal shows: a reinstall takes the decoy with it, so the choice is
    ///   what was lost, and the item is the only way back. App Lock is on.
    /// - The device is locked, so the item cannot be read: nothing changes.
    ///
    /// Each case reads the stored choice, never ``isEnabled``: App Lock turned
    /// off from the decoy journal reads as off while the decoy shows, and the
    /// real passcode it keeps is the way back.
    func reconcile() async {
        let configured = PrivacySettings.appLockEnabled(defaults: defaults)
        switch await vault.presence() {
        case .present where !configured && lens == .decoy:
            Logger.privacy.notice("App Lock reads as off while the decoy journal shows; App Lock is on")
            PrivacySettings.setAppLockEnabled(true, defaults: defaults)
            isEnabled = Self.readEnabled(defaults)
            announce(.enabledChanged)
        case .present where !configured:
            try? await vault.remove()
            forgetBiometricKeys()
        case .absent where configured:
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
        announce(.locked)
    }

    /// The app moved to the background: the Lock After clock starts.
    func movedToBackground() {
        guard isEnabled else { return }
        departures += 1
        backgroundedAt = uptime()
        if lockDelay == .immediately {
            lock(manual: false)
        }
    }

    /// The app is coming back: lock if it was away for Lock After or longer.
    func returningToForeground() {
        guard backgroundedAt != nil else { return }
        lockIfDue()
        backgroundedAt = nil
        refreshBiometry()
    }

    /// Whether Piru is locked now, locking it first when the Lock After time
    /// has run out in the background. ``isLocked`` alone lags behind: with
    /// Lock After at a minute or more, it turns true only as the app comes
    /// back, and a shortcut runs in the background before that. Every reader
    /// that runs without the app on screen asks here.
    @discardableResult
    func lockIfDue() -> Bool {
        if !isLocked, let backgroundedAt {
            let away = uptime() - backgroundedAt
            if away < 0 || away >= TimeInterval(lockDelay.rawValue) {
                lock(manual: false)
            }
        }
        return isLocked
    }

    /// Run `open` now while Piru is unlocked. While it is locked
    /// (``lockIfDue()``), hold it and run it once the lock screen lifts, in
    /// whichever journal the code that was typed opened; only the last one
    /// held runs. So nothing moves the journal, or raises a sheet, under the
    /// lock screen.
    func openWhenUnlocked(_ open: @escaping @MainActor () -> Void) {
        guard lockIfDue() else {
            open()
            return
        }
        heldOpening = open
    }

    // MARK: - Opening

    /// Check a code typed at the lock screen and open the journal it names.
    @discardableResult
    func submit(_ code: String) async -> Attempt {
        let started = ContinuousClock.now
        let departed = departures
        let attempt = await check(code) { match in
            await self.opening(match == .decoy ? .decoy : .real)
            if match == .passcode { self.renewBiometricKey() }
        }
        try? await Task.sleep(until: started + answerDuration)
        if attempt == .accepted, departures == departed {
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
        // Only the real passcode clears the count. If the decoy passcode did,
        // whoever knows it could set it to a guess at the real one, try the
        // guess at the lock screen, and clear the count with the next guess.
        if match == .passcode {
            clearFailures()
        }
        await open(match)
        return .accepted
    }

    /// Open with Face ID, Touch ID or Optic ID: whichever journal is showing.
    func unlockWithBiometrics() async {
        guard isLocked, offersBiometrics, !isAuthenticating, let key = biometricKey else { return }
        isAuthenticating = true
        startsBiometrics = false
        defer { isAuthenticating = false }
        let departed = departures
        switch await key.authenticate(reason: String(localized: "Open Piru")) {
        case .unlocked:
            await opening(nil)
            if departures == departed { lift() }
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
        announce(.unlocked)
        if let held = heldOpening {
            heldOpening = nil
            held()
        }
    }

    // MARK: - Wrong codes

    @discardableResult
    private func registerFailure() -> Attempt {
        forgetStaleFailures()
        let failures = defaults.integer(forKey: Self.failedAttemptsKey) + 1
        defaults.set(failures, forKey: Self.failedAttemptsKey)
        defaults.set(uptime(), forKey: Self.lastFailureKey)
        guard failures > Self.freeAttempts else { return .wrong }
        defaults.set(uptime(), forKey: Self.delayStartKey)
        let until = currentDelayEnd() ?? now()
        retryAfter = until
        return .delayed(until: until)
    }

    private func clearFailures() {
        defaults.removeObject(forKey: Self.failedAttemptsKey)
        defaults.removeObject(forKey: Self.delayStartKey)
        defaults.removeObject(forKey: Self.lastFailureKey)
        retryAfter = nil
    }

    /// Wrong codes from more than a day of running ago no longer count, so a
    /// typo a week does not add up to a delay for someone who opens Piru with
    /// Face ID or the decoy passcode and seldom types the real one. Measured
    /// on the boot clock: a restart keeps the count.
    private func forgetStaleFailures() {
        guard defaults.object(forKey: Self.lastFailureKey) != nil, currentDelayEnd() == nil else { return }
        let since = uptime() - defaults.double(forKey: Self.lastFailureKey)
        if since >= Self.failureLifetime {
            clearFailures()
        }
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

    // While the decoy journal shows, this page acts on the decoy's own
    // passcode and never on the real one: whoever holds the phone there may
    // know the decoy passcode, and must not be able to change or remove the
    // way back with it.

    /// Turn App Lock on with a first passcode. Piru stays open.
    func enable(passcode: String) async throws {
        if lens == .decoy {
            try await setDecoyPasscodeFromDecoy(passcode)
            DeviceOnlyDefaults.beside(defaults).removeObject(forKey: Self.suspendedKey)
        } else {
            try await vault.setPasscode(passcode)
            PrivacySettings.setAppLockEnabled(true, defaults: defaults)
            // A first passcode has no decoy passcode beside it.
            decoyPasscodeChanged(false)
            clearFailures()
        }
        isEnabled = true
        refreshBiometry()
        setUsesBiometrics(biometry != nil)
        announce(.enabledChanged)
    }

    /// Turn App Lock off and forget both codes. From the decoy journal only
    /// the decoy passcode goes, and App Lock reads as off there: the real
    /// passcode stays, and turning App Lock back on there brings back the
    /// lock screen it is typed at.
    func disable() async throws {
        guard lens == .real else {
            try await vault.setDecoyPasscode(nil)
            DeviceOnlyDefaults.beside(defaults).set(true, forKey: Self.suspendedKey)
            decoyPasscodeChanged(false)
            biometricKey?.unenroll()
            isEnabled = false
            announce(.enabledChanged)
            return
        }
        try await vault.remove()
        turnedOff()
    }

    func changePasscode(to passcode: String) async throws {
        if lens == .decoy {
            try await setDecoyPasscodeFromDecoy(passcode)
        } else {
            try await vault.setPasscode(passcode)
            clearFailures()
        }
    }

    /// Set the decoy passcode from the decoy's own Privacy page.
    ///
    /// A code equal to the real passcode is stored without complaint, since
    /// refusing would confirm the guess. That makes every change a guess
    /// someone could then try at the lock screen, so each one counts as a
    /// wrong code toward the delay.
    private func setDecoyPasscodeFromDecoy(_ passcode: String) async throws {
        try await vault.setDecoyPasscode(passcode, allowingPasscode: true)
        decoyPasscodeChanged(true)
        registerFailure()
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
        PrivacySettings.journalChoices(defaults: defaults).set(uses, forKey: Self.usesBiometricsKey)
    }

    func setLockDelay(_ delay: LockDelay) {
        lockDelay = delay
        PrivacySettings.journalChoices(defaults: defaults).set(delay.rawValue, forKey: Self.lockDelayKey)
    }

    /// Read the choices kept per journal again, after the journal changed.
    func journalChanged() {
        isEnabled = Self.readEnabled(defaults)
        if !isEnabled, isLocked { lift() }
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
        DeviceOnlyDefaults.beside(defaults).removeObject(forKey: Self.suspendedKey)
        forgetBiometricKeys()
        isEnabled = false
        clearFailures()
        if isLocked { lift() }
        announce(.enabledChanged)
    }

    private func forgetBiometricKeys() {
        for lens in [JournalLens.real, .decoy] {
            biometrics(lens)?.unenroll()
        }
    }

    /// App Lock as the journal that is showing has it: on with a passcode
    /// set, unless it was turned off from the decoy journal while that shows.
    private static func readEnabled(_ defaults: UserDefaults) -> Bool {
        guard PrivacySettings.appLockEnabled(defaults: defaults) else { return false }
        return !(PrivacySettings.lens(defaults: defaults) == .decoy && DeviceOnlyDefaults.beside(defaults).bool(forKey: suspendedKey))
    }

    private static func readUsesBiometrics(_ defaults: UserDefaults) -> Bool {
        PrivacySettings.journalChoices(defaults: defaults).bool(forKey: usesBiometricsKey)
    }

    private static func readLockDelay(_ defaults: UserDefaults) -> LockDelay {
        LockDelay(rawValue: PrivacySettings.journalChoices(defaults: defaults).integer(forKey: lockDelayKey)) ?? .immediately
    }
}
