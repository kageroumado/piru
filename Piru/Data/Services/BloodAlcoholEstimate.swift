import Foundation

/// The modeled blood-alcohol concentration of an active alcohol course, and the
/// body weight it was sized for. Rows show it beside the grams left:
/// "14.5 / 40 g (0.31 g/L)".
struct BloodAlcoholEstimate: Equatable {
    /// Circulating ethanol per volume of blood.
    let concentration: Measurement<UnitConcentrationMass>
    /// The weight the estimate divided by; `nil` when the profile has none and
    /// the population default stood in.
    let weight: Measurement<UnitMass>?

    /// The estimate for `active` at `date`, or `nil` when it is not alcohol, has
    /// no pooled course or the catalog has no volume of distribution for it.
    static func make(for active: ActiveSubstance, at date: Date) -> Self? {
        guard let course = active.zeroOrderCourse,
              let substance = SubstanceLibrary.lookup(active.name),
              substance.id == SubstanceLibrary.lookup("Alcohol")?.id,
              let vd = SubstanceStore.shared.pharmacologyParameters(forSubstanceName: substance.name).vdLPerKg
        else { return nil }
        let profile = UserProfileStore.shared
        guard let gramsPerDeciliter = course.bloodAlcoholGramsPerDeciliter(
            at: date, weightKg: profile.effectiveWeightKg, vdLitersPerKg: vd,
        ) else { return nil }
        return Self(
            concentration: Measurement(value: gramsPerDeciliter, unit: .gramsPerDeciliter),
            weight: profile.weightKg.map { Measurement(value: $0, unit: .kilograms) },
        )
    }

    /// The concentration in the unit drivers read where the user lives: "0.031 g/dL",
    /// "0.31 g/L", "0.31 ‰" or "31 mg/100 mL".
    var formattedConcentration: String {
        let unit = UnitConcentrationMass.bloodAlcohol(in: Locale.current.region)
        return concentration.converted(to: unit).formatted(.measurement(
            width: .abbreviated,
            usage: .asProvided,
            numberFormatStyle: .number.precision(.fractionLength(UnitConcentrationMass.bloodAlcoholFractionDigits(unit))),
        ).locale(AppLanguageRuntime.locale))
    }
}

extension UnitConcentrationMass {
    /// Grams per deciliter, numerically the percent BAC of the US, Korea, Australia and South Africa.
    static let gramsPerDeciliter = UnitConcentrationMass(symbol: "g/dL", converter: UnitConverterLinear(coefficient: 10))
    /// Milligrams per 100 mL, the form of the UK, Ireland, Canada and China.
    static let milligramsPerHundredMilliliters = UnitConcentrationMass(
        symbol: "mg/100 mL", converter: UnitConverterLinear(coefficient: 0.01),
    )
    /// Per mille, the form of Germany, Austria, the Nordics and Eastern Europe.
    /// Taken as 1 g/L, as Austrian and Dutch law write it. German law means
    /// grams per kilogram of blood, about 5% below the g/L figure; the higher
    /// reading stands, since the model's own error is larger.
    static let perMilleBloodAlcohol = UnitConcentrationMass(symbol: "‰", converter: UnitConverterLinear(coefficient: 1))

    /// The blood-alcohol unit of `region`'s drink-driving law. Foundation has no
    /// blood-alcohol usage (`.general` prints g/L everywhere), so the region picks.
    /// Anywhere not listed reads g/L, the form of France, Spain, Italy, Russia, Japan and Brazil.
    static func bloodAlcohol(in region: Locale.Region?) -> UnitConcentrationMass {
        guard let id = region?.identifier else { return .gramsPerLiter }
        if BloodAlcoholRegions.percent.contains(id) { return .gramsPerDeciliter }
        if BloodAlcoholRegions.milligrams.contains(id) { return .milligramsPerHundredMilliliters }
        if BloodAlcoholRegions.perMille.contains(id) { return .perMilleBloodAlcohol }
        return .gramsPerLiter
    }

    /// Digits that keep each unit at about the same resolution: 0.031 g/dL, 0.31 g/L, 31 mg/100 mL.
    static func bloodAlcoholFractionDigits(_ unit: UnitConcentrationMass) -> Int {
        switch unit {
        case .gramsPerDeciliter: 3
        case .milligramsPerHundredMilliliters: 0
        default: 2
        }
    }
}

private enum BloodAlcoholRegions {
    static let percent: Set<String> = ["US", "PR", "KR", "AU", "TW", "PH", "ZA"]
    static let milligrams: Set<String> = ["GB", "IE", "CA", "NZ", "CN", "HK", "SG", "MY", "IN", "TH"]
    static let perMille: Set<String> = [
        "DE", "AT", "CH", "LI", "NL", "PL", "CZ", "SK", "HU", "SI", "HR", "RS", "BA", "ME", "MK",
        "SE", "NO", "FI", "DK", "IS", "EE", "LV", "LT", "UA", "BY", "KZ", "BG", "TR",
    ]
}

// MARK: - Clearance band

/// Modeled 80% inter-individual clearance window (10th–90th percentile
/// elimination rate) for an ethanol dose across its consumption span. Shown as
/// a band rather than a single clock time because ethanol elimination varies
/// substantially between people (`omegaCL = 0.22`).
nonisolated struct AlcoholClearanceBand: Equatable, Sendable {
    /// Start of the consumption span this band was anchored to.
    let start: Date
    /// Earlier end of the band (90th-percentile elimination rate).
    let earliest: Date
    /// Later end of the band (10th-percentile elimination rate).
    let latest: Date

    /// Log-normal SD of inter-individual ethanol elimination rate (`Vmax`),
    /// matching Alcohol's `omega_cl` in `model_overrides`.
    static let clearanceLogSD: Double = 0.22
    /// 90th-percentile standard normal quantile (`Φ⁻¹(0.90)`), spanning an 80% band.
    static let quantile80: Double = 1.2815515655

    /// Computes the clearance band for `grams` of ethanol consumed across
    /// `[start, end]` (bolus when `end == nil`) under `kinetics`. Returns `nil`
    /// when the amount or kinetics are non-positive or when intake stays below
    /// elimination saturation.
    static func make(
        grams: Double,
        start: Date,
        end: Date? = nil,
        kinetics: PKModel.ZeroOrderKinetics,
    ) -> Self? {
        guard grams.isFinite, grams > 0,
              kinetics.vmaxMgPerMin > 0, kinetics.ka > 0, kinetics.bioavailability > 0
        else { return nil }
        let dose = PKModel.ZeroOrderCourse.Dose(timestamp: start, amountMg: grams * 1_000, endTime: end)
        let fastFactor = exp(quantile80 * clearanceLogSD)
        let slowFactor = exp(-quantile80 * clearanceLogSD)
        let fast = PKModel.ZeroOrderKinetics(
            bioavailability: kinetics.bioavailability,
            vmaxMgPerMin: kinetics.vmaxMgPerMin * fastFactor,
            ka: kinetics.ka,
        )
        let slow = PKModel.ZeroOrderKinetics(
            bioavailability: kinetics.bioavailability,
            vmaxMgPerMin: kinetics.vmaxMgPerMin * slowFactor,
            ka: kinetics.ka,
        )
        guard let earliest = PKModel.ZeroOrderCourse(doses: [dose], kinetics: fast).circulationEnd,
              let latest = PKModel.ZeroOrderCourse(doses: [dose], kinetics: slow).circulationEnd,
              latest > earliest
        else { return nil }
        return Self(start: start, earliest: earliest, latest: latest)
    }

    /// Resolves `substanceName`'s zero-order kinetics at `weightKg` and computes
    /// its clearance band, or `nil` for substances without zero-order clearance.
    @MainActor
    static func make(
        substanceName: String,
        grams: Double,
        start: Date,
        end: Date? = nil,
        weightKg: Double,
    ) -> Self? {
        guard let kinetics = SubstanceStore.shared.zeroOrderKinetics(
            forSubstanceName: substanceName,
            weightKg: weightKg,
        ) else { return nil }
        return make(grams: grams, start: start, end: end, kinetics: kinetics)
    }

    /// Formats the clearance range as compact local clock times ("1:15 AM–3:05 AM"),
    /// adding abbreviated weekdays when the upper bound extends 24 hours or more
    /// past `start`.
    func formattedRange(locale: Locale = AppLanguageRuntime.locale) -> String {
        let style: Date.FormatStyle = latest.timeIntervalSince(start) >= 24 * 3_600
            ? Date.FormatStyle.dateTime.weekday(.abbreviated).hour().minute().locale(locale)
            : Date.FormatStyle.dateTime.hour().minute().locale(locale)
        return "\(earliest.formatted(style))–\(latest.formatted(style))"
    }
}
