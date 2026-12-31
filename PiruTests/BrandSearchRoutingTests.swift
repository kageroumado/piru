import Foundation
import SwiftData
import Testing
@testable import Piru

/// A search for a brand ("Concerta") titles its row with the brand and opens the
/// molecule's page (Methylphenidate) with that brand preselected in Branded
/// formulations — through the route, so a deep link lands the same way.
@Suite("Brand search routing")
@MainActor
struct BrandSearchRoutingTests {
    @Test(arguments: [
        ("メチルフェニデート", "Methylphenidate"), ("메틸페니데이트", "Methylphenidate"),
        ("アトモキセチン", "Atomoxetine"), ("아토목세틴", "Atomoxetine"),
        ("カフェイン", "Caffeine"), ("카페인", "Caffeine"),
    ])
    func `localized generic`(query: String, parent: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        for mode in LibraryMode.allCases {
            let hit = try #require(SubstanceLibrary.searchMatches(query, mode: mode).first)
            #expect(hit.substance.name == parent)
            #expect(hit.matchedBrand == nil)
            #expect(SubstanceLibrary.releaseForm(for: query) == nil)
        }
    }

    @Test(arguments: ["コンサータ", "コンサータ錠", "콘서타", "콘서타OROS서방정"])
    func `localized concerta`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        for mode in LibraryMode.allCases {
            let hit = try #require(SubstanceLibrary.searchMatches(query, mode: mode).first)
            #expect(hit.substance.name == "Methylphenidate")
            #expect(hit.matchedBrand == query)
            let product = try #require(SubstanceLibrary.catalogBrand(query, substanceUID: hit.substance.substanceUID))
            let profiles = SubstanceStore.shared.detailInsights(for: hit.substance).formulations
            #expect(product.timeline(in: profiles)?.name == "Concerta")
            #expect(product.hasCurve && product.hasStrengths)
            #expect(product.duration(fallback: nil) != nil)
            let entry = try logFromDetail(hit, amount: 18)
            let expected: [Double] = query.hasPrefix("コンサータ") ? [18, 27, 36] : [18, 27, 36, 54]
            #expect(SubstanceLibrary.productStrengths(for: query)?.strengths == expected)
            let fed = SubstanceLibrary.foodEffect(for: hit.substance.name, product: query)
            #expect(fed == SubstanceLibrary.foodEffect(for: hit.substance.name, product: "Concerta"))
            #expect(entry.productName == query)
            #expect(entry.releaseForm == "XR")
            #expect(entry.productDuration == SubstanceLibrary.productDuration(for: "Concerta"))
            #expect(entry.productRelease == SubstanceLibrary.productRelease(for: "Concerta"))
            #expect(entry.productEffectCourse == SubstanceLibrary.productEffectCourse(for: "Concerta"))
            #expect(EffectSubstanceCatalog.resolve(name: "Methylphenidate", product: query) == EffectSubstanceCatalog.resolve(name: "Concerta"))
            #expect(DoseEntry.productRelease(named: query, releaseForm: "IR") == nil)
        }
    }

    @Test(arguments: ["메디키넷", "메디키넷리타드", "메디키넷리타드캡슐"])
    func `korean medikinet`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        for mode in LibraryMode.allCases {
            let hit = try #require(SubstanceLibrary.searchMatches(query, mode: mode).first)
            #expect(hit.substance.name == "Methylphenidate")
            #expect(hit.matchedBrand == query)
            #expect(SubstanceLibrary.releaseForm(for: query) == "XR")
            let pack = try #require(SubstanceLibrary.productStrengths(for: query))
            #expect(pack.form == "capsule")
            #expect(pack.strengths == [5, 10, 20, 30, 40])
            let product = try #require(SubstanceLibrary.catalogBrand(query, substanceUID: hit.substance.substanceUID))
            let fallback = try #require(SubstanceLibrary.productDuration(for: "Concerta"))
            #expect(product.duration(fallback: fallback) == nil)
            #expect(!product.hasCurve && product.hasStrengths)
            let entry = try logFromDetail(hit, amount: 10)
            #expect(entry.productName == query)
            #expect(entry.releaseForm == "XR")
            #expect(!entry.hasModeledRelease)
        }
        #expect(SubstanceLibrary.releaseForm(for: "Medikinet") == nil)
    }

    @Test(arguments: ["ビバンセ", "ビバンセカプセル"])
    func `japanese vyvanse`(query: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        for mode in LibraryMode.allCases {
            let hit = try #require(SubstanceLibrary.searchMatches(query, mode: mode).first)
            #expect(hit.substance.name == "Lisdexamfetamine")
            #expect(hit.matchedBrand == query)
            #expect(SubstanceLibrary.releaseForm(for: query) == nil)
            #expect(SubstanceLibrary.productStrengths(for: query)?.strengths == [20, 30])
            let entry = try logFromDetail(hit, amount: 20)
            #expect(entry.productName == query)
            #expect(entry.releaseForm == nil)
            #expect(EffectSubstanceCatalog.resolve(name: query) == EffectSubstanceCatalog.resolve(name: "Vyvanse"))
        }
    }

    @Test(arguments: [
        ("コンサータ", "メチルフェニデート", "カフェイン"),
        ("콘서타", "메틸페니데이트", "카페인"),
    ])
    func `yesterdays medicine and coffee survive import`(brand: String, generic: String, coffee: String) async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: .now))
        let writer = try makeContext()
        let session = Session(startDate: yesterday)
        writer.insert(session)
        for (index, product) in ["Concerta", "Ritalin", brand, coffee].enumerated() {
            let hit = try #require(SubstanceLibrary.searchMatches(product).first)
            let dose = StagedDose(
                substanceName: hit.substance.name, amount: [18, 5, 27, 80][index], unit: "mg",
                route: .oral, productName: hit.matchedBrand,
            ).makeEntry(timestamp: yesterday.addingTimeInterval(Double(index * 60)))
            dose.session = session
            writer.insert(dose)
        }
        try writer.save()
        let data = try DataExportImport.exportJSON(format: .piru, context: writer)
        let reader = try makeContext()
        let customs = CustomSubstanceStore.forTesting(context: reader)
        let summary = try DataExportImport.importJSON(data: data, context: reader, customStore: customs)
        #expect(summary.dosesImported == 4)
        for context in [writer, reader] {
            let entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))
            let model = JournalModel()
            model.refreshColorMap([])
            await model.rebuildDerived(entries: entries, colors: [])
            func search(_ query: String) -> [DoseEntry] {
                model.regroup(
                    entries: entries, grouping: .byDay, groupKey: .substance, searchText: query,
                    stackRedoses: true, revision: 1, dayBoundaryHour: 4,
                )
                return model.filtered
            }
            #expect(search(coffee).map(\.substance) == ["Caffeine"])
            #expect(search(generic).count == 3)
            for query in [brand, "Concerta"] {
                let hits = search(query)
                #expect(hits.compactMap(\.productName) == [brand, "Concerta"])
                #expect(hits.allSatisfy { $0.releaseForm == "XR" && $0.productRelease != nil })
                #expect(hits.allSatisfy { Calendar.current.isDate($0.timestamp, inSameDayAs: yesterday) })
            }
        }
    }

    private func logFromDetail(_ hit: SubstanceMatch, amount: Double) throws -> DoseEntry {
        let product = SubstanceLibrary.catalogBrand(hit.matchedBrand, substanceUID: hit.substance.substanceUID)
        let route = RecordEntryButton.route(for: hit.substance.name, product: product)
        guard case let .quickLog(_, name, dose, _) = route else {
            throw TestError.unexpectedRoute
        }
        let tray = DoseTrayModel()
        let canonical = try #require(name)
        #expect(canonical == hit.substance.name)
        tray.stageDraft(
            substance: canonical, route: .oral, unit: "mg", tint: nil,
            librarySubstance: hit.substance, productName: dose?.productName,
        )
        var staged = try #require(tray.staged.first)
        staged.amount = amount
        return try reopened(staged)
    }

    private enum TestError: Error {
        case unexpectedRoute
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    private func reopened(_ staged: StagedDose) throws -> DoseEntry {
        let writer = try makeContext()
        writer.insert(staged.makeEntry(timestamp: .now))
        try writer.save()
        return try #require(ModelContext(writer.container).fetch(FetchDescriptor<DoseEntry>()).first)
    }

    @Test
    func `A brand hit carries the brand to the detail route`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let hit = try #require(SubstanceLibrary.searchMatches("Concerta", limit: 5).first)
        #expect(hit.substance.name == "Methylphenidate")
        #expect(hit.displayName == "Concerta")
        #expect(hit.matchedBrand == "Concerta")
    }

    @Test
    func `A matched alias that is not a brand carries none`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let hit = try #require(SubstanceLibrary.searchMatches("咖啡因", limit: 5).first)
        #expect(hit.matchedAlias == "咖啡因")
        #expect(hit.matchedBrand == nil)
        let koff = try #require(SubstanceLibrary.searchMatches("koff", limit: 5).first)
        #expect(koff.substance.name == "Caffeine")
        #expect(koff.matchedBrand == nil)
        #expect(koff.displayName == "Caffeine")
        let plain = try #require(SubstanceLibrary.searchMatches("Methylphenidate", limit: 5).first)
        #expect(plain.matchedBrand == nil)
    }

    @Test
    func `The detail page preselects a brand that has a curve, in the catalog's spelling`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let uid = try #require(SubstanceLibrary.lookup("Methylphenidate")?.substanceUID)
        #expect(SubstanceLibrary.catalogBrand("Concerta", substanceUID: uid)?.name == "Concerta")
        #expect(SubstanceLibrary.catalogBrand("concerta", substanceUID: uid)?.name == "Concerta")
        let plain = try #require(SubstanceLibrary.catalogBrand("Ritalin", substanceUID: uid))
        #expect(!plain.hasCurve)
        #expect(SubstanceLibrary.catalogBrand("Vyvanse", substanceUID: uid) == nil)
        #expect(SubstanceLibrary.catalogBrand(nil, substanceUID: uid) == nil)
    }

    @Test
    func `piru://substance/<name>?brand= decodes and round-trips`() throws {
        let url = try #require(URL(string: "piru://substance/Methylphenidate?brand=Concerta"))
        let outcome = DeepLink.decode(url)
        #expect(outcome?.tab == .library)
        #expect(outcome?.path == [.substance(name: "Methylphenidate", brand: "Concerta")])

        let snap = NavigatorSnapshot(
            selectedTab: .library,
            paths: [.library: [.substance(name: "Methylphenidate", brand: "Concerta")]],
        )
        let encoded = DeepLink.encode(snap)
        #expect(encoded?.absoluteString == "piru://substance/Methylphenidate?brand=Concerta")
        #expect(encoded.flatMap(DeepLink.decode)?.path == [.substance(name: "Methylphenidate", brand: "Concerta")])
    }

    @Test
    func `A persisted substance route without a brand still decodes`() throws {
        let legacy = Data(#"{"substance":{"name":"MDMA"}}"#.utf8)
        let route = try JSONDecoder().decode(PushRoute.self, from: legacy)
        #expect(route == .substance(name: "MDMA"))
        let roundTrip = try JSONDecoder().decode(PushRoute.self, from: JSONEncoder().encode(route))
        #expect(roundTrip == .substance(name: "MDMA", brand: nil))
    }
}
