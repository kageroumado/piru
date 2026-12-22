import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("Onboarding: where each tap leads")
struct OnboardingFlowTests {
    private let concerta = MedicationChoice(substance: "Methylphenidate", productName: "Concerta")
    private let line = LoggedLine(
        title: "Latte", detail: "", time: .now, tint: SubstanceColorStore.defaultTint(for: "Caffeine"),
    )

    @Test
    func `Every kind opens its own next screen`() {
        let expected: [LogKind: OnboardingRoute] = [
            .medication: .pick(.medication), .supplements: .pick(.supplements), .hormones: .pick(.hormones),
            .hotDrinks: .example(.cup(.hot)), .drinks: .example(.cup(.alcohol)), .everythingElse: .forms,
        ]
        for kind in LogKind.allCases {
            let flow = OnboardingFlow()
            flow.choose(kind)
            #expect(flow.path == [expected[kind]].compactMap(\.self))
        }
    }

    @Test
    func `A medication goes from the list to its example to its setup`() {
        let flow = OnboardingFlow()
        flow.choose(.medication)
        flow.choose(concerta, kind: .medication)
        flow.start(.medication(concerta, .medication))
        #expect(flow.path == [
            .pick(.medication), .example(.medication(concerta, .medication)), .setup(concerta, .medication),
        ])
        #expect(!flow.isFinished)
    }

    @Test
    func `Logging leaves no spent form behind, and Add Another opens a fresh one`() {
        let flow = OnboardingFlow()
        flow.choose(.hotDrinks)
        flow.start(.cup(.hot))
        flow.didLog(line)
        #expect(flow.path == [.example(.cup(.hot)), .logged])

        flow.logAnother()
        #expect(flow.path == [.example(.cup(.hot)), .cup(.hot)])
        flow.didLog(line)
        #expect(flow.logged.count == 2)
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

    @Test(arguments: ["US", "FR", "DE", nil])
    func `An example never sets two medications of one class side by side`(region: String?) {
        for choice in StarterList.choices(for: .medication, region: region) {
            let day = ExampleDay(.medication(choice, .medication), region: region)
            let names = StarterList.choices(for: .medication, region: region)
            let classes = day.items.compactMap { item in
                names.first { $0.title == item.title }.flatMap { SubstanceLibrary.lookup($0.substance)?.category }
            }
            #expect(classes.count == day.items.count)
            #expect(Set(classes).count == classes.count, "\(choice.title): \(day.items.map(\.title))")
        }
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

        let weekly = setup(
            MedicationChoice(substance: "Estradiol", saltForm: "Valerate", route: .intramuscular, unit: "mg", rhythm: .everyDays(7)),
            kind: .hormones,
        ).makeItem(amount: 4, remind: false, sortOrder: 0)
        #expect(weekly.frequency == .everyNDays)
        #expect(weekly.frequencyIntervalDays == 7)
        #expect(weekly.saltForm == "Valerate")
        #expect(!weekly.remind)
    }

    @Test
    func `The previewed reminder hides the name and the dose when asked`() {
        let setup = setup(MedicationChoice(substance: "Methylphenidate", productName: "Concerta"))
        setup.pick(36)
        #expect(setup.reminder(hidingName: false).title == "Concerta")
        #expect(setup.reminder(hidingName: false).message?.contains("36 mg") == true)

        let hidden = setup.reminder(hidingName: true)
        #expect(hidden.title == DoseNotificationManager.unnamedTitle)
        #expect(hidden.message?.contains("36") != true)
    }
}

@MainActor
@Suite("Onboarding: cups and spoken doses")
struct OnboardingFirstLogTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    @Test
    func `A cup holds its size times its strength`() {
        let cup = CupDraft(family: .hot, region: "FR")
        #expect(cup.amount == 64)
        cup.choose(.filter)
        #expect(cup.volumeML == 240)
        #expect(cup.amount == 96)
        #expect(cup.staged.isApproximate)
        #expect(cup.staged.drinkName == "Drip Coffee")
    }

    @Test
    func `Every drink of alcohol has a strength to count from`() {
        let drink = CupDraft(family: .alcohol, region: "US")
        for type in CupFamily.alcohol.types {
            drink.choose(type)
            #expect(drink.amount > 0, "\(type)")
            #expect(drink.sizes.contains(drink.volumeML))
        }
    }

    @Test
    func `A counted form logs its number, one nobody counts logs its level`() {
        let cigarettes = SpokenDose(form: .cigarette)
        cigarettes.count = 2
        #expect(cigarettes.staged.amount == 2)
        #expect(cigarettes.staged.unit == EverydayForm.cigarette.unit)
        #expect(!cigarettes.staged.isUnknownAmount)

        let vape = SpokenDose(form: .vape)
        vape.level = .lot
        #expect(vape.staged.isUnknownAmount)
        #expect(vape.staged.relativeAmount == .lot)
    }

    @Test
    func `The first morning's reminder comes at nine the next day`() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 23, minute: 30)))
        let fire = MorningReminder.fireDate(after: night, calendar: calendar)
        #expect(calendar.dateComponents([.day, .hour, .minute], from: fire) == DateComponents(day: 23, hour: 9, minute: 0))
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
