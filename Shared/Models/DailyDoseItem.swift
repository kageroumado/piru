import Foundation
import SwiftData

// MARK: - Dose Frequency

/// Declaration order is the schedule pickers' order (`allCases`): the
/// day-based cadences, then weeks, then months. Persistence goes through
/// `rawValue`, so reordering cases is safe.
nonisolated enum DoseFrequency: String, Codable, CaseIterable, Identifiable {
    case daily
    case everyOtherDay
    /// Every N days, N stored in ``DailyDoseItem/frequencyIntervalDays``.
    /// `everyOtherDay` stays its own case so rows saved before this one keep
    /// their rawValue; an older binary reading "everyNDays" falls back to
    /// `.daily` through ``DailyDoseItem/frequency``'s `?? .daily`.
    case everyNDays
    case specificDays
    case weekly
    case biweekly
    case monthly

    var id: String {
        rawValue
    }

    var displayName: LocalizedStringResource {
        switch self {
        case .daily: "Daily"
        case .everyOtherDay: "Every other day"
        case .weekly: "Weekly"
        case .biweekly: "Every 2 weeks"
        case .monthly: "Monthly"
        case .specificDays: "Specific days"
        case .everyNDays: "Custom interval"
        }
    }

    /// The day count between doses for the fixed-offset cadences; `nil` for
    /// daily, monthly and specific weekdays, which are not a fixed offset.
    /// `.everyNDays` reads the item's own count, clamped to
    /// ``DoseFrequency/intervalRange``.
    func intervalDays(custom: Int) -> Int? {
        switch self {
        case .everyOtherDay: 2
        case .weekly: 7
        case .biweekly: 14
        case .everyNDays: min(max(custom, Self.intervalRange.lowerBound), Self.intervalRange.upperBound)
        case .daily, .monthly, .specificDays: nil
        }
    }

    /// Whether the cadence counts its due days from the med's start date
    /// (every N days, weekly, monthly), which is then the first day it is due.
    /// Daily and specific weekdays read the calendar alone.
    var countsFromStartDate: Bool {
        switch self {
        case .everyOtherDay, .everyNDays, .weekly, .biweekly, .monthly: true
        case .daily, .specificDays: false
        }
    }

    /// The day counts the custom-interval stepper offers.
    static let intervalRange: ClosedRange<Int> = 2 ... 90

    /// The count a new custom-interval schedule starts at.
    static let defaultIntervalDays = 3

    var shortLabel: LocalizedStringResource {
        switch self {
        case .daily: "Daily"
        case .everyOtherDay: "Every 2 days"
        case .weekly: "Weekly"
        case .biweekly: "Every 2 weeks"
        case .monthly: "Monthly"
        case .specificDays: "Custom days"
        case .everyNDays: "Custom interval"
        }
    }
}

// MARK: - JSON-backed lists

/// A JSON-encoded `[Int]` attribute as last decoded, with the bytes it came from. A read
/// decodes again only when the bytes differ, whichever path wrote them: the property's
/// setter, sync, an import or a backup restore.
nonisolated struct DecodedIntList: Sendable {
    let source: Data
    /// `nil` when the bytes are not a JSON `[Int]`.
    let value: [Int]?

    /// `data` decoded, reusing `cache` while it holds these bytes.
    static func decode(_ data: Data, cache: inout Self?) -> [Int]? {
        if let cache, cache.source == data { return cache.value }
        let value = try? JSONDecoder().decode([Int].self, from: data)
        cache = Self(source: data, value: value)
        return value
    }
}

// MARK: - Model

/// A recurring medication or supplement scheduled on a fixed cadence.
///
/// SwiftData `@Model` shared across the main Piru app, the Home Screen widget
/// (`PiruWidget`), and the Lock Screen Live Activity extension
/// (`PiruLiveActivityExtension`).
///
/// ## Schedule Storage
/// - ``frequency`` is exposed as a ``DoseFrequency`` enum but persisted via
///   ``frequencyRaw`` (a `String`) so the column survives Swift-level renames.
/// - ``frequencyDays`` is exposed as `[Int]` but persisted via
///   ``frequencyDaysData`` (JSON-encoded `Data`). Arrays of value types are
///   awkward to model across SwiftData and our extension targets; JSON
///   storage keeps the schema flat and portable.
///
/// ## Schema Migration Note
/// All persisted properties have default values (e.g. `frequencyRaw`,
/// `frequencyDaysData`, `category`, `startDate`) so new fields can be added
/// non-destructively as the model evolves. When introducing a new field,
/// always supply a default so existing user data migrates without prompting.
@Model
final class DailyDoseItem {
    // Every daily-dose surface (settings, quick-log, the item form) fetches sorted by `sortOrder`.
    #Index<DailyDoseItem>([\.sortOrder])

    /// Stable identity for sync across devices. Defaulted and non-unique for lightweight
    /// migration; `StoreRecovery.backfillDuplicateEntryIDs` uniquifies pre-existing rows.
    var syncID: UUID = UUID()

    /// The substance's display name.
    var substance: String
    /// Quantity of one dose in ``unit``.
    var amount: Double
    /// Unit of measure for ``amount`` (e.g. `"mg"`, `"µg"`).
    var unit: String
    /// Route of administration; persisted as `rawValue` (a `String`).
    var route: RouteOfAdministration
    /// User-defined ordering within the daily list.
    var sortOrder: Int
    /// Optional category label used to group items in the UI.
    var category: String = ""

    /// The PSID identity this daily item resolves to, so its "logged today" check
    /// joins a matching dose by identity rather than a lowercased name — a
    /// "Concerta" daily item then matches a dose logged as Methylphenidate XR,
    /// which a name join never could. All `nil` for an item created before PSID
    /// (name join, as before) until the backfill resolves its ``substance``
    /// string. `productName` keeps the literal word the item was saved under.
    /// Additive optionals — a free lightweight migration.
    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    var productName: String?

    /// When `true`, doses logged from this medication are *background*: they
    /// never open or extend a recreational session (they fold into the current
    /// session if one is active, otherwise form a quiet maintenance session that
    /// renders as a compact "Medications" row). Stamped onto each logged
    /// ``DoseEntry/isBackgroundMed``. Defaults `false`, so meds behave like any
    /// other dose unless the user opts in. See ``SessionClustering``.
    var isBackgroundMed: Bool = false

    // Meds redesign — all additive with
    // defaults, so a pure lightweight migration. Dormant until the My Meds hub
    // ships, except adherence, which reads ``reminderTimesMinutes`` for
    // per-time expectations and ``isAsNeeded`` to exclude PRN meds.

    /// JSON-encoded backing storage for ``reminderTimesMinutes`` — same idiom
    /// as ``frequencyDaysData`` (a raw `[Int]` attribute traps SwiftData when
    /// the model is built in the test process).
    var reminderTimesMinutesData: Data = Data()
    /// Per-med reminder master (replaces the routine-level `remind` once the
    /// hub ships). Only meaningful when ``reminderTimesMinutes`` is non-empty.
    var remind: Bool = true
    /// Opt-in AlarmKit alarm delivery on iOS for this med's scheduled reminders.
    /// Defaults `false`; ignored on macOS, Android, quiet meds, and as-needed items.
    var useAlarm: Bool = false
    /// JSON-encoded backing storage for ``askAgainOverrideMinutes``.
    var askAgainOverrideData: Data?
    /// Quiet tier: collapses into one "Supplements" row in checklists, shares
    /// one grouped reminder per time-of-day, and stays off the timeline
    /// graphs. Still fully counted by adherence. Supplements default in at
    /// creation (by library category); user-overridable per med.
    var isQuiet: Bool = false
    /// As-needed (PRN) schedule: no reminder times, no adherence expectation,
    /// never "missed". Shown in the hub's "As Needed" group.
    var isAsNeeded: Bool = false
    /// Optional PRN daily cap ("up to N× daily") surfaced to the cumulative
    /// dose warning engine. Only meaningful while ``isAsNeeded`` is `true`.
    var maxPerDay: Int?
    /// Optional earliest time for a daily time-window schedule (minutes from
    /// midnight). Only meaningful while ``cutoffMinutes`` is non-nil; `nil`
    /// means the window opens at the start of the journal day.
    var windowStartMinutes: Int?
    /// Latest administration time for a daily time-window schedule (minutes
    /// from midnight). When non-nil (and not as-needed), the med operates in
    /// time-window mode rather than fixed reminder times.
    var cutoffMinutes: Int?
    /// Lead time in minutes before ``cutoffMinutes`` for a conditional
    /// pre-cutoff reminder (e.g. 15, 30, 60, 120), sent only if still unlogged
    /// and unskipped today.
    var preCutoffReminderMinutes: Int?
    /// Hourly interval cadence ("Every N hours", e.g. 4, 6, 8, 12). When
    /// non-nil and positive (and not as-needed), the med runs on an hourly
    /// interval schedule rather than a day-based cadence.
    var intervalHours: Int?
    /// When `true` on an interval schedule (hourly or day-based interval), the
    /// next due time is anchored to `lastLoggedTimestamp + interval` so a late
    /// dose shifts the next due time and reminder forward.
    var shiftsFromLastDose: Bool = false

    /// Hourly interval bounds offered by the schedule stepper.
    static let intervalHoursRange: ClosedRange<Int> = 1 ... 72
    /// Default interval when switching a med to Every N hours.
    static let defaultIntervalHours = 8

    /// Whether this med runs on an every-N-hours schedule.
    var isHourlyInterval: Bool {
        !isAsNeeded && (intervalHours ?? 0) > 0
    }

    /// Whether this med runs on a daily cutoff window rather than fixed times.
    var hasDailyWindow: Bool {
        !isAsNeeded && !isHourlyInterval && cutoffMinutes != nil
    }

    /// Whether this med's cadence is an interval that can shift from the last logged dose.
    var supportsShiftingInterval: Bool {
        guard !isAsNeeded else { return false }
        return isHourlyInterval || frequency.intervalDays(custom: frequencyIntervalDays) != nil
    }

    /// Whether this med actively shifts its next due time from the last logged dose.
    var usesShiftingInterval: Bool {
        shiftsFromLastDose && supportsShiftingInterval
    }

    /// Interval length in seconds for an hourly or day-based interval schedule; `nil` otherwise.
    var effectiveIntervalSeconds: TimeInterval? {
        guard !isAsNeeded else { return nil }
        if let hours = intervalHours, hours > 0 {
            return TimeInterval(hours) * 3_600
        }
        if let days = frequency.intervalDays(custom: frequencyIntervalDays) {
            return TimeInterval(days) * 86_400
        }
        return nil
    }

    /// Whether this med has at least one active reminder trigger configured.
    var hasConfiguredReminder: Bool {
        guard !isAsNeeded, remind else { return false }
        if hasDailyWindow {
            return preCutoffReminderMinutes != nil
        }
        if isHourlyInterval {
            return true
        }
        return !reminderTimesMinutes.isEmpty
    }

    /// Daily reminder times as minutes from midnight (480 = 8:00), 0–N
    /// entries — one med with a morning dose and an afternoon booster is ONE
    /// item with two times. Empty = no reminders (the hub's "Anytime" group).
    /// Adherence expects `max(1, count)` dose slots per due day.
    var reminderTimesMinutes: [Int] {
        get { DecodedIntList.decode(reminderTimesMinutesData, cache: &reminderTimesDecoded) ?? [] }
        set { reminderTimesMinutesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// ``reminderTimesMinutes`` as last decoded, keyed by its bytes.
    @Transient private var reminderTimesDecoded: DecodedIntList? = nil

    /// Per-med Ask Again override: `nil` = follow the global default
    /// (`NotificationPreferences.askAgainDefaultMinutes`), `[]` = opted out,
    /// otherwise the re-ask cadence in minutes after each reminder time.
    var askAgainOverrideMinutes: [Int]? {
        get { askAgainOverrideData.flatMap { DecodedIntList.decode($0, cache: &askAgainDecoded) } }
        set { askAgainOverrideData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    /// ``askAgainOverrideMinutes`` as last decoded, keyed by its bytes.
    @Transient private var askAgainDecoded: DecodedIntList? = nil

    // Schedule

    /// Backing storage for ``frequency``. Prefer reading/writing ``frequency``.
    var frequencyRaw: String = DoseFrequency.daily.rawValue
    /// JSON-encoded backing storage for ``frequencyDays``. Prefer reading/writing ``frequencyDays``.
    var frequencyDaysData: Data = Data()
    /// The N of an every-N-days schedule (``DoseFrequency/everyNDays``);
    /// read only for that cadence. Defaulted so stores written before it
    /// existed migrate lightweight.
    var frequencyIntervalDays: Int = DoseFrequency.defaultIntervalDays
    /// First day the schedule should be considered active.
    var startDate: Date = Date.distantPast

    /// Recurrence cadence; computed view over ``frequencyRaw``.
    var frequency: DoseFrequency {
        get { DoseFrequency(rawValue: frequencyRaw) ?? .daily }
        set { frequencyRaw = newValue.rawValue }
    }

    /// Weekday indices used when ``frequency`` is `.specificDays`.
    ///
    /// Encoded using Foundation's `Calendar` weekday convention:
    /// `1 = Sunday, 2 = Monday, …, 7 = Saturday`. Values are JSON-encoded into
    /// ``frequencyDaysData`` for SwiftData portability across extension targets.
    var frequencyDays: [Int] {
        get { DecodedIntList.decode(frequencyDaysData, cache: &frequencyDaysDecoded) ?? [] }
        set { frequencyDaysData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// ``frequencyDays`` as last decoded, keyed by its bytes.
    @Transient private var frequencyDaysDecoded: DecodedIntList? = nil

    /// The cadence's short label with this item's own count in it
    /// ("Every 5 days"); every other cadence reads its fixed
    /// ``DoseFrequency/shortLabel``.
    var frequencyShortLabel: String {
        if let hours = intervalHours, hours > 0 {
            return String(localized: "Every \(hours) hours")
        }
        if frequency == .everyNDays {
            let days = frequency.intervalDays(custom: frequencyIntervalDays) ?? frequencyIntervalDays
            return String(localized: "Every \(days) days")
        }
        return String(localized: frequency.shortLabel)
    }

    init(
        substance: String,
        amount: Double,
        unit: String = "mg",
        route: RouteOfAdministration = .oral,
        sortOrder: Int = 0,
        category: String = "",
        frequency: DoseFrequency = .daily,
        frequencyDays: [Int] = [],
        frequencyIntervalDays: Int = DoseFrequency.defaultIntervalDays,
        startDate: Date = .distantPast,
        isBackgroundMed: Bool = false,
        substanceUID: String? = nil,
        isomer: String? = nil,
        releaseForm: String? = nil,
        saltForm: String? = nil,
        productName: String? = nil,
        reminderTimesMinutes: [Int] = [],
        remind: Bool = true,
        useAlarm: Bool = false,
        isQuiet: Bool = false,
        isAsNeeded: Bool = false,
        maxPerDay: Int? = nil,
        windowStartMinutes: Int? = nil,
        cutoffMinutes: Int? = nil,
        preCutoffReminderMinutes: Int? = nil,
        intervalHours: Int? = nil,
        shiftsFromLastDose: Bool = false,
    ) {
        self.substance = substance
        self.amount = amount
        self.unit = unit
        self.route = route
        self.sortOrder = sortOrder
        self.category = category
        self.frequencyRaw = frequency.rawValue
        self.frequencyDaysData = (try? JSONEncoder().encode(frequencyDays)) ?? Data()
        self.frequencyIntervalDays = frequencyIntervalDays
        self.startDate = startDate
        self.isBackgroundMed = isBackgroundMed
        self.substanceUID = substanceUID
        self.isomer = isomer
        self.releaseForm = releaseForm
        self.saltForm = saltForm
        self.productName = productName
        self.reminderTimesMinutesData = (try? JSONEncoder().encode(reminderTimesMinutes)) ?? Data()
        self.remind = remind
        self.useAlarm = useAlarm
        self.isQuiet = isQuiet
        self.isAsNeeded = isAsNeeded
        self.maxPerDay = maxPerDay
        self.windowStartMinutes = windowStartMinutes
        self.cutoffMinutes = cutoffMinutes
        self.preCutoffReminderMinutes = preCutoffReminderMinutes
        self.intervalHours = intervalHours
        self.shiftsFromLastDose = shiftsFromLastDose
    }

    /// This daily item's substance-identity key — joined against a dose's
    /// ``DoseEntry/identityKey`` for the "logged today" check. See
    /// ``QuickLogDose/identityKey``.
    var identityKey: String {
        QuickLogDose.identityKey(
            substanceUID: substanceUID, substance: substance,
            isomer: isomer, releaseForm: releaseForm, saltForm: saltForm,
        )
    }
}

// MARK: - Logging a med

extension DoseEntry {
    /// A dose of `item` as the med is saved: its product word ("Concerta") and
    /// every identity facet, so the dose is the product the med names rather
    /// than the bare molecule. The one construction every med-logging path
    /// uses: My Meds, Log Medications, and the Today's Meds widget.
    /// `slotMinutes` is the reminder slot the dose was checked off for
    /// (``DoseEntry/medSlotMinutes``).
    convenience init(medication item: DailyDoseItem, timestamp: Date, slotMinutes: Int? = nil, displayNameSnapshot: String? = nil) {
        self.init(
            substance: item.substance,
            amount: item.amount,
            unit: item.unit,
            route: item.route,
            saltForm: item.saltForm,
            isomer: item.isomer,
            releaseForm: item.releaseForm,
            productName: item.productName,
            substanceUID: item.substanceUID,
            displayNameSnapshot: displayNameSnapshot,
            timestamp: timestamp,
            medSlotMinutes: slotMinutes,
            isBackgroundMed: item.isBackgroundMed,
        )
    }
}

// MARK: - Routine

/// A named set of daily-dose items — "Pre-workout", "Night" — staged together
/// from one pill on the Log screen, with an optional time of day and a
/// repeating reminder.
///
/// Items join a routine by ``DailyDoseItem/category`` `== name` (string-keyed
/// like `SubstanceColor`; no SwiftData relationship, so the schema stays flat
/// and portable across the widget targets). Renaming a routine must cascade
/// the new name to its items' `category`.
@Model
final class DoseRoutine {
    @Attribute(.unique) var name: String
    /// User-defined position in the Routines list and the Log screen pills.
    var sortOrder: Int = 0
    /// Optional time of day as minutes from midnight (420 = 7:00). Drives
    /// pill ordering and, when ``remind`` is on, the daily reminder.
    var timeMinutes: Int?
    /// Schedule a repeating daily reminder notification at ``timeMinutes``.
    var remind: Bool = false
    /// Which life of this record's key it is, counted by sync: it rises when the record is made again
    /// after a deletion, so the new one takes an id of its own (``SyncGenerational``).
    var syncGeneration: Int = 0
    /// JSON-encoded backing storage for ``followUpMinutes`` — same idiom as
    /// ``DailyDoseItem/frequencyDaysData`` (a raw `[Int]` attribute traps
    /// SwiftData when the model is built in the test process).
    var followUpMinutesData: Data = Data()

    /// Snooze-style re-asks after the ``remind`` notification: minutes past
    /// ``timeMinutes`` for each follow-up ("still need to log?"). Empty = no
    /// follow-ups. Only meaningful while ``remind`` is on.
    var followUpMinutes: [Int] {
        get { DecodedIntList.decode(followUpMinutesData, cache: &followUpDecoded) ?? [] }
        set { followUpMinutesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// ``followUpMinutes`` as last decoded, keyed by its bytes.
    @Transient private var followUpDecoded: DecodedIntList? = nil

    init(name: String, sortOrder: Int = 0, timeMinutes: Int? = nil, remind: Bool = false) {
        self.name = name
        self.sortOrder = sortOrder
        self.timeMinutes = timeMinutes
        self.remind = remind
    }
}
