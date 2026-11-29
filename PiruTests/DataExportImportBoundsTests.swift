import Foundation
import SwiftData
import Testing
@testable import Piru

/// In-memory ModelContainer with the full Piru schema; see the note on the
/// helper of the same name in `DataExportImportTests.swift`.
private func makeTestContainer() throws -> ModelContainer {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
}

// MARK: - Timestamps

@Suite("DataExportImport — timestamp bounds")
@MainActor
struct DataExportImportTimestampBoundsTests {
    private static let upper = Date.distantFuture
    private static let lower = Date.distantPast

    @Test
    func `A time in range converts to milliseconds and back unchanged`() {
        #expect(Date(timeIntervalSince1970: 1_700_000_000.5).msSince1970 == 1_700_000_000_500)
        #expect(Date(timeIntervalSince1970: -1.5).msSince1970 == -1_500)
        #expect(Date(ms: 1_700_000_000_500).timeIntervalSince1970 == 1_700_000_000.5)
        #expect(Date(ms: 0).timeIntervalSince1970 == 0)
    }

    @Test
    func `A time past Int64 milliseconds reads as the nearest end`() {
        #expect(Date(timeIntervalSince1970: Double(Int64.max) / 1_000).msSince1970 == .max)
        #expect(Date(timeIntervalSince1970: 1e300).msSince1970 == .max)
        #expect(Date(timeIntervalSince1970: -1e300).msSince1970 == .min)
        #expect(Date(timeIntervalSince1970: .infinity).msSince1970 == .max)
        #expect(Date(timeIntervalSince1970: .nan).msSince1970 == .max)
    }

    @Test
    func `A file's timestamp past distantPast or distantFuture lands on it`() {
        #expect(Date(ms: .max) == Self.upper)
        #expect(Date(ms: .min) == Self.lower)
        #expect(Date(ms: Self.upper.msSince1970 + 1) == Self.upper)
        #expect(Date(ms: Self.lower.msSince1970) == Self.lower)
    }

    /// `.distantPast` is how a med says it has no start date, which the
    /// adherence and tolerance schedules read.
    @Test
    func `A med with no start date keeps none through export and import`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try CustomSubstanceStore.forTesting(context: ModelContext(makeTestContainer()))
        context.insert(DailyDoseItem(substance: "Magnesium", amount: 200, unit: "mg", route: .oral, sortOrder: 0))
        let exported = try DataExportImport.exportJSON(context: context, customStore: customStore)

        let fresh = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: exported, context: fresh, customStore: customStore)
        #expect(try fresh.fetch(FetchDescriptor<DailyDoseItem>()).first?.startDate == .distantPast)
    }

    @Test
    func `A favorite dated Int64.max imports, and the journal still exports`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try CustomSubstanceStore.forTesting(context: ModelContext(makeTestContainer()))
        let file = Data("""
        { "piruExportVersion": 1, "favorites": [{ "substance": "Caffeine", "createdAt": \(Int64.max) }] }
        """.utf8)
        try DataExportImport.importJSON(data: file, context: context, customStore: customStore)

        let favorite = try #require(try context.fetch(FetchDescriptor<FavoriteSubstance>()).first)
        #expect(favorite.createdAt == Self.upper)
        let exported = try DataExportImport.exportJSON(context: context, customStore: customStore)
        try DataExportImport.validate(exported)
    }

    /// A row already in the store with a date `Int64` milliseconds cannot hold
    /// must not stop the journal exporting.
    @Test
    func `A stored date past Int64 milliseconds exports and imports back in range`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try CustomSubstanceStore.forTesting(context: ModelContext(makeTestContainer()))
        let favorite = FavoriteSubstance(substance: "Caffeine")
        favorite.createdAt = Date(timeIntervalSince1970: Double(Int64.max) / 1_000)
        context.insert(favorite)
        let session = Session(startDate: Date(timeIntervalSince1970: -1e300))
        context.insert(session)

        let exported = try DataExportImport.exportJSON(context: context, customStore: customStore)
        let decoded = try JSONDecoder().decode(PiruFile.self, from: exported)
        #expect(decoded.favorites.first?.createdAt == .max)
        #expect(decoded.sessions.first?.startDate == .min)

        let fresh = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: exported, context: fresh, customStore: customStore)
        #expect(try fresh.fetch(FetchDescriptor<FavoriteSubstance>()).first?.createdAt == Self.upper)
    }

    @Test
    func `A dose dated Int64.max imports at the latest date a file may name`() throws {
        let context = try ModelContext(makeTestContainer())
        let file = Data("""
        {
          "piruExportVersion": 1,
          "orphanDoses": [{ "substance": "Caffeine", "amount": 100, "unit": "mg", "route": "oral",
                            "timestamp": \(Int64.max), "tags": [], "isBackgroundMed": false }]
        }
        """.utf8)
        try DataExportImport.validate(file)
        try DataExportImport.importJSON(data: file, context: context)

        let dose = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(dose.timestamp == Self.upper)
        // The same file again is the same dose, not a second one.
        try DataExportImport.importJSON(data: file, context: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
    }

    @Test
    func `A PsychonautWiki ingestion dated Int64.min imports at the earliest date a file may name`() throws {
        let context = try ModelContext(makeTestContainer())
        let file = Data("""
        {
          "exportSource": "iOS Journal 15.0", "substanceCompanions": [], "customUnits": [],
          "experiences": [{
            "title": "", "text": "", "creationDate": \(Int64.min), "sortDate": \(Int64.min), "isFavorite": false,
            "timedNotes": [{ "creationDate": \(Int64.max), "time": \(Int64.max), "note": "late", "color": "BLUE", "isPartOfTimeline": true }],
            "ingestions": [
              { "substanceName": "Caffeine", "dose": 100, "time": \(Int64.min), "administrationRoute": "ORAL", "units": "mg", "notes": "" }
            ]
          }]
        }
        """.utf8)
        try DataExportImport.importJSON(data: file, context: context)

        let dose = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(dose.timestamp == Self.lower)
        let notes = try context.fetch(FetchDescriptor<SessionNote>())
        #expect(notes.contains { $0.timestamp == Self.upper })
        _ = try DataExportImport.exportJSON(format: .psyLog, context: context)

        // The same file again repeats neither the dose nor the note.
        try DataExportImport.importJSON(data: file, context: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<SessionNote>()) == notes.count)
    }
}

// MARK: - Durations

@Suite("DataExportImport — duration bounds")
@MainActor
struct DataExportImportDurationBoundsTests {
    @Test
    func `A range holds its bounds to zero through the maximum`() {
        let range = DurationRange(min: -1e300, max: 1e300)
        #expect(range.min == 0)
        #expect(range.max == DurationRange.maximumMinutes)
        #expect(DurationRange(min: .nan, max: .infinity) == DurationRange(min: 0, max: 0))
        #expect(DurationRange(min: 30, max: 45).min == 30)
        #expect(DurationRange(min: 30, max: 45).max == 45)
    }

    @Test
    func `A decoded range is held to the same bounds`() throws {
        let range = try JSONDecoder().decode(DurationRange.self, from: Data(#"{"min":-1e300,"max":1}"#.utf8))
        #expect(range.min == 0)
        #expect(range.max == 1)
        #expect(range.compactString == "0–1m")
        #expect(!range.displayString.isEmpty)
    }

    @Test
    func `A custom substance with an extreme duration imports and renders`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try CustomSubstanceStore.forTesting(context: ModelContext(makeTestContainer()))
        let file = Data("""
        {
          "piruExportVersion": 1,
          "customSubstances": [{
            "id": "6F1C2B3A-4D5E-4F60-8A9B-0C1D2E3F4A5B",
            "name": "Caffeine", "category": "Stimulant", "defaultRoute": "oral",
            "unit": "mg", "notes": "", "createdAt": 1764000000000,
            "duration": { "onset": { "min": -1e300, "max": 1 }, "peak": { "min": 1e300, "max": 1e300 } }
          }]
        }
        """.utf8)
        try DataExportImport.importJSON(data: file, context: context, customStore: customStore)

        let duration = try #require(customStore.all.first { $0.name == "Caffeine" }?.duration)
        #expect(duration.onset == DurationRange(min: 0, max: 1))
        #expect(duration.peak?.max == DurationRange.maximumMinutes)
        for range in [duration.onset, duration.peak].compactMap(\.self) {
            #expect(!range.displayString.isEmpty)
            #expect(!range.compactString.isEmpty)
        }
        #expect(duration.estimatedTotalMinutes.isFinite)
    }
}

// MARK: - DrugsPRO

@Suite("DataExportImport — DrugsPRO bounds")
@MainActor
struct DataExportImportDrugsProBoundsTests {
    private func file(date: String = "2026-01-20", doseMult: String = "100", minutesAhead: [Int]) -> Data {
        let substances = minutesAhead.map {
            #"{"name":"Caffeine","roaName":"Oral","doseMult":\#(doseMult),"minutesAhead":\#($0),"timeHHMM":"19:32","tag":"","goal":""}"#
        }
        return Data("""
        {"v":1,"t":1791624478681,
         "e":[{"date":"\(date)","title":"","description":"","substance":"Caffeine","substances":[\(substances.joined(separator: ","))]}],
         "u":[{"dateISO":"\(date)","name":"Caffeine","dose":"100 mg","roa":"Oral"}]}
        """.utf8)
    }

    @Test
    func `An offset at either end of Int imports within a year of the experience`() throws {
        for offsets in [[Int.min], [Int.max], [Int.min, Int.max], [Int.min, 0]] {
            let context = try ModelContext(makeTestContainer())
            let data = file(minutesAhead: offsets)
            try DataExportImport.validate(data)
            try DataExportImport.importJSON(data: data, context: context)

            let doses = try context.fetch(FetchDescriptor<DoseEntry>())
            #expect(!doses.isEmpty)
            let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 20)))
            for dose in doses {
                #expect(abs(dose.timestamp.timeIntervalSince(day)) < 3 * 366 * 86_400)
            }
        }
    }

    /// `Double("inf")` parses, and an infinite amount is one `JSONEncoder`
    /// refuses, which would fail every later export of the journal.
    @Test
    func `An amount spelled inf imports as an unknown dose, and the journal still exports`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try CustomSubstanceStore.forTesting(context: ModelContext(makeTestContainer()))
        try DataExportImport.importJSON(data: file(doseMult: #""inf""#, minutesAhead: [0]), context: context)

        let dose = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(dose.isUnknownDose)
        #expect(dose.amount == 0)
        _ = try DataExportImport.exportJSON(context: context, customStore: customStore)
    }

    @Test
    func `An experience whose date is not a calendar day is left out`() throws {
        for date in ["\(Int.max)-01-01", "2026-\(Int.max)-01", "2026-01-\(Int.max)", "0000-01-20", "10000-01-01", "2026-13-01"] {
            let context = try ModelContext(makeTestContainer())
            try DataExportImport.importJSON(data: file(date: date, minutesAhead: [0]), context: context)
            #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 0)
        }
    }
}
