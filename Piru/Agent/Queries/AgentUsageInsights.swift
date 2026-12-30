import Foundation
import SwiftData

/// `piru_get_usage_insights`: counts, the most-logged substances, co-use,
/// equivalence references and adherence over a window.
@MainActor
enum AgentUsageInsights {
    private enum Limits {
        static let nameLength = 120
        static let topSubstances = 15
        static let coUsePairs = 10
        /// Days of adherence returned, newest last.
        static let adherenceDays = 14
    }

    /// The tables the equivalence references are read against, as the
    /// converter screens name them.
    private enum Sources {
        static let benzodiazepines = "Ashton Manual, Table 1"
        static let opioids = "CDC 2022 reference factors. Individual response varies."
    }

    private static let ranges: [(name: String, range: UsageTimeRange)] = [
        ("7d", .sevenDays), ("30d", .thirtyDays), ("90d", .ninetyDays), ("1y", .oneYear), ("all", .all),
    ]

    nonisolated struct Input: Codable, Equatable, Sendable {
        var range: String?
        var substance: String?
    }

    nonisolated struct RouteCount: Codable, Equatable, Sendable {
        let route: String
        let doseCount: Int
    }

    nonisolated struct SubstanceRow: Codable, Equatable, Sendable {
        let substance: String
        let doseCount: Int
        /// The doses expressed in the substance's common dose: 2.5 is two and a half common doses.
        let commonDoses: Double?
        /// Sum of the measured doses in milligrams; absent when any could not be converted.
        let totalMg: Double?
        let unknownAmountCount: Int
        let dosesPerWeek: Double
        let routes: [RouteCount]
    }

    nonisolated struct CoUse: Codable, Equatable, Sendable {
        let substanceA: String
        let substanceB: String
        /// Journal days on which both were logged.
        let days: Int
        /// Journal days on which either was logged.
        let unionDays: Int
    }

    nonisolated struct BenzodiazepineReference: Codable, Equatable, Sendable {
        let substance: String
        let doseMg: Double?
        let equivalentDiazepamMg: Double?
        let text: String?
        let isCited: Bool
        /// The table the figure agrees with; absent for an uncited row.
        let source: String?
    }

    nonisolated struct OpioidReference: Codable, Equatable, Sendable {
        let substance: String
        /// `linear`, `nonlinear`, `transdermal` or `excluded`. Only a linear row has a factor.
        let convertibility: String
        let morphineMgPerMg: Double?
        /// Why no factor is given, for every row that is not linear.
        let unconvertibleReason: String?
        let source: String
    }

    nonisolated struct AdherenceDay: Codable, Equatable, Sendable {
        let date: Date
        /// `complete`, `partial`, `missed` or `no_data`.
        let status: String
        let taken: Int
        let scheduled: Int
        let morningTaken: Int?
        let morningScheduled: Int?
        let eveningTaken: Int?
        let eveningScheduled: Int?
    }

    nonisolated struct AdherenceItem: Codable, Equatable, Sendable {
        let medication: String
        let taken: Int
        let scheduled: Int
    }

    nonisolated struct Adherence: Codable, Equatable, Sendable {
        let days: [AdherenceDay]
        let items: [AdherenceItem]
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let range: String
        let windowStart: Date?
        let truncatedByPolicy: Bool
        let doseCount: Int
        let sessionCount: Int
        let activeDays: Int
        let averagePerDay: Double
        let uniqueSubstances: Int
        let topSubstances: [SubstanceRow]
        let coUsePairs: [CoUse]
        let benzodiazepineEquivalents: [BenzodiazepineReference]?
        let opioidEquivalents: [OpioidReference]?
        let adherence: Adherence?
    }

    static let tool = AgentTool(
        "piru_get_usage_insights",
        title: "Usage over a window",
        description: """
        Counts over a window of the journal: doses, sessions, active days, the most-logged substances with \
        their totals and routes, which substances were logged on the same days, the reference equivalences \
        for the benzodiazepines and opioids in the window, and how the scheduled medications were taken. \
        Counts describe the record; they are not a judgment of it.
        """,
        scopes: [.insights],
        input: [
            .optional("range", .oneOf(ranges.map(\.name)), "Default 30d. Cut to the grant's lookback."),
            .optional("substance", .text(Limits.nameLength), "Count this substance alone."),
        ],
        output: [
            .required("range", .oneOf(ranges.map(\.name))),
            .optional("windowStart", .dateTime),
            .required("truncatedByPolicy", .boolean, "The grant's lookback cut the range that was asked for."),
            .required("doseCount", .anyInteger),
            .required("sessionCount", .anyInteger),
            .required("activeDays", .anyInteger, "Journal days with at least one dose."),
            .required("averagePerDay", .anyNumber),
            .required("uniqueSubstances", .anyInteger),
            .required("topSubstances", .list(.object([
                .required("substance", .anyString),
                .required("doseCount", .anyInteger),
                .optional("commonDoses", .anyNumber, "The doses expressed in the substance's common dose."),
                .optional("totalMg", .anyNumber, "Absent when any measured dose could not be converted to milligrams."),
                .required("unknownAmountCount", .anyInteger),
                .required("dosesPerWeek", .anyNumber),
                .required("routes", .list(.object([.required("route", .anyString), .required("doseCount", .anyInteger)]))),
            ]))),
            .required("coUsePairs", .list(.object([
                .required("substanceA", .anyString),
                .required("substanceB", .anyString),
                .required("days", .anyInteger),
                .required("unionDays", .anyInteger),
            ]))),
            .optional("benzodiazepineEquivalents", .list(.object([
                .required("substance", .anyString),
                .optional("doseMg", .anyNumber),
                .optional("equivalentDiazepamMg", .anyNumber),
                .optional("text", .anyString, "The reference's own wording."),
                .required("isCited", .boolean, "Whether the figure agrees with the cited table. Tables disagree; the figure is approximate."),
                .optional("source", .anyString),
            ])), "The catalog's diazepam-equivalence reference for each benzodiazepine in the window."),
            .optional("opioidEquivalents", .list(.object([
                .required("substance", .anyString),
                .required("convertibility", .anyString),
                .optional("morphineMgPerMg", .anyNumber, "Oral morphine milligrams per 1 mg. Only a linear opioid has one."),
                .optional("unconvertibleReason", .anyString),
                .required("source", .anyString),
            ])), "The catalog's morphine-equivalence reference for each opioid in the window."),
            .optional("adherence", .object([
                .required("days", .list(.object([
                    .required("date", .dateTime),
                    .required("status", .oneOf(["complete", "partial", "missed", "no_data"])),
                    .required("taken", .anyInteger),
                    .required("scheduled", .anyInteger),
                    .optional("morningTaken", .anyInteger),
                    .optional("morningScheduled", .anyInteger),
                    .optional("eveningTaken", .anyInteger),
                    .optional("eveningScheduled", .anyInteger),
                ]))),
                .required("items", .list(.object([
                    .required("medication", .anyString),
                    .required("taken", .anyInteger),
                    .required("scheduled", .anyInteger),
                ]))),
            ]), "The scheduled medications over the last days of the window. Absent when none is scheduled."),
        ],
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> Output {
        let chosen = ranges.first { $0.name == input.range } ?? ranges[1]
        var canonical: String?
        if let name = input.substance { canonical = try await call.resolve(name).substance.name }
        try call.checkpoint()

        let requested = chosen.range.days.map { call.now.addingTimeInterval(-Double($0) * 86_400) }
        let window = call.window(since: requested)
        let all = call.entries(in: window)
        let entries = canonical.map { name in all.filter { (SubstanceLibrary.lookup($0.substance)?.name ?? $0.substance) == name } } ?? all

        // The engine runs over exactly the rows read, as their whole journal:
        // no figure it returns can draw on a dose older than the window.
        // Places and tags are never read here: no figure below shows them.
        let snapshot = UsageJournalSnapshot.resolve(entries: entries, context: nil, places: false, tags: false)
        let calendar = Calendar.current
        let result = await compute(snapshot, calendar: calendar, now: call.now, start: window.since)
        let windowDays = max(1, (window.since ?? entries.first?.timestamp).map { call.now.timeIntervalSince($0) / 86_400 } ?? 1)
        let names = Set(entries.map { SubstanceLibrary.lookup($0.substance)?.name ?? $0.substance })

        return Output(
            range: chosen.name,
            windowStart: window.since,
            truncatedByPolicy: window.truncatedByPolicy,
            doseCount: result.entryCount,
            sessionCount: Set(entries.compactMap { $0.session?.id }).count,
            activeDays: Set(entries.map { $0.journalDay(in: calendar) }).count,
            averagePerDay: (Double(entries.count) / windowDays).agentNumber,
            uniqueSubstances: names.count,
            topSubstances: topSubstances(result, snapshot: snapshot, entries: entries, windowDays: windowDays),
            coUsePairs: result.coUse.prefix(Limits.coUsePairs).compactMap { pair in
                guard result.substances.indices.contains(pair.firstIndex), result.substances.indices.contains(pair.secondIndex) else {
                    return nil
                }
                return CoUse(
                    substanceA: result.substances[pair.firstIndex].name, substanceB: result.substances[pair.secondIndex].name,
                    days: pair.days, unionDays: pair.unionDays,
                )
            },
            benzodiazepineEquivalents: benzodiazepines(in: names).agentNonEmpty,
            opioidEquivalents: opioids(in: names).agentNonEmpty,
            adherence: canonical == nil ? adherence(all, call: call, window: window, calendar: calendar) : nil,
        )
    }

    @concurrent
    private nonisolated static func compute(
        _ snapshot: UsageJournalSnapshot, calendar: Calendar, now: Date, start: Date?,
    ) async -> UsageAnalyticsResult {
        UsageAnalytics.compute(
            entries: snapshot.entries, substances: snapshot.substances, range: .all, calendar: calendar, now: now,
            journalStart: start,
        )
    }

    private static func topSubstances(
        _ result: UsageAnalyticsResult, snapshot: UsageJournalSnapshot, entries: [DoseEntry], windowDays: Double,
    ) -> [SubstanceRow] {
        // Milligram totals per row of the result (a brand is its own row),
        // through each substance's own units.
        let rows = Dictionary(
            snapshot.entries.compactMap { row in row.entryID.map { ($0, row.substanceIndex) } },
            uniquingKeysWith: { first, _ in first },
        )
        var totals: [Int: (mg: Double, convertible: Bool, unknown: Int)] = [:]
        for entry in entries {
            guard let row = rows[entry.id] else { continue }
            let substance = SubstanceLibrary.lookup(entry.substance)
            var total = totals[row] ?? (0, true, 0)
            if entry.isUnknownDose {
                total.unknown += 1
            } else if let mg = (substance?.quantity(of: entry) ?? entry.quantity)?.milligrams {
                total.mg += mg
            } else {
                total.convertible = false
            }
            totals[row] = total
        }
        let routes = RouteOfAdministration.allCases
        return result.routes.rows.sorted { $0.total > $1.total }.prefix(Limits.topSubstances).compactMap { row in
            guard result.substances.indices.contains(row.substanceIndex) else { return nil }
            let ref = result.substances[row.substanceIndex]
            let total = totals[row.substanceIndex]
            return SubstanceRow(
                substance: ref.name,
                doseCount: row.total,
                commonDoses: row.commonTotal?.agentValue,
                totalMg: total.flatMap { $0.convertible && $0.mg > 0 ? $0.mg.agentValue : nil },
                unknownAmountCount: total?.unknown ?? 0,
                dosesPerWeek: (Double(row.total) / windowDays * 7).agentNumber,
                routes: row.byRoute.compactMap { split in
                    routes.indices.contains(split.routeIndex)
                        ? RouteCount(route: routes[split.routeIndex].rawValue, doseCount: split.count) : nil
                },
            )
        }
    }

    private static func benzodiazepines(in names: Set<String>) -> [BenzodiazepineReference] {
        let wanted = Set(names.map { $0.lowercased() })
        return SubstanceStore.shared.benzoEquivalences().filter { wanted.contains($0.name.lowercased()) }.map {
            BenzodiazepineReference(
                substance: $0.name, doseMg: $0.equivalent.doseMg?.agentValue,
                equivalentDiazepamMg: $0.equivalent.equivalentDiazepamMg?.agentValue,
                text: $0.equivalent.displayText, isCited: $0.equivalent.isCited,
                source: $0.equivalent.isCited ? Sources.benzodiazepines : nil,
            )
        }
    }

    private static func opioids(in names: Set<String>) -> [OpioidReference] {
        let wanted = Set(names.map { $0.lowercased() })
        return SubstanceStore.shared.opioidEquivalences().filter { wanted.contains($0.name.lowercased()) }.map {
            OpioidReference(
                substance: $0.displayName, convertibility: $0.convertibility.rawValue,
                morphineMgPerMg: $0.convertibility == .linear ? $0.mmePerMg?.agentValue : nil,
                // The resource's key is its English wording, the language agents are answered in.
                unconvertibleReason: $0.unconvertibleReason?.key,
                source: Sources.opioids,
            )
        }
    }

    /// How the scheduled medications were taken on the last days of the
    /// window, today last.
    private static func adherence(
        _ entries: [DoseEntry], call: AgentCall, window: AgentCall.Window, calendar: Calendar,
    ) -> Adherence? {
        let items = ((try? call.context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []).filter { !$0.isAsNeeded }
        guard !items.isEmpty else { return nil }
        let today = calendar.journalDay(for: call.now)
        let opens = AdherenceCalculator.scheduleOpens(for: items, entries: Array(entries.reversed()), now: call.now, calendar: calendar)
        var days: [AdherenceDay] = []
        var perItem: [String: (taken: Int, scheduled: Int)] = [:]
        var order: [String] = []
        for offset in (0 ..< Limits.adherenceDays).reversed() {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            // A day that began before the window is left out: part of it is unread.
            if let since = window.since, calendar.journalDayStart(of: day) < since { continue }
            let adherence = AdherenceCalculator.adherence(
                for: day, entries: entries, dailyItems: items, calendar: calendar, scheduleOpens: opens,
                allEntries: entries, now: call.now,
            )
            days.append(AdherenceDay(
                date: day, status: name(of: adherence.status), taken: adherence.takenCount, scheduled: adherence.totalCount,
                morningTaken: adherence.halves?.morningTaken, morningScheduled: adherence.halves?.morningTotal,
                eveningTaken: adherence.halves?.eveningTaken, eveningScheduled: adherence.halves?.eveningTotal,
            ))
            for item in adherence.items {
                let title = item.item.productName?.agentNonEmpty ?? item.item.substance
                if perItem[title] == nil { order.append(title) }
                let sum = perItem[title] ?? (0, 0)
                perItem[title] = (sum.taken + item.takenCount, sum.scheduled + item.totalCount)
            }
        }
        guard !days.isEmpty else { return nil }
        return Adherence(
            days: days,
            items: order.map { AdherenceItem(medication: $0, taken: perItem[$0]?.taken ?? 0, scheduled: perItem[$0]?.scheduled ?? 0) },
        )
    }

    private static func name(of status: AdherenceStatus) -> String {
        switch status {
        case .complete: "complete"
        case .partial: "partial"
        case .missed: "missed"
        case .noData: "no_data"
        }
    }
}

nonisolated extension Array {
    /// The array, or `nil` when it is empty.
    var agentNonEmpty: [Element]? {
        isEmpty ? nil : self
    }
}
