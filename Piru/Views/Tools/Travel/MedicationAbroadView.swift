import SwiftData
import SwiftUI

/// State and lookup coordinator for **Medication Abroad** (Tools ▸ Medication Abroad).
/// Keeps DB reads and country ordering off `View.body`.
@Observable
@MainActor
final class MedicationAbroadModel {
    var searchText = ""
    private(set) var selectedSubstanceName: String?
    private(set) var matchedQueryBrand: String?
    var homeCountryCode: String {
        didSet {
            let normalized = homeCountryCode.uppercased()
            if normalized != homeCountryCode {
                homeCountryCode = normalized
                return
            }
            if homeCountryCode != oldValue, isReady {
                refreshLookup()
            }
        }
    }
    var destinationCountryCode: String {
        didSet {
            let normalized = destinationCountryCode.uppercased()
            if normalized != destinationCountryCode {
                destinationCountryCode = normalized
                return
            }
            if destinationCountryCode != oldValue, isReady {
                refreshLookup()
            }
        }
    }
    private(set) var availableCountries: [TravelCountryOption] = []
    private(set) var result: TravelMedicationLookupResult?
    private(set) var isReady = false

    init(
        homeCountryCode: String? = Locale.current.region?.identifier,
        destinationCountryCode: String? = nil,
    ) {
        let resolvedHome = (homeCountryCode?.isEmpty == false ? homeCountryCode : nil)?.uppercased() ?? "US"
        self.homeCountryCode = resolvedHome
        self.destinationCountryCode = destinationCountryCode?.uppercased() ?? Self.defaultDestination(forHome: resolvedHome)
    }

    static func defaultDestination(forHome home: String) -> String {
        switch home.uppercased() {
        case "US": "GB"
        case "FR": "JP"
        default: "US"
        }
    }

    func prepare() async {
        guard !isReady else { return }
        await SubstanceStore.loaded()
        let codes = SubstanceStore.shared.availableTravelCountries()
        let options = codes
            .map { TravelCountryOption.option(forCountryCode: $0) }
            .sorted { $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending }
        availableCountries = options

        let codeSet = Set(codes)
        if !codeSet.isEmpty {
            if !codeSet.contains(homeCountryCode) {
                homeCountryCode = codeSet.contains("US") ? "US" : (codes.first ?? homeCountryCode)
            }
            if !codeSet.contains(destinationCountryCode) || destinationCountryCode == homeCountryCode {
                let fallback = Self.defaultDestination(forHome: homeCountryCode)
                destinationCountryCode = codeSet.contains(fallback)
                    ? fallback
                    : (codes.first { $0 != homeCountryCode } ?? homeCountryCode)
            }
        }
        isReady = true
        refreshLookup()
    }

    func select(substance: Substance, matchedAlias: String? = nil) {
        selectedSubstanceName = substance.name
        matchedQueryBrand = matchedAlias
        searchText = matchedAlias ?? substance.displayTitle
        refreshLookup()
    }

    func select(substanceName: String) {
        if let substance = SubstanceLibrary.lookup(substanceName) {
            select(substance: substance)
        } else {
            selectedSubstanceName = substanceName
            matchedQueryBrand = nil
            searchText = substanceName
            refreshLookup()
        }
    }

    func clearSelection() {
        selectedSubstanceName = nil
        matchedQueryBrand = nil
        searchText = ""
        result = nil
    }

    func setHomeCountry(_ code: String) {
        homeCountryCode = code.uppercased()
    }

    func setDestinationCountry(_ code: String) {
        destinationCountryCode = code.uppercased()
    }

    func swapCountries() {
        let previousHome = homeCountryCode
        let previousDest = destinationCountryCode
        homeCountryCode = previousDest
        destinationCountryCode = previousHome
    }

    func refreshLookup() {
        guard let name = selectedSubstanceName, !name.isEmpty else {
            result = nil
            return
        }
        result = SubstanceStore.shared.travelLookup(
            forSubstanceName: name,
            homeCountry: homeCountryCode,
            destinationCountry: destinationCountryCode,
        )
    }

    var homeCountryOption: TravelCountryOption {
        availableCountries.first { $0.code == homeCountryCode }
            ?? TravelCountryOption.option(forCountryCode: homeCountryCode)
    }

    var destinationCountryOption: TravelCountryOption {
        availableCountries.first { $0.code == destinationCountryCode }
            ?? TravelCountryOption.option(forCountryCode: destinationCountryCode)
    }
}

/// Tools ▸ Medication Abroad: find equivalent brand names and regulator
/// Rx/OTC/POM/P/GSL status for any medication in another country.
struct MedicationAbroadView: View {
    @Query(sort: \DailyDoseItem.sortOrder) private var myMeds: [DailyDoseItem]
    @State private var model = MedicationAbroadModel()

    var body: some View {
        List {
            TravelMedicationPickerSection(model: model, myMeds: myMeds)
            TravelCountryPickerSection(model: model)

            if let result = model.result {
                TravelActiveIngredientSection(result: result)
                TravelRegulatoryComparisonSection(
                    result: result,
                    homeCountry: model.homeCountryOption,
                    destinationCountry: model.destinationCountryOption,
                )
                TravelDestinationBrandsSection(
                    result: result,
                    destinationCountry: model.destinationCountryOption,
                )
            } else if model.isReady {
                TravelEmptyPromptSection(
                    myMeds: myMeds,
                    onPick: { model.select(substanceName: $0) },
                )
            }

            TravelReferenceDisclaimerSection(dataDate: model.result?.dataDate ?? SubstanceStore.shared.catalogDataDate)
        }
        .insetGroupedListStyle()
        .themedPage()
        .navigationTitle("Medication Abroad")
        .inlineNavigationTitle()
        .task {
            await model.prepare()
            #if DEBUG
                if let substance = ScreenshotTour.takeStagedTravelSubstance() {
                    model.select(substanceName: substance)
                }
            #endif
        }
    }
}

// MARK: - Sections

private struct TravelMedicationPickerSection: View {
    @Bindable var model: MedicationAbroadModel
    let myMeds: [DailyDoseItem]

    var body: some View {
        Section {
            HStack(spacing: Spacing.md) {
                SubstanceSearchField(
                    text: $model.searchText,
                    keepsMatchedName: true,
                ) { substance, matchedAlias in
                    model.select(substance: substance, matchedAlias: matchedAlias)
                }
                if model.selectedSubstanceName != nil {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        model.clearSelection()
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Theme.secondaryLabel)
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Medication")
        } footer: {
            Text("Search by active ingredient or a brand name from home.")
        }
        .listRowBackground(CardBackground())
    }
}

private struct TravelCountryPickerSection: View {
    @Bindable var model: MedicationAbroadModel

    var body: some View {
        Section {
            Picker("Home Region", selection: $model.homeCountryCode) {
                ForEach(model.availableCountries) { country in
                    Text(verbatim: country.displayLabel).tag(country.code)
                }
            }

            Picker("Destination", selection: $model.destinationCountryCode) {
                ForEach(model.availableCountries) { country in
                    Text(verbatim: country.displayLabel).tag(country.code)
                }
            }

            Button {
                model.swapCountries()
            } label: {
                Label("Swap Countries", systemImage: "arrow.up.arrow.down")
                    .foregroundStyle(Theme.accent)
            }
        } header: {
            Text("Countries")
        }
        .listRowBackground(CardBackground())
    }
}

private struct TravelActiveIngredientSection: View {
    let result: TravelMedicationLookupResult

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(verbatim: result.genericTitle)
                    .font(.headline)
                if let approved = result.destinationRegulatory?.approvedGenericName,
                   !approved.isEmpty,
                   approved.caseInsensitiveCompare(result.genericTitle) != .orderedSame {
                    Text("Local generic name: \(approved)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                if let atc = result.atcCode, !atc.isEmpty {
                    Text("WHO ATC: \(atc)")
                        .captionSecondary()
                        .monospacedDigit()
                }
            }
            .padding(.vertical, Spacing.xxs)

            RouteLink(PushRoute.substance(name: result.substanceName)) {
                Label("Substance Info", systemImage: "info.circle")
            }
        } header: {
            Text("Active Ingredient")
        }
        .listRowBackground(CardBackground())
    }
}

private struct TravelRegulatoryComparisonSection: View {
    let result: TravelMedicationLookupResult
    let homeCountry: TravelCountryOption
    let destinationCountry: TravelCountryOption

    var body: some View {
        Section {
            TravelRegulatoryRow(
                role: "Destination",
                country: destinationCountry,
                entry: result.destinationRegulatory,
            )
            TravelRegulatoryRow(
                role: "Home",
                country: homeCountry,
                entry: result.homeRegulatory,
            )
        } header: {
            Text("Regulatory Status")
        }
        .listRowBackground(CardBackground())
    }
}

private struct TravelRegulatoryRow: View {
    let role: LocalizedStringResource
    let country: TravelCountryOption
    let entry: SubstanceRegulatoryEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Text(verbatim: country.displayLabel)
                    .font(.body.weight(.medium))
                Spacer(minLength: Spacing.sm)
                if let badge = entry?.shortBadge {
                    Text(verbatim: badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.xxs)
                        .background(Theme.accent.opacity(Theme.Opacity.tint), in: Capsule())
                }
            }
            if let entry {
                if let dispensing = entry.dispensingDescription,
                   entry.hasDistinctLegalAxis,
                   let legal = entry.legalDescription {
                    Text(verbatim: dispensing)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Text(verbatim: legal)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text(verbatim: entry.localizedFullDescription)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                }
                if let note = entry.legalNote, !note.isEmpty {
                    Text(verbatim: note)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let attribution = entry.attributionLine {
                    Text(verbatim: attribution)
                        .captionSecondary()
                }
            } else {
                Text("No regulatory status indexed for this country.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Text(role)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

private struct TravelDestinationBrandsSection: View {
    let result: TravelMedicationLookupResult
    let destinationCountry: TravelCountryOption

    var body: some View {
        Section {
            if result.destinationBrands.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("No local brand names indexed for \(destinationCountry.localizedName).")
                        .font(.subheadline)
                    if result.destinationRegulatory?.effectiveLegalStatus != .prohibited {
                        Text("Ask a pharmacist for the active ingredient: \(result.genericTitle).")
                            .captionSecondary()
                    }
                }
                .padding(.vertical, Spacing.xxs)
            } else {
                ForEach(result.destinationBrands) { brand in
                    TravelBrandRow(
                        brand: brand,
                        fallbackRegulatory: result.destinationRegulatory,
                    )
                }
            }
        } header: {
            Text("Brands in \(destinationCountry.localizedName)")
        } footer: {
            if !result.homeBrands.isEmpty {
                let sample = result.homeBrands.prefix(3).map(\.brandName).joined(separator: ", ")
                Text("At home: \(sample)")
            }
        }
        .listRowBackground(CardBackground())
    }
}

private struct TravelBrandRow: View {
    let brand: RegionalBrandListing
    let fallbackRegulatory: SubstanceRegulatoryEntry?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Text(verbatim: brand.brandName)
                        .font(.body.weight(brand.isFlagship ? .semibold : .regular))
                    if let release = brand.releaseForm {
                        Text(verbatim: release)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xxs)
                            .background(Color.platformTertiarySystemFill, in: Capsule())
                    }
                }
                if let formulation = brand.formulationSummary {
                    Text(verbatim: formulation)
                        .captionSecondary()
                }
            }
            Spacer(minLength: Spacing.sm)
            if let badge = brand.legalBadge(fallbackRegulatory: fallbackRegulatory) {
                Text(verbatim: badge)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

private struct TravelEmptyPromptSection: View {
    let myMeds: [DailyDoseItem]
    let onPick: (String) -> Void

    private static let fallbackSamples = [
        "Acetaminophen",
        "Ibuprofen",
        "Cetirizine",
        "Levothyroxine",
        "Sertraline",
        "Methylphenidate",
    ]

    private var suggestions: [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for item in myMeds where seen.insert(item.substance.lowercased()).inserted {
            names.append(item.substance)
            if names.count >= 6 { return names }
        }
        for sample in Self.fallbackSamples where seen.insert(sample.lowercased()).inserted {
            names.append(sample)
            if names.count >= 6 { break }
        }
        return names
    }

    var body: some View {
        Section {
            ForEach(suggestions, id: \.self) { name in
                let display = SubstanceLibrary.lookup(name)?.displayTitle ?? name
                Button {
                    onPick(name)
                } label: {
                    HStack {
                        Text(verbatim: display)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryLabel)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text(myMeds.isEmpty ? "Common Medications" : "Your Meds & Common")
        }
        .listRowBackground(CardBackground())
    }
}

private struct TravelReferenceDisclaimerSection: View {
    let dataDate: String?

    var body: some View {
        Section {
            EmptyView()
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Reference listing — check local customs and embassy rules before traveling; not legal or medical advice.")
                if let dataDate {
                    Text("Catalog snapshot: \(dataDate)")
                }
            }
            .font(.footnote)
            .foregroundStyle(Theme.secondaryLabel)
        }
    }
}
