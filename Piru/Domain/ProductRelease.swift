import Foundation

/// How an extended-release product lets its dose into the blood, as authored in
/// `product_release`: each input's share of the dose, the lag before it starts, and
/// how it releases. Concerta is a 22% overcoat absorbed like a tablet plus a 78%
/// osmotic core released at a steady rate; Ritalin LA is two halves four hours apart;
/// Azstarys is 30% dexmethylphenidate absorbed like a tablet plus 70% prodrug that
/// releases it slowly over the day.
///
/// This is the plasma side of the product. Its effect envelope (how long it works)
/// is the separate ``DoseEntry/productDuration``. ``PKResolver`` turns a release into
/// ``DoseKinetics`` once the dose's half-life and its parent's immediate-release
/// absorption are known.
nonisolated struct ProductRelease: Hashable, Sendable {
    nonisolated struct Input: Hashable, Sendable {
        nonisolated enum Kind: Hashable, Sendable {
            /// Absorbed like an immediate-release tablet. `timeToPeakMinutes` is the
            /// plasma Tmax this input reaches on its own; `nil` means the parent's own
            /// immediate-release absorption.
            case firstOrder(timeToPeakMinutes: Double?)
            /// Absorbed first-order with an absorption half-life of `minutes`, for an
            /// input that enters more slowly than the parent is cleared: a prodrug
            /// converted gradually in the gut (Azstarys's serdexmethylphenidate). Its
            /// rate is slower than elimination, so the plasma tail follows it, and a
            /// Tmax cannot name it (``PKModel/estimateKa(timeToPeak:ke:)`` only finds
            /// the faster of the two rates that share one Tmax).
            case firstOrderHalfLife(minutes: Double)
            /// Released at a constant rate across `minutes`.
            case zeroOrder(minutes: Double)
        }

        let fraction: Double
        let lagMinutes: Double
        let kind: Kind
    }

    let inputs: [Input]
    /// The product's plasma exposure per logged milligram, relative to the parent's
    /// plain oral form: 0.75 for Azstarys, whose prodrug share is converted
    /// incompletely. The effect model multiplies the dose by it; the amount-in-body
    /// figures count the dose as logged.
    var relativeBioavailability: Double = 1
}
