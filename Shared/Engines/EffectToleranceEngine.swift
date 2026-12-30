import Foundation

/// Per-receptor tolerance replay and 7-day rolling multi-day Insights simulator for Effect Engine v3.2.
///
/// Mirrors `piru-effect-model/v3/tolerance.js` and `simulateMultiDay` in `v3/engine.js` (commit `2b75434`):
/// - Independently integrates 8 receptor channels (`DAT`, `NET`, `SERT`, `AUTONOMIC`, `OPIOID`, `GABA`,
///   `SEROTONIN_2A`, `NMDA`) with negative-time history support and strictly causal 24 h escalation.
/// - Runs 3-hour causal rolling tolerance knots across multi-day windows, `[-96 h, -24 h)` carryover
///   warm-up, `[-24 h, 0)` pre-window PK/PD, and a `12 h` post-window tail for the final night's Sleep Horizon.
nonisolated enum EffectToleranceEngine {
    enum Channel: String, CaseIterable, Hashable, Sendable {
        case dat = "DAT"
        case net = "NET"
        case sert = "SERT"
        case autonomic = "AUTONOMIC"
        case opioid = "OPIOID"
        case gaba = "GABA"
        case serotonin2A = "SEROTONIN_2A"
        case nmda = "NMDA"
    }

    struct ChannelParams: Equatable, Sendable {
        let adaptiveMax: Double
        let tauAdaptiveDays: Double
        let deepMax: Double
        let tauDeepDays: Double
        let tauChronicDays: Double
        let escalationDoseThresholdRatio: Double
    }

    struct LayerState: Equatable, Hashable, Sendable {
        var sAdaptive: Double = 0.0
        var sDeep: Double = 0.0
        var chronic: Double = 0.0
    }

    struct ReplayResult: Equatable, Hashable, Sendable {
        var tolerance: EffectToleranceInput
        var layers: [Channel: LayerState]

        static var naive: Self {
            var emptyLayers: [Channel: LayerState] = [:]
            for c in Channel.allCases { emptyLayers[c] = LayerState() }
            return Self(tolerance: .naive, layers: emptyLayers)
        }
    }

    /// One historical dose for tolerance replay and multi-day rolling simulation.
    /// Supply `params` directly when resolved from `SubstanceModelDatabase`, or leave `nil` to
    /// resolve from `EffectSubstanceCatalog`.
    struct HistoricalDose: Hashable, Sendable {
        let substance: String
        let mg: Double
        /// Hours relative to evaluation / window origin (may be negative).
        let hours: Double
        let route: EffectRouteProfile
        let product: String?
        let isomer: String?
        let releaseInputs: [EffectReleaseInput]?
        let mealLagHours: Double
        let durationHours: Double
        /// Pre-resolved params & ceiling when sourced from Piru's bundled DB.
        let params: SubstanceModelParams?
        let ceilingMg: Double?

        init(
            substance: String,
            mg: Double,
            hours: Double,
            route: EffectRouteProfile = .oral,
            product: String? = nil,
            isomer: String? = nil,
            releaseInputs: [EffectReleaseInput]? = nil,
            mealLagHours: Double = 0,
            durationHours: Double = 0,
            params: SubstanceModelParams? = nil,
            ceilingMg: Double? = nil,
        ) {
            self.substance = substance
            self.mg = mg
            self.hours = hours
            self.route = route
            self.product = product
            self.isomer = isomer
            self.releaseInputs = releaseInputs
            self.mealLagHours = mealLagHours
            self.durationHours = max(0, durationHours)
            self.params = params
            self.ceilingMg = ceilingMg
        }
    }

    struct MultiDaySummary: Equatable, Hashable, Sendable, Identifiable {
        let day: Int
        let sDAT: Double
        let sNET: Double
        let moodMax: Double
        let moodMin: Double
        let focusMax: Double
        let focusMin: Double
        let bodyMax: Double
        let hrMax: Double
        let sleepDelayHours: Double
        let sleepCensored: Bool
        let depressantSafetyFlag: Bool
        /// `true` when modeled pharmacology deviated meaningfully from sober
        /// baseline on this day (any mood/focus excursion from personal baseline,
        /// physical body load, sleep delay, or depressant safety load).
        let hasActiveEffect: Bool

        init(
            day: Int,
            sDAT: Double,
            sNET: Double,
            moodMax: Double,
            moodMin: Double,
            focusMax: Double,
            focusMin: Double,
            bodyMax: Double,
            hrMax: Double,
            sleepDelayHours: Double,
            sleepCensored: Bool,
            depressantSafetyFlag: Bool,
            hasActiveEffect: Bool = true,
        ) {
            self.day = day
            self.sDAT = sDAT
            self.sNET = sNET
            self.moodMax = moodMax
            self.moodMin = moodMin
            self.focusMax = focusMax
            self.focusMin = focusMin
            self.bodyMax = bodyMax
            self.hrMax = hrMax
            self.sleepDelayHours = sleepDelayHours
            self.sleepCensored = sleepCensored
            self.depressantSafetyFlag = depressantSafetyFlag
            self.hasActiveEffect = hasActiveEffect
        }

        var id: Int { day }
    }

    struct MultiDayResult: Equatable, Sendable {
        let timeline: EffectTimeline
        let days: [MultiDaySummary]
        let sDATSeries: [Double]
    }

    static let channelParams: [Channel: ChannelParams] = [
        .dat: ChannelParams(adaptiveMax: 1.45, tauAdaptiveDays: 6.0, deepMax: 1.40, tauDeepDays: 180.0, tauChronicDays: 21.0, escalationDoseThresholdRatio: 1.5),
        .net: ChannelParams(adaptiveMax: 0.90, tauAdaptiveDays: 6.0, deepMax: 1.00, tauDeepDays: 180.0, tauChronicDays: 21.0, escalationDoseThresholdRatio: 1.5),
        .sert: ChannelParams(adaptiveMax: 0.85, tauAdaptiveDays: 14.0, deepMax: 1.20, tauDeepDays: 180.0, tauChronicDays: 21.0, escalationDoseThresholdRatio: 1.5),
        .autonomic: ChannelParams(adaptiveMax: 0.70, tauAdaptiveDays: 7.0, deepMax: 0.40, tauDeepDays: 120.0, tauChronicDays: 21.0, escalationDoseThresholdRatio: 2.0),
        .opioid: ChannelParams(adaptiveMax: 1.30, tauAdaptiveDays: 7.0, deepMax: 0.90, tauDeepDays: 90.0, tauChronicDays: 21.0, escalationDoseThresholdRatio: 2.0),
        .gaba: ChannelParams(adaptiveMax: 1.05, tauAdaptiveDays: 10.0, deepMax: 0.70, tauDeepDays: 90.0, tauChronicDays: 21.0, escalationDoseThresholdRatio: 2.0),
        .serotonin2A: ChannelParams(adaptiveMax: 2.20, tauAdaptiveDays: 3.5, deepMax: 0.0, tauDeepDays: 60.0, tauChronicDays: 14.0, escalationDoseThresholdRatio: 2.0),
        .nmda: ChannelParams(adaptiveMax: 1.25, tauAdaptiveDays: 7.0, deepMax: 0.70, tauDeepDays: 180.0, tauChronicDays: 21.0, escalationDoseThresholdRatio: 2.0),
    ]

    @inline(__always)
    private static func stepLeaky(_ current: Double, target: Double, dtHours: Double, tauHours: Double) -> Double {
        guard dtHours > 0, tauHours > 0 else { return current }
        return target + (current - target) * exp(-dtHours / tauHours)
    }

    private struct ResolvedGroup {
        let key: String
        let params: SubstanceModelParams
        let ceilingMg: Double
        var doses: [EffectDose]
    }

    private struct ResolvedHistory {
        var groups: [ResolvedGroup]
        /// `false` when two doses of one group resolved to different parameters or ceilings, so
        /// which of them comes first in the history decides what the whole group is modeled as.
        var uniform: Bool
    }

    private static func resolveGroups(from history: [HistoricalDose], shiftBy originHours: Double) -> ResolvedHistory {
        var order: [String] = []
        var groups: [String: ResolvedGroup] = [:]
        var uniform = true

        for d in history where d.mg > 0 {
            let resolvedKey: String
            let resolvedParams: SubstanceModelParams
            let resolvedRelease: [EffectReleaseInput]?
            let resolvedCeiling: Double

            if let explicit = d.params {
                let norm = d.substance.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let iso = d.isomer?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
                resolvedKey = iso.isEmpty ? norm : "\(norm)|\(iso)"
                resolvedParams = explicit
                resolvedRelease = d.releaseInputs
                resolvedCeiling = d.ceilingMg ?? EffectSubstanceCatalog.therapeuticCeilingMg[norm] ?? explicit.refDoseMg
            } else if let cat = EffectSubstanceCatalog.resolve(name: d.substance, product: d.product, isomer: d.isomer) {
                resolvedKey = cat.id
                resolvedParams = cat.params
                resolvedRelease = d.releaseInputs ?? cat.releaseInputs
                resolvedCeiling = d.ceilingMg ?? cat.therapeuticCeilingMg
            } else {
                continue
            }

            let dose = EffectDose(
                t: d.hours - originHours,
                mg: d.mg,
                route: d.route,
                releaseInputs: resolvedRelease,
                mealLagHours: d.mealLagHours,
                durationHours: d.durationHours,
            )
            let ceiling = max(resolvedCeiling, 1e-6)
            if let existing = groups[resolvedKey] {
                if existing.params != resolvedParams || existing.ceilingMg != ceiling { uniform = false }
                groups[resolvedKey]!.doses.append(dose)
            } else {
                order.append(resolvedKey)
                groups[resolvedKey] = ResolvedGroup(
                    key: resolvedKey,
                    params: resolvedParams,
                    ceilingMg: ceiling,
                    doses: [dose],
                )
            }
        }

        return ResolvedHistory(groups: order.compactMap { groups[$0] }, uniform: uniform)
    }

    /// One `Double` per receptor channel, as a fixed eight-slot value so the replay's step loop
    /// builds no dictionary.
    private struct ChannelValues {
        var dat = 0.0
        var net = 0.0
        var sert = 0.0
        var autonomic = 0.0
        var opioid = 0.0
        var gaba = 0.0
        var serotonin2A = 0.0
        var nmda = 0.0

        subscript(channel: Channel) -> Double {
            switch channel {
            case .dat: dat
            case .net: net
            case .sert: sert
            case .autonomic: autonomic
            case .opioid: opioid
            case .gaba: gaba
            case .serotonin2A: serotonin2A
            case .nmda: nmda
            }
        }
    }

    /// One ``LayerState`` per receptor channel, as a fixed eight-slot value so the replay's step
    /// loop neither hashes nor reallocates.
    private struct ChannelLayers {
        var dat = LayerState()
        var net = LayerState()
        var sert = LayerState()
        var autonomic = LayerState()
        var opioid = LayerState()
        var gaba = LayerState()
        var serotonin2A = LayerState()
        var nmda = LayerState()

        subscript(channel: Channel) -> LayerState {
            get {
                switch channel {
                case .dat: dat
                case .net: net
                case .sert: sert
                case .autonomic: autonomic
                case .opioid: opioid
                case .gaba: gaba
                case .serotonin2A: serotonin2A
                case .nmda: nmda
                }
            }
            set {
                switch channel {
                case .dat: dat = newValue
                case .net: net = newValue
                case .sert: sert = newValue
                case .autonomic: autonomic = newValue
                case .opioid: opioid = newValue
                case .gaba: gaba = newValue
                case .serotonin2A: serotonin2A = newValue
                case .nmda: nmda = newValue
                }
            }
        }

        /// Each channel's combined adaptive and deep shift, as the engine's tolerance input.
        var toleranceInput: EffectToleranceInput {
            EffectToleranceInput(
                sDAT: exp(dat.sAdaptive + dat.sDeep),
                sNET: exp(net.sAdaptive + net.sDeep),
                sSERT: exp(sert.sAdaptive + sert.sDeep),
                sAutonomic: exp(autonomic.sAdaptive + autonomic.sDeep),
                sOpioid: exp(opioid.sAdaptive + opioid.sDeep),
                sGaba: exp(gaba.sAdaptive + gaba.sDeep),
                s5HT2A: exp(serotonin2A.sAdaptive + serotonin2A.sDeep),
                sNMDA: exp(nmda.sAdaptive + nmda.sDeep),
            )
        }

        /// The same state keyed by channel, for ``ReplayResult/layers``.
        var dictionary: [Channel: LayerState] {
            [
                .dat: dat,
                .net: net,
                .sert: sert,
                .autonomic: autonomic,
                .opioid: opioid,
                .gaba: gaba,
                .serotonin2A: serotonin2A,
                .nmda: nmda,
            ]
        }
    }

    /// A channel with its parameters, resolved once so the step loop neither hashes nor unwraps.
    private struct ChannelSetup: Sendable {
        let channel: Channel
        let params: ChannelParams
        /// 5-HT2A up-regulates on a 6 h time constant rather than on its adaptive one.
        let fastUpRegulation: Bool
    }

    private static let channelSetups: [ChannelSetup] = Channel.allCases.compactMap { channel in
        channelParams[channel].map {
            ChannelSetup(channel: channel, params: $0, fastUpRegulation: channel == .serotonin2A)
        }
    }

    /// The 24 h escalation window over one group's doses, carried across the step loop.
    ///
    /// Both bounds only ever advance: a dose's age rises with the step, so once the step has
    /// reached a dose it stays reached, and once a dose has aged out it stays out. The milligram
    /// sum is re-added over `tail ..< head` whenever a bound moves, in dose order — the order of
    /// the full rescan it replaces, so it carries the same rounding.
    private struct EscalationWindow {
        var head = 0
        var tail = 0
        var mg = 0.0
        var stale = false
    }

    /// Advance one channel's three tolerance layers by one step.
    @inline(__always)
    private static func advance(
        _ st: inout LayerState,
        cfg: ChannelParams,
        occupancy o: Double,
        escalation esc: Double,
        dt: Double,
        fastUpRegulation: Bool,
    ) {
        st.chronic = stepLeaky(st.chronic, target: o, dtHours: dt, tauHours: cfg.tauChronicDays * 24.0)
        let adaptiveTarget = cfg.adaptiveMax * o
        let tauUp = (fastUpRegulation && adaptiveTarget > st.sAdaptive) ? 6.0 : cfg.tauAdaptiveDays * 24.0
        st.sAdaptive = stepLeaky(st.sAdaptive, target: adaptiveTarget, dtHours: dt, tauHours: tauUp)
        let escGate = EffectEngine.smoothstep(esc, edge0: cfg.escalationDoseThresholdRatio, width: 1.0)
        let chrGate = EffectEngine.smoothstep(st.chronic, edge0: 0.20, width: 0.25)
        st.sDeep = stepLeaky(st.sDeep, target: cfg.deepMax * o * escGate * chrGate, dtHours: dt, tauHours: cfg.tauDeepDays * 24.0)
    }

    /// One resolved group's pharmacology, unbound-concentration trajectory and dose list over a
    /// replay span.
    private struct PKEntry {
        let spec: SubstanceModelParams
        let cUnboundNm: [Double]
        let ceilingMg: Double
        let doses: [EffectDose]
        let hasMono: Bool
        let hasOp: Bool
        let hasGaba: Bool
        let has5HT2A: Bool
        let hasNMDA: Bool
    }

    /// Simulate every receptor-active group's unbound concentration over `spanHours`, carrying only
    /// the doses before `doseCutoff` in shifted dose time.
    private static func pkEntries(
        groups: [ResolvedGroup],
        doseCutoff: Double,
        spanHours: Double,
        dt: Double,
        bodyWeightKg: Double?,
    ) -> [PKEntry] {
        var entries: [PKEntry] = []
        entries.reserveCapacity(groups.count)
        for g in groups {
            let sp = g.params
            let hasMono = sp.c50DaNm < 1e8 && (sp.wDAT > 0 || sp.wNET > 0 || (sp.wSERT > 0 && sp.releaser))
            let hasOp = sp.mu > 0 && sp.c50MuNm < 1e8
            let hasGaba = sp.gaba > 0 && sp.c50GabaNm < 1e8
            let has5HT2A = (sp.rec?.c2AAgonist ?? 0) > 0
            let hasNMDA = (sp.rec?.nmda ?? 0) > 0
            guard hasMono || hasOp || hasGaba || has5HT2A || hasNMDA else { continue }
            var doses = g.doses.filter { $0.t < doseCutoff }
            guard !doses.isEmpty else { continue }
            doses.sort { $0.t < $1.t }
            let pk = EffectEngine.simulatePK(
                spec: sp,
                doses: doses,
                options: EffectSimulationOptions(tMax: spanHours, dt: dt, bodyWeightKg: bodyWeightKg),
            )
            entries.append(PKEntry(
                spec: sp,
                cUnboundNm: pk.cUnboundNm,
                ceilingMg: g.ceilingMg,
                doses: doses,
                hasMono: hasMono,
                hasOp: hasOp,
                hasGaba: hasGaba,
                has5HT2A: has5HT2A,
                hasNMDA: hasNMDA,
            ))
        }
        return entries
    }

    /// The shifted dose times at which some group first uses a route it has not used before.
    ///
    /// `EffectEngine.simulatePK` splits one group's doses into per-route compartment groups and
    /// takes its adaptive sub-step count from the fastest of them, so a pass carrying a route that
    /// a shorter prefix lacks integrates every earlier step differently as well. A series restarts
    /// at each of these times, which keeps each snapshot equal to replaying that prefix alone.
    private static func routeEpochBoundaries(_ groups: [ResolvedGroup]) -> [Double] {
        var times: Set<Double> = []
        for g in groups {
            var seen: Set<EffectRouteProfile> = []
            for dose in g.doses.sorted(by: { $0.t < $1.t }) where seen.insert(dose.route).inserted {
                if seen.count > 1 { times.insert(dose.t) }
            }
        }
        return times.sorted()
    }

    /// Whether `times` never falls.
    private static func isAscending(_ times: [Double]) -> Bool {
        guard times.count > 1 else { return true }
        for i in 1 ..< times.count where times[i] < times[i - 1] { return false }
        return true
    }

    /// Integrate the eight receptor channels forward, returning the layer state reached after each
    /// step count in `snapshotSteps`.
    ///
    /// `snapshotSteps` rises, and a snapshot is taken before the step it names, so step count `n`
    /// is the state after steps `0 ..< n`.
    private static func integrateLayers(
        entries: [PKEntry],
        dt: Double,
        snapshotSteps: [Int],
    ) -> [ChannelLayers] {
        var layers = ChannelLayers()
        var windows = [EscalationWindow](repeating: EscalationWindow(), count: entries.count)

        var snapshots: [ChannelLayers] = []
        snapshots.reserveCapacity(snapshotSteps.count)
        var next = 0
        let total = snapshotSteps.max() ?? 0

        for i in 0 ..< max(0, total) {
            while next < snapshotSteps.count, snapshotSteps[next] <= i {
                snapshots.append(layers)
                next += 1
            }
            let tCur = Double(i) * dt
            var sumDAT = 0.0, sumNET = 0.0, sumSERT = 0.0, sumOp = 0.0, sumGaba = 0.0, sum2A = 0.0, sumNMDA = 0.0
            var escDAT = 0.0, escNET = 0.0, escSERT = 0.0, escAUT = 0.0, escOp = 0.0, escGaba = 0.0, esc2A = 0.0, escNMDA = 0.0

            for k in entries.indices {
                let entry = entries[k]
                var window = windows[k]
                while window.head < entry.doses.count, tCur - entry.doses[window.head].t >= 0 {
                    window.head += 1
                    window.stale = true
                }
                while window.tail < window.head, tCur - entry.doses[window.tail].t > 24.0 {
                    window.tail += 1
                    window.stale = true
                }
                let cu = i < entry.cUnboundNm.count ? entry.cUnboundNm[i] : 0.0
                var esc = 0.0
                if cu > 0 {
                    if window.stale {
                        var mg = 0.0
                        for j in window.tail ..< window.head { mg += entry.doses[j].mg }
                        window.mg = mg
                        window.stale = false
                    }
                    esc = window.mg / entry.ceilingMg
                }
                windows[k] = window
                guard cu > 0 else { continue }
                let sp = entry.spec

                if entry.hasMono {
                    if sp.wDAT > 0 {
                        sumDAT += (cu * sp.wDAT) / sp.c50DaNm
                        if esc > escDAT { escDAT = esc }
                    }
                    if sp.wNET > 0 {
                        sumNET += (cu * sp.wNET) / sp.c50DaNm
                        if esc > escNET { escNET = esc }
                        if esc > escAUT { escAUT = esc }
                    }
                    if sp.wSERT > 0, sp.releaser {
                        sumSERT += (cu * sp.wSERT) / sp.c50DaNm
                        if esc > escSERT { escSERT = esc }
                    }
                }
                if entry.hasOp {
                    sumOp += (sp.mu * sp.muEff * cu) / sp.c50MuNm
                    if esc > escOp { escOp = esc }
                }
                if entry.hasGaba {
                    sumGaba += (sp.gaba * cu) / sp.c50GabaNm
                    if esc > escGaba { escGaba = esc }
                }
                if entry.has5HT2A, let c50 = sp.rec?.c2AAgonist, c50 > 0 {
                    sum2A += (3.5 * cu) / c50
                    if esc > esc2A { esc2A = esc }
                }
                if entry.hasNMDA, let c50 = sp.rec?.nmda, c50 > 0 {
                    sumNMDA += (2.4 * cu) / c50
                    if esc > escNMDA { escNMDA = esc }
                }
            }

            let autDrive = sumNET + 0.3 * sumDAT
            let occupancy = ChannelValues(
                dat: sumDAT / (1.0 + sumDAT),
                net: sumNET / (1.0 + sumNET),
                sert: sumSERT / (1.0 + sumSERT),
                autonomic: autDrive / (1.0 + autDrive),
                opioid: sumOp / (1.0 + sumOp),
                gaba: sumGaba / (1.0 + sumGaba),
                serotonin2A: sum2A / (1.0 + sum2A),
                nmda: sumNMDA / (1.0 + sumNMDA),
            )
            let escalation = ChannelValues(
                dat: escDAT,
                net: escNET,
                sert: escSERT,
                autonomic: escAUT,
                opioid: escOp,
                gaba: escGaba,
                serotonin2A: esc2A,
                nmda: escNMDA,
            )

            for setup in channelSetups {
                advance(
                    &layers[setup.channel],
                    cfg: setup.params,
                    occupancy: occupancy[setup.channel],
                    escalation: escalation[setup.channel],
                    dt: dt,
                    fastUpRegulation: setup.fastUpRegulation,
                )
            }
        }

        while next < snapshotSteps.count {
            snapshots.append(layers)
            next += 1
        }
        return snapshots
    }

    /// Replay 8-channel receptor tolerance strictly causally up to `evalAtHours`.
    static func replayTolerance(
        history: [HistoricalDose],
        evalAtHours: Double,
        stepHours: Double = 0.5,
        bodyWeightKg: Double? = nil,
    ) -> ReplayResult {
        replayToleranceSeries(
            history: history,
            evalAtHours: [evalAtHours],
            stepHours: stepHours,
            bodyWeightKg: bodyWeightKg,
        ).first ?? .naive
    }

    /// Replay 8-channel receptor tolerance strictly causally at every time in `evalAtHours`, in one
    /// forward pass that snapshots the layer state at each of them.
    ///
    /// Element `i` of the result is what ``replayTolerance(history:evalAtHours:stepHours:bodyWeightKg:)``
    /// returns for `evalAtHours[i]`. Every time shares one origin — the earliest prior dose, or 0 —
    /// and therefore one step grid, so each snapshot lands on the step at which that time's own
    /// replay stops. Times out of ascending order, and a history whose doses of one substance
    /// disagree about that substance's parameters or ceiling, are replayed one at a time instead:
    /// in the second case which dose comes first decides what the group is, and that differs
    /// between a prefix and the whole.
    ///
    /// Groups keep their first-appearance order in `history`, which for a history not in dose order
    /// is not the order a prefix of it gives: one step's channel sums are then added up in a
    /// different order than a per-time replay adds them, which moves the last bits and nothing else.
    static func replayToleranceSeries(
        history: [HistoricalDose],
        evalAtHours: [Double],
        stepHours: Double = 0.5,
        bodyWeightKg: Double? = nil,
    ) -> [ReplayResult] {
        guard let lastEval = evalAtHours.max(), isAscending(evalAtHours) else {
            return evalAtHours.map {
                replayTolerance(history: history, evalAtHours: $0, stepHours: stepHours, bodyWeightKg: bodyWeightKg)
            }
        }
        let prior = history.filter { $0.hours < lastEval && $0.mg > 0 }
        guard let earliest = prior.map(\.hours).min() else {
            return [ReplayResult](repeating: .naive, count: evalAtHours.count)
        }

        let originHours = min(0.0, earliest)
        let dt = min(0.25, max(1.0 / 60.0, stepHours))
        let resolved = resolveGroups(from: prior, shiftBy: originHours)
        guard resolved.uniform || evalAtHours.count == 1 else {
            return evalAtHours.map {
                replayTolerance(history: history, evalAtHours: $0, stepHours: stepHours, bodyWeightKg: bodyWeightKg)
            }
        }
        let groups = resolved.groups
        let cutoffs = evalAtHours.map { $0 - originHours }
        let steps = cutoffs.map { max(0, Int(($0 / dt).rounded())) }
        let boundaries = routeEpochBoundaries(groups)

        var results = [ReplayResult](repeating: .naive, count: evalAtHours.count)
        var first = 0
        while first < evalAtHours.count {
            var epoch = 0
            while epoch < boundaries.count, boundaries[epoch] < cutoffs[first] { epoch += 1 }
            let doseCutoff = epoch < boundaries.count ? boundaries[epoch] : Double.infinity
            var last = first
            while last + 1 < evalAtHours.count, cutoffs[last + 1] <= doseCutoff { last += 1 }

            if steps[last] > 0 {
                let entries = pkEntries(
                    groups: groups,
                    doseCutoff: doseCutoff,
                    spanHours: cutoffs[last],
                    dt: dt,
                    bodyWeightKg: bodyWeightKg,
                )
                let snapshots = integrateLayers(
                    entries: entries,
                    dt: dt,
                    snapshotSteps: Array(steps[first ... last]),
                )
                for (offset, layers) in snapshots.enumerated() {
                    results[first + offset] = ReplayResult(tolerance: layers.toleranceInput, layers: layers.dictionary)
                }
            }
            first = last + 1
        }
        return results
    }

    // MARK: - Multi-day rolling Insights simulation

    /// Build `EffectAgent`s from a slice of `HistoricalDose`s.
    static func effectAgents(from doses: [HistoricalDose], shiftHours: Double = 0) -> [EffectAgent] {
        resolveGroups(from: doses, shiftBy: shiftHours).groups.map {
            EffectAgent(params: $0.params, doses: $0.doses)
        }
    }

    /// Reconstruct causal prior carryover state from doses in `[-96 h, -24 h)` before a session or window.
    static func reconstructPriorCarryover(
        history: [HistoricalDose],
        params: EffectParams = .init(),
        individual: EffectIndividualParams = .population,
        bodyWeightKg: Double? = nil,
    ) -> EffectCarryoverState {
        let earlyDoses = history.filter { $0.hours >= -96.0 && $0.hours < -24.0 && $0.mg > 0 }
        guard !earlyDoses.isEmpty, let shiftStart = earlyDoses.map(\.hours).min() else {
            return .fresh
        }
        let warmDuration = -24.0 - shiftStart
        guard warmDuration > 0 else { return .fresh }

        let tolWarm = replayTolerance(
            history: history.filter { $0.hours < -24.0 },
            evalAtHours: -24.0,
            bodyWeightKg: bodyWeightKg,
        ).tolerance
        let warmAgents = effectAgents(from: earlyDoses, shiftHours: shiftStart)
        guard !warmAgents.isEmpty else { return .fresh }

        let warm = EffectEngine.simulate(
            params,
            agents: warmAgents,
            options: EffectSimulationOptions(
                tMax: warmDuration,
                dt: 1.0 / 60.0,
                sampleStride: 60,
                tolerance: tolWarm,
                individual: individual,
                bodyWeightKg: bodyWeightKg,
            ),
        )
        return warm.endCarryover
    }

    /// Simulate a rolling multi-day Insights window (default 7 days) with 3-hour causal tolerance knots,
    /// `[-96 h, -24 h)` carryover warm-up, `[-24 h, 0)` pre-window PK/PD, and nightly Sleep Horizon drift.
    static func simulateMultiDay(
        history: [HistoricalDose],
        windowDays: Int = 7,
        dt: Double = 1.0 / 60.0,
        sampleStride: Int = 5,
        wakeClockHour: Double = 7.0,
        habitualBedClockHour: Double = 23.0,
        windowStartClockHour: Double = 0.0,
        params: EffectParams = .init(),
        individual: EffectIndividualParams = .population,
        bodyWeightKg: Double? = nil,
        carryover: EffectCarryoverState? = nil,
    ) -> MultiDayResult {
        let tMax = Double(max(1, windowDays)) * 24.0
        let tailHours = 12.0
        let tSimMax = tMax + tailHours

        // 1. Build strictly causal 3-hour rolling tolerance knots from [-24h .. tSimMax]
        let knotOrigin = -24.0
        let knotStep = 3.0
        let nKnots = Int(ceil((tSimMax - knotOrigin) / knotStep)) + 1
        let knots = replayToleranceSeries(
            history: history,
            evalAtHours: (0 ..< nKnots).map { knotOrigin + Double($0) * knotStep },
            bodyWeightKg: bodyWeightKg,
        ).map(\.tolerance)
        let toleranceAtHour: (Double) -> EffectToleranceInput = { h in
            let idx = max(0, min(nKnots - 1, Int(floor((h - knotOrigin) / knotStep))))
            return knots[idx]
        }

        // 2. Prior carryover warm-up from [-96 h, -24 h)
        let initialCarryover = carryover ?? reconstructPriorCarryover(
            history: history,
            params: params,
            individual: individual,
            bodyWeightKg: bodyWeightKg,
        )

        // 3. Simulate window + 12 h tail with pre-window [-24 h, 0) + causal rolling tolerance
        let windowDoses = history.filter { $0.hours >= -24.0 && $0.hours <= tSimMax }
        let agents = effectAgents(from: windowDoses)
        let fullTimeline = EffectEngine.simulate(
            params,
            agents: agents,
            options: EffectSimulationOptions(
                tMax: tSimMax,
                dt: dt,
                sampleStride: sampleStride,
                individual: individual,
                bodyWeightKg: bodyWeightKg,
                carryover: initialCarryover,
            ),
            toleranceAtHour: toleranceAtHour,
        )

        // 4. Per-day summaries + nightly Sleep Horizon anchored to each day's wake time
        let firstWakeOffset = (wakeClockHour - windowStartClockHour + 24.0).truncatingRemainder(dividingBy: 24.0)
        let moodBase = individual.etaMoodBase
        let focusBase = individual.etaFocusBase
        var days: [MultiDaySummary] = []
        days.reserveCapacity(windowDays)
        for d in 0 ..< windowDays {
            let t0 = Double(d) * 24.0
            let t1 = Double(d + 1) * 24.0
            var mMax = -Double.infinity, mMin = Double.infinity
            var fMax = -Double.infinity, fMin = Double.infinity
            var bMax = -Double.infinity, hrMax = -Double.infinity
            var maxAbsMoodDelta = 0.0
            var maxAbsFocusDelta = 0.0
            var hasDaySample = false

            let wakeT = t0 + firstWakeOffset
            let sleepEndT = min(tSimMax, wakeT + 26.0)
            var sub = EffectTimeline()
            for i in 0 ..< fullTimeline.t.count {
                let tt = fullTimeline.t[i]
                if tt >= t0, tt < t1 {
                    hasDaySample = true
                    let m = fullTimeline.eu[i]
                    let f = fullTimeline.drive[i]
                    mMax = max(mMax, m)
                    mMin = min(mMin, m)
                    fMax = max(fMax, f)
                    fMin = min(fMin, f)
                    bMax = max(bMax, fullTimeline.body[i])
                    hrMax = max(hrMax, fullTimeline.deltaHR[i])
                    maxAbsMoodDelta = max(maxAbsMoodDelta, abs(m - moodBase))
                    maxAbsFocusDelta = max(maxAbsFocusDelta, abs(f - focusBase))
                }
                if tt >= wakeT, tt <= sleepEndT {
                    sub.t.append(tt - wakeT)
                    sub.eu.append(fullTimeline.eu[i])
                    sub.autonomic.append(fullTimeline.autonomic[i])
                    sub.centralWake.append(fullTimeline.centralWake[i])
                    sub.sedation.append(fullTimeline.sedation[i])
                    sub.oA2A.append(fullTimeline.oA2A[i])
                    sub.oMelatonin.append(fullTimeline.oMelatonin[i])
                    sub.dangerResp.append(fullTimeline.dangerResp[i])
                }
            }

            let tolDay = toleranceAtHour(t0 + 8.0)
            let sh: SleepHorizon.Estimate? = sub.t.count > 1
                ? SleepHorizon.compute(
                    timeline: sub,
                    profile: SleepHorizon.Profile(
                        wakeClockHour: wakeClockHour,
                        habitualBedClockHour: habitualBedClockHour,
                        sessionStartClockHour: wakeClockHour,
                    ),
                )
                : nil

            let sleepDelay = sh?.delayHours ?? 0
            let depressantFlag = sh?.depressantSafetyFlag ?? false
            let hasActiveEffect = hasDaySample && (
                maxAbsMoodDelta >= 0.03
                    || maxAbsFocusDelta >= 0.06
                    || bMax >= 1.0
                    || sleepDelay >= 0.25
                    || depressantFlag
            )

            days.append(MultiDaySummary(
                day: d + 1,
                sDAT: (tolDay.sDAT * 100).rounded() / 100,
                sNET: (tolDay.sNET * 100).rounded() / 100,
                moodMax: hasDaySample ? (mMax * 100).rounded() / 100 : 0,
                moodMin: hasDaySample ? (mMin * 100).rounded() / 100 : 0,
                focusMax: hasDaySample ? (fMax * 100).rounded() / 100 : 0,
                focusMin: hasDaySample ? (fMin * 100).rounded() / 100 : 0,
                bodyMax: hasDaySample ? bMax.rounded() : 0,
                hrMax: hasDaySample ? (hrMax * 10).rounded() / 10 : 0,
                sleepDelayHours: sleepDelay,
                sleepCensored: sh?.censored ?? false,
                depressantSafetyFlag: depressantFlag,
                hasActiveEffect: hasActiveEffect,
            ))
        }

        // Trim visible timeline to [0 .. tMax]
        var endLen = fullTimeline.t.count
        while endLen > 0, fullTimeline.t[endLen - 1] > tMax + 1e-6 {
            endLen -= 1
        }
        func trim(_ arr: [Double]) -> [Double] {
            arr.count > endLen ? Array(arr.prefix(endLen)) : arr
        }
        var trimmed = fullTimeline
        trimmed.t = trim(fullTimeline.t)
        trimmed.eu = trim(fullTimeline.eu)
        trimmed.feelingVAS = trim(fullTimeline.feelingVAS)
        trimmed.drive = trim(fullTimeline.drive)
        trimmed.energyVAS = trim(fullTimeline.energyVAS)
        trimmed.body = trim(fullTimeline.body)
        trimmed.autonomic = trim(fullTimeline.autonomic)
        trimmed.centralWake = trim(fullTimeline.centralWake)
        trimmed.deltaHR = trim(fullTimeline.deltaHR)
        trimmed.deltaSBP = trim(fullTimeline.deltaSBP)
        trimmed.content = trim(fullTimeline.content)
        trimmed.liking = trim(fullTimeline.liking)
        trimmed.depFast = trim(fullTimeline.depFast)
        trimmed.depSlow = trim(fullTimeline.depSlow)
        trimmed.cogWear = trim(fullTimeline.cogWear)
        trimmed.anx = trim(fullTimeline.anx)
        trimmed.D = trim(fullTimeline.D)
        trimmed.adaptedD = trim(fullTimeline.adaptedD)
        trimmed.store = trim(fullTimeline.store)
        trimmed.storeSert = trim(fullTimeline.storeSert)
        trimmed.oBlock = trim(fullTimeline.oBlock)
        trimmed.oSertBlock = trim(fullTimeline.oSertBlock)
        trimmed.oA2A = trim(fullTimeline.oA2A)
        trimmed.oMelatonin = trim(fullTimeline.oMelatonin)
        trimmed.sedation = trim(fullTimeline.sedation)
        trimmed.htSed = trim(fullTimeline.htSed)
        trimmed.dyn = trim(fullTimeline.dyn)
        trimmed.dangerCV = trim(fullTimeline.dangerCV)
        trimmed.dangerResp = trim(fullTimeline.dangerResp)
        trimmed.recH1 = trim(fullTimeline.recH1)
        trimmed.rec2C = trim(fullTimeline.rec2C)
        trimmed.reca2 = trim(fullTimeline.reca2)
        trimmed.cPlasmaNgMl = trim(fullTimeline.cPlasmaNgMl)

        let sDATSeries = trimmed.t.map { (toleranceAtHour($0).sDAT * 1000).rounded() / 1000 }
        return MultiDayResult(timeline: trimmed, days: days, sDATSeries: sDATSeries)
    }
}
