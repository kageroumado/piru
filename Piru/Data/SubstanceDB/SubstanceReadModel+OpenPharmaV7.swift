import Foundation
import GRDB
import os
import Synchronization

// MARK: - ATC & Regulatory Models

/// One WHO ATC code assigned to a substance (`substance_atc`).
nonisolated struct SubstanceATCEntry: Hashable, Sendable {
    let code: String
    let isPrimary: Bool
}

/// Controlled-substance / statutory legal axis for a country (`substance_regulatory.legal_status`).
nonisolated enum LegalControlStatus: String, Hashable, Sendable {
    case legal
    case controlled
    case decriminalized
    case precursorControlled = "precursor_controlled"
    case analogCovered = "analog_covered"
    case prohibited
    case restricted
}

/// Pharmaceutical dispensing axis for a country (`substance_regulatory.dispensing_status`).
nonisolated enum DispensingStatus: String, Hashable, Sendable {
    case otc
    case pharmacyOnly = "pharmacy_only"
    case rxOTCDependent = "rx_otc_dependent"
    case rx
    case approvedUnspecified = "approved_unspecified"
    case notDispensed = "none"
}

/// Formats country-specific legal/dispensing status codes (`rx`, `otc`, `pharmacy_only`,
/// `controlled_rx`, `rx_otc_dependent`, `prohibited`, `analog_covered`, …) into concise
/// country-idiomatic labels (`POM` / `P` / `GSL` in the UK; `Rx` / `OTC` / `Prohibited` elsewhere).
nonisolated enum SubstanceRegulatoryStatusFormatter {
    /// Short dispensing label for one country (`POM`/`P`/`GSL` in the UK, `Rx`/`OTC`/`Pharmacy` elsewhere).
    static func dispensingShortLabel(_ status: DispensingStatus, countryCode: String?) -> String? {
        if countryCode?.uppercased() == "GB" {
            switch status {
            case .otc: return "GSL"
            case .pharmacyOnly: return "P"
            case .rxOTCDependent: return "POM / P"
            case .rx: return "POM"
            case .approvedUnspecified, .notDispensed: return nil
            }
        }
        switch status {
        case .otc: return "OTC"
        case .pharmacyOnly: return String(localized: "Pharmacy")
        case .rxOTCDependent: return "Rx / OTC"
        case .rx: return "Rx"
        case .approvedUnspecified, .notDispensed: return nil
        }
    }

    /// Full dispensing description for one country.
    static func dispensingFullDescription(_ status: DispensingStatus, countryCode: String?) -> String? {
        if countryCode?.uppercased() == "GB" {
            switch status {
            case .otc: return String(localized: "General sales list (GSL)")
            case .pharmacyOnly: return String(localized: "Pharmacy medicine (P)")
            case .rxOTCDependent: return String(localized: "Pharmacy / Prescription (P / POM)")
            case .rx: return String(localized: "Prescription only (POM)")
            case .approvedUnspecified: return String(localized: "Approved medicine")
            case .notDispensed: return nil
            }
        }
        switch status {
        case .otc: return String(localized: "Over-the-counter (OTC)")
        case .pharmacyOnly: return String(localized: "Pharmacy only")
        case .rxOTCDependent: return String(localized: "OTC / Prescription")
        case .rx: return String(localized: "Prescription only (Rx)")
        case .approvedUnspecified: return String(localized: "Approved medicine")
        case .notDispensed: return nil
        }
    }

    /// Short legal-control label (`Prohibited`, `Controlled`, `Decriminalized`, `Analog ban`, `Precursor`, `Restricted`, `Unscheduled`).
    static func legalShortLabel(_ status: LegalControlStatus) -> String {
        switch status {
        case .legal: String(localized: "Unscheduled")
        case .controlled: String(localized: "Controlled")
        case .decriminalized: String(localized: "Decriminalized")
        case .precursorControlled: String(localized: "Precursor")
        case .analogCovered: String(localized: "Analog ban")
        case .prohibited: String(localized: "Prohibited")
        case .restricted: String(localized: "Restricted")
        }
    }

    /// Full legal-control description.
    static func legalFullDescription(_ status: LegalControlStatus) -> String {
        switch status {
        case .legal: String(localized: "Unscheduled")
        case .controlled: String(localized: "Controlled")
        case .decriminalized: String(localized: "Decriminalized")
        case .precursorControlled: String(localized: "Precursor controlled")
        case .analogCovered: String(localized: "Covered by analog law")
        case .prohibited: String(localized: "Prohibited")
        case .restricted: String(localized: "Restricted")
        }
    }

    /// Short badge for compact rows and menus given a raw status token.
    /// Returns `nil` when the status is unspecified and carries no schedule.
    static func shortBadge(
        status: String,
        countryCode: String?,
        schedule: String? = nil,
    ) -> String? {
        if let schedule, !schedule.trimmingCharacters(in: .whitespaces).isEmpty {
            return schedule
        }
        let code = countryCode?.uppercased()
        let normalized = status.lowercased()
        if code == "GB" {
            switch normalized {
            case "rx", "controlled_rx": return "POM"
            case "pharmacy_only": return "P"
            case "otc": return "GSL"
            case "rx_otc_dependent": return "POM / P"
            case "prohibited": return String(localized: "Prohibited")
            case "analog_covered": return String(localized: "Analog ban")
            case "decriminalized": return String(localized: "Decriminalized")
            case "precursor_controlled": return String(localized: "Precursor")
            case "unscheduled", "legal": return String(localized: "Unscheduled")
            case "restricted": return String(localized: "Restricted")
            case "controlled", "illicit": return String(localized: "Controlled")
            default: return nil
            }
        }
        switch normalized {
        case "rx": return "Rx"
        case "otc": return "OTC"
        case "pharmacy_only": return String(localized: "Pharmacy")
        case "rx_otc_dependent": return "Rx / OTC"
        case "controlled_rx": return String(localized: "Rx · Controlled")
        case "prohibited": return String(localized: "Prohibited")
        case "analog_covered": return String(localized: "Analog ban")
        case "decriminalized": return String(localized: "Decriminalized")
        case "precursor_controlled": return String(localized: "Precursor")
        case "unscheduled", "legal": return String(localized: "Unscheduled")
        case "controlled", "illicit": return String(localized: "Controlled")
        case "restricted": return String(localized: "Restricted")
        default:
            if normalized.hasPrefix("controlled_schedule_"), let n = normalized.split(separator: "_").last {
                return String(localized: "Schedule \(String(n))")
            }
            return nil
        }
    }

    /// Two-axis concise badge combining dispensing, legal control, and schedule so a
    /// schedule never hides whether a substance is prescribed (`Rx · Schedule II`,
    /// `POM · Class A`) or prohibited (`Prohibited · Schedule I`).
    static func shortBadge(entry: SubstanceRegulatoryEntry) -> String? {
        let dispensing = entry.effectiveDispensingStatus
        let legal = entry.effectiveLegalStatus
        let dispensingLabel = dispensing.flatMap { dispensingShortLabel($0, countryCode: entry.countryCode) }
        let schedule = entry.trimmedSchedule

        if let dispensingLabel {
            if let schedule, legal != .legal {
                if let legal, legal == .prohibited {
                    return combineBadgeParts([dispensingLabel, legalShortLabel(legal), schedule])
                }
                return combineBadgeParts([dispensingLabel, schedule])
            }
            if let legal, legal != .legal {
                if dispensingLabel == "Rx", legal == .controlled {
                    return String(localized: "Rx · Controlled")
                }
                return combineBadgeParts([dispensingLabel, legalShortLabel(legal)])
            }
            return dispensingLabel
        }

        if let legal {
            if legal == .legal {
                if let schedule { return schedule }
                if dispensing == .approvedUnspecified || entry.status.lowercased() == "approved_unspecified" {
                    return nil
                }
                return legalShortLabel(.legal)
            }
            let legalLabel = legalShortLabel(legal)
            if let schedule {
                return combineBadgeParts([legalLabel, schedule])
            }
            return legalLabel
        }

        if let schedule {
            return schedule
        }
        return shortBadge(status: entry.status, countryCode: entry.countryCode, schedule: nil)
    }

    private static func combineBadgeParts(_ parts: [String]) -> String {
        var result: [String] = []
        for part in parts where !part.isEmpty {
            if result.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                continue
            }
            if let idx = result.firstIndex(where: { $0.count >= 4 && part.localizedCaseInsensitiveContains($0) }) {
                result[idx] = part
                continue
            }
            if result.contains(where: { part.count >= 4 && $0.localizedCaseInsensitiveContains(part) }) {
                continue
            }
            result.append(part)
        }
        return result.joined(separator: " · ")
    }

    /// Full human-readable dispensing/legal label for a raw status token.
    static func fullDescription(status: String, countryCode: String?) -> String {
        let code = countryCode?.uppercased()
        let normalized = status.lowercased()
        if code == "GB" {
            switch normalized {
            case "rx": return String(localized: "Prescription only (POM)")
            case "controlled_rx": return String(localized: "Controlled prescription (POM)")
            case "pharmacy_only": return String(localized: "Pharmacy medicine (P)")
            case "otc": return String(localized: "General sales list (GSL)")
            case "rx_otc_dependent": return String(localized: "Pharmacy / Prescription (P / POM)")
            default: break
            }
        }
        switch normalized {
        case "otc": return String(localized: "Over-the-counter (OTC)")
        case "rx": return String(localized: "Prescription only (Rx)")
        case "pharmacy_only": return String(localized: "Pharmacy only")
        case "rx_otc_dependent": return String(localized: "OTC / Prescription")
        case "controlled_rx": return String(localized: "Controlled prescription")
        case "prohibited": return String(localized: "Prohibited")
        case "analog_covered": return String(localized: "Covered by analog law")
        case "decriminalized": return String(localized: "Decriminalized")
        case "precursor_controlled": return String(localized: "Precursor controlled")
        case "unscheduled", "legal": return String(localized: "Unscheduled")
        case "controlled": return String(localized: "Controlled")
        case "restricted": return String(localized: "Restricted")
        case "illicit": return String(localized: "Controlled / Unapproved")
        case "approved_unspecified": return String(localized: "Approved medicine")
        default:
            if normalized.hasPrefix("controlled_schedule_"), let n = normalized.split(separator: "_").last {
                return String(localized: "Schedule \(String(n)) (controlled)")
            }
            return status
        }
    }

    /// Full human-readable description combining dispensing, legal control, and schedule.
    static func fullDescription(entry: SubstanceRegulatoryEntry) -> String {
        let dispensingText = entry.dispensingDescription
        let legal = entry.effectiveLegalStatus
        let legalText = entry.legalDescription

        if let dispensingText {
            if let legal, legal != .legal, let legalText {
                if entry.effectiveDispensingStatus == .rx, legal == .controlled {
                    let base = fullDescription(status: "controlled_rx", countryCode: entry.countryCode)
                    if let schedule = entry.trimmedSchedule {
                        return "\(base) · \(schedule)"
                    }
                    return base
                }
                return "\(dispensingText) · \(legalText)"
            }
            if let schedule = entry.trimmedSchedule {
                return "\(dispensingText) · \(schedule)"
            }
            return dispensingText
        }

        if let legalText {
            return legalText
        }

        let base = fullDescription(status: entry.status, countryCode: entry.countryCode)
        if let schedule = entry.trimmedSchedule {
            return "\(base) · \(schedule)"
        }
        return base
    }

    /// Clean regulator authority name from a `sources.slug` / `sources.display_name` pair.
    static func regulatorDisplayName(slug: String?, displayName: String?) -> String? {
        switch slug?.lowercased() {
        case "openfda-ndc": return "FDA (openFDA NDC)"
        case "ansm-bdpm": return "ANSM (BDPM)"
        case "aemps-cima": return "AEMPS (CIMA)"
        case "health-canada-dpd": return "Health Canada (DPD)"
        case "mhlw-nhi": return "MHLW (NHI)"
        case "anvisa": return "ANVISA"
        case "tfda": return "TFDA"
        case "juriscription": return "Juriscription"
        case "dosewiki": return "dose.wiki"
        case "piru-curated": return "Piru"
        default:
            if let displayName, !displayName.isEmpty { return displayName }
            if let slug, !slug.isEmpty { return slug }
            return nil
        }
    }
}

/// Country-specific regulatory / legal / dispensing status for a substance (`substance_regulatory`).
nonisolated struct SubstanceRegulatoryEntry: Hashable, Sendable {
    let countryCode: String
    /// Summary status (`otc`, `pharmacy_only`, `rx_otc_dependent`, `rx`, `controlled_rx`,
    /// `approved_unspecified`, `decriminalized`, `restricted`, `analog_covered`,
    /// `precursor_controlled`, `prohibited`, `unscheduled`).
    let status: String
    let legalStatus: LegalControlStatus?
    let dispensingStatus: DispensingStatus?
    let schedule: String?
    let approvedGenericName: String?
    let legalNote: String?
    let regulatorSlug: String?
    let regulatorName: String?
    let dispensingRegulatorSlug: String?
    let dispensingRegulatorName: String?
    let legalSourceSlug: String?
    let legalSourceName: String?
    /// ISO date (`YYYY-MM-DD`) of the bundled catalog snapshot supplying this record.
    let dataDate: String?

    init(
        countryCode: String,
        status: String,
        legalStatus: LegalControlStatus? = nil,
        dispensingStatus: DispensingStatus? = nil,
        schedule: String? = nil,
        approvedGenericName: String? = nil,
        legalNote: String? = nil,
        regulatorSlug: String? = nil,
        regulatorName: String? = nil,
        dispensingRegulatorSlug: String? = nil,
        dispensingRegulatorName: String? = nil,
        legalSourceSlug: String? = nil,
        legalSourceName: String? = nil,
        dataDate: String? = nil,
    ) {
        self.countryCode = countryCode
        self.status = status
        self.legalStatus = legalStatus
        self.dispensingStatus = dispensingStatus
        self.schedule = schedule
        self.approvedGenericName = approvedGenericName
        self.legalNote = legalNote
        self.regulatorSlug = regulatorSlug
        self.regulatorName = regulatorName
        self.dispensingRegulatorSlug = dispensingRegulatorSlug
        self.dispensingRegulatorName = dispensingRegulatorName
        self.legalSourceSlug = legalSourceSlug
        self.legalSourceName = legalSourceName
        self.dataDate = dataDate
    }

    var trimmedSchedule: String? {
        guard let schedule else { return nil }
        let trimmed = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Resolved dispensing axis, preferring explicit `dispensingStatus` and falling
    /// back to summary `status` tokens when reading pre-amendment databases.
    var effectiveDispensingStatus: DispensingStatus? {
        if let dispensingStatus { return dispensingStatus }
        switch status.lowercased() {
        case "otc": return .otc
        case "pharmacy_only": return .pharmacyOnly
        case "rx_otc_dependent": return .rxOTCDependent
        case "rx", "controlled_rx": return .rx
        case "approved_unspecified": return .approvedUnspecified
        default: return nil
        }
    }

    /// Resolved legal-control axis, preferring explicit `legalStatus` and falling
    /// back to summary `status` tokens when reading pre-amendment databases.
    var effectiveLegalStatus: LegalControlStatus? {
        if let legalStatus { return legalStatus }
        let normalized = status.lowercased()
        switch normalized {
        case "controlled_rx", "controlled": return .controlled
        case "prohibited", "illicit": return .prohibited
        case "decriminalized": return .decriminalized
        case "precursor_controlled": return .precursorControlled
        case "analog_covered": return .analogCovered
        case "restricted": return .restricted
        case "unscheduled", "legal": return .legal
        default:
            if normalized.hasPrefix("controlled_schedule_") { return .controlled }
            return nil
        }
    }

    /// Human-readable dispensing status for this country, or `nil` when not dispensed as a medicine.
    var dispensingDescription: String? {
        guard let dispensing = effectiveDispensingStatus else { return nil }
        return SubstanceRegulatoryStatusFormatter.dispensingFullDescription(dispensing, countryCode: countryCode)
    }

    /// Human-readable legal-control status with statutory schedule when present.
    var legalDescription: String? {
        guard let legal = effectiveLegalStatus else {
            return trimmedSchedule
        }
        let base = SubstanceRegulatoryStatusFormatter.legalFullDescription(legal)
        guard let schedule = trimmedSchedule else { return base }
        if legal == .legal { return schedule }
        if schedule.localizedCaseInsensitiveContains(base) { return schedule }
        return "\(base) (\(schedule))"
    }

    /// True when the entry carries legal-control information distinct from plain unscheduled medicine status.
    var hasDistinctLegalAxis: Bool {
        if let legal = effectiveLegalStatus, legal != .legal { return true }
        return trimmedSchedule != nil
    }

    /// Short combined badge (`Rx · Schedule II`, `POM · Class A`, `Prohibited · Schedule I`, `OTC`, …).
    var shortBadge: String? {
        SubstanceRegulatoryStatusFormatter.shortBadge(entry: self)
    }

    /// Full regulatory description combining dispensing, legal control, and schedule.
    var localizedFullDescription: String {
        SubstanceRegulatoryStatusFormatter.fullDescription(entry: self)
    }

    /// Country-scoped availability readout ("Prescription only (POM) (GB)", "Controlled prescription · Schedule II (US)").
    var countryReadout: String {
        "\(localizedFullDescription) (\(countryCode))"
    }

    /// Human-readable primary regulator name ("FDA (openFDA NDC)", "ANSM (BDPM)", "dose.wiki").
    var regulatorDisplayName: String? {
        SubstanceRegulatoryStatusFormatter.regulatorDisplayName(slug: regulatorSlug, displayName: regulatorName)
    }

    /// Human-readable dispensing regulator name when set separately from legal source.
    var dispensingRegulatorDisplayName: String? {
        SubstanceRegulatoryStatusFormatter.regulatorDisplayName(slug: dispensingRegulatorSlug, displayName: dispensingRegulatorName)
    }

    /// Human-readable legal source name when set separately from dispensing regulator.
    var legalSourceDisplayName: String? {
        SubstanceRegulatoryStatusFormatter.regulatorDisplayName(slug: legalSourceSlug, displayName: legalSourceName)
    }

    /// Deduplicated human-readable source names covering both dispensing and legal axes.
    var sourceDisplayNames: [String] {
        let axisSources = [dispensingRegulatorDisplayName, legalSourceDisplayName]
        let candidates = axisSources.contains(where: { $0 != nil }) ? axisSources : [regulatorDisplayName]
        var names: [String] = []
        var seen: Set<String> = []
        for candidate in candidates {
            guard let candidate, !candidate.isEmpty else { continue }
            if seen.insert(candidate.lowercased()).inserted {
                names.append(candidate)
            }
        }
        return names
    }

    /// Combined source(s) + snapshot date ("ANSM (BDPM) · dose.wiki · 2026-12-31"), or `nil` if unset.
    var attributionLine: String? {
        var parts = sourceDisplayNames
        if let dataDate, !dataDate.isEmpty {
            parts.append(dataDate)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One top-prescribed or common medication for a country (`common_medications_by_country`).
nonisolated struct CountryCommonMedication: Hashable, Sendable {
    let countryCode: String
    let rank: Int
    let substanceID: Int64
    let substanceName: String
    let category: SubstanceCategory
    let metricSource: String
    let volume: Int?
}

/// Lock-guarded static snapshot of `common_medications_by_country` installed at
/// ``SubstanceStore`` startup so `nonisolated` callers such as ``StarterList``
/// can read country-ranked medications without holding a store reference.
nonisolated enum CountryCommonMedicationsCatalog {
    private static let store = Mutex<[String: [CountryCommonMedication]]>([:])

    static func load(_ map: [String: [CountryCommonMedication]]) {
        store.withLock { $0 = map }
    }

    static func snapshot() -> [String: [CountryCommonMedication]] {
        store.withLock { $0 }
    }

    static func medications(forCountry countryCode: String) -> [CountryCommonMedication] {
        store.withLock { $0[countryCode.uppercased()] ?? [] }
    }
}

// MARK: - Bundled Combination Products

/// One active ingredient inside a bundled multi-ingredient product (`combination_components`).
nonisolated struct BundledCombinationComponent: Hashable, Sendable {
    let position: Int
    let substanceID: Int64
    let substanceName: String
    /// Per-unit mass/concentration when the strength is fixed; `nil` for variable-strength families.
    let amountPerUnit: Double?
    let unit: String
    let route: RouteOfAdministration
    let releaseForm: String?
    let isActivePrimary: Bool
}

/// One searchable brand or localized alias for a bundled combination product (`combination_product_aliases`).
nonisolated struct BundledCombinationAlias: Hashable, Sendable {
    let alias: String
    let normalized: String
    let countryCodes: [String]
    let locale: String?
    let kind: String
    let exactMatchOnly: Bool
}

/// One multi-ingredient medication shipped in the bundled database (`combination_products`).
nonisolated struct BundledCombinationProduct: Identifiable, Hashable, Sendable {
    let id: Int64
    let slug: String
    let canonicalName: String
    let displayName: String?
    let brandFamily: String?
    let strengthLabel: String?
    let category: SubstanceCategory
    let unitWord: String
    let servingSize: Double?
    let defaultRoute: RouteOfAdministration
    let countryCodes: [String]
    let regulatoryStatus: String?
    let displayClass: CompoundDisplayClass
    let releaseForm: String?
    let atcCode: String?
    let popularity: Double
    let components: [BundledCombinationComponent]
    let aliases: [BundledCombinationAlias]

    /// The human-facing product title shown in search and tray rows.
    var preferredTitle: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return canonicalName
    }

    /// True when every component carries a positive fixed per-unit strength so
    /// picking one unit can expand cleanly into concrete component doses.
    var isQuantified: Bool {
        !components.isEmpty && components.allSatisfy { ($0.amountPerUnit ?? 0) > 0 }
    }

    /// Convert a quantified bundled combination product into Piru's shared
    /// ``CustomSubstanceEntry`` representation so staging, tray editing,
    /// daily-dose formatting, and Shortcuts work uniformly across user-defined
    /// and catalog combination products.
    @MainActor
    func asCustomSubstanceEntry() -> CustomSubstanceEntry? {
        guard isQuantified else { return nil }
        let mapped: [CombinationComponent] = components.compactMap { component in
            guard let amount = component.amountPerUnit, amount > 0 else { return nil }
            return CombinationComponent(
                substance: component.substanceName,
                amountPerUnit: amount,
                unit: component.unit,
                route: component.route,
            )
        }
        guard mapped.count == components.count else { return nil }
        return CustomSubstanceEntry(
            id: Substance.deterministicID(forName: "combination:\(slug)"),
            name: preferredTitle,
            displayName: nil,
            category: category,
            defaultRoute: defaultRoute,
            unit: unitWord,
            components: mapped,
            createdAt: .distantPast,
        )
    }
}

// MARK: - Mechanistic DDI Models

/// One enzyme or transporter role from `enzyme_transporter_roles` (FDA ICH M12 tiers).
nonisolated struct EnzymeTransporterRole: Hashable, Sendable {
    enum Role: String, Hashable, Sendable {
        case substrate
        case inhibitor
        case inducer
    }

    enum Tier: String, Hashable, Sendable {
        case strong
        case moderate
        case weak
        case narrowTI = "narrow_ti"
        case sensitive
        case moderateSensitive = "moderate_sensitive"
        case substrate
    }

    let substanceID: Int64?
    let substanceName: String?
    let entityKey: String
    let pathway: String
    let role: Role
    let tier: Tier
    let isProdrugActivation: Bool
    let fm: Double?
    let kinetics: String?
    let washoutHours: Double?
    let confidence: String
    let notes: String?
}

/// One pharmacodynamic risk trait on a substance (`pd_risk_profiles`).
nonisolated struct PDRiskProfile: Hashable, Sendable {
    let substanceID: Int64
    let substanceName: String
    let trait: String
    let grade: Int
    let notes: String?
}

/// One pharmacodynamic trait-pair rule (`pd_interaction_rules`).
nonisolated struct PDInteractionRule: Hashable, Sendable {
    let ruleKey: String
    let traitA: String
    let minGradeA: Int
    let traitB: String
    let minGradeB: Int
    let severity: InteractionSeverity
    let mechanism: String
    let isPersistent: Bool
    let note: String
}

/// One explicit drug-pair override (`pair_interaction_overrides`), taking precedence
/// over generic class, PK, and PD rules (including clinical `suppress` controls).
nonisolated struct PairInteractionOverride: Hashable, Sendable {
    enum Verdict: String, Hashable, Sendable {
        case suppress
        case caution
        case unsafe
        case dangerous
    }

    let substanceIDA: Int64
    let substanceIDB: Int64
    let verdict: Verdict
    let mechanism: String
    let note: String
}

/// Ordered canonical pair key `(min(a, b), max(a, b))` for O(1) override lookup.
nonisolated struct SubstanceIDPair: Hashable, Sendable {
    let lower: Int64
    let upper: Int64

    init(_ a: Int64, _ b: Int64) {
        if a < b {
            lower = a
            upper = b
        } else {
            lower = b
            upper = a
        }
    }
}

/// All four Schema v7 mechanistic DDI tables loaded together for O(1) pair checks.
nonisolated struct MechanisticDDITables: Sendable {
    let rolesBySubstanceID: [Int64: [EnzymeTransporterRole]]
    let pdProfilesBySubstanceID: [Int64: [String: Int]]
    let pdRules: [PDInteractionRule]
    let overridesByPair: [SubstanceIDPair: PairInteractionOverride]

    static let empty = MechanisticDDITables(
        rolesBySubstanceID: [:],
        pdProfilesBySubstanceID: [:],
        pdRules: [],
        overridesByPair: [:],
    )

    var isEmpty: Bool {
        rolesBySubstanceID.isEmpty && pdProfilesBySubstanceID.isEmpty && pdRules.isEmpty && overridesByPair.isEmpty
    }
}

/// Extra Schema v7 alias search metadata (`exact_match_only`, `country_codes`, `rx_otc_status`).
nonisolated struct AliasSearchMetadata: Sendable {
    let exactMatchOnlyKeys: Set<String>
    let countryCodesByKey: [String: Set<String>]
    let rxOTCStatusByKey: [String: String]

    static let empty = AliasSearchMetadata(
        exactMatchOnlyKeys: [],
        countryCodesByKey: [:],
        rxOTCStatusByKey: [:],
    )
}

// MARK: - GRDB Readers

extension SubstanceReadModel {
    private nonisolated static func parseCountryCodes(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
            .filter { !$0.isEmpty }
    }

    /// ATC codes assigned to `substanceID`, primary first. Empty on pre-v7 DBs.
    nonisolated static func atcCodes(db: Database, substanceID: Int64) throws -> [SubstanceATCEntry] {
        guard try db.tableExists("substance_atc") else { return [] }
        return try Row.fetchAll(
            db,
            sql: """
                SELECT atc_code, is_primary
                  FROM substance_atc
                 WHERE substance_id = ?
                 ORDER BY is_primary DESC, atc_code ASC
            """,
            arguments: [substanceID],
        ).map { row in
            SubstanceATCEntry(
                code: row["atc_code"] as String,
                isPrimary: (row["is_primary"] as Int64? ?? 0) != 0,
            )
        }
    }

    /// ISO calendar date (`YYYY-MM-DD`) of the bundled database snapshot from `manifest`.
    nonisolated static func catalogDataDate(db: Database) -> String? {
        guard (try? db.tableExists("manifest")) == true else { return nil }
        for key in ["generated_at", "content_version"] {
            if let raw = try? String.fetchOne(db, sql: "SELECT value FROM manifest WHERE key = ?", arguments: [key]),
               raw.count >= 10 {
                let prefix = String(raw.prefix(10))
                if prefix.count == 10, prefix[prefix.index(prefix.startIndex, offsetBy: 4)] == "-" {
                    return prefix
                }
            }
        }
        return nil
    }

    /// Country-scoped regulatory / legal / dispensing entries for `substanceID`,
    /// probing optional two-axis columns via `PRAGMA table_info(substance_regulatory)`
    /// so pre-amendment and legacy DBs degrade cleanly.
    nonisolated static func regulatoryEntries(db: Database, substanceID: Int64) throws -> [SubstanceRegulatoryEntry] {
        try fetchRegulatoryEntries(db: db, substanceID: substanceID, countryCode: nil)
    }

    /// Single-country regulatory entry for `substanceID` in `countryCode`.
    nonisolated static func regulatoryEntry(
        db: Database,
        substanceID: Int64,
        countryCode: String,
    ) throws -> SubstanceRegulatoryEntry? {
        let normalized = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return nil }
        return try fetchRegulatoryEntries(db: db, substanceID: substanceID, countryCode: normalized).first
    }

    private nonisolated static func fetchRegulatoryEntries(
        db: Database,
        substanceID: Int64,
        countryCode: String?,
    ) throws -> [SubstanceRegulatoryEntry] {
        guard try db.tableExists("substance_regulatory") else { return [] }
        let cols = try Set(
            Row.fetchAll(db, sql: "PRAGMA table_info(substance_regulatory)")
                .compactMap { $0["name"] as String? },
        )
        let hasLegalStatus = cols.contains("legal_status")
        let hasDispensingStatus = cols.contains("dispensing_status")
        let hasLegalNote = cols.contains("legal_note")
        let hasDispensingSource = cols.contains("dispensing_source_id")
        let hasLegalSource = cols.contains("legal_source_id")

        let selectCols = [
            "sr.country_code",
            "sr.status",
            "sr.schedule",
            "sr.approved_generic_name",
            "src.slug AS regulator_slug",
            "src.display_name AS regulator_name",
            hasLegalStatus ? "sr.legal_status AS legal_status" : "NULL AS legal_status",
            hasDispensingStatus ? "sr.dispensing_status AS dispensing_status" : "NULL AS dispensing_status",
            hasLegalNote ? "sr.legal_note AS legal_note" : "NULL AS legal_note",
            hasDispensingSource ? "dsrc.slug AS dispensing_regulator_slug" : "NULL AS dispensing_regulator_slug",
            hasDispensingSource ? "dsrc.display_name AS dispensing_regulator_name" : "NULL AS dispensing_regulator_name",
            hasLegalSource ? "lsrc.slug AS legal_source_slug" : "NULL AS legal_source_slug",
            hasLegalSource ? "lsrc.display_name AS legal_source_name" : "NULL AS legal_source_name",
        ]
        var joins = ["LEFT JOIN sources src ON src.id = sr.source_id"]
        if hasDispensingSource {
            joins.append("LEFT JOIN sources dsrc ON dsrc.id = sr.dispensing_source_id")
        }
        if hasLegalSource {
            joins.append("LEFT JOIN sources lsrc ON lsrc.id = sr.legal_source_id")
        }

        let whereCountry = countryCode != nil ? " AND sr.country_code = ? COLLATE NOCASE" : ""
        let arguments: StatementArguments = if let countryCode {
            [substanceID, countryCode]
        } else {
            [substanceID]
        }
        let dataDate = catalogDataDate(db: db)

        return try Row.fetchAll(
            db,
            sql: """
                SELECT \(selectCols.joined(separator: ", "))
                  FROM substance_regulatory sr
                  \(joins.joined(separator: "\n                  "))
                 WHERE sr.substance_id = ?\(whereCountry)
                 ORDER BY sr.country_code ASC
            """,
            arguments: arguments,
        ).map { row in
            let legalRaw = (row["legal_status"] as String?)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let dispensingRaw = (row["dispensing_status"] as String?)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let scheduleRaw = (row["schedule"] as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let genericRaw = (row["approved_generic_name"] as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let noteRaw = (row["legal_note"] as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return SubstanceRegulatoryEntry(
                countryCode: (row["country_code"] as String).uppercased(),
                status: row["status"] as String,
                legalStatus: legalRaw.flatMap(LegalControlStatus.init(rawValue:)),
                dispensingStatus: dispensingRaw.flatMap(DispensingStatus.init(rawValue:)),
                schedule: scheduleRaw?.isEmpty == false ? scheduleRaw : nil,
                approvedGenericName: genericRaw?.isEmpty == false ? genericRaw : nil,
                legalNote: noteRaw?.isEmpty == false ? noteRaw : nil,
                regulatorSlug: row["regulator_slug"] as String?,
                regulatorName: row["regulator_name"] as String?,
                dispensingRegulatorSlug: row["dispensing_regulator_slug"] as String?,
                dispensingRegulatorName: row["dispensing_regulator_name"] as String?,
                legalSourceSlug: row["legal_source_slug"] as String?,
                legalSourceName: row["legal_source_name"] as String?,
                dataDate: dataDate,
            )
        }
    }

    /// Branded products (`aliases` kind='brand', plus marketed enantiomer brands
    /// stored as `distinct_substance` with `isomer IS NOT NULL` such as Dexedrine,
    /// Zenzedi, ProCentra, and Focalin) grouped by FAMILY uid for the QuickLog
    /// brand picker, tagged with their isomer, whether the build carries a curve
    /// or tablet strengths, and optional Schema v7 `country_codes` / `rx_otc_status`.
    nonisolated static func loadBrandProducts(
        db queue: DatabaseQueue,
        formTitles: Set<String> = [],
    ) throws -> [String: [SubstanceStore.BrandProduct]] {
        try queue.read { db in
            let cols = try Set(
                Row.fetchAll(db, sql: "PRAGMA table_info(aliases)")
                    .compactMap { $0["name"] as String? },
            )
            let hasCountries = cols.contains("country_codes")
            let hasRxOTC = cols.contains("rx_otc_status")
            let hasStrengthsTable = try db.tableExists("product_strengths")
            let countrySelect = hasCountries ? "a.country_codes AS country_codes" : "NULL AS country_codes"
            let rxSelect = hasRxOTC ? "a.rx_otc_status AS rx_otc_status" : "NULL AS rx_otc_status"
            let durations = try Set(String.fetchAll(db, sql: "SELECT product_normalized FROM product_durations"))
            let strengths = try hasStrengthsTable
                ? Set(String.fetchAll(db, sql: "SELECT product_normalized FROM product_strengths"))
                : []

            let rows = try Row.fetchAll(db, sql: """
                SELECT s.substance_uid AS uid, s.canonical_name AS canonical, a.alias, a.kind,
                       a.isomer AS iso, a.release_form AS rel, a.brand_rank AS rank,
                       \(countrySelect), \(rxSelect)
                  FROM aliases a
                  JOIN substances s ON s.id = a.substance_id
                 WHERE (a.kind = 'brand' OR (a.kind = 'distinct_substance' AND a.isomer IS NOT NULL))
                   AND s.substance_uid IS NOT NULL
            """)
            var index: [String: [SubstanceStore.BrandProduct]] = [:]
            var seen = Set<String>()
            for row in rows {
                let uid: String = row["uid"]
                let canonical: String = row["canonical"]
                let alias: String = row["alias"]
                let kind: String = row["kind"] ?? ""
                let isoRaw = row["iso"] as String?
                let iso = isoRaw.flatMap { $0.isEmpty || $0 == PSID.unspecifiedFacet ? nil : $0 }
                if kind == "distinct_substance",
                   !SubstanceStore.isEnantiomerBrandAlias(alias, canonicalName: canonical, formTitles: formTitles) {
                    continue
                }
                let dedupeKey = "\(uid)|\(iso ?? "")|\(alias.lowercased())"
                guard seen.insert(dedupeKey).inserted else { continue }
                let rel = row["rel"] as String?
                let rx = row["rx_otc_status"] as String?
                index[uid, default: []].append(SubstanceStore.BrandProduct(
                    name: alias,
                    isomer: iso,
                    releaseForm: (rel?.isEmpty == true) ? nil : rel,
                    brandRank: (row["rank"] as Int64?).map(Int.init),
                    hasCurve: durations.contains(EffectSubstanceCatalog.profileKey(alias)),
                    hasStrengths: strengths.contains(EffectSubstanceCatalog.localProductKey(alias)),
                    countryCodes: parseCountryCodes(row["country_codes"] as String?),
                    rxOTCStatus: (rx?.isEmpty == true) ? nil : rx,
                ))
            }
            for uid in index.keys {
                index[uid]?.sort { a, b in
                    if a.isFlagship != b.isFlagship { return a.isFlagship }
                    if a.hasCurve != b.hasCurve { return a.hasCurve }
                    if (a.brandRank ?? .max) != (b.brandRank ?? .max) { return (a.brandRank ?? .max) < (b.brandRank ?? .max) }
                    return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                }
            }
            return index
        }
    }

    /// Load all bundled multi-ingredient combination products with their components
    /// and brand/localized aliases. Empty on pre-v7 DBs.
    nonisolated static func loadCombinationProducts(db queue: DatabaseQueue) -> [BundledCombinationProduct] {
        do {
            return try queue.read { db in
                guard try db.tableExists("combination_products"),
                      try db.tableExists("combination_components") else { return [] }

                let productRows = try Row.fetchAll(db, sql: """
                    SELECT id, slug, canonical_name, display_name, brand_family, strength_label,
                           category, unit_word, serving_size, default_route, country_codes,
                           regulatory_status, display_class, release_form, atc_code, popularity
                      FROM combination_products
                     ORDER BY popularity DESC, canonical_name COLLATE NOCASE ASC
                """)

                var componentsByProduct: [Int64: [BundledCombinationComponent]] = [:]
                for row in try Row.fetchAll(db, sql: """
                    SELECT c.product_id, c.position, c.substance_id, s.canonical_name AS substance_name,
                           c.amount_per_unit, c.unit, c.route, c.release_form, c.is_active_primary
                      FROM combination_components c
                      JOIN substances s ON s.id = c.substance_id
                     ORDER BY c.product_id ASC, c.position ASC
                """) {
                    let pid: Int64 = row["product_id"]
                    let routeRaw: String = row["route"]
                    let route = RouteOfAdministration(rawValue: routeRaw) ?? .oral
                    componentsByProduct[pid, default: []].append(BundledCombinationComponent(
                        position: Int(row["position"] as Int64? ?? 0),
                        substanceID: row["substance_id"] as Int64,
                        substanceName: row["substance_name"] as String,
                        amountPerUnit: row["amount_per_unit"] as Double?,
                        unit: row["unit"] as String,
                        route: route,
                        releaseForm: row["release_form"] as String?,
                        isActivePrimary: (row["is_active_primary"] as Int64? ?? 1) != 0,
                    ))
                }

                var aliasesByProduct: [Int64: [BundledCombinationAlias]] = [:]
                if try db.tableExists("combination_product_aliases") {
                    for row in try Row.fetchAll(db, sql: """
                        SELECT product_id, alias, alias_normalized, country_codes, locale, kind, exact_match_only
                          FROM combination_product_aliases
                         ORDER BY product_id ASC, alias ASC
                    """) {
                        let pid: Int64 = row["product_id"]
                        aliasesByProduct[pid, default: []].append(BundledCombinationAlias(
                            alias: row["alias"] as String,
                            normalized: row["alias_normalized"] as String,
                            countryCodes: parseCountryCodes(row["country_codes"] as String?),
                            locale: row["locale"] as String?,
                            kind: row["kind"] as String? ?? "brand",
                            exactMatchOnly: (row["exact_match_only"] as Int64? ?? 0) != 0,
                        ))
                    }
                }

                return productRows.map { row in
                    let pid: Int64 = row["id"]
                    let rawCategory: String = row["category"]
                    let category = SubstanceCategory(rawValue: rawCategory)
                        ?? SubstanceCategory.from(tripSitCategory: rawCategory)
                    let routeRaw: String = row["default_route"]
                    let defaultRoute = RouteOfAdministration(rawValue: routeRaw) ?? .oral
                    let displayClassRaw: String = row["display_class"]
                    let displayClass = CompoundDisplayClass(rawValue: displayClassRaw) ?? .medicalRx
                    return BundledCombinationProduct(
                        id: pid,
                        slug: row["slug"] as String,
                        canonicalName: row["canonical_name"] as String,
                        displayName: row["display_name"] as String?,
                        brandFamily: row["brand_family"] as String?,
                        strengthLabel: row["strength_label"] as String?,
                        category: category,
                        unitWord: row["unit_word"] as String? ?? "tablet",
                        servingSize: row["serving_size"] as Double?,
                        defaultRoute: defaultRoute,
                        countryCodes: parseCountryCodes(row["country_codes"] as String?),
                        regulatoryStatus: row["regulatory_status"] as String?,
                        displayClass: displayClass,
                        releaseForm: row["release_form"] as String?,
                        atcCode: row["atc_code"] as String?,
                        popularity: row["popularity"] as Double? ?? 0,
                        components: componentsByProduct[pid] ?? [],
                        aliases: aliasesByProduct[pid] ?? [],
                    )
                }
            }
        } catch {
            Logger.substanceStore.warning("loadCombinationProducts failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Load all four mechanistic DDI tables in a single read transaction. Empty on pre-v7 DBs.
    nonisolated static func loadMechanisticDDITables(db queue: DatabaseQueue) -> MechanisticDDITables {
        do {
            return try queue.read { db in
                var rolesBySubstanceID: [Int64: [EnzymeTransporterRole]] = [:]
                if try db.tableExists("enzyme_transporter_roles") {
                    for row in try Row.fetchAll(db, sql: """
                        SELECT e.substance_id, s.canonical_name AS substance_name, e.entity_key,
                               e.pathway, e.role, e.tier, e.is_prodrug_activation, e.fm,
                               e.kinetics, e.washout_hours, e.confidence, e.notes
                          FROM enzyme_transporter_roles e
                          LEFT JOIN substances s ON s.id = e.substance_id
                    """) {
                        guard let sid = row["substance_id"] as Int64?,
                              let role = EnzymeTransporterRole.Role(rawValue: (row["role"] as String).lowercased()),
                              let tier = EnzymeTransporterRole.Tier(rawValue: (row["tier"] as String).lowercased())
                        else { continue }
                        rolesBySubstanceID[sid, default: []].append(EnzymeTransporterRole(
                            substanceID: sid,
                            substanceName: row["substance_name"] as String?,
                            entityKey: row["entity_key"] as String,
                            pathway: row["pathway"] as String,
                            role: role,
                            tier: tier,
                            isProdrugActivation: (row["is_prodrug_activation"] as Int64? ?? 0) != 0,
                            fm: row["fm"] as Double?,
                            kinetics: row["kinetics"] as String?,
                            washoutHours: row["washout_hours"] as Double?,
                            confidence: row["confidence"] as String? ?? "medium",
                            notes: row["notes"] as String?,
                        ))
                    }
                }

                var pdProfilesBySubstanceID: [Int64: [String: Int]] = [:]
                if try db.tableExists("pd_risk_profiles") {
                    for row in try Row.fetchAll(db, sql: """
                        SELECT substance_id, trait, grade
                          FROM pd_risk_profiles
                    """) {
                        let sid: Int64 = row["substance_id"]
                        let trait: String = row["trait"]
                        let grade = Int(row["grade"] as Int64? ?? 0)
                        pdProfilesBySubstanceID[sid, default: [:]][trait] = grade
                    }
                }

                var pdRules: [PDInteractionRule] = []
                if try db.tableExists("pd_interaction_rules") {
                    for row in try Row.fetchAll(db, sql: """
                        SELECT rule_key, trait_a, min_grade_a, trait_b, min_grade_b,
                               severity, mechanism, is_persistent, note
                          FROM pd_interaction_rules
                         ORDER BY id ASC
                    """) {
                        guard let severity = InteractionSeverity(bundledName: row["severity"] as String) else { continue }
                        pdRules.append(PDInteractionRule(
                            ruleKey: row["rule_key"] as String,
                            traitA: row["trait_a"] as String,
                            minGradeA: Int(row["min_grade_a"] as Int64? ?? 1),
                            traitB: row["trait_b"] as String,
                            minGradeB: Int(row["min_grade_b"] as Int64? ?? 1),
                            severity: severity,
                            mechanism: row["mechanism"] as String,
                            isPersistent: (row["is_persistent"] as Int64? ?? 0) != 0,
                            note: row["note"] as String,
                        ))
                    }
                }

                var overridesByPair: [SubstanceIDPair: PairInteractionOverride] = [:]
                if try db.tableExists("pair_interaction_overrides") {
                    for row in try Row.fetchAll(db, sql: """
                        SELECT substance_id_a, substance_id_b, verdict, mechanism, note
                          FROM pair_interaction_overrides
                    """) {
                        guard let verdict = PairInteractionOverride.Verdict(rawValue: (row["verdict"] as String).lowercased()) else { continue }
                        let idA: Int64 = row["substance_id_a"]
                        let idB: Int64 = row["substance_id_b"]
                        let pair = SubstanceIDPair(idA, idB)
                        overridesByPair[pair] = PairInteractionOverride(
                            substanceIDA: pair.lower,
                            substanceIDB: pair.upper,
                            verdict: verdict,
                            mechanism: row["mechanism"] as String,
                            note: row["note"] as String,
                        )
                    }
                }

                return MechanisticDDITables(
                    rolesBySubstanceID: rolesBySubstanceID,
                    pdProfilesBySubstanceID: pdProfilesBySubstanceID,
                    pdRules: pdRules,
                    overridesByPair: overridesByPair,
                )
            }
        } catch {
            Logger.substanceStore.warning("loadMechanisticDDITables failed: \(error.localizedDescription, privacy: .public)")
            return .empty
        }
    }

    /// Load ranked top medications per country (`common_medications_by_country`). Empty on pre-v7 DBs.
    nonisolated static func loadCommonMedicationsByCountry(db queue: DatabaseQueue) -> [String: [CountryCommonMedication]] {
        do {
            return try queue.read { db in
                guard try db.tableExists("common_medications_by_country") else { return [:] }
                var out: [String: [CountryCommonMedication]] = [:]
                for row in try Row.fetchAll(db, sql: """
                    SELECT c.country_code, c.rank, c.substance_id, s.canonical_name AS substance_name,
                           (SELECT cat.category FROM categories cat
                             JOIN sources src ON src.id = cat.source_id
                            WHERE cat.substance_id = c.substance_id
                            ORDER BY (cat.category = 'Other' AND src.slug != 'piru-curated') ASC, src.default_priority ASC
                            LIMIT 1) AS category,
                           c.metric_source, c.volume
                      FROM common_medications_by_country c
                      JOIN substances s ON s.id = c.substance_id
                     ORDER BY c.country_code ASC, c.rank ASC
                """) {
                    let country = (row["country_code"] as String).uppercased()
                    let rawCategory = row["category"] as String? ?? "Other"
                    let category = SubstanceCategory(rawValue: rawCategory)
                        ?? SubstanceCategory.from(tripSitCategory: rawCategory)
                    out[country, default: []].append(CountryCommonMedication(
                        countryCode: country,
                        rank: Int(row["rank"] as Int64? ?? 0),
                        substanceID: row["substance_id"] as Int64,
                        substanceName: row["substance_name"] as String,
                        category: category,
                        metricSource: row["metric_source"] as String,
                        volume: (row["volume"] as Int64?).map(Int.init),
                    ))
                }
                return out
            }
        } catch {
            Logger.substanceStore.warning("loadCommonMedicationsByCountry failed: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }

    /// Load Schema v7 alias metadata (`exact_match_only`, `country_codes`, `rx_otc_status`).
    /// Probes columns via `PRAGMA table_info(aliases)` so older DBs degrade cleanly.
    nonisolated static func loadAliasSearchMetadata(db queue: DatabaseQueue) -> AliasSearchMetadata {
        do {
            return try queue.read { db in
                let cols = try Set(
                    Row.fetchAll(db, sql: "PRAGMA table_info(aliases)")
                        .compactMap { $0["name"] as String? },
                )
                let hasExact = cols.contains("exact_match_only")
                let hasCountries = cols.contains("country_codes")
                let hasRxOTC = cols.contains("rx_otc_status")
                guard hasExact || hasCountries || hasRxOTC else { return .empty }

                var selectCols = ["alias_normalized"]
                if hasExact { selectCols.append("exact_match_only") }
                if hasCountries { selectCols.append("country_codes") }
                if hasRxOTC { selectCols.append("rx_otc_status") }

                var exactOnly: Set<String> = []
                var countriesByKey: [String: Set<String>] = [:]
                var statusByKey: [String: String] = [:]

                for row in try Row.fetchAll(
                    db,
                    sql: "SELECT \(selectCols.joined(separator: ", ")) FROM aliases WHERE owns_key = 1",
                ) {
                    let key: String = row["alias_normalized"]
                    if hasExact, (row["exact_match_only"] as Int64? ?? 0) != 0 {
                        exactOnly.insert(key)
                    }
                    if hasCountries, let raw = row["country_codes"] as String?, !raw.isEmpty {
                        countriesByKey[key, default: []].formUnion(parseCountryCodes(raw))
                    }
                    if hasRxOTC, let status = row["rx_otc_status"] as String?, !status.isEmpty, statusByKey[key] == nil {
                        statusByKey[key] = status
                    }
                }

                return AliasSearchMetadata(
                    exactMatchOnlyKeys: exactOnly,
                    countryCodesByKey: countriesByKey,
                    rxOTCStatusByKey: statusByKey,
                )
            }
        } catch {
            Logger.substanceStore.warning("loadAliasSearchMetadata failed: \(error.localizedDescription, privacy: .public)")
            return .empty
        }
    }
}
