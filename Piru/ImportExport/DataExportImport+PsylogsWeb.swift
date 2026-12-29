import Foundation
import SwiftData

// MARK: - Psylogs Web Codable Types

/// A backup from the web app at psylogs.substance.wiki (Settings ▸ Export
/// backup). Its `customUnits` and `settings` are not read: the web app converts
/// a dose logged in a custom unit before storing it, so every dose already
/// carries a plain amount and unit.
nonisolated struct PsylogsWebFile: Decodable {
    var doses: [PsylogsWebDose]
    var generalNotes: [PsylogsWebNote]

    private enum CodingKeys: String, CodingKey {
        case doses
        case generalNotes
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doses = try c.decode([PsylogsWebDose].self, forKey: .doses)
        generalNotes = try c.decodeIfPresent([PsylogsWebNote].self, forKey: .generalNotes) ?? []
    }
}

nonisolated struct PsylogsWebDose: Decodable {
    nonisolated struct Note: Decodable {
        var text: String
    }

    var substance: String
    /// `nil` when the file carries no amount.
    var amount: Double?
    var unit: String
    var route: String
    var timestamp: Date
    var tags: [String]
    var notes: [Note]
    /// What an experience names its doses by.
    var eventID: String?

    private enum CodingKeys: String, CodingKey {
        case substance
        case amount
        case unit
        case route
        case timestamp
        case tags
        case notes
        case eventID = "eventId"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        substance = try c.decode(String.self, forKey: .substance).trimmingCharacters(in: .whitespacesAndNewlines)
        amount = try c.decodeIfPresent(Double.self, forKey: .amount)
        let rawUnit = try (c.decodeIfPresent(String.self, forKey: .unit) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        unit = rawUnit.isEmpty ? "mg" : rawUnit
        route = try c.decodeIfPresent(String.self, forKey: .route) ?? ""
        timestamp = try PsylogsWebTime.decode(from: c, forKey: .timestamp)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        notes = try c.decodeIfPresent([Note].self, forKey: .notes) ?? []
        eventID = try c.decodeIfPresent(String.self, forKey: .eventID)
    }
}

/// A note of its own: free text, or an experience when ``experience`` is set.
nonisolated struct PsylogsWebNote: Decodable {
    nonisolated struct Experience: Decodable {
        nonisolated struct Event: Decodable {
            var eventId: String
        }

        var context: String
        /// `−`, `±`, `+` … `++++`.
        var rating: String?
        /// The doses it is about.
        var events: [Event]
        var observations: [Observation]

        private enum CodingKeys: String, CodingKey {
            case context
            case rating
            case events
            case observations
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            context = try c.decodeIfPresent(String.self, forKey: .context) ?? ""
            rating = try c.decodeIfPresent(String.self, forKey: .rating)
            events = try c.decodeIfPresent([Event].self, forKey: .events) ?? []
            observations = try c.decodeIfPresent([Observation].self, forKey: .observations) ?? []
        }
    }

    nonisolated struct Observation: Decodable {
        var description: String
        /// `nil` for one recorded without a time.
        var observedAt: Date?

        private enum CodingKeys: String, CodingKey {
            case description
            case observedAt
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            description = try c.decode(String.self, forKey: .description)
            observedAt = try c.decodeIfPresent(String.self, forKey: .observedAt).flatMap(PsylogsWebTime.date)
        }
    }

    var title: String
    var text: String
    var timestamp: Date
    var tags: [String]
    /// Set on notes the web app itself imported from a PsychonautWiki file,
    /// whose title is the experience's.
    var isFromJournalFile: Bool
    var experience: Experience?

    private enum CodingKeys: String, CodingKey {
        case title
        case text
        case timestamp
        case tags
        case experienceId
        case experience
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try (c.decodeIfPresent(String.self, forKey: .title) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        text = try (c.decodeIfPresent(String.self, forKey: .text) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        timestamp = try PsylogsWebTime.decode(from: c, forKey: .timestamp)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        isFromJournalFile = c.contains(.experienceId)
        experience = try c.decodeIfPresent(Experience.self, forKey: .experience)
    }

    /// The note as one text, its tags as hashtags. `title` is left out where
    /// the session already shows it.
    func body(besideTitle shown: String? = nil) -> String {
        let hashtags = tags.map { "#" + $0.split(whereSeparator: \.isWhitespace).joined(separator: "_") }.joined(separator: " ")
        return [title == shown ? "" : title, text, experience?.context ?? "", hashtags]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

private nonisolated enum PsylogsWebTime {
    static func decode<Key: CodingKey>(from container: KeyedDecodingContainer<Key>, forKey key: Key) throws -> Date {
        guard let date = try date(container.decode(String.self, forKey: key)) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Not a date and time")
        }
        return date
    }

    /// Reads what JavaScript's `Date` accepts from this app: an ISO 8601 moment,
    /// or the `2026-12-23T21:41` of a date field, which is local time. Held to
    /// the range and precision a millisecond timestamp has everywhere else.
    static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        let moment = fractional.date(from: text) ?? whole.date(from: text) ?? local(text)
        return moment.map { Date(ms: $0.msSince1970) }
    }

    private static func local(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

// MARK: - Psylogs Web Import

extension DataExportImport {
    /// Imports a psylogs.substance.wiki backup.
    ///
    /// An experience becomes the session of the doses it names, with its
    /// observations on the timeline. Every other dose is grouped by the usual
    /// clustering. A note written while one of those sessions was running joins
    /// its timeline, and any other note goes on its day's Diary page, so no
    /// note is dropped for having no dose near it. Onset, peak and offset times
    /// are left behind: a dose here has no field for them.
    @MainActor
    @discardableResult
    static func importPsylogsWeb(data: Data, context: ModelContext) throws -> ImportSummary {
        let file = try JSONDecoder().decode(PsylogsWebFile.self, from: data)
        var summary = ImportSummary()
        let doses = importPsylogsWebDoses(file.doses, context: context, summary: &summary)

        var looseNotes: [PsyLogTimedNote] = []
        var plainNotes: [PsylogsWebNote] = []
        var described: Set<UUID> = []
        for note in file.generalNotes {
            guard let experience = note.experience else {
                plainNotes.append(note)
                continue
            }
            let observations = experience.observations.map {
                PsyLogTimedNote(time: ($0.observedAt ?? note.timestamp).msSince1970, note: $0.description)
            }
            let members = experience.events.compactMap { doses.byEventID[$0.eventId] }
            let matched = members.lazy.compactMap(\.session).first
            // A session has one summary, so a second experience about the same
            // doses is a note on it.
            let isFirst = matched.map { !described.contains($0.id) } ?? true
            let account = note.body(besideTitle: note.title)
            let hadNote = matched?.note != nil
            guard let session = importedSession(
                doses: members.filter { $0.session == nil },
                matched: matched,
                title: isFirst && !note.title.isEmpty ? note.title : nil,
                note: isFirst && !account.isEmpty ? account : nil,
                context: context,
            ) else {
                plainNotes.append(note)
                looseNotes += observations
                continue
            }
            described.insert(session.id)
            if isFirst, !hadNote, session.note != nil { summary.notesImported += 1 }
            summary.notesImported += importTimedNotes(
                isFirst ? observations : [PsyLogTimedNote(time: note.timestamp.msSince1970, note: note.body())] + observations,
                into: session, context: context,
            )
            if let rating = experience.rating { rate(session, rating, at: note.timestamp, context: context) }
        }

        SessionService.assignUnassignedDoses(in: context)

        var timeline = PsylogsWebTimeline(doses.entries.compactMap(\.session))
        for note in plainNotes {
            guard let session = timeline.session(at: note.timestamp) else {
                summary.notesImported += addToDiary(note.body(), at: note.timestamp, context: context)
                continue
            }
            if note.isFromJournalFile, session.title == nil, !note.title.isEmpty { session.title = note.title }
            summary.notesImported += importTimedNotes(
                [PsyLogTimedNote(time: note.timestamp.msSince1970, note: note.body(besideTitle: session.title))],
                into: session, context: context,
            )
        }
        for note in looseNotes {
            if let session = timeline.session(at: Date(ms: note.time)) {
                summary.notesImported += importTimedNotes([note], into: session, context: context)
            } else {
                summary.notesImported += addToDiary(note.note, at: Date(ms: note.time), context: context)
            }
        }
        return summary
    }

    /// Adds the doses the journal does not hold yet. Returns every dose of the
    /// file as the journal has it, the ones it already held included.
    @MainActor
    private static func importPsylogsWebDoses(
        _ doses: [PsylogsWebDose], context: ModelContext, summary: inout ImportSummary,
    ) -> (entries: [DoseEntry], byEventID: [String: DoseEntry]) {
        var index = ImportedDoseIndex((try? context.fetch(FetchDescriptor<DoseEntry>())) ?? [])
        var added: [String: DoseEntry] = [:]
        var entries: [DoseEntry] = []
        var byEventID: [String: DoseEntry] = [:]
        // A missing amount is an unknown dose; a zero is no dose at all.
        for dose in doses {
            let validAmount = dose.amount.map { $0.isFinite && $0 > 0 } ?? true
            guard !dose.substance.isEmpty, validAmount else {
                summary.invalidSkipped += 1
                continue
            }
            let route = psylogsWebRoute(dose.route)
            let unit = ["ug", "mcg"].contains(dose.unit.lowercased()) ? "µg" : dose.unit
            let key = doseDedupKey(substance: dose.substance, timestamp: dose.timestamp, amount: dose.amount, unit: unit, route: route)
            let entry: DoseEntry
            switch index.claim(key) {
            case let .duplicate(stored):
                summary.duplicatesSkipped += 1
                guard let held = stored ?? added[key] else { continue }
                entry = held
            case .new:
                let notes = dose.notes.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                entry = DoseEntry(
                    substance: psylogsWebName(dose.substance),
                    amount: dose.amount ?? 0,
                    unit: unit,
                    route: route,
                    timestamp: dose.timestamp,
                    timeZoneIdentifier: nil,
                    notes: notes.isEmpty ? nil : notes.joined(separator: "\n"),
                    tags: dose.tags,
                    isUnknownDose: dose.amount == nil,
                )
                context.insert(entry)
                added[key] = entry
                summary.recordDose(substance: entry.substance, timestamp: entry.timestamp)
            }
            entries.append(entry)
            if let eventID = dose.eventID { byEventID[eventID] = entry }
        }
        return (entries, byEventID)
    }

    /// The library's spelling of a name the web app stored in lowercase. A
    /// brand or alias stays as written, because the form it names is read from
    /// it when the dose's identity resolves.
    @MainActor
    private static func psylogsWebName(_ name: String) -> String {
        guard let canonical = SubstanceLibrary.lookup(name)?.name, canonical.lowercased() == name.lowercased() else { return name }
        return canonical
    }

    /// The web app's own route words that ``RouteOfAdministration/from(string:)``
    /// does not know, before that parser.
    private static func psylogsWebRoute(_ name: String) -> RouteOfAdministration {
        switch name.trimmingCharacters(in: .whitespaces).lowercased() {
        case "ingested", "swallowed", "chewed": .oral
        case "snorted", "in": .insufflation
        case "vaporised", "vaped": .inhalation
        case "dissolved": .sublingual
        case "dermal", "applied": .transdermal
        case "intrarectal": .rectal
        case "intravenous-injection": .intravenous
        case "intramuscular-injection": .intramuscular
        case "subcutaneous-injection": .subcutaneous
        default: RouteOfAdministration.from(string: name)
        }
    }

    /// Puts an experience's rating on the session's summary, or on a note of
    /// its own when it has none. A rating already there stays.
    @MainActor
    private static func rate(_ session: Session, _ rating: String, at time: Date, context: ModelContext) {
        guard let level = ShulginScale.levels.first(where: { ShulginScale.glyph($0) == rating }) else { return }
        if let note = SessionNoteService.summaryNote(of: session) ?? session.notes?.first(where: { $0.timestamp == time }) {
            note.shulgin = note.shulgin ?? level
        } else {
            context.insert(SessionNote(timestamp: time, shulgin: level, session: session))
        }
    }

    /// Adds `text` to the Diary page of the day `time` falls in, below what the
    /// page says already, unless it is there from an earlier import. Returns
    /// the number of notes added.
    @MainActor
    private static func addToDiary(_ text: String, at time: Date, context: ModelContext) -> Int {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return 0 }
        let key = Diary.dayKey(for: time)
        guard let page = DiaryPages.page(for: key, in: context) else {
            let page = DiaryPage(dayKey: key, writtenAt: time)
            page.note = text
            context.insert(page)
            return 1
        }
        guard !"\n\n\(page.note)\n\n".contains("\n\n\(text)\n\n") else { return 0 }
        page.note = page.note.isEmpty ? text : "\(page.note)\n\n\(text)"
        return 1
    }
}

/// The sessions a file's doses are in, by when each was running.
@MainActor
private struct PsylogsWebTimeline {
    private let sessions: [Session]
    private var spans: [UUID: SessionClustering.OpenSession] = [:]

    init(_ sessions: [Session]) {
        self.sessions = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            .values.sorted { $0.startDate < $1.startDate }
    }

    /// The session a dose taken at `time` would have joined.
    mutating func session(at time: Date) -> Session? {
        guard let session = sessions.last(where: { $0.startDate <= time }) else { return nil }
        let span = spans[session.id] ?? SessionClustering.OpenSession(doses: session.orderedDoses.map(SessionService.clusterDose))
        spans[session.id] = span
        let moment = SessionClustering.Dose(timestamp: time, effectDurationMinutes: nil)
        return SessionClustering.placement(of: moment, into: span) == .join ? session : nil
    }
}
