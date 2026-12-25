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

    private struct TestStore {
        let container: ModelContainer
        let context: ModelContext
    }

    private func makeStore() throws -> TestStore {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
        return TestStore(container: container, context: ModelContext(container))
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

        let store = try makeStore()
        let context = store.context
        try imported(#"{"version":2,"doses":[],"generalNotes":[],"customUnits":[],"settings":{}}"#, into: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 0)
    }

    @Test
    func `doses keep their amount, route, time, tags and notes`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let store = try makeStore()
        let context = store.context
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
        let store = try makeStore()
        let context = store.context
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
        let store = try makeStore()
        let context = store.context
        try imported(into: context)
        let session = try #require(try dose("caffeine", in: context).session)
        #expect(session.orderedNotes.map(\.text) == ["Morning\nClear head."])

        let pages = try context.fetch(FetchDescriptor<DiaryPage>())
        #expect(pages.map(\.note) == ["A quiet day.\n#rest_day"])
        #expect(pages.first?.dayKey == Diary.dayKey(for: Date(timeIntervalSince1970: 1_789_473_600)))
    }

    @Test
    func `importing twice adds nothing, and a Diary page keeps its own words`() throws {
        let store = try makeStore()
        let context = store.context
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
    func `the summary counts what arrived, and nothing the second time`() throws {
        let store = try makeStore()
        let context = store.context
        let first = try DataExportImport.importJSON(data: Data(Self.file.utf8), context: context)
        #expect(first.dosesImported == 4)
        #expect(first.notesImported == 5)
        #expect(first.totalSkipped == 0)
        let second = try DataExportImport.importJSON(data: Data(Self.file.utf8), context: context)
        #expect(second.isEmpty)
        #expect(second.duplicatesSkipped == 4)
    }

    @Test
    func `two experiences about one dose both keep their text`() throws {
        let store = try makeStore()
        let context = store.context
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
        let store = try makeStore()
        let context = store.context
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
        let store = try makeStore()
        let context = store.context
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

    // swiftlint:disable line_length
    /// What the web app itself exported on 2026-12-24, from entries made up for
    /// this test. The last dose was logged as "2 cup", a custom unit of 80 mg.
    private static let exported = """
    {"version": 2, "exportedAt": "2026-12-24T21:37:23.706Z", "settings": {},
     "doses": [
      {"substance": "caffeine", "originalInput": "100mg caffeine oral", "amount": 100, "unit": "mg", "route": "oral", "timestamp": "2026-12-24T20:36:05.674Z", "tags": [], "eventId": "9d806164-6eb5-482c-a0a9-61e294ed044f", "substanceRef": {"authority": "drug.community", "catalogRevision": "41831c4383a50ef74ffcf19689351a50304cedd58531c199a817b4a6e88f2c30", "matchedLabel": "caffeine", "status": "resolved", "id": "68d51d4a-e744-59b9-8fc1-019415c6bc05", "method": "canonical"}, "notes": [{"id": "97fc1f1f-ca58-40f3-8923-93172b8e0355", "timestamp": "2026-12-24T21:36:50.689Z", "text": "with toast (made up)"}], "id": 1},
      {"substance": "lsd", "originalInput": "200ug lsd sublingual", "amount": 0.2, "unit": "mg", "route": "sublingual", "timestamp": "2026-12-24T21:21:07.746Z", "tags": [], "eventId": "51bc6bdc-f170-483b-badc-e1e7bbcc0cb7", "substanceRef": {"authority": "drug.community", "catalogRevision": "41831c4383a50ef74ffcf19689351a50304cedd58531c199a817b4a6e88f2c30", "matchedLabel": "lsd", "status": "resolved", "id": "9e71230c-b173-415f-b9d4-418d85740aa3", "method": "canonical"}, "notes": [], "id": 2},
      {"substance": "ketamine", "originalInput": "30mg ketamine nasal", "amount": 30, "unit": "mg", "route": "intranasal", "timestamp": "2026-12-24T21:36:09.826Z", "tags": [], "eventId": "43c2ff1d-bc19-429a-b799-6aba6a509397", "substanceRef": {"authority": "drug.community", "catalogRevision": "41831c4383a50ef74ffcf19689351a50304cedd58531c199a817b4a6e88f2c30", "matchedLabel": "ketamine", "status": "resolved", "id": "3b4aa99b-5300-567b-b389-ff4feb978dff", "method": "canonical"}, "notes": [], "id": 3},
      {"substance": "caffeine", "originalInput": "2 cup caffeine oral", "amount": 160, "unit": "mg", "route": "oral", "timestamp": "2026-12-24T21:37:21.658Z", "tags": [], "eventId": "ed84c54c-3a05-4b83-9afc-684309f1f408", "substanceRef": {"authority": "drug.community", "catalogRevision": "41831c4383a50ef74ffcf19689351a50304cedd58531c199a817b4a6e88f2c30", "matchedLabel": "caffeine", "status": "resolved", "id": "68d51d4a-e744-59b9-8fc1-019415c6bc05", "method": "canonical"}, "notes": [], "id": 4}],
     "generalNotes": [
      {"timestamp": "2026-12-24T21:36:54.258Z", "text": "Made-up general note.", "title": "Test note", "id": "67dab303-4bdc-496b-b6f2-b401cda270c6"},
      {"id": "6ff126e1-cebc-4aea-8451-4be769ffe14a", "title": "Invented evening", "text": "Made-up account.", "timestamp": "2026-12-24T21:36:00.000Z", "experience": {"schemaVersion": 1, "recordedAt": "2026-12-24T21:36:57.192Z", "updatedAt": "2026-12-24T21:36:57.192Z", "context": "At a desk", "rating": "++", "events": [{"eventId": "43c2ff1d-bc19-429a-b799-6aba6a509397", "capturedAt": "2026-12-24T21:36:57.192Z", "substance": "ketamine", "amount": 30, "unit": "mg", "route": "intranasal", "timestamp": "2026-12-24T21:36:09.826Z", "substanceRef": {"status": "resolved", "authority": "drug.community", "id": "3b4aa99b-5300-567b-b389-ff4feb978dff", "catalogRevision": "41831c4383a50ef74ffcf19689351a50304cedd58531c199a817b4a6e88f2c30", "matchedLabel": "ketamine", "method": "canonical"}}, {"eventId": "51bc6bdc-f170-483b-badc-e1e7bbcc0cb7", "capturedAt": "2026-12-24T21:36:57.192Z", "substance": "lsd", "amount": 0.2, "unit": "mg", "route": "sublingual", "timestamp": "2026-12-24T21:21:07.746Z", "substanceRef": {"status": "resolved", "authority": "drug.community", "id": "9e71230c-b173-415f-b9d4-418d85740aa3", "catalogRevision": "41831c4383a50ef74ffcf19689351a50304cedd58531c199a817b4a6e88f2c30", "matchedLabel": "lsd", "method": "canonical"}}], "observations": [{"id": "2e6f5e21-66b3-47e5-b134-41791aa25b77", "description": "Made-up observation", "observedAt": null, "timePrecision": "unknown", "certainty": "uncertain", "intensity": null, "effectRef": {"status": "unmapped"}}]}, "tags": []}],
     "customUnits": [
      {"name": "cup", "unitSingular": "cup", "unitPlural": "cups", "conversionFactor": 80, "conversionUnit": "mg", "substance": "Caffeine", "route": "", "note": "", "doseTiers": {"threshold": 0.4, "light": 2, "common": 4, "strong": 10, "heavy": 10}, "isEstimate": false, "archived": false, "id": "3aedacec-eb02-4446-b7bb-47304fbcd618", "createdAt": "2026-12-24T21:37:17.778Z", "updatedAt": "2026-12-24T21:37:17.778Z"}]}
    """
    // swiftlint:enable line_length

    @Test
    func `a file the web app wrote imports whole`() throws {
        let store = try makeStore()
        let context = store.context
        try imported(Self.exported, into: context)

        let doses = try context.fetch(FetchDescriptor<DoseEntry>()).sorted { $0.timestamp < $1.timestamp }
        #expect(doses.map(\.amount) == [100, 0.2, 30, 160])
        #expect(doses.map(\.unit) == ["mg", "mg", "mg", "mg"])
        #expect(doses.map(\.route) == [.oral, .sublingual, .insufflation, .oral])
        #expect(doses.first?.notes == "with toast (made up)")

        let evening = try #require(context.fetch(FetchDescriptor<Session>()).first { $0.title == "Invented evening" })
        #expect(evening.orderedDoses.map(\.amount) == [0.2, 30])
        #expect(evening.note == "Made-up account.\nAt a desk")
        #expect(SessionNoteService.summaryNote(of: evening)?.shulgin == 2)
        #expect(Set(evening.orderedNotes.filter { $0.kind == .observation }.map(\.text)) == ["Made-up observation", "Test note\nMade-up general note."])
        #expect(try context.fetchCount(FetchDescriptor<DiaryPage>()) == 0)
    }
}
