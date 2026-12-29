import Foundation
import Synchronization

/// Date text from a `DateFormatter` template in the app's language, clock and
/// time zone. A formatter is built once per language, time zone and template, so
/// a language switched in Settings, or a zone the device moves to, applies to the
/// next label drawn.
nonisolated enum AppDateText {
    private static let formatters = Mutex<[String: DateFormatter]>([:])

    static func string(from date: Date, template: String) -> String {
        let locale = AppLanguageRuntime.locale
        let timeZone = TimeZone.current
        let key = "\(locale.identifier) \(timeZone.identifier) \(template)"
        return formatters.withLock { formatters in
            let formatter = formatters[key] ?? {
                let formatter = DateFormatter()
                formatter.locale = locale
                formatter.timeZone = timeZone
                formatter.setLocalizedDateFormatFromTemplate(template)
                return formatter
            }()
            formatters[key] = formatter
            return formatter.string(from: date)
        }
    }
}
