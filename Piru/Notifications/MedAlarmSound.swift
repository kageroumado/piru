import Foundation

/// The sound a med alarm rings with, chosen in Settings ▸ Notifications.
/// AlarmKit plays the system alarm sound or a file from the app's bundle; the
/// sound someone picked in the Clock app is closed to other apps.
nonisolated enum MedAlarmSound: String, CaseIterable, Identifiable, Sendable {
    case system
    case chime
    case marimba
    case glass
    case sunrise

    static let storageKey = "medAlarmSound"

    var id: String {
        rawValue
    }

    /// The bundled file the alarm plays, made by
    /// `design-system/sounds/make_alarm_sounds.py`; `nil` rings the system sound.
    var fileName: String? {
        switch self {
        case .system: nil
        case .chime: "AlarmChime.caf"
        case .marimba: "AlarmMarimba.caf"
        case .glass: "AlarmGlass.caf"
        case .sunrise: "AlarmSunrise.caf"
        }
    }

    var title: String {
        switch self {
        case .system: String(localized: "Default")
        case .chime: String(localized: "Chime")
        case .marimba: String(localized: "Marimba")
        case .glass: String(localized: "Glass")
        case .sunrise: String(localized: "Sunrise")
        }
    }

    static func current(defaults: UserDefaults = .standard) -> MedAlarmSound {
        defaults.string(forKey: storageKey).flatMap(MedAlarmSound.init(rawValue:)) ?? .system
    }
}
