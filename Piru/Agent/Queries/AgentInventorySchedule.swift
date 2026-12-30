import Foundation
import SwiftData

/// `piru_get_inventory_and_schedule`: what is in stock and which scheduled
/// medications are due.
@MainActor
enum AgentInventorySchedule {
    private enum Limits {
        static let dueWindowHours = 1 ... 48
        static let defaultDueWindowHours = 12
        /// The run-out estimate reads a week of doses; a grant that reads
        /// less gets none.
        static let runOutDays = 7
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var includeEmpty: Bool?
        var dueWindowHours: Int?
    }

    nonisolated struct StockRow: Codable, Equatable, Sendable {
        let id: UUID
        let name: String
        let substance: String
        let quantity: Double
        let unit: String
        /// `ok`, `low` or `out`.
        let status: String
        let lowStockThreshold: Double?
        let dosesLeft: Int?
        /// From the last week's logged doses; absent with fewer than five days of them.
        let estimatedDaysLeft: Double?
    }

    nonisolated struct ScheduleRow: Codable, Equatable, Sendable {
        let medication: String
        let substance: String
        let amount: Double
        let unit: String
        let route: String
        let isAsNeeded: Bool
        let takenToday: Int?
        let scheduledToday: Int?
        /// Today's reminder times inside the window asked for.
        let upcoming: [Date]
    }

    nonisolated struct DueRow: Codable, Equatable, Sendable {
        let medication: String
        let substance: String
        let amount: Double
        let unit: String
        let route: String
        let dueAt: Date?
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let stock: [StockRow]
        let schedule: [ScheduleRow]
        let dueNow: [DueRow]
    }

    static let tool = AgentTool(
        "piru_get_inventory_and_schedule",
        title: "Stock and schedule",
        description: """
        The tracked stock (quantity, low or out, doses left, and days left at the last week's rate), the \
        scheduled medications with what was taken today, and the ones due now.
        """,
        scopes: [.inventory],
        input: [
            .optional("includeEmpty", .boolean, "Include items with nothing left. Default false."),
            .optional(
                "dueWindowHours", .integer(Limits.dueWindowHours),
                "How far ahead to list reminder times. Default \(Limits.defaultDueWindowHours).",
            ),
        ],
        output: [
            .required("stock", .list(.object([
                .required("id", .anyString),
                .required("name", .anyString),
                .required("substance", .anyString),
                .required("quantity", .anyNumber),
                .required("unit", .anyString),
                .required("status", .oneOf(["ok", "low", "out"])),
                .optional("lowStockThreshold", .anyNumber),
                .optional("dosesLeft", .anyInteger),
                .optional("estimatedDaysLeft", .anyNumber, "At the last week's logged rate. Absent with fewer than five days of doses."),
            ]))),
            .required("schedule", .list(.object([
                .required("medication", .anyString),
                .required("substance", .anyString),
                .required("amount", .anyNumber),
                .required("unit", .anyString),
                .required("route", .anyString),
                .required("isAsNeeded", .boolean),
                .optional("takenToday", .anyInteger),
                .optional("scheduledToday", .anyInteger),
                .required("upcoming", .list(.dateTime)),
            ]))),
            .required("dueNow", .list(.object([
                .required("medication", .anyString),
                .required("substance", .anyString),
                .required("amount", .anyNumber),
                .required("unit", .anyString),
                .required("route", .anyString),
                .optional("dueAt", .dateTime),
            ]))),
        ],
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) -> Output {
        let includeEmpty = input.includeEmpty ?? false
        let hours = input.dueWindowHours ?? Limits.defaultDueWindowHours
        let calendar = Calendar.current

        let readsAWeek = call.grant.maxLookbackDays.map { $0 >= Limits.runOutDays } ?? true
        if !readsAWeek { call.markRedacted(.lookback) }
        let items = ((try? call.context.fetch(FetchDescriptor<InventoryItem>())) ?? [])
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
        let stock = items.filter { includeEmpty || $0.currentQuantity > 0 }.map { item in
            StockRow(
                id: item.id,
                name: item.productName?.agentNonEmpty ?? item.substance,
                substance: SubstanceLibrary.lookup(item.substance)?.name ?? item.substance,
                quantity: item.currentQuantity.agentNumber,
                unit: item.unit,
                status: status(of: item),
                lowStockThreshold: item.lowStockThreshold?.agentValue,
                dosesLeft: InventoryMath.dosesLeft(for: item),
                estimatedDaysLeft: readsAWeek
                    ? InventoryMath.runOut(for: item, in: call.context, now: call.now)?.daysLeft.agentValue : nil,
            )
        }

        // Today's doses decide what was taken and what is due; today began
        // inside every lookback, which is a day at least.
        let today = calendar.journalDay(for: call.now)
        let todayEntries = call.entries(in: call.window(since: calendar.journalDayStart(of: today)))
        let meds = ((try? call.context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []).sorted { $0.sortOrder < $1.sortOrder }
        let opens = AdherenceCalculator.scheduleOpens(
            for: meds, entries: Array(todayEntries.reversed()), now: call.now, calendar: calendar,
        )
        let adherence = AdherenceCalculator.adherence(
            for: today, entries: todayEntries, dailyItems: meds, calendar: calendar, scheduleOpens: opens,
            allEntries: todayEntries, now: call.now,
        )
        let horizon = call.now.addingTimeInterval(Double(hours) * 3_600)
        let schedule = meds.map { med in
            let counted = adherence.items.first { $0.item === med }
            return ScheduleRow(
                medication: med.productName?.agentNonEmpty ?? med.substance,
                substance: SubstanceLibrary.lookup(med.substance)?.name ?? med.substance,
                amount: med.amount.agentNumber,
                unit: med.unit,
                route: med.route.rawValue,
                isAsNeeded: med.isAsNeeded,
                takenToday: counted?.takenCount,
                scheduledToday: counted?.totalCount,
                upcoming: med.reminderTimesMinutes
                    .map { AdherenceCalculator.slotDate(minutes: $0, on: today, calendar: calendar) }
                    .filter { $0 > call.now && $0 <= horizon }
                    .sorted(),
            )
        }
        let dueNow = DueNowSlot.derive(items: meds, todayEntries: todayEntries, now: call.now, calendar: calendar).map { slot in
            DueRow(
                medication: slot.item.productName?.agentNonEmpty ?? slot.item.substance,
                substance: SubstanceLibrary.lookup(slot.item.substance)?.name ?? slot.item.substance,
                amount: slot.item.amount.agentNumber,
                unit: slot.item.unit,
                route: slot.item.route.rawValue,
                dueAt: slot.dueDate,
            )
        }
        return Output(stock: stock, schedule: schedule, dueNow: dueNow)
    }

    private static func status(of item: InventoryItem) -> String {
        switch item.stockStatus {
        case .ok: "ok"
        case .low: "low"
        case .out: "out"
        }
    }
}
