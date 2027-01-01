import Foundation

// MARK: - Interaction Severity

/// `CaseIterable` so the contrast gate in `ColorContrastTests` covers every
/// severity automatically — a new case must clear its legibility floor rather
/// than silently escaping a hardcoded list.
nonisolated enum InteractionSeverity: Int, Comparable, Codable, CaseIterable {
    case caution = 0
    case unsafe = 1
    case dangerous = 2

    /// The bundled DB stores severity as a lowercase name.
    init?(bundledName: String) {
        switch bundledName.lowercased() {
        case "dangerous": self = .dangerous
        case "unsafe": self = .unsafe
        case "caution": self = .caution
        default: return nil
        }
    }

    static func < (lhs: InteractionSeverity, rhs: InteractionSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var label: LocalizedStringResource {
        switch self {
        case .dangerous: "Dangerous"
        case .unsafe: "Unsafe"
        case .caution: "Caution"
        }
    }
}

// MARK: - Interaction Source

/// Origin of an interaction warning.
///
/// ``pharmacokinetic`` is a different *kind* of claim from ``classRule``, not a
/// second opinion about the same one. A class rule says two mechanisms stack; a
/// PK row says a measured exposure changed, by a named enzyme, in a cited study.
/// They are surfaced together but never merged, and a PK row never sets a
/// severity — see ``PKInteractionFinding``.
enum InteractionSource {
    case pharmacokinetic
}

// MARK: - Pharmacokinetic Interaction Finding

/// A `drug_interactions_pk` row matched against something the person actually
/// logged: one drug measurably changing another's exposure, with the enzyme
/// mechanism and the study behind it.
///
/// **Deliberately carries no ``InteractionSeverity``.** The table has no severity
/// column because its sources assign none, and the app's three-step ladder is a
/// judgment about danger that "AUC increased ~2.6×" does not make. Rendering one
/// here would manufacture the single thing a reader leans on hardest. Views show
/// these as a measurement beside the severity-ranked warnings, never inside them.
struct PKInteractionFinding: Identifiable, Hashable {
    var id: Int64 {
        hit.id
    }
    let hit: SubstanceStore.PKInteractionHit
    /// The two logged substances the row connects, in the names the user sees
    /// (``Substance/displayTitle``): "酒精 + 对乙酰氨基酚".
    let title: String

    var source: InteractionSource {
        .pharmacokinetic
    }
}

// MARK: - Interaction Result

/// The pharmacological mechanism category behind an interaction warning — drives
/// the icon shown beside it so the reader can tell respiratory depression apart
/// from serotonin toxicity at a glance.
nonisolated enum InteractionMechanism {
    case respiratoryDepression
    case serotoninToxicity
    case cardiovascular
    case seizure
    case enzymeMetabolic
    case sedation
    case bleeding
    case renal
    case absorption
    case myopathy
    case efficacyLoss
    case generic

    var iconName: String {
        switch self {
        case .respiratoryDepression: "lungs.fill"
        case .serotoninToxicity: "brain.head.profile"
        case .cardiovascular: "heart.fill"
        case .seizure: "bolt.fill"
        case .enzymeMetabolic: "arrow.triangle.2.circlepath"
        case .sedation: "moon.fill"
        case .bleeding: "drop.fill"
        case .renal: "cross.case.fill"
        case .absorption: "pills.fill"
        case .myopathy: "figure.walk"
        case .efficacyLoss: "arrow.down.circle.fill"
        case .generic: "exclamationmark.triangle"
        }
    }

    var filledIconName: String {
        switch self {
        case .respiratoryDepression: "lungs.fill"
        case .serotoninToxicity: "brain.head.profile.fill"
        case .cardiovascular: "heart.fill"
        case .seizure: "bolt.fill"
        case .enzymeMetabolic: "arrow.triangle.2.circlepath"
        case .sedation: "moon.fill"
        case .bleeding: "drop.fill"
        case .renal: "cross.case.fill"
        case .absorption: "pills.fill"
        case .myopathy: "figure.walk"
        case .efficacyLoss: "arrow.down.circle.fill"
        case .generic: "exclamationmark.triangle.fill"
        }
    }
}

struct InteractionResult: Equatable {
    let severity: InteractionSeverity
    /// The names the pair was checked under; matching and deduplication key on these.
    let substanceA: String
    let substanceB: String
    /// What the user calls each side, for display: the substance's
    /// ``Substance/displayTitle`` (酒精, Paracetamol, a relabel), or for
    /// ``counterpart`` the logged dose's ``DoseTitle``.
    let titleA: String
    let titleB: String
    let description: String

    /// The class pair whose rule produced this warning — the identity a
    /// display surface groups on. Empty when the result was made by hand
    /// (tests, previews) rather than by a rule firing.
    let ruleKey: String

    /// Temporal effect-curve overlap of the two doses, `[0, 1]`. The peak of
    /// the product of both doses' subjective-effect curves over wall-clock
    /// time. `1` when no timestamps were available (the manual picker / report)
    /// — i.e. "unknown, treat as concurrent". A low value means the two effect
    /// curves barely co-occur (kratom in the morning vs a benzo at night).
    let overlapFactor: Double

    /// Combined dose-presence weight, `[0, 1]`. The product of each
    /// participant's presence (≈1 at a meaningful dose, →0 for a clearly
    /// sub-threshold one). `1` when the amounts are unknown.
    let doseFactor: Double

    /// The logged dose `substanceB` stands for when this pair was found
    /// against an active ``DoseEntry``. `nil` for a pair of names — two doses
    /// checked together, an enzyme finding, the explorer's picker.
    let counterpart: InteractionCounterpart?
    /// Explicit mechanism provided by a Schema v7 mechanistic PK/PD rule or pair
    /// override. When `nil`, ``mechanism`` derives the category from ``ruleKey``.
    let explicitMechanism: InteractionMechanism?

    init(
        severity: InteractionSeverity,
        substanceA: String,
        substanceB: String,
        description: String,
        ruleKey: String = "",
        overlapFactor: Double = 1,
        doseFactor: Double = 1,
        counterpart: InteractionCounterpart? = nil,
        explicitMechanism: InteractionMechanism? = nil,
    ) {
        self.severity = severity
        self.substanceA = substanceA
        self.substanceB = substanceB
        titleA = Self.title(for: substanceA)
        titleB = counterpart?.title ?? Self.title(for: substanceB)
        self.description = description
        self.ruleKey = ruleKey
        self.overlapFactor = overlapFactor
        self.doseFactor = doseFactor
        self.counterpart = counterpart
        self.explicitMechanism = explicitMechanism
    }

    private static func title(for name: String) -> String {
        SubstanceLibrary.lookup(name)?.displayTitle ?? name
    }

    /// Relevance-weighted score used to order warnings and, on warn surfaces,
    /// to decide what to hide. Reserves the top of the list — and the red
    /// treatment — for genuinely concurrent, meaningful-dose, dangerous pairs.
    /// With no temporal/dose data both factors are `1`, so this equals the base
    /// severity rank.
    var displayScore: Double {
        (Double(severity.rawValue) + 1) * relevance
    }

    /// `overlapFactor · doseFactor` — how much this pair actually matters here,
    /// independent of its base severity. `1` when nothing is known.
    var relevance: Double {
        overlapFactor * doseFactor
    }

    /// `true` when good data shows the pair is unlikely to matter at these
    /// doses/timing. Demotes the finding one prominence step; the explorer
    /// still lists it.
    var isLowRelevance: Bool {
        relevance < InteractionChecker.lowRelevanceThreshold
    }

    /// The mechanism in the fewest words that still say what happens: the
    /// first sentence, or everything before a spaced em dash in prose from
    /// another source.
    ///
    /// Every curated rule's description is written the same way: the effect as
    /// one short sentence, then the elaboration ("Combined respiratory
    /// depression. The leading cause of overdose death."). Compact surfaces
    /// show the first sentence, which is the part that is not already implied
    /// by a red dot.
    var mechanism: InteractionMechanism {
        if let explicitMechanism { return explicitMechanism }
        if ruleKey.hasPrefix("enzyme:") { return .enzymeMetabolic }
        let key = ruleKey.lowercased()
        if key.contains("opioid"), key.contains("benzo") || key.contains("barbiturate")
            || key.contains("alcohol") || key.contains("ghb") || key.contains("gabapentinoid") {
            return .respiratoryDepression
        }
        if key.contains("maoi") || key.contains("serotonergic") || key.contains("ssri")
            || key.contains("snri") || key.contains("tca") || key.contains("lithium") {
            return .serotoninToxicity
        }
        if key.contains("qtprolonging") || key.contains("pd_qt") {
            return .cardiovascular
        }
        if key.contains("stimulant"), key.contains("stimulant") || key.contains("beta") {
            return .cardiovascular
        }
        if key.contains("antihistamine") || key.contains("orexin")
            || (key.contains("alpha2") && !key.contains("stimulant"))
            || (key.contains("buspirone") && key.contains("alcohol")) {
            return .sedation
        }
        return .generic
    }

    var leadClause: String {
        if let dash = description.range(of: " — ") {
            String(description[description.startIndex ..< dash.lowerBound])
        } else if let stop = description.firstIndex(of: ".") {
            String(description[description.startIndex ..< stop])
        } else {
            description
        }
    }

    /// How loudly this finding has earned the right to arrive.
    ///
    /// Severity says how bad a pairing is. Prominence says whether it may
    /// interrupt. Two stimulants is a real `caution` — combined cardiovascular
    /// strain, worth knowing — but arriving in the same red, at the same size,
    /// at the moment someone logs a coffee is how a person learns to dismiss
    /// the row that says opioid + benzodiazepine. Every surface takes a floor;
    /// what falls below it becomes a count, not a sentence.
    var prominence: InteractionProminence {
        let base: InteractionProminence = switch severity {
        case .dangerous: .blocking
        case .unsafe: .notable
        case .caution: .background
        }
        return isLowRelevance ? base.demoted : base
    }
}

/// The already-logged dose one side of an interaction was found against, in
/// the terms the journal shows it — so a surface that cannot show the journal
/// (the quick-log tray) can still say which dose it means.
struct InteractionCounterpart: Equatable {
    let entryID: UUID
    /// The dose's title as its journal row reads (``DoseTitle``).
    let title: String
    let amount: Double
    let unit: String
    let isUnknownAmount: Bool
    let timestamp: Date

    init(entryID: UUID, title: String, amount: Double, unit: String, isUnknownAmount: Bool, timestamp: Date) {
        self.entryID = entryID
        self.title = title
        self.amount = amount
        self.unit = unit
        self.isUnknownAmount = isUnknownAmount
        self.timestamp = timestamp
    }

    init(_ entry: DoseEntry) {
        self.init(
            entryID: entry.id,
            title: DoseTitle.resolve(for: entry),
            amount: entry.amount,
            unit: entry.unit,
            isUnknownAmount: entry.isUnknownDose,
            timestamp: entry.timestamp,
        )
    }
}

/// Where a finding is allowed to appear. Ordered, so a surface can take a floor.
enum InteractionProminence: Int, Comparable, CaseIterable {
    /// True, and low-stakes here. Belongs in the explorer and in a count.
    case background = 0
    /// Worth reading before continuing.
    case notable = 1
    /// Worth stopping for.
    case blocking = 2

    /// The most findings an all-quiet review shows as rows before folding
    /// them whole (`partitionedForReview()`).
    static let wholeSetFoldThreshold = 3

    var demoted: InteractionProminence {
        InteractionProminence(rawValue: rawValue - 1) ?? .background
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

extension [InteractionResult] {
    /// The findings this surface admits, most prominent first.
    func admitted(_ floor: InteractionProminence) -> [InteractionResult] {
        filter { $0.prominence >= floor }
    }

    /// How many fall below the floor — the number behind "N more".
    func belowFloor(_ floor: InteractionProminence) -> Int {
        count { $0.prominence < floor }
    }

    /// The split between what a review surface shows and what it folds.
    ///
    /// Folding buys nothing when there is almost nothing to fold: one or two
    /// findings fit, whatever they are, and hiding one behind a disclosure that
    /// says "1 more" costs a tap and reads as an error. Past that, the quiet
    /// ones move out of the way so the loud ones are visible. When *all* of them
    /// are quiet, up to ``InteractionProminence/wholeSetFoldThreshold`` still show as rows, since a
    /// disclosure with nothing above it hides the whole section to save three
    /// lines; past that the whole set folds and the count is the summary.
    func partitionedForReview() -> (shown: [InteractionResult], folded: [InteractionResult]) {
        guard count > 2 else { return (self, []) }
        let shown = admitted(.notable)
        let quiet = filter { $0.prominence < .notable }
        if shown.isEmpty, quiet.count <= InteractionProminence.wholeSetFoldThreshold {
            return (self, [])
        }
        return (shown, quiet)
    }
}

// MARK: - Interaction Policy

/// How aggressively the checker gates warnings, set per surface.
enum InteractionPolicy {
    /// Log-time warnings (dose entry, daily-dose batch). Hide a pair when good
    /// data — real effect curves or dose amounts — shows it is confidently
    /// irrelevant (a clearly sub-threshold dose, or two doses whose effect
    /// curves never overlap). Everything uncertain is still shown, ranked by
    /// relevance.
    case warn

    /// The Tools ▸ Interactions explorer. Never hide a matched rule — surface
    /// every possible interaction unconditionally, marking low-relevance ones
    /// via ``InteractionResult/isLowRelevance`` instead of suppressing them.
    case explore
}
