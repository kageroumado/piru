import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("DataExportImport — psylogs.substance.wiki")
@MainActor
struct PsylogsWebImportTests {
    /// Invented entries in the shape the web app's Export backup writes: one
    /// experience naming two doses, one dose on its own with a note written an
    /// hour in, and a note on a day with no doses.
    private static let file = """
    {"version":2,"exportedAt":"2026-12-23T21:00:00.000Z","customUnits":[],"settings":{"darkMode":"true"},
     "doses":[
      {"id":1,"eventId":"11111111-1111-4111-8111-111111111111","substance":"mdma","amount":100,"unit":"mg","route":"oral",
       "timestamp":"2026-05-01T20:00:00.000Z","tags":["party"],"originalInput":"100mg mdma oral",
       "onsetAt":"2026-05-01T20:40:00.000Z","notes":[{"id":"a","text":"with food","timestamp":"2026-05-01T20:01:00.000Z"},
       {"id":"b","text":"warm","timestamp":"2026-05-01T21:00:00.000Z"}]},
      {"id":2,"eventId":"22222222-2222-4222-8222-222222222222","substance":"ketamine","amount":30,"unit":"mg","route":"intranasal",
       "timestamp":"2026-05-01T22:00:00.000Z","notes":[]},
      {"id":3,"eventId":"33333333-3333-4333-8333-333333333333","substance":"caffeine","amount":100,"unit":"mg","route":"oral",
       "timestamp":"2026-06-10T09:00:00.000Z","notes":[]},
      {"id":4,"substance":"my own blend","amount":50,"unit":"ug","route":"snorted","timestamp":"2026-07-01T12:00:00Z"}],
     "generalNotes":[
      {"id":"n1","title":"Festival","text":"A lovely night.","timestamp":"2026-05-02T10:00:00.000Z","tags":["friends"],
       "experience":{"schemaVersion":1,"recordedAt":"2026-05-02T10:00:00.000Z","updatedAt":"2026-05-02T10:00:00.000Z",
        "context":"Outdoors","rating":"++",
        "events":[{"eventId":"11111111-1111-4111-8111-111111111111"},{"eventId":"22222222-2222-4222-8222-222222222222"}],
        "observations":[{"id":"o1","description":"Music felt close","observedAt":"2026-05-01T21:30:00.000Z"},
         {"id":"o2","description":"Undated one","observedAt":null}]}},
      {"id":"n2","title":"Morning","text":"Clear head.","timestamp":"2026-06-10T10:00:00.000Z"},
      {"id":"n3","title":"","text":"A quiet day.","timestamp":"2026-09-15T12:00:00.000Z","tags":["rest day"]}]}
    """

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContext(ModelContainer(for: Schema(PiruSchema.models), configurations: config))
    }

    private func imported(_ text: String = file, into context: ModelContext) throws {
        try DataExportImport.importJSON(data: Data(text.utf8), context: context)
    }

    private func dose(_ name: String, in context: ModelContext) throws -> DoseEntry {
        try #require(context.fetch(FetchDescriptor<DoseEntry>()).first { $0.substance.lowercased() == name })
    }

    @Test
    func `the backup is recognized and an empty one imports nothing`() throws {
        let data = Data(Self.file.utf8)
        #expect(try DataExportImport.classify(data) == .psylogsWeb)
        try DataExportImport.validate(data)

        let context = try makeContext()
        try imported(#"{"version":2,"doses":[],"generalNotes":[],"customUnits":[],"settings":{}}"#, into: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 0)
    }

    @Test
    func `doses keep their amount, route, time, tags and notes`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        try imported(into: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 4)

        let mdma = try dose("mdma", in: context)
        #expect(mdma.substance == "MDMA")
        #expect(mdma.amount == 100)
        #expect(mdma.route == .oral)
        #expect(mdma.tags == ["party"])
        #expect(mdma.notes == "with food\nwarm")
        #expect(mdma.timestamp == Date(timeIntervalSince1970: 1_777_665_600))
        #expect(try dose("ketamine", in: context).route == .insufflation)

        let blend = try dose("my own blend", in: context)
        #expect(blend.unit == "µg")
        #expect(blend.route == .insufflation)
    }

    @Test
    func `an experience becomes the session of its doses`() throws {
        let context = try makeContext()
        try imported(into: context)
        let session = try #require(try dose("mdma", in: context).session)
        #expect(try dose("ketamine", in: context).session?.id == session.id)
        #expect(session.title == "Festival")
        #expect(session.note == "A lovely night.\nOutdoors\n#friends")
        #expect(SessionNoteService.summaryNote(of: session)?.shulgin == 2)

        let observed = session.orderedNotes.filter { $0.kind == .observation }
        #expect(observed.map(\.text) == ["Music felt close", "Undated one"])
        #expect(observed.first?.timestamp == Date(timeIntervalSince1970: 1_777_671_000))
    }

    @Test
    func `a note joins the session it was written in, else its day in the Diary`() throws {
        let context = try makeContext()
        try imported(into: context)
        let session = try #require(try dose("caffeine", in: context).session)
        #expect(session.orderedNotes.map(\.text) == ["Morning\nClear head."])

        let pages = try context.fetch(FetchDescriptor<DiaryPage>())
        #expect(pages.map(\.note) == ["A quiet day.\n#rest_day"])
        #expect(pages.first?.dayKey == Diary.dayKey(for: Date(timeIntervalSince1970: 1_789_473_600)))
    }

    @Test
    func `importing twice adds nothing, and a Diary page keeps its own words`() throws {
        let context = try makeContext()
        let page = DiaryPage(dayKey: Diary.dayKey(for: Date(timeIntervalSince1970: 1_789_473_600)))
        page.note = "Mine."
        page.mood = 4
        context.insert(page)
        try imported(into: context)
        try imported(into: context)

        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 4)
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 3)
        #expect(try context.fetchCount(FetchDescriptor<SessionNote>()) == 4)
        #expect(try context.fetchCount(FetchDescriptor<DiaryPage>()) == 1)
        #expect(page.note == "Mine.\n\nA quiet day.\n#rest_day")
        #expect(page.mood == 4)
    }

    @Test
    func `two experiences about one dose both keep their text`() throws {
        let context = try makeContext()
        let experience = { (title: String) in
            #"{"title":"\#(title)","text":"\#(title) text","timestamp":"2026-05-02T10:00:00Z","experience":{"events":[{"eventId":"x"}]}}"#
        }
        let text = """
        {"doses":[{"eventId":"x","substance":"caffeine","amount":1,"unit":"mg","route":"oral","timestamp":"2026-05-01T20:00:00Z"}],
         "generalNotes":[\(experience("One")),\(experience("Two"))]}
        """
        try imported(text, into: context)
        try imported(text, into: context)
        let session = try #require(context.fetch(FetchDescriptor<Session>()).first)
        #expect(session.title == "One")
        #expect(session.note == "One text")
        #expect(session.orderedNotes.filter { $0.kind == .observation }.map(\.text) == ["Two\nTwo text"])
    }

    @Test
    func `times are read with an offset or as local time`() throws {
        let context = try makeContext()
        try imported("""
        {"doses":[{"substance":"offset","amount":1,"unit":"mg","route":"oral","timestamp":"2026-05-01T20:00:00.000+02:00"},
                  {"substance":"local","amount":1,"unit":"mg","route":"oral","timestamp":"2026-05-01T20:00"}]}
        """, into: context)
        #expect(try dose("offset", in: context).timestamp == Date(timeIntervalSince1970: 1_777_658_400))
        let local = try Calendar.current.dateComponents([.day, .hour, .minute], from: dose("local", in: context).timestamp)
        #expect(local == DateComponents(day: 1, hour: 20, minute: 0))
    }

    @Test
    func `a dose with no amount is unknown and a broken one stops the import by name`() throws {
        let context = try makeContext()
        try imported(#"{"doses":[{"substance":"a","unit":"mg","route":"oral","timestamp":"2026-05-01T20:00:00Z"}]}"#, into: context)
        #expect(try dose("a", in: context).isUnknownDose)

        let broken = """
        {"doses":[{"substance":"b","amount":1,"unit":"mg","route":"oral","timestamp":"2026-05-01T20:00:00Z"},
                  {"substance":"c","amount":1,"unit":"mg","route":"oral","timestamp":"yesterday"}]}
        """
        let error = #expect(throws: DecodingError.self) { try imported(broken, into: context) }
        #expect(try DataExportImport.importErrorMessage(for: #require(error)).contains("doses[1].timestamp"))
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
    }
}
