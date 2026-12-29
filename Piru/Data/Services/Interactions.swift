import Foundation
import Synchronization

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

// MARK: - Drug Class (for interaction matching)

/// `CaseIterable` so the coverage gates enumerate the classes themselves — a new
/// case joins the unruled set, or gets a representative substance, by failing a
/// test rather than by being missed off a hand-written list.
nonisolated enum DrugClass: String, Codable, CaseIterable, Identifiable {
    case opioid
    case benzodiazepine
    /// Barbiturates (phenobarbital, pentobarbital, secobarbital, thiopental, …) and
    /// primidone, which is metabolized to phenobarbital. Separate from
    /// ``benzodiazepine`` because the mechanism differs where it matters most: a
    /// benzodiazepine only *modulates* GABA-A and its depression therefore plateaus,
    /// while a barbiturate opens the chloride channel directly and keeps going. That
    /// missing ceiling is why barbiturate + benzodiazepine is `dangerous` here where
    /// benzodiazepine × benzodiazepine is `unsafe`, and why the therapeutic-to-fatal
    /// margin is narrow enough that these were displaced clinically.
    case barbiturate
    case stimulant
    case psychedelic
    case dissociative
    case empathogen
    case cannabinoid
    case gabapentinoid
    case alcohol
    case ghb
    /// Dual orexin receptor antagonists (suvorexant, lemborexant, daridorexant — the
    /// modern DORA sleep meds). They block OX1R/OX2R rather than enhancing GABA, so they
    /// carry additive next-day sedation / psychomotor / fall risk with other CNS
    /// depressants but — critically — do NOT add brainstem respiratory depression. Hence
    /// only `.caution` rules, never the benzo/opioid respiratory-synergy danger tier.
    case orexinAntagonist
    case antihistamine
    case maoi
    case ssri
    case snri
    case tca
    /// Serotonin-*adding* agents with a genuine additive serotonin-toxicity risk — releasers or
    /// reuptake inhibitors that are NOT therapeutic antidepressant SERT blockers (which blunt
    /// empathogens). Tramadol, meperidine/pethidine, and dextromethorphan: they *stack* serotonergic
    /// load rather than competing it away, so they get danger rules, not the antidepressant blunting
    /// readout.
    case serotonergic
    /// Buspirone (azapirone 5-HT1A partial agonist). Distinct from ``ssri`` (does not inhibit SERT
    /// or blunt empathogens) and from ``serotonergic`` (does not carry the MDMA-dangerous or
    /// stimulant-unsafe rules of serotonin releasers/reuptake inhibitors).
    case buspirone
    case lithium
    case antipsychotic
    /// Centrally-acting alpha-2 adrenergic agonists (clonidine, guanfacine, tizanidine, dexmedetomidine,
    /// lofexidine; the xylazine/medetomidine "tranq" adulterants). Additive sedation/bradycardia/
    /// hypotension; the alpha-2 component is NOT reversed by naloxone.
    case alpha2Agonist
    /// Beta-adrenergic antagonists (propranolol, metoprolol, atenolol, carvedilol, …). The documented
    /// "unopposed alpha" edge is alpha-2-agonist *withdrawal* while beta-blocked, NOT routine
    /// beta-blocker + stimulant (that contraindication is contested dogma — see the evidence run).
    case betaBlocker
    /// PDE5 inhibitors (sildenafil, tadalafil, vardenafil, avanafil). They keep
    /// cGMP from being broken down, so anything that makes more of it through
    /// nitric oxide lowers blood pressure far past what either does alone.
    case pde5Inhibitor
    /// Nitric oxide donors: organic nitrates (nitroglycerin, isosorbide mono- and
    /// dinitrate) and alkyl nitrites (poppers). One class because the PDE5
    /// inhibitor labels contraindicate them as one group, "organic nitrates or
    /// organic nitrites in any form".
    case nitricOxideDonor
    /// Drugs carrying a clinically significant QTc-prolongation trait
    /// (`pd_risk_profiles.trait = 'qt_prolonging'`, grade ≥ 2 — Known or
    /// Possible Risk of Torsades de Pointes). Stacking QT-prolonging drugs
    /// widens QTc additively via `pd_interaction_rules` (`pd_qt_high_pair`,
    /// `pd_qt_moderate_pair`).
    case qtProlonging
    /// Vitamins, minerals, amino acids, herbal preparations. Like ``other`` it
    /// currently appears in **no rule**, so every substance routed here is
    /// interaction-invisible. Kept as its own case rather than folded into
    /// `other` because the rules it is missing are real and specific (5-HTP with
    /// a serotonergic; St John's Wort inducing CYP3A4; grapefruit inhibiting it)
    /// — this is where they go when they are sourced.
    case supplement
    case other

    /// The classes no rule mentions. Everything routed to one of these returns
    /// nothing for every pairing; `InteractionRuleTests` pins the set so a new
    /// class cannot join it unnoticed.
    static let unruled: Set<DrugClass> = [.other, .supplement]

    var id: String {
        rawValue
    }

    /// Classes backed by `interaction_rules` that a user can pick as explicit
    /// interaction-class overrides on a custom substance.
    static var selectableOverrides: [DrugClass] {
        allCases.filter { !unruled.contains($0) && $0 != .qtProlonging }
    }

    var displayName: LocalizedStringResource {
        switch self {
        case .opioid: "Opioid"
        case .benzodiazepine: "Benzodiazepine"
        case .barbiturate: "Barbiturate"
        case .stimulant: "Stimulant"
        case .psychedelic: "Psychedelic"
        case .dissociative: "Dissociative"
        case .empathogen: "Empathogen"
        case .cannabinoid: "Cannabinoid"
        case .gabapentinoid: "Gabapentinoid"
        case .alcohol: "Alcohol"
        case .ghb: "GHB / GBL"
        case .orexinAntagonist: "Orexin Antagonist"
        case .antihistamine: "Antihistamine"
        case .maoi: "MAOI"
        case .ssri: "SSRI"
        case .snri: "SNRI"
        case .tca: "TCA"
        case .serotonergic: "Serotonergic"
        case .buspirone: "Buspirone"
        case .lithium: "Lithium"
        case .antipsychotic: "Antipsychotic"
        case .alpha2Agonist: "Alpha-2 Agonist"
        case .betaBlocker: "Beta-Blocker"
        case .pde5Inhibitor: "PDE5 Inhibitor"
        case .nitricOxideDonor: "Nitrate / Nitrite"
        case .qtProlonging: "QT-Prolonging"
        case .supplement: "Supplement"
        case .other: "Other"
        }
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

// MARK: - Interaction Rule

private struct InteractionRule {
    let classA: DrugClass
    let classB: DrugClass
    let severity: InteractionSeverity
    /// Piru's own localized sentence for the pair where it has one, and the
    /// database row's English note where it does not — see ``InteractionRuleCopy``.
    let description: String

    /// The class pair this rule is written against, order-independent. This is
    /// the rule's identity: two pairs firing the same rule share a cause, which
    /// two pairs merely sharing boilerplate prose do not.
    var key: String {
        InteractionRuleCopy.key(classA, classB)
    }

    /// A hard pharmacological edge whose danger **outlasts the subjective
    /// effect curve** — irreversible MAO inhibition (lethal days after the
    /// felt effects fade), lithium, or a chronic serotonergic at steady state
    /// (an SSRI taken today is effectively present for weeks). These are *not*
    /// gated on effect-curve overlap and are never suppressed on dose; they
    /// keep firing on co-presence within the existing long pharmacological
    /// window. The additive depressant/cardio pile (where the false reds and
    /// the wall-of-red live) is everything else, and gets the full gate.
    var isPersistent: Bool {
        InteractionChecker.persistentClasses.contains(classA)
            || InteractionChecker.persistentClasses.contains(classB)
    }
}

// MARK: - Interaction Checker

/// The drug-interaction engine. Resolves substance pairs into severity-ranked
/// warnings using hand-curated pharmacological class rules and returns the
/// worst-case match per pair.
///
/// ## Source layers
///
/// Every rule comes from the bundled database's `interaction_rules`, populated
/// exclusively from Piru's curated, evidence-adjudicated rules. Which pair
/// interacts and how badly is data; the *sentence* shown for each pair is
/// localized copy and lives in ``InteractionRuleCopy``, keyed by the same class
/// pair.
///
/// ## Severity ordering
///
/// ``InteractionSeverity`` orders `dangerous > unsafe > caution`. Batch
/// deduplication keeps the highest-severity result for each substance pair so
/// users always see the worst-case warning.
///
/// ## Caveats
///
/// ``DrugClass/other`` participates in **zero** rules. Any substance whose
/// category resolves to `.other` (analgesics, cardiovascular, antimicrobials,
/// GI, respiratory, endocrine, immunological, depressants not otherwise
/// classified, etc.) is interaction-invisible: it returns nothing for every
/// pairing. The fix is a row in `substance_interaction_classes` lifting the
/// substance into a real class — that is how barbiturates and methylene blue
/// were recovered.
enum InteractionChecker {
    // MARK: - Public API

    /// Check a prospective substance against a list of active dose entries.
    ///
    /// On the ``InteractionPolicy/warn`` surfaces this reads the same effect
    /// curves the timeline draws: a pair only warns where the two doses'
    /// effects genuinely co-occur and both are at a meaningful dose. A pair the
    /// data confidently shows to be irrelevant — non-concurrent, or with a
    /// clearly sub-threshold participant — is dropped, not reddened. Hard
    /// pharmacological edges (MAOI, lithium, chronic serotonergics) bypass the
    /// effect-overlap gate; see ``InteractionRule/isPersistent``.
    ///
    /// On ``InteractionPolicy/explore`` nothing is hidden — every matched rule
    /// is returned, ranked by relevance.
    ///
    /// `time` is when the prospective dose is taken: a dose filed in the past
    /// is gated against the curves that were running then.
    /// Direct mechanistic v7 clinical DDI evaluation for a substance pair (by canonical
    /// name or alias). Mirrors `pair_interaction_overrides` → `enzyme_transporter_roles`
    /// → `pd_risk_profiles` ⋈ `pd_interaction_rules`.
    static func evaluateClinicalPair(
        _ nameA: String,
        _ nameB: String,
        store: SubstanceStore = .shared,
    ) -> MechanisticDDIEvaluator.Outcome {
        guard let sidA = store.substanceID(forNameOrAlias: nameA),
              let sidB = store.substanceID(forNameOrAlias: nameB),
              sidA != sidB else { return .none }
        return MechanisticDDIEvaluator.evaluate(
            substanceIDA: sidA,
            nameA: nameA,
            substanceIDB: sidB,
            nameB: nameB,
            tables: store.mechanisticDDITables(),
        )
    }

    /// A prospective dose about to be logged, carrying its staged quantity when
    /// known so dose-sensitive rules can distinguish a light dose from a heavy
    /// one instead of treating every staged substance as unknown.
    struct ProspectiveDose: Equatable, Sendable {
        let substanceName: String
        let amount: Double?
        let unit: String?
        let route: RouteOfAdministration?

        init(
            substanceName: String,
            amount: Double? = nil,
            unit: String? = nil,
            route: RouteOfAdministration? = nil,
        ) {
            self.substanceName = substanceName
            self.amount = amount.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            self.unit = unit
            self.route = route
        }
    }

    static func check(
        _ substanceName: String,
        against activeEntries: [DoseEntry],
        policy: InteractionPolicy = .warn,
        at time: Date = .now,
    ) -> [InteractionResult] {
        check(dose: ProspectiveDose(substanceName: substanceName), against: activeEntries, policy: policy, at: time)
    }

    static func check(
        dose prospectiveDose: ProspectiveDose,
        against activeEntries: [DoseEntry],
        policy: InteractionPolicy = .warn,
        at time: Date = .now,
    ) -> [InteractionResult] {
        check(dose: prospectiveDose, against: ActiveSet(activeEntries, policy: policy), policy: policy, at: time)
    }

    /// The active entries a check runs against, with what every pairing reads from them built once:
    /// a batch checks each of its doses against the same set.
    private struct ActiveSet {
        let entries: [DoseEntry]
        /// Each entry's effect track, on warn surfaces only; empty otherwise.
        let tracks: [EffectTrack?]
        let lowercasedNames: [String]
        let substanceIDs: [Int64?]
        /// Lowercased substance name → the indices of its entries, ascending.
        let indicesByName: [String: [Int]]

        init(_ entries: [DoseEntry], policy: InteractionPolicy) {
            let store = SubstanceStore.shared
            self.entries = entries
            tracks = policy == .warn ? entries.map { InteractionChecker.track(for: $0) } : []
            lowercasedNames = entries.map { $0.substance.lowercased() }
            substanceIDs = entries.map { store.substanceID(forNameOrAlias: $0.substance) }
            var indices: [String: [Int]] = [:]
            for (index, name) in lowercasedNames.enumerated() {
                indices[name, default: []].append(index)
            }
            indicesByName = indices
        }

        /// The entries of one substance and their tracks, in log order, skipping those with no track.
        func tracked(_ lowercasedName: String) -> [(entry: DoseEntry, track: EffectTrack)] {
            guard !tracks.isEmpty else { return [] }
            return (indicesByName[lowercasedName] ?? []).compactMap { index in
                tracks[index].map { (entries[index], $0) }
            }
        }
    }

    private static func check(
        dose prospectiveDose: ProspectiveDose,
        against active: ActiveSet,
        policy: InteractionPolicy,
        at time: Date,
    ) -> [InteractionResult] {
        let activeEntries = active.entries
        let substanceName = prospectiveDose.substanceName
        let substanceLower = substanceName.lowercased()
        let store = SubstanceStore.shared
        let newClasses = drugClasses(for: substanceName)
        let subjectID = store.substanceID(forNameOrAlias: substanceName)
        guard !newClasses.isEmpty || subjectID != nil else { return [] }

        // The prospective dose's effect track (it starts at `time`). Only built
        // for temporal/dose gating on warn surfaces; nil when the substance has
        // no curve data, in which case the gate degrades to "unknown".
        let prospective = policy == .warn ? prospectiveTrack(for: prospectiveDose, at: time) : nil
        let v7Tables = store.mechanisticDDITables()

        var byPair: [String: InteractionResult] = [:]
        var suppressedPairs: Set<String> = []
        var overriddenPairs: Set<String> = []
        var v7PKPairs: Set<String> = []

        for (index, entry) in activeEntries.enumerated() {
            guard active.lowercasedNames[index] != substanceLower else { continue }
            let key = pairKey(substanceName, entry.substance)
            let activeTrack = policy == .warn ? active.tracks[index] : nil

            // Layer 0: explicit pair overrides (including clinical `suppress`) and
            // Schema v7 mechanistic PK/PD lookup.
            var layered: MechanisticDDIEvaluator.LayeredOutcome?
            if let sidA = subjectID,
               let sidB = active.substanceIDs[index],
               sidA != sidB {
                let outcome = MechanisticDDIEvaluator.evaluateLayered(
                    substanceIDA: sidA,
                    nameA: substanceName,
                    substanceIDB: sidB,
                    nameB: entry.substance,
                    tables: v7Tables,
                )
                if outcome.suppressed {
                    suppressedPairs.insert(key)
                    byPair.removeValue(forKey: key)
                    byPair.removeValue(forKey: pkSlot(key))
                    continue
                }
                if let ov = outcome.overrideFinding {
                    var overlapFactor = 1.0
                    var doseFactor = 1.0
                    var gatedOut = false
                    if policy == .warn {
                        let gate = gatePair(prospective: prospective, active: activeTrack, persistent: ov.isPersistent)
                        gatedOut = gate.suppress
                        overlapFactor = gate.overlapFactor
                        doseFactor = gate.doseFactor
                    }
                    overriddenPairs.insert(key)
                    if !gatedOut {
                        byPair[key] = InteractionResult(
                            severity: ov.severity,
                            substanceA: substanceName,
                            substanceB: entry.substance,
                            description: ov.description,
                            ruleKey: ov.ruleKey,
                            overlapFactor: overlapFactor,
                            doseFactor: doseFactor,
                            counterpart: InteractionCounterpart(entry),
                            explicitMechanism: ov.mechanism,
                        )
                    }
                    continue
                }
                layered = outcome
            }

            // Layer 1: Piru's curated localized class rules take precedence over
            // generic v7 PD rules so hand-adjudicated nuances (MDMA + SSRI blunting,
            // PDE5 + nitrate localized copy) stay intact; v7 PD fills every medical
            // pair that class rules leave unruled.
            var hasClassRule = false
            if let rule = worstRule(newClasses, drugClasses(for: entry.substance)) {
                hasClassRule = true
                let stackedTrack = stackedZeroOrderTrack(
                    active.tracked(active.lowercasedNames[index]),
                    at: time,
                )
                let evalActiveTrack = stackedTrack ?? activeTrack
                var overlapFactor = 1.0
                var doseFactor = 1.0
                var gatedOut = false
                if policy == .warn {
                    let gate = gatePair(prospective: prospective, active: evalActiveTrack, persistent: rule.isPersistent)
                    gatedOut = gate.suppress
                    overlapFactor = gate.overlapFactor
                    doseFactor = gate.doseFactor
                }
                if !gatedOut {
                    let activeStacked = stackedActiveMagnitude(
                        active.tracked(active.lowercasedNames[index]),
                        fallbackTrack: evalActiveTrack,
                        overlapping: prospective,
                    )
                    let resolved: (severity: InteractionSeverity, description: String) = if policy == .warn {
                        doseEscalatedRule(
                            rule,
                            prospectiveMag: prospective?.effectiveMagnitude,
                            prospectiveKnown: prospective?.amountKnown ?? false,
                            activeMag: activeStacked.magnitude,
                            activeKnown: activeStacked.amountKnown,
                            overlapFactor: overlapFactor,
                        )
                    } else {
                        (rule.severity, rule.description)
                    }
                    let result = InteractionResult(
                        severity: resolved.severity,
                        substanceA: substanceName,
                        substanceB: entry.substance,
                        description: resolved.description,
                        ruleKey: rule.key,
                        overlapFactor: overlapFactor,
                        doseFactor: doseFactor,
                        counterpart: InteractionCounterpart(entry),
                    )
                    merge(result, into: &byPair)
                }
            }
            if let pd = layered?.bestPDFinding, !hasClassRule || pd.ruleKey.hasPrefix("pd:pd_qt_") {
                var overlapFactor = 1.0
                var doseFactor = 1.0
                var gatedOut = false
                if policy == .warn {
                    let gate = gatePair(prospective: prospective, active: activeTrack, persistent: pd.isPersistent)
                    gatedOut = gate.suppress
                    overlapFactor = gate.overlapFactor
                    doseFactor = gate.doseFactor
                }
                if !gatedOut {
                    merge(InteractionResult(
                        severity: pd.severity,
                        substanceA: substanceName,
                        substanceB: entry.substance,
                        description: pd.description,
                        ruleKey: pd.ruleKey,
                        overlapFactor: overlapFactor,
                        doseFactor: doseFactor,
                        counterpart: InteractionCounterpart(entry),
                        explicitMechanism: pd.mechanism,
                    ), into: &byPair)
                }
            }

            // Layer 2a: Schema v7 mechanistic PK (FDA ICH M12 enzyme/transporter tiers).
            // Stored in its own `"pk:"` slot when a curated class rule already exists so
            // pharmacokinetic induction/inhibition never erases a distinct PD class rule.
            if let pk = layered?.bestPKFinding {
                var overlapFactor = 1.0
                var doseFactor = 1.0
                var gatedOut = false
                if policy == .warn {
                    let gate = gatePair(prospective: prospective, active: activeTrack, persistent: pk.isPersistent)
                    gatedOut = gate.suppress
                    overlapFactor = gate.overlapFactor
                    doseFactor = gate.doseFactor
                }
                if !gatedOut {
                    v7PKPairs.insert(key)
                    let pkResult = InteractionResult(
                        severity: pk.severity,
                        substanceA: substanceName,
                        substanceB: entry.substance,
                        description: pk.description,
                        ruleKey: pk.ruleKey,
                        overlapFactor: overlapFactor,
                        doseFactor: doseFactor,
                        counterpart: InteractionCounterpart(entry),
                        explicitMechanism: pk.mechanism,
                    )
                    if hasClassRule {
                        byPair[pkSlot(key)] = pkResult
                    } else {
                        merge(pkResult, into: &byPair)
                    }
                }
            }
        }

        // Layer 2b: legacy enzyme interactions for this substance against active entries.
        let allNames = [substanceName] + activeEntries.map(\.substance)
        let enzymeEffects = MetabolicModulation.checkerEffects(among: allNames)
        for effect in enzymeEffects {
            let key = pairKey(effect.modulatorName, effect.substrate)
            if suppressedPairs.contains(key) || overriddenPairs.contains(key) || v7PKPairs.contains(key) { continue }
            // The enzyme interaction replaces a class rule of equal or lower
            // severity — but never a `dangerous` one: the enzyme result is
            // capped at `unsafe`, and MDMA + tramadol's serotonergic pairing
            // must not arrive downgraded because the pair also shares CYP2D6.
            if let classRule = byPair[key], classRule.severity < .dangerous {
                byPair.removeValue(forKey: key)
            }
            byPair["enzyme:" + key] = InteractionResult(
                severity: .unsafe,
                substanceA: effect.modulatorName,
                substanceB: effect.substrate,
                description: effect.userNote,
                ruleKey: "enzyme:\(effect.modulatorID)|\(effect.enzyme.rawValue)",
            )
        }

        return byPair.values.sorted { $0.displayScore > $1.displayScore }
    }

    /// Check all substances in a batch against each other and against active entries.
    ///
    /// Returns a **unified** ranked list: drug-specific enzyme and mechanistic v7
    /// interactions alongside class-pair rules, with clinical `suppress` overrides
    /// silencing false-positive alerts across every layer.
    static func checkBatch(
        _ substances: [String],
        against activeEntries: [DoseEntry],
        policy: InteractionPolicy = .warn,
        at time: Date = .now,
    ) -> [InteractionResult] {
        checkBatch(doses: substances.map { ProspectiveDose(substanceName: $0) }, against: activeEntries, policy: policy, at: time)
    }

    static func checkBatch(
        doses: [ProspectiveDose],
        against activeEntries: [DoseEntry],
        policy: InteractionPolicy = .warn,
        at time: Date = .now,
    ) -> [InteractionResult] {
        let store = SubstanceStore.shared
        let v7Tables = store.mechanisticDDITables()
        var byPair: [String: InteractionResult] = [:]
        var suppressedPairs: Set<String> = []
        var overriddenPairs: Set<String> = []
        var v7PKPairs: Set<String> = []

        // Each substance (logged at `time`) against the already-active entries.
        if !activeEntries.isEmpty {
            let active = ActiveSet(activeEntries, policy: policy)
            for dose in doses {
                let substance = dose.substanceName
                for result in check(dose: dose, against: active, policy: policy, at: time) {
                    let key = result.ruleKey.hasPrefix("pk:")
                        ? pkSlot(pairKey(result.substanceA, result.substanceB))
                        : result.ruleKey.hasPrefix("enzyme:")
                        ? "enzyme:" + pairKey(result.substanceA, result.substanceB)
                        : pairKey(result.substanceA, result.substanceB)
                    if let existing = byPair[key], existing.displayScore >= result.displayScore { continue }
                    byPair[key] = result
                    if result.ruleKey.hasPrefix("pk:") {
                        v7PKPairs.insert(pairKey(result.substanceA, result.substanceB))
                    } else if result.ruleKey.hasPrefix("override:") {
                        overriddenPairs.insert(pairKey(result.substanceA, result.substanceB))
                    }
                }
                if let sidA = store.substanceID(forNameOrAlias: substance) {
                    for (entry, sidB) in zip(activeEntries, active.substanceIDs) {
                        if let sidB,
                           sidA != sidB,
                           MechanisticDDIEvaluator.evaluate(
                               substanceIDA: sidA, nameA: substance,
                               substanceIDB: sidB, nameB: entry.substance,
                               tables: v7Tables,
                           ).isSuppressed {
                            suppressedPairs.insert(pairKey(substance, entry.substance))
                        }
                    }
                }
            }
        }

        // Within the batch the substances are co-administered at `time`.
        // When staged amounts are known, warn-mode gating suppresses trivial
        // doses and escalates heavy alcohol+benzo combinations.
        let batchTracks = policy == .warn ? doses.map { prospectiveTrack(for: $0, at: time) } : []
        for i in 0 ..< doses.count {
            for j in (i + 1) ..< doses.count {
                let nameA = doses[i].substanceName
                let nameB = doses[j].substanceName
                guard nameA.lowercased() != nameB.lowercased() else { continue }
                let key = pairKey(nameA, nameB)
                let trackA = policy == .warn ? batchTracks[i] : nil
                let trackB = policy == .warn ? batchTracks[j] : nil

                var layered: MechanisticDDIEvaluator.LayeredOutcome?
                if let sidA = store.substanceID(forNameOrAlias: nameA),
                   let sidB = store.substanceID(forNameOrAlias: nameB),
                   sidA != sidB {
                    let outcome = MechanisticDDIEvaluator.evaluateLayered(
                        substanceIDA: sidA, nameA: nameA,
                        substanceIDB: sidB, nameB: nameB,
                        tables: v7Tables,
                    )
                    if outcome.suppressed {
                        suppressedPairs.insert(key)
                        byPair.removeValue(forKey: key)
                        byPair.removeValue(forKey: pkSlot(key))
                        continue
                    }
                    if let ov = outcome.overrideFinding {
                        var doseFactor = 1.0
                        var gatedOut = false
                        if policy == .warn {
                            let gate = gatePair(prospective: trackA, active: trackB, persistent: ov.isPersistent, concurrent: true)
                            gatedOut = gate.suppress
                            doseFactor = gate.doseFactor
                        }
                        overriddenPairs.insert(key)
                        if !gatedOut {
                            byPair[key] = InteractionResult(
                                severity: ov.severity,
                                substanceA: nameA,
                                substanceB: nameB,
                                description: ov.description,
                                ruleKey: ov.ruleKey,
                                overlapFactor: 1.0,
                                doseFactor: doseFactor,
                                explicitMechanism: ov.mechanism,
                            )
                        }
                        continue
                    }
                    layered = outcome
                }

                var hasClassRule = false
                if let rule = worstRule(drugClasses(for: nameA), drugClasses(for: nameB)) {
                    hasClassRule = true
                    var doseFactor = 1.0
                    var gatedOut = false
                    if policy == .warn {
                        let gate = gatePair(prospective: trackA, active: trackB, persistent: rule.isPersistent, concurrent: true)
                        gatedOut = gate.suppress
                        doseFactor = gate.doseFactor
                    }
                    if !gatedOut {
                        let resolved: (severity: InteractionSeverity, description: String) = if policy == .warn {
                            doseEscalatedRule(
                                rule,
                                prospectiveMag: trackA?.effectiveMagnitude,
                                prospectiveKnown: trackA?.amountKnown ?? false,
                                activeMag: trackB?.effectiveMagnitude,
                                activeKnown: trackB?.amountKnown ?? false,
                                overlapFactor: 1.0,
                            )
                        } else {
                            (rule.severity, rule.description)
                        }
                        merge(InteractionResult(
                            severity: resolved.severity,
                            substanceA: nameA,
                            substanceB: nameB,
                            description: resolved.description,
                            ruleKey: rule.key,
                            overlapFactor: 1.0,
                            doseFactor: doseFactor,
                        ), into: &byPair)
                    }
                }
                if let pd = layered?.bestPDFinding, !hasClassRule || pd.ruleKey.hasPrefix("pd:pd_qt_") {
                    var doseFactor = 1.0
                    var gatedOut = false
                    if policy == .warn {
                        let gate = gatePair(prospective: trackA, active: trackB, persistent: pd.isPersistent, concurrent: true)
                        gatedOut = gate.suppress
                        doseFactor = gate.doseFactor
                    }
                    if !gatedOut {
                        merge(InteractionResult(
                            severity: pd.severity,
                            substanceA: nameA,
                            substanceB: nameB,
                            description: pd.description,
                            ruleKey: pd.ruleKey,
                            overlapFactor: 1.0,
                            doseFactor: doseFactor,
                            explicitMechanism: pd.mechanism,
                        ), into: &byPair)
                    }
                }

                if let pk = layered?.bestPKFinding {
                    var doseFactor = 1.0
                    var gatedOut = false
                    if policy == .warn {
                        let gate = gatePair(prospective: trackA, active: trackB, persistent: pk.isPersistent, concurrent: true)
                        gatedOut = gate.suppress
                        doseFactor = gate.doseFactor
                    }
                    if !gatedOut {
                        v7PKPairs.insert(key)
                        let pkResult = InteractionResult(
                            severity: pk.severity,
                            substanceA: nameA,
                            substanceB: nameB,
                            description: pk.description,
                            ruleKey: pk.ruleKey,
                            overlapFactor: 1.0,
                            doseFactor: doseFactor,
                            explicitMechanism: pk.mechanism,
                        )
                        if hasClassRule {
                            byPair[pkSlot(key)] = pkResult
                        } else {
                            merge(pkResult, into: &byPair)
                        }
                    }
                }
            }
        }

        // Layer 2b: legacy enzyme interactions (curated modulators + tag-derived).
        let allSubstances = doses.map(\.substanceName) + activeEntries.map(\.substance)
        let enzymeEffects = MetabolicModulation.checkerEffects(among: allSubstances)
        for effect in enzymeEffects {
            let key = pairKey(effect.modulatorName, effect.substrate)
            if suppressedPairs.contains(key) || overriddenPairs.contains(key) || v7PKPairs.contains(key) { continue }
            if let classRule = byPair[key], classRule.severity < .dangerous {
                byPair.removeValue(forKey: key)
            }
            byPair["enzyme:" + key] = InteractionResult(
                severity: .unsafe,
                substanceA: effect.modulatorName,
                substanceB: effect.substrate,
                description: effect.userNote,
                ruleKey: "enzyme:\(effect.modulatorID)|\(effect.enzyme.rawValue)",
            )
        }

        return byPair.values.sorted { $0.displayScore > $1.displayScore }
    }

    /// The highest-severity rule across every class-pair combination of two
    /// substances, or `nil` if none interact.
    private static func worstRule(_ classesA: [DrugClass], _ classesB: [DrugClass]) -> InteractionRule? {
        var best: InteractionRule?
        for a in classesA {
            for b in classesB {
                if let rule = findRule(a, b), best.map({ rule.severity > $0.severity }) ?? true {
                    best = rule
                }
            }
        }
        return best
    }

    /// Keep the highest-scoring result per substance pair.
    private static func merge(_ result: InteractionResult, into byPair: inout [String: InteractionResult]) {
        let key = pairKey(result.substanceA, result.substanceB)
        if let existing = byPair[key], existing.displayScore >= result.displayScore { return }
        byPair[key] = result
    }

    private static func pairKey(_ a: String, _ b: String) -> String {
        [a.lowercased(), b.lowercased()].sorted().joined(separator: "|")
    }

    /// Where a pair's pharmacokinetic finding is kept beside its class rule.
    private static func pkSlot(_ pairKey: String) -> String {
        "pk:\(pairKey)"
    }

    // MARK: - Pharmacokinetic Interactions

    /// The `drug_interactions_pk` rows that name something in `activeEntries`.
    ///
    /// Read in both directions: a row lives on one substance's record and names
    /// the other in free text, and which side got the row is an artifact of which
    /// paper was read, not of which drug is affected. Ketamine's record carries
    /// "clarithromycin"; clarithromycin's record carries nothing.
    ///
    /// Matching resolves each counterpart name through ``SubstanceLibrary`` and
    /// compares canonical names, so an alias on either side still connects. About
    /// a third of the table names a real drug this way; the rest names a *class*
    /// ("CYP3A4 inhibitors", "MAOIs") and matches nothing here by design — an
    /// unresolved name is skipped rather than string-matched, because "SSRIs"
    /// substring-matching a logged SSRI would be the checker inferring a claim the
    /// row does not make. Those rows still render in full on the substance's own
    /// Metabolism Interactions card, which is where a class-named row belongs.
    static func pharmacokineticInteractions(
        _ substanceName: String,
        against activeEntries: [DoseEntry],
    ) -> [PKInteractionFinding] {
        let logged = Dictionary(
            activeEntries.compactMap { entry -> (String, String)? in
                guard let canonical = canonicalName(for: entry.substance) else { return nil }
                return (canonical, entry.substance)
            },
            uniquingKeysWith: { first, _ in first },
        )
        guard !logged.isEmpty, let subject = canonicalName(for: substanceName) else { return [] }

        var findings: [PKInteractionFinding] = []
        var seen: Set<Int64> = []

        func collect(rowsFor owner: String, matching candidates: [String: String]) {
            for hit in SubstanceStore.shared.pkInteractions(forSubstanceName: owner) {
                guard !seen.contains(hit.id) else { continue }
                for name in hit.counterpartNames {
                    guard let resolved = canonicalName(for: name), let loggedName = candidates[resolved] else { continue }
                    seen.insert(hit.id)
                    findings.append(PKInteractionFinding(hit: hit, title: "\(title(for: owner)) + \(title(for: loggedName))"))
                    break
                }
            }
        }

        // The prospective substance's own rows, against everything logged…
        collect(rowsFor: substanceName, matching: logged)
        // …then each logged substance's rows, against the prospective one.
        for entry in activeEntries where entry.substance.lowercased() != substanceName.lowercased() {
            collect(rowsFor: entry.substance, matching: [subject: substanceName])
        }
        return findings
    }

    private static func title(for name: String) -> String {
        SubstanceLibrary.lookup(name)?.displayTitle ?? name
    }

    /// A name resolved to the catalog's canonical spelling, lowercased for
    /// comparison. Nil when the catalog does not carry it — which is the signal to
    /// skip, never to fall back to raw string comparison.
    private static func canonicalName(for name: String) -> String? {
        SubstanceLibrary.lookup(name)?.name.lowercased()
    }

    // MARK: - Drug Class Mapping

    /// Memoized drug-class lookups, keyed by the lowercased typed name. Filled on
    /// first lookup via ``SubstanceLibrary``, which applies the user's relabels and
    /// custom substances and resolves the category by source priority, so
    /// ``CustomSubstanceStore`` clears it on every reload and ``SubstanceStore``
    /// on every change of source order, through ``invalidateClassCache()``.
    /// A `Mutex` owns the dictionary, so it can only be touched
    /// inside `withLock` — safe from the parallel contexts this `nonisolated`
    /// static is called from (notably Swift Testing's concurrent tasks, where an
    /// unsynchronized static `Dictionary` mutation crashes with a spurious
    /// "index out of range").
    private static let drugClassCache = Mutex<[String: [DrugClass]]>([:])

    /// Drop every memoized class. Called whenever the custom-substance overlay
    /// changes, since a relabel or custom entry can change what a name resolves to,
    /// and whenever the source order does, since it can change the category a
    /// class falls back to.
    static func invalidateClassCache() {
        drugClassCache.withLock { $0.removeAll() }
    }

    /// Get drug classes for a substance name. Falls back to a `SubstanceLibrary`
    /// lookup (canonical name or alias) when no override names it; the result is
    /// memoized for subsequent calls. Misses are deliberately NOT memoized: a
    /// transient lookup failure (store not yet warm, or a startup race) must not
    /// permanently poison a substance's interactions.
    static func drugClasses(for substanceName: String) -> [DrugClass] {
        let lower = substanceName.lowercased()
        if let cached = drugClassCache.withLock({ $0[lower] }) {
            return cached
        }

        let store = SubstanceStore.shared
        // User-authored interaction-class overrides take precedence over both
        // catalog overrides and the category fallback, so a custom compound
        // filed under Other or Supplement can still fire real class rules.
        let customStore = CustomSubstanceStore.shared
        if let custom = customStore.first(whereName: substanceName)
            ?? customStore.first(whereDisplayName: substanceName),
           !custom.interactionClasses.isEmpty {
            let resolved = appendingQTProlonging(to: custom.interactionClasses, substanceName: custom.name, store: store)
            drugClassCache.withLock { $0[lower] = resolved }
            return resolved
        }

        let overrides = store.interactionClasses()
        let base: [DrugClass]
        let canonical: String
        if let override = overrides[lower] {
            base = override
            canonical = substanceName
        } else if let substance = SubstanceLibrary.lookup(substanceName) {
            // Re-check under the canonical name. The overrides already cover every
            // catalog alias, but `SubstanceLibrary` also resolves a user's own
            // relabel — someone who renames Alprazolam to "my anxiety pill" would
            // otherwise fall through to the category.
            base = overrides[substance.name.lowercased()]
                ?? [categoryToDrugClass(substance.category)]
            canonical = substance.name
        } else {
            return []
        }

        let resolved = appendingQTProlonging(to: base, substanceName: canonical, store: store)
        drugClassCache.withLock { $0[lower] = resolved }
        return resolved
    }

    private static func appendingQTProlonging(
        to base: [DrugClass],
        substanceName: String,
        store: SubstanceStore,
    ) -> [DrugClass] {
        guard !base.contains(.qtProlonging),
              store.qtProlongingGrade(forNameOrAlias: substanceName) >= 2 else { return base }
        if base == [.other] {
            return [.qtProlonging]
        }
        return base + [.qtProlonging]
    }

    /// The interaction class a substance's category falls back to.
    ///
    /// `.other` is the default for a category `category_interaction_classes`
    /// does not name, and it participates in no rule — so an unmapped category
    /// makes every substance under it interaction-invisible. That default is in
    /// code because it is what "unmapped" *means*, not a judgment someone made.
    private static func categoryToDrugClass(_ category: SubstanceCategory) -> DrugClass {
        SubstanceStore.shared.categoryInteractionClasses()[category.rawValue] ?? .other
    }

    // MARK: - Interaction Rules

    /// Whether any rule mentions `drugClass`. A class no rule mentions makes
    /// every substance routed to it interaction-invisible.
    static func hasAnyRule(_ drugClass: DrugClass) -> Bool {
        if drugClass == .qtProlonging {
            return SubstanceStore.shared.mechanisticDDITables().pdRules.contains {
                $0.traitA == "qt_prolonging" || $0.traitB == "qt_prolonging"
            }
        }
        return ruleLookup.values.contains { $0.classA == drugClass || $0.classB == drugClass }
    }

    /// Class pairs the database declares more than once. `UNIQUE (class_a,
    /// class_b)` is on the **ordered** tuple, so the same pair written
    /// back-to-front by two ingesters satisfies it and then silently decides by
    /// row order here — harmless while both say the same thing, invisible when
    /// they stop.
    static var duplicateRuleKeys: [String] {
        var seen: Set<String> = []
        var duplicates: [String] = []
        for bundled in SubstanceStore.shared.classInteractionRules() {
            guard let classA = DrugClass(rawValue: bundled.classA),
                  let classB = DrugClass(rawValue: bundled.classB) else { continue }
            let key = InteractionRuleCopy.key(classA, classB)
            if !seen.insert(key).inserted { duplicates.append(key) }
        }
        return duplicates
    }

    private static let ruleLookupCache = Mutex<[String: InteractionRule]?>(nil)

    /// Drop the rule table, whose sentences are localized, after a language switch.
    static func invalidateRuleCopy() {
        ruleLookupCache.withLock { $0 = nil }
    }

    /// Every `interaction_rules` row, keyed by its sorted class pair for O(1)
    /// lookup. Renders the localized sentence from ``InteractionRuleCopy``,
    /// falling back to the database row's English note if a rule lacks copy.
    ///
    /// Never memoize an empty result. Every rule the app has comes from one
    /// read, so caching a failed one would leave the process with no
    /// interaction warnings at all, and nothing on screen would say so.
    private static var ruleLookup: [String: InteractionRule] {
        if let cached = ruleLookupCache.withLock({ $0 }) { return cached }
        var dict: [String: InteractionRule] = [:]
        for bundled in SubstanceStore.shared.classInteractionRules() {
            guard let classA = DrugClass(rawValue: bundled.classA),
                  let classB = DrugClass(rawValue: bundled.classB),
                  let severity = InteractionSeverity(bundledName: bundled.severity)
            else { continue }
            let copy = InteractionRuleCopy.note(classA, classB)
            dict[InteractionRuleCopy.key(classA, classB)] = InteractionRule(
                classA: classA,
                classB: classB,
                severity: severity,
                description: copy.map { String(localized: $0) } ?? bundled.note,
            )
        }
        let loaded = dict
        if !loaded.isEmpty { ruleLookupCache.withLock { $0 = loaded } }
        return loaded
    }

    private static func findRule(_ a: DrugClass, _ b: DrugClass) -> InteractionRule? {
        ruleLookup[InteractionRuleCopy.key(a, b)]
    }

    // MARK: - Relevance Gating

    /// Drug classes whose interactions outlast the subjective effect curve, so
    /// they bypass the effect-overlap gate and are never suppressed on dose.
    /// See ``InteractionRule/isPersistent``. A PDE5 inhibitor is here so a nitrate
    /// warns for as long as its dose counts as active, whatever the felt effect
    /// and the dose. How long that is comes from ``activeEntries(from:at:)`` and
    /// the substance's duration, which ends before the labels' window (no safe
    /// interval set after sildenafil, 48 hours after tadalafil).
    static let persistentClasses: Set<DrugClass> = [.maoi, .lithium, .ssri, .snri, .tca, .pde5Inhibitor, .buspirone, .qtProlonging]

    /// Below this relevance (`overlap · dose`) the explorer marks a pair as
    /// low-likelihood; warn surfaces suppress earlier, on the confident-low
    /// signals in ``gatePair(prospective:active:persistent:)``.
    static let lowRelevanceThreshold = 0.25

    /// Effect-overlap peak below which two doses are treated as not concurrent.
    private static let overlapSuppressThreshold = 0.05

    /// Dose magnitude (`amount / heavy`) at or below which a participant is
    /// treated as confidently sub-threshold — its presence in the pair is
    /// negligible, so the *interaction* (not the drug itself) is irrelevant.
    ///
    /// This equals ``ActiveSubstanceState/minimumIntensity``, the floor
    /// `computeDoseMagnitude` clamps to: a substance *with* dose-range data
    /// whose magnitude bottoms out here is ≤5 % of a heavy dose. Substances
    /// with no dose data resolve to ``ActiveSubstanceState/unknownIntensity``
    /// (0.60) instead, so they are never mistaken for trivial: suppression
    /// needs good data.
    private static let trivialMagnitude = ActiveSubstanceState.minimumIntensity

    /// Magnitude window over which dose presence ramps `0 → 1` (smoothstep). At
    /// or above ``presenceFull`` a dose counts fully; below ``presenceLow`` it
    /// barely registers.
    private static let presenceLow = 0.04
    private static let presenceFull = 0.25

    /// Dose-magnitude thresholds for escalating `alcohol + benzodiazepine`
    /// from its base `.unsafe` (sedation/blackout) tier to `.dangerous`
    /// (respiratory depression / aspiration risk) when concurrent doses are
    /// heavy or stacked (e.g. ≥30 g ethanol or ≥1.5 mg alprazolam with a
    /// non-trivial partner dose).
    private static let heavySingleMagnitude = 0.70
    private static let meaningfulPartnerMagnitude = 0.25
    private static let heavyCombinedMagnitude = 1.15
    private static let escalationMinOverlap = 0.25

    /// One dose's subjective-effect track on the wall clock: when it was taken
    /// and the state whose ``TimelineCurveModel/effectShape(at:for:)`` gives its
    /// strength over time.
    private struct EffectTrack {
        let state: ActiveSubstanceState
        let start: Date
        /// `false` when the amount is unknown (a prospective / name-only dose),
        /// so dose presence is treated as neutral rather than confident.
        let amountKnown: Bool

        var magnitude: Double {
            state.doseMagnitude
        }
        /// Magnitude used for escalation: falls back to `unknownIntensity` when
        /// the amount was not entered so a name-only dose neither mimics a
        /// trivial dose nor looks heavy on its own.
        var effectiveMagnitude: Double {
            amountKnown ? magnitude : ActiveSubstanceState.unknownIntensity
        }
        var effectEndMinutes: Double {
            max(state.offsetEndMinutes, state.totalMinutes)
        }
    }

    private struct GateResult {
        let overlapFactor: Double
        let doseFactor: Double
        let suppress: Bool
    }

    /// Grade a single pair: its temporal overlap, combined dose presence, and
    /// whether good data makes it confidently irrelevant (and so suppressible
    /// on a warn surface). `persistent` rules skip both the effect-overlap and
    /// dose suppression — they fire whenever co-present in the long window.
    /// `concurrent` is true for doses staged together in one batch, which are
    /// co-administered by construction and skip temporal-overlap suppression.
    private static func gatePair(
        prospective: EffectTrack?,
        active: EffectTrack?,
        persistent: Bool,
        concurrent: Bool = false,
    ) -> GateResult {
        let presenceProspective = prospective.map { $0.amountKnown ? presence($0.magnitude) : 1.0 } ?? 1.0
        let presenceActive = active.map { $0.amountKnown ? presence($0.magnitude) : 1.0 } ?? 1.0
        let doseFactor = presenceProspective * presenceActive

        func confidentlyTrivial(_ track: EffectTrack?) -> Bool {
            guard let track, track.amountKnown else { return false }
            return track.magnitude <= trivialMagnitude
        }
        let doseConfidentLow = !persistent && (confidentlyTrivial(active) || confidentlyTrivial(prospective))

        var overlapFactor = 1.0
        var overlapConfidentLow = false
        if !persistent, !concurrent, let p = prospective, let a = active {
            overlapFactor = effectOverlap(p, a)
            overlapConfidentLow = overlapFactor < overlapSuppressThreshold
        }

        return GateResult(
            overlapFactor: overlapFactor,
            doseFactor: doseFactor,
            suppress: overlapConfidentLow || doseConfidentLow,
        )
    }

    /// For multiple logged doses of a zero-order substance (alcohol), given as
    /// `tracked`, combine them along linear ADH clearance into one track of the remaining mass at
    /// `evalTime` so both temporal overlap and escalation reflect the real
    /// stacked clearance window rather than a single drink's solo curve.
    private static func stackedZeroOrderTrack(
        _ tracked: [(entry: DoseEntry, track: EffectTrack)],
        at evalTime: Date,
    ) -> EffectTrack? {
        let matching = tracked.filter(\.track.amountKnown)
        guard matching.count > 1,
              let zeroOrder = matching.first?.track.state.zeroOrder,
              zeroOrder.vmaxMgPerMin > 0
        else { return nil }

        let chronological = matching
            .filter { $0.entry.timestamp <= evalTime }
            .sorted { $0.entry.timestamp < $1.entry.timestamp }
        var remainingMg = 0.0
        var lastTime: Date?
        for item in chronological {
            guard let doseMg = item.entry.quantity?.milligrams, doseMg > 0 else { continue }
            if let prev = lastTime {
                let dtMin = max(0, item.entry.timestamp.timeIntervalSince(prev) / 60)
                remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtMin)
            }
            remainingMg += doseMg
            lastTime = item.entry.timestamp
        }
        guard let lastTime else { return nil }
        let dtEnd = max(0, evalTime.timeIntervalSince(lastTime) / 60)
        remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtEnd)
        guard remainingMg > 0 else { return nil }

        let representative = chronological.last!.entry
        let combined = DoseEntry(
            substance: representative.substance,
            amount: remainingMg / 1_000,
            unit: "g",
            route: representative.route,
            timestamp: evalTime,
        )
        guard let state = ActiveSubstanceState.from(entry: combined, tint: .neutral) else { return nil }
        return EffectTrack(state: state, start: evalTime, amountKnown: true)
    }

    /// Peak of the product of two doses' effect curves over the window where
    /// they could co-occur. `0` when the curves never overlap in wall-clock
    /// time (a morning dose long faded by an evening one).
    private static func effectOverlap(_ a: EffectTrack, _ b: EffectTrack) -> Double {
        let laterStart = max(a.start, b.start)
        let endA = a.start.addingTimeInterval(a.effectEndMinutes * 60)
        let endB = b.start.addingTimeInterval(b.effectEndMinutes * 60)
        let windowEnd = min(endA, endB)
        guard windowEnd > laterStart else { return 0 }

        let steps = 64
        let span = windowEnd.timeIntervalSince(laterStart)
        var peak = 0.0
        for i in 0 ... steps {
            let t = laterStart.addingTimeInterval(span * Double(i) / Double(steps))
            let shapeA = TimelineCurveModel.effectShape(at: t.timeIntervalSince(a.start) / 60, for: a.state)
            let shapeB = TimelineCurveModel.effectShape(at: t.timeIntervalSince(b.start) / 60, for: b.state)
            peak = max(peak, shapeA * shapeB)
        }
        return peak
    }

    /// Dose-presence weight in `[0, 1]`: ≈1 at a meaningful dose, →0 for a
    /// clearly sub-threshold one. Smoothstep over `[presenceLow, presenceFull]`.
    private static func presence(_ magnitude: Double) -> Double {
        let t = min(1, max(0, (magnitude - presenceLow) / (presenceFull - presenceLow)))
        return t * t * (3 - 2 * t)
    }

    /// Escalate `alcohol + benzodiazepine` from `.unsafe` to `.dangerous` when
    /// overlapping doses reach strong/heavy or stacked levels. Requires at least
    /// one known dose so two unknown/name-only entries stay at base `.unsafe`.
    private static func doseEscalatedRule(
        _ rule: InteractionRule,
        prospectiveMag: Double?,
        prospectiveKnown: Bool,
        activeMag: Double?,
        activeKnown: Bool,
        overlapFactor: Double,
    ) -> (severity: InteractionSeverity, description: String) {
        guard rule.key == InteractionRuleCopy.key(.alcohol, .benzodiazepine),
              prospectiveKnown || activeKnown,
              overlapFactor >= escalationMinOverlap,
              let magA = prospectiveMag,
              let magB = activeMag
        else {
            return (rule.severity, rule.description)
        }
        let highSingle = max(magA, magB) >= heavySingleMagnitude && min(magA, magB) >= meaningfulPartnerMagnitude
        let highCombined = (magA + magB) >= heavyCombinedMagnitude && min(magA, magB) >= meaningfulPartnerMagnitude
        if highSingle || highCombined {
            return (.dangerous, String(localized: InteractionRuleCopy.heavyBenzoAlcoholNote))
        }
        return (rule.severity, rule.description)
    }

    /// Peak active magnitude across the logged doses of one substance, given as
    /// `matching`, that overlap `prospective`. Zero-order substances (alcohol) accumulate along
    /// linear ADH clearance so stacked drinks add up accurately instead of each
    /// clearing independently in parallel.
    private static func stackedActiveMagnitude(
        _ matching: [(entry: DoseEntry, track: EffectTrack)],
        fallbackTrack: EffectTrack?,
        overlapping prospective: EffectTrack?,
    ) -> (magnitude: Double?, amountKnown: Bool) {
        guard !matching.isEmpty else {
            return (fallbackTrack?.effectiveMagnitude, fallbackTrack?.amountKnown ?? false)
        }
        let anyKnown = matching.contains { $0.track.amountKnown }

        // Zero-order accumulation (ethanol): walk chronologically at vmax so
        // stacked drinks queue behind each other rather than vanishing on solo curves.
        if matching.count > 1,
           let zeroOrder = matching.first?.track.state.zeroOrder,
           let evalTime = prospective?.start,
           zeroOrder.vmaxMgPerMin > 0 {
            let chronological = matching
                .filter { $0.track.amountKnown && $0.entry.timestamp <= evalTime }
                .sorted { $0.entry.timestamp < $1.entry.timestamp }
            var remainingMg = 0.0
            var totalMg = 0.0
            var totalMag = 0.0
            var lastTime: Date?
            for item in chronological {
                guard let doseMg = item.entry.quantity?.milligrams, doseMg > 0 else { continue }
                if let prev = lastTime {
                    let dtMin = max(0, item.entry.timestamp.timeIntervalSince(prev) / 60)
                    remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtMin)
                }
                remainingMg += doseMg
                totalMg += doseMg
                totalMag += item.track.effectiveMagnitude
                lastTime = item.entry.timestamp
            }
            if let lastTime, totalMg > 0 {
                let dtEnd = max(0, evalTime.timeIntervalSince(lastTime) / 60)
                remainingMg = max(0, remainingMg - zeroOrder.vmaxMgPerMin * dtEnd)
                let stackedMag = totalMag * (remainingMg / totalMg)
                if stackedMag > 0 {
                    return (max(stackedMag, fallbackTrack?.effectiveMagnitude ?? 0), true)
                }
            }
        }

        guard let prospective else {
            return (matching.reduce(0) { $0 + $1.track.effectiveMagnitude }, anyKnown)
        }
        let windowStart = prospective.start
        let windowEnd = prospective.start.addingTimeInterval(prospective.effectEndMinutes * 60)
        guard windowEnd > windowStart else {
            return (fallbackTrack?.effectiveMagnitude, anyKnown)
        }

        let steps = 64
        let span = windowEnd.timeIntervalSince(windowStart)
        var peakWeighted = 0.0
        for i in 0 ... steps {
            let t = windowStart.addingTimeInterval(span * Double(i) / Double(steps))
            let pShape = TimelineCurveModel.effectShape(at: t.timeIntervalSince(prospective.start) / 60, for: prospective.state)
            guard pShape >= overlapSuppressThreshold else { continue }
            var activeSum = 0.0
            for item in matching {
                let a = item.track
                let elapsed = t.timeIntervalSince(a.start) / 60
                guard elapsed >= 0, elapsed <= a.effectEndMinutes else { continue }
                let aShape = TimelineCurveModel.effectShape(at: elapsed, for: a.state)
                activeSum += a.effectiveMagnitude * aShape
            }
            peakWeighted = max(peakWeighted, activeSum)
        }
        return (peakWeighted > 0 ? peakWeighted : fallbackTrack?.effectiveMagnitude, anyKnown)
    }

    /// Build the effect track for an already-logged entry.
    private static func track(for entry: DoseEntry) -> EffectTrack? {
        guard let state = ActiveSubstanceState.from(entry: entry, tint: .neutral) else { return nil }
        return EffectTrack(state: state, start: entry.timestamp, amountKnown: !entry.isUnknownDose && entry.amount > 0)
    }

    /// Build the effect track for a prospective dose, preserving its staged
    /// quantity when known so dose-sensitive rules weigh the actual dose.
    /// Name-only doses pass a placeholder `amount: 1` (never `isUnknownDose: true`,
    /// which makes `ActiveSubstanceState.from` return nil and drops temporal gating)
    /// and mark `amountKnown = false`.
    private static func prospectiveTrack(for dose: ProspectiveDose, at time: Date) -> EffectTrack? {
        guard let substance = SubstanceLibrary.lookup(dose.substanceName) else { return nil }
        let route = dose.route ?? substance.defaultRoute
        let unit = dose.unit ?? substance.defaultUnit
        let amountKnown = dose.amount != nil
        let entry = DoseEntry(
            substance: dose.substanceName,
            amount: dose.amount ?? 1,
            unit: unit,
            route: route,
            timestamp: time,
        )
        guard let state = ActiveSubstanceState.from(entry: entry, tint: .neutral) else { return nil }
        return EffectTrack(state: state, start: entry.timestamp, amountKnown: amountKnown)
    }

    // MARK: - Active Entry Detection

    /// Filter entries to those still pharmacologically active at `time` —
    /// now, or the moment a backdated dose is being filed at. An entry logged
    /// after `time` passes too: its effects run alongside the backdated dose's,
    /// and the effect-overlap gate decides whether that matters.
    static func activeEntries(from entries: [DoseEntry], at time: Date = .now) -> [DoseEntry] {
        // Substance name → its catalog row and the longest an entry of it can stay active, looked
        // up once per name. Most of a long window is older than that and is dropped on its
        // timestamp alone, before its route is read.
        var windows: [String: ActiveWindow] = [:]
        return entries.filter { entry in
            let window: ActiveWindow
            if let held = windows[entry.substance] {
                window = held
            } else {
                // The batch projection carries the durations and half-life this
                // filter reads — several callers pass the whole dose log, so the
                // full `resolveFull` here would be ~21 SQL per uncached substance.
                window = ActiveWindow(SubstanceLibrary.lookup(entry.substance))
                windows[entry.substance] = window
            }
            if entry.timestamp.addingTimeInterval(window.longestSeconds) <= time { return false }
            if entry.route.isLocalOnly { return false }
            return entry.timestamp.addingTimeInterval(window.seconds(for: entry.route)) > time
        }
    }

    /// How long an entry of one substance counts as active, by route.
    private struct ActiveWindow {
        let substance: Substance?
        /// The longest of ``seconds(for:)`` over every route.
        let longestSeconds: TimeInterval

        init(_ substance: Substance?) {
            self.substance = substance
            guard let substance else {
                longestSeconds = Self.fallbackSeconds
                return
            }
            let durations = substance.routes.compactMap { $0.duration.map { $0.estimatedTotalMinutes * 60 } }
            let unlisted = substance.halfLifeMinutes.map { $0 * 5 * 60 } ?? Self.fallbackSeconds
            longestSeconds = durations.reduce(unlisted) { Swift.max($0, $1) }
        }

        func seconds(for route: RouteOfAdministration) -> TimeInterval {
            // Unknown substance — assume active for 24h as safety fallback
            guard let substance else { return Self.fallbackSeconds }
            if let duration = substance.duration(for: route) {
                return duration.estimatedTotalMinutes * 60
            }
            if let halfLife = substance.halfLifeMinutes {
                // 5 half-lives ≈ 97% eliminated
                return halfLife * 5 * 60
            }
            // No duration or half-life data — assume active for 24h
            return Self.fallbackSeconds
        }

        private static let fallbackSeconds: TimeInterval = 86_400
    }
}
