import Foundation
import SwiftData

/// "Everyday": the routine the decoy journal shows. Caffeine most mornings,
/// vitamin D3 and magnesium nearly daily, melatonin and ibuprofen now and
/// then, each at a time that moves a little from day to day.
///
/// A day's doses are drawn from the seed and the day alone, so the same day
/// always reads the same, and filling the days since the journal last showed
/// continues the routine without a gap that would date the switch.
nonisolated enum DecoyRoutine {
    struct Dose: Equatable, Sendable {
        let substance: String
        let amount: Double
        let unit: String
        let timestamp: Date
    }

    /// How far back the routine reaches when the decoy journal is made.
    static let daysOfHistory = 63

    /// Every dose of the routine after `after` (the start of the history for
    /// `nil`) and up to `now`, oldest first.
    static func doses(after: Date?, upTo now: Date, seed: UInt64, calendar: Calendar = .current) -> [Dose] {
        let today = calendar.startOfDay(for: now)
        let history = calendar.date(byAdding: .day, value: -daysOfHistory, to: today) ?? today
        var day = after.map { max(calendar.startOfDay(for: $0), history) } ?? history
        var out: [Dose] = []
        while day <= today {
            out += doses(on: day, seed: seed, calendar: calendar).filter { dose in
                dose.timestamp <= now && after.map { dose.timestamp > $0 } ?? true
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    /// One day's doses, in time order. The same for the same seed and day.
    static func doses(on day: Date, seed: UInt64, calendar: Calendar = .current) -> [Dose] {
        let start = calendar.startOfDay(for: day)
        let ordinal = UInt64(calendar.ordinality(of: .day, in: .era, for: start) ?? 0)
        var random = SplitMix64(state: seed ^ (ordinal &* 0x9E37_79B9_7F4A_7C15))
        var out: [Dose] = []

        func add(_ substance: String, _ amount: Double, _ unit: String, minutes: ClosedRange<Int>) {
            let minute = Int(random.next() % UInt64(minutes.count)) + minutes.lowerBound
            guard let time = calendar.date(byAdding: .minute, value: minute, to: start) else { return }
            out.append(Dose(substance: substance, amount: amount, unit: unit, timestamp: time))
        }
        /// True `percent` days in a hundred.
        func chance(_ percent: UInt64) -> Bool {
            random.next() % 100 < percent
        }

        let hadCoffee = chance(86)
        if hadCoffee {
            add("Caffeine", chance(30) ? 120 : 95, "mg", minutes: 7 * 60 + 35 ... 9 * 60 + 10)
        }
        if chance(93) {
            add("Vitamin D3", 25, "µg", minutes: 7 * 60 + 40 ... 9 * 60 + 20)
        }
        if hadCoffee, chance(28) {
            add("Caffeine", 95, "mg", minutes: 13 * 60 ... 15 * 60 + 30)
        }
        if chance(11) {
            add("Ibuprofen", chance(70) ? 400 : 200, "mg", minutes: 11 * 60 ... 17 * 60)
        }
        if chance(90) {
            add("Magnesium", 200, "mg", minutes: 21 * 60 ... 22 * 60 + 20)
        }
        if chance(26) {
            add("Melatonin", 1, "mg", minutes: 22 * 60 + 15 ... 23 * 60 + 10)
        }
        return out.sorted { $0.timestamp < $1.timestamp }
    }

    /// The generator the seed feeds: small, fast, and the same on every platform.
    private struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

extension DecoyRoutine {
    /// Log `doses` into `context` the way a hand-logged dose is: a plain
    /// entry with the catalog's identity and its substance's color row, then
    /// grouped into sessions. An entry carries nothing that says where it came
    /// from. The color is the installed catalog tint: a fill can run before the
    /// catalog is warm, and the launch's default refresh corrects the rest.
    @MainActor
    static func log(_ doses: [Dose], into context: ModelContext) {
        guard !doses.isEmpty else { return }
        var colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        for dose in doses {
            context.insert(DoseEntry(
                substance: dose.substance, amount: dose.amount, unit: dose.unit, route: .oral,
                substanceUID: SubstanceLibrary.substanceUID(for: dose.substance),
                timestamp: dose.timestamp,
            ))
            if !colors.hasColor(for: dose.substance) {
                let row = SubstanceColor(substance: dose.substance, tint: SubstanceColorStore.backgroundDefaults(dose.substance), usesDefault: true)
                context.insert(row)
                colors.append(row)
            }
        }
        context.saveOrLog("decoy doses")
        SessionService.assignUnassignedDoses(in: context)
        context.saveOrLog("decoy sessions")
    }
}
