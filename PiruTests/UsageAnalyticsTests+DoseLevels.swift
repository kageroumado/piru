import Foundation
import Testing
@testable import Piru

extension UsageAnalyticsTests {
    @MainActor
    @Suite("Dose-level resolution")
    struct DoseLevelTests {
        // MARK: - Dose-level resolution

        @Test
        func `The dose-level index matches DoseLevel's declaration order`() {
            #expect(UsageJournalSnapshot.index(of: .sub) == 0)
            #expect(UsageJournalSnapshot.index(of: .threshold) == 1)
            #expect(UsageJournalSnapshot.index(of: .light) == 2)
            #expect(UsageJournalSnapshot.index(of: .common) == UsageAnalytics.commonLevelIndex)
            #expect(UsageJournalSnapshot.index(of: .strong) == 4)
            #expect(UsageJournalSnapshot.index(of: .heavy) == UsageAnalytics.heavyLevelIndex)
            // The UI maps back through the same table.
            for level in DoseLevel.allCases {
                #expect(UsageAxes.doseLevel(UsageJournalSnapshot.index(of: level)) == level)
            }
        }

        private let mdmaLadder = DoseRange(
            threshold: 20, light: 40 ... 75, common: 75 ... 110, strong: 110 ... 150, heavy: 150,
        )

        @Test
        func `A dose in the ladder's own unit resolves to its tier`() {
            func level(_ amount: Double) -> Int? {
                levelIndex(mdmaLadder, "mg", amount, "mg")
            }
            #expect(level(10) == UsageJournalSnapshot.index(of: .sub))
            #expect(level(25) == UsageJournalSnapshot.index(of: .threshold))
            #expect(level(50) == UsageJournalSnapshot.index(of: .light))
            #expect(level(90) == UsageJournalSnapshot.index(of: .common))
            #expect(level(120) == UsageJournalSnapshot.index(of: .strong))
            #expect(level(200) == UsageJournalSnapshot.index(of: .heavy))
        }

        @Test
        func `A convertible mass unit is converted before it is placed`() {
            // 0.09 g is 90 mg — common, not sub-threshold.
            #expect(
                levelIndex(mdmaLadder, "mg", 0.09, "g")
                    == UsageJournalSnapshot.index(of: .common),
            )
            // Both spellings of micro must work; only one of them is MICRO SIGN.
            let microgram = DoseRange(threshold: 20, light: 50 ... 100, common: 100 ... 150, strong: 150 ... 200, heavy: 200)
            #expect(
                levelIndex(microgram, "µg", 0.12, "mg")
                    == UsageJournalSnapshot.index(of: .common),
            )
        }

        @Test
        func `An incomparable unit drops out instead of being read across`() {
            // A volume against a mass ladder: 5 mL is not 5 mg.
            #expect(levelIndex(mdmaLadder, "mg", 5, "mL") == nil)
            #expect(levelIndex(mdmaLadder, "mg", 5, "IU") == nil)
            // A qualified unit states a basis; folding it onto plain mg would
            // compare a freebase amount against a salt ladder.
            #expect(levelIndex(mdmaLadder, "mg", 90, "mg (freebase)") == nil)
        }

        @Test
        func `An empty ladder places nothing`() {
            #expect(levelIndex(DoseRange(), "mg", 90, "mg") == nil)
        }

        @Test
        func `A common dose is expressed as a multiple of the common midpoint`() {
            /// MDMA common band is 75–110, midpoint 92.5.
            func common(_ amount: Double, _ unit: String = "mg") -> Double? {
                commonDoses(mdmaLadder, "mg", amount, unit)
            }
            // A dose at the midpoint is exactly one common dose.
            #expect(common(92.5) == 1.0)
            // Double the midpoint is two common doses.
            #expect(common(185) == 2.0)
            // Converted from grams first: 0.0925 g = 92.5 mg = 1.0.
            #expect(common(0.0925, "g") == 1.0)
        }

        @Test
        func `Common-dose units need a common band and a convertible unit`() {
            // No common tier: threshold/heavy only.
            let noCommon = DoseRange(threshold: 20, heavy: 200)
            #expect(commonDoses(noCommon, "mg", 50, "mg") == nil)
            // Incomparable unit against a mass ladder.
            #expect(commonDoses(mdmaLadder, "mg", 5, "mL") == nil)
        }

        @Test
        func `Dose-level buckets carry only placeable entries and report coverage`() {
            let start = date(2_026, 6, 1, 0)
            let starts = (0 ..< 3).map { start.addingTimeInterval(Double($0) * 86_400) }
            let entries = [
                snapshot(level: 3, at: date(2_026, 6, 1, 10)),
                snapshot(level: 3, at: date(2_026, 6, 1, 20)),
                snapshot(level: 5, at: date(2_026, 6, 2, 10)),
                snapshot(level: nil, at: date(2_026, 6, 2, 11)),
                snapshot(level: nil, at: date(2_026, 6, 3, 11)),
            ]

            let breakdown = UsageAnalytics.doseLevels(
                entries, ranking: [(substanceIndex: 0, count: 5)], bucketStarts: starts, calendar: utc,
            )

            #expect(breakdown.resolvedEntries == 3)
            #expect(breakdown.totalEntries == 5)
            #expect(abs(breakdown.coverage - 0.6) < 0.0001)
            #expect(!breakdown.isLowCoverage)
            #expect(breakdown.overall.count == 2)
            #expect(breakdown.overall.first?.counts[3] == 2)
            #expect(breakdown.selectableSubstances == [0])
        }

        @Test
        func `Coverage under thirty percent demotes the section`() {
            let start = date(2_026, 6, 1, 0)
            var entries = [snapshot(level: 3, at: date(2_026, 6, 1, 10))]
            for hour in 0 ..< 9 {
                entries.append(snapshot(level: nil, at: date(2_026, 6, 1, 11 + hour % 12)))
            }

            let breakdown = UsageAnalytics.doseLevels(
                entries, ranking: [(substanceIndex: 0, count: 10)], bucketStarts: [start], calendar: utc,
            )

            #expect(breakdown.coverage == 0.1)
            #expect(breakdown.isLowCoverage)
        }
    }
}

/// A dose of `amount` `unit` placed on `range` written in `ladderUnit`, as the
/// Dose-level tier index.
private func levelIndex(_ range: DoseRange, _ ladderUnit: String, _ amount: Double, _ unit: String) -> Int? {
    DoseLadder(range: range, unit: ladderUnit).level(of: DoseQuantity(amount, unit: unit)).map(UsageJournalSnapshot.index(of:))
}

/// A dose of `amount` `unit` as a multiple of `range`'s common dose.
private func commonDoses(_ range: DoseRange, _ ladderUnit: String, _ amount: Double, _ unit: String) -> Double? {
    DoseLadder(range: range, unit: ladderUnit).commonDoses(of: DoseQuantity(amount, unit: unit))
}
