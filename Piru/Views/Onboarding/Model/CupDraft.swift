import SwiftData
import SwiftUI

/// The two families poured by the glass.
nonisolated enum CupFamily: Hashable {
    case hot
    case alcohol

    var substance: String {
        self == .hot ? "Caffeine" : "Alcohol"
    }

    var artwork: GlassArtwork {
        self == .hot ? .hotDrinks : .drinks
    }

    var types: [CupType] {
        self == .hot ? [.espresso, .filter, .latte, .blackTea, .greenTea] : [.beer, .wine, .spirit]
    }
}

/// A drink by the name people order it by.
nonisolated enum CupType: String, Hashable, CaseIterable, Identifiable {
    case espresso
    case filter
    case latte
    case blackTea
    case greenTea
    case beer
    case wine
    case spirit

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .espresso: "Espresso"
        case .filter: "Drip Coffee"
        case .latte: "Latte"
        case .blackTea: "Black Tea"
        case .greenTea: "Green Tea"
        case .beer: "Beer"
        case .wine: "Wine"
        case .spirit: "Spirit"
        }
    }

    /// Milligrams of caffeine in 100 mL as served, from USDA FoodData Central
    /// (SR Legacy, nutrient 262, per 100 g): brewed coffee 171890, restaurant
    /// espresso 171891, brewed black tea 173227, brewed green tea 171917. A
    /// latte is counted by the espresso in it. A drink with no entry there has
    /// no case here.
    var caffeineMgPer100ML: Double? {
        switch self {
        case .espresso, .latte: 212
        case .filter: 40
        case .blackTea: 20
        case .greenTea: 12
        case .beer, .wine, .spirit: nil
        }
    }

    /// The catalog's preset that holds this drink's usual strength.
    var presetKind: DrinkPreset.Kind? {
        switch self {
        case .beer: .beer
        case .wine: .wine
        case .spirit: .shot
        case .espresso, .filter, .latte, .blackTea, .greenTea: nil
        }
    }

    /// The sizes it is served in, in mL. An espresso and a latte are sized by
    /// their shots, 30 mL each (``isSizedByShots``).
    func sizes(region: String?) -> [Double] {
        switch self {
        case .espresso, .latte: [30, 60]
        case .filter: region == "US" ? [237, 355, 473] : [150, 240, 350]
        case .blackTea, .greenTea: [240, 350]
        case .beer: region == "US" ? [355, 473] : region == "GB" ? [284, 330, 568] : [250, 330, 500]
        case .wine: region == "US" ? [148] : [125, 175]
        case .spirit: region == "US" ? [44] : region == "GB" ? [25, 50] : [40]
        }
    }

    var isSizedByShots: Bool {
        self == .espresso || self == .latte
    }
}

/// A drink being poured: its kind, its size, and when.
@Observable
@MainActor
final class CupDraft {
    let family: CupFamily
    private let region: String?
    private(set) var type: CupType
    var volumeML: Double
    /// `nil` logs it now.
    var time: Date?

    init(family: CupFamily, region: String?) {
        self.family = family
        self.region = region
        let first = family.types[0]
        type = first
        volumeML = first.sizes(region: region)[0]
    }

    var sizes: [Double] {
        type.sizes(region: region)
    }

    func choose(_ type: CupType) {
        self.type = type
        if !sizes.contains(volumeML) { volumeML = sizes[min(1, sizes.count - 1)] }
    }

    /// The usual strength of an alcoholic drink, % ABV.
    var abv: Double? {
        guard let kind = type.presetKind else { return nil }
        return SubstanceLibrary.lookup(family.substance)?.byVolumeDosing?.drinkPresets.first { $0.kind == kind }?.defaultABV
    }

    /// What the glass holds, in the substance's own unit.
    var amount: Double {
        if let caffeine = type.caffeineMgPer100ML { return (volumeML * caffeine / 100).rounded() }
        guard let abv, let dosing = SubstanceLibrary.lookup(family.substance)?.byVolumeDosing else { return 0 }
        return dosing.canonicalAmount(volumeML: volumeML, strength: abv)
    }

    var unit: String {
        family == .hot ? "mg" : "g"
    }

    /// The drink as the tray would stage it.
    var staged: StagedDose {
        var dose = StagedDose(
            substanceName: family.substance, amount: amount, unit: unit, route: .oral,
            librarySubstance: SubstanceLibrary.lookup(family.substance),
        )
        dose.volumeML = volumeML
        // For a drink that isn't measured in ABV the strength is the amount in
        // each mL, as any other solution stores it.
        dose.abv = abv ?? type.caffeineMgPer100ML.map { $0 / 100 }
        dose.drinkName = String(localized: type.title)
        dose.isApproximate = true
        return dose
    }

    func sizeLabel(_ volumeML: Double) -> String {
        if type.isSizedByShots {
            return volumeML > 30 ? String(localized: "Double") : String(localized: "Single")
        }
        let volume = Measurement(value: volumeML, unit: UnitVolume.milliliters)
        return (region == "US" ? volume.converted(to: .fluidOunces) : volume)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0 ... 1))))
    }

    /// "~96 mg", as the Journal prints an estimate.
    var amountLabel: String {
        "~\(amount.doseFormatted) \(unit)"
    }

    func log(in context: ModelContext) -> LoggedLine {
        let entry = FirstLog.log(staged, at: time, in: context)
        return LoggedLine(
            title: String(localized: type.title), detail: "\(sizeLabel(volumeML)) · \(amountLabel)",
            time: entry.timestamp, tint: SubstanceColorStore.defaultTint(for: family.substance),
        )
    }
}
