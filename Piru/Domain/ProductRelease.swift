import Foundation

/// How an extended-release product lets its dose into the blood, as authored in
/// `product_release`: each input's share of the dose, the lag before it starts, and
/// how it releases. Concerta is a 22% overcoat absorbed like a tablet plus a 78%
/// osmotic core released at a steady rate; Ritalin LA is two halves four hours apart.
///
/// This is the plasma side of the product. Its effect envelope (how long it works)
/// is the separate ``DoseEntry/productDuration``. ``PKResolver`` turns a release into
/// ``DoseKinetics`` once the dose's half-life and its parent's immediate-release
/// absorption are known.
struct ProductRelease: Hashable {
    struct Input: Hashable {
        enum Kind: Hashable {
            /// Absorbed like an immediate-release tablet. `timeToPeakMinutes` is the
            /// plasma Tmax this input reaches on its own; `nil` means the parent's own
            /// immediate-release absorption.
            case firstOrder(timeToPeakMinutes: Double?)
            /// Released at a constant rate across `minutes`.
            case zeroOrder(minutes: Double)
        }

        let fraction: Double
        let lagMinutes: Double
        let kind: Kind
    }

    let inputs: [Input]
}
