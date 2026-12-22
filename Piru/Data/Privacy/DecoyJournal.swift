import Foundation
import Observation
import os
import SwiftData

/// The decoy journal: a second journal with an everyday routine in it, shown
/// in place of the user's own, and the three ways into it.
///
/// It is a profile behind the ``JournalLens`` on ``ProfileDirectory``. Showing
/// it flips the lens and switches to its profile, which already rebinds every
/// store-backed singleton, rebuilds the root and reloads the widgets.
///
/// - **In**: the decoy passcode at the lock screen, the Switch Journal
///   shortcut, or Every Launch.
/// - **Back**: the real passcode at the lock screen, and nothing else. Face
///   ID opens whichever journal is showing.
///
/// Each way in needs the real passcode set: it is the only way back. App
/// Lock turned off from the user's own journal forgets it, and a launch that
/// finds the decoy showing then opens the user's own journal.
///
/// Its choices are kept on this device alone (``DeviceOnlyDefaults``), as its
/// profile is (``ProfileRegistry``): a device backup says nothing of it.
@Observable
@MainActor
final class DecoyJournal {
    static let shared = DecoyJournal()

    private static let passcodeKey = "privacy.decoy.usesPasscode"
    private static let shortcutKey = "privacy.decoy.allowsShortcut"
    private static let everyLaunchKey = "privacy.decoy.everyLaunch"
    private static let seedKey = "privacy.decoy.seed"
    private static let filledThroughKey = "privacy.decoy.filledThrough"
    private static let returnProfileKey = "privacy.decoy.returnProfile"
    /// The decoy slot of the passcode item was set back to filler on this
    /// device while no decoy journal existed (``reconcile()``).
    private static let slotClearedKey = "privacy.decoy.slotCleared"

    /// The decoy journal exists.
    private(set) var isEnabled: Bool
    /// A decoy passcode opens it from the lock screen.
    private(set) var usesPasscode: Bool
    /// The Switch Journal shortcut (Back Tap) opens it.
    private(set) var allowsShortcut: Bool
    /// Every cold launch and every lock shows it, until the passcode is typed.
    private(set) var showsEveryLaunch: Bool

    /// What entering and leaving do outside the profile switch: the steps
    /// for what the lens cannot cover (``DecoyEffects``).
    @ObservationIgnored var entered: @MainActor (_ hidden: [PiruProfile]) async -> Void = { _ in }
    @ObservationIgnored var left: @MainActor () async -> Void = {}

    @ObservationIgnored private let directory: ProfileDirectory
    @ObservationIgnored private let vault: PasscodeVault
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let choices: DeviceOnlyDefaults
    @ObservationIgnored private let switchTo: @MainActor (UUID, ProfileDirectory) async -> Void
    /// Ends every Live Activity, the first step of a profile switch. A launch
    /// that opens the decoy takes it here, since it flips the lens with no switch.
    @ObservationIgnored private let endLiveActivities: @MainActor () -> Void
    /// Forgets what the device keeps for a deleted decoy journal outside its
    /// store (``ProfileSwitcher/forgetDeletedJournal(_:)``).
    @ObservationIgnored private let forgetJournal: @MainActor (UUID) async -> Void
    @ObservationIgnored private let now: () -> Date

    init(
        directory: ProfileDirectory = .shared,
        vault: PasscodeVault = .shared,
        defaults: UserDefaults = PrivacySettings.defaults,
        switchTo: @escaping @MainActor (UUID, ProfileDirectory) async -> Void = { await ProfileSwitcher.switchTo($0, directory: $1) },
        endLiveActivities: @escaping @MainActor () -> Void = { LiveActivityManager.shared.endForProfileSwitch() },
        forgetJournal: @escaping @MainActor (UUID) async -> Void = { await ProfileSwitcher.forgetDeletedJournal($0) },
        now: @escaping () -> Date = Date.init,
    ) {
        self.directory = directory
        self.vault = vault
        self.defaults = defaults
        choices = DeviceOnlyDefaults.beside(defaults)
        self.switchTo = switchTo
        self.endLiveActivities = endLiveActivities
        self.forgetJournal = forgetJournal
        self.now = now
        isEnabled = directory.decoyProfile != nil
        usesPasscode = choices.bool(forKey: Self.passcodeKey)
        allowsShortcut = choices.bool(forKey: Self.shortcutKey)
        showsEveryLaunch = choices.bool(forKey: Self.everyLaunchKey)
    }

    /// Read every choice again: what ``init`` read came from files that
    /// could not be read yet (``PrivacyEffects/reloadAfterLockedLaunch()``).
    func reloadAfterLockedLaunch() {
        isEnabled = directory.decoyProfile != nil
        usesPasscode = choices.bool(forKey: Self.passcodeKey)
        allowsShortcut = choices.bool(forKey: Self.shortcutKey)
        showsEveryLaunch = choices.bool(forKey: Self.everyLaunchKey)
    }

    /// The decoy journal is the one showing.
    var isShowing: Bool {
        directory.lens == .decoy
    }

    /// The real passcode is set, so the lock screen can bring the user's own
    /// journal back: App Lock is on, or was turned off from the decoy, which
    /// keeps it.
    private var hasWayBack: Bool {
        PrivacySettings.appLockEnabled(defaults: defaults)
    }

    /// The profiles behind the decoy journal while it shows; none otherwise.
    /// Their notifications stay hidden whatever Hide Details says there.
    var hiddenProfileIDs: Set<UUID> {
        isShowing ? Set(directory.hiddenProfiles.map(\.id)) : []
    }

    // MARK: - Turning it on and off

    /// Make the decoy journal and write nine weeks of the routine into it.
    /// The user's own journal stays the one showing.
    func turnOn() async throws {
        guard !isShowing, !isEnabled else { return }
        let profile = try directory.addDecoyProfile()
        var generator = SystemRandomNumberGenerator()
        choices.set(String(generator.next()), forKey: Self.seedKey)
        choices.removeObject(forKey: Self.filledThroughKey)
        choices.removeObject(forKey: Self.slotClearedKey)
        await SubstanceStore.shared.ensureAllLoaded()
        if let container = directory.decoyContainer() {
            fillRoutine(in: container, profile: profile)
        }
        setAllowsShortcut(true)
        isEnabled = true
    }

    /// Delete the decoy journal and its passcode. Only from the user's own
    /// journal: the decoy never shows the switch.
    func turnOff() async throws {
        guard !isShowing, isEnabled else { return }
        try await vault.setDecoyPasscode(nil)
        for id in try directory.removeDecoyJournal() {
            await forgetJournal(id)
        }
        for key in [
            Self.passcodeKey, Self.shortcutKey, Self.everyLaunchKey, Self.seedKey, Self.filledThroughKey,
            Self.returnProfileKey, Self.slotClearedKey,
        ] {
            choices.removeObject(forKey: key)
        }
        isEnabled = false
        usesPasscode = false
        allowsShortcut = false
        showsEveryLaunch = false
    }

    /// After a restore: the passcode item comes back on the same device with
    /// the decoy passcode in it, and the decoy journal never does. With no
    /// decoy journal here, the decoy slot is set back to filler, once, so the
    /// decoy passcode is a wrong code. A vault with no passcode has no slot to
    /// clear; one the Keychain can't read now is tried again next launch.
    func reconcile() async {
        // Only a registry read from disk says there is no decoy journal.
        guard directory.protectedData.isAvailable else { return }
        directory.loadRegistryIfReadable()
        guard directory.decoyProfile == nil, !choices.bool(forKey: Self.slotClearedKey) else { return }
        do {
            try await vault.setDecoyPasscode(nil)
        } catch {
            guard error == .noPasscode else { return }
        }
        choices.set(true, forKey: Self.slotClearedKey)
    }

    // MARK: - Ways in

    /// Set the decoy passcode, or remove it for `nil`.
    func setPasscode(_ passcode: String?) async throws {
        try await vault.setDecoyPasscode(passcode)
        passcodeChanged(isSet: passcode != nil)
    }

    /// The decoy passcode was set or removed, here or from the decoy's own
    /// Privacy page, or App Lock started over without one.
    func passcodeChanged(isSet: Bool) {
        usesPasscode = isSet
        choices.set(isSet, forKey: Self.passcodeKey)
    }

    func setAllowsShortcut(_ allows: Bool) {
        allowsShortcut = allows
        choices.set(allows, forKey: Self.shortcutKey)
    }

    func setShowsEveryLaunch(_ shows: Bool) {
        showsEveryLaunch = shows
        choices.set(shows, forKey: Self.everyLaunchKey)
    }

    // MARK: - Showing

    /// Before the store opens on a cold launch: with Every Launch on, the
    /// launch opens the decoy journal. The active profile is whichever the
    /// lens shows first, so flipping the lens opens it; the Live Activity
    /// still showing the user's own journal ends with it, or the launch's
    /// session recovery would adopt that journal's doses into the decoy.
    func prepareLaunch() {
        guard isEnabled, showsEveryLaunch, hasWayBack, !isShowing else { return }
        rememberReturnProfile()
        endLiveActivities()
        directory.setLens(.decoy)
    }

    /// After the launch passes: the decoy journal a launch opened is brought
    /// up to now, and what the lens cannot cover is put in order. With the
    /// real passcode gone from the Keychain there is no way back from it, and
    /// the user's own journal comes back instead. Only the Keychain says it is
    /// gone, never the App Lock setting: ``AppLockStore/reconcile()`` leaves
    /// that as it was when the Keychain can't be read.
    func finishLaunch() async {
        guard isShowing else { return }
        let passcode = await vault.presence()
        // A code typed at the lock screen during the read may have opened the user's own journal.
        guard isShowing, let profile = directory.decoyProfile else { return }
        guard passcode != .absent else {
            await showReal()
            return
        }
        fillRoutine(in: directory.activeContainer, profile: profile)
        await entered(directory.hiddenProfiles)
    }

    /// Piru locked: with Every Launch on, it comes back as the decoy journal.
    func locked() {
        guard isEnabled, showsEveryLaunch, !isShowing else { return }
        Task(name: "Show decoy journal on lock") { await show() }
    }

    /// The Switch Journal shortcut ran.
    func shortcutRan() async {
        guard allowsShortcut, hasWayBack else { return }
        await show()
    }

    /// The lock screen is about to lift: `lens` is the journal the typed code
    /// opens, `nil` when biometrics opened whichever one is showing.
    func opening(_ lens: JournalLens?) async {
        switch lens {
        case .decoy: await show()
        case .real: await showReal()
        case nil: break
        }
    }

    /// Show the decoy journal in place of the user's own.
    func show() async {
        guard isEnabled, !isShowing, let profile = directory.decoyProfile else { return }
        rememberReturnProfile()
        directory.setLens(.decoy)
        await switchTo(profile.id, directory)
        fillRoutine(in: directory.activeContainer, profile: profile)
        await entered(directory.hiddenProfiles)
        journalChanged()
    }

    /// Bring the user's own journal back, on the profile it was left on.
    func showReal() async {
        guard isShowing else { return }
        let stored = choices.string(forKey: Self.returnProfileKey).flatMap(UUID.init(uuidString:))
        directory.setLens(.real)
        let target = stored.flatMap { id in directory.profiles.first { $0.id == id } } ?? directory.owner
        await switchTo(target.id, directory)
        await left()
        journalChanged()
    }

    private func rememberReturnProfile() {
        choices.set(directory.activeProfileID.uuidString, forKey: Self.returnProfileKey)
    }

    /// The choices kept per journal are read again.
    private func journalChanged() {
        AppLockStore.shared.journalChanged()
        PrivacyStore.shared.reload()
    }

    // MARK: - The routine

    /// Log the routine's doses from where it was last filled up to now, so
    /// the decoy journal never has a gap that dates the switch.
    private func fillRoutine(in container: ModelContainer, profile: PiruProfile) {
        guard let seed = choices.string(forKey: Self.seedKey).flatMap(UInt64.init) else { return }
        let through = choices.object(forKey: Self.filledThroughKey) as? Date
        let moment = now()
        let doses = DecoyRoutine.doses(after: through, upTo: moment, seed: seed)
        ProfileScope.$pinned.withValue(profile.id) {
            DecoyRoutine.log(doses, into: container.mainContext)
        }
        choices.set(moment, forKey: Self.filledThroughKey)
        // The write may have made the store's sidecars again.
        directory.excludeDecoyStores()
    }
}
