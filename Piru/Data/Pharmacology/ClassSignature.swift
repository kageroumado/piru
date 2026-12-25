import Foundation

/// The **class signature** for a substance: one rendering, chosen by category, that says where this
/// compound sits among the compounds it is actually comparable to.
///
/// Three renderings, each reused by ≥2 classes, each gated by ``SignatureComparability``:
///
/// | Rendering | Classes | Axis |
/// |---|---|---|
/// | ``EfficacyAxisModel`` | opioid, analgesic, cannabinoid | partial → full activation |
/// | ``TargetBalanceModel`` | psychedelic | 5-HT2A ↔ 5-HT1A |
/// | ``TransporterTernaryModel`` | stimulant, empathogen, antidepressant | SERT / DAT / NET |
///
/// A class with no rankable signature draws nothing: `resolve` returns nil rather than plotting
/// rows that failed the gate.
nonisolated enum ClassSignature: Sendable {
    case efficacy(EfficacyAxisModel)
    case balance(TargetBalanceModel)
    case ternary(TransporterTernaryModel)

    /// Which target family a category's signature reads from — also what the store needs to fetch.
    /// `nil` for classes with no signature at all.
    static func family(for category: SubstanceCategory) -> SignatureFamily? {
        switch category {
        case .opioid, .analgesic: .muOpioid
        case .cannabinoid: .cannabinoid1
        case .psychedelic: .serotonin
        case .dissociative: .nmda
        case .stimulant, .empathogen, .antidepressant: .transporters
        default: nil
        }
    }

    /// Build the signature for one substance from the library-wide legs of its family.
    ///
    /// Returns `nil` when the substance has nothing of the kind at all — an absence card is for a
    /// rendering that was *withheld*, not for a compound the literature simply never measured.
    static func resolve(
        substanceName: String,
        category: SubstanceCategory,
        legs: [SignatureLeg],
    ) -> ClassSignature? {
        switch family(for: category) {
        case .muOpioid: efficacy(substanceName: substanceName, legs: legs, target: .mu)
        case .cannabinoid1: efficacy(substanceName: substanceName, legs: legs, target: .cannabinoid1)
        case .serotonin: balance(substanceName: substanceName, legs: legs)
        case .transporters: ternary(substanceName: substanceName, legs: legs)
        // Dissociatives show no signature card: NMDA-block potency is contested
        // even for ketamine and absent for most of the class, and it isn't the
        // axis that separates them subjectively. Their receptor data lives in the
        // Receptor Literature section — no card here asserting there's no card.
        case .nmda: nil
        case nil: nil
        }
    }
}

/// The store-side fetch a signature needs: which raw `target` rows to pull for the whole library.
nonisolated enum SignatureFamily: String, Hashable, Sendable {
    case transporters
    case serotonin
    case muOpioid
    case cannabinoid1
    case nmda
}

// MARK: - Efficacy axis (partial → full)

nonisolated extension ClassSignature {
    /// The efficacy axis: how far the receptor switches on once occupied — *not* potency, and not
    /// morphine-equivalence.
    ///
    /// Solid marks share an experiment with the focus and may be ranked against it. Hollow marks are
    /// the same measure against the same reference agonist from a **different** study; they are the
    /// only honest way to show the ~20 nitazene/fentanyl rows that carry a bare 100 % intrinsic
    /// activity with no `comparable_set`, and they never read as full-activation ticks on a τ axis
    /// because τ and intrinsic activity are separate bases that never share a rendering.
    static func efficacy(
        substanceName: String,
        legs: [SignatureLeg],
        target: SignatureTarget,
    ) -> ClassSignature? {
        let onTarget = legs.filter { $0.target == target }
        let focusLegs = onTarget.filter { $0.substanceName == substanceName && $0.hasEfficacyValue }
        guard !focusLegs.isEmpty else { return nil }

        let groups = SignatureComparability.partition(onTarget)
            .filter { !$0.basis.isPotency }

        // A ladder needs the focus *and* at least one peer actually measured beside it. Rows that
        // only document an efficacy class (a bare 100 % with no panel) can't make a group comparable
        // — otherwise a paper that called four fentanyl analogues "full agonists" would render as a
        // gated ladder of four identical ticks.
        let gated = groups
            .filter { group in
                let measured = group.legs.filter { !$0.isDocumentedClassOnly }
                guard measured.contains(where: { $0.substanceName == substanceName }) else { return false }
                return Set(measured.map(\.substanceName)).count >= 2
            }
            .max { rank(of: $0) < rank(of: $1) }

        let basis: SignatureBasis
        let solidNames: Set<String>
        var provenanceGroup: ComparableGroup?
        if let gated {
            basis = gated.basis
            solidNames = Set(gated.legs.filter { !$0.isDocumentedClassOnly }.map(\.substanceName))
            provenanceGroup = gated
        } else {
            // Ungated: the focus's own value stands alone. Everything is hollow and the caption says
            // the axis ranks across studies.
            guard let preferred = SignatureBasis.allCases.first(where: { candidate in
                !candidate.isPotency && focusLegs.contains { candidate.value(in: $0) != nil }
            }) else { return nil }
            basis = preferred
            solidNames = []
        }

        guard let focusLeg = bestLeg(focusLegs, basis: basis) else { return nil }
        let referenceKey = focusLeg.referenceAgonistKey

        // Every substance's best leg on this basis against this reference agonist.
        var byName: [String: SignatureLeg] = [:]
        for leg in onTarget where basis.value(in: leg) != nil {
            // A different reference agonist is a different yardstick; 60 % of CP55,940 and 60 % of
            // DAMGO are not the same claim.
            if let referenceKey, let key = leg.referenceAgonistKey, key != referenceKey { continue }
            if solidNames.contains(leg.substanceName), !solidNames.isEmpty {
                // Inside the gate the group's own choice wins, so a second study's row for the same
                // compound can't quietly displace it.
                guard let gated, let inGroup = gated.leg(substance: leg.substanceName, target: target) else { continue }
                byName[leg.substanceName] = inGroup
                continue
            }
            if let existing = byName[leg.substanceName], !isBetter(leg, than: existing, basis: basis) { continue }
            byName[leg.substanceName] = leg
        }
        byName[substanceName] = solidNames.contains(substanceName)
            ? (gated?.leg(substance: substanceName, target: target) ?? focusLeg)
            : focusLeg

        func mark(_ leg: SignatureLeg) -> EfficacyAxisModel.Mark? {
            guard let raw = basis.value(in: leg) else { return nil }
            return EfficacyAxisModel.Mark(
                id: leg.id,
                name: leg.labelName,
                percent: basis == .tau ? raw * 100 : raw,
                valueText: efficacyValueText(raw, basis: basis),
                isFocus: leg.substanceName == substanceName,
                isGated: solidNames.contains(leg.substanceName) && !leg.isDocumentedClassOnly,
            )
        }

        guard let focusMark = byName[substanceName].flatMap(mark) else { return nil }
        let peers = byName
            .filter { $0.key != substanceName }
            .values
            .compactMap(mark)
        // Thin the hollow peers, never the gated ones. The gated marks *are* the evidence the
        // axis claims — dropping one to an even-index sample leaves the card saying "measured
        // together" while showing only across-study marks. THC's CB1 axis is where this bites:
        // three compounds share its experiment and fourteen more carry a bare CP-55,940 100 %,
        // so an undifferentiated sample of 7 reliably discards two of the three.
        let gatedPeers = peers.filter(\.isGated)
        let hollowPeers = peers.filter { !$0.isGated }
        let model = EfficacyAxisModel(
            focus: focusMark,
            marks: ([focusMark] + gatedPeers + spread(hollowPeers, keeping: 7 - gatedPeers.count))
                .sorted { $0.percent < $1.percent },
            headline: agonistHeadline(focusLeg.action, target: target),
            provenance: provenance(provenanceGroup, fallback: focusLeg, basis: basis),
            isGated: gated != nil,
        )
        return .efficacy(model)
    }

    /// Prefer τ (intrinsic efficacy, system-independent) over intrinsic activity, then human data,
    /// then the group with the most compounds in it.
    private static func rank(of group: ComparableGroup) -> Int {
        (group.basis == .tau ? 400 : 0) + (group.isHuman ? 200 : 0)
            + (group.key.isDeclaredPanel ? 100 : 0) + min(group.substanceNames.count, 20)
    }

    private static func bestLeg(_ legs: [SignatureLeg], basis: SignatureBasis) -> SignatureLeg? {
        legs.filter { basis.value(in: $0) != nil }.min { isBetter($0, than: $1, basis: basis) }
    }

    private static func isBetter(_ lhs: SignatureLeg, than rhs: SignatureLeg, basis _: SignatureBasis) -> Bool {
        // A fitted number beats a row that only documents the class.
        if lhs.isDocumentedClassOnly != rhs.isDocumentedClassOnly { return rhs.isDocumentedClassOnly }
        if lhs.isHuman != rhs.isHuman { return lhs.isHuman }
        if (lhs.comparableSet != nil) != (rhs.comparableSet != nil) { return lhs.comparableSet != nil }
        return (lhs.year ?? 0) > (rhs.year ?? 0)
    }

    private static func efficacyValueText(_ raw: Double, basis: SignatureBasis) -> String {
        basis == .tau
            ? "τ \(raw.formatted(.number.precision(.fractionLength(0 ... 2))))"
            : "\(raw.formatted(.number.precision(.fractionLength(0 ... 0))))%"
    }

    private static func agonistHeadline(_ action: String?, target: SignatureTarget) -> LocalizedStringResource? {
        guard let action, let parsed = BindingAction(rawValue: action) else { return nil }
        switch parsed {
        case .agonist: return target == .mu ? "Full μ-opioid agonist" : "Full agonist"
        case .partialAgonist: return target == .mu ? "Partial μ-opioid agonist" : "Partial agonist"
        case .antagonist, .inverseAgonist: return target == .mu ? "μ-opioid antagonist" : "Antagonist"
        default: return nil
        }
    }

    /// Thin a peer list down to `limit`, keeping both extremes and spreading the rest evenly across
    /// the value range — so the axis stays legible instead of stacking twenty ticks on one pixel.
    private static func spread(
        _ marks: [EfficacyAxisModel.Mark],
        keeping limit: Int,
    ) -> [EfficacyAxisModel.Mark] {
        // A budget of 0 or 1 must mean exactly 0 or 1 marks, never the full list.
        guard limit > 0 else { return [] }
        let sorted = marks.sorted { $0.percent < $1.percent }
        guard sorted.count > limit else { return sorted }
        guard limit > 1 else { return [sorted[sorted.count / 2]] }
        let step = Double(sorted.count - 1) / Double(limit - 1)
        var picked: [EfficacyAxisModel.Mark] = []
        var seen = Set<String>()
        for index in 0 ..< limit {
            let mark = sorted[Int((Double(index) * step).rounded())]
            if seen.insert(mark.id).inserted { picked.append(mark) }
        }
        return picked
    }

    static func provenance(
        _ group: ComparableGroup?,
        fallback: SignatureLeg,
        basis: SignatureBasis,
    ) -> SignatureProvenance {
        if let group {
            return SignatureProvenance(
                basis: basis,
                isDeclaredPanel: group.key.isDeclaredPanel,
                species: group.species,
                referenceAgonist: group.referenceAgonist,
                citationURL: group.citationURL,
                year: group.year,
            )
        }
        return SignatureProvenance(
            basis: basis,
            isDeclaredPanel: false,
            species: fallback.species,
            referenceAgonist: fallback.referenceAgonist,
            citationURL: RowCitation(doi: fallback.doi, pmid: fallback.pmid, url: fallback.url)?.link,
            year: fallback.year,
        )
    }
}

// MARK: - Balance (two targets)

nonisolated extension ClassSignature {
    /// The 5-HT2A ↔ 5-HT1A balance. 5-HT2A gates the visual, perceptual arm; 5-HT1A gates the warm,
    /// bodily one — and one ratio is why 5-MeO-DMT is an overwhelming non-visual state where DMT
    /// draws scenery.
    ///
    /// The focus's own two values **must** come from one experiment: the whole claim is a ratio, and
    /// a ratio across two studies is the exact error the gate exists to stop. When they don't, the
    /// card falls back to 5-HT2A alone and says why.
    static func balance(substanceName: String, legs: [SignatureLeg]) -> ClassSignature? {
        let relevant = legs.filter { $0.target == .serotonin2A || $0.target == .serotonin1A }
        let mine = relevant.filter { $0.substanceName == substanceName }
        guard !mine.isEmpty else { return nil }

        let paired = SignatureComparability.partition(relevant)
            .filter(\.basis.isPotency)
            .filter { group in
                group.leg(substance: substanceName, target: .serotonin2A) != nil
                    && group.leg(substance: substanceName, target: .serotonin1A) != nil
            }
        let group = paired.max { balanceRank($0, focus: substanceName) < balanceRank($1, focus: substanceName) }

        // Ticks for every substance whose own pair is itself gated — each tick is one study.
        var ticks: [TargetBalanceModel.Tick] = []
        var seen = Set<String>()
        for candidate in SignatureComparability.partition(relevant).filter(\.basis.isPotency) {
            for name in candidate.substanceNames where !seen.contains(name) {
                guard let two = candidate.leg(substance: name, target: .serotonin2A),
                      let one = candidate.leg(substance: name, target: .serotonin1A),
                      let twoValue = candidate.basis.value(in: two),
                      let oneValue = candidate.basis.value(in: one),
                      oneValue > 0, twoValue > 0
                else { continue }
                seen.insert(name)
                ticks.append(TargetBalanceModel.Tick(
                    id: "\(candidate.id):\(name)",
                    name: one.labelName,
                    ratio: twoValue / oneValue,
                    isFocus: name == substanceName,
                    isGated: group.map { $0.id == candidate.id } ?? false,
                ))
            }
        }

        guard let group,
              let two = group.leg(substance: substanceName, target: .serotonin2A),
              let one = group.leg(substance: substanceName, target: .serotonin1A),
              let twoValue = group.basis.value(in: two),
              let oneValue = group.basis.value(in: one),
              oneValue > 0, twoValue > 0
        else {
            // No gated pair — fall back to 5-HT2A alone rather than mint a ratio across studies.
            let fallback = mine
                .filter { $0.target == .serotonin2A && $0.kiNm != nil }
                .min { ($0.kiNm ?? .infinity) < ($1.kiNm ?? .infinity) }
            guard let fallback, let ki = fallback.kiNm else { return nil }
            return .balance(TargetBalanceModel(
                focus: nil,
                ticks: [],
                ratioText: "",
                valueText: concentrationText(ki, basis: .ki),
                provenance: provenance(nil, fallback: fallback, basis: .ki),
            ))
        }

        let ratio = twoValue / oneValue
        let focusTick = ticks.first { $0.isFocus } ?? TargetBalanceModel.Tick(
            id: "focus", name: substanceName, ratio: ratio, isFocus: true, isGated: true,
        )
        return .balance(TargetBalanceModel(
            focus: focusTick,
            ticks: spreadTicks(ticks.filter { !$0.isFocus }, keeping: 5),
            ratioText: ratioText(ratio),
            valueText: "\(group.basis.symbol) \(shortNanomolar(oneValue)) · \(shortNanomolar(twoValue))",
            provenance: provenance(group, fallback: two, basis: group.basis),
        ))
    }

    private static func balanceRank(_ group: ComparableGroup, focus _: String) -> Int {
        (group.key.isDeclaredPanel ? 200 : 0) + (group.isHuman ? 100 : 0) + min(group.substanceNames.count, 50)
    }

    /// "100× 1A" / "3× 2A" / "balanced" — the ratio is 5-HT2A Kᵢ ÷ 5-HT1A Kᵢ, so a big number means
    /// the compound needs far less drug at 5-HT1A.
    private static func ratioText(_ ratio: Double) -> String {
        if ratio >= 1.5 { return "\(scaleText(ratio))× 1A" }
        if ratio <= 0.67 { return "\(scaleText(1 / ratio))× 2A" }
        return String(localized: "balanced", comment: "5-HT2A/5-HT1A balance readout when neither dominates")
    }

    private static func scaleText(_ value: Double) -> String {
        value >= 1_000 ? ">1000" : value.formatted(.number.precision(.fractionLength(0 ... 0)))
    }

    private static func spreadTicks(
        _ ticks: [TargetBalanceModel.Tick],
        keeping limit: Int,
    ) -> [TargetBalanceModel.Tick] {
        let sorted = ticks.sorted { $0.ratio < $1.ratio }
        guard sorted.count > limit, limit > 1 else { return sorted }
        let step = Double(sorted.count - 1) / Double(limit - 1)
        var picked: [TargetBalanceModel.Tick] = []
        var seen = Set<String>()
        for index in 0 ..< limit {
            let tick = sorted[Int((Double(index) * step).rounded())]
            if seen.insert(tick.id).inserted { picked.append(tick) }
        }
        return picked
    }
}

// MARK: - Ternary (SERT / DAT / NET)

nonisolated extension ClassSignature {
    /// The transporter triangle. Potency share is the normalized reciprocal of the half-max
    /// concentration, so a point sits nearest the transporter the compound is most potent at.
    ///
    /// A releaser's EC₅₀ and a blocker's Kᵢ/IC₅₀ are never plotted together. MDMA legitimately has
    /// **two** passing triples — Baumann's rat-synaptosome release EC₅₀ and Simmler's human uptake
    /// IC₅₀ — and they must be carried as two separately-labeled triangles, never averaged, so the
    /// rendering offers a basis switch rather than one triangle.
    /// Why ``ternary(substanceName:legs:)`` declined to draw a triangle.
    ///
    /// **Diagnostic only — never rendered.** An empty section is an absence; a paragraph saying
    /// "there is nothing here" is a different thing on screen, and the absence is what the card
    /// wants. This exists so the withholding is answerable in tests and audits instead of being a
    /// nil nobody can account for — 46 of the 82 transporter-class compounds carrying receptor data
    /// take one of these branches, and before this the only way to learn which was to re-derive the
    /// gate by hand.
    nonisolated enum TernaryWithholding: Hashable, Sendable {
        /// No potency value on any of the compound's transporter rows.
        case noPotencyValue
        /// Values exist but none is tied to a `comparable_set` or a citation, so no row was ever
        /// established as part of a panel. May become plottable when a citation lands.
        case noIdentifiableStudy
        /// Fewer than three transporters are covered by any identified study. Never becomes
        /// plottable until someone measures the named ones.
        case partialPanel(missing: [SignatureTarget])
        /// All three are measured, never together on one basis. A refusal, not a gap: a release
        /// EC₅₀ and an uptake Kᵢ differ by orders of magnitude for the same compound.
        case mixedBasis
    }

    /// The cause behind an absent triangle, or `nil` when one renders.
    ///
    /// Returns `nil` for a compound with no transporter rows at all, exactly as ``ternary`` does —
    /// there is no withholding to explain when the literature never measured the thing.
    static func ternaryWithholding(substanceName: String, legs: [SignatureLeg]) -> TernaryWithholding? {
        let transporters: Set<SignatureTarget> = [.sert, .dat, .net]
        let mine = legs.filter { transporters.contains($0.target) && $0.substanceName == substanceName }
        guard !mine.isEmpty else { return nil }
        guard ternary(substanceName: substanceName, legs: legs) == nil else { return nil }

        let measured = mine.filter { leg in
            SignatureBasis.allCases.contains { $0.isPotency && $0.value(in: leg) != nil }
        }
        guard !measured.isEmpty else { return .noPotencyValue }
        let keyed = measured.filter { $0.comparabilityKey != nil }
        guard !keyed.isEmpty else { return .noIdentifiableStudy }
        let covered = Set(keyed.map(\.target))
        guard covered.count == 3 else {
            return .partialPanel(missing: [.sert, .dat, .net].filter { !covered.contains($0) })
        }
        return .mixedBasis
    }

    static func ternary(substanceName: String, legs: [SignatureLeg]) -> ClassSignature? {
        let transporters: Set<SignatureTarget> = [.sert, .dat, .net]
        let relevant = legs.filter { transporters.contains($0.target) }
        let mine = relevant.filter { $0.substanceName == substanceName }
        guard !mine.isEmpty else { return nil }

        let groups = collapseCompatibleCitationGroups(
            SignatureComparability.partition(relevant).filter(\.basis.isPotency),
        )

        func point(_ group: ComparableGroup, _ name: String, isGated: Bool) -> TransporterTernaryModel.Point? {
            guard let sert = group.leg(substance: name, target: .sert).flatMap({ group.basis.value(in: $0) }),
                  let datLeg = group.leg(substance: name, target: .dat),
                  let dat = group.basis.value(in: datLeg),
                  let net = group.leg(substance: name, target: .net).flatMap({ group.basis.value(in: $0) }),
                  sert > 0, dat > 0, net > 0
            else { return nil }
            return TransporterTernaryModel.Point(
                id: "\(group.id):\(name)",
                name: datLeg.labelName,
                shares: .potencyShare(sert: sert, dat: dat, net: net),
                values: .init(sert: sert, dat: dat, net: net),
                isFocus: name == substanceName,
                isGated: isGated,
                popularity: datLeg.popularity,
            )
        }

        struct Candidate {
            let group: ComparableGroup
            let triple: TransporterTernaryModel.Triple
        }

        var candidates: [Candidate] = []
        for group in groups {
            guard let focus = point(group, substanceName, isGated: true) else { continue }
            let peers = group.substanceNames
                .filter { $0 != substanceName }
                .compactMap { point(group, $0, isGated: true) }
            // The population on the same basis, each from its own study: context, not a ranking.
            // Ordered by popularity so the plot can name the recognizable ones — a cloud of
            // anonymous dots asks the reader to take the spread on faith, and "4-Fluoroamphetamine"
            // is not a landmark. One entry per compound: the same drug measured in three studies
            // must not spend three of the labelling slots.
            var seenGhost: Set<String> = []
            let ghosts = groups
                .filter { $0.id != group.id && $0.basis == group.basis }
                .flatMap { other in
                    other.substanceNames
                        .filter { $0 != substanceName }
                        .compactMap { point(other, $0, isGated: false) }
                }
                .sorted { $0.popularity > $1.popularity }
                .filter { seenGhost.insert($0.name).inserted }
            candidates.append(Candidate(
                group: group,
                triple: TransporterTernaryModel.Triple(
                    id: group.id,
                    focus: focus,
                    peers: peers,
                    ghosts: Array(ghosts.prefix(40)),
                    provenance: provenance(group, fallback: group.legs[0], basis: group.basis),
                    action: dominantAction(group.legs),
                ),
            ))
        }

        // Drop an under-annotated citation duplicate when a richer group from the same
        // citation and basis carries the identical focus measurement (e.g. a wiki copy
        // omitting species/assay alongside the primary paper's rat-synaptosome rows).
        var triples = candidates.filter { candidate in
            guard case let .citation(cid, species, assay) = candidate.group.key,
                  species == nil || assay == nil
            else { return true }
            let hasRicherDuplicate = candidates.contains { other in
                guard other.group.id != candidate.group.id,
                      other.group.basis == candidate.group.basis,
                      other.group.citationID == cid,
                      other.triple.focus.values == candidate.triple.focus.values
                else { return false }
                let otherRichness = (other.group.key.isDeclaredPanel ? 4 : 0)
                    + (other.group.species != nil ? 2 : 0)
                    + (other.group.assaySystem != nil ? 1 : 0)
                let myRichness = (species != nil ? 2 : 0) + (assay != nil ? 1 : 0)
                return otherRichness > myRichness
            }
            return !hasRicherDuplicate
        }.map(\.triple)

        guard !triples.isEmpty else { return nil }
        triples.sort { lhs, rhs in
            let lp = lhs.peers.count + (lhs.provenance.isDeclaredPanel ? 10 : 0)
            let rp = rhs.peers.count + (rhs.provenance.isDeclaredPanel ? 10 : 0)
            return lp > rp
        }
        return .ternary(TransporterTernaryModel(triples: triples))
    }

    /// Merge citation-keyed groups from the same `(citationID, basis)` when their
    /// non-nil species and assay-system annotations agree. Declared `comparable_set`
    /// panels and papers reporting conflicting assays (e.g. rat synaptosomes beside
    /// human recombinant cells) remain separate.
    private static func collapseCompatibleCitationGroups(_ groups: [ComparableGroup]) -> [ComparableGroup] {
        struct CiteBasis: Hashable {
            let citationID: Int64
            let basis: SignatureBasis
        }
        var byCiteBasis: [CiteBasis: [ComparableGroup]] = [:]
        for group in groups {
            if case let .citation(cid, _, _) = group.key {
                byCiteBasis[CiteBasis(citationID: cid, basis: group.basis), default: []].append(group)
            }
        }
        var collapsed: [CiteBasis: ComparableGroup] = [:]
        for (citeBasis, bucket) in byCiteBasis where bucket.count > 1 {
            let speciesSet = Set(bucket.compactMap(\.species))
            let assaySet = Set(bucket.compactMap(\.assaySystem))
            guard speciesSet.count <= 1, assaySet.count <= 1 else { continue }
            let key = ComparabilityKey.citation(
                citeBasis.citationID,
                species: speciesSet.first,
                assaySystem: assaySet.first,
            )
            collapsed[citeBasis] = ComparableGroup(
                key: key,
                basis: citeBasis.basis,
                legs: bucket.flatMap(\.legs),
            )
        }
        var emitted: Set<CiteBasis> = []
        var result: [ComparableGroup] = []
        for group in groups {
            if case let .citation(cid, _, _) = group.key {
                let citeBasis = CiteBasis(citationID: cid, basis: group.basis)
                if let merged = collapsed[citeBasis] {
                    if emitted.insert(citeBasis).inserted { result.append(merged) }
                    continue
                }
            }
            result.append(group)
        }
        return result
    }

    private static func dominantAction(_ legs: [SignatureLeg]) -> BindingAction? {
        var counts: [String: Int] = [:]
        for leg in legs {
            guard let action = leg.action else { continue }
            counts[action, default: 0] += 1
        }
        return counts.max { $0.value < $1.value }.flatMap { BindingAction(rawValue: $0.key) }
    }
}

// MARK: - Shared formatting

nonisolated extension ClassSignature {
    /// "Kᵢ 2.5 nM" / "EC₅₀ 22 µM" — nM below 1000, µM above, matching the receptor rows.
    static func concentrationText(_ value: Double, basis: SignatureBasis) -> String {
        "\(basis.symbol) \(shortNanomolar(value))"
    }

    static func shortNanomolar(_ value: Double) -> String {
        if value >= 1_000_000 {
            return "\((value / 1_000_000).formatted(.number.precision(.fractionLength(0 ... 1)))) mM"
        }
        if value >= 1_000 {
            return "\((value / 1_000).formatted(.number.precision(.fractionLength(0 ... 1)))) µM"
        }
        return "\(value.formatted(.number.precision(.fractionLength(0 ... 2)))) nM"
    }
}

nonisolated extension SignatureBasis {
    /// The measurement's symbol, for a value readout (`Kᵢ 2.5 nM`).
    var symbol: String {
        switch self {
        case .ki: "Kᵢ"
        case .ec50: "EC₅₀"
        case .ic50: "IC₅₀"
        case .tau: "τ"
        case .intrinsicActivity, .emax: "%"
        }
    }
}

// MARK: - Models

/// Where a rendering's numbers came from, so the axis line can print its basis. Every signature
/// carries one; an axis is never allowed to be silent about what it measures.
nonisolated struct SignatureProvenance: Hashable, Sendable {
    let basis: SignatureBasis
    /// True when a curator declared the uniform panel (`comparable_set`) rather than the gate having
    /// inferred it from a shared citation.
    let isDeclaredPanel: Bool
    /// `nil` when the group mixes species.
    let species: String?
    let referenceAgonist: String?
    let citationURL: URL?
    let year: Int?

    init(
        basis: SignatureBasis,
        isDeclaredPanel: Bool,
        species: String?,
        referenceAgonist: String?,
        citationURL: URL?,
        year: Int? = nil,
    ) {
        self.basis = basis
        self.isDeclaredPanel = isDeclaredPanel
        self.species = species
        self.referenceAgonist = referenceAgonist
        self.citationURL = citationURL
        self.year = year
    }
}

/// The partial→full efficacy axis.
nonisolated struct EfficacyAxisModel: Sendable {
    nonisolated struct Mark: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        /// Position on the axis: percent of the reference agonist (τ is stored as its ratio ×100).
        let percent: Double
        let valueText: String
        let isFocus: Bool
        /// Solid when this compound was measured in the same experiment as the focus; hollow when it
        /// is the same measure from a different study.
        let isGated: Bool
    }

    let focus: Mark
    let marks: [Mark]
    let headline: LocalizedStringResource?
    let provenance: SignatureProvenance
    /// True when at least one peer shares the focus's experiment. False means the whole ladder ranks
    /// across studies, and the caption has to say so.
    let isGated: Bool

    /// Degrade to a static readout when only one tier is present rather than drawing a
    /// single-tick axis.
    var isStaticReadout: Bool {
        marks.count < 2
    }

    /// Axis maximum: the reference agonist anchors 100 %, but a super-agonist (methadone at 116 % of
    /// DAMGO) must not fall off the end.
    var axisMaximum: Double {
        max(100, (marks.map(\.percent).max() ?? 100) * 1.04)
    }
}

/// The two-target balance arc (5-HT2A ↔ 5-HT1A).
nonisolated struct TargetBalanceModel: Sendable {
    nonisolated struct Tick: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        /// 5-HT2A Kᵢ ÷ 5-HT1A Kᵢ. Above 1 = 5-HT1A-selective.
        let ratio: Double
        let isFocus: Bool
        /// Solid when this tick's pair of Kᵢ values comes from the focus's own
        /// comparable group (same study or declared panel); hollow when it is
        /// cross-study context. The focus tick itself only exists when gated —
        /// an ungated focus renders as a withheld card, never a tick.
        let isGated: Bool

        /// 0 (fully 5-HT2A) … 1 (fully 5-HT1A) — two decades either side of parity.
        var position: Double {
            min(0.97, max(0.03, 0.5 + log10(max(ratio, 1e-6)) / 4))
        }
    }

    /// `nil` when no single study measured both receptors — the arc is not drawn and the card
    /// shows ``valueText`` alone. No note explains the absence: a ratio built from two studies is
    /// not a ratio, and the card's answer to that is to show the one value it has, not a paragraph.
    let focus: Tick?
    let ticks: [Tick]
    let ratioText: String
    let valueText: String
    let provenance: SignatureProvenance?

    var leadingPole: String {
        SignatureTarget.serotonin2A.label
    }
    var trailingPole: String {
        SignatureTarget.serotonin1A.label
    }
}

/// The SERT / DAT / NET triangle, one triple per gated study.
nonisolated struct TransporterTernaryModel: Hashable, Sendable {
    nonisolated struct Shares: Hashable, Sendable {
        let sert: Double
        let dat: Double
        let net: Double

        /// Potency share: the normalized reciprocal of each half-max concentration.
        static func potencyShare(sert: Double, dat: Double, net: Double) -> Shares {
            let inverses = (s: 1 / sert, d: 1 / dat, n: 1 / net)
            let sum = inverses.s + inverses.d + inverses.n
            guard sum > 0 else { return Shares(sert: 1 / 3, dat: 1 / 3, net: 1 / 3) }
            return Shares(sert: inverses.s / sum, dat: inverses.d / sum, net: inverses.n / sum)
        }
    }

    nonisolated struct Values: Hashable, Sendable {
        let sert: Double
        let dat: Double
        let net: Double
    }

    nonisolated struct Point: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let shares: Shares
        let values: Values
        let isFocus: Bool
        /// Solid when measured in the focus's own experiment; hollow context otherwise.
        let isGated: Bool
        /// Wikipedia-pageview popularity [0,1] — decides which context dots get named.
        let popularity: Double
    }

    nonisolated struct Triple: Identifiable, Hashable, Sendable {
        let id: String
        let focus: Point
        /// Compounds measured beside the focus in the same experiment.
        let peers: [Point]
        /// The rest of the library on the same basis — each its own study, drawn faint and unlabeled.
        let ghosts: [Point]
        let provenance: SignatureProvenance
        let action: BindingAction?
    }

    let triples: [Triple]
}
