import Foundation
import SwiftData
import Testing
@testable import Piru

/// Every in-app write of a dose or a med leaves the row as the launch's color
/// mint and ester backfill would: an ester typed into the name on its ester
/// facet, and a color row for the substance. That is what lets both passes wait
/// for rows that arrive from elsewhere.
@MainActor
@Suite("NamedRowWrite", .serialized)
struct NamedRowWriteTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    /// Run `body` in a profile of its own, so no other test's import moves its arrivals. Its
    /// per-profile values go to a scratch device-only file: a profile no journal file lists keeps
    /// them in one, and the test host can't write the App Group's.
    private func inOwnProfile(_ body: () async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("named-row-write-\(UUID().uuidString)")
        try await DeviceOnlyDefaults.$unlistedProfilesContainer.withValue(folder) {
            try await ProfileScope.$pinned.withValue(UUID()) {
                try await body()
            }
        }
    }

    private func colors(in context: ModelContext) throws -> [SubstanceColor] {
        try context.fetch(FetchDescriptor<SubstanceColor>())
    }

    /// The catalog warm, and the ester alias the tests type known to it.
    private func warmCatalog() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let ester = try #require(EsterIdentityBackfillMigration.esterIdentity(for: "Estradiol Valerate"))
        #expect(ester.base == "Estradiol" && ester.ester == "Valerate")
    }

    private func esterDose() -> DoseEntry {
        DoseEntry(substance: "Estradiol Valerate", amount: 5, unit: "mg", route: .intramuscular)
    }

    private func expectStamped(_ entry: DoseEntry, in context: ModelContext) throws {
        #expect(entry.substance == "Estradiol")
        #expect(entry.saltForm == "Valerate")
        #expect(entry.substanceUID != nil)
        #expect(try colors(in: context).hasColor(for: "Estradiol"))
    }

    // MARK: - Write paths

    @Test
    func `A single logged dose saves with its ester identity and color row`() async throws {
        try await warmCatalog()
        let container = try makeContainer()
        let context = container.mainContext
        let entry = esterDose()
        #expect(DoseLogService.shared.log(entry, in: context))
        try expectStamped(entry, in: context)
    }

    @Test
    func `A batch of logged doses saves with its ester identity and color rows`() async throws {
        try await warmCatalog()
        let container = try makeContainer()
        let context = container.mainContext
        let ester = esterDose()
        let caffeine = DoseEntry(substance: "Caffeine", amount: 100)
        DoseLogService.shared.logBatch([(ester, nil), (caffeine, nil)], colors: [], in: context)
        try expectStamped(ester, in: context)
        #expect(try colors(in: context).hasColor(for: "Caffeine"))
    }

    @Test
    func `An edited dose saves with its ester identity and color row`() async throws {
        try await warmCatalog()
        let container = try makeContainer()
        let context = container.mainContext
        let entry = esterDose()
        context.insert(entry)
        try context.save()

        let draft = EntryDraft()
        draft.begin(from: entry, hasByVolumeCapability: false)
        draft.amount = "6"
        let substance = SubstanceLibrary.lookup(entry.substance)
        #expect(SessionEditingService.shared.commit(draft, to: entry, substance: substance, in: context))
        #expect(entry.amount == 6)
        try expectStamped(entry, in: context)
    }

    @Test
    func `A saved med takes its ester identity and color row`() async throws {
        try await warmCatalog()
        let container = try makeContainer()
        let context = container.mainContext
        let item = DailyDoseItem(substance: "Estradiol Valerate", amount: 5, sortOrder: 0)
        context.insert(item)
        NamedRowWrite.prepare(item, in: context)
        try context.save()
        #expect(item.substance == "Estradiol")
        #expect(item.saltForm == "Valerate")
        #expect(try colors(in: context).hasColor(for: "Estradiol"))
    }

    @Test
    func `A quick-log chip and a favorite key on the ester facet`() async throws {
        try await warmCatalog()
        let container = try makeContainer()
        let context = container.mainContext
        QuickLogManager.record(
            [QuickLogManager.LoggedDose(substance: "Estradiol Valerate", route: .intramuscular, amount: 5, unit: "mg")],
            fixedOrder: false,
            context: context,
        )
        let chip = try #require(try context.fetch(FetchDescriptor<QuickLogDose>()).first)
        #expect(chip.substance == "Estradiol")
        #expect(chip.saltForm == "Valerate")

        #expect(FavoriteService.add(substance: "Estradiol Valerate", in: context))
        let favorite = try #require(try context.fetch(FetchDescriptor<FavoriteSubstance>()).first)
        #expect(favorite.substance == "Estradiol")
        #expect(favorite.saltForm == "Valerate")
        #expect(!FavoriteService.add(substance: "Estradiol Valerate", in: context))
    }

    @Test
    func `The decoy routine's doses save with their color rows`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try makeContainer()
        let context = container.mainContext
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        DecoyRoutine.log(
            [
                DecoyRoutine.Dose(substance: "Caffeine", amount: 95, unit: "mg", timestamp: at),
                DecoyRoutine.Dose(substance: "Caffeine", amount: 95, unit: "mg", timestamp: at.addingTimeInterval(86_400)),
                DecoyRoutine.Dose(substance: "Magnesium", amount: 200, unit: "mg", timestamp: at.addingTimeInterval(3_600)),
            ],
            into: context,
        )
        let rows = try colors(in: context)
        #expect(rows.map(\.substance).sorted() == ["Caffeine", "Magnesium"])
        // Hoisted out of `#expect`: with the key path SwiftFormat prefers, the macro expansion can't
        // prove the `rethrows` call non-throwing.
        let allDefault = rows.allSatisfy(\.usesDefault)
        #expect(allDefault)
    }

    // MARK: - The launch gate

    private static let journalFile = Data("""
    {
      "exportSource": "iOS Journal 15.0", "substanceCompanions": [], "customUnits": [],
      "experiences": [
        { "title": "", "text": "", "creationDate": 1700000000000, "sortDate": 1700000000000,
          "ingestions": [
            { "substanceName": "Modafinil", "dose": 100, "time": 1700000000000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
          ] }
      ]
    }
    """.utf8)

    private func runPasses(_ container: ModelContainer, defaults: UserDefaults) async {
        await AppLaunch.mintSubstanceColors(container: container, defaults: defaults)
        AppLaunch.backfillEsterIdentity(container: container, defaults: defaults)
    }

    @Test
    func `A launch after an in-app log skips the color and ester passes, and one after an import runs them`() async throws {
        try await warmCatalog()
        let container = try makeContainer()
        let context = container.mainContext
        let suite = "piru.tests.namedRowWrite.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        // An in-memory store has no file to snapshot.
        defaults[.esterIdentityBackfillSnapshotTaken] = true

        try await inOwnProfile {
            await runPasses(container, defaults: defaults)
            // A row saved past every write path: a pass that runs reclassifies
            // it, and the color mint gives its name a row.
            let probe = esterDose()
            context.insert(probe)
            try context.save()

            DoseLogService.shared.log(DoseEntry(substance: "Caffeine", amount: 100), in: context)
            await runPasses(container, defaults: defaults)
            #expect(probe.substance == "Estradiol Valerate")
            #expect(probe.saltForm == nil)
            #expect(try colors(in: context).hasColor(for: "Estradiol Valerate") == false)

            try DataExportImport.importJSON(data: Self.journalFile, context: context)
            await runPasses(container, defaults: defaults)
            #expect(try colors(in: context).hasColor(for: "Estradiol Valerate"))
            #expect(probe.substance == "Estradiol")
            #expect(probe.saltForm == "Valerate")
        }
    }

    @Test
    func `Renaming a custom substance's doses counts as an arrival`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try makeContainer()
        let context = container.mainContext
        try await inOwnProfile {
            context.insert(DoseEntry(substance: "ZZNamedRowWriteOld", amount: 1))
            try context.save()
            let before = LaunchPassGate.token(.arrivals, container: container)
            let outcome = CustomSubstanceRenameService.renameCustomSubstance(
                from: "ZZNamedRowWriteOld", to: "ZZNamedRowWriteNew", in: context, notify: false,
            )
            #expect(outcome.dosesRenamed == 1)
            #expect(LaunchPassGate.token(.arrivals, container: container) != before)
        }
    }
}
