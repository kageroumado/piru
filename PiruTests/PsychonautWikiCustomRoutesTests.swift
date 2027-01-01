import Foundation
import SwiftData
import Testing
@testable import Piru

/// A PsychonautWiki 18 custom substance's doses and durations, which its
/// journal keeps per route in the custom unit's `roaInfos`: read leniently,
/// mapped as the custom substance form saves them, merged into a custom
/// substance the journal already has without replacing anything, and written
/// back on export.
@Suite("DataExportImport — PsychonautWiki custom substance routes")
@MainActor
struct PsychonautWikiCustomRoutesTests: DataExportImportFixtures {
    private static let name = "ZZ Roa Custom Substance"

    /// A PW 18 export holding one custom substance with two routes: oral with
    /// tiers and four phases (Android's capitalized units), insufflated with
    /// tiers only and iOS's lowercase units on a total. A route PW doesn't
    /// have and an element that isn't an object ride along. The file logs it
    /// orally once, then insufflated twice.
    private static let fixture = """
    {
      "substanceCompanions": [], "tags": [], "exportSource": "iOS Journal 18.2",
      "customUnits": [
        { "id": -12345, "name": "\(name)", "unit": "mg", "unitPlural": null,
          "note": "From PsychonautWiki", "color": "YELLOW", "tags": [], "primaryTagID": null,
          "halfToleranceInDays": null, "zeroToleranceInDays": null,
          "roaInfos": [
            { "id": 1, "creationDate": 1797136711000, "administrationRoute": "ORAL",
              "doseInfo": { "lightMin": 10, "commonMin": 20, "strongMin": 35, "heavyMin": 60 },
              "durationInfo": {
                "onset": { "min": 20, "max": 40, "units": "MINUTES" },
                "comeup": { "min": 15, "max": 30, "units": "MINUTES" },
                "peak": { "min": 2, "max": 3, "units": "HOURS" },
                "offset": { "min": 1, "max": 2, "units": "HOURS" }
              } },
            { "id": 2, "creationDate": 1797136712000, "administrationRoute": "INSUFFLATED",
              "doseInfo": { "lightMin": 5, "commonMin": 10, "strongMin": 20, "heavyMin": 30 },
              "durationInfo": { "total": { "min": 3, "max": 4, "units": "hours" } } },
            { "id": 3, "creationDate": 1797136713000, "administrationRoute": "TELEPATHIC",
              "doseInfo": { "lightMin": 1, "commonMin": 2, "strongMin": 3, "heavyMin": 4 } },
            "not a route"
          ],
          "doseComponents": [], "isArchived": false, "isHiddenInTimeline": false, "creationDate": 1797136711000,
          "areTimelinesOfSubcomponentsShown": false, "areTolerancesOfSubcomponentsShown": false }
      ],
      "experiences": [
        {
          "timedNotes": [], "text": "", "creationDate": 1797133351000, "isFavorite": false, "ratings": [],
          "sortDate": 1797133350000, "title": "Dec 13, 2026", "location": null,
          "ingestions": [
            { "customUnitId": -12345, "substanceName": null, "estimatedDoseStandardDeviation": null,
              "consumerName": null, "time": 1797136717000, "endTime": null, "dose": 25,
              "administrationRoute": "ORAL", "isDoseAnEstimate": false, "units": "mg", "notes": "" },
            { "customUnitId": -12345, "substanceName": null, "estimatedDoseStandardDeviation": null,
              "consumerName": null, "time": 1797140317000, "endTime": null, "dose": 10,
              "administrationRoute": "INSUFFLATED", "isDoseAnEstimate": false, "units": "mg", "notes": "" },
            { "customUnitId": -12345, "substanceName": null, "estimatedDoseStandardDeviation": null,
              "consumerName": null, "time": 1797143917000, "endTime": null, "dose": 12,
              "administrationRoute": "INSUFFLATED", "isDoseAnEstimate": false, "units": "mg", "notes": "" }
          ]
        }
      ]
    }
    """

    private static let oralDoses = DoseRange(light: 10 ... 20, common: 20 ... 35, strong: 35 ... 60, heavy: 60)
    private static let oralDuration = DurationProfile(
        onset: DurationRange(min: 20, max: 40),
        comeup: DurationRange(min: 15, max: 30),
        peak: DurationRange(min: 120, max: 180),
        offset: DurationRange(min: 60, max: 120),
        afterglow: nil,
        total: nil,
    )
    private static let insufflatedDoses = DoseRange(light: 5 ... 10, common: 10 ... 20, strong: 20 ... 30, heavy: 30)
    private static let insufflatedDuration = DurationProfile(
        onset: nil, comeup: nil, peak: nil, offset: nil, afterglow: nil, total: DurationRange(min: 180, max: 240),
    )

    @Test
    func `roaInfos decode leniently with both unit spellings`() throws {
        let file = try JSONDecoder().decode(PsyLogFile.self, from: Data(Self.fixture.utf8))
        let unit = try #require(file.customUnits.first)
        #expect(unit.roaInfos.map(\.administrationRoute) == ["ORAL", "INSUFFLATED", "TELEPATHIC"])

        let oral = try #require(unit.roaInfos.first)
        #expect(oral.doseInfo == PsyLogRoaDose(lightMin: 10, commonMin: 20, strongMin: 35, heavyMin: 60))
        let peak = try #require(oral.durationInfo?.peak?.minutes)
        #expect(peak.low == 120 && peak.high == 180)

        let total = try #require(unit.roaInfos[1].durationInfo?.total?.minutes)
        #expect(total.low == 180 && total.high == 240)
        #expect(PsyLogDurationRange(min: 30, max: 90, units: "SECONDS").minutes?.high == 1.5)
        #expect(PsyLogDurationRange(min: 1, max: 2, units: "fortnights").minutes == nil)
    }

    @Test
    func `A custom substance imports with each route's doses and durations`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()

        let summary = try DataExportImport.importJSON(data: Data(Self.fixture.utf8), context: context, customStore: store)

        #expect(summary.customSubstancesImported == 1)
        let custom = try #require(store.all.first { $0.name == Self.name })
        #expect(custom.notes == "From PsychonautWiki")
        #expect(custom.unit == "mg")
        // Logged insufflated twice and orally once.
        #expect(custom.defaultRoute == .insufflation)
        #expect(Set(custom.routeOverrides.keys) == [.oral, .insufflation])
        #expect(custom.routeOverrides[.oral] == RouteOverride(doses: Self.oralDoses, duration: Self.oralDuration))
        #expect(custom.routeOverrides[.insufflation] == RouteOverride(doses: Self.insufflatedDoses, duration: Self.insufflatedDuration))
        #expect(custom.doses == Self.insufflatedDoses)
        #expect(custom.duration == Self.insufflatedDuration)
    }

    @Test
    func `A custom substance with no doses logged defaults to its first route`() {
        let info = PsyLogRoaInfo(
            id: 1, creationDate: nil, administrationRoute: "SUBLINGUAL",
            doseInfo: PsyLogRoaDose(lightMin: 1, commonMin: 2, strongMin: 3, heavyMin: 4), durationInfo: nil,
        )
        let entry = PsyLogCustomRoutes.entry(name: "X", unit: "mg", notes: "", roaInfos: [info], loggedRoute: nil)
        #expect(entry.defaultRoute == .sublingual)
        #expect(entry.doses == DoseRange(light: 1 ... 2, common: 2 ... 3, strong: 3 ... 4, heavy: 4))
    }

    @Test
    func `Re-import fills an existing empty custom substance`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        store.add(CustomSubstanceEntry(name: Self.name, defaultRoute: .oral, unit: "mg"))

        let summary = try DataExportImport.importJSON(data: Data(Self.fixture.utf8), context: context, customStore: store)

        #expect(summary.customSubstancesImported == 1)
        #expect(store.all.filter { $0.name == Self.name }.count == 1)
        let custom = try #require(store.all.first { $0.name == Self.name })
        // The default route is the journal's own.
        #expect(custom.defaultRoute == .oral)
        #expect(custom.notes == "From PsychonautWiki")
        #expect(custom.doses == Self.oralDoses)
        #expect(custom.duration == Self.oralDuration)
        #expect(custom.routeOverrides[.insufflation]?.doses == Self.insufflatedDoses)
    }

    @Test
    func `Re-import never replaces what an existing custom substance states`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        let ownDoses = DoseRange(light: 1 ... 2, common: 2 ... 4, strong: 4 ... 8, heavy: 8)
        let ownDuration = DurationProfile(
            onset: DurationRange(min: 5, max: 10), comeup: nil, peak: nil, offset: nil, afterglow: nil,
            total: DurationRange(min: 60, max: 90),
        )
        // Oral states its doses and leaves its durations empty. Insufflated is
        // measured in micrograms here, so the file's milligram tiers can't
        // fill it.
        let insufflated = RouteOverride(unit: "µg", duration: ownDuration)
        store.add(CustomSubstanceEntry(
            name: Self.name, defaultRoute: .oral, unit: "mg", notes: "Mine",
            doses: ownDoses, routeOverrides: [.insufflation: insufflated],
        ))

        let first = try DataExportImport.importJSON(data: Data(Self.fixture.utf8), context: context, customStore: store)

        #expect(first.customSubstancesImported == 1)
        let custom = try #require(store.all.first { $0.name == Self.name })
        #expect(custom.notes == "Mine")
        #expect(custom.unit == "mg")
        #expect(custom.doses == ownDoses)
        #expect(custom.duration == Self.oralDuration)
        #expect(custom.routeOverrides[.insufflation] == insufflated)

        let second = try DataExportImport.importJSON(data: Data(Self.fixture.utf8), context: context, customStore: store)

        #expect(second.customSubstancesImported == 0)
        #expect(store.all.first { $0.name == Self.name } == custom)
    }

    @Test
    func `A custom substance's routes survive a PsychonautWiki export and import`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let source = try ModelContext(makeTestContainer())
        let sourceStore = try makeIsolatedCustomStore()
        sourceStore.add(CustomSubstanceEntry(
            name: Self.name, defaultRoute: .insufflation, unit: "mg", notes: "Round trip",
            doses: Self.insufflatedDoses,
            routeOverrides: [
                .insufflation: RouteOverride(doses: Self.insufflatedDoses),
                .oral: RouteOverride(doses: Self.oralDoses, duration: Self.oralDuration),
            ],
        ))
        source.insert(DoseEntry(
            substance: Self.name, amount: 10, unit: "mg", route: .insufflation,
            timestamp: Date(timeIntervalSince1970: 1_797_136_717),
        ))
        try source.save()

        let file = try DataExportImport.makePsyLogFile(context: source, customStore: sourceStore)
        let data = try JSONEncoder().encode(file)

        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let unit = try #require((json["customUnits"] as? [[String: Any]])?.first)
        let roaInfos = try #require(unit["roaInfos"] as? [[String: Any]])
        #expect(roaInfos.compactMap { $0["administrationRoute"] as? String } == ["INSUFFLATED", "ORAL"])
        #expect(Set(roaInfos.compactMap { $0["id"] as? Int }).count == 2)
        // A route with no phases writes a null durationInfo, as PW does.
        #expect(roaInfos.first?["durationInfo"] is NSNull)
        let oralDuration = try #require(roaInfos.last?["durationInfo"] as? [String: Any])
        #expect((oralDuration["peak"] as? [String: Any])?["units"] as? String == "MINUTES")

        let target = try ModelContext(makeTestContainer())
        let targetStore = try makeIsolatedCustomStore()
        try DataExportImport.importJSON(data: data, context: target, customStore: targetStore)

        let custom = try #require(targetStore.all.first { $0.name == Self.name })
        #expect(custom.notes == "Round trip")
        #expect(custom.defaultRoute == .insufflation)
        #expect(custom.routeOverrides[.insufflation]?.doses == Self.insufflatedDoses)
        #expect(custom.routeOverrides[.oral] == RouteOverride(doses: Self.oralDoses, duration: Self.oralDuration))
    }

    /// PW's Android journal requires all four tier starts on every route it
    /// reads, so a route missing one stays out of the file.
    @Test
    func `A route without every tier start is not exported`() {
        let custom = CustomSubstanceEntry(
            name: "X", defaultRoute: .oral, unit: "mg",
            routeOverrides: [
                .oral: RouteOverride(doses: DoseRange(light: 1 ... 2, common: 2 ... 3)),
                .rectal: RouteOverride(doses: DoseRange(light: 1 ... 2, common: 2 ... 3, strong: 3 ... 4)),
                .intravenous: RouteOverride(unit: "µg", doses: Self.oralDoses),
            ],
        )
        var nextID = 7
        let infos = PsyLogCustomRoutes.roaInfos(for: custom, creationDate: 0, nextID: &nextID)
        #expect(infos.map(\.administrationRoute) == ["RECTAL"])
        #expect(infos.first?.doseInfo == PsyLogRoaDose(lightMin: 1, commonMin: 2, strongMin: 3, heavyMin: 4))
        #expect(infos.first?.id == 7)
        #expect(nextID == 8)
    }

    /// PsychonautWiki has no topical route, so Topical goes out as
    /// TRANSDERMAL, and never in place of a Transdermal route of its own.
    @Test
    func `Topical gives way to a Transdermal route of the substance's own`() {
        let topical = DoseRange(light: 1 ... 2, common: 2 ... 3, strong: 3 ... 4, heavy: 4)
        let custom = CustomSubstanceEntry(
            name: "X", defaultRoute: .topical, unit: "mg",
            routeOverrides: [.topical: RouteOverride(doses: topical), .transdermal: RouteOverride(doses: Self.oralDoses)],
        )
        var nextID = 0
        let infos = PsyLogCustomRoutes.roaInfos(for: custom, creationDate: 0, nextID: &nextID)
        #expect(infos.map(\.administrationRoute) == ["TRANSDERMAL"])
        #expect(infos.first?.doseInfo == PsyLogRoaDose(lightMin: 10, commonMin: 20, strongMin: 35, heavyMin: 60))

        let alone = CustomSubstanceEntry(name: "Y", defaultRoute: .topical, unit: "mg", routeOverrides: [.topical: RouteOverride(doses: topical)])
        let only = PsyLogCustomRoutes.roaInfos(for: alone, creationDate: 0, nextID: &nextID)
        #expect(only.map(\.administrationRoute) == ["TRANSDERMAL"])
        #expect(only.first?.doseInfo == PsyLogRoaDose(lightMin: 1, commonMin: 2, strongMin: 3, heavyMin: 4))
    }
}
