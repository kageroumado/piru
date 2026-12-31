import Foundation
import GRDB
import os

// MARK: - Travel Lookup Models

/// One selectable country in the Medication Abroad tool, built from the countries
/// present in `substance_regulatory` and `aliases.country_codes`.
nonisolated struct TravelCountryOption: Identifiable, Hashable, Sendable {
    let code: String
    let localizedName: String

    var id: String {
        code
    }

    /// Regional-indicator flag emoji for a two-letter ISO-3166 alpha-2 code (e.g. `"JP"` → `"🇯🇵"`).
    var flagEmoji: String {
        Self.flag(forCountryCode: code)
    }

    var displayLabel: String {
        "\(flagEmoji) \(localizedName)"
    }

    static func option(forCountryCode rawCode: String, locale: Locale = .current) -> TravelCountryOption {
        let code = rawCode.uppercased()
        let name = locale.localizedString(forRegionCode: code) ?? code
        return TravelCountryOption(code: code, localizedName: name)
    }

    static func flag(forCountryCode rawCode: String) -> String {
        let scalars = rawCode.uppercased().unicodeScalars
        guard scalars.count == 2 else { return "🌐" }
        var out = String.UnicodeScalarView()
        for scalar in scalars {
            guard scalar.value >= 65, scalar.value <= 90,
                  let regional = Unicode.Scalar(0x1F1E6 + (scalar.value - 65))
            else { return "🌐" }
            out.append(regional)
        }
        return String(out)
    }
}

/// One brand marketed in a specific country for a given active ingredient.
nonisolated struct RegionalBrandListing: Identifiable, Hashable, Sendable {
    let brandName: String
    let countryCode: String
    let releaseForm: String?
    let rxOTCStatus: String?
    let strengthsText: String?
    let dosageForm: String?
    let isFlagship: Bool

    var id: String {
        "\(countryCode)|\(brandName.lowercased())"
    }

    /// Country-aware dispensing badge (`Rx`, `OTC`, `POM`, `P`, `GSL`), preferring
    /// this product's own `rx_otc_status` and falling back to the substance's country record.
    func legalBadge(fallbackRegulatory: SubstanceRegulatoryEntry?) -> String? {
        if let rxOTCStatus,
           let badge = SubstanceRegulatoryStatusFormatter.shortBadge(
               status: rxOTCStatus,
               countryCode: countryCode,
           ) {
            return badge
        }
        return fallbackRegulatory?.shortBadge
    }

    /// Combined strength + dosage form subtitle (e.g. `"18, 27, 36, 54 mg · tablet"`).
    var formulationSummary: String? {
        let parts = [strengthsText, dosageForm].compactMap { value -> String? in
            guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Result of comparing one active ingredient between a home region and a destination country.
nonisolated struct TravelMedicationLookupResult: Equatable, Sendable {
    let substanceName: String
    let genericTitle: String
    let atcCode: String?
    let homeCountryCode: String
    let homeRegulatory: SubstanceRegulatoryEntry?
    let homeBrands: [RegionalBrandListing]
    let destinationCountryCode: String
    let destinationRegulatory: SubstanceRegulatoryEntry?
    let destinationBrands: [RegionalBrandListing]
    let dataDate: String?
}

// MARK: - GRDB Queries

extension SubstanceReadModel {
    /// Two-letter ISO country codes with pharmaceutical dispensing or brand coverage
    /// (excluding the `"EU"` supranational marker since individual member states carry
    /// their own ISO codes). Legality-only jurisdictions without dispensing/brand
    /// catalogs are excluded from the Medication Abroad picker, while `travelLookup`
    /// still resolves legal + dispensing status for any country code.
    nonisolated static func availableTravelCountries(db queue: DatabaseQueue) -> [String] {
        do {
            return try queue.read { db in
                var codes: Set<String> = []
                if try db.tableExists("substance_regulatory") {
                    let regCols = try Set(
                        Row.fetchAll(db, sql: "PRAGMA table_info(substance_regulatory)")
                            .compactMap { $0["name"] as String? },
                    )
                    let regSQL: String = if regCols.contains("dispensing_source_id"), regCols.contains("dispensing_status") {
                        """
                        SELECT DISTINCT country_code FROM substance_regulatory
                         WHERE dispensing_source_id IS NOT NULL
                            OR (dispensing_status IS NOT NULL AND dispensing_status != 'none')
                        """
                    } else if regCols.contains("dispensing_source_id") {
                        "SELECT DISTINCT country_code FROM substance_regulatory WHERE dispensing_source_id IS NOT NULL"
                    } else {
                        "SELECT DISTINCT country_code FROM substance_regulatory"
                    }
                    for code in try String.fetchAll(db, sql: regSQL) {
                        let upper = code.trimmingCharacters(in: .whitespaces).uppercased()
                        if upper.count == 2, upper != "EU" { codes.insert(upper) }
                    }
                }
                let aliasCols = try Set(
                    Row.fetchAll(db, sql: "PRAGMA table_info(aliases)")
                        .compactMap { $0["name"] as String? },
                )
                if aliasCols.contains("country_codes") {
                    for raw in try String.fetchAll(
                        db,
                        sql: "SELECT DISTINCT country_codes FROM aliases WHERE country_codes IS NOT NULL AND country_codes != ''",
                    ) {
                        for part in raw.split(separator: ",") {
                            let upper = part.trimmingCharacters(in: .whitespaces).uppercased()
                            if upper.count == 2, upper != "EU" { codes.insert(upper) }
                        }
                    }
                }
                return codes.sorted()
            }
        } catch {
            Logger.substanceStore.warning("availableTravelCountries failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Brands marketed in `countryCode` for `substanceID`, enriched with strength/form
    /// from `product_strengths` and curated regional household brands.
    nonisolated static func regionalBrands(
        db: Database,
        substanceID: Int64,
        canonicalName: String,
        countryCode: String,
    ) throws -> [RegionalBrandListing] {
        let country = countryCode.uppercased()
        guard !country.isEmpty else { return [] }

        let aliasCols = try Set(
            Row.fetchAll(db, sql: "PRAGMA table_info(aliases)")
                .compactMap { $0["name"] as String? },
        )
        let hasCountries = aliasCols.contains("country_codes")
        let hasRxOTC = aliasCols.contains("rx_otc_status")
        let hasStrengths = try db.tableExists("product_strengths")

        var byLower: [String: RegionalBrandListing] = [:]

        // Curated household brands first so they always carry flagship priority.
        let curated = LocalBrandName.regionalBrands(forCanonicalName: canonicalName, countryCode: country)
        for brand in curated {
            let key = brand.lowercased()
            byLower[key] = RegionalBrandListing(
                brandName: brand,
                countryCode: country,
                releaseForm: nil,
                rxOTCStatus: nil,
                strengthsText: nil,
                dosageForm: nil,
                isFlagship: true,
            )
        }

        if hasCountries {
            let rxSelect = hasRxOTC ? "a.rx_otc_status AS rx_otc_status" : "NULL AS rx_otc_status"
            let strengthSelect = hasStrengths ? "ps.strengths_mg AS strengths_mg, ps.form AS dosage_form" : "NULL AS strengths_mg, NULL AS dosage_form"
            let strengthJoin = hasStrengths ? "LEFT JOIN product_strengths ps ON ps.product_normalized = a.alias_normalized" : ""

            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT a.alias, a.release_form, a.brand_rank, a.country_codes, \(rxSelect), \(strengthSelect)
                      FROM aliases a
                      \(strengthJoin)
                     WHERE a.substance_id = ?
                       AND a.kind = 'brand'
                       AND a.country_codes IS NOT NULL
                       AND a.country_codes != ''
                """,
                arguments: [substanceID],
            )
            for row in rows {
                guard let rawCountries = row["country_codes"] as String? else { continue }
                let rowCountries = rawCountries
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
                guard rowCountries.contains(country) else { continue }

                let alias: String = row["alias"]
                let rel = (row["release_form"] as String?).flatMap { $0.isEmpty ? nil : $0 }
                let rank = (row["brand_rank"] as Int64?).map(Int.init)
                let rx = (row["rx_otc_status"] as String?).flatMap { $0.isEmpty ? nil : $0 }
                let strengths = (row["strengths_mg"] as String?).flatMap { raw -> String? in
                    let trimmed = raw.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return nil }
                    let formatted = trimmed
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                        .joined(separator: ", ")
                    return formatted.isEmpty ? nil : "\(formatted) mg"
                }
                let dosageForm = (row["dosage_form"] as String?).flatMap { $0.isEmpty ? nil : $0 }
                let isFlagship = (rank == 0) || (byLower[alias.lowercased()]?.isFlagship == true)

                let candidate = RegionalBrandListing(
                    brandName: alias,
                    countryCode: country,
                    releaseForm: rel,
                    rxOTCStatus: rx,
                    strengthsText: strengths,
                    dosageForm: dosageForm,
                    isFlagship: isFlagship,
                )
                let key = alias.lowercased()
                if let existing = byLower[key] {
                    byLower[key] = RegionalBrandListing(
                        brandName: existing.isFlagship ? existing.brandName : candidate.brandName,
                        countryCode: country,
                        releaseForm: existing.releaseForm ?? candidate.releaseForm,
                        rxOTCStatus: existing.rxOTCStatus ?? candidate.rxOTCStatus,
                        strengthsText: existing.strengthsText ?? candidate.strengthsText,
                        dosageForm: existing.dosageForm ?? candidate.dosageForm,
                        isFlagship: existing.isFlagship || candidate.isFlagship,
                    )
                } else {
                    byLower[key] = candidate
                }
            }
        }

        // Enrich any curated brand that lacks strengths from `product_strengths`.
        if hasStrengths {
            for (key, listing) in byLower where listing.strengthsText == nil {
                if let row = try Row.fetchOne(
                    db,
                    sql: "SELECT strengths_mg, form FROM product_strengths WHERE product_normalized = ? LIMIT 1",
                    arguments: [key],
                ) {
                    let strengths = (row["strengths_mg"] as String?).flatMap { raw -> String? in
                        let formatted = raw
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                            .joined(separator: ", ")
                        return formatted.isEmpty ? nil : "\(formatted) mg"
                    }
                    let form = (row["form"] as String?).flatMap { $0.isEmpty ? nil : $0 }
                    if strengths != nil || form != nil {
                        byLower[key] = RegionalBrandListing(
                            brandName: listing.brandName,
                            countryCode: listing.countryCode,
                            releaseForm: listing.releaseForm,
                            rxOTCStatus: listing.rxOTCStatus,
                            strengthsText: strengths,
                            dosageForm: form ?? listing.dosageForm,
                            isFlagship: listing.isFlagship,
                        )
                    }
                }
            }
        }

        return byLower.values.sorted { lhs, rhs in
            if lhs.isFlagship != rhs.isFlagship { return lhs.isFlagship }
            let lhsHasStrength = lhs.strengthsText != nil
            let rhsHasStrength = rhs.strengthsText != nil
            if lhsHasStrength != rhsHasStrength { return lhsHasStrength }
            return lhs.brandName.localizedCaseInsensitiveCompare(rhs.brandName) == .orderedAscending
        }
    }
}
