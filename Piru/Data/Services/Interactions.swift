import Foundation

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
    /// signals in ``InteractionRelevanceGate/gatePair(prospective:active:persistent:concurrent:)``.
    static let lowRelevanceThreshold = 0.25

    /// See ``DrugClassResolver/classes(for:)``.
    static func drugClasses(for substanceName: String) -> [DrugClass] {
        DrugClassResolver.classes(for: substanceName)
    }

    /// Drop every memoized class. Called whenever the custom-substance overlay
    /// changes, since a relabel or custom entry can change what a name resolves to,
    /// and whenever the source order does, since it can change the category a
    /// class falls back to.
    static func invalidateClassCache() {
        DrugClassResolver.invalidate()
    }

    /// See ``InteractionRuleBook/hasAnyRule(_:)``.
    static func hasAnyRule(_ drugClass: DrugClass) -> Bool {
        InteractionRuleBook.hasAnyRule(drugClass)
    }

    /// See ``InteractionRuleBook/duplicateKeys``.
    static var duplicateRuleKeys: [String] {
        InteractionRuleBook.duplicateKeys
    }

    /// Drop the rule table, whose sentences are localized, after a language switch.
    static func invalidateRuleCopy() {
        InteractionRuleBook.invalidate()
    }

    // Not private: Android lifts the private structs below to internal, and their members can't name a
    // private alias.
    typealias EffectTrack = InteractionRelevanceGate.EffectTrack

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
            tracks = policy == .warn ? entries.map { InteractionRelevanceGate.track(for: $0) } : []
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
        let prospective = policy == .warn ? InteractionRelevanceGate.prospectiveTrack(for: prospectiveDose, at: time) : nil
        let v7Tables = store.mechanisticDDITables()
        var findings = PairFindings()

        for (index, entry) in activeEntries.enumerated() {
            guard active.lowercasedNames[index] != substanceLower else { continue }
            let pair = Pair(
                nameA: substanceName,
                nameB: entry.substance,
                policy: policy,
                trackA: prospective,
                trackB: policy == .warn ? active.tracks[index] : nil,
                logged: (active, index),
                concurrent: false,
            )
            evaluate(pair, classesA: newClasses, idA: subjectID, idB: active.substanceIDs[index], tables: v7Tables, at: time, into: &findings)
        }

        // Layer 2b: legacy enzyme interactions for this substance against active entries.
        findings.addEnzymeEffects(among: [substanceName] + activeEntries.map(\.substance))
        return findings.ranked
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
        var findings = PairFindings()

        // Each substance (logged at `time`) against the already-active entries.
        if !activeEntries.isEmpty {
            let active = ActiveSet(activeEntries, policy: policy)
            for dose in doses {
                for result in check(dose: dose, against: active, policy: policy, at: time) {
                    findings.absorb(result)
                }
                markSuppressedPairs(of: dose.substanceName, against: active, tables: v7Tables, into: &findings)
            }
        }

        // Within the batch the substances are co-administered at `time`.
        // When staged amounts are known, warn-mode gating suppresses trivial
        // doses and escalates heavy alcohol+benzo combinations.
        let batchTracks = policy == .warn ? doses.map { InteractionRelevanceGate.prospectiveTrack(for: $0, at: time) } : []
        for i in 0 ..< doses.count {
            for j in (i + 1) ..< doses.count {
                let nameA = doses[i].substanceName
                let nameB = doses[j].substanceName
                guard nameA.lowercased() != nameB.lowercased() else { continue }
                let pair = Pair(
                    nameA: nameA,
                    nameB: nameB,
                    policy: policy,
                    trackA: policy == .warn ? batchTracks[i] : nil,
                    trackB: policy == .warn ? batchTracks[j] : nil,
                    logged: nil,
                    concurrent: true,
                )
                evaluate(
                    pair,
                    classesA: nil,
                    idA: store.substanceID(forNameOrAlias: nameA),
                    idB: store.substanceID(forNameOrAlias: nameB),
                    tables: v7Tables,
                    at: time,
                    into: &findings,
                )
            }
        }

        // Layer 2b: legacy enzyme interactions (curated modulators + tag-derived).
        findings.addEnzymeEffects(among: doses.map(\.substanceName) + activeEntries.map(\.substance))
        return findings.ranked
    }

    /// Records the pairs of `substance` and an active entry that a clinical `suppress` silences,
    /// so the batch's enzyme layer skips them too.
    private static func markSuppressedPairs(
        of substance: String,
        against active: ActiveSet,
        tables: MechanisticDDITables,
        into findings: inout PairFindings,
    ) {
        guard let sidA = SubstanceStore.shared.substanceID(forNameOrAlias: substance) else { return }
        for (entry, sidB) in zip(active.entries, active.substanceIDs) {
            if let sidB,
               sidA != sidB,
               MechanisticDDIEvaluator.evaluate(
                   substanceIDA: sidA, nameA: substance,
                   substanceIDB: sidB, nameB: entry.substance,
                   tables: tables,
               ).isSuppressed {
                findings.markSuppressed(PairFindings.pairKey(substance, entry.substance))
            }
        }
    }

    /// Runs one pair through layers 0–2a. Layer 0, an explicit pair override or a clinical
    /// `suppress` from the v7 tables, decides the pair alone. Otherwise Piru's curated localized
    /// class rules take precedence over generic v7 PD rules so hand-adjudicated nuances (MDMA +
    /// SSRI blunting, PDE5 + nitrate localized copy) stay intact; v7 PD fills every pair class
    /// rules leave unruled, and QT rules always. The v7 mechanistic PK finding (FDA ICH M12
    /// enzyme/transporter tiers) is kept in its own `"pk:"` slot beside a class rule, so
    /// pharmacokinetic induction/inhibition never erases a distinct PD class rule.
    ///
    /// `classesA` is the first substance's classes when the caller already has them.
    private static func evaluate(
        _ pair: Pair,
        classesA: [DrugClass]?,
        idA: Int64?,
        idB: Int64?,
        tables: MechanisticDDITables,
        at time: Date,
        into findings: inout PairFindings,
    ) {
        let key = PairFindings.pairKey(pair.nameA, pair.nameB)
        var layered: MechanisticDDIEvaluator.LayeredOutcome?
        if let idA, let idB, idA != idB {
            let outcome = MechanisticDDIEvaluator.evaluateLayered(
                substanceIDA: idA,
                nameA: pair.nameA,
                substanceIDB: idB,
                nameB: pair.nameB,
                tables: tables,
            )
            if outcome.suppressed {
                findings.suppress(key)
                return
            }
            if let ov = outcome.overrideFinding {
                let factors = pair.admit(persistent: ov.isPersistent, active: pair.trackB)
                findings.override(key, with: factors.map {
                    pair.result(severity: ov.severity, description: ov.description, ruleKey: ov.ruleKey, factors: $0, mechanism: ov.mechanism)
                })
                return
            }
            layered = outcome
        }

        var hasClassRule = false
        if let rule = InteractionRuleBook.worstRule(
            classesA ?? drugClasses(for: pair.nameA),
            drugClasses(for: pair.nameB),
        ) {
            hasClassRule = true
            if let result = pair.classRuleResult(rule, at: time) {
                findings.merge(result)
            }
        }
        if let pd = layered?.bestPDFinding, !hasClassRule || pd.ruleKey.hasPrefix("pd:pd_qt_"),
           let factors = pair.admit(persistent: pd.isPersistent, active: pair.trackB) {
            findings.merge(pair.result(severity: pd.severity, description: pd.description, ruleKey: pd.ruleKey, factors: factors, mechanism: pd.mechanism))
        }
        if let pk = layered?.bestPKFinding,
           let factors = pair.admit(persistent: pk.isPersistent, active: pair.trackB) {
            let result = pair.result(severity: pk.severity, description: pk.description, ruleKey: pk.ruleKey, factors: factors, mechanism: pk.mechanism)
            findings.addPK(result, key: key, besideClassRule: hasClassRule)
        }
    }

    /// One pair under check: the dose being logged or staged first, and the one it meets.
    private struct Pair {
        let nameA: String
        let nameB: String
        let policy: InteractionPolicy
        /// The first dose's effect track, on warn surfaces only.
        let trackA: EffectTrack?
        /// The second dose's effect track, on warn surfaces only.
        let trackB: EffectTrack?
        /// The active set and index of the second dose when it is a logged entry.
        let logged: (set: ActiveSet, index: Int)?
        /// Doses staged together in one batch, co-administered by construction.
        let concurrent: Bool

        /// The logged entry a finding names as its counterpart.
        private var counterpart: InteractionCounterpart? {
            logged.map { InteractionCounterpart($0.set.entries[$0.index]) }
        }

        /// Every logged dose of the second substance with its track; a zero-order substance's doses
        /// stack along its clearance.
        private var loggedB: [(entry: DoseEntry, track: EffectTrack)] {
            logged.map { $0.set.tracked($0.set.lowercasedNames[$0.index]) } ?? []
        }

        /// The overlap and dose factors a finding carries, or `nil` when warn-mode gating finds the
        /// pair confidently irrelevant.
        func admit(persistent: Bool, active: EffectTrack?) -> (overlap: Double, dose: Double)? {
            guard policy == .warn else { return (1.0, 1.0) }
            let gate = InteractionRelevanceGate.gatePair(
                prospective: trackA, active: active, persistent: persistent, concurrent: concurrent,
            )
            return gate.suppress ? nil : (gate.overlapFactor, gate.doseFactor)
        }

        /// The class rule's finding, gated against the second substance's stacked track and
        /// escalated on dose on warn surfaces; `nil` when gating drops it.
        func classRuleResult(_ rule: InteractionRule, at time: Date) -> InteractionResult? {
            let doses = loggedB
            let activeTrack = InteractionRelevanceGate.stackedZeroOrderTrack(doses, at: time) ?? trackB
            guard let factors = admit(persistent: rule.isPersistent, active: activeTrack) else { return nil }
            let activeStacked = InteractionRelevanceGate.stackedActiveMagnitude(
                doses,
                fallbackTrack: activeTrack,
                overlapping: trackA,
            )
            let resolved: (severity: InteractionSeverity, description: String) = if policy == .warn {
                InteractionRelevanceGate.doseEscalatedRule(
                    rule,
                    prospectiveMag: trackA?.effectiveMagnitude,
                    prospectiveKnown: trackA?.amountKnown ?? false,
                    activeMag: activeStacked.magnitude,
                    activeKnown: activeStacked.amountKnown,
                    overlapFactor: factors.overlap,
                )
            } else {
                (rule.severity, rule.description)
            }
            return result(severity: resolved.severity, description: resolved.description, ruleKey: rule.key, factors: factors)
        }

        func result(
            severity: InteractionSeverity,
            description: String,
            ruleKey: String,
            factors: (overlap: Double, dose: Double),
            mechanism: InteractionMechanism? = nil,
        ) -> InteractionResult {
            InteractionResult(
                severity: severity,
                substanceA: nameA,
                substanceB: nameB,
                description: description,
                ruleKey: ruleKey,
                overlapFactor: factors.overlap,
                doseFactor: factors.dose,
                counterpart: counterpart,
                explicitMechanism: mechanism,
            )
        }
    }
}

/// The findings of one check, one per pair slot, and the pairs a clinical override or
/// suppression has already decided, which the enzyme layer leaves alone.
private struct PairFindings {
    private var byPair: [String: InteractionResult] = [:]
    private var suppressedPairs: Set<String> = []
    private var overriddenPairs: Set<String> = []
    private var v7PKPairs: Set<String> = []

    static func pairKey(_ a: String, _ b: String) -> String {
        [a.lowercased(), b.lowercased()].sorted().joined(separator: "|")
    }

    /// Where a pair's pharmacokinetic finding is kept beside its class rule.
    static func pkSlot(_ pairKey: String) -> String {
        "pk:\(pairKey)"
    }

    var ranked: [InteractionResult] {
        byPair.values.sorted { $0.displayScore > $1.displayScore }
    }

    /// Silences the pair in every layer.
    mutating func suppress(_ key: String) {
        suppressedPairs.insert(key)
        byPair.removeValue(forKey: key)
        byPair.removeValue(forKey: Self.pkSlot(key))
    }

    /// Keeps the enzyme layer off a pair suppressed by an evaluation outside this check.
    mutating func markSuppressed(_ key: String) {
        suppressedPairs.insert(key)
    }

    /// Records the pair as decided by its override, with the override's finding when gating admits it.
    mutating func override(_ key: String, with result: InteractionResult?) {
        overriddenPairs.insert(key)
        if let result { byPair[key] = result }
    }

    /// Keep the highest-scoring result per substance pair.
    mutating func merge(_ result: InteractionResult) {
        let key = Self.pairKey(result.substanceA, result.substanceB)
        if let existing = byPair[key], existing.displayScore >= result.displayScore { return }
        byPair[key] = result
    }

    mutating func addPK(_ result: InteractionResult, key: String, besideClassRule: Bool) {
        v7PKPairs.insert(key)
        if besideClassRule {
            byPair[Self.pkSlot(key)] = result
        } else {
            merge(result)
        }
    }

    /// Folds in one result of a dose checked against the active entries, in the slot its rule key
    /// names, keeping the higher-scoring result per slot.
    mutating func absorb(_ result: InteractionResult) {
        let pair = Self.pairKey(result.substanceA, result.substanceB)
        let key = result.ruleKey.hasPrefix("pk:")
            ? Self.pkSlot(pair)
            : result.ruleKey.hasPrefix("enzyme:")
            ? "enzyme:" + pair
            : pair
        if let existing = byPair[key], existing.displayScore >= result.displayScore { return }
        byPair[key] = result
        if result.ruleKey.hasPrefix("pk:") {
            v7PKPairs.insert(pair)
        } else if result.ruleKey.hasPrefix("override:") {
            overriddenPairs.insert(pair)
        }
    }

    /// Layer 2b: legacy enzyme interactions (curated modulators + tag-derived) among `names`.
    mutating func addEnzymeEffects(among names: [String]) {
        for effect in MetabolicModulation.checkerEffects(among: names) {
            let key = Self.pairKey(effect.modulatorName, effect.substrate)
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
    }
}
