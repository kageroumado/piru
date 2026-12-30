import Foundation
import SwiftData

/// An immutable snapshot of the person's **current state** — the substances still
/// on board, what each feels like right now (phase, subjective intensity, time to
/// the next phase), and how each is clearing.
///
/// Built once on the main actor from live dose data via ``build(from:colors:now:)``,
/// then handed to the off-main renderers: ``markdown(locale:calendar:)`` for the
/// plain-text export and `SessionReportView` for the PDF. Value types with every
/// `@MainActor` lookup pre-resolved, so both renderers run off the main actor.
///
/// Scope is the **active session only** (`build` returns `nil` when nothing is on
/// board). The **subjective** section is per-dose (each dose's phase is distinct
/// and meaningful), while **elimination** groups redoses of the same substance
/// into one combined PK curve — first-order superposes linearly, alcohol runs the
/// zero-order ceiling model.
struct SessionStateExport {
    let generatedAt: Date
    let sessionStart: Date
    /// Per-dose subjective state.
    let substances: [SubstanceState]
    /// Per-substance combined elimination.
    let eliminations: [EliminationGroup]
    let interactions: [InteractionLine]
    /// `true` when the session is currently active (some dose still on board) —
    /// drives the "right now" chrome (current phase/intensity, now-markers,
    /// generated timestamp). `false` for a historical session, which renders the
    /// same report without any now-relative bits.
    let isLive: Bool
    /// The session's timestamped notes (empty when the host has none to give).
    var notes: [NoteLine] = []

    var isEmpty: Bool {
        substances.isEmpty
    }

    /// One note, resolved for rendering: its T+ from the session start, the
    /// structure line, and the descriptor names the vocabulary resolves.
    struct NoteLine: Identifiable {
        let id: UUID
        let timestamp: Date
        let kind: SessionNote.Kind
        let text: String
        let structure: String
        let descriptors: [String]
    }

    /// Subjective effect phase, mirroring ``DosePhase``.
    enum Phase: String, CaseIterable {
        case onset
        case comeup
        case peak
        case offset
        case after
    }

    /// The next phase the person will enter, and when.
    struct NextPhase {
        let phase: Phase
        let at: Date
    }

    /// How a substance is clearing (combined across its doses).
    enum Elimination {
        /// First-order (Bateman) clearance from a known half-life.
        case firstOrder(
            halfLifeMinutes: Double,
            amountRemaining: Double,
            fractionRemaining: Double,
            t50: Date,
            t90: Date,
            cleared: Date,
        )
        /// Zero-order (capacity-limited) clearance — alcohol.
        case zeroOrder(
            gramsRemaining: Double,
            fractionRemaining: Double,
            t50: Date,
            t90: Date,
            modelZero: Date,
        )
        /// No half-life data — elimination can't be modeled for this substance.
        case unknown
    }

    struct SubstanceState: Identifiable {
        let id: UUID
        let name: String
        let amount: Double
        let unit: String
        let route: String
        let doseTimestamp: Date
        let endTime: Date?

        /// Subjective — right now.
        let phase: Phase
        /// `0…1` of this dose's own peak (not a measure of impairment).
        let intensity: Double
        /// `0…1` through the effect curve.
        let progress: Double
        let totalMinutes: Double
        /// Cumulative phase-end positions as fractions of `totalMinutes`
        /// `[onsetEnd, comeupEnd, peakEnd, offsetEnd]` — drives the PDF timeline bar.
        let phaseBoundaries: [Double]
        /// `nil` once past the offset (at/after baseline).
        let next: NextPhase?
        let baselineAt: Date
        /// Normalized `0…1` subjective effect over `totalMinutes` (PDF chart).
        let effectCurve: [Double]
    }

    /// One substance's combined elimination — all its active doses superposed.
    struct EliminationGroup: Identifiable {
        let id: String
        let name: String
        let doseCount: Int
        let model: Elimination
        /// Absolute amount in body (``unit``) over `horizonMinutes` measured from
        /// `groupStart`. Empty when unmodellable.
        let curve: [Double]
        let unit: String
        let horizonMinutes: Double
        /// Earliest dose in the group — the curve/decay-table time origin.
        let groupStart: Date
    }

    struct InteractionLine: Identifiable {
        let id: UUID
        let severity: InteractionSeverity
        let a: String
        let b: String
        let detail: String
    }
}

// MARK: - Build (main actor)

extension SessionStateExport {
    private static let effectSamples = 80
    private static let elimSamples = 100
    /// A session counts as "live" only if its most recent still-active dose was
    /// taken within this many hours — otherwise it exports as a historical report.
    private static let liveWindowHours: Double = 18

    @MainActor
    static func build(from allEntries: [DoseEntry], colors: [SubstanceColor], notes: [SessionNote] = [], now: Date = .now) -> SessionStateExport? {
        // A currently-active session reports only its live doses ("right now");
        // a session with nothing recent on board reports all its doses as a
        // historical record — same layout, without the now-relative chrome.
        //
        // Liveness requires an active dose taken *recently* (within
        // `liveWindowHours`), not merely one still inside its modeled window: a
        // long-acting compound (a vitamin, a depot) can read as "active" for
        // weeks, which must not make a days-old session render as happening now.
        let logged = allEntries.filter { $0.timestamp <= now }
        let active = InteractionChecker.activeEntries(from: logged, at: now)
        let isLive = Self.isLive(active: active, now: now)
        let working = isLive ? active : logged
        guard !working.isEmpty else { return nil }
        let tintMap = colors.tintMap

        // Per-dose subjective states.
        var states: [SubstanceState] = []
        for entry in working {
            if let state = makeSubjectiveState(entry: entry, tintMap: tintMap, now: now) {
                states.append(state)
            }
        }
        guard !states.isEmpty else { return nil }
        states.sort { $0.doseTimestamp < $1.doseTimestamp }

        // A shared pool retains mass from drinks outside their individual
        // effect windows. Only independent elimination follows the live filter.
        let eliminations = eliminationPools(of: logged, onBoard: isLive ? Set(working.map(\.id)) : nil)
            .compactMap { eliminationGroup(for: $0, now: now) }

        let names = Array(Set(working.map(\.substance)))
        let workingLower = Set(working.map { $0.substance.lowercased() })
        let lines = InteractionChecker.checkBatch(names, against: working, policy: .explore)
            .filter { workingLower.contains($0.substanceA.lowercased()) && workingLower.contains($0.substanceB.lowercased()) }
            .map { result in
                InteractionLine(
                    id: UUID(),
                    severity: result.severity,
                    a: result.titleA,
                    b: result.titleB,
                    detail: cleanDescription(result.description),
                )
            }

        let start = (states.map(\.doseTimestamp) + eliminations.map(\.groupStart)).min() ?? now
        let ontology = SubjectiveEffectOntology.shared
        let noteLines = notes
            .filter { $0.kind != .summary && $0.hasContent }
            .sorted { $0.timestamp < $1.timestamp }
            .map { note in
                NoteLine(
                    id: note.id, timestamp: note.timestamp, kind: note.kind, text: note.text,
                    structure: TripReport.structureLine(
                        shulgin: note.shulgin, mood: note.mood, energy: note.energy,
                        social: note.social, worked: note.worked,
                        heartRate: note.heartRate.map(\.roundedForDisplay),
                    ),
                    descriptors: note.descriptors.compactMap(ontology.name(for:)),
                )
            }
        return SessionStateExport(
            generatedAt: now,
            sessionStart: start,
            substances: states,
            eliminations: eliminations,
            interactions: lines,
            isLive: isLive,
            notes: noteLines,
        )
    }

    // MARK: Liveness

    /// Whether a session with these doses is happening now: one of them is still inside its
    /// modeled window and was taken within the last 18 hours. A long-acting compound can read
    /// as active for weeks, which must not make a days-old session read as live.
    @MainActor
    static func isLive(_ entries: [DoseEntry], now: Date) -> Bool {
        isLive(active: InteractionChecker.activeEntries(from: entries.filter { $0.timestamp <= now }, at: now), now: now)
    }

    private static func isLive(active: [DoseEntry], now: Date) -> Bool {
        active.map(\.timestamp).max().map { now.timeIntervalSince($0) < liveWindowHours * 3_600 } ?? false
    }

    // MARK: Subjective

    @MainActor
    private static func makeSubjectiveState(entry: DoseEntry, tintMap: [String: P3Color], now: Date) -> SubstanceState? {
        let tint = SubstancePalette.tint(for: entry.substance, tintMap: tintMap)
        guard let curve = ActiveSubstanceState.from(entry: entry, tint: tint) else { return nil }

        let elapsed = max(0, now.timeIntervalSince(curve.doseTimestamp) / 60)
        let total = max(curve.totalMinutes, 1)

        var effect: [Double] = []
        effect.reserveCapacity(effectSamples + 1)
        for i in 0 ... effectSamples {
            let m = Double(i) / Double(effectSamples) * total
            effect.append(TimelineCurveModel.intensity(at: m, for: curve))
        }

        return SubstanceState(
            id: entry.id,
            // Per-dose, so it can show the brand the dose was logged as ("Concerta"),
            // not the canonical "Methylphenidate" — same resolver the journal uses.
            name: DoseTitle.resolve(for: entry),
            amount: entry.amount,
            unit: entry.unit,
            route: curve.route,
            doseTimestamp: curve.doseTimestamp,
            endTime: entry.endTime.flatMap { $0 > entry.timestamp ? $0 : nil },
            phase: mapPhase(DosePhase.at(curve, elapsedMinutes: elapsed)),
            intensity: min(1, max(0, TimelineCurveModel.intensity(at: elapsed, for: curve))),
            progress: min(1, max(0, elapsed / total)),
            totalMinutes: total,
            phaseBoundaries: [curve.onsetEndMinutes, curve.comeupEndMinutes, curve.peakEndMinutes, curve.offsetEndMinutes].map { min(1, max(0, $0 / total)) },
            next: nextPhase(after: elapsed, curve: curve),
            baselineAt: curve.doseTimestamp.addingTimeInterval(total * 60),
            effectCurve: effect,
        )
    }

    private static func mapPhase(_ phase: DosePhase) -> Phase {
        switch phase {
        case .onset: .onset
        case .comeup: .comeup
        case .peak: .peak
        case .offset: .offset
        case .afterglow: .after
        }
    }

    private static func nextPhase(after elapsed: Double, curve: ActiveSubstanceState) -> NextPhase? {
        let ts = curve.doseTimestamp
        func at(_ minutes: Double) -> Date {
            ts.addingTimeInterval(minutes * 60)
        }
        if elapsed < curve.onsetEndMinutes { return NextPhase(phase: .comeup, at: at(curve.onsetEndMinutes)) }
        if elapsed < curve.comeupEndMinutes { return NextPhase(phase: .peak, at: at(curve.comeupEndMinutes)) }
        if elapsed < curve.peakEndMinutes { return NextPhase(phase: .offset, at: at(curve.peakEndMinutes)) }
        if elapsed < curve.offsetEndMinutes { return NextPhase(phase: .after, at: at(curve.offsetEndMinutes)) }
        return nil
    }

    // MARK: Elimination (combined per substance)

    /// One substance's doses, cleared together, under the title the session shows for them.
    struct EliminationPool {
        let name: String
        let entries: [DoseEntry]
    }

    /// `logged` grouped by canonical substance, in first-dose order, so each combined
    /// body-load curve stays correct. A personal relabel outranks both brand and canonical;
    /// otherwise a brand every dose shares titles the group (with crushed noted when
    /// applicable), and mixed forms fall back to the localized canonical title.
    ///
    /// With `onBoard`, a dose outside it is left out unless its substance clears at a fixed
    /// rate: that pool still holds mass from drinks past their own effect windows.
    @MainActor
    static func eliminationPools(of logged: [DoseEntry], onBoard: Set<UUID>?) -> [EliminationPool] {
        var order: [String] = []
        var groups: [String: (canonical: String, fallback: String, entries: [DoseEntry], products: Set<String>)] = [:]
        for entry in logged {
            let substance = SubstanceLibrary.lookup(entry.substance)
            if let onBoard, !onBoard.contains(entry.id),
               SubstanceStore.shared.zeroOrderKinetics(
                   forSubstanceName: substance?.name ?? entry.substance,
                   weightKg: UserProfileStore.shared.effectiveWeightKg,
               ) == nil { continue }
            let canonical = substance?.name ?? entry.substance
            let fallback = substance?.displayTitle ?? entry.substance
            let key = canonical.lowercased()
            if groups[key] == nil { order.append(key); groups[key] = (canonical, fallback, [], []) }
            groups[key]?.entries.append(entry)
            let product = entry.productName?.trimmingCharacters(in: .whitespaces) ?? ""
            let labeled = product.isEmpty ? "" : DoseTitle.productTitle(product, releaseForm: entry.releaseForm)
            groups[key]?.products.insert(labeled)
        }
        return order.compactMap { key -> EliminationPool? in
            guard let group = groups[key] else { return nil }
            let brand = (group.products.count == 1 && !group.products.contains("")) ? group.products.first : nil
            let title = CustomSubstanceStore.shared.displayName(
                for: group.canonical,
                fallback: brand ?? group.fallback,
            )
            return EliminationPool(name: title, entries: group.entries)
        }
    }

    /// The combined clearance of one pool, `nil` for a pool with no dose.
    @MainActor
    static func eliminationGroup(for pool: EliminationPool, now: Date) -> EliminationGroup? {
        makeEliminationGroup(name: pool.name, entries: pool.entries, now: now)
    }

    /// Per-dose first-order kinetics contributing to a substance's combined curve.
    private struct FirstOrderDose { let offsetMinutes, amount: Double; let kinetics: DoseKinetics }
    /// Per-dose zero-order (alcohol) contribution.
    private struct ZeroOrderDose { let offsetMinutes, doseMg, consumptionDurationMinutes: Double }

    @MainActor
    private static func makeEliminationGroup(name: String, entries: [DoseEntry], now: Date) -> EliminationGroup? {
        guard let earliest = entries.map(\.timestamp).min() else { return nil }
        let substance = SubstanceLibrary.lookup(entries.first?.substance ?? name)
        // Whether this substance clears at a fixed mass-per-time is a database fact
        // (`zero_order_kinetics`), the same one the timeline curve switches on — so the
        // elimination readout and the curve can never disagree about which model a dose is under.
        let zeroOrder = SubstanceStore.shared.zeroOrderKinetics(
            forSubstanceName: substance?.name ?? name,
            weightKg: UserProfileStore.shared.effectiveWeightKg,
        )

        // A group containing a dose whose form we don't model can't be totalled:
        // this curve is the *combined* body load for the substance, so one
        // unmodeled extended-release dose in it makes the sum unknowable, not
        // merely approximate. Products with an authored release profile (or
        // depot forms) stay modeled; unmodeled forms report `.unknown`.
        if entries.contains(where: { !PKResolver.isDepot(entry: $0) && !$0.hasModeledRelease }) {
            return EliminationGroup(
                id: name.lowercased(), name: name, doseCount: entries.count, model: .unknown,
                curve: [], unit: entries.first?.unit ?? "mg", horizonMinutes: 1, groupStart: earliest,
            )
        }

        func offset(_ entry: DoseEntry) -> Double {
            entry.timestamp.timeIntervalSince(earliest) / 60
        }

        // Zero-order (alcohol) path.
        if let zeroOrder {
            let doses = entries.compactMap { entry -> ZeroOrderDose? in
                guard let mg = TimelineCurveModel.zeroOrderDoseMilligrams(amount: entry.amount, unit: entry.unit) else { return nil }
                return ZeroOrderDose(
                    offsetMinutes: offset(entry),
                    doseMg: mg,
                    consumptionDurationMinutes: entry.consumptionDurationMinutes ?? 0,
                )
            }
            if !doses.isEmpty {
                return zeroOrderGroup(name: name, kinetics: zeroOrder, doses: doses, groupStart: earliest, doseCount: entries.count, now: now)
            }
        }

        // First-order path.
        guard let halfLife = resolveHalfLife(substance: substance, name: name), halfLife > 0 else {
            return EliminationGroup(id: name.lowercased(), name: name, doseCount: entries.count, model: .unknown, curve: [], unit: entries.first?.unit ?? "mg", horizonMinutes: 1, groupStart: earliest)
        }
        // Summed in the unit most doses share — 500 mg + 1 g is 1 500 mg, not 501
        // of anything. A dose in another unit family (mL against mg) can't join
        // the total and is left out of the curve.
        let quantified = entries.compactMap { entry in (substance?.quantity(of: entry) ?? entry.quantity).map { (entry, $0) } }
        guard let unitOf = DoseQuantity.reference(among: quantified.map(\.1)),
              let first = quantified.first(where: { $0.1.family == unitOf.family })?.0 else {
            return EliminationGroup(id: name.lowercased(), name: name, doseCount: entries.count, model: .unknown, curve: [], unit: entries.first?.unit ?? "mg", horizonMinutes: 1, groupStart: earliest)
        }
        let doses = quantified.compactMap { entry, dose -> FirstOrderDose? in
            guard let value = dose.value(inUnitOf: unitOf) else { return nil }
            let isDepot = PKResolver.isDepot(entry: entry)
            let entryHalfLife = PKResolver.halfLifeMinutes(for: entry, substance: substance) ?? halfLife
            let kinetics = PKResolver.kinetics(
                for: entry.releaseFields,
                substance: substance,
                halfLifeMinutes: entryHalfLife,
                isDepot: isDepot,
            )
            return FirstOrderDose(offsetMinutes: offset(entry), amount: value, kinetics: kinetics)
        }
        return firstOrderGroup(name: name, halfLife: halfLife, doses: doses, unit: first.unit, groupStart: earliest, doseCount: entries.count, now: now)
    }

    private static func firstOrderGroup(name: String, halfLife: Double, doses: [FirstOrderDose], unit: String, groupStart: Date, doseCount: Int, now: Date) -> EliminationGroup {
        let totalDosed = doses.reduce(0) { $0 + $1.amount }
        func body(_ global: Double) -> Double {
            doses.reduce(0.0) { acc, dose in
                let t = global - dose.offsetMinutes
                return t >= 0 ? acc + dose.amount * dose.kinetics.fractionRemaining(at: t) : acc
            }
        }
        let maxOffset = doses.map { $0.offsetMinutes + $0.kinetics.releaseEndMinutes }.max() ?? 0
        let cap = maxOffset + halfLife * 20
        let cross = crossings(body: body, total: totalDosed, targets: [0.5, 0.1, 0.03], cap: cap)
        let horizon = max(cross[2], 1)
        let nowGlobal = max(0, now.timeIntervalSince(groupStart) / 60)
        let remaining = body(nowGlobal)

        return EliminationGroup(
            id: name.lowercased(),
            name: name,
            doseCount: doseCount,
            model: .firstOrder(
                halfLifeMinutes: halfLife,
                amountRemaining: remaining,
                fractionRemaining: totalDosed > 0 ? min(1, remaining / totalDosed) : 0,
                t50: groupStart.addingTimeInterval(cross[0] * 60),
                t90: groupStart.addingTimeInterval(cross[1] * 60),
                cleared: groupStart.addingTimeInterval(cross[2] * 60),
            ),
            curve: sampleCurve(body: body, horizon: horizon),
            unit: unit,
            horizonMinutes: horizon,
            groupStart: groupStart,
        )
    }

    private static func zeroOrderGroup(name: String, kinetics: PKModel.ZeroOrderKinetics, doses: [ZeroOrderDose], groupStart: Date, doseCount: Int, now: Date) -> EliminationGroup {
        let totalGrams = doses.reduce(0.0) { $0 + $1.doseMg } / 1_000
        let course = PKModel.ZeroOrderCourse(
            doses: doses.map { dose in
                let start = groupStart.addingTimeInterval(dose.offsetMinutes * 60)
                let end = dose.consumptionDurationMinutes > 0
                    ? start.addingTimeInterval(dose.consumptionDurationMinutes * 60)
                    : nil
                return PKModel.ZeroOrderCourse.Dose(timestamp: start, amountMg: dose.doseMg, endTime: end)
            },
            kinetics: kinetics,
        )
        func body(_ global: Double) -> Double { // grams
            course.content(at: groupStart.addingTimeInterval(global * 60)).remainingMg / kinetics.bioavailability / 1_000
        }
        let maxOffset = doses.map { $0.offsetMinutes + $0.consumptionDurationMinutes }.max() ?? 0
        let cap = maxOffset + totalGrams * 1_000 / kinetics.vmaxMgPerMin + 180
        let cross = [0.5, 0.1, 0.02].map { fraction in
            course.dateUntilRemaining(fraction * totalGrams * 1_000 * kinetics.bioavailability)
                .map { $0.timeIntervalSince(groupStart) / 60 } ?? cap
        }
        let horizon = max(cross[2], 1)
        let nowGlobal = max(0, now.timeIntervalSince(groupStart) / 60)
        let remaining = body(nowGlobal)

        return EliminationGroup(
            id: name.lowercased(),
            name: name,
            doseCount: doseCount,
            model: .zeroOrder(
                gramsRemaining: remaining,
                fractionRemaining: totalGrams > 0 ? min(1, remaining / totalGrams) : 0,
                t50: groupStart.addingTimeInterval(cross[0] * 60),
                t90: groupStart.addingTimeInterval(cross[1] * 60),
                modelZero: groupStart.addingTimeInterval(cross[2] * 60),
            ),
            curve: sampleCurve(body: body, horizon: horizon),
            unit: "g",
            horizonMinutes: horizon,
            groupStart: groupStart,
        )
    }

    /// Global-time crossings: for each `target` fraction of `total`, the first
    /// minute *after the combined peak* at which body-load falls to that level.
    private static func crossings(body: (Double) -> Double, total: Double, targets: [Double], cap: Double) -> [Double] {
        guard total > 0, cap > 0 else { return targets.map { _ in cap } }
        let step = max(1.0, cap / 4_000)
        var peakGlobal = 0.0
        var peakValue = body(0)
        var global = 0.0
        while global <= cap {
            let value = body(global)
            if value > peakValue { peakValue = value; peakGlobal = global }
            global += step
        }
        return targets.map { target in
            let threshold = target * total
            var t = peakGlobal
            while t <= cap {
                if body(t) <= threshold { return t }
                t += step
            }
            return cap
        }
    }

    private static func sampleCurve(body: (Double) -> Double, horizon: Double) -> [Double] {
        var samples: [Double] = []
        samples.reserveCapacity(elimSamples + 1)
        for i in 0 ... elimSamples {
            samples.append(body(Double(i) / Double(elimSamples) * horizon))
        }
        return samples
    }

    // MARK: Resolution helpers (mirror ActiveSubstanceCalculator)

    private static func resolveHalfLife(substance: Substance?, name: String) -> Double? {
        if let substance, let hl = ActiveSubstanceState.resolveHalfLifeMinutes(substance: substance, name: name) {
            return hl
        }
        return nil
    }

    /// Trim raw CYP/FDA-label fragments from an interaction description, matching
    /// the cleanup the medical PDF does, so exported text stays readable.
    static func cleanDescription(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let end = trimmed.firstIndex(where: { $0 == "." }) {
            let first = String(trimmed[..<end]).trimmingCharacters(in: .whitespaces)
            if first.count >= 12 { return first + "." }
        }
        return trimmed
    }
}
