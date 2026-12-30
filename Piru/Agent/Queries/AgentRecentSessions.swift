import Foundation
import SwiftData

/// `piru_get_recent_sessions`: the latest sessions with their doses, and
/// their notes for a grant that may read notes.
@MainActor
enum AgentRecentSessions {
    private enum Limits {
        static let defaultCount = 10
        static let count = 1 ... 50
        static let days = 1 ... AgentGrant.lookbackDaysRange.upperBound
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var sinceDays: Int?
        var limit: Int?
        var includeMaintenance: Bool?
    }

    nonisolated struct SessionRow: Codable, Equatable, Sendable {
        let id: UUID
        let start: Date
        let lastDoseAt: Date?
        /// Every dose is a background medication.
        let isMaintenance: Bool
        let doses: [AgentDoseRow]
        let title: String?
        let summary: String?
        let notes: [AgentNoteRow]?
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let sessions: [SessionRow]
        /// The earliest moment this answer covers; absent when it covers all of the journal.
        let windowStart: Date?
        let truncatedByPolicy: Bool
    }

    static let tool = AgentTool(
        "piru_get_recent_sessions",
        title: "Recent sessions",
        description: """
        The most recent sessions, newest first, each with its doses. A session is a run of doses the journal \
        groups together. Titles, summaries and notes are included only for a grant with the notes scope.
        """,
        scopes: [.history],
        input: [
            .optional("sinceDays", .integer(Limits.days), "How many days back to read. Cut to the grant's lookback."),
            .optional("limit", .integer(Limits.count), "Sessions to return. Default \(Limits.defaultCount)."),
            .optional("includeMaintenance", .boolean, "Include sessions made only of background medications. Default false."),
        ],
        output: [
            .required("sessions", .list(.object([
                .required("id", .anyString),
                .required("start", .dateTime),
                .optional("lastDoseAt", .dateTime),
                .required("isMaintenance", .boolean),
                .required("doses", .list(AgentDoseRow.schema)),
                .optional("title", .anyString, "Needs the notes scope."),
                .optional("summary", .anyString, "Needs the notes scope."),
                .optional("notes", .list(AgentNoteRow.schema), "Needs the notes scope."),
            ]))),
            .optional("windowStart", .dateTime),
            .required("truncatedByPolicy", .boolean, "The grant's lookback cut the window that was asked for."),
        ],
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) -> Output {
        let requested = input.sinceDays.map { call.now.addingTimeInterval(-Double($0) * 86_400) }
        let window = call.window(since: requested)
        let notes = call.includesNotes()
        let places = call.includesPlaces()
        let vitals = notes && call.includes(.vitals, redacting: .vitals)
        let wanted = input.limit ?? Limits.defaultCount
        let includeMaintenance = input.includeMaintenance ?? false

        // A session is read when it started inside the window, so none of
        // its doses is older than the window.
        let until = window.until
        var descriptor: FetchDescriptor<Session> = if let since = window.since {
            FetchDescriptor(predicate: #Predicate { $0.startDate >= since && $0.startDate <= until })
        } else {
            FetchDescriptor(predicate: #Predicate { $0.startDate <= until })
        }
        descriptor.sortBy = [SortDescriptor(\.startDate, order: .reverse)]
        descriptor.fetchLimit = wanted
        let inWindow: (SessionNote) -> Bool = { note in
            note.timestamp <= until && window.since.map { note.timestamp >= $0 } != false
        }
        var rows: [SessionRow] = []
        // Empty and maintenance sessions are skipped, so the newest sessions
        // are read a page at a time until enough remain.
        while rows.count < wanted, let page = try? call.context.fetch(descriptor), !page.isEmpty {
            for session in page where rows.count < wanted {
                let doses = session.orderedDoses.filter { dose in
                    dose.timestamp <= until && window.since.map { dose.timestamp >= $0 } != false
                }
                guard !doses.isEmpty, includeMaintenance || !session.isMaintenance else { continue }
                rows.append(SessionRow(
                    id: session.id,
                    start: session.startDate,
                    lastDoseAt: doses.last?.timestamp,
                    isMaintenance: session.isMaintenance,
                    doses: doses.map { AgentDoseRow($0, notes: notes, places: places) },
                    title: notes ? session.title?.agentNonEmpty : nil,
                    summary: notes ? session.note?.agentNonEmpty : nil,
                    notes: notes ? session.orderedNotes.filter(inWindow).map { AgentNoteRow($0, vitals: vitals) } : nil,
                ))
            }
            descriptor.fetchOffset = (descriptor.fetchOffset ?? 0) + page.count
        }
        return Output(sessions: rows, windowStart: window.since, truncatedByPolicy: window.truncatedByPolicy)
    }
}

/// `piru_search_entries`: logged doses filtered by substance, route, time,
/// and, for a grant that may read notes, tag or note text.
@MainActor
enum AgentSearchEntries {
    private enum Limits {
        static let defaultCount = 50
        static let count = 1 ... 200
        static let nameLength = 120
        static let textLength = 200
        /// Rows read from the store for one search, whatever the filters.
        static let scan = 5_000
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var substance: String?
        var route: String?
        var since: Date?
        var until: Date?
        var tag: String?
        var text: String?
        var limit: Int?
        var order: String?
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let entries: [AgentDoseRow]
        let windowStart: Date?
        let truncatedByPolicy: Bool
        /// More rows matched than were returned.
        let hasMore: Bool
    }

    private static let orders = ["newest", "oldest"]

    static let tool = AgentTool(
        "piru_search_entries",
        title: "Search logged doses",
        description: """
        Logged doses that match every filter given, with amount, unit, route, time and dose tier. Filtering \
        by tag or note text needs the notes scope.
        """,
        scopes: [.history],
        input: [
            .optional("substance", .text(Limits.nameLength), "A substance, by any name the catalog knows."),
            .optional("route", AgentCall.routeSchema),
            .optional("since", .dateTime, "Earliest dose time. Cut to the grant's lookback."),
            .optional("until", .dateTime),
            .optional("tag", .text(Limits.nameLength), "Only doses carrying this tag. Needs the notes scope."),
            .optional("text", .text(Limits.textLength), "Only doses whose note contains this text. Needs the notes scope."),
            .optional("limit", .integer(Limits.count), "Rows to return. Default \(Limits.defaultCount)."),
            .optional("order", .oneOf(orders), "Default newest."),
        ],
        output: [
            .required("entries", .list(AgentDoseRow.schema)),
            .optional("windowStart", .dateTime),
            .required("truncatedByPolicy", .boolean, "The grant's lookback cut the window that was asked for."),
            .required("hasMore", .boolean),
        ],
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> Output {
        // A filter on notes is refused outright: answering it, even with
        // nothing, would say whether a tag or a phrase is in the journal.
        if input.tag != nil || input.text != nil { try call.require(.notes) }
        let route = try AgentCall.route(named: input.route)
        if let since = input.since, let until = input.until, since > until {
            throw AgentError.invalid("arguments.since must not be later than arguments.until.")
        }
        var canonical: String?
        if let name = input.substance { canonical = try await call.resolve(name).substance.name }
        try call.checkpoint()

        let window = call.window(since: input.since, until: input.until)
        let notes = call.includesNotes()
        let places = call.includesPlaces()
        let newestFirst = input.order != orders[1]
        let wanted = input.limit ?? Limits.defaultCount

        var matches = call.entries(in: window, limit: Limits.scan, newestFirst: newestFirst)
        if let canonical {
            matches = matches.filter { SubstanceLibrary.lookup($0.substance)?.name ?? $0.substance == canonical }
        }
        if let route { matches = matches.filter { $0.route == route } }
        if let tag = input.tag?.trimmingCharacters(in: .whitespaces).lowercased(), !tag.isEmpty {
            matches = matches.filter { $0.tags.contains { $0.lowercased() == tag } }
        }
        if let text = input.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
            matches = matches.filter { $0.notes?.localizedCaseInsensitiveContains(text) == true }
        }
        return Output(
            entries: matches.prefix(wanted).map { AgentDoseRow($0, notes: notes, places: places) },
            windowStart: window.since,
            truncatedByPolicy: window.truncatedByPolicy,
            hasMore: matches.count > wanted,
        )
    }
}
