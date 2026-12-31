import Foundation

/// Fix Units: a new amount and unit for each selected dose.
///
/// Converting goes through ``DoseQuantity`` and stays inside one family (µg, mg and g; mL), so
/// every factor is one the app already uses. Relabeling writes a unit of the person's choosing
/// and multiplies the amount by their factor.
nonisolated enum JournalUnitFix {
    /// The units Convert offers.
    static let convertUnits = ["µg", "mg", "g", "mL"]

    enum Mode: Equatable, Sendable {
        /// Into `unit`, one of ``convertUnits``.
        case convert(to: String)
        /// Written as `unit`, the amount multiplied by `factor`.
        case relabel(to: String, factor: Double)
    }

    /// One dose's new amount and unit.
    struct Change: Identifiable, Sendable {
        let dose: JournalDose
        let amount: Double
        let unit: String
        /// New amount over old: what an approximate dose's ± is multiplied by.
        let factor: Double

        var id: UUID {
            dose.id
        }
    }

    struct Plan: Sendable {
        var changes: [Change] = []
        /// Already in the target unit.
        var unchanged = 0
        /// A mass asked for as a volume, or the reverse.
        var otherFamily = 0
        /// A unit that is neither a mass nor a volume (tabs, IU, a custom unit).
        var unknownUnit = 0
        /// An unknown dose has no amount to convert.
        var unknownDose = 0
        /// Logged by volume: the amount follows from the volume and strength.
        var byVolume = 0
        /// Doses this device can't change.
        var notEditable = 0

        var skipped: Int {
            otherFamily + unknownUnit + unknownDose + byVolume + notEditable
        }
    }

    static func plan(_ doses: [JournalDose], mode: Mode) -> Plan {
        var plan = Plan()
        for dose in doses {
            guard dose.isEditable else { plan.notEditable += 1; continue }
            guard !dose.isByVolume else { plan.byVolume += 1; continue }
            switch mode {
            case let .convert(target):
                guard !dose.isUnknownDose else { plan.unknownDose += 1; continue }
                let quantity = DoseQuantity(dose.amount, unit: dose.unit)
                if case .count = quantity { plan.unknownUnit += 1; continue }
                guard let value = quantity.value(in: target),
                      let factor = DoseQuantity(1, unit: dose.unit).value(in: target) else {
                    plan.otherFamily += 1
                    continue
                }
                if dose.unit == target { plan.unchanged += 1; continue }
                plan.changes.append(Change(dose: dose, amount: tidy(value), unit: target, factor: factor))
            case let .relabel(target, factor):
                let unit = target.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !unit.isEmpty, factor.isFinite, factor > 0 else { continue }
                if dose.unit == unit, factor == 1 { plan.unchanged += 1; continue }
                let amount = dose.isUnknownDose ? dose.amount : tidy(dose.amount * factor)
                plan.changes.append(Change(dose: dose, amount: amount, unit: unit, factor: factor))
            }
        }
        return plan
    }

    /// `value` rounded to 10 significant digits: what turns 0.30000000000000004 into 0.3 after a
    /// conversion, far below any precision a dose is logged at.
    static func tidy(_ value: Double) -> Double {
        guard value.isFinite, value != 0 else { return value }
        let magnitude = (log10(abs(value))).rounded(.down)
        let scale = pow(10, 9 - magnitude)
        return (value * scale).rounded() / scale
    }
}
