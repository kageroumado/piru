import Foundation
import SwiftData
import Testing
@testable import Piru

// MARK: - Helpers

/// The helpers every DataExportImport suite shares.
protocol DataExportImportFixtures {}

extension DataExportImportFixtures {
    /// In-memory ModelContainer with the full Piru schema.
    ///
    /// Must use the *complete* `PiruSchema.models` schema — the same one every
    /// other SwiftData suite uses — not a hand-picked subset. The export/import code
    /// under test fetches `InventoryItem`, `Session`, and other entities; a subset
    /// schema omits them, so those fetches silently resolve against CoreData's
    /// process-global entity registry instead of this container's own model. Worse,
    /// a *distinct* schema makes SwiftData build a separate `NSManagedObjectModel`
    /// with competing `DoseEntry`/`SubstanceColor` entity descriptions, churning that
    /// global registry; under the parallel runner the borrowed `InventoryItem` lookup
    /// eventually fails with `could not locate an NSEntityDescription`. Sharing the
    /// one canonical schema collapses all containers onto SwiftData's single cached
    /// model and removes the contention entirely.
    func makeTestContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
    }

    /// Isolated CustomSubstanceStore backed by its own in-memory store — running
    /// the round-trip against `.shared` would pollute the user's real store.
    func makeIsolatedCustomStore() throws -> CustomSubstanceStore {
        let container = try makeTestContainer()
        return CustomSubstanceStore.forTesting(context: container.mainContext)
    }
}

// MARK: - Filename tests

@Suite("DataExportImport — filename")
struct DataExportImportTests {
    @Test
    func `Export filename contains Piru prefix and ISO timestamp marker`() {
        let filename = DataExportImport.exportFilename
        #expect(filename.hasPrefix("Piru "))
        #expect(filename.count > 5)
        #expect(filename.contains("T"))
    }

    @Test
    func `Export filename is non-empty and well-formed`() {
        let f1 = DataExportImport.exportFilename
        #expect(!f1.isEmpty)
        #expect(f1.hasPrefix("Piru "))
    }
}

// MARK: - Round-trip tests

@Suite("DataExportImport — round-trip")
@MainActor
struct DataExportImportRoundTripTests: DataExportImportFixtures {
    // MARK: Core DoseEntry fields

    @Test
    func `DoseEntry core fields survive export → import`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_100_000)
        let t3 = Date(timeIntervalSince1970: 1_700_200_000)

        context.insert(DoseEntry(
            substance: "Caffeine",
            amount: 200,
            unit: "mg",
            route: .oral,
            timestamp: t1,
            notes: "morning coffee",
            tags: ["productive"],
        ))
        context.insert(DoseEntry(
            substance: "Melatonin",
            amount: 500,
            unit: "µg",
            route: .sublingual,
            timestamp: t2,
            notes: nil,
            tags: [],
        ))
        context.insert(DoseEntry(
            substance: "Magnesium",
            amount: 400,
            unit: "mg",
            route: .oral,
            saltForm: "Glycinate",
            timestamp: t3,
            notes: "with dinner",
            tags: ["routine", "sleep"],
        ))

        try context.save()
        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()

        let afterWipe = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(afterWipe.isEmpty)

        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let imported = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(imported.count == 3)

        let caffeine = try #require(imported.first { $0.substance == "Caffeine" })
        #expect(caffeine.amount == 200)
        #expect(caffeine.unit == "mg")
        #expect(caffeine.route == .oral)
        #expect(abs(caffeine.timestamp.timeIntervalSince(t1)) < 1.0)

        let melatonin = try #require(imported.first { $0.substance == "Melatonin" })
        #expect(melatonin.amount == 500)
        #expect(melatonin.unit == "µg")
        #expect(melatonin.route == .sublingual)
        #expect(melatonin.saltForm == nil) // no salt → omitted from JSON, restores nil

        let magnesium = try #require(imported.first { $0.substance == "Magnesium" })
        #expect(magnesium.amount == 400)
        #expect(magnesium.route == .oral)
        #expect(magnesium.saltForm == "Glycinate") // salt form survives the backup
    }

    @Test
    func `PSID identity and product survive a backup round-trip`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        // A Concerta dose: canonical substance, but the brand + release form + uid
        // are what make it Concerta and not plain Methylphenidate. The backfill can
        // recover the facets from the name but NEVER the brand word, so the native
        // backup must carry them verbatim (#3a).
        context.insert(DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            isomer: nil, releaseForm: "XR", productName: "Concerta",
            substanceUID: "MPHUID", displayNameSnapshot: "Methylphenidate XR",
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        try context.save()

        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()

        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let dose = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(dose.substance == "Methylphenidate")
        #expect(dose.productName == "Concerta")
        #expect(dose.releaseForm == "XR")
        #expect(dose.substanceUID == "MPHUID")
        #expect(dose.displayNameSnapshot == "Methylphenidate XR")
    }

    // MARK: SubstanceColor and DailyDoseItem

    @Test
    func `SubstanceColor and DailyDoseItem survive export → import`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let ts = Date(timeIntervalSince1970: 1_700_000_000)
        context.insert(DoseEntry(substance: "Ibuprofen", amount: 400, unit: "mg", route: .oral, timestamp: ts))

        let picked = P3Color(red: 0.2, green: 0.5, blue: 0.9)
        context.insert(SubstanceColor(substance: "Ibuprofen", tint: picked, usesDefault: false))
        context.insert(SubstanceColor(substance: "Aspirin", tint: .neutral, usesDefault: true))

        context.insert(DailyDoseItem(
            substance: "Vitamin D3",
            amount: 2_000,
            unit: "IU",
            route: .oral,
            sortOrder: 0,
        ))
        context.insert(DailyDoseItem(
            substance: "Omega-3",
            amount: 1_000,
            unit: "mg",
            route: .oral,
            sortOrder: 1,
        ))

        try context.save()
        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let colors = try context.fetch(FetchDescriptor<SubstanceColor>())
        // A picked color travels, to four decimals; a class color is left for
        // the importing device to generate, which the import does for every
        // substance it brings in (the meds here) and for nothing else (Aspirin).
        let ibuprofen = try #require(colors.first { $0.substance == "Ibuprofen" })
        #expect(ibuprofen.usesDefault == false)
        #expect(ibuprofen.tint == picked)
        let generated = colors.filter { $0.substance != "Ibuprofen" }
        let generatedNames = Set(generated.map(\.substance))
        let allDefault = generated.allSatisfy(\.usesDefault)
        #expect(generatedNames == ["Vitamin D3", "Omega-3"])
        #expect(allDefault)

        let dailyItems = try context.fetch(FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]))
        #expect(dailyItems.count == 2)
        let vitD = try #require(dailyItems.first { $0.substance == "Vitamin D3" })
        #expect(vitD.amount == 2_000)
        #expect(vitD.unit == "IU")
        #expect(vitD.route == .oral)

        let omega = try #require(dailyItems.first { $0.substance == "Omega-3" })
        #expect(omega.sortOrder == 1)
    }

    // MARK: Tag preservation

    @Test
    func `Tags from #hashtag-style notes round-trip correctly`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let ts = Date(timeIntervalSince1970: 1_700_000_000)
        context.insert(DoseEntry(
            substance: "L-Theanine",
            amount: 200,
            unit: "mg",
            route: .oral,
            timestamp: ts,
            notes: "feeling great #excited #grateful",
            tags: ["excited", "grateful"],
        ))

        try context.save()
        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        let entry = try #require(imported.first)
        #expect(entry.tags.contains("excited"))
        #expect(entry.tags.contains("grateful"))
        #expect(entry.tags.count == 2)
    }

    // MARK: Format detection

    @Test
    func `A Piru export asks Merge or Replace only when the journal holds entries`() throws {
        let source = try ModelContext(makeTestContainer())
        source.insert(DoseEntry(substance: "Caffeine", amount: 200, unit: "mg", route: .oral, timestamp: Date(timeIntervalSince1970: 1_700_000_000)))
        try source.save()
        let export = try DataExportImport.exportJSON(context: source)

        let empty = try ModelContext(makeTestContainer())
        #expect(!BackupFileImport.asksStrategy(for: export, context: empty))
        #expect(BackupFileImport.asksStrategy(for: export, context: source))
        // A file of another app only ever adds entries.
        let psyLog = Data(#"{"experiences": []}"#.utf8)
        #expect(!BackupFileImport.asksStrategy(for: psyLog, context: source))
    }

    @Test
    func `JSON with 'experiences' key routes to PsyLog import path`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let psylogJSON = """
        {
            "experiences": [{
                "title": "Test",
                "isFavorite": false,
                "creationDate": 1700000000000,
                "sortDate": 1700000000000,
                "text": "",
                "ingestions": [{
                    "substanceName": "Caffeine",
                    "dose": 100.0,
                    "time": 1700000000000,
                    "administrationRoute": "ORAL",
                    "notes": "",
                    "units": "mg"
                }]
            }],
            "substanceCompanions": [],
            "customUnits": [],
            "customSubstances": [],
            "dailyDoseItems": []
        }
        """
        let data = Data(psylogJSON.utf8)
        try DataExportImport.importJSON(data: data, context: context)

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(imported.count == 1)
        #expect(imported.first?.substance == "Caffeine")
        #expect(imported.first?.amount == 100.0)
    }

    @Test
    func `JSON without 'experiences' key routes to legacy import path`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let ts = Date(timeIntervalSince1970: 1_700_000_000)
        let legacyJSON = """
        {
            "doseEntries": [{
                "substance": "Melatonin",
                "amount": 3.0,
                "unit": "mg",
                "route": "oral",
                "timestamp": "\(ISO8601DateFormatter().string(from: ts))",
                "notes": null,
                "tags": []
            }],
            "dailyDoseItems": [],
            "substanceColors": [],
            "userColors": []
        }
        """
        let data = Data(legacyJSON.utf8)
        try DataExportImport.importJSON(data: data, context: context)

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(imported.count == 1)
        #expect(imported.first?.substance == "Melatonin")
        #expect(imported.first?.amount == 3.0)
        #expect(imported.first?.route == .oral)
    }

    // MARK: Empty export

    @Test
    func `Empty context exports valid JSON that imports cleanly`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let data = try DataExportImport.exportJSON(context: context)
        #expect(!data.isEmpty)

        let json = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        // The default export is the Piru-native format.
        #expect(json["piruExportVersion"] as? Int == DataExportImport.piruExportVersion)

        try DataExportImport.importJSON(data: data, context: context)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.isEmpty)

        // The PsyLog format still produces an importable, PW-shaped file.
        let psyLogData = try DataExportImport.exportJSON(format: .psyLog, context: context)
        let psyLogJSON = try #require(try? JSONSerialization.jsonObject(with: psyLogData) as? [String: Any])
        #expect(psyLogJSON["experiences"] != nil)
        #expect(psyLogJSON["exportSource"] as? String == "iOS Journal 18.2")
    }

    // MARK: exportFilename format

    @Test
    func `exportFilename has Piru prefix and ISO-ish timestamp`() {
        let filename = DataExportImport.exportFilename
        #expect(filename.hasPrefix("Piru "))

        let body = String(filename.dropFirst("Piru ".count))
        #expect(body.count == 17, "Expected yyyy-MM-ddTHHmmss (17 chars), got '\(body)'")

        let dashCount = body.count(where: { $0 == "-" })
        #expect(dashCount == 2)
        #expect(body.contains("T"))
    }
}
