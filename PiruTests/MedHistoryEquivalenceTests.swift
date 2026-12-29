import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Piru

/// The shortcuts the reminders and the Adherence screen take over the dose log,
/// each held against the full scan it replaces.
@MainActor
@Suite("MedHistory equivalence")
struct MedHistoryEquivalenceTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private let boundaryHour = 4

    private func moment(_ day: Int, _ hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func makeContext() throws -> ModelContext {
        try ModelContext(ModelContainer(
            for: Schema(PiruSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        ))
    }

    /// Two meds whose schedules read their history, and a journal of their doses
    /// and others: logged in four zones, out of order, with two pairs logged at
    /// one instant in different zones.
    private func journal() -> (items: [DailyDoseItem], entries: [DoseEntry]) {
        let weekly = DailyDoseItem(
            substance: "Semaglutide", amount: 0.5, route: .subcutaneous,
            frequency: .weekly, startDate: moment(1, 9), reminderTimesMinutes: [9 * 60], shiftsFromLastDose: true,
        )
        let everyDayAndHalf = DailyDoseItem(
            substance: "Doxycycline", amount: 100, startDate: moment(1, 8), reminderTimesMinutes: [8 * 60], intervalHours: 36,
        )
        let zones: [String?] = ["Europe/Paris", "America/Los_Angeles", "Asia/Tokyo", nil]
        var state: UInt64 = 0x2545_F491_4F6C_DD1D
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        var entries: [DoseEntry] = []
        for _ in 0 ..< 90 {
            let substance = ["Semaglutide", "Doxycycline", "Caffeine"][next(3)]
            let route: RouteOfAdministration = substance == "Semaglutide" ? .subcutaneous : .oral
            entries.append(DoseEntry(
                substance: substance, amount: 1, route: route,
                timestamp: moment(1 + next(28), next(24), minute: next(60)), timeZoneIdentifier: zones[next(4)],
            ))
        }
        for (substance, route, day) in [("Semaglutide", RouteOfAdministration.subcutaneous, 12), ("Doxycycline", .oral, 20)] {
            let instant = moment(day, 3, minute: 30)
            entries.append(DoseEntry(substance: substance, amount: 1, route: route, timestamp: instant, timeZoneIdentifier: "Asia/Tokyo"))
            entries.append(DoseEntry(
                substance: substance, amount: 1, route: route, timestamp: instant, timeZoneIdentifier: "America/Los_Angeles",
            ))
        }
        return ([weekly, everyDayAndHalf], entries)
    }

    /// The scan `isDue` and `hourlyDaySlotPlan` ran per call: every dose's journal
    /// day, filtered, the latest kept.
    private func oracle(
        _ item: DailyDoseItem, in entries: [DoseEntry], where accepts: (DoseEntry, Date) -> Bool,
    ) -> MedSchedule.LastDoseAnchor? {
        entries
            .filter { accepts($0, $0.journalDay(in: calendar, boundaryHour: boundaryHour))
                && AdherenceCalculator.entryMatches(entry: $0, item: item, products: [:])
            }
            .max { $0.timestamp < $1.timestamp }
            .map { MedSchedule.LastDoseAnchor(timestamp: $0.timestamp, timeZoneIdentifier: $0.timeZoneIdentifier) }
    }

    @Test
    func `A med's newest dose before or up to each day is the one the full scan finds`() {
        let (items, entries) = journal()
        let history = AdherenceCalculator.MedHistory(
            items: items, entries: entries, products: [:], calendar: calendar, boundaryHour: boundaryHour,
        )
        let now = moment(15, 13)
        for item in items {
            for offset in 0 ..< 32 {
                let day = calendar.startOfDay(for: moment(1 + offset, 12))
                let isToday = calendar.isJournalDayToday(day, now: now, boundaryHour: boundaryHour)
                #expect(
                    history.newest(of: item) { $0.journalDay < day }?.anchor
                        == oracle(item, in: entries) { _, entryDay in entryDay < day },
                    "\(item.substance) before \(day)",
                )
                #expect(
                    history.newest(of: item) { $0.journalDay <= day && !(isToday && $0.timestamp > now) }?.anchor
                        == oracle(item, in: entries) { entry, entryDay in entryDay <= day && !(isToday && entry.timestamp > now) },
                    "\(item.substance) up to \(day)",
                )
            }
        }
    }

    @Test
    func `A med's newest dose read a page at a time is the first match of the whole sorted log`() throws {
        let context = try makeContext()
        let (items, journalEntries) = journal()
        // Instants unique to the second, since the store orders a tie as it likes.
        var seen = Set<Date>()
        for entry in journalEntries where seen.insert(entry.timestamp).inserted {
            context.insert(entry)
        }
        for item in items {
            context.insert(item)
        }
        try context.save()
        let sorted = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))
        let matchers = items.map { AdherenceCalculator.MedMatcher($0, products: [:]) }
        let cutoff = calendar.startOfDay(for: moment(10, 12))
        let wanted: [(DoseEntry) -> Bool] = [
            { matchers[0].matches($0) },
            { matchers[1].matches($0) && $0.journalDay(in: calendar, boundaryHour: boundaryHour) < cutoff },
            { $0.substance == "Nothing logged" },
        ]
        for pageSize in [1, 3, 7, 1000] {
            let found = AdherenceCalculator.newestDoses(in: context, pageSize: pageSize, accepting: wanted)
            for (index, accepts) in wanted.enumerated() {
                #expect(found[index]?.id == sorted.first(where: accepts)?.id, "page \(pageSize), med \(index)")
            }
            let end = moment(18, 0)
            let bounded = AdherenceCalculator.newestDoses(in: context, through: end, pageSize: pageSize, accepting: wanted)
            for (index, accepts) in wanted.enumerated() {
                #expect(
                    bounded[index]?.id == sorted.first(where: { $0.timestamp <= end && accepts($0) })?.id,
                    "page \(pageSize), med \(index), through \(end)",
                )
            }
        }
    }

    @Test
    func `A reminder pending as planned stays, a changed one is added over itself, an unplanned one goes`() {
        func request(_ id: String, body: String = "Take it", hour: Int = 9, repeats: Bool = true) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = "Meds"
            content.body = body
            content.categoryIdentifier = "routine"
            content.userInfo = ["deepLink": "piru://meds"]
            return UNNotificationRequest(
                identifier: id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: hour, minute: 0), repeats: repeats),
            )
        }
        typealias Fingerprint = DoseNotificationManager.MedRequestFingerprint
        let interval = UNNotificationRequest(
            identifier: "e", content: request("e").content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false),
        )
        let pending = [request("a"), request("b"), request("c"), request("d"), interval, request("f")].map(Fingerprint.init)
        let planned = [
            request("a"), request("b", body: "Take two"), request("d", hour: 10), interval,
            request("f", repeats: false), request("g"), request("h"), request("h", hour: 11),
        ].map(Fingerprint.init)
        let changes = Fingerprint.changes(pending: pending, planned: planned)
        #expect(changes.add == ["b", "d", "e", "f", "g", "h"])
        #expect(changes.remove == ["c"])
        #expect(Fingerprint.changes(pending: [request("h", hour: 11)].map(Fingerprint.init), planned: planned).add.contains("h") == false)
    }

    @Test
    func `Tapping another day leaves the month as a fresh pass computes it`() {
        let now = moment(20, 13)
        let weekly = DailyDoseItem(
            substance: "Semaglutide", amount: 0.5, route: .subcutaneous,
            frequency: .weekly, startDate: moment(1, 9), reminderTimesMinutes: [9 * 60], shiftsFromLastDose: true,
        )
        let daily = DailyDoseItem(substance: "Caffeine", amount: 100, startDate: moment(1, 8), reminderTimesMinutes: [8 * 60])
        let entries = [
            DoseEntry(substance: "Semaglutide", amount: 0.5, route: .subcutaneous, timestamp: moment(3, 9)),
            DoseEntry(substance: "Semaglutide", amount: 0.5, route: .subcutaneous, timestamp: moment(11, 13)),
            DoseEntry(substance: "Caffeine", amount: 100, timestamp: moment(19, 8)),
            DoseEntry(substance: "Caffeine", amount: 100, timestamp: moment(20, 8)),
        ]
        let month = calendar.startOfDay(for: moment(1, 12))
        let tapped = AdherenceModel(now: now)
        tapped.recompute(
            entries: entries, dailyItems: [weekly, daily], occurrences: [],
            displayedMonth: month, weekAnchor: moment(18, 12), selectedDay: moment(20, 12), now: now,
        )
        for day in [12, 18, 4] {
            tapped.recompute(
                entries: entries, dailyItems: [weekly, daily], occurrences: [],
                displayedMonth: month, weekAnchor: moment(18, 12), selectedDay: moment(day, 12), now: now,
            )
            let fresh = AdherenceModel(now: now)
            fresh.recompute(
                entries: entries, dailyItems: [weekly, daily], occurrences: [],
                displayedMonth: month, weekAnchor: moment(18, 12), selectedDay: moment(day, 12), now: now,
            )
            #expect(tapped.selectedDaySnapshot == fresh.selectedDaySnapshot, "Nov \(day)")
            #expect(tapped.monthAdherence.map(\.status) == fresh.monthAdherence.map(\.status))
            #expect(tapped.monthAdherence.map(\.takenCount) == fresh.monthAdherence.map(\.takenCount))
            #expect(tapped.monthAdherence.map(\.totalCount) == fresh.monthAdherence.map(\.totalCount))
            #expect(tapped.adherenceByDay.mapValues(\.status) == fresh.adherenceByDay.mapValues(\.status))
        }
        // The shifted injection is due a week after the late one, Nov 18, beside the daily Caffeine;
        // Nov 15, on the start's cadence, holds the Caffeine alone.
        let nov18 = Calendar.current.startOfDay(for: moment(18, 12))
        let nov15 = Calendar.current.startOfDay(for: moment(15, 12))
        #expect(tapped.adherenceByDay[nov18]?.totalCount == 2)
        #expect(tapped.adherenceByDay[nov15]?.totalCount == 1)
    }

    /// The Insights calendar's cells read a shifting med's last dose from the
    /// whole journal, as the Adherence screen does, not from the cell's own day.
    @Test
    func `The Insights calendar finds a weekly med's last dose from the week before`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let calendar = Calendar.current
        let today = calendar.journalDay(for: .now)
        let med = try DailyDoseItem(
            substance: "Semaglutide", amount: 0.5, route: .subcutaneous, frequency: .weekly,
            startDate: #require(calendar.date(byAdding: .day, value: -10, to: today)), shiftsFromLastDose: true,
        )
        let lastWeek = try #require(calendar.date(byAdding: .day, value: -7, to: today))
        let entries = [DoseEntry(
            substance: "Semaglutide", amount: 0.5, route: .subcutaneous,
            timestamp: calendar.journalDayStart(of: lastWeek).addingTimeInterval(8 * 3_600),
        )]
        let model = InsightsModel()
        await model.recompute(entries: entries, dailyItems: [med], substanceColors: [], leavingOut: [])
        // On the start's cadence (10 and 3 days ago) today is not due; a week after the dose it is.
        let todayCell = try #require(model.monthCells.compactMap(\.self).first { $0.date == today })
        #expect(todayCell.totalCount == 1)
    }

    @Test
    func `A second reconcile after a med changes, with no dose logged, writes the new slots`() throws {
        let context = try makeContext()
        let med = DailyDoseItem(substance: "Caffeine", amount: 100, reminderTimesMinutes: [8 * 60])
        context.insert(med)
        try context.save()
        let now = Date.now
        RoutineOccurrenceService.reconcile(in: context, now: now)
        med.reminderTimesMinutes = [8 * 60, 20 * 60]
        try context.save()
        RoutineOccurrenceService.reconcileIfChanged(in: context, now: now)
        let today = Calendar.current.journalDay(for: now)
        let occurrences = try context.fetch(FetchDescriptor<RoutineOccurrence>(predicate: #Predicate { $0.dueDay == today }))
        #expect(occurrences.compactMap(\.slotMinutes).sorted() == [8 * 60, 20 * 60])
    }
}
