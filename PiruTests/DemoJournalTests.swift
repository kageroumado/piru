import Foundation
import SwiftData
import Testing
@testable import Piru

/// The demo journal shows in place of the person's own and must never reach
/// it: their store stays the one background work, sync and sharing find.
@MainActor
@Suite("Demo journal")
struct DemoJournalTests {
    private func demoContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(DemoJournal.storeName, isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    @Test
    func `The demo store is told apart by its name and stays in the process`() throws {
        let demo = try demoContainer()
        let plain = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        #expect(demo.isDemoJournal)
        #expect(demo.staysInProcess)
        #expect(!plain.isDemoJournal)
        #expect(!plain.staysInProcess)
    }

    @Test
    func `While the demo shows, the active profile's store is still the person's own`() throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = try #require(directory.openedActiveContainer)
        let demo = try demoContainer()
        let epoch = directory.storeEpoch

        directory.showDemo(demo)
        #expect(directory.showsDemo)
        #expect(directory.openedActiveContainer === demo)
        #expect(directory.journalContainer === own)
        #expect(directory.container(for: directory.activeProfileID, writable: true) === own)
        #expect(directory.storeEpoch > epoch)

        let returned = directory.hideDemo()
        #expect(returned === own)
        #expect(!directory.showsDemo)
        #expect(directory.openedActiveContainer === own)
        #expect(directory.hideDemo() == nil)
    }

    @Test
    func `A second demo does not stand in for the first`() throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = try #require(directory.openedActiveContainer)
        let first = try demoContainer()
        let second = try demoContainer()

        directory.showDemo(first)
        directory.showDemo(second)
        #expect(directory.openedActiveContainer === first)
        #expect(directory.hideDemo() === own)
    }

    @Test
    func `While the demo shows, a quick log cannot name someone else's journal`() throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let other = try directory.addProfile(name: "Ely")
        #expect(DoseRecipient.other(other.id, directory: directory) != nil)

        try directory.showDemo(demoContainer())
        #expect(DoseRecipient.other(other.id, directory: directory) == nil)
        directory.hideDemo()
        #expect(DoseRecipient.other(other.id, directory: directory) != nil)
    }

    @Test
    func `Delete Everything refuses the demo journal`() throws {
        let demo = try demoContainer()
        demo.mainContext.insert(DoseEntry(substance: "Caffeine", amount: 100, timestamp: .now))
        try demo.mainContext.save()

        #expect(throws: DemoJournalOnlyError.self) { try AllDataDeletion.deleteJournal(context: demo.mainContext) }
        #expect(try demo.mainContext.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
    }

    @Test
    func `Every screen that reaches settings opens in the person's own journal`() {
        #expect(SheetRoute.settings.changesOwnJournal)
        #expect(SheetRoute.timelineSettings.changesOwnJournal)
        #expect(SheetRoute.sourcePriority.changesOwnJournal)
        #expect(SheetRoute.personalizeSubstance(name: "Caffeine").changesOwnJournal)
        #expect(!SheetRoute.help.changesOwnJournal)
    }

    @Test
    func `Every persona seeds a journal with doses and a closed history`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let noon = try #require(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now))
        for persona in OnboardingAudienceProfile.Persona.allCases {
            let container = try demoContainer()
            let context = container.mainContext
            DemoJournalSeeder.seed(persona, in: context, now: noon)
            let doses = try context.fetch(FetchDescriptor<DoseEntry>())
            #expect(doses.count >= 10, "\(persona) seeded \(doses.count) doses")
            #expect(doses.allSatisfy { $0.timestamp <= noon }, "\(persona) seeded a dose in the future")
            // Every seeded name resolves, so each dose draws its curve.
            let unresolved = Set(doses.map(\.substance)).filter { SubstanceLibrary.lookup($0) == nil }
            #expect(unresolved.isEmpty, "\(persona) seeded unknown substances: \(unresolved.sorted())")
        }
    }

    @Test
    func `Scheduled personas seed My Meds and the others do not need it`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let noon = try #require(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now))
        for persona in [OnboardingAudienceProfile.Persona.dailyMeds, .hrt] {
            let container = try demoContainer()
            DemoJournalSeeder.seed(persona, in: container.mainContext, now: noon)
            let meds = try container.mainContext.fetchCount(FetchDescriptor<DailyDoseItem>())
            #expect(meds > 0, "\(persona) seeded no My Meds")
        }
    }

    @Test
    func `The audience picks the closest persona`() {
        func persona(_ kinds: Set<LogKind>, _ mode: LibraryMode = .medical, look: OnboardingAudienceProfile.Look = .classic) -> OnboardingAudienceProfile.Persona {
            OnboardingAudienceProfile(kinds: kinds, libraryMode: mode, sharesSessions: false, look: look).persona
        }
        #expect(persona([.medication]) == .dailyMeds)
        #expect(persona([.hormones]) == .hrt)
        #expect(persona([.hormones, .medication]) == .dailyMeds)
        #expect(persona([.drinks]) == .drinks)
        #expect(persona([.hotDrinks, .drinks]) == .drinks)
        #expect(persona([.supplements]) == .biohacker)
        #expect(persona([.medication], look: .instrument) == .biohacker)
        #expect(persona([.everythingElse], .full) == .explorer)
    }

    @Test
    func `The tour leaves out the scanner where no box is logged, and each tab not in the bar`() {
        let meds = OnboardingAudienceProfile(kinds: [.medication], libraryMode: .medical, sharesSessions: false, look: .classic)
        let drinks = OnboardingAudienceProfile(kinds: [.drinks], libraryMode: .medical, sharesSessions: false, look: .classic)
        let bar: [TabID] = [.journal, .tools, .insights, .search]
        #expect(GuidedTour.steps(for: meds, visible: bar, scans: true).contains(.scanner))
        #expect(!GuidedTour.steps(for: meds, visible: bar, scans: false).contains(.scanner))
        #expect(!GuidedTour.steps(for: drinks, visible: bar, scans: true).contains(.scanner))
        let noTools = GuidedTour.steps(for: meds, visible: [.journal, .insights], scans: true)
        #expect(!noTools.contains(.tools))
        #expect(!noTools.contains(.search))
        #expect(noTools.first == .logButton)
    }

    @Test
    func `Replay remembers what the first run was told`() throws {
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.demo-audience.\(UUID().uuidString)"))
        let empty = OnboardingAudienceProfile.remembered(in: defaults)
        #expect(empty.kinds == [.medication])
        let told = OnboardingAudienceProfile(kinds: [.hormones, .supplements], libraryMode: .medical, sharesSessions: true, look: .classic)
        OnboardingAudienceProfile.remember(told, in: defaults)
        let back = OnboardingAudienceProfile.remembered(in: defaults)
        #expect(back.kinds == [.hormones, .supplements])
        #expect(back.sharesSessions)
    }
}
