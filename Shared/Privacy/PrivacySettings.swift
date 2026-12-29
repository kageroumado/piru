import Foundation

/// Which journal the app, the widgets and the Live Activity show.
nonisolated enum JournalLens: String, Sendable {
    /// Every profile the user made.
    case real
    /// The decoy journal alone.
    case decoy
}

/// The Settings ▸ Privacy choices every target reads, kept in the App Group
/// defaults so the widgets and the Live Activity agree with the app.
///
/// The choices a person holding the phone can change from the Privacy page
/// (``hidesDetails``, ``blursAppSwitcher``, ``hidesReminderNames``) are kept once per ``JournalLens``:
/// a change made while the decoy shows stays with the decoy. Which journal
/// shows, and every choice the decoy keeps, live on this device alone
/// (``DeviceOnlyDefaults``), so a device backup says nothing of a decoy.
nonisolated enum PrivacySettings {
    static var defaults: UserDefaults {
        ProfileRegistry.groupDefaults
    }

    // MARK: - Lens

    /// The journal that shows. A lens that can't be told, from a file not
    /// readable yet, a value no build wrote, or a file that did not decode
    /// while a decoy journal exists, is the decoy: a surface that can't tell
    /// must never show the user's own journal. The real passcode then says
    /// which (``setLens(_:defaults:)``).
    static func lens(defaults: UserDefaults = defaults) -> JournalLens {
        let device = DeviceOnlyDefaults.beside(defaults)
        guard device.isReadable else { return .decoy }
        guard device.contains(.privacyLens) else {
            return device.choicesLost && ProfileRegistry.holdsDecoy(in: device.container) ? .decoy : .real
        }
        return device[.privacyLens] ?? .decoy
    }

    /// The real lens is recorded as no value, so a device that never had a
    /// decoy and one showing its real journal read alike.
    static func setLens(_ lens: JournalLens, defaults: UserDefaults = defaults) {
        let device = DeviceOnlyDefaults.beside(defaults)
        if lens == .real {
            device.remove(.privacyLens)
        } else {
            device[.privacyLens] = lens
        }
        device.forgetLostChoices()
    }

    /// Where the journal that is showing keeps the choices kept per journal:
    /// `defaults` for the user's own, this device's own file for the decoy's.
    /// Both keep a choice under the same key.
    static func journalChoices(defaults: UserDefaults = defaults) -> any ChoiceStore {
        lens(defaults: defaults) == .real ? defaults : DeviceOnlyDefaults.beside(defaults)
    }

    // MARK: - App Lock

    /// Whether App Lock is on. A mirror of the passcode item's presence in the
    /// Keychain, for the targets and launch paths that cannot read it.
    static func appLockEnabled(defaults: UserDefaults = defaults) -> Bool {
        defaults[.appLockEnabled]
    }

    static func setAppLockEnabled(_ enabled: Bool, defaults: UserDefaults = defaults) {
        defaults[.appLockEnabled] = enabled
    }

    // MARK: - Outside Piru

    /// Notifications, widgets and the Live Activity show "Piru" and a time,
    /// never a name or an amount. On unless switched off while App Lock is on;
    /// always on while the journal is sealed.
    static func hidesDetails(defaults: UserDefaults = defaults) -> Bool {
        if sealsWhenLocked(defaults: defaults) { return true }
        return journalChoices(defaults: defaults)[.hidesDetails] ?? appLockEnabled(defaults: defaults)
    }

    static func setHidesDetails(_ hides: Bool, defaults: UserDefaults = defaults) {
        let choices = journalChoices(defaults: defaults)
        choices[.hidesDetails] = hides
    }

    /// A medication reminder reads "Time for your dose", naming neither the
    /// medication nor the amount. Off until chosen; ``hidesDetails`` hides more
    /// and wins over it.
    static func hidesReminderNames(defaults: UserDefaults = defaults) -> Bool {
        journalChoices(defaults: defaults)[.hidesReminderNames]
    }

    static func setHidesReminderNames(_ hides: Bool, defaults: UserDefaults = defaults) {
        let choices = journalChoices(defaults: defaults)
        choices[.hidesReminderNames] = hides
    }

    /// The app-switcher card is blurred. On for everyone until switched off.
    static func blursAppSwitcher(defaults: UserDefaults = defaults) -> Bool {
        journalChoices(defaults: defaults)[.blursAppSwitcher]
    }

    static func setBlursAppSwitcher(_ blurs: Bool, defaults: UserDefaults = defaults) {
        let choices = journalChoices(defaults: defaults)
        choices[.blursAppSwitcher] = blurs
    }

    // MARK: - Files

    /// Seal When iPhone Locks: every store is `NSFileProtectionComplete`.
    static func sealsWhenLocked(defaults: UserDefaults = defaults) -> Bool {
        defaults[.sealsWhenLocked]
    }

    static func setSealsWhenLocked(_ seals: Bool, defaults: UserDefaults = defaults) {
        defaults[.sealsWhenLocked] = seals
    }
}
