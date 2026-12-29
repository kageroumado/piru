import Foundation
import Testing
@testable import Piru

/// ``InteractionChecker/activeEntries(from:at:)``, which looks each substance up once and drops an
/// entry older than the substance's longest window on its timestamp, against the filter it
/// replaced, kept here as the oracle.
@Suite("Interaction active window")
@MainActor
struct InteractionActiveWindowTests {
    private static func replacedActiveEntries(from entries: [DoseEntry], at time: Date) -> [DoseEntry] {
        entries.filter { entry in
            if entry.route.isLocalOnly { return false }
            guard let substance = SubstanceLibrary.lookup(entry.substance) else {
                return entry.timestamp.addingTimeInterval(86_400) > time
            }
            if let duration = substance.duration(for: entry.route) {
                return entry.timestamp.addingTimeInterval(duration.estimatedTotalMinutes * 60) > time
            }
            if let halfLife = substance.halfLifeMinutes {
                return entry.timestamp.addingTimeInterval(halfLife * 5 * 60) > time
            }
            return entry.timestamp.addingTimeInterval(86_400) > time
        }
    }

    @Test
    func `The active entries match the replaced filter across ages, routes and unknown names`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let names = [
            "Caffeine", "MDMA", "Alcohol", "Diazepam", "Fluoxetine", "Ketamine", "Cannabis", "Lisdexamfetamine",
            "Amiodarone", "Testosterone", "Melatonin", "Not A Substance", "LSD", "Sertraline", "Alprazolam",
        ]
        let routes: [RouteOfAdministration] = [.oral, .insufflation, .intravenous, .topical, .transdermal, .other]
        // Ages in hours, including doses logged after `now` and the edges of a day.
        let ages: [Double] = [-3, 0, 0.5, 2, 6, 11.9, 23.99, 24, 24.01, 30, 72, 24 * 7, 24 * 30, 24 * 90, 24 * 120]
        var entries: [DoseEntry] = []
        for name in names {
            for route in routes {
                for age in ages {
                    entries.append(DoseEntry(
                        substance: name, amount: 10, unit: "mg", route: route,
                        timestamp: now.addingTimeInterval(-age * 3600),
                    ))
                }
            }
        }
        let active = InteractionChecker.activeEntries(from: entries, at: now)
        let replaced = Self.replacedActiveEntries(from: entries, at: now)
        #expect(active.map(\.id) == replaced.map(\.id))
        #expect(!active.isEmpty)
        #expect(active.count < entries.count)
    }
}
