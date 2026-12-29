import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("ReportsModel")
struct ReportsModelTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    private func makeSession(
        in context: ModelContext,
        substance: String,
        at timestamp: Date,
        noteText: String? = nil,
    ) -> Session {
        let session = Session(startDate: timestamp)
        context.insert(session)
        let entry = DoseEntry(substance: substance, amount: 10, timestamp: timestamp)
        entry.session = session
        context.insert(entry)
        if let noteText {
            SessionNoteService.add(to: session, timestamp: timestamp.addingTimeInterval(1_800), text: noteText)
        }
        return session
    }

    @Test
    func `By Date mode scopes sessions, markdown, and trip reports without selecting sessions in Latest`() async throws {
        let context = try makeContext()
        let cal = Calendar.current
        let day1 = cal.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))
        let inRangeTime = day1.addingTimeInterval(14 * 3_600)
        let outOfRangeTime = day1.addingTimeInterval(-10 * 86_400)

        let recent = makeSession(in: context, substance: "Caffeine", at: inRangeTime, noteText: "Clear and steady")
        let old = makeSession(in: context, substance: "L-Theanine", at: outOfRangeTime, noteText: "Older session")
        try context.save()

        let sessions = [recent, old]
        let entries = sessions.flatMap(\.orderedDoses)

        let model = ReportsModel()
        model.mode = .byDate
        // Both endpoints set to midnight of day1 — byDateBounds must still include 14:00 that day.
        model.customStart = day1
        model.customEnd = day1
        model.recompute(sessions: sessions, entries: entries)

        #expect(model.hasScope)
        #expect(model.selectedSessions.isEmpty)
        #expect(model.scopedSessions(from: sessions).map(\.id) == [recent.id])
        #expect(model.sessionsWithNotes(in: sessions).map(\.id) == [recent.id])

        let markdown = await model.exportMarkdown(sessions: sessions, colors: [])
        #expect(markdown.contains("Caffeine"))
        #expect(!markdown.contains("L-Theanine"))

        let tripReport = model.exportTripReports(sessions: sessions)
        #expect(tripReport.contains("Clear and steady"))
        #expect(!tripReport.contains("Older session"))
    }

    @Test
    func `Latest mode exports only explicitly selected sessions and respects substance filter`() async throws {
        let context = try makeContext()
        let t1 = Date(timeIntervalSince1970: 1_750_100_000)
        let t2 = t1.addingTimeInterval(86_400)

        let first = makeSession(in: context, substance: "Caffeine", at: t1)
        let second = makeSession(in: context, substance: "Modafinil", at: t2, noteText: "Focused")
        try context.save()

        let sessions = [second, first]
        let entries = sessions.flatMap(\.orderedDoses)

        let model = ReportsModel()
        model.mode = .latest
        model.toggleSession(first.id)
        model.recompute(sessions: sessions, entries: entries)

        #expect(model.scopedSessions(from: sessions).map(\.id) == [first.id])
        #expect(model.sessionsWithNotes(in: sessions).isEmpty)
        #expect(model.exportTripReports(sessions: sessions).isEmpty)

        let markdown = await model.exportMarkdown(sessions: sessions, colors: [])
        #expect(markdown.contains("Caffeine"))
        #expect(!markdown.contains("Modafinil"))
    }

    @Test
    func `Latest starts with the newest session selected, and a cleared selection stays cleared`() throws {
        let context = try makeContext()
        let t1 = Date(timeIntervalSince1970: 1_750_100_000)
        let older = makeSession(in: context, substance: "Caffeine", at: t1)
        let newest = makeSession(in: context, substance: "Modafinil", at: t1.addingTimeInterval(86_400))
        try context.save()

        let sessions = [newest, older]
        let entries = sessions.flatMap(\.orderedDoses)
        let model = ReportsModel()
        model.recompute(sessions: sessions, entries: entries)
        #expect(model.selectedSessions.isEmpty, "By Date selects nothing")

        model.mode = .latest
        model.recompute(sessions: sessions, entries: entries)
        #expect(model.selectedSessions == [newest.id])
        #expect(model.hasScope)

        model.deselectAllSessions()
        model.recompute(sessions: sessions, entries: entries)
        #expect(model.selectedSessions.isEmpty)
    }

    @Test
    func `Markdown export is each scoped session's report in scope order, filtered by substance`() async throws {
        let context = try makeContext()
        let t1 = Date(timeIntervalSince1970: 1_750_100_000)

        let first = makeSession(in: context, substance: "Caffeine", at: t1, noteText: "Awake")
        let second = makeSession(in: context, substance: "Modafinil", at: t1.addingTimeInterval(86_400))
        let third = makeSession(in: context, substance: "L-Theanine", at: t1.addingTimeInterval(2 * 86_400))
        let extra = DoseEntry(substance: "Caffeine", amount: 50, timestamp: t1.addingTimeInterval(2 * 86_400 + 600))
        extra.session = third
        context.insert(extra)
        try context.save()

        let sessions = [third, second, first]
        let model = ReportsModel()
        model.mode = .latest
        model.toggleSession(first.id)
        model.toggleSession(third.id)
        model.recompute(sessions: sessions, entries: sessions.flatMap(\.orderedDoses))
        model.toggleSubstance("L-Theanine")
        #expect(model.substanceFilter == ["Caffeine"])

        // Each scoped session's own report, in scope order.
        let reports = [third, first].compactMap { session in
            SessionStateExport.build(
                from: session.orderedDoses.filter { model.isSubstanceIncluded($0.substance) },
                colors: [], notes: session.orderedNotes,
            )?.markdown()
        }
        #expect(reports.count == 2)

        let markdown = await model.exportMarkdown(sessions: sessions, colors: [])
        #expect(markdown == reports.joined(separator: "\n\n---\n\n"))
        #expect(markdown.contains("Awake"))
        #expect(!markdown.contains("Modafinil"))
        #expect(!markdown.contains("L-Theanine"))
    }

    @Test
    func `By Date scopes a session by any live dose in range, wherever it lies among the session's doses`() throws {
        let context = try makeContext()
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))
        let nextDay = try #require(cal.date(byAdding: .day, value: 1, to: day))

        // In range through one dose among four; the relationship array is unordered.
        let straddling = makeSession(in: context, substance: "Caffeine", at: day.addingTimeInterval(-3_600))
        for offset in [12 * 3_600.0, 30 * 3_600.0, -2 * 86_400.0] {
            let entry = DoseEntry(substance: "Caffeine", amount: 10, timestamp: day.addingTimeInterval(offset))
            entry.session = straddling
            context.insert(entry)
        }
        let before = makeSession(in: context, substance: "L-Theanine", at: day.addingTimeInterval(-1))
        let after = makeSession(in: context, substance: "Modafinil", at: nextDay)
        let lastInstant = makeSession(in: context, substance: "Melatonin", at: nextDay.addingTimeInterval(-0.5))
        // Its one dose in range is deleted, so no live dose is in range.
        let emptied = makeSession(in: context, substance: "Nicotine", at: day.addingTimeInterval(-86_400))
        let deleted = DoseEntry(substance: "Nicotine", amount: 2, timestamp: day.addingTimeInterval(3_600))
        deleted.session = emptied
        context.insert(deleted)
        try context.save()
        context.delete(deleted)

        let sessions = [after, lastInstant, straddling, before, emptied]
        let model = ReportsModel()
        model.mode = .byDate
        model.customStart = day
        model.customEnd = day

        let bounds = model.byDateBounds
        let bySortedDoses = sessions.filter { session in
            session.orderedDoses.contains { $0.timestamp >= bounds.start && $0.timestamp <= bounds.end }
        }
        let scoped = model.scopedSessions(from: sessions).map(\.id)
        #expect(scoped == bySortedDoses.map(\.id))
        #expect(scoped == [lastInstant.id, straddling.id])
    }

    @Test
    func `The notes count equals a fresh count after each change of scope, sessions, notes and doses`() throws {
        let context = try makeContext()
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))
        let noon = day.addingTimeInterval(12 * 3_600)

        let noted = makeSession(in: context, substance: "Caffeine", at: noon, noteText: "Clear")
        let plain = makeSession(in: context, substance: "Modafinil", at: noon.addingTimeInterval(3_600))
        let older = makeSession(
            in: context, substance: "L-Theanine", at: noon.addingTimeInterval(-10 * 86_400), noteText: "Calm",
        )
        try context.save()

        let model = ReportsModel()
        model.mode = .byDate
        model.customStart = day
        model.customEnd = day

        func expectCount(_ expected: Int, in sessions: [Session], _ step: String) {
            #expect(model.sessionsWithNotesCount(in: sessions) == expected, "\(step)")
            #expect(model.sessionsWithNotes(in: sessions).count == expected, "\(step), counted fresh")
            #expect(model.sessionsWithNotesCount(in: sessions) == expected, "\(step), asked again")
        }

        let all = [plain, noted, older]
        expectCount(1, in: all, "one day")

        // The same number of sessions, another session among them.
        expectCount(1, in: [older, noted], "two sessions, one in range with notes")
        expectCount(0, in: [older, plain], "two sessions, none in range with notes")
        expectCount(1, in: all, "every session again")

        model.customStart = day.addingTimeInterval(-11 * 86_400)
        expectCount(2, in: all, "wider range")

        model.mode = .latest
        expectCount(0, in: all, "Latest, nothing selected")
        model.toggleSession(older.id)
        expectCount(1, in: all, "Latest, one selected with notes")
        model.toggleSession(plain.id)
        expectCount(1, in: all, "Latest, one more selected without notes")

        SessionNoteService.add(to: plain, timestamp: noon.addingTimeInterval(5_400), text: "Late note")
        expectCount(2, in: all, "a note added")

        model.mode = .byDate
        model.customStart = day
        expectCount(2, in: all, "one day, two sessions with notes")

        let dose = try #require(noted.orderedDoses.first)
        dose.timestamp = day.addingTimeInterval(-5 * 86_400)
        DoseLogService.shared.changed()
        expectCount(1, in: all, "a dose moved out of range")
    }

    @Test
    func `writeMarkdownFile writes UTF-8 markdown file with requested stem`() throws {
        let content = "# Session Report\n\nCaffeine 100 mg"
        let url = try #require(ReportsModel.writeMarkdownFile(content, stem: "piru-test-report"))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(url.lastPathComponent.hasPrefix("piru-test-report-"))
        #expect(url.pathExtension == "md")
        #expect(try String(contentsOf: url, encoding: .utf8) == content)
    }
}
