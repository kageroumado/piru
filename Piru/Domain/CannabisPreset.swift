import Foundation

/// A named amount of cannabis as milligrams of Δ9-THC, filled into a staged
/// dose with one tap: a standard joint, a standard THC unit, or one the person
/// saved. Picking one logs a numeric dose, so it counts in body load, totals
/// and tolerance like any weighed one; the amount-less forms (a vape by level,
/// a joint by the piece) stay beside it.
///
/// A saved preset is a ``CustomUnitPreset`` of Cannabis: the same row the unit
/// menu lists under Custom Units, so a preset and a custom unit can never say
/// two different things about one name.
struct CannabisPreset: Identifiable, Hashable {
    /// `builtin.<case>` for a built-in, the saved row's `syncID` for one of the person's.
    let id: String
    let name: String
    let amount: Double
    let unit: String
    /// The route the preset is taken by; `nil` when it fits any (a standard
    /// THC unit is the same 5 mg eaten or smoked).
    let route: RouteOfAdministration?
    let isBuiltIn: Bool

    /// The substance the presets belong to.
    static let substanceName = "Cannabis"

    static func applies(to substanceName: String) -> Bool {
        substanceName.caseInsensitiveCompare(Self.substanceName) == .orderedSame
    }

    /// "7 mg", as the menu and the manager show it.
    var detailLabel: String {
        "\(amount.doseFormatted) \(unit.unitDisplay(for: amount))"
    }
}

// MARK: - Built-in

extension CannabisPreset {
    /// The built-in presets, each a published figure for THC in the material
    /// before any is burned or vaporized: the PK model applies the inhaled
    /// bioavailability itself (`pk_routes`, Huestis 2007), so the logged
    /// milligrams are what the joint or the unit holds.
    ///
    /// No "typical vape session" preset: no controlled or survey study we
    /// could find states THC per session or per puff for a dry-herb vaporizer
    /// or a cartridge, and a guessed figure would read exactly like these two.
    static var builtIns: [CannabisPreset] {
        [
            CannabisPreset(
                id: "builtin.standardJoint",
                name: String(localized: "Standard joint"),
                amount: Sourced.standardJointMg,
                unit: "mg",
                route: .inhalation,
                isBuiltIn: true,
            ),
            CannabisPreset(
                id: "builtin.standardTHCUnit",
                name: String(localized: "Standard THC unit"),
                amount: Sourced.standardTHCUnitMg,
                unit: "mg",
                route: nil,
                isBuiltIn: true,
            ),
        ]
    }

    private enum Sourced {
        /// Casajuana Kögel C, et al. The Standard Joint Unit. Drug Alcohol Depend
        /// 2017;176:109–116, doi:10.1016/j.drugalcdep.2017.03.010 (PMID 28531767).
        /// 315 joints donated in Barcelona and assayed: herbal joints held a median
        /// 6.56 mg Δ9-THC, hashish joints 7.94 mg, which the authors round to one
        /// Standard Joint Unit of 7 mg (0.25 g of cannabis). European joints are
        /// often rolled with tobacco; this is THC per joint, not per gram.
        static let standardJointMg = 7.0
        /// Freeman TP, Lorenzetti V. 'Standard THC units': a proposal to
        /// standardize dose across all cannabis products and methods of
        /// administration. Addiction 2020;115(7):1207–1216, doi:10.1111/add.14842.
        /// Proposes one unit of 5 mg THC for every product and route.
        static let standardTHCUnitMg = 5.0
    }
}

// MARK: - Saved

extension CannabisPreset {
    init(saved preset: CustomUnitPreset) {
        self.init(
            id: preset.syncID.uuidString,
            name: preset.label,
            amount: preset.amountPerUnit,
            unit: preset.unit,
            route: nil,
            isBuiltIn: false,
        )
    }

    /// The built-ins, then the person's own in their order.
    static func all(store: CustomUnitStore = .shared) -> [CannabisPreset] {
        builtIns + store.presets(forSubstanceNamed: substanceName).map(CannabisPreset.init(saved:))
    }

    /// The preset a staged dose is exactly, if any: a measured dose of the
    /// preset's amount. Milligrams match across "mg" and the ladder's "mg THC".
    static func matching(
        amount: Double,
        unit: String,
        isMeasured: Bool,
        in presets: [CannabisPreset],
    ) -> CannabisPreset? {
        guard isMeasured, amount > 0 else { return nil }
        return presets.first { preset in
            if let scale = DoseEquivalent.milligramScale(ofDoseUnit: unit),
               let presetScale = DoseEquivalent.milligramScale(ofDoseUnit: preset.unit) {
                return abs(preset.amount * presetScale - amount * scale) < Self.matchTolerance
            }
            return preset.unit.caseInsensitiveCompare(unit) == .orderedSame
                && abs(preset.amount - amount) < Self.matchTolerance
        }
    }

    /// The unit a preset is staged in: the one a weighed dose of `substance`
    /// on `route` uses, when that is milligrams (the ladder's "mg THC"), so the
    /// level and the weighed amount read in one unit; else the preset's own.
    func stagingUnit(substance: Substance?, route: RouteOfAdministration) -> (unit: String, amount: Double) {
        guard let ladderUnit = substance?.unit(for: route),
              let ladderScale = DoseEquivalent.milligramScale(ofDoseUnit: ladderUnit),
              let ownScale = DoseEquivalent.milligramScale(ofDoseUnit: unit)
        else { return (unit, amount) }
        return (ladderUnit, amount * ownScale / ladderScale)
    }

    private static let matchTolerance = 0.000_1
}
