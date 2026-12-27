import Foundation
import Testing
@testable import Piru

/// ``StagedDose/makeEntry(timestamp:tags:meal:location:)``, the one mapping
/// from a staged dose to a journal entry, called with the context each of its
/// two callers has: the tray's Log button (tray-wide tags, meal, location) and
/// the Log Dose shortcut (tags and meal from the request).
@MainActor
@Suite("Staged dose to entry")
struct StagedDoseEntryTests {
    private let time = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func staged(
        _ name: String = "Caffeine", amount: Double = 100, unit: String = "mg", route: RouteOfAdministration = .oral,
    ) -> StagedDose {
        StagedDose(substanceName: name, amount: amount, unit: unit, route: route)
    }

    @Test
    func `A tray-shaped call carries every tray-wide value and per-dose flag`() {
        var dose = staged()
        dose.components.append(.init(amount: 50, count: 2))
        dose.note = "with breakfast"
        dose.isBackgroundMed = true
        dose.hadGrapefruit = true
        dose.isExcludedFromInventory = true
        dose.combinationName = "Morning stack"
        let location = PickedLocation(name: "Home", latitude: 48.85, longitude: 2.35)

        let entry = dose.makeEntry(timestamp: time, tags: ["work", "focus"], meal: .light, location: location)

        #expect(entry.substance == "Caffeine")
        #expect(entry.amount == 200)
        #expect(entry.unit == "mg")
        #expect(entry.route == .oral)
        #expect(entry.timestamp == time)
        #expect(entry.notes == "with breakfast")
        #expect(entry.tags == ["work", "focus"])
        #expect(entry.isBackgroundMed)
        #expect(entry.hadGrapefruit == true)
        #expect(entry.isExcludedFromInventory)
        #expect(entry.meal == .light)
        #expect(entry.locationName == "Home")
        #expect(entry.latitude == 48.85)
        #expect(entry.longitude == 2.35)
        #expect(entry.combinationName == "Morning stack")
        #expect(!entry.isUnknownDose)
    }

    @Test
    func `A Shortcuts-shaped call leaves the tray-only fields empty`() {
        var dose = staged()
        dose.note = ""
        let entry = dose.makeEntry(timestamp: time, tags: [], meal: .full)

        #expect(entry.amount == 100)
        #expect(entry.notes == nil)
        #expect(entry.tags.isEmpty)
        #expect(entry.meal == .full)
        #expect(!entry.isBackgroundMed)
        #expect(!entry.isExcludedFromInventory)
        #expect(entry.hadGrapefruit == nil)
        #expect(entry.locationName == nil)
        #expect(entry.latitude == nil)
        #expect(entry.longitude == nil)
        #expect(entry.injectionSite == nil)
        #expect(entry.drinkName == nil)
    }

    @Test
    func `Tags are trimmed and blank ones dropped`() {
        let entry = staged().makeEntry(timestamp: time, tags: [" party ", "", "   ", "night"])
        #expect(entry.tagsRaw == "party,night")
    }

    @Test
    func `A meal lands on oral doses only`() {
        let oral = staged(route: .oral).makeEntry(timestamp: time, meal: .full)
        let insufflated = staged(route: .insufflation).makeEntry(timestamp: time, meal: .full)
        #expect(oral.meal == .full)
        #expect(insufflated.meal == nil)
    }

    @Test
    func `A staged drink keeps its volume, strength and name`() {
        var dose = staged("Alcohol", amount: 16, unit: "g")
        dose.volumeML = 330
        dose.abv = 6
        dose.drinkName = "IPA"
        let entry = dose.makeEntry(timestamp: time)
        #expect(entry.volumeML == 330)
        #expect(entry.abv == 6)
        #expect(entry.drinkName == "IPA")
    }

    @Test
    func `An unknown amount commits as unknown with no by-volume detail`() {
        var dose = staged("Morphine", amount: 0.5, unit: "g")
        dose.combinationName = "Oral solution"
        dose.volumeML = 0.25
        dose.abv = 2
        dose.drinkName = "Vial"
        dose.isUnknownAmount = true
        dose.isExcludedFromInventory = true
        #expect(dose.isLiquidCombinationRow)

        let entry = dose.makeEntry(timestamp: time)

        #expect(entry.isUnknownDose)
        #expect(!entry.isExcludedFromInventory)
        #expect(entry.amount == 0)
        #expect(entry.volumeML == nil)
        #expect(entry.abv == nil)
        #expect(entry.drinkName == nil)
        #expect(entry.combinationName == "Oral solution")
    }

    @Test
    func `An injection site is kept only on a route that takes one`() {
        let site = InjectionSite(area: .thigh, side: .left)
        var injected = staged("Testosterone", amount: 100, route: .intramuscular)
        injected.injectionSite = site
        var oral = staged()
        oral.injectionSite = site

        #expect(injected.makeEntry(timestamp: time).injectionSite == site)
        #expect(oral.makeEntry(timestamp: time).injectionSite == nil)
    }

    @Test
    func `Count units commit as counted doses and format singular or plural`() {
        let puff = staged("Nicotine", amount: 1, unit: "puffs", route: .inhalation)
        #expect(puff.amountLabel == "1 puff")
        let entry = puff.makeEntry(timestamp: time)
        #expect(entry.amount == 1)
        #expect(entry.unit == "puffs")

        let cigs = staged("Nicotine", amount: 2, unit: "cigarettes", route: .inhalation)
        #expect(cigs.amountLabel == "2 cigarettes")
    }

    @Test
    func `An estimate in a colloquial unit converts its spread with its amount`() {
        var dose = staged("Alcohol", amount: 2, unit: "drink")
        dose.librarySubstance = Substance(
            name: "Alcohol", aliases: [], category: .depressant, defaultRoute: .oral, routes: [], effects: [],
        )
        dose.isApproximate = true
        dose.amountDeviation = 1

        let entry = dose.makeEntry(timestamp: time)

        #expect(entry.amount == 28)
        #expect(entry.unit == "g")
        #expect(entry.amountDeviation == 14)
    }

    @Test
    func `A form taken by level commits its level and no number`() {
        var dose = staged("Nicotine", amount: 4, route: .inhalation)
        dose.isApproximate = true
        dose.measure(as: .vape)
        #expect(dose.amountLabel == "Usual vape")
        dose.relativeAmount = .more

        let entry = dose.makeEntry(timestamp: time)

        #expect(entry.isUnknownDose)
        #expect(entry.amount == 0)
        #expect(entry.unit == "vape")
        #expect(entry.relativeAmount == .more)
        #expect(!entry.isApproximate)
    }

    @Test
    func `Giving a row a number drops its level`() {
        var dose = staged("Cannabis", route: .inhalation)
        dose.measure(as: .hookah)
        dose.measure(as: .joint)
        #expect(dose.relativeAmount == nil)
        #expect(dose.amountLabel == "1 joint")

        dose.measure(inMass: "mg")
        #expect(dose.totalAmount == 0)
        #expect(!dose.isUnknownAmount)
    }

    @Test
    func `A second tap on a level chip adds nothing to it`() {
        let tray = DoseTrayModel()
        for _ in 0 ..< 2 {
            tray.stage(substance: "Nicotine", route: .inhalation, amount: 0, unit: "vape", tint: nil, librarySubstance: nil)
        }
        #expect(tray.staged.count == 1)
        #expect(tray.staged.first?.relativeAmount == .usual)
        #expect(tray.staged.first?.components.count == 1)
        #expect(tray.isCommittable)
    }

    @Test
    func `setInventoryExcluded toggles every staged row in a combination without touching other rows`() {
        let tray = DoseTrayModel()
        var compA = staged("Paracetamol", amount: 500)
        compA.combinationName = "Co-codamol"
        var compB = staged("Codeine", amount: 30)
        compB.combinationName = "Co-codamol"
        let standalone = staged("Caffeine", amount: 90)
        tray.staged = [compA, compB, standalone]

        tray.setInventoryExcluded(true, ofCombination: "Co-codamol")
        #expect(tray.staged[0].isExcludedFromInventory)
        #expect(tray.staged[1].isExcludedFromInventory)
        #expect(!tray.staged[2].isExcludedFromInventory)

        tray.setInventoryExcluded(false, ofCombination: "Co-codamol")
        #expect(!tray.staged[0].isExcludedFromInventory)
        #expect(!tray.staged[1].isExcludedFromInventory)
    }
}

@Suite("Everyday forms")
struct EverydayFormTests {
    @Test
    func `Search finds a form by its name and lists each thing it can hold`() {
        #expect(EverydayDose.matching("vap").map(\.substance) == ["Nicotine", "Cannabis"])
        #expect(EverydayDose.matching("cigarettes").map(\.form) == [.cigarette])
        #expect(EverydayDose.matching("bong").map(\.form) == [.bowl])
        #expect(EverydayDose.matching("v").isEmpty)
    }

    @Test
    func `Forms are offered on the inhaled route only`() {
        #expect(EverydayForm.forms(of: "Nicotine", route: .inhalation) == [.cigarette, .vape, .hookah])
        #expect(EverydayForm.forms(of: "Nicotine", route: .buccal).isEmpty)
        #expect(EverydayForm.forms(of: "Caffeine", route: .inhalation).isEmpty)
    }

    @Test
    func `The editor's forms don't depend on the route`() {
        #expect(EverydayForm.forms(of: "Nicotine") == [.cigarette, .vape, .hookah])
        #expect(EverydayForm.forms(of: "Cannabis") == [.vape, .joint, .bowl])
        #expect(EverydayForm.forms(of: "Caffeine").isEmpty)
    }

    @Test @MainActor
    func `Correcting a weight's unit keeps the number, leaving a count or a level drops it`() {
        let model = StagedDoseEditorModel()
        var dose = StagedDose(substanceName: "Nicotine", amount: 2, unit: "mg", route: .inhalation)

        model.setUnit("g", item: &dose)
        #expect(dose.amount == 2)
        #expect(dose.unit == "g")

        model.setUnit(EverydayForm.cigarette.unit, item: &dose)
        #expect(dose.amount == 1)
        #expect(model.amountText == "1")

        model.setUnit("mg", item: &dose)
        #expect(dose.amount == 0)
        #expect(model.amountText.isEmpty)

        model.setUnit(EverydayForm.vape.unit, item: &dose)
        #expect(dose.isUnknownAmount)
        #expect(dose.relativeAmount == .usual)

        model.setUnit("mg", item: &dose)
        #expect(!dose.isUnknownAmount)
        #expect(dose.amount == 0)
        #expect(dose.makeEntry(timestamp: .now, tags: [], meal: nil, location: nil).relativeAmount == nil)
    }

    @Test
    func `RelativeAmount has five ordered steps resting on Usual and clamps slider inputs`() {
        #expect(RelativeAmount.allCases == [.little, .less, .usual, .more, .lot])
        #expect(RelativeAmount.defaultStep == .usual)
        #expect(RelativeAmount.usual.isDefault)
        #expect(!RelativeAmount.little.isDefault)

        #expect(RelativeAmount.clamped(1.0) == .little)
        #expect(RelativeAmount.clamped(2.4) == .less)
        #expect(RelativeAmount.clamped(2.6) == .usual)
        #expect(RelativeAmount.clamped(4.0) == .more)
        #expect(RelativeAmount.clamped(5.0) == .lot)
        #expect(RelativeAmount.clamped(-3.0) == .little)
        #expect(RelativeAmount.clamped(99.0) == .lot)
        #expect(RelativeAmount.clamped(.nan) == .usual)
        #expect(RelativeAmount.clamped(.infinity) == .usual)
    }

    @Test @MainActor
    func `Level-based everyday dose commits with relativeAmount, round-trips in EntryDraft, and renders as a dotted shape-only curve`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let tray = DoseTrayModel()
        tray.stageDraft(
            substance: "Nicotine",
            route: .inhalation,
            unit: EverydayForm.vape.unit,
            tint: nil,
            librarySubstance: SubstanceLibrary.lookup("Nicotine"),
        )
        #expect(tray.staged.count == 1)
        #expect(tray.staged[0].isUnknownAmount)
        #expect(tray.staged[0].relativeAmount == .usual)
        #expect(tray.isCommittable)

        tray.staged[0].relativeAmount = .more
        let entry = tray.staged[0].makeEntry(timestamp: .now)
        #expect(entry.isUnknownDose)
        #expect(entry.relativeAmount == .more)

        let draft = EntryDraft()
        draft.begin(from: entry, hasByVolumeCapability: false)
        #expect(draft.isUnknownDose)
        #expect(draft.relativeAmount == .more)
        #expect(draft.canCommit)

        let state = try #require(ActiveSubstanceState.from(entry: entry, tint: .neutral))
        #expect(state.isShapeOnly)
        #expect(state.doseIsUnscaled)
        #expect(state.heavyThresholdMagnitude == nil)
    }
}

@MainActor
@Suite("Estradiol ester picker")
struct EsterPickerTests {
    @Test
    func `Estradiol offers its catalog esters on injection and tablet routes even without a pre-resolved library handle`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let bareDose = StagedDose(substanceName: "Estradiol", amount: 4, unit: "mg", route: .intramuscular)
        #expect(bareDose.librarySubstance == nil)
        #expect(bareDose.substanceUID == nil)

        for route in [RouteOfAdministration.intramuscular, .subcutaneous, .oral, .sublingual, .buccal] {
            let forms = bareDose.esterForms(for: route)
            #expect(forms.contains("Valerate"), "Expected Valerate on \(route)")
            #expect(forms.contains("Cypionate"), "Expected Cypionate on \(route)")
            #expect(forms.contains("Enanthate"), "Expected Enanthate on \(route)")
            #expect(forms.contains("Undecylate"), "Expected Undecylate on \(route)")
        }

        #expect(bareDose.esterForms(for: .transdermal).isEmpty)
        #expect(bareDose.esterForms(for: .inhalation).isEmpty)
    }

    @Test
    func `Revalidation keeps a valid ester, clears on transdermal, and never auto-picks`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let imForms = EsterPicker.forms(forSubstanceName: "Estradiol", uid: nil, route: .intramuscular)
        let scForms = EsterPicker.forms(forSubstanceName: "Estradiol", uid: nil, route: .subcutaneous)
        let patchForms = EsterPicker.forms(forSubstanceName: "Estradiol", uid: nil, route: .transdermal)

        var unstated: String?
        EsterPicker.revalidate(&unstated, against: imForms)
        #expect(unstated == nil)

        var chosen: String? = "Valerate"
        EsterPicker.revalidate(&chosen, against: scForms)
        #expect(chosen == "Valerate")

        EsterPicker.revalidate(&chosen, against: patchForms)
        #expect(chosen == nil)
    }

    @Test
    func `StagedDose displayTitle folds chosen estradiol ester even without librarySubstance`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let dose = StagedDose(
            substanceName: "Estradiol",
            amount: 4,
            unit: "mg",
            route: .intramuscular,
            saltForm: "Valerate",
        )
        #expect(dose.displayTitle == "Estradiol Valerate")
    }
}
