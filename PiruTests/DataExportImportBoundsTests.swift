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

/// A custom-substance store of its own, so no test writes to the shared one.
@MainActor
private func makeCustomStore() throws -> CustomSubstanceStore {
    try CustomSubstanceStore.forTesting(context: ModelContext(makeTestContainer()))
}

// MARK: - Timestamps

@Suite("DataExportImport — timestamp bounds")
@MainActor
struct DataExportImportTimestampBoundsTests {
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
        #expect(Date(timeIntervalSince1970: .nan).msSince1970 == 0)
    }

    @Test
    func `A file's timestamp past distantPast or distantFuture lands on it`() {
        #expect(Date(ms: .max) == .distantFuture)
        #expect(Date(ms: .min) == .distantPast)
        #expect(Date(ms: Date.distantFuture.msSince1970 + 1) == .distantFuture)
        #expect(Date(ms: Date.distantPast.msSince1970) == .distantPast)
    }

    /// `.distantPast` is how a med says it has no start date, which the
    /// adherence and tolerance schedules read.
    @Test
    func `A med with no start date keeps none through export and import`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try makeCustomStore()
        context.insert(DailyDoseItem(substance: "Magnesium", amount: 200, unit: "mg", route: .oral, sortOrder: 0))
        let exported = try DataExportImport.exportJSON(context: context, customStore: customStore)

        let fresh = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: exported, context: fresh, customStore: customStore)
        #expect(try fresh.fetch(FetchDescriptor<DailyDoseItem>()).first?.startDate == .distantPast)
    }

    @Test
    func `A favorite dated Int64.max imports, and the journal still exports`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try makeCustomStore()
        let file = Data("""
        { "piruExportVersion": 1, "favorites": [{ "substance": "Caffeine", "createdAt": \(Int64.max) }] }
        """.utf8)
        try DataExportImport.importJSON(data: file, context: context, customStore: customStore)

        let favorite = try #require(try context.fetch(FetchDescriptor<FavoriteSubstance>()).first)
        #expect(favorite.createdAt == .distantFuture)
        let exported = try DataExportImport.exportJSON(context: context, customStore: customStore)
        try DataExportImport.validate(exported)
    }

    /// A row already in the store with a date `Int64` milliseconds cannot hold
    /// must not stop the journal exporting.
    @Test
    func `A stored date past Int64 milliseconds exports and imports back in range`() throws {
        let context = try ModelContext(makeTestContainer())
        let customStore = try makeCustomStore()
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
        #expect(try fresh.fetch(FetchDescriptor<FavoriteSubstance>()).first?.createdAt == .distantFuture)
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
        #expect(dose.timestamp == .distantFuture)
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
        #expect(dose.timestamp == .distantPast)
        let notes = try context.fetch(FetchDescriptor<SessionNote>())
        #expect(notes.contains { $0.timestamp == .distantFuture })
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
        let customStore = try makeCustomStore()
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
        let customStore = try makeCustomStore()
        try DataExportImport.importJSON(data: file(doseMult: #""inf""#, minutesAhead: [0]), context: context)

        let dose = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(dose.isUnknownDose)
        #expect(dose.amount == 0)
        _ = try DataExportImport.exportJSON(context: context, customStore: customStore)
    }

    /// `Calendar` answers `nil` or a wrapped date for a field of `Int.max`
    /// and does not trap, and takes a year like 100000 as written.
    @Test
    func `An experience dated past any calendar imports inside the range a file may name`() throws {
        for date in ["\(Int.max)-01-01", "2026-\(Int.max)-01", "2026-01-\(Int.max)", "\(Int.min)-01-01", "100000-01-01", "0000-01-01"] {
            let context = try ModelContext(makeTestContainer())
            try DataExportImport.importJSON(data: file(date: date, minutesAhead: [0]), context: context)
            for dose in try context.fetch(FetchDescriptor<DoseEntry>()) {
                #expect((Date.distantPast ... Date.distantFuture).contains(dose.timestamp))
            }
            _ = try DataExportImport.exportJSON(format: .psyLog, context: context)
        }
    }
}

// MARK: - Numbers a reader adds to or converts

@Suite("DataExportImport — number bounds")
@MainActor
struct DataExportImportNumberBoundsTests {
    /// One session with a dose and a note, a daily item, a favorite, an
    /// inventory item and a routine occurrence, each carrying a number its
    /// readers add to or convert to `Int`.
    private static let file = Data("""
    {
      "piruExportVersion": 2,
      "sessions": [{
        "id": "0A0A0A0A-0000-4000-8000-000000000001", "startDate": 1764000000000,
        "doses": [
          { "substance": "Ethanol", "amount": 14, "unit": "g", "route": "oral", "timestamp": 1764000000000,
            "tags": [], "isBackgroundMed": false, "volumeML": 1e19, "abv": 1e19 },
          { "substance": "Caffeine", "amount": 100, "unit": "mg", "route": "oral", "timestamp": 1764000060000,
            "tags": [], "isBackgroundMed": false }
        ],
        "notes": [{ "id": "0A0A0A0A-0000-4000-8000-000000000002", "timestamp": 1764000000000, "text": "racing",
                    "descriptors": [], "kind": "observation", "heartRate": 1e19 }]
      }],
      "dailyDoseItems": [{
        "substance": "Magnesium", "amount": 200, "unit": "mg", "route": "oral", "sortOrder": 0, "category": "",
        "isBackgroundMed": false, "frequencyRaw": "daily", "frequencyDays": [], "startDate": 1764000000000,
        "reminderTimesMinutes": [\(Int.min), 480, 1440, \(Int.max)], "askAgainOverrideMinutes": [\(Int.max), 10, -5]
      }],
      "favorites": [{ "substance": "Caffeine", "createdAt": 1764000000000, "sortOrder": \(Int.max) }],
      "inventory": [{
        "substance": "Caffeine", "unit": "mg", "trackingStart": 1764000000000, "createdAt": 1764000000000,
        "sortOrder": \(Int.max), "doseSize": 1e-300,
        "manualEvents": [{ "id": "0A0A0A0A-0000-4000-8000-000000000003", "kind": "restock", "amount": 1000,
                           "date": 1764000000000, "setsBaseline": false }]
      }],
      "customSubstances": [{
        "id": "0A0A0A0A-0000-4000-8000-000000000004", "name": "Depot X", "category": "Other", "defaultRoute": "oral",
        "unit": "mg", "notes": "", "createdAt": 1764000000000, "halfLifeMinutes": 1e30
      }],
      "routineOccurrences": [{
        "routineName": "Morning", "substance": "Magnesium", "route": "oral", "dueDay": 1764000000000,
        "state": "pending", "slotMinutes": \(Int.min)
      }]
    }
    """.utf8)

    private func imported(customStore: CustomSubstanceStore? = nil) throws -> ModelContext {
        let context = try ModelContext(makeTestContainer())
        let customStore = try customStore ?? makeCustomStore()
        try DataExportImport.importJSON(data: Self.file, context: context, customStore: customStore)
        return context
    }

    @Test
    func `A half-life is held to a century wherever an entry is built`() throws {
        let customStore = try makeCustomStore()
        _ = try imported(customStore: customStore)
        let entry = try #require(customStore.all.first { $0.name == "Depot X" })
        #expect(entry.halfLifeMinutes == CustomSubstanceEntry.maximumHalfLifeMinutes)
        #expect(CustomSubstanceEntry(name: "Y", halfLifeMinutes: 90).halfLifeMinutes == 90)
        // A value typed past the bound is stored as typed and read back held.
        var typed = entry
        typed.halfLifeMinutes = 1e30
        customStore.update(typed)
        #expect(customStore.all.first { $0.name == "Depot X" }?.halfLifeMinutes == CustomSubstanceEntry.maximumHalfLifeMinutes)
        let halfLife = try #require(HalfLife(minutes: entry.halfLifeMinutes, lower: nil, upper: nil))
        #expect(!halfLife.displayText.isEmpty)
    }

    @Test
    func `A spreadsheet amount too long to be a number reads as no amount`() {
        #expect(SpreadsheetDoseParser.parse("250 mg", style: .point)?.amount == 250)
        #expect(SpreadsheetDoseParser.parse(String(repeating: "9", count: 400) + " mg", style: .point)?.amount == nil)
    }

    @Test
    func `A figure past Int prints without converting to one`() {
        #expect(41.6.roundedForDisplay == 42)
        #expect((-0.4).roundedForDisplay == 0)
        #expect(1e300.roundedForDisplay == .max)
        #expect((-1e300).roundedForDisplay == .min)
        #expect(Double.infinity.roundedForDisplay == .max)
        #expect(Double.nan.roundedForDisplay == 0)
        #expect(!inventoryHumanizeDays(1e300).isEmpty)
        #expect(!inventoryHumanizeDays(.nan).isEmpty)
    }

    /// One opioid dose whose amount puts the day's exposure past `Int`, which
    /// the load finding rounds to print.
    @Test
    func `An opioid amount past Int still yields its load finding`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let start = Date(timeIntervalSince1970: 1_699_920_000)
        let dose = DoseEntry(substance: "Oxycodone", amount: 1e300, unit: "mg", route: .oral, timestamp: start.addingTimeInterval(3_600))
        let report = SummaryStatsResolver.report(
            entries: [dose], tintMap: [:], start: start, end: start.addingTimeInterval(9 * 86_400), journalStart: nil,
        )
        let peak = try #require(report.opioidPeakDayMME)
        #expect(peak > Double(Int.max))
        #expect(!SummaryStats.findings(report: report, interactions: []).isEmpty)
    }

    @Test
    func `A stored zoom outside the pinch range lays out inside it`() {
        #expect(TimelineZoom.clamped(1.6) == 1.6)
        #expect(TimelineZoom.clamped(1e300) == TimelineZoom.range.upperBound)
        #expect(TimelineZoom.clamped(-3) == TimelineZoom.range.lowerBound)
        #expect(TimelineZoom.clamped(.nan) == 1)
    }

    @Test
    func `A slot no day has and a re-ask past a day are left out`() throws {
        let context = try imported()
        let med = try #require(try context.fetch(FetchDescriptor<DailyDoseItem>()).first)
        #expect(med.reminderTimesMinutes == [480])
        #expect(med.askAgainOverrideMinutes == [10])
        #expect(try context.fetch(FetchDescriptor<RoutineOccurrence>()).first?.slotMinutes == nil)

        var preferences = PiruNotificationPreferencesData(NotificationPreferences())
        preferences.askAgainDefaultMinutes = [.max, 30, .min]
        let record = NotificationPreferences()
        preferences.apply(to: record)
        #expect(record.askAgainDefaultMinutes == [30])
    }

    @Test
    func `A position at Int.max leaves room for the next row`() throws {
        let context = try imported()
        let favorites = try context.fetch(FetchDescriptor<FavoriteSubstance>())
        let inventory = try context.fetch(FetchDescriptor<InventoryItem>())
        #expect(favorites.first?.sortOrder == 1_000_000)
        #expect(inventory.first?.sortOrder == 1_000_000)
    }

    @Test
    func `A heart rate past Int prints, and its note still exports`() throws {
        let context = try imported()
        let note = try #require(try context.fetch(FetchDescriptor<SessionNote>()).first { $0.text == "racing" })
        #expect(note.heartRate == 1e19)
        #expect(TripReport.flattenedLine(for: note).contains("racing"))
        _ = try DataExportImport.exportJSON(format: .psyLog, context: context)
    }

    @Test
    func `A whole number past Int formats without converting to one`() throws {
        #expect(ByVolumeDosing.formatTrimmed(330) == "330")
        #expect(ByVolumeDosing.formatTrimmed(4.5) == "4.5")
        #expect(ByVolumeDosing.formatTrimmed(1e19) == "10000000000000000000.0")

        let context = try imported()
        let dose = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first { $0.substance == "Ethanol" })
        #expect(!ByVolumeBreadcrumb.make(volumeML: dose.volumeML ?? 0, abv: dose.abv ?? 0).isEmpty)
    }

    @Test
    func `Doses left is unknown when the count is past Int`() throws {
        let context = try imported()
        let item = try #require(try context.fetch(FetchDescriptor<InventoryItem>()).first)
        #expect(item.currentQuantity > 0)
        #expect(InventoryMath.dosesLeft(for: item) == nil)
    }
}
