import Foundation

/// The still pictures of Piru the app leaves for its widget, which has no
/// models of its own: awake and asleep, for a light and a dark Home Screen.
nonisolated enum MascotWidgetFiles {
    static let widgetKind = "MascotWidget"
    /// Asleep from 23:00 to 06:00, as in the app.
    static let sleepHours = (from: 23, to: 6)

    static func url(asleep: Bool, dark: Bool) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentity.appGroup)?
            .appending(path: "Mascot", directoryHint: .isDirectory)
            .appending(path: "\(asleep ? "asleep" : "awake")-\(dark ? "dark" : "light").png")
    }

    static func isAsleep(at date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= sleepHours.from || hour < sleepHours.to
    }
}
