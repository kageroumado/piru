import Foundation
import Testing
@testable import Piru

/// The aggregation behind Insights → Usage.
///
/// Every function under test is a pure `static` over explicit inputs, so none of
/// this needs a `ModelContainer`, a simulator, or the bundled substance DB — the
/// point of splitting `UsageAnalytics` out from the views.
///
/// The suites of each topic are nested here, in `UsageAnalyticsTests+<Topic>.swift`, and share these helpers.
@MainActor
@Suite("UsageAnalytics")
enum UsageAnalyticsTests {
    /// Fixed UTC gregorian calendar, Sunday-first, so weekday and week-of-year
    /// math is deterministic wherever the tests run.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func snapshot(
        substance: Int = 0,
        category: Int = 0,
        route: Int = 0,
        level: Int? = nil,
        commonDoses: Double? = nil,
        at timestamp: Date,
    ) -> UsageEntrySnapshot {
        UsageEntrySnapshot(
            substanceIndex: substance, categoryIndex: category, routeIndex: route,
            doseLevelIndex: level, commonDoses: commonDoses, timestamp: timestamp,
        )
    }

    static func bounds(_ start: Date, _ end: Date, previous: Bool = true) -> UsageAnalytics.Bounds {
        UsageAnalytics.Bounds(
            start: start, end: end,
            lengthDays: end.timeIntervalSince(start) / 86_400,
            hasPreviousPeriod: previous,
        )
    }
}
