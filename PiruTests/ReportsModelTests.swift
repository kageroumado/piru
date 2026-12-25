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
    func `writeMarkdownFile writes UTF-8 markdown file with requested stem`() throws {
        let content = "# Session Report\n\nCaffeine 100 mg"
        let url = try #require(ReportsModel.writeMarkdownFile(content, stem: "piru-test-report"))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(url.lastPathComponent.hasPrefix("piru-test-report-"))
        #expect(url.pathExtension == "md")
        #expect(try String(contentsOf: url, encoding: .utf8) == content)
    }
}
