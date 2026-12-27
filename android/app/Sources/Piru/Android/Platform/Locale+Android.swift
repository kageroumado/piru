// The time zone, content language and 12/24-hour clock from Android's own settings
// (Skip/AndroidPlatform.kt). Skip's bootstrap sets TZ to the zone's abbreviation, which
// Foundation resolves through its abbreviation table: CST reads as America/Chicago, IST as
// Asia/Kolkata, and one the table lacks (AEDT) as GMT. Core Foundation's default zone, which
// every `DateFormatter` without a zone of its own formats in, keeps that first reading until
// it is set explicitly. The IANA identifier Java reports is exact.

import Foundation
import SkipBridge
import SkipFuse

nonisolated enum AndroidPlatform {
    private static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidPlatform")
    }

    /// Points `TimeZone.current` at the device's zone by its identifier, falling back to a fixed
    /// offset matching Android's current UTC offset if Swift's ICU tzdata disagrees with the OS.
    /// Runs at launch, on resume, and whenever the device's zone changes.
    static func adoptDeviceTimeZone(_ identifier: String? = nil) {
        let deviceID = identifier ?? (try? kotlin?.timeZoneID() as String?)
        let deviceOffset = (try? kotlin?.timeZoneOffsetSeconds() as String?).flatMap(Int.init)
        guard let resolved = resolveDeviceTimeZone(
            identifier: deviceID,
            offsetSeconds: deviceOffset,
            now: Date(),
        ) else { return }
        setenv("TZ", resolved.tzEnv, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = resolved.zone
        Logger(subsystem: "piru", category: "platform").info(
            "time zone \(deviceID ?? "nil", privacy: .public) (os offset \(deviceOffset ?? 0)s) → TimeZone.current \(TimeZone.current.identifier, privacy: .public) (\(TimeZone.current.secondsFromGMT())s)",
        )
    }

    /// Selects the Swift `TimeZone` and POSIX `TZ` environment value for the device's zone.
    /// Prefers the named IANA zone when its current offset matches Android's OS offset; when the
    /// bundled ICU tzdata disagrees with Android (such as after a regional DST repeal without
    /// `icu_tzdata.dat`), adopts a fixed offset so Swift and Android's `DatePicker` stay aligned.
    static func resolveDeviceTimeZone(
        identifier: String?,
        offsetSeconds: Int?,
        now: Date = Date(),
    ) -> (zone: TimeZone, tzEnv: String)? {
        let named = identifier.flatMap(TimeZone.init(identifier:))
        if let named, offsetSeconds == nil || named.secondsFromGMT(for: now) == offsetSeconds {
            return (named, named.identifier)
        }
        if let offsetSeconds, let fixed = TimeZone(secondsFromGMT: offsetSeconds) {
            return (fixed, posixTZ(offsetSeconds: offsetSeconds))
        }
        if let named {
            return (named, named.identifier)
        }
        return nil
    }

    /// Formats a fixed UTC offset as a POSIX `TZ` specification. POSIX `TZ` uses inverted sign:
    /// zones west of UTC (negative `secondsFromGMT`, e.g. `-25200` for UTC-7) carry `+`.
    static func posixTZ(offsetSeconds: Int) -> String {
        guard offsetSeconds != 0 else { return "UTC0" }
        let sign = offsetSeconds < 0 ? "+" : "-"
        let absSeconds = abs(offsetSeconds)
        let hours = absSeconds / 3_600
        let minutes = (absSeconds % 3_600) / 60
        let seconds = absSeconds % 60
        return String(format: "UTC%@%d:%02d:%02d", sign, hours, minutes, seconds)
    }

    /// The language list Android handed over (``adoptDeviceLanguages(_:)``).
    private static let handedLanguages = OSAllocatedUnfairLock(initialState: [String]())

    /// Takes the user's languages as Android names them ("ja-JP,en-US") and moves the app to
    /// them. Kotlin passes the list in as the process starts, before anything asks for it, and
    /// again when it changes under a running app: a read through reflection that failed would
    /// leave substance names and prose in English beside a Japanese interface.
    static func adoptDeviceLanguages(_ tags: String) {
        let languages = tags.split(separator: ",").map(String.init)
        let handed = handedLanguages.withLock { $0 }
        guard !languages.isEmpty, languages != handed else { return }
        handedLanguages.withLock { $0 = languages }
        AppLanguageRuntime.refresh()
        ContentLanguage.refresh()
    }

    /// The user's languages, most preferred first.
    static var languageTags: [String] {
        let handed = handedLanguages.withLock { $0 }
        guard handed.isEmpty else { return handed }
        let tags = (try? kotlin?.languageTags() as String?) ?? ""
        return tags.split(separator: ",").map(String.init)
    }

    /// Whether the device shows a 24-hour clock; `nil` when Android can't be asked.
    static var uses24HourClock: Bool? {
        try? kotlin?.uses24HourClock() as Bool?
    }

    /// The country the device is set to, read once per process. It decides the emergency
    /// numbers, a substance's local name and the first run's list, all of which ask
    /// `Locale.current.region`, which is "001" on every Android device.
    static let deviceRegion: Locale.Region? = {
        guard let code = try? kotlin?.regionCode() as String?, !code.isEmpty else { return nil }
        return Locale.Region(code)
    }()

    /// The locale of the user's first language ("fr-FR") with the device's 12/24-hour
    /// clock, so a region's date, time and number conventions
    /// apply and every "j" hour follows the clock setting. swift-foundation fixes
    /// `Locale.current` at en_001 off Darwin, and an Android locale carries no hour cycle.
    static var deviceLocale: Locale {
        let language = languageTags.first.map { Locale(identifier: $0) } ?? Locale(identifier: "en_US")
        guard let uses24HourClock else { return language }
        var components = Locale.Components(locale: language)
        components.hourCycle = uses24HourClock ? .zeroToTwentyThree : .oneToTwelve
        return Locale(components: components)
    }
}

/// Dates formatted with no locale of their own read in the app's locale. Off Darwin
/// `Locale.current` is en_001, so Foundation's own `formatted` writes every date in
/// international English ("Sat 10 Oct") whatever the device's language. Module code
/// resolves these before Foundation's generic ones; a style that names a locale keeps it.
nonisolated extension Date {
    func formatted(_ style: Date.FormatStyle) -> String {
        style.inAppLocale.format(self)
    }

    func formatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        Date.FormatStyle(date: date, time: time).inAppLocale.format(self)
    }

    func formatted() -> String {
        formatted(date: .numeric, time: .shortened)
    }

    func formatted(_ style: Date.RelativeFormatStyle) -> String {
        var style = style
        if style.locale.identifier == Locale.current.identifier {
            style.locale = AppLanguageRuntime.locale
        }
        return style.format(self)
    }
}

private nonisolated extension Date.FormatStyle {
    var inAppLocale: Date.FormatStyle {
        locale.identifier == Locale.current.identifier ? locale(AppLanguageRuntime.locale) : self
    }
}

extension Bundle {
    /// `preferredLocalizations` on Android: the user's languages the app ships, in the user's
    /// order, as iOS intersects the preferred languages with the bundle's localizations. The
    /// app's localizations are English, French, Spanish, Chinese, Japanese, Korean, Brazilian
    /// Portuguese, Russian and Turkish; English when none of the user's languages is among them.
    nonisolated static var androidPreferredLocalizations: [String] {
        let shipped = AndroidPlatform.languageTags.filter { tag in
            let language = tag.lowercased().split(separator: "-").first.map(String.init) ?? ""
            return ["en", "es", "fr", "ja", "ko", "pt", "ru", "tr", "zh"].contains(language)
        }
        return shipped.isEmpty ? ["en"] : shipped
    }
}
