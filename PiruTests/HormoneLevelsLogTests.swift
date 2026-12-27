import Foundation
import SwiftData
import Testing
@testable import Piru

/// The per-ester grouping the Hormone Levels insight reads out of the dose log:
/// each dose is bucketed by its own ester so a
/// switch or a mix sums honestly, catalog-only esters become markers not curves, and
/// a dose that names no ester falls back to the analyte default.
@Suite("HormoneLevelsLog")
struct HormoneLevelsLogTests {
    private func entry(_ substance: String, amount: Double, unit: String, route: RouteOfAdministration, daysAgo: Double) -> DoseEntry {
        DoseEntry(substance: substance, amount: amount, unit: unit, route: route, timestamp: Date.now.addingTimeInterval(-daysAgo * 86_400))
    }

    @Test
    func `A valerate to cypionate switch groups into two esters`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let entries = [
            entry("Estradiol Valerate", amount: 4, unit: "mg", route: .intramuscular, daysAgo: 28),
            entry("Estradiol Valerate", amount: 4, unit: "mg", route: .intramuscular, daysAgo: 21),
            entry("Estradiol Cypionate", amount: 3, unit: "mg", route: .intramuscular, daysAgo: 14),
            entry("Estradiol Cypionate", amount: 3, unit: "mg", route: .intramuscular, daysAgo: 7),
        ]
        let grouped = HormoneLevelsLog.grouped(from: entries, analyte: .estradiol, volumeConcentrationMgPerML: nil)
        #expect(grouped.esterGroups.count == 2)
        let ids = grouped.esterGroups.map(\.ester.esterID)
        #expect(ids.contains("estradiol_valerate"))
        #expect(ids.contains("estradiol_cypionate"))
        #expect(grouped.esterGroups.allSatisfy { $0.injections.count == 2 })
        #expect(grouped.allInjections.count == 4)
        #expect(grouped.hasModelableInjections)
    }

    @Test
    func `A dose that names no ester falls back to the logged-dominant ester`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let entries = [
            entry("Estradiol Valerate", amount: 4, unit: "mg", route: .intramuscular, daysAgo: 14),
            entry("Estradiol", amount: 4, unit: "mg", route: .intramuscular, daysAgo: 7),
        ]
        let grouped = HormoneLevelsLog.grouped(from: entries, analyte: .estradiol, volumeConcentrationMgPerML: nil)
        // Both doses land in one ester bucket: the named valerate, plus the bare dose
        // routed to the analyte default (valerate is the only ester the log names).
        #expect(grouped.esterGroups.count == 1)
        #expect(grouped.esterGroups.first?.ester.esterID == "estradiol_valerate")
        #expect(grouped.esterGroups.first?.injections.count == 2)
    }

    @Test
    func `A catalog-only ester becomes a marker, never a curve`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let entries = [
            entry("Estradiol Undecylate", amount: 10, unit: "mg", route: .intramuscular, daysAgo: 20),
        ]
        let grouped = HormoneLevelsLog.grouped(from: entries, analyte: .estradiol, volumeConcentrationMgPerML: nil)
        #expect(grouped.esterGroups.isEmpty)
        #expect(grouped.catalogOnlyMarkers.count == 1)
        #expect(grouped.catalogOnlyMarkers.first?.ester.esterID == "estradiol_undecylate")
        #expect(!grouped.hasModelableInjections)
    }

    @Test
    func `mL doses are counted until a vial strength converts them`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let entries = [
            entry("Estradiol Enanthate", amount: 0.1, unit: "ml", route: .subcutaneous, daysAgo: 14),
            entry("Estradiol Enanthate", amount: 0.1, unit: "ml", route: .subcutaneous, daysAgo: 7),
        ]
        let unset = HormoneLevelsLog.grouped(from: entries, analyte: .estradiol, volumeConcentrationMgPerML: nil)
        #expect(unset.esterGroups.isEmpty)
        #expect(unset.volumeLoggedCount == 2)

        let converted = HormoneLevelsLog.grouped(from: entries, analyte: .estradiol, volumeConcentrationMgPerML: 40)
        #expect(converted.esterGroups.count == 1)
        #expect(converted.esterGroups.first?.injections.count == 2)
        #expect(converted.esterGroups.first?.injections.allSatisfy { abs($0.doseMg - 4) < 0.0001 } == true)
    }

    // MARK: - One walk of the log

    /// A journal of both hormones among doses the grouping passes over: an oral dose
    /// of a family, an injection of another substance, an oral dose of another.
    private var mixedLog: [DoseEntry] {
        [
            entry("Estradiol Valerate", amount: 4, unit: "mg", route: .intramuscular, daysAgo: 28),
            entry("Estradiol Valerate", amount: 4, unit: "mg", route: .intramuscular, daysAgo: 21),
            entry("Estradiol Cypionate", amount: 3, unit: "mg", route: .intramuscular, daysAgo: 14),
            entry("Estradiol", amount: 5, unit: "mg", route: .intramuscular, daysAgo: 7),
            entry("Estradiol Undecylate", amount: 10, unit: "mg", route: .intramuscular, daysAgo: 20),
            DoseEntry(
                substance: "Testosterone", amount: 50, unit: "mg", route: .subcutaneous, saltForm: "Cypionate",
                timestamp: Date.now.addingTimeInterval(-10 * 86_400),
            ),
            DoseEntry(
                substance: "Testosterone", amount: 0.2, unit: "ml", route: .subcutaneous, saltForm: "Enanthate",
                timestamp: Date.now.addingTimeInterval(-3 * 86_400),
            ),
            entry("Estradiol", amount: 2, unit: "mg", route: .oral, daysAgo: 1),
            entry("Ketamine", amount: 50, unit: "mg", route: .intramuscular, daysAgo: 2),
            entry("Caffeine", amount: 100, unit: "mg", route: .oral, daysAgo: 0.5),
        ]
    }

    /// Each ester's doses in date order (mg, to the microgram), then the markers and
    /// the mL count.
    private func summary(_ grouped: HormoneLevelsLog.Grouped) -> [String] {
        var lines: [String] = []
        for group in grouped.esterGroups {
            let doses = group.injections.map { "\(($0.doseMg * 1_000).rounded() / 1_000)" }
            lines.append("\(group.ester.esterID): \(doses.joined(separator: ", "))")
        }
        for marker in grouped.catalogOnlyMarkers {
            lines.append("marker: \(marker.ester.esterID)")
        }
        lines.append("mL: \(grouped.volumeLoggedCount)")
        return lines
    }

    @Test
    func `One walk of the log groups each hormone by its own esters`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let log = mixedLog
        // The journal arrives newest first; the grouping reads the same either way.
        for entries in [log, Array(log.reversed())] {
            let groups = HormoneLevelsLog.groupedByAnalyte(from: entries) { $0 == .testosterone ? 200 : nil }
            #expect(groups.map(\.analyte) == [.estradiol, .testosterone])
            let estradiol = try #require(groups.first { $0.analyte == .estradiol }?.grouped)
            // The dose that names no ester joins valerate, the ester logged most.
            #expect(summary(estradiol) == [
                "estradiol_cypionate: 3.0",
                "estradiol_valerate: 4.0, 4.0, 5.0",
                "marker: estradiol_undecylate",
                "mL: 0",
            ])
            let testosterone = try #require(groups.first { $0.analyte == .testosterone }?.grouped)
            #expect(summary(testosterone) == [
                "testosterone_cypionate: 50.0",
                "testosterone_enanthate: 40.0",
                "mL: 1",
            ])
            for (analyte, grouped) in groups {
                let alone = HormoneLevelsLog.grouped(
                    from: entries, analyte: analyte,
                    volumeConcentrationMgPerML: analyte == .testosterone ? 200 : nil,
                )
                #expect(summary(grouped) == summary(alone))
                #expect(grouped.allInjections.map(\.date) == alone.allInjections.map(\.date))
            }
        }
    }

    @Test
    func `Only an injected dose of a hormone family is read off the log`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let doses = HormoneLevelsLog.injectedDoses(in: mixedLog)
        #expect(doses.map(\.label) == ["Valerate", "Valerate", "Cypionate", nil, "Undecylate", "Cypionate", "Enanthate"])
        #expect(Set(doses.map(\.uid)).count == 2)
        #expect(doses.allSatisfy { $0.quantity != nil })
    }

    @Test
    func `The card's gate opens on an injected hormone alone`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        #expect(HormoneLevelsLog.hasInjectableHormone(in: mixedLog))
        #expect(HormoneLevelsLog.hasInjectableHormone(in: [
            entry("Caffeine", amount: 100, unit: "mg", route: .oral, daysAgo: 1),
            entry("Estradiol Enanthate", amount: 0.1, unit: "ml", route: .subcutaneous, daysAgo: 7),
        ]))
        #expect(!HormoneLevelsLog.hasInjectableHormone(in: [
            entry("Estradiol", amount: 2, unit: "mg", route: .oral, daysAgo: 1),
            entry("Estradiol Valerate", amount: 2, unit: "mg", route: .sublingual, daysAgo: 1),
            entry("Ketamine", amount: 50, unit: "mg", route: .intramuscular, daysAgo: 2),
        ]))
        #expect(!HormoneLevelsLog.hasInjectableHormone(in: []))
    }
}
