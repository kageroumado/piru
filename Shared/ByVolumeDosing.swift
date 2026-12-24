import Foundation

// MARK: - By-Volume Dosing

/// A substance whose natural input is a **concentration applied to a measured
/// volume** rather than a mass entered directly — alcohol by %ABV today, dissolved
/// solids (mg/mL) later. Substances opt in (alcohol is the only adopter in v1); the
/// capability owns the density constant and the canonical-unit conversion so the
/// dose form stays substance-agnostic.
///
/// The user measures in volume (a 330 mL can, a 175 mL glass); Piru stores the
/// canonical mass (grams of ethanol) the dose ladder and PK model run on. This type
/// is the exact, uncontested arithmetic between the two — not a model, no confidence
/// hedge: `grams = volume × (ABV/100) × density`.
nonisolated struct ByVolumeDosing: Hashable {
    /// How a strength figure maps onto a volume.
    enum Concentration: Hashable {
        /// Percent volume-by-volume of a liquid with the given density (g/mL).
        /// Alcohol: the strength field is ABV %, ethanol density 0.789 g/mL at 20 °C.
        case percentByVolume(densityGramsPerML: Double)
        /// A dissolved solid at a concentration in ``canonicalUnit`` per mL — the
        /// strength field *is* that concentration (mg/mL for an injectable ester in
        /// oil). `mass = volume × concentration`, no density term. The concentration
        /// varies by ester and product, so it is user-entered per dose (and saved as
        /// a preset), never a shipped default.
        case massPerVolume
    }

    let concentration: Concentration
    /// The unit stored on the resulting `DoseEntry` — "g" for alcohol — and what
    /// the dose ladder / PK pipeline consume. The whole point of canonicalising.
    let canonicalUnit: String
    /// Mass of one colloquial "standard" unit in ``canonicalUnit`` — 14 g for a US
    /// standard drink. A gloss for reading an amount already logged, never a threshold.
    let standardUnitMass: Double
    /// What that colloquial unit is called on the dose form ("drink").
    let standardUnitLabel: String
    /// Tappable presets that pre-fill a volume + a default strength (Beer/Wine/…).
    /// First-class, not optional: the watch flow logs primarily from these.
    let drinkPresets: [DrinkPreset]

    /// Canonical-unit amount for a measured `volumeML` at the given `strength`.
    /// For `.percentByVolume`, `strength` is ABV % and the result is grams of ethanol.
    func canonicalAmount(volumeML: Double, strength: Double) -> Double {
        switch concentration {
        case let .percentByVolume(density):
            Self.grams(volumeML: volumeML, abv: strength, densityGramsPerML: density)
        case .massPerVolume:
            Self.mass(volumeML: volumeML, concentrationPerML: strength)
        }
    }

    /// Inverse of ``canonicalAmount(volumeML:strength:)`` — the volume that yields
    /// `amount` canonical units at `strength`. Keeps the By-Volume volume field
    /// consistent when the dose is edited by mass. 0 for a strength of 0.
    func volumeML(forAmount amount: Double, strength: Double) -> Double {
        switch concentration {
        case let .percentByVolume(density):
            Self.volumeML(grams: amount, abv: strength, densityGramsPerML: density)
        case .massPerVolume:
            Self.volumeML(mass: amount, concentrationPerML: strength)
        }
    }

    // MARK: Pure conversion

    /// Ethanol density at 20 °C (g/mL) and the US standard-drink mass (g), for the
    /// targets that cannot read `by_volume_dosing`: the watch (no database on the
    /// wrist) and the pure `Shared/Engines` conversions the widget and Live Activity
    /// run in their own processes, which link no GRDB. Everything inside the Piru
    /// target takes these off the resolved ``ByVolumeDosing`` capability instead.
    ///
    /// `ByVolumeDosingDBTests` asserts each equals its `by_volume_dosing` column, so
    /// the two can be one edit apart but never silently disagree. Never add a third
    /// declaration — that fork is what this pair exists to end.
    nonisolated static let ethanolDensityGramsPerML: Double = 0.789

    nonisolated static let usStandardDrinkGrams: Double = 14

    /// Grams of ethanol in `volumeML` of a drink at `abv` percent.
    /// `grams = volumeML × (abv / 100) × density`. Non-finite or non-positive
    /// inputs yield 0 (blank/garbled field → no dose, never a crash or NaN).
    nonisolated static func grams(
        volumeML: Double,
        abv: Double,
        densityGramsPerML: Double = ByVolumeDosing.ethanolDensityGramsPerML,
    ) -> Double {
        guard volumeML.isFinite, abv.isFinite, densityGramsPerML.isFinite,
              volumeML > 0, abv > 0, densityGramsPerML > 0
        else { return 0 }
        return volumeML * (abv / 100) * densityGramsPerML
    }

    /// Inverse of ``grams(volumeML:abv:densityGramsPerML:)`` — the volume in mL
    /// that yields `grams` of ethanol at the given `abv`. Used to keep the
    /// By Volume fields consistent when the dose is edited by grams (By Mass).
    /// Non-finite / non-positive inputs yield 0.
    nonisolated static func volumeML(
        grams: Double,
        abv: Double,
        densityGramsPerML: Double = ByVolumeDosing.ethanolDensityGramsPerML,
    ) -> Double {
        guard grams.isFinite, abv.isFinite, densityGramsPerML.isFinite,
              grams > 0, abv > 0, densityGramsPerML > 0
        else { return 0 }
        return grams / ((abv / 100) * densityGramsPerML)
    }

    /// Canonical mass in `volumeML` of a solution at `concentrationPerML` (e.g.
    /// mg of ester in mL of oil at mg/mL). `mass = volumeML × concentrationPerML`.
    /// Non-finite or non-positive inputs yield 0 (blank field → no dose, never NaN).
    nonisolated static func mass(volumeML: Double, concentrationPerML: Double) -> Double {
        guard volumeML.isFinite, concentrationPerML.isFinite,
              volumeML > 0, concentrationPerML > 0
        else { return 0 }
        return volumeML * concentrationPerML
    }

    /// Inverse of ``mass(volumeML:concentrationPerML:)`` — the volume that holds
    /// `mass` at `concentrationPerML`. Non-finite / non-positive inputs yield 0.
    nonisolated static func volumeML(mass: Double, concentrationPerML: Double) -> Double {
        guard mass.isFinite, concentrationPerML.isFinite,
              mass > 0, concentrationPerML > 0
        else { return 0 }
        return mass / concentrationPerML
    }

    /// US standard drinks (14 g) in a grams-of-ethanol amount, the same number
    /// everywhere: `AcetaldehydeCard.Load` grades a dose on it, so a regional count
    /// here would move that card's bands with the phone's region. The count a person
    /// reads beside the grams is ``AlcoholMeasure``.
    nonisolated static func standardDrinks(grams: Double) -> Double {
        guard grams.isFinite, grams > 0 else { return 0 }
        return grams / usStandardDrinkGrams
    }
}

// MARK: - Alcohol Measure

/// What an amount of ethanol is counted in where the user lives: units in the UK
/// and the Crown Dependencies, US standard drinks everywhere else.
nonisolated enum AlcoholMeasure: Hashable {
    /// 14 g of ethanol (NIAAA).
    case usStandardDrink
    /// 10 mL of ethanol
    /// ([NHS](https://www.nhs.uk/live-well/alcohol-advice/calculating-alcohol-units/)).
    case ukUnit

    /// The measure of the region set on this device.
    static var current: AlcoholMeasure {
        inRegion(Locale.current.region)
    }

    static func inRegion(_ region: Locale.Region?) -> AlcoholMeasure {
        guard let id = region?.identifier else { return .usStandardDrink }
        return ukUnitRegions.contains(id) ? .ukUnit : .usStandardDrink
    }

    private static let ukUnitRegions: Set<String> = ["GB", "GG", "IM", "JE"]

    /// Mass of ethanol in one of this measure.
    var grams: Double {
        switch self {
        case .usStandardDrink: ByVolumeDosing.usStandardDrinkGrams
        case .ukUnit: 10 * ByVolumeDosing.ethanolDensityGramsPerML
        }
    }

    /// How many of this measure `grams` of ethanol is, to the tenth it is shown at.
    /// Half a tenth rounds up, as drink labels print it (1.65 units is "1.7"); the
    /// sliver added first keeps a half that floating point left just short.
    /// Non-finite or non-positive grams are 0.
    func count(ethanolGrams grams: Double) -> Double {
        guard grams.isFinite, grams > 0 else { return 0 }
        return (grams / self.grams * 10 + 1e-9).rounded() / 10
    }
}

// MARK: - Drink Preset

/// A tappable drink preset: a fixed measured volume + a default strength the user
/// can nudge. Stored as `Measurement<UnitVolume>` so a "pint" is 568 mL whether the
/// user's locale shows it as mL or fl oz — Foundation converts for display.
nonisolated struct DrinkPreset: Hashable, Identifiable {
    /// The closed vocabulary `drink_presets.kind` is written in. The volume and
    /// strength are data; the label and symbol below are app copy keyed by the
    /// case, so a row naming a kind this build doesn't know is dropped rather than
    /// rendered as a raw string.
    enum Kind: String, Hashable, CaseIterable {
        case beer
        case wine
        case shot
        case pint
    }

    let kind: Kind
    let volume: Measurement<UnitVolume>
    /// Pre-filled ABV %, user-adjustable.
    let defaultABV: Double

    var id: Kind {
        kind
    }

    var name: LocalizedStringResource {
        switch kind {
        case .beer: "Beer"
        case .wine: "Wine"
        case .shot: "Shot"
        case .pint: "Pint"
        }
    }

    /// SF Symbol for the preset chip.
    var systemImage: String {
        switch kind {
        case .beer: "mug"
        case .wine: "wineglass"
        case .shot: "cup.and.saucer"
        case .pint: "mug.fill"
        }
    }
}

extension DrinkPreset.Kind {
    /// Default emoji for the curated seed — the by-drink UI is emoji-first
    /// (user presets carry a customizable emoji, seeded from these).
    var emoji: String {
        switch self {
        case .beer: "🍺"
        case .wine: "🍷"
        case .shot: "🥃"
        case .pint: "🍺"
        }
    }
}

extension ByVolumeDosing {
    /// A dissolved-solid concentration (mg/mL) rather than alcohol's %ABV. Drives
    /// the shared By-Volume UI's copy so one component serves both adopters.
    var isMassPerVolume: Bool {
        if case .massPerVolume = concentration { return true }
        return false
    }

    /// The units a dose can be logged as a solution in: a mass, or IU, per mL.
    static let solutionUnits: Set<String> = ["µg", "mg", "g", "IU"]

    /// A dissolved substance at a concentration in `unit` per mL, for any
    /// substance that has no by-volume input of its own: the staged editor's
    /// By Volume mode for a solution or a syrup. No presets and no standard
    /// unit, since the concentration is the bottle's, entered by the user.
    static func solution(in unit: String) -> ByVolumeDosing {
        ByVolumeDosing(
            concentration: .massPerVolume,
            canonicalUnit: unit,
            standardUnitMass: 0,
            standardUnitLabel: "",
            drinkPresets: [],
        )
    }

    /// Its own key: "Strength" also names tablet/box strength, which several
    /// languages word differently from an alcoholic drink's ABV.
    static var alcoholStrengthFieldLabel: LocalizedStringResource {
        LocalizedStringResource("alcohol.strength", defaultValue: "Strength", comment: "Alcohol drink: percentage of alcohol by volume")
    }

    /// Title for the strength field: "Concentration" for an ester, "Strength" for
    /// alcohol.
    var strengthFieldLabel: LocalizedStringResource {
        isMassPerVolume ? "Concentration" : Self.alcoholStrengthFieldLabel
    }

    /// Unit suffix on the strength field: "mg/mL" for an ester, "%" for alcohol.
    var strengthUnitLabel: String {
        isMassPerVolume ? "\(canonicalUnit)/mL" : "%"
    }

    /// The two input-mode labels: (volume-mode, mass-mode). One pair for every
    /// adopter — the same editor serves a drink and a vial, and a user who logs
    /// both should meet the same two words.
    static let modeLabels: (volume: LocalizedStringResource, mass: LocalizedStringResource) = ("By Volume", "By Mass")

    /// Trim a numeric value for display/storage: integer when whole, else one
    /// decimal. Shared by the input field, the presets, and the breadcrumb.
    /// Every double past 2^53 is whole and `Int(_:)` traps past 2^63, so only
    /// a value under 1e15 takes the integer form.
    nonisolated static func formatTrimmed(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value.rounded() == value, abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(format: "%.1f", value)
    }
}

// MARK: - Notes Breadcrumb Codec

/// Encodes/decodes the by-volume origin stored on a dose's `notes` — canonical
/// millilitres + ABV, with an optional drink name (`"IPA · 568 mL · 6% ABV"` or
/// `"330 mL · 5% ABV"`). The form/tray prepends it on save and re-derives the
/// name/volume/strength fields from it on edit. The canonical-mL form keeps the
/// parse locale-independent.
enum ByVolumeBreadcrumb {
    static let separator = " · "

    static func make(name: String? = nil, volumeML: Double, abv: Double) -> String {
        let core = "\(ByVolumeDosing.formatTrimmed(volumeML)) mL\(separator)\(ByVolumeDosing.formatTrimmed(abv))% ABV"
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return "\(name)\(separator)\(core)"
        }
        return core
    }

    /// First `"[name · ]<v> mL · <a>% ABV"` found in `notes` (prepended as the
    /// leading line), or nil. Case-insensitive, whitespace-tolerant. `name` is the
    /// optional text before the volume, with its trailing separator removed.
    static func parse(_ notes: String) -> (name: String?, volumeML: Double, abv: Double)? {
        let pattern = #/([0-9]+(?:\.[0-9]+)?)\s*mL\s*·\s*([0-9]+(?:\.[0-9]+)?)\s*%\s*ABV/#
            .ignoresCase()
        for raw in notes.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            guard let m = line.firstMatch(of: pattern),
                  let ml = Double(m.1), let abv = Double(m.2) else { continue }
            var prefix = String(line[line.startIndex ..< m.range.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            if prefix.hasSuffix("·") { prefix = String(prefix.dropLast()).trimmingCharacters(in: .whitespaces) }
            return (prefix.isEmpty ? nil : prefix, ml, abv)
        }
        return nil
    }

    /// Strip the breadcrumb line from `notes`, returning the user's own remaining
    /// text (so the form shows their note without the machine prefix on edit).
    static func strip(from notes: String) -> String {
        let lines = notes.split(separator: "\n", omittingEmptySubsequences: false)
        let kept = lines.filter { parse(String($0)) == nil }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
