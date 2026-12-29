import Foundation
import Testing
@testable import Piru

/// Which doses the active list keeps. The calculator turns a dose away before
/// resolving its kinetics only where no kinetics could have kept it, so every
/// case here reads the same with or without that shortcut.
@MainActor
@Suite("ActiveSubstanceCalculator")
struct ActiveSubstanceCalculatorTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    private func active(_ entries: [DoseEntry]) -> [ActiveSubstance] {
        ActiveSubstanceCalculator.compute(from: entries, colorMap: [:], now: now)
    }

    @Test
    func `A dose long past its last half-life adds nothing to a recent one`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let recent = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(-3_600))
        let old = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(-30 * day))
        let alone = try #require(active([recent]).first)
        let listed = active([old, recent])
        #expect(listed.count == 1)
        let withHistory = try #require(listed.first)
        #expect(withHistory.doses.count == 1)
        #expect(withHistory.totalDosed == alone.totalDosed)
        #expect(withHistory.totalRemaining == alone.totalRemaining)
        #expect(withHistory.eliminatedFraction == alone.eliminatedFraction)
        #expect(withHistory.activeUntil == alone.activeUntil)
        #expect(active([old]).isEmpty)
    }

    /// The age the calculator turns a dose away at, against the kinetics it would
    /// have resolved: every catalog substance with a half-life, taken at once on its
    /// default route, is under the floor ten half-lives on.
    @Test
    func `Ten half-lives on, no dose taken at once is over the floor`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        var checked = 0
        for substance in SubstanceLibrary.all {
            guard let halfLife = PKResolver.halfLifeMinutes(substance: substance) else { continue }
            let entry = DoseEntry(substance: substance.name, amount: 1, route: substance.defaultRoute, timestamp: now)
            guard let kinetics = entry.modeledKinetics(substance: substance)?.kinetics else { continue }
            checked += 1
            #expect(kinetics.zeroOrder == nil, "\(substance.name)")
            #expect(kinetics.fractionRemaining(at: halfLife * 10) <= ActiveSubstanceCalculator.activeFloor, "\(substance.name)")
        }
        #expect(checked > 100)
    }

    /// `estimateKa` answers no slower than 1.01 × `ke`, and at `ka == ke` the
    /// remaining share is `(1 + ke·t)·e^(−ke·t)`, the most any faster absorption leaves.
    @Test
    func `The slowest absorption the model fits is under the floor at ten half-lives`() {
        let halfLife = 300.0
        let ke = PKModel.ke(fromHalfLifeMinutes: halfLife)
        for ratio in [1.0, 1.01, 1.5, 4, 100] {
            let remaining = PKModel.fractionRemainingInBody(at: halfLife * 10, ke: ke, ka: ke * ratio)
            #expect(remaining < ActiveSubstanceCalculator.activeFloor / 3, "ka = \(ratio) × ke")
        }
        #expect(PKModel.estimateKa(timeToPeak: 100_000, ke: ke) >= ke * 1.01)
    }

    @Test
    func `A depot a month old is still listed`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let depot = DoseEntry(
            substance: "Paliperidone", amount: 100, route: .intramuscular, releaseForm: "DEP",
            timestamp: now.addingTimeInterval(-30 * day),
        )
        let listed = try #require(active([depot]).first)
        #expect(listed.doses.count == 1)
        // Thirty days is dozens of the molecule's own half-lives and under two of the depot's.
        #expect(listed.eliminatedFraction < 0.6)
    }

    @Test
    func `An injected ester is kept on its depot half-life`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let ester = DoseEntry(
            substance: "Estradiol", amount: 5, route: .intramuscular, saltForm: "Cypionate",
            timestamp: now.addingTimeInterval(-20 * day),
        )
        #expect(PKResolver.isDepot(entry: ester))
        #expect(active([ester]).count == 1)
    }

    @Test
    func `A dose taken over days is listed while its last share is in the body`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let sipped = DoseEntry(
            substance: "Caffeine", amount: 400,
            timestamp: now.addingTimeInterval(-4 * day), endTime: now.addingTimeInterval(-1_800),
        )
        let listed = try #require(active([sipped]).first)
        #expect(listed.totalRemaining > 0)
    }

    @Test
    func `A dose not yet taken and a supplement are left out`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let recent = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(-3_600))
        let future = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(3_600))
        let supplement = DoseEntry(substance: "Vitamin D3", amount: 1_000, unit: "IU", timestamp: now.addingTimeInterval(-3_600))
        #expect(active([future]).isEmpty)
        #expect(active([supplement]).isEmpty)
        let alone = try #require(active([recent]).first)
        let listed = active([future, supplement, recent])
        #expect(listed.count == 1)
        #expect(listed.first?.totalDosed == alone.totalDosed)
        #expect(listed.first?.totalRemaining == alone.totalRemaining)
    }
}
