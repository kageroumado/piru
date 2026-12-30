import Foundation

// MARK: - Substance Detail Insights Models

/// Aggregated visual insights for a substance detail screen: branded release Gantt data,
/// food effects, cross-route bioavailability, active-metabolite clearance, directional enzyme
/// hubs, prioritized interaction rows, calibrated receptor targets, and regulatory status.
nonisolated struct SubstanceDetailInsights: Hashable, Sendable {
    let formulations: [FormulationTimelineProfile]
    let foodEffects: [FoodShiftInsight]
    let pkRoutes: [DetailPKRouteInsight]
    let halfLifeMinutes: Double?
    let isNonlinearClearance: Bool
    let activeMetabolites: [DetailMetaboliteInsight]
    let inactiveMetabolites: [DetailMetaboliteInsight]
    let enzymeHubs: [EnzymeBridgeHub]
    let bodyCollisions: [MixCollisionInsight]
    let targets: [UnifiedReceptorTarget]
    let downstreamTargets: [String]
    let offTargets: [DetailOffTargetInsight]
    let regulatorySummary: String?

    static let empty = SubstanceDetailInsights(
        formulations: [],
        foodEffects: [],
        pkRoutes: [],
        halfLifeMinutes: nil,
        isNonlinearClearance: false,
        activeMetabolites: [],
        inactiveMetabolites: [],
        enzymeHubs: [],
        bodyCollisions: [],
        targets: [],
        downstreamTargets: [],
        offTargets: [],
        regulatorySummary: nil,
    )

    /// Generic meal shift for the base substance (not bound to a single extended-release product).
    var genericFoodEffect: FoodShiftInsight? {
        foodEffects.first { $0.product == nil }
    }

    var formattedHalfLife: String? {
        halfLifeMinutes.map(Self.formatDurationMinutes)
    }

    /// Active metabolite whose half-life meaningfully outlasts the parent drug
    /// (≥ 10% longer, e.g. Norfluoxetine 8.6d on Fluoxetine, MDA 9.2h on MDMA, (2R,6R)-HNK 8h on Ketamine).
    var longestActiveMetabolite: DetailMetaboliteInsight? {
        let parent = halfLifeMinutes ?? 0
        return activeMetabolites
            .filter { ($0.halfLifeMinutes ?? 0) >= parent * 1.10 && $0.combinationTrigger == nil }
            .max(by: { ($0.halfLifeMinutes ?? 0) < ($1.halfLifeMinutes ?? 0) })
    }

    /// Approximate full washout (~5 half-lives), driven by whichever stays active longer.
    var effectiveClearanceMinutes: Double? {
        guard let parent = halfLifeMinutes, parent > 0 else { return nil }
        let activeHL = longestActiveMetabolite?.halfLifeMinutes ?? 0
        return max(parent, activeHL) * 5.0
    }

    static func formatDurationMinutes(_ minutes: Double) -> String {
        if minutes >= 10_080 {
            let weeks = minutes / 10_080.0
            if weeks >= 2 {
                return String(localized: "\(Int(weeks.rounded())) wk")
            }
            let text = weeks.formatted(.number.precision(.fractionLength(1)))
            return String(localized: "\(text) wk", comment: "Compact duration in fractional weeks")
        }
        if minutes >= 2880 {
            let days = minutes / 1440.0
            if days >= 10 {
                return String(localized: "\(Int(days.rounded()))d")
            }
            let tenths = (days * 10).rounded() / 10
            if tenths == tenths.rounded() {
                return String(localized: "\(Int(days.rounded()))d")
            }
            let rounded = tenths.formatted(.number.precision(.fractionLength(1)))
            return String(localized: "\(rounded)d", comment: "Compact duration in fractional days")
        }
        if minutes >= 90 {
            let hours = minutes / 60.0
            if hours >= 10 {
                return String(localized: "\(Int(hours.rounded()))h")
            }
            let tenths = (hours * 10).rounded() / 10
            if tenths == tenths.rounded() {
                return String(localized: "\(Int(hours.rounded()))h")
            }
            let rounded = tenths.formatted(.number.precision(.fractionLength(1)))
            return String(localized: "\(rounded)h")
        }
        return String(localized: "\(Int(minutes.rounded()))m")
    }
}

nonisolated struct FormulationTimelineProfile: Identifiable, Hashable, Sendable {
    let name: String
    let normalizedName: String
    let isExtendedRelease: Bool
    let onsetMin: Double
    let onsetMax: Double
    let totalMin: Double
    let totalMax: Double
    let irFraction: Double?
    let strengthsMg: String?
    let measuredCourse: [EffectCourseSample]

    var id: String { name }

    var durationHoursRangeText: String {
        let lo = Int((totalMin / 60.0).rounded())
        let hi = Int((totalMax / 60.0).rounded())
        return lo == hi
            ? String(localized: "\(hi)h")
            : String(localized: "\(String(lo))–\(String(hi))h", comment: "Compact duration range in hours")
    }
}

nonisolated struct EffectCourseSample: Hashable, Sendable {
    let minutes: Double
    let effect: Double
}

nonisolated struct FoodShiftInsight: Identifiable, Hashable, Sendable {
    let product: String?
    let delayMinutes: Double?
    let fastedTmaxMin: Double?
    let fedTmaxMin: Double?
    let cmaxRatio: Double?
    let aucRatio: Double?
    let meal: String?

    var id: String { product ?? "general" }

    var formattedProductName: String? {
        guard let product else { return nil }
        let upperTokens: Set = ["XR", "LA", "XL", "ER", "IR", "SR", "CD", "ODT", "CR", "DR"]
        return product.split(separator: " ").map { word in
            let upper = word.uppercased()
            if upperTokens.contains(upper) { return upper }
            return word.prefix(1).uppercased() + word.dropFirst().lowercased()
        }.joined(separator: " ")
    }
}

nonisolated struct DetailPKRouteInsight: Identifiable, Hashable, Sendable {
    let route: String
    let phenotypeTag: String?
    let bioavailabilityPct: Double?
    let tmaxMinutes: Double?
    let halfLifeMinutes: Double?
    let proteinBindingPct: Double?

    var id: String { "\(route)|\(phenotypeTag ?? "")" }

    var routeEnum: RouteOfAdministration? {
        RouteOfAdministration(rawValue: route.lowercased())
    }
}

nonisolated struct DetailMetaboliteInsight: Identifiable, Hashable, Sendable {
    let name: String
    let enzymes: [String]
    let halfLifeMinutes: Double?
    let potencyVsParentPct: Double?
    let combinationTrigger: String?
    let isActive: Bool

    var id: String { name }
}

/// Reusable enzyme-bridge data model shared by Substance Detail and Interaction Checker.
nonisolated struct EnzymeBridgeHub: Identifiable, Hashable, Sendable {
    enum Direction: String, Hashable, Sendable {
        case clearedBy
        case blocksOthers
        case speedsOthers
    }

    let pathway: String
    let direction: Direction
    let strength: String
    let clearanceSharePct: Double?
    let isProdrugActivation: Bool
    let isSelfInactivating: Bool
    let washoutHours: Double?
    let slowingPeers: [EnzymePeerDrug]
    let speedingPeers: [EnzymePeerDrug]
    let affectedPeers: [EnzymePeerDrug]

    var id: String { "\(pathway)|\(direction.rawValue)" }

    var washoutWeeksOrDays: (value: Int, isWeeks: Bool)? {
        guard let h = washoutHours, h >= 24 else { return nil }
        if h >= 672 {
            return (Int((h / 168.0).rounded()), true)
        }
        return (Int((h / 24.0).rounded()), false)
    }
}

nonisolated struct EnzymePeerDrug: Identifiable, Hashable, Sendable {
    enum CoRisk: String, Hashable, Sendable {
        case serotonin
        case bleeding
        case kidney
        case bluntsRoll
    }

    let name: String
    let isProdrug: Bool
    let isLifestyle: Bool
    let strength: String
    let coRisk: CoRisk?

    var id: String { name }
}

nonisolated enum MixCollisionSeverity: Int, Hashable, Sendable {
    case avoid = 0
    case caution = 1
    case blunts = 2
    case lowRisk = 3

    var sortOrder: Int { rawValue }
}

nonisolated struct MixCollisionInsight: Identifiable, Hashable, Sendable {
    let severity: MixCollisionSeverity
    let title: String
    let reasonTag: String
    let shortNote: String
    let washoutWeeks: Int?
    let exampleDrugs: [String]

    var id: String { "\(severity.rawValue)|\(title)" }
}

nonisolated struct UnifiedReceptorTarget: Identifiable, Hashable, Sendable {
    enum ActionKind: String, Hashable, Sendable {
        case releases
        case blocksReuptake
        case blocks
        case quiets
        case partial
        case activates
        case amplifies
        case modulates
    }

    let name: String
    let plainSystem: String?
    let actionKind: ActionKind
    let bestValueNM: Double?
    let measureKind: String
    let species: String?
    let visualStrength: Double
    let assayCount: Int
    let isPrimaryHeadlineTarget: Bool
    let isNegligible: Bool

    var id: String { name }

    var roleSymbol: String {
        switch actionKind {
        case .releases: "bolt.fill"
        case .blocksReuptake: "arrow.up.circle.fill"
        case .blocks, .quiets: "minus.circle.fill"
        case .activates, .partial, .amplifies: "key.fill"
        case .modulates: "slider.horizontal.3"
        }
    }

    var formattedAffinity: String? {
        guard let nm = bestValueNM, nm > 0 else { return nil }
        if isNegligible {
            return "\(Int((nm / 1000.0).rounded())) µM"
        }
        if nm >= 1000 {
            return "\((nm / 1000.0).formatted(.number.precision(.fractionLength(1)).grouping(.never))) µM"
        }
        if nm >= 10 {
            return "\(Int(nm.rounded())) nM"
        }
        return "\(nm.formatted(.number.precision(.fractionLength(1)))) nM"
    }
}

nonisolated struct DetailOffTargetInsight: Identifiable, Hashable, Sendable {
    let target: String
    let concernLevel: String
    let consequence: String

    var id: String { target }
}
