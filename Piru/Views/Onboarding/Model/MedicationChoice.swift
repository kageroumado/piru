import Foundation

/// A medication, supplement or hormone picked in the first run, by the name on
/// its box where it has one.
nonisolated struct MedicationChoice: Hashable, Identifiable {
    /// The canonical catalog name.
    let substance: String
    var productName: String?
    /// What the box holds, where the catalog doesn't list the brand under that
    /// form: Seroplex is escitalopram, filed with citalopram.
    var soldAs: String?
    var saltForm: String?
    var route = RouteOfAdministration.oral
    /// The unit its amount is written in, `nil` for the catalog's.
    var unit: String?
    var rhythm = Rhythm.daily(minutes: Rhythm.morning)
    /// A strength the scanner read off the box.
    var scannedAmount: Double?

    /// How it is usually taken, which the setup screen starts from.
    enum Rhythm: Hashable {
        case daily(minutes: Int)
        case everyDays(Int)
        case asNeeded

        static let morning = 8 * 60
        static let night = 22 * 60
    }

    var id: String {
        [productName ?? substance, saltForm ?? "", route.rawValue].joined(separator: "|")
    }

    /// The single isomer it is, when it is one.
    @MainActor var isomer: String? {
        SubstanceLibrary.isomer(for: productName ?? substance) ?? soldAs.flatMap(SubstanceLibrary.isomer(for:))
    }

    /// What the app calls it: the box's name, else the catalog's title with an
    /// ester folded in.
    @MainActor var title: String {
        DoseTitle.resolve(
            substance: substance, productName: productName, namesForm: false,
            isomer: nil, releaseForm: nil, saltForm: saltForm,
        )
    }

    /// The generic substance (or single-isomer form, e.g. Escitalopram under
    /// Lexapro) whenever ``title`` displays a brand name, never repeating
    /// ``title`` on both lines. Unbranded rows whose title is already generic
    /// stay single-line.
    @MainActor
    func detail(for _: LogKind) -> String? {
        let resolvedTitle = title
        let library = SubstanceLibrary.lookup(substance)
        let canonical = library?.name ?? substance
        let base: String = if let isomer,
                              let composed = SubstanceLibrary.formTitle(for: canonical, isomer: isomer, release: nil) {
            composed
        } else if let library {
            library.genericDisplayTitle
        } else {
            RegionalSubstanceName.resolve(canonicalName: canonical) ?? canonical
        }
        let generic: String = if SubstanceStore.shared.isEster(saltForm, forParentUID: library?.substanceUID),
                                 let ester = saltForm, !base.localizedCaseInsensitiveContains(ester) {
            "\(base) \(ester)"
        } else {
            base
        }
        guard Substance.aliasKey(generic) != Substance.aliasKey(resolvedTitle) else { return nil }
        return generic
    }
}

extension MedicationChoice {
    /// A search result, under the name it was found by when that is a brand.
    @MainActor
    init(_ match: SubstanceMatch, kind: LogKind) {
        self.init(
            substance: match.substance.name, productName: match.matchedBrand, route: match.substance.defaultRoute,
            rhythm: kind == .hormones && InjectionSite.applies(to: match.substance.defaultRoute)
                ? .everyDays(7) : .daily(minutes: Rhythm.morning),
        )
    }

    /// A box the camera read.
    @MainActor
    init(_ drug: ResolvedDrug) {
        self.init(
            substance: drug.substance.name, productName: drug.brandName, route: drug.stagingRoute,
            unit: drug.unit, scannedAmount: drug.strength,
        )
    }
}

/// The short list each kind opens with: names people read off the box in their
/// country, and the plain name everywhere else. Names only; strengths and units
/// come from the catalog.
nonisolated enum StarterList {
    static func choices(for kind: LogKind, region: String?) -> [MedicationChoice] {
        switch kind {
        case .medication: medication(region: region)
        case .supplements: supplements
        case .hormones: hormones
        case .hotDrinks, .drinks, .everythingElse: []
        }
    }

    /// The heading over ``choices(for:region:)``, naming the country whose
    /// brands it lists.
    static func title(for kind: LogKind, region: String?) -> LocalizedStringResource {
        guard kind == .medication, let code = region?.uppercased(), !code.isEmpty else {
            return LocalizedStringResource("library.common", defaultValue: "Common", comment: "Onboarding: common items section header")
        }
        switch code {
        case "US": return "Common in the US"
        case "FR": return "Common in France"
        case "GB": return "Common in the UK"
        case "JP": return "Common in Japan"
        default:
            if !CountryCommonMedicationsCatalog.medications(forCountry: code).isEmpty,
               let countryName = Locale.current.localizedString(forRegionCode: code) {
                return "Common in \(countryName)"
            }
            return LocalizedStringResource("library.common", defaultValue: "Common", comment: "Onboarding: common items section header")
        }
    }

    private static let asNeededStarters: Set<String> = ["Acetaminophen", "Ibuprofen", "Naproxen"]

    private static func medication(region: String?) -> [MedicationChoice] {
        func box(
            _ name: String?, _ substance: String, soldAs: String? = nil, unit: String? = nil,
            _ rhythm: MedicationChoice.Rhythm = .daily(minutes: MedicationChoice.Rhythm.morning),
        ) -> MedicationChoice {
            MedicationChoice(substance: substance, productName: name, soldAs: soldAs, unit: unit, rhythm: rhythm)
        }
        let code = region?.uppercased()
        if code == "FR" {
            return [
                box("Concerta", "Methylphenidate"), box("Zoloft", "Sertraline"), box("Seroplex", "Citalopram", soldAs: "Escitalopram"),
                box("Levothyrox", "Levothyroxine", unit: "µg"), box("Doliprane", "Acetaminophen", .asNeeded),
                box("Nurofen", "Ibuprofen", .asNeeded), box("Zyrtec", "Cetirizine"),
            ]
        }
        if let code, !code.isEmpty {
            let ranked = CountryCommonMedicationsCatalog.medications(forCountry: code)
            if !ranked.isEmpty {
                var picked: [MedicationChoice] = []
                var seenCategories: Set<SubstanceCategory> = []
                for med in ranked where seenCategories.insert(med.category).inserted {
                    let unit = med.substanceName == "Levothyroxine" ? "µg" : nil
                    let brand = LocalBrandName.resolve(canonicalName: med.substanceName, region: code, active: true)
                    let rhythm: MedicationChoice.Rhythm = asNeededStarters.contains(med.substanceName)
                        ? .asNeeded
                        : .daily(minutes: MedicationChoice.Rhythm.morning)
                    picked.append(box(brand, med.substanceName, unit: unit, rhythm))
                    if picked.count >= 6 { break }
                }
                if !picked.isEmpty { return picked }
            }
        }
        if code == "US" {
            return [
                box("Concerta", "Methylphenidate"), box("Zoloft", "Sertraline"), box("Lexapro", "Citalopram"),
                box("Synthroid", "Levothyroxine", unit: "µg"), box("Tylenol", "Acetaminophen", .asNeeded),
                box("Advil", "Ibuprofen", .asNeeded), box("Zyrtec", "Cetirizine"),
            ]
        }
        return [
            box(nil, "Methylphenidate"), box(nil, "Sertraline"), box(nil, "Levothyroxine", unit: "µg"),
            box(nil, "Acetaminophen", .asNeeded), box(nil, "Ibuprofen", .asNeeded), box(nil, "Cetirizine"),
        ]
    }

    private static let supplements = [
        MedicationChoice(substance: "Vitamin D3", unit: "IU"),
        MedicationChoice(substance: "Magnesium"),
        MedicationChoice(substance: "Omega-3 Fatty Acids"),
        MedicationChoice(substance: "Creatine Monohydrate"),
        MedicationChoice(substance: "Melatonin", rhythm: .daily(minutes: MedicationChoice.Rhythm.night)),
    ]

    private static let hormones = [
        MedicationChoice(substance: "Estradiol", unit: "mg"),
        MedicationChoice(substance: "Estradiol", saltForm: "Valerate", route: .subcutaneous, unit: "mg", rhythm: .everyDays(5)),
        MedicationChoice(substance: "Estradiol", saltForm: "Enanthate", route: .subcutaneous, unit: "mg", rhythm: .everyDays(7)),
        MedicationChoice(substance: "Estradiol", saltForm: "Cypionate", route: .subcutaneous, unit: "mg", rhythm: .everyDays(7)),
        MedicationChoice(substance: "Progesterone", rhythm: .daily(minutes: MedicationChoice.Rhythm.night)),
        MedicationChoice(substance: "Testosterone", route: .transdermal, unit: "mg"),
        MedicationChoice(substance: "Testosterone", saltForm: "Cypionate", route: .subcutaneous, unit: "mg", rhythm: .everyDays(7)),
        MedicationChoice(substance: "Testosterone", saltForm: "Enanthate", route: .subcutaneous, unit: "mg", rhythm: .everyDays(7)),
    ]
}

extension String? {
    /// The country whose boxes and units the first run speaks in.
    static var firstRunRegion: String? {
        Locale.current.region?.identifier
    }
}
