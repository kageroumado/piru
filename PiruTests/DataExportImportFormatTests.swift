import Foundation
import SwiftData
import Testing
@testable import Piru

// MARK: - Three import formats + native fidelity

@Suite("DataExportImport — formats")
@MainActor
struct DataExportImportFormatTests: DataExportImportFixtures {
    /// Piru-native export preserves the fields the PsyLog format can't: session
    /// title & note, per-dose background-med flag, tags, and location.
    @Test
    func `Piru-native round-trip preserves sessions, background flag, tags and location`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let session = Session(startDate: Date(timeIntervalSince1970: 1_700_000_000), title: "Festival Saturday", note: "great set")
        context.insert(session)
        let dose = DoseEntry(
            substance: "MDMA", amount: 120, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            tags: ["party"], isBackgroundMed: false,
            locationName: "Main Stage", latitude: 51.5, longitude: -0.12,
        )
        context.insert(dose)
        dose.session = session
        let med = DoseEntry(
            substance: "Magnesium", amount: 200, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_003_600), isBackgroundMed: true,
        )
        context.insert(med)
        med.session = session
        let guess = DoseEntry(
            substance: "Ketamine", amount: 50, unit: "mg", route: .insufflation,
            timestamp: Date(timeIntervalSince1970: 1_700_007_200), isApproximate: true,
        )
        context.insert(guess)
        guess.session = session
        let unknown = DoseEntry(
            substance: "Cocaine", amount: 0, unit: "mg", route: .insufflation,
            timestamp: Date(timeIntervalSince1970: 1_700_010_800), isUnknownDose: true,
        )
        context.insert(unknown)
        unknown.session = session
        context.insert(FavoriteSubstance(substance: "MDMA"))
        try context.save()

        let data = try DataExportImport.exportJSON(format: .piru, context: context)
        // It's the native format (not PsyLog).
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["piruExportVersion"] as? Int == DataExportImport.piruExportVersion)
        #expect((json["appVersion"] as? String)?.hasPrefix("Piru ") == true)

        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)

        let sessions = try context.fetch(FetchDescriptor<Session>())
        let restored = try #require(sessions.first { $0.title == "Festival Saturday" })
        #expect(restored.note == "great set")
        #expect(restored.orderedDoses.count == 4)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        let mdma = try #require(entries.first { $0.substance == "MDMA" })
        #expect(mdma.tags == ["party"])
        #expect(mdma.isBackgroundMed == false)
        #expect(mdma.isApproximate == false)
        #expect(mdma.isUnknownDose == false)
        #expect(mdma.locationName == "Main Stage")
        #expect(mdma.session?.id == restored.id)
        let mag = try #require(entries.first { $0.substance == "Magnesium" })
        #expect(mag.isBackgroundMed == true)
        let ketamine = try #require(entries.first { $0.substance == "Ketamine" })
        #expect(ketamine.isApproximate == true)
        #expect(ketamine.amount == 50)
        let cocaine = try #require(entries.first { $0.substance == "Cocaine" })
        #expect(cocaine.isUnknownDose == true)
        #expect(cocaine.amount == 0)
        #expect(cocaine.isApproximate == false)

        let favorites = try context.fetch(FetchDescriptor<FavoriteSubstance>())
        #expect(favorites.contains { $0.substance == "MDMA" })
    }

    /// A modern PsychonautWiki file (has `exportSource`): each experience becomes
    /// a Piru session carrying its custom title, and the experience-level
    /// location is applied to every dose.
    @Test
    func `PW modern import maps experience title to a session and location to all doses`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "Birthday", "text": "fun night", "creationDate": 1735732800000, "sortDate": 1735732800000,
              "location": { "name": "Berlin", "latitude": 52.52, "longitude": 13.405 },
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "", "isHiddenInTimeline": false },
                { "substanceName": "Caffeine", "dose": 80, "time": 1735736400000, "administrationRoute": "ORAL", "units": "mg", "notes": "", "isHiddenInTimeline": false }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)

        let sessions = try context.fetch(FetchDescriptor<Session>())
        let session = try #require(sessions.first { $0.title == "Birthday" })
        #expect(session.note == "fun night")
        #expect(session.orderedDoses.count == 2)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 2)
        #expect(entries.allSatisfy { $0.locationName == "Berlin" })
        #expect(entries.allSatisfy { $0.session?.id == session.id })
    }

    /// An *old* PsychonautWiki file (no `exportSource`, carries `customSubstances`)
    /// still imports, though Piru doesn't write that format.
    @Test
    func `PW old (legacy) import still brings in doses`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "substanceCompanions": [{ "substanceName": "Ketamine", "color": "PURPLE" }],
          "customSubstances": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "23 Mar 2024", "text": "", "creationDate": 1711200000000, "sortDate": 1711200000000,
              "ingestions": [
                { "substanceName": "Ketamine", "dose": 50, "time": 1711200000000, "administrationRoute": "INSUFFLATED", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "Ketamine")
        #expect(entry.route == .insufflation)
        #expect(entry.amount == 50)
        // The companion color came across too.
        let colors = try context.fetch(FetchDescriptor<SubstanceColor>())
        #expect(colors.contains { $0.substance == "Ketamine" })
    }

    /// A PsychonautWiki/PsyLog file in the shape a smoked Cannabis dose takes,
    /// one ingestion per route name, a minute apart.
    private func pwFile(routes: [String], time: Int64 = 1_759_000_000_000) -> Data {
        let ingestions = routes.enumerated().map { index, route in
            """
            { "substanceName": "Cannabis", "dose": 3, "time": \(time + Int64(index) * 60000), "administrationRoute": "\(route)", "units": "mg", "notes": "", "isHiddenInTimeline": false }
            """
        }.joined(separator: ",")
        return Data("""
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [{ "substanceName": "Cannabis", "color": "GREEN" }],
          "customUnits": [],
          "experiences": [
            { "title": "", "text": "", "creationDate": \(time), "sortDate": \(time), "isFavorite": false, "timedNotes": [], "ingestions": [\(ingestions)] }
          ]
        }
        """.utf8)
    }

    /// A smoked dose lands on inhalation; a PsyLog import of 1,241 smoked
    /// Cannabis doses filed every one as Other when this importer had its own
    /// route table.
    @Test
    func `PW SMOKED imports as inhalation`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        try DataExportImport.importJSON(data: pwFile(routes: ["SMOKED"]), context: context)
        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "Cannabis")
        #expect(entry.route == .inhalation)
    }

    /// Every route name in PW's journal `AdministrationRoute` maps to a real
    /// route, so none falls to Other.
    @Test
    func `Every PW route name imports to a real route`() throws {
        let expected: [String: RouteOfAdministration] = [
            "ORAL": .oral,
            "SUBLINGUAL": .sublingual,
            "BUCCAL": .buccal,
            "INSUFFLATED": .insufflation,
            "RECTAL": .rectal,
            "TRANSDERMAL": .transdermal,
            "SUBCUTANEOUS": .subcutaneous,
            "INTRAMUSCULAR": .intramuscular,
            "INTRAVENOUS": .intravenous,
            "SMOKED": .inhalation,
            "INHALED": .inhalation,
        ]
        let names = expected.keys.sorted()
        let container = try makeTestContainer()
        let context = ModelContext(container)
        try DataExportImport.importJSON(data: pwFile(routes: names), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(entries.count == names.count)
        for (name, entry) in zip(names, entries) {
            #expect(entry.route == expected[name], "\(name) imported as \(entry.route)")
        }
    }

    /// Re-importing the file restores the route of a dose an earlier import
    /// filed as Other, rather than adding an inhalation copy beside it.
    @Test
    func `Re-import repairs a dose stored as Other`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let time: Int64 = 1_759_000_000_000
        context.insert(DoseEntry(substance: "Cannabis", amount: 3, unit: "mg", route: .other, timestamp: Date(ms: time)))
        try context.save()

        try DataExportImport.importJSON(data: pwFile(routes: ["SMOKED"], time: time), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.route == .inhalation)
    }

    /// The import commits before it signals, so a reader of the committed store
    /// (a fresh context, as `DatabaseActor` uses) sees the doses the tick
    /// announces.
    @Test
    func `Import commits before the change tick`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let before = DoseLogService.shared.revision
        try DataExportImport.importJSON(data: pwFile(routes: ["SMOKED", "ORAL"]), context: context)
        #expect(DoseLogService.shared.revision > before)
        #expect(!context.hasChanges)
        let committed = try ModelContext(container).fetchCount(FetchDescriptor<DoseEntry>())
        #expect(committed == 2)
    }

    /// PsychonautWiki writes `sortDate: null` for experiences that never got
    /// one (its own importer falls back to the earliest ingestion). A real
    /// user's export failed on this — the whole file must still import.
    @Test
    func `PW file with null or absent sortDate still imports`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "Null sort", "text": "", "creationDate": 1735732800000, "sortDate": null,
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            },
            {
              "title": "No dates at all", "text": "",
              "ingestions": [
                { "substanceName": "Ketamine", "dose": 40, "time": 1735740000000, "administrationRoute": "INSUFFLATED", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 2)
        let sessions = try context.fetch(FetchDescriptor<Session>())
        #expect(sessions.contains { $0.title == "Null sort" })
        #expect(sessions.contains { $0.title == "No dates at all" })
    }

    /// PsychonautWiki's `LocationCodable` has optional coordinates — a user can
    /// name a location without attaching lat/long. Such files must import, and
    /// the name must be preserved on the doses.
    @Test
    func `PW file with coordinate-less location still imports and keeps the name`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "Home night", "text": "", "creationDate": 1735732800000, "sortDate": 1735732800000,
              "location": { "name": "Home" },
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            },
            {
              "title": "Null coords", "text": "", "creationDate": 1735832800000, "sortDate": 1735832800000,
              "location": { "name": "Somewhere", "latitude": null, "longitude": null },
              "ingestions": [
                { "substanceName": "Caffeine", "dose": 80, "time": 1735832800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        let mdma = try #require(entries.first { $0.substance == "MDMA" })
        #expect(mdma.locationName == "Home")
        #expect(mdma.latitude == nil)
        #expect(mdma.longitude == nil)
        let caffeine = try #require(entries.first { $0.substance == "Caffeine" })
        #expect(caffeine.locationName == "Somewhere")
    }

    /// A name-only location, with no coordinates, survives a Piru→PsyLog export.
    @Test
    func `PsyLog export keeps a name-only location`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let dose = DoseEntry(
            substance: "Caffeine", amount: 80, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            locationName: "Office",
        )
        context.insert(dose)
        try context.save()

        let data = try DataExportImport.exportJSON(format: .psyLog, context: context)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let experiences = try #require(json["experiences"] as? [[String: Any]])
        let location = try #require(experiences.first?["location"] as? [String: Any])
        #expect(location["name"] as? String == "Office")
    }

    /// Decoding failures name the field that broke, not just Foundation's
    /// generic "data couldn't be read" message.
    @Test
    func `Import error message names the failing field`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        // An ingestion with no `time` — genuinely required, so the import fails.
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "experiences": [
            {
              "title": "Broken", "text": "", "creationDate": 1735732800000, "sortDate": 1735732800000,
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        do {
            try DataExportImport.importJSON(data: Data(json.utf8), context: context)
            Issue.record("import should have thrown")
        } catch {
            let message = DataExportImport.importErrorMessage(for: error)
            #expect(message.contains("experiences[0].ingestions[0].time"))
        }
    }

    /// The PsyLog export must lowercase-match PsychonautWiki's route vocabulary,
    /// or PW throws on an unknown `administrationRoute`.
    @Test
    func `PsyLog export uses route names valid in PsychonautWiki`() throws {
        let valid: Set = [
            "oral",
            "sublingual",
            "buccal",
            "insufflated",
            "rectal",
            "transdermal",
            "subcutaneous",
            "intramuscular",
            "intravenous",
            "smoked",
            "inhaled",
        ]
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for (i, route) in RouteOfAdministration.allCases.enumerated() {
            context.insert(DoseEntry(
                substance: "S\(i)",
                amount: 10,
                unit: "mg",
                route: route,
                timestamp: base.addingTimeInterval(Double(i) * 60),
            ))
        }
        try context.save()

        let data = try DataExportImport.exportJSON(format: .psyLog, context: context)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let experiences = try #require(json["experiences"] as? [[String: Any]])
        for exp in experiences {
            for ing in (exp["ingestions"] as? [[String: Any]]) ?? [] {
                let route = try #require(ing["administrationRoute"] as? String)
                #expect(valid.contains(route.lowercased()), "route \(route) is not a PsychonautWiki route")
            }
        }
    }
}
