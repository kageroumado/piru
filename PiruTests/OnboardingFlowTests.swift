import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("Onboarding: where each tap leads")
struct OnboardingFlowTests {
    private let concerta = MedicationChoice(substance: "Methylphenidate", productName: "Concerta")
    private let advil = MedicationChoice(substance: "Ibuprofen", productName: "Advil", rhythm: .asNeeded)

    @Test
    func `Single clinical selections set Medical mode and push pickers; Coffee and Drinks open Quick Log`() {
        for kind in [LogKind.medication, .supplements, .hormones] {
            var appliedMode: LibraryMode?
            let flow = OnboardingFlow(offersTour: false, applyLibraryMode: { appliedMode = $0 })
            flow.continueWith([kind])
            #expect(appliedMode == .medical)
            #expect(flow.path == [.pick(kind)])
            #expect(!flow.isFinished)
        }

        var formsMode: LibraryMode?
        let formsFlow = OnboardingFlow(offersTour: false, applyLibraryMode: { formsMode = $0 })
        formsFlow.continueWith([.everythingElse])
        #expect(formsMode == .full)
        #expect(formsFlow.path == [.forms])
        #expect(!formsFlow.isFinished)

        var coffeeMode: LibraryMode?
        let coffeeNav = AppNavigator(selectedTab: .journal)
        let coffeeFlow = OnboardingFlow(offersTour: false, applyLibraryMode: { coffeeMode = $0 })
        coffeeFlow.continueWith([.hotDrinks])
        #expect(coffeeMode == .medical)
        #expect(coffeeFlow.isFinished)
        OnboardingFlow.openLanding(navigator: coffeeNav)
        #expect(coffeeNav.sheetStack == [.quickLog(routine: nil, prefillSubstance: "Caffeine")])

        var drinkMode: LibraryMode?
        let drinkNav = AppNavigator(selectedTab: .journal)
        let drinkFlow = OnboardingFlow(offersTour: false, applyLibraryMode: { drinkMode = $0 })
        drinkFlow.continueWith([.drinks])
        #expect(drinkMode == .medical)
        #expect(drinkFlow.isFinished)
        OnboardingFlow.openLanding(navigator: drinkNav)
        #expect(drinkNav.sheetStack == [.quickLog(routine: nil, prefillSubstance: "Alcohol")])
    }

    @Test
    func `With the tour, every answer leads to the customize screen and nothing finishes`() {
        for kinds in [[LogKind.medication], [.hotDrinks], [.everythingElse], [.drinks, .hotDrinks]] as [Set<LogKind>] {
            let flow = OnboardingFlow(offersTour: true, applyLibraryMode: { _ in })
            flow.continueWith(kinds)
            #expect(flow.path == [.customize], "\(kinds)")
            #expect(!flow.isFinished)
        }

        let mixed: Set<LogKind> = [.medication, .everythingElse]
        let flow = OnboardingFlow(offersTour: true, applyLibraryMode: { _ in })
        flow.continueWith(mixed)
        flow.chooseLibraryMode(.full, for: mixed)
        #expect(flow.path == [.libraryMode(mixed), .customize])
    }

    @Test
    func `Mixed clinical and Everything Else selections push Library mode disambiguation before advancing`() {
        var appliedMode: LibraryMode?
        let flow = OnboardingFlow(offersTour: false, applyLibraryMode: { appliedMode = $0 })
        let mixed: Set<LogKind> = [.medication, .everythingElse]
        flow.toggle(.medication)
        flow.toggle(.everythingElse)
        flow.continueFromStart()

        #expect(appliedMode == nil, "Mode stays unset until the user chooses on the disambiguation screen")
        #expect(flow.path == [.libraryMode(mixed)])
        #expect(!flow.isFinished)

        flow.chooseLibraryMode(.medical, for: mixed)
        #expect(appliedMode == .medical)
        #expect(flow.path == [.libraryMode(mixed), .pick(.medication)])

        var fullApplied: LibraryMode?
        let fullFlow = OnboardingFlow(offersTour: false, applyLibraryMode: { fullApplied = $0 })
        let hrtMixed: Set<LogKind> = [.hormones, .supplements, .everythingElse]
        fullFlow.continueWith(hrtMixed)
        #expect(fullFlow.path == [.libraryMode(hrtMixed)])
        fullFlow.chooseLibraryMode(.full, for: hrtMixed)
        #expect(fullApplied == .full)
        #expect(fullFlow.path == [.libraryMode(hrtMixed), .pick(.hormones)])
    }

    @Test
    func `Multiple non-scheduled selections set mode and land in Journal without guessing a quick log`() {
        var everydayMode: LibraryMode?
        let everydayFlow = OnboardingFlow(offersTour: false, applyLibraryMode: { everydayMode = $0 })
        everydayFlow.continueWith([.hotDrinks, .drinks])
        #expect(everydayMode == .medical)
        #expect(everydayFlow.isFinished)

        var fullMode: LibraryMode?
        let fullFlow = OnboardingFlow(offersTour: false, applyLibraryMode: { fullMode = $0 })
        fullFlow.continueWith([.drinks, .everythingElse])
        #expect(fullMode == .full)
        #expect(fullFlow.isFinished)
    }

    @Test
    func `Scheduled medications go straight to setup; as-needed medications and everyday forms open Quick Log`() {
        let scheduled = OnboardingFlow(offersTour: false, applyLibraryMode: { _ in })
        scheduled.continueWith([.medication])
        scheduled.choose(concerta, kind: .medication)
        #expect(scheduled.path == [.pick(.medication), .setup(concerta, .medication)])
        #expect(!scheduled.isFinished)

        let asNeededNav = AppNavigator(selectedTab: .journal)
        let asNeeded = OnboardingFlow(offersTour: false, applyLibraryMode: { _ in })
        asNeeded.choose(advil, kind: .medication)
        #expect(asNeeded.isFinished)
        OnboardingFlow.openLanding(navigator: asNeededNav)
        #expect(asNeededNav.sheetStack == [
            .quickLog(routine: nil, prefillSubstance: "Ibuprofen", prefillDose: DosePrefill(productName: "Advil")),
        ])

        let cigNav = AppNavigator(selectedTab: .journal)
        let cigFlow = OnboardingFlow(offersTour: false, applyLibraryMode: { _ in })
        cigFlow.choose(.cigarette)
        #expect(cigFlow.isFinished)
        OnboardingFlow.openLanding(navigator: cigNav)
        #expect(cigNav.sheetStack == [
            .quickLog(
                routine: nil,
                prefillSubstance: "Nicotine",
                prefillDose: DosePrefill(unit: "cigarettes"),
                prefillRoute: .inhalation,
            ),
        ])
    }

    @Test
    func `Staging an everyday form draft seeds count or level defaults for Quick Log`() {
        let tray = DoseTrayModel()
        tray.stageDraft(substance: "Nicotine", route: .inhalation, unit: "cigarettes", tint: nil, librarySubstance: nil)
        #expect(tray.staged.last?.amount == 1)
        #expect(tray.staged.last?.isUnknownAmount == false)
        #expect(tray.staged.last?.wantsAmountFocus == false)

        tray.stageDraft(substance: "Nicotine", route: .inhalation, unit: "vape", tint: nil, librarySubstance: nil)
        #expect(tray.staged.last?.amount == 0)
        #expect(tray.staged.last?.isUnknownAmount == true)
        #expect(tray.staged.last?.relativeAmount == .usual)
        #expect(tray.staged.last?.wantsAmountFocus == false)
    }
}

@MainActor
@Suite("Onboarding: medications")
struct OnboardingMedicationTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    private func setup(_ choice: MedicationChoice, kind: LogKind = .medication, region: String? = "US") -> MedicationSetup {
        MedicationSetup(choice: choice, kind: kind, region: region)
    }

    @Test(arguments: ["US", "FR", "DE", nil])
    func `Every name offered is in the catalog`(region: String?) {
        for kind in [LogKind.medication, .supplements, .hormones] {
            let choices = StarterList.choices(for: kind, region: region)
            #expect(!choices.isEmpty)
            #expect(Set(choices.map(\.id)).count == choices.count)
            for choice in choices {
                #expect(SubstanceLibrary.lookup(choice.substance) != nil, "\(choice.substance)")
            }
        }
    }

    @Test
    func `A brand of one isomer names that isomer`() {
        #expect(MedicationChoice(substance: "Citalopram", productName: "Lexapro").detail(for: .medication) == "Escitalopram")
        #expect(MedicationChoice(substance: "Sertraline", productName: "Zoloft").detail(for: .medication) == "Sertraline")

        let seroplex = StarterList.choices(for: .medication, region: "FR").first { $0.productName == "Seroplex" }
        #expect(seroplex?.detail(for: .medication) == "Escitalopram")
        #expect(seroplex.map { setup($0, region: "FR").makeItem(amount: 10, remind: false, sortOrder: 0).isomer } == "S")
    }

    @Test
    func `Several strengths leave the choice open, and a scanned one is taken`() {
        var concerta = MedicationChoice(substance: "Methylphenidate", productName: "Concerta")
        let open = setup(concerta)
        #expect(open.strengths == [18, 27, 36, 54])
        #expect(open.amount == nil)
        open.pick(36)
        #expect(open.amount == 36)
        open.typeAmount()
        #expect(open.amount == nil)

        concerta.scannedAmount = 54
        let scanned = setup(concerta)
        #expect(scanned.amount == 54)
        #expect(!scanned.isTyping)
    }

    @Test
    func `A registry list of salt weights is not offered as strengths`() {
        #expect(SubstanceStore.boxStrengths(coded: ["27,977 mg", "55,95 mg"]) == nil)
        #expect(SubstanceStore.boxStrengths(coded: ["200 mg", "400 mg", "20 mg/mL"]) == BoxStrengths(amounts: [200, 400], unit: "mg"))
        #expect(SubstanceStore.boxStrengths(coded: []) == nil)
    }

    @Test
    func `Added times land across the day, stay under the cap, and one always remains`() {
        let setup = setup(MedicationChoice(substance: "Sertraline", productName: "Zoloft"))
        setup.addTime()
        #expect(setup.times == [8 * 60, 20 * 60])
        for _ in 0 ..< 5 {
            setup.addTime()
        }
        #expect(setup.times.count == MedicationSetup.maximumTimes)
        #expect(Set(setup.times).count == MedicationSetup.maximumTimes)
        for _ in 0 ..< 5 {
            setup.removeTime(at: 0)
        }
        #expect(setup.times.count == 1)
    }

    @Test
    func `The My Meds entry keeps the brand, the rhythm and the sorted times`() {
        let daily = setup(MedicationChoice(substance: "Methylphenidate", productName: "Concerta", rhythm: .daily(minutes: 20 * 60)))
        daily.addTime()
        let item = daily.makeItem(amount: 36, remind: true, sortOrder: 0)
        #expect(item.productName == "Concerta")
        #expect(item.amount == 36)
        #expect(item.reminderTimesMinutes == [8 * 60, 20 * 60])
        #expect(item.remind)

        let weeklySetup = setup(
            MedicationChoice(substance: "Estradiol", saltForm: "Valerate", route: .subcutaneous, unit: "mg", rhythm: .everyDays(7)),
            kind: .hormones,
        )
        #expect(weeklySetup.availableRoutes == [.subcutaneous, .intramuscular])
        weeklySetup.route = .intramuscular
        let weekly = weeklySetup.makeItem(amount: 4, remind: false, sortOrder: 0)
        #expect(weekly.frequency == .everyNDays)
        #expect(weekly.frequencyIntervalDays == 7)
        #expect(weekly.saltForm == "Valerate")
        #expect(weekly.route == .intramuscular)
        #expect(!weekly.remind)

        let estradiolSetup = setup(MedicationChoice(substance: "Estradiol", unit: "mg"), kind: .hormones)
        #expect(estradiolSetup.availableRoutes.contains(.subcutaneous))
        #expect(estradiolSetup.availableRoutes.contains(.sublingual))
        #expect(estradiolSetup.availableRoutes.contains(.transdermal))
        estradiolSetup.route = .subcutaneous
        #expect(estradiolSetup.makeItem(amount: 4, remind: false, sortOrder: 0).route == .subcutaneous)
    }

    @Test
    func `The previewed reminder hides the name and the dose when asked`() {
        let setup = setup(MedicationChoice(substance: "Methylphenidate", productName: "Concerta"))
        #expect(setup.reminder(hidingName: false).message == "Time to log your dose.")

        setup.pick(36)
        #expect(setup.reminder(hidingName: false).title == "Concerta")
        #expect(setup.reminder(hidingName: false).message?.contains("36 mg") == true)

        let hidden = setup.reminder(hidingName: true)
        #expect(hidden.title == DoseNotificationManager.unnamedTitle)
        #expect(hidden.message?.contains("36") != true)
    }

    @Test
    func `Scanning a box strength on setup selects a matching chip or switches to typing`() {
        let setup = setup(MedicationChoice(substance: "Methylphenidate", productName: "Concerta"))
        #expect(setup.amount == nil)
        setup.applyScanned(strength: 36, unit: "mg")
        #expect(setup.amount == 36)
        #expect(!setup.isTyping)

        setup.applyScanned(strength: 45, unit: "mg")
        #expect(setup.amount == 45)
        #expect(setup.isTyping)
    }

    @Test
    func `StarterList reads common_medications_by_country dynamically for US and JP`() {
        let previous = CountryCommonMedicationsCatalog.snapshot()
        defer { CountryCommonMedicationsCatalog.load(previous) }

        var testMap = previous
        testMap["JP"] = [
            CountryCommonMedication(countryCode: "JP", rank: 1, substanceID: 1, substanceName: "Acetaminophen", category: .analgesic, metricSource: "ndb", volume: 1_000),
            CountryCommonMedication(countryCode: "JP", rank: 2, substanceID: 2, substanceName: "Sertraline", category: .antidepressant, metricSource: "ndb", volume: 900),
            CountryCommonMedication(countryCode: "JP", rank: 3, substanceID: 3, substanceName: "Levothyroxine", category: .other, metricSource: "ndb", volume: 800),
        ]
        testMap["US"] = [
            CountryCommonMedication(countryCode: "US", rank: 1, substanceID: 1, substanceName: "Acetaminophen", category: .analgesic, metricSource: "meps", volume: 2_000),
            CountryCommonMedication(countryCode: "US", rank: 2, substanceID: 2, substanceName: "Methylphenidate", category: .stimulant, metricSource: "meps", volume: 1_800),
        ]
        CountryCommonMedicationsCatalog.load(testMap)

        let jpChoices = StarterList.choices(for: .medication, region: "JP")
        #expect(StarterList.title(for: .medication, region: "JP") == "Common in Japan")
        #expect(jpChoices.map(\.substance) == ["Acetaminophen", "Sertraline", "Levothyroxine"])
        #expect(jpChoices.first?.rhythm == .asNeeded)
        #expect(jpChoices.last?.unit == "µg")

        let usChoices = StarterList.choices(for: .medication, region: "US")
        #expect(StarterList.title(for: .medication, region: "US") == "Common in the US")
        #expect(usChoices.map(\.substance) == ["Acetaminophen", "Methylphenidate"])
        #expect(usChoices.first?.productName == "Tylenol")
        #expect(usChoices.first?.rhythm == .asNeeded)
    }

    @Test
    func `Medical mode starter and search rows pair brand with generic, suppress exact-match Add, and keep strengths`() throws {
        let previousBrandActive = LocalBrandName.isActive
        LocalBrandName.setActive(true)
        defer { LocalBrandName.setActive(previousBrandActive) }

        let zoloft = MedicationChoice(substance: "Sertraline", productName: "Zoloft")
        #expect(zoloft.title == "Zoloft")
        #expect(zoloft.detail(for: .medication) == "Sertraline")

        let lipitor = MedicationChoice(substance: "Atorvastatin", productName: "Lipitor")
        #expect(lipitor.title == "Lipitor")
        #expect(lipitor.detail(for: .medication) == "Atorvastatin")

        // Searching by generic name ("Sertraline") in Medical mode surfaces
        // the generic subtitle, suppresses "+ Add", and keeps Strength chips.
        let matches = SubstanceLibrary.searchMatches("Sertraline", limit: 10, mode: .medical)
        let sertralineMatch = try #require(matches.first { $0.substance.name == "Sertraline" })
        #expect(MedicationSearch.hasExactCatalogMatch(query: "Sertraline", in: matches))
        #expect(!MedicationSearch.hasExactCatalogMatch(query: "ZZNotARealMed", in: matches))

        let searchedChoice = MedicationChoice(sertralineMatch, kind: .medication)
        #expect(searchedChoice.detail(for: .medication) != searchedChoice.title)
        if searchedChoice.title == "Zoloft" {
            #expect(searchedChoice.detail(for: .medication) == "Sertraline")
        }

        let searchedSetup = setup(searchedChoice, kind: .medication, region: "US")
        #expect(searchedSetup.strengths == [25, 50, 100])
        #expect(!searchedSetup.isTyping)
    }
}

@MainActor
@Suite("Onboarding: a journal arriving")
struct OnboardingArrivalTests {
    @Test
    func `The census counts what came in and names what the catalog lacks`() async throws {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = container.mainContext
        let start = Date(timeIntervalSinceReferenceDate: 600_000_000)
        for (index, name) in ["Caffeine", "Caffeine", "Grandma's Tea"].enumerated() {
            context.insert(DoseEntry(
                substance: name, amount: 100, unit: "mg", route: .oral, timestamp: start.addingTimeInterval(Double(index) * 3_600),
            ))
        }
        try context.save()

        let census = await JournalCensus.take(container: container)
        #expect(census.doses == 3)
        #expect(census.substances == 2)
        #expect(census.since == start)
        #expect(census.unknownNames == ["Grandma's Tea"])
        #expect(!census.isEmpty)
    }

    @Test
    func `A build that doesn't sync offers no other device`() {
        #expect(!ImportSource.available(syncs: false).contains(.piruDevice))
        #expect(ImportSource.available(syncs: true).first == .piruDevice)
        for source in ImportSource.allCases where source != .piruDevice {
            #expect(!source.steps.isEmpty)
        }
    }

    @Test
    func `A file that isn't a journal says so and brings nothing in`() async throws {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        try Data("not a journal".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let arrival = JournalArrival(sheets: AppNavigator(selectedTab: .journal))
        await arrival.open(.success(url), in: container.mainContext)
        #expect(arrival.errorMessage != nil)
        #expect(arrival.arrivals == 0)
        #expect(!arrival.isWorking)
    }
}
