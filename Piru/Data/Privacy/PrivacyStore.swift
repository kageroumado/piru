import Foundation
import Observation

/// The Privacy page's choices about what shows outside Piru and how its files
/// are kept, as observable state over ``PrivacySettings``.
@Observable
@MainActor
final class PrivacyStore {
    static let shared = PrivacyStore()

    private(set) var hidesDetails: Bool
    private(set) var hidesReminderNames: Bool
    private(set) var blursAppSwitcher: Bool
    private(set) var sealsWhenLocked: Bool

    /// Runs after ``hidesDetails`` changed: what is already scheduled or on
    /// screen outside Piru is brought in line.
    @ObservationIgnored var detailsVisibilityChanged: @MainActor () -> Void = {}
    /// Runs after ``hidesReminderNames`` changed: the reminders already
    /// scheduled say what the new choice says.
    @ObservationIgnored var reminderNamesChanged: @MainActor () -> Void = {}
    /// Runs after ``blursAppSwitcher`` changed.
    @ObservationIgnored var switcherBlurChanged: @MainActor () -> Void = {}
    /// Runs after ``sealsWhenLocked`` changed.
    @ObservationIgnored var sealChanged: @MainActor () -> Void = {}

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = PrivacySettings.defaults) {
        self.defaults = defaults
        hidesDetails = PrivacySettings.hidesDetails(defaults: defaults)
        hidesReminderNames = PrivacySettings.hidesReminderNames(defaults: defaults)
        blursAppSwitcher = PrivacySettings.blursAppSwitcher(defaults: defaults)
        sealsWhenLocked = PrivacySettings.sealsWhenLocked(defaults: defaults)
    }

    func setHidesDetails(_ hides: Bool) {
        PrivacySettings.setHidesDetails(hides, defaults: defaults)
        reload()
    }

    func setHidesReminderNames(_ hides: Bool) {
        PrivacySettings.setHidesReminderNames(hides, defaults: defaults)
        reload()
    }

    func setBlursAppSwitcher(_ blurs: Bool) {
        PrivacySettings.setBlursAppSwitcher(blurs, defaults: defaults)
        reload()
    }

    /// Seal When iPhone Locks. Turning it on holds Hide Details on: a
    /// notification or a widget cannot read a sealed journal to show one.
    func setSealsWhenLocked(_ seals: Bool) {
        PrivacySettings.setSealsWhenLocked(seals, defaults: defaults)
        reload()
        sealChanged()
    }

    /// Read every choice again: App Lock was turned on or off (Hide Details
    /// follows it until chosen), or the journal that is showing changed.
    func reload() {
        let hid = hidesDetails
        let unnamed = hidesReminderNames
        let blurred = blursAppSwitcher
        hidesDetails = PrivacySettings.hidesDetails(defaults: defaults)
        hidesReminderNames = PrivacySettings.hidesReminderNames(defaults: defaults)
        blursAppSwitcher = PrivacySettings.blursAppSwitcher(defaults: defaults)
        sealsWhenLocked = PrivacySettings.sealsWhenLocked(defaults: defaults)
        if hidesDetails != hid { detailsVisibilityChanged() }
        if hidesReminderNames != unnamed { reminderNamesChanged() }
        if blursAppSwitcher != blurred { switcherBlurChanged() }
    }
}
