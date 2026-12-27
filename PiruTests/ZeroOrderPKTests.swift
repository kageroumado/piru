import Foundation
import Testing
@testable import Piru

/// Zero-order (capacity-limited) elimination — the alcohol curve. The defining property is that
/// **duration scales with dose** and the decline is roughly **linear**, neither of which the generic
/// fixed-width phase bell can express.
@Suite("ZeroOrderPK")
@MainActor
struct ZeroOrderPKTests {
    /// Alcohol's kinetics at the reference weight, resolved from `zero_order_kinetics` — the same
    /// values the app draws with, so these shape properties are gated against what ships rather
    /// than against a fixture.
    private let ethanol: PKModel.ZeroOrderKinetics
    private let oneDrinkMg = ByVolumeDosing.usStandardDrinkGrams * 1_000

    init() throws {
        ethanol = try #require(
            SubstanceStore.shared.zeroOrderKinetics(
                forSubstanceName: "Alcohol", weightKg: PKModel.referenceBodyWeightKg,
            ),
            "no zero_order_kinetics row for Alcohol in the bundled DB",
        )
    }

    private func alcohol(grams: Double, name: String = "Alcohol") -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: Date(timeIntervalSince1970: 0),
            amount: grams,
            unit: "g",
            route: "oral",
            onsetEndMinutes: 15,
            comeupEndMinutes: 30,
            peakEndMinutes: 60,
            offsetEndMinutes: 180,
            afterglowEndMinutes: nil,
            totalMinutes: 180,
            doseIntensity: 0.6,
            doseMagnitude: 0.6,
            tachyphylaxis: 0,
            zeroOrder: ethanol,
        )
    }

    // MARK: - Core shape

    @Test
    func `The active list pools mixed-unit drinks instead of dropping each cleared drink`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let start = Date(timeIntervalSince1970: 0)
        let entries = [
            DoseEntry(substance: "Alcohol", amount: 14, unit: "g", timestamp: start),
            DoseEntry(substance: "Ethanol", amount: 14_000, unit: "mg", timestamp: start),
        ]
        let now = start.addingTimeInterval(4 * 3_600)
        let active = try #require(ActiveSubstanceCalculator.compute(from: entries, colorMap: [:], now: now).first)
        #expect(active.doses.count == 2)
        #expect(abs(active.totalDosed - 28) < 1e-9)
        #expect(active.totalRemaining > 2)
        #expect(active.doses.allSatisfy { $0.remaining == nil })
        let until = try #require(active.activeUntil)
        #expect(until > now)
        #expect(ActiveSubstanceCalculator.compute(from: entries, colorMap: [:], now: until.addingTimeInterval(60)).isEmpty)
    }

    @Test
    func `Old occasions and future drinks do not dilute the current amount`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let now = Date(timeIntervalSince1970: 10 * 86_400)
        let recent = DoseEntry(substance: "Alcohol", amount: 28, unit: "g", timestamp: now.addingTimeInterval(-3_600))
        let old = DoseEntry(substance: "Alcohol", amount: 140, unit: "g", timestamp: now.addingTimeInterval(-7 * 86_400))
        let future = DoseEntry(substance: "Alcohol", amount: 140, unit: "g", timestamp: now.addingTimeInterval(86_400))
        let current = try #require(ActiveSubstanceCalculator.compute(from: [recent], colorMap: [:], now: now).first)
        let history = try #require(ActiveSubstanceCalculator.compute(from: [future, recent, old], colorMap: [:], now: now).first)
        #expect(abs(history.totalDosed - current.totalDosed) < 1e-9)
        #expect(abs(history.totalRemaining - current.totalRemaining) < 1e-9)
        #expect(history.doses.count == 1)
    }

    @Test
    func `The historic sampler and current amount read the same pool`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let start = Date(timeIntervalSince1970: 0)
        let entries = [
            DoseEntry(substance: "Alcohol", amount: 14, unit: "g", timestamp: start),
            DoseEntry(substance: "Alcohol", amount: 14, unit: "g", timestamp: start.addingTimeInterval(3_600)),
        ]
        let now = start.addingTimeInterval(4 * 3_600)
        let active = try #require(ActiveSubstanceCalculator.compute(from: entries, colorMap: [:], now: now).first)
        let plan = try #require(BodyLevelsManager.Plan.build(entries: entries.map(BodyLoadEntry.init), colorMap: [:], range: .sevenDays, now: now))
        let sampled = BodyLevelsManager.sample(doses: plan.doses, dates: [now], seriesCount: plan.meta.count)
        #expect(abs(sampled[0][0] - active.totalRemaining) < 1e-9)
    }

    @Test
    func `Both timeline engines retain the shared tail after individual drinks clear`() {
        let one = alcohol(grams: 14)
        let group = [one, one]
        let earliest = one.doseTimestamp
        let independentEnd = TimelineCurveModel.curveExtent(for: one)
        let range = TimelineCurveModel.stackedGroupRange(group, earliestDose: earliest)
        #expect(range.end > independentEnd * 1.8)
        #expect(TimelineCurveModel.stackedIntensity(atGlobalMinutes: 240, group: group, earliestDose: earliest) > 0)
        #expect(TimelineStripBuilder.effectValue(at: earliest.addingTimeInterval(240 * 60), states: group, weights: [0.6, 0.6], ends: [independentEnd, independentEnd]) > 0)
    }

    @Test
    func `The graph's derived model draws a drink group from its course resolved once`() throws {
        let first = alcohol(grams: 14)
        let second = alcohol(grams: 28)
        let group = [first, second]
        let derived = TimelineCurveModel.computeDerived(
            substances: group, markers: [], stackRedoses: true, dayBounded: false, currentTime: first.doseTimestamp,
        )
        try #require(derived.stackedGroups.count == 1)
        let course = try #require(derived.stackedCourses.first ?? nil)
        #expect(course == TimelineCurveModel.zeroOrderCourse(for: derived.stackedGroups[0]))

        // The group drawn from its held course is the group drawn from a fresh one.
        let earliest = derived.earliestDose
        let held = TimelineCurveModel.stackedGroupRange(derived.stackedGroups[0], course: course, earliestDose: earliest)
        let fresh = TimelineCurveModel.stackedGroupRange(derived.stackedGroups[0], earliestDose: earliest)
        #expect(held == fresh)
        for minutes in stride(from: 0.0, through: held.end, by: 30) {
            #expect(
                TimelineCurveModel.stackedIntensity(atGlobalMinutes: minutes, group: derived.stackedGroups[0], course: course, earliestDose: earliest)
                    == TimelineCurveModel.stackedIntensity(atGlobalMinutes: minutes, group: derived.stackedGroups[0], earliestDose: earliest),
            )
        }
        #expect(derived.stackedAmplitudeFactors.first == TimelineCurveModel.stackedAmplitudeFactor(
            derived.stackedGroups[0], earliestDose: earliest, yNorm: derived.yNormalization,
        ))
    }

    @Test
    func `Alcohol state magnitudes stay proportional below the visibility floor and above heavy`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        func state(_ grams: Double) throws -> ActiveSubstanceState {
            try #require(ActiveSubstanceState.from(
                entry: DoseEntry(substance: "Alcohol", amount: grams, unit: "g"), tint: .neutral,
            ))
        }
        let sip = try state(1)
        let drink = try state(14)
        let heavy = try state(56)
        #expect(abs(sip.doseMagnitude * 14 - drink.doseMagnitude) < 1e-12)
        #expect(abs(drink.doseMagnitude * 4 - heavy.doseMagnitude) < 1e-12)
        #expect(sip.doseIntensity >= ActiveSubstanceState.minimumIntensity)
    }

    @Test
    func `Journal dose-strength scaling ignores cleared and future alcohol occasions`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let start = Date(timeIntervalSince1970: 0)
        func state(_ grams: Double, at date: Date) throws -> ActiveSubstanceState {
            try #require(ActiveSubstanceState.from(
                entry: DoseEntry(substance: "Alcohol", amount: grams, unit: "g", timestamp: date), tint: .neutral,
            ))
        }
        let recent = try state(14, at: start)
        let old = try state(140, at: start.addingTimeInterval(-7 * 86_400))
        let future = try state(140, at: start.addingTimeInterval(7 * 86_400))
        let current = try #require(TimelineCurveModel.zeroOrderDisplayCurve(for: [recent], weights: [recent.doseMagnitude]))
        let history = try #require(TimelineCurveModel.zeroOrderDisplayCurve(
            for: [old, recent, future], weights: [old.doseMagnitude, recent.doseMagnitude, future.doseMagnitude],
        ))
        let now = start.addingTimeInterval(3_600)
        #expect(abs(current.value(at: now) - history.value(at: now)) < 1e-12)
    }

    @Test
    func `Normalized shape starts at zero, peaks at one, returns to zero`() throws {
        let peakT = PKModel.zeroOrderPeakMinutes(doseMg: oneDrinkMg, kinetics: ethanol)
        #expect(peakT > 0)
        #expect(PKModel.zeroOrderShape(doseMg: oneDrinkMg, at: 0, kinetics: ethanol) == 0)
        let peak = try #require(PKModel.zeroOrderShape(doseMg: oneDrinkMg, at: peakT, kinetics: ethanol))
        #expect(abs(peak - 1) < 1e-9)
        let cleared = PKModel.zeroOrderClearMinutes(doseMg: oneDrinkMg, kinetics: ethanol)
        let tail = try #require(PKModel.zeroOrderShape(doseMg: oneDrinkMg, at: cleared + 5, kinetics: ethanol))
        #expect(tail == 0)
    }

    @Test
    func `Peak lands roughly when absorption flux falls to the elimination rate (~30–45 min, 1 drink)`() {
        let peakT = PKModel.zeroOrderPeakMinutes(doseMg: oneDrinkMg, kinetics: ethanol)
        #expect(peakT > 25 && peakT < 50)
    }

    // MARK: - The two defining properties

    @Test
    func `Duration scales with dose — 4 drinks clears ≈ 4× longer than 1`() {
        let one = PKModel.zeroOrderClearMinutes(doseMg: oneDrinkMg, kinetics: ethanol)
        let four = PKModel.zeroOrderClearMinutes(doseMg: 4 * oneDrinkMg, kinetics: ethanol)
        #expect(one > 100 && one < 170) // ≈ F·D/Vmax = 132 min + absorption
        // Clearance time is dominated by F·D/Vmax (linear in dose); 4× dose ≈ 4× the linear part.
        let ratio = four / one
        #expect(ratio > 3.3 && ratio < 4.2)
    }

    @Test
    func `Duration scales inversely with body weight — a heavier body clears the same dose faster`() {
        let dose = 8 * oneDrinkMg // a heavy night, absorption long complete before clearance
        let store = SubstanceStore.shared
        guard let at60kg = store.zeroOrderKinetics(forSubstanceName: "Alcohol", weightKg: 60),
              let at120kg = store.zeroOrderKinetics(forSubstanceName: "Alcohol", weightKg: 120) else {
            Issue.record("no zero-order kinetics for Alcohol")
            return
        }
        let at60 = PKModel.zeroOrderClearMinutes(doseMg: dose, kinetics: at60kg)
        let at120 = PKModel.zeroOrderClearMinutes(doseMg: dose, kinetics: at120kg)
        #expect(at120 < at60)
        // Vmax ∝ weight ⇒ clear time ≈ F·D/Vmax ∝ 1/weight; doubling weight ≈ halves it.
        let ratio = at60 / at120
        #expect(ratio > 1.8 && ratio < 2.15)
    }

    /// The weight scaling itself, as a pure function of the stored parameters: linear inside the
    /// modeled band, held at the edges rather than extrapolated, and reproducing the stored figure
    /// exactly at its own reference weight. The band is model calibration, so it is pinned here.
    @Test
    func `Weight scaling is linear in band, exact at the reference, and clamped outside`() {
        func kinetics(at weightKg: Double) -> PKModel.ZeroOrderKinetics {
            PKModel.zeroOrderKinetics(
                vmaxMgPerMin: 95, referenceWeightKg: 60, kaPerMin: 0.05,
                bioavailability: 0.88, weightKg: weightKg,
            )
        }
        #expect(abs(kinetics(at: 60).vmaxMgPerMin - 95) < 1e-9)
        #expect(abs(kinetics(at: 120).vmaxMgPerMin - 190) < 1e-9)
        #expect(kinetics(at: 5) == kinetics(at: PKModel.minimumModeledWeightKg))
        #expect(kinetics(at: 999) == kinetics(at: PKModel.maximumModeledWeightKg))
        #expect(kinetics(at: .nan) == kinetics(at: PKModel.referenceBodyWeightKg))
        // A degenerate stored reference weight falls back rather than dividing by zero.
        #expect(PKModel.zeroOrderKinetics(
            vmaxMgPerMin: 95, referenceWeightKg: 0, kaPerMin: 0.05,
            bioavailability: 0.88, weightKg: 60,
        ).vmaxMgPerMin == 95)
    }

    @Test
    func `Decline is linear — second difference on the descending limb is ≈ 0`() throws {
        // Four drinks: clears in ~9 h, so 200/300/400 min all sit on the post-absorption descending limb.
        let dose = 4 * oneDrinkMg
        let a = try #require(PKModel.zeroOrderShape(doseMg: dose, at: 200, kinetics: ethanol))
        let b = try #require(PKModel.zeroOrderShape(doseMg: dose, at: 300, kinetics: ethanol))
        let c = try #require(PKModel.zeroOrderShape(doseMg: dose, at: 400, kinetics: ethanol))
        #expect(a > b && b > c) // monotone decline
        // Linear ⇒ equal spacing has equal drops ⇒ curvature (b - (a+c)/2) ≈ 0.
        let curvature = abs(b - (a + c) / 2)
        #expect(curvature < 0.01)
    }

    @Test
    func `Contrast: a first-order exponential decline is visibly convex, not linear`() {
        // Sanity anchor — an exponential over the same window has non-trivial curvature, proving the
        // linearity assertion above is a real property of the zero-order model, not a loose tolerance.
        let ke = PKModel.ke(fromHalfLifeMinutes: 120)
        func exp01(_ t: Double) -> Double {
            exp(-ke * t)
        }
        let curvature = abs(exp01(300) - (exp01(200) + exp01(400)) / 2)
        #expect(curvature > 0.025) // ≈ 0.030 — a clear 3× the zero-order limb's < 0.01
    }

    // MARK: - Timeline integration

    @Test
    func `effectShape uses the zero-order curve for alcohol, scaling extent with dose`() {
        let one = alcohol(grams: 14)
        let four = alcohol(grams: 56)
        let extentOne = TimelineCurveModel.curveExtent(for: one)
        let extentFour = TimelineCurveModel.curveExtent(for: four)
        // Phase windows are identical for both states; only the zero-order dose differs.
        #expect(extentFour > extentOne * 3)
        // Both peak at full strength (normalized), and the larger dose still has effect where the
        // smaller has cleared — the duration difference is real, not just a height difference.
        let peakOne = (stride(from: 0.0, through: extentOne, by: 2).map {
            TimelineCurveModel.effectShape(at: $0, for: one)
        }.max() ?? 0)
        #expect(peakOne > 0.99)
        #expect(TimelineCurveModel.effectShape(at: extentOne + 30, for: one) == 0)
        #expect(TimelineCurveModel.effectShape(at: extentOne + 30, for: four) > 0.1)
    }

    @Test
    func `Non-mass units fall back rather than mistaking drink mL for ethanol mg`() {
        #expect(TimelineCurveModel.zeroOrderDoseMilligrams(amount: 500, unit: "mL") == nil)
        #expect(TimelineCurveModel.zeroOrderDoseMilligrams(amount: 14, unit: "g") == 14_000)
        #expect(TimelineCurveModel.zeroOrderDoseMilligrams(amount: 14_000, unit: "mg") == 14_000)
    }

    /// The timeline curve and the ceiling tool draw the same drug from two engines, and the two must
    /// agree about its kinetics or the app tells a reader two different stories about one night.
    /// The timeline's numbers now come from `zero_order_kinetics` + the resolved `pk_routes`
    /// bioavailability; ``SaturablePharmacology``'s ethanol profile is still a Swift literal awaiting
    /// its own move to `saturable_kinetics`, so this is what keeps it honest in the meantime — when
    /// it fires, the fix is to bring the Swift profile to the database's value, never the reverse.
    @Test
    func `The ceiling tool's ethanol profile agrees with the resolved kinetics`() throws {
        let profile = try #require(SaturablePharmacology.profile(forSubstanceName: "Alcohol")?.kinetics)
        #expect(profile.bioavailability == ethanol.bioavailability)
        #expect(profile.ka == ethanol.ka)
        if case let .wholeBodyMgPerMin(vmax) = profile.vmax {
            #expect(vmax == ethanol.vmaxMgPerMin)
        } else {
            Issue.record("ethanol Vmax should be expressed whole-body mg/min")
        }
    }
}
