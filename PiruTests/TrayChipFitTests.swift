import CoreGraphics
import Testing
@testable import Piru

@Suite("Tray chip fit")
struct TrayChipFitTests {
    /// Widths measured off the simulator: When 93, "Food" 79 / icon 40,
    /// "Location" 105 / icon 40, "Tags" 76 / icon 40.
    private func fit(available: CGFloat) -> TrayChipFit {
        TrayChipFit(
            available: available, when: 93,
            mealLabeled: 79, mealIcon: 40,
            locationLabeled: 105, locationIcon: 40,
            tagsLabeled: 76, tagsIcon: 40,
        )
    }

    @Test
    func `Every title shows when all secondary chips fit`() {
        #expect(fit(available: 390).tier(showsMeal: true, mealSet: false, locationSet: false, tagsSet: false) == 0)
        #expect(TrayChipFit.showsLabel(tier: 0, isSet: false))
    }

    @Test
    func `Unset secondary chips collapse together symmetrically when they do not all fit`() {
        let fit = fit(available: 350)
        let tier = fit.tier(showsMeal: true, mealSet: false, locationSet: false, tagsSet: false)
        #expect(tier == 1)
        #expect(!TrayChipFit.showsLabel(tier: tier, isSet: false))
        #expect(TrayChipFit.showsLabel(tier: tier, isSet: true))
    }

    @Test
    func `Set chips keep their value in tier 1 and collapse only when tier 1 overflows`() {
        let tight = fit(available: 240)
        let tier = tight.tier(showsMeal: true, mealSet: true, locationSet: true, tagsSet: false)
        #expect(tier == 2)
        #expect(!TrayChipFit.showsLabel(tier: tier, isSet: true))
    }

    @Test
    func `Without an oral dose the Food chip takes no room`() {
        #expect(fit(available: 300).tier(showsMeal: false, mealSet: false, locationSet: false, tagsSet: false) == 0)
    }

    @Test
    func `An unmeasured row draws every title`() {
        #expect(fit(available: 0).tier(showsMeal: true, mealSet: true, locationSet: true, tagsSet: true) == 0)
    }
}
