import Foundation
import os

/// Local flagship brand names shown first when ``LibraryMode/medical`` is active
/// (e.g. "Tylenol" in the US and "Doliprane" in France for Acetaminophen,
/// "Adderall" in the US for Amphetamine, "Zoloft" for Sertraline).
///
/// Only curated household brands participate — never uncurated distributor
/// aliases — and a brand is shown only in countries where it is marketed, in a
/// script the current UI language can read. Substances without a local flagship
/// brand fall back to their localized/regional generic name.
///
/// Held in lock-guarded statics for the same reason as ``RegionalSubstanceName``
/// and ``LocalizedSubstanceName``: ``Substance/displayTitle`` is `nonisolated`
/// and runs inside the detached Library sort.
nonisolated enum LocalBrandName {
    struct Entry: Sendable {
        let brand: String
        /// ISO 3166-1 alpha-2 codes where this brand is marketed; empty means global.
        let countries: Set<String>
    }

    private static let activeFlag = OSAllocatedUnfairLock<Bool>(initialState: false)
    /// Flagship (`brand_rank == 0`) brands read from `aliases`, keyed by lowercased canonical name.
    private static let catalogTable = OSAllocatedUnfairLock<[String: [Entry]]>(initialState: [:])

    /// True when ``LibraryMode/medical`` is active. Synced from ``UserProfileStore``.
    static var isActive: Bool {
        activeFlag.withLock { $0 }
    }

    static func setActive(_ active: Bool) {
        activeFlag.withLock { $0 = active }
    }

    /// Install the catalog's curated flagship (`brand_rank == 0`) brands. Called once at store init.
    static func load(_ entries: [String: [Entry]]) {
        catalogTable.withLock { $0 = entries }
    }

    /// The local flagship brand for `canonicalName` when Medical mode is active,
    /// or `nil` when in Full mode or when no curated local brand applies.
    static func resolve(
        canonicalName: String,
        region: String? = Locale.current.region?.identifier,
        language: ContentLanguage = .current,
        active: Bool? = nil,
    ) -> String? {
        guard active ?? isActive else { return nil }
        let key = canonicalName.lowercased()
        let country = (region?.isEmpty == false ? region : nil)?.uppercased() ?? "US"

        if let regional = regionalOverrides[key] {
            for entry in regional where entry.countries.contains(country) && language.writesScript(of: entry.brand) {
                return entry.brand
            }
        }

        let catalogEntries = catalogTable.withLock { $0[key] } ?? []
        if let countryMatch = catalogEntries.first(where: {
            $0.countries.contains(country) && language.writesScript(of: $0.brand)
        }) {
            return countryMatch.brand
        }
        if let globalMatch = catalogEntries.first(where: {
            $0.countries.isEmpty && language.writesScript(of: $0.brand)
        }) {
            return globalMatch.brand
        }
        return nil
    }

    /// Curated household brands marketed in `countryCode` for `canonicalName`,
    /// regardless of Medical mode or UI script — used by the Medication Abroad
    /// travel lookup so a traveler sees the exact local box name in another country.
    static func regionalBrands(forCanonicalName canonicalName: String, countryCode: String) -> [String] {
        let key = canonicalName.lowercased()
        let country = countryCode.uppercased()
        guard !country.isEmpty else { return [] }
        var seen: Set<String> = []
        var out: [String] = []
        if let overrides = regionalOverrides[key] {
            for entry in overrides where entry.countries.contains(country) {
                if seen.insert(entry.brand.lowercased()).inserted {
                    out.append(entry.brand)
                }
            }
        }
        let catalogEntries = catalogTable.withLock { $0[key] } ?? []
        for entry in catalogEntries where entry.countries.contains(country) {
            if seen.insert(entry.brand.lowercased()).inserted {
                out.append(entry.brand)
            }
        }
        return out
    }

    /// Curated regional flagship brands for common OTC and Rx medicines where
    /// the household name differs by country or is not ranked `0` in `brands.json`.
    private static let regionalOverrides: [String: [Entry]] = [
        "acetaminophen": [
            Entry(brand: "Tylenol", countries: ["US", "CA", "BR"]),
            Entry(brand: "Doliprane", countries: ["FR"]),
            Entry(brand: "Ben-u-ron", countries: ["DE", "AT", "CH"]),
            Entry(brand: "Gelocatil", countries: ["ES"]),
            Entry(brand: "Parol", countries: ["TR"]),
            Entry(brand: "カロナール", countries: ["JP"]),
            Entry(brand: "Панадол", countries: ["RU"]),
            Entry(brand: "必理通", countries: ["CN"]),
            Entry(brand: "普拿疼", countries: ["TW"]),
            Entry(brand: "Panadol", countries: [
                "GB", "IE", "AU", "NZ", "BE", "NL", "PT", "IT", "GR", "PL", "SE", "FI", "NO", "DK",
                "CZ", "HU", "RO", "SK", "HR", "SI", "BG", "CY", "EE", "LT", "LV", "MT", "LU",
            ]),
        ],
        "ibuprofen": [
            Entry(brand: "Advil", countries: ["US", "CA", "BR"]),
            Entry(brand: "イブ", countries: ["JP"]),
            Entry(brand: "Nurofen", countries: [
                "FR", "GB", "DE", "AT", "CH", "ES", "IT", "NL", "BE", "IE", "AU", "NZ", "PL", "PT",
                "SE", "NO", "DK", "FI", "CZ", "HU", "RO", "SK", "HR", "SI", "GR", "TR", "LU",
            ]),
        ],
        "naproxen": [
            Entry(brand: "Aleve", countries: ["US", "CA", "FR", "NL", "BE", "LU", "AT", "HU", "PL"]),
            Entry(brand: "Naprosyn", countries: ["GB", "IE", "ES", "IT", "PT", "GR"]),
        ],
        "cetirizine": [
            Entry(brand: "Reactine", countries: ["CA"]),
            Entry(brand: "Zyrtec", countries: [
                "US", "FR", "DE", "AT", "BE", "ES", "IT", "NL", "PL", "PT", "SE", "NO", "DK", "FI",
                "CZ", "HU", "RO", "SK", "TR",
            ]),
        ],
        "loratadine": [
            Entry(brand: "Claritin", countries: ["US", "CA", "BR"]),
            Entry(brand: "Clarityn", countries: ["GB", "IE", "IT", "AT", "DK", "NO", "SE", "IS", "MT"]),
            Entry(brand: "Clarityne", countries: ["FR", "ES", "GR", "CY"]),
        ],
        "levothyroxine": [
            Entry(brand: "Synthroid", countries: ["US", "CA", "BR"]),
            Entry(brand: "Levothyrox", countries: ["FR"]),
            Entry(brand: "Eltroxin", countries: ["GB", "IE", "DK", "IN", "NZ"]),
            Entry(brand: "L-Thyroxin", countries: ["DE", "SK"]),
            Entry(brand: "Euthyrox", countries: [
                "AT", "BE", "CH", "ES", "IT", "NL", "PL", "PT", "SE", "NO", "FI", "CZ", "HU", "RO", "TR", "GR",
            ]),
        ],
        "omeprazole": [
            Entry(brand: "Prilosec", countries: ["US"]),
            Entry(brand: "Mopral", countries: ["FR"]),
            Entry(brand: "Losec", countries: [
                "GB", "IE", "CA", "DE", "AT", "ES", "IT", "NL", "PL", "PT", "SE", "DK", "FI", "GR", "HU",
            ]),
        ],
        "sertraline": [
            Entry(brand: "Lustral", countries: ["GB", "IE"]),
            Entry(brand: "ジェイゾロフト", countries: ["JP"]),
        ],
        "citalopram": [
            Entry(brand: "Cipramil", countries: ["GB", "IE", "DE", "BE", "NL", "DK", "NO", "SE", "PL", "LU"]),
            Entry(brand: "Seropram", countries: ["FR", "ES", "IT", "AT", "CZ", "GR", "HU"]),
        ],
        "methylphenidate": [
            Entry(brand: "Ritaline", countries: ["FR"]),
            Entry(brand: "リタリン", countries: ["JP"]),
        ],
        "lisdexamfetamine": [
            Entry(brand: "Elvanse", countries: ["DE", "ES", "FR", "GB", "AT", "CH", "IE", "NL", "SE", "NO", "DK", "FI"]),
        ],
        "alprazolam": [
            Entry(brand: "Tafil", countries: ["DE", "DK", "IS"]),
            Entry(brand: "Trankimazin", countries: ["ES"]),
            Entry(brand: "Ксанакс", countries: ["RU", "BG"]),
            Entry(brand: "コンスタン", countries: ["JP"]),
        ],
        "lorazepam": [
            Entry(brand: "Témesta", countries: ["FR", "BE", "LU", "AT", "FI", "SE"]),
            Entry(brand: "Tavor", countries: ["DE", "GR", "IT"]),
            Entry(brand: "ワイパックス", countries: ["JP"]),
        ],
        "ketamine": [
            Entry(brand: "ケタラール", countries: ["JP"]),
            Entry(brand: "Ketalar", countries: ["US", "GB", "CA", "IE", "BE", "LU", "NO", "PL", "SE"]),
        ],
        "atorvastatin": [
            Entry(brand: "Tahor", countries: ["FR"]),
            Entry(brand: "Lipitor", countries: ["US", "GB", "CA", "IE", "BE", "LU", "NL", "NO", "SE", "FI", "GR", "MT"]),
        ],
        "amlodipine": [
            Entry(brand: "Amlor", countries: ["FR", "BE", "LU"]),
            Entry(brand: "Norvasc", countries: [
                "US", "CA", "BR", "DE", "AT", "IT", "NL", "PL", "PT", "SE", "NO", "DK", "FI", "CZ",
                "HU", "RO", "TR", "GR",
            ]),
        ],
        "metformin": [
            Entry(brand: "Glucophage", countries: [
                "US", "GB", "CA", "FR", "DE", "AT", "IE", "IT", "NL", "PL", "PT", "SE", "NO", "DK",
                "FI", "CZ", "HU", "RO", "GR", "LU", "SK",
            ]),
        ],
        "lisinopril": [
            Entry(brand: "Zestril", countries: [
                "US", "GB", "CA", "FR", "ES", "IT", "BE", "IE", "NO", "PT", "SE", "GR", "LU", "MT",
            ]),
        ],
        "diphenhydramine": [
            Entry(brand: "Nautamine", countries: ["FR"]),
        ],
        "sildenafil": [
            Entry(brand: "Viagra", countries: [
                "US", "GB", "CA", "FR", "DE", "ES", "IT", "BR", "NL", "BE", "SE", "NO", "DK", "FI",
                "PL", "PT", "IE", "AT", "CH", "AU",
            ]),
        ],
        "tadalafil": [
            Entry(brand: "Cialis", countries: [
                "US", "GB", "CA", "FR", "DE", "ES", "IT", "BR", "NL", "BE", "SE", "NO", "DK", "FI",
                "PL", "PT", "IE", "AT", "CH", "AU",
            ]),
        ],
        "semaglutide": [
            Entry(brand: "Ozempic", countries: [
                "US", "GB", "CA", "FR", "DE", "ES", "IT", "BR", "NL", "BE", "SE", "NO", "DK", "FI",
                "PL", "PT", "IE", "AT", "CH", "AU",
            ]),
        ],
        "tirzepatide": [
            Entry(brand: "Mounjaro", countries: [
                "US", "GB", "CA", "FR", "DE", "ES", "IT", "BR", "NL", "BE", "SE", "NO", "DK", "FI",
                "PL", "PT", "IE", "AT", "CH", "AU",
            ]),
        ],
    ]
}
