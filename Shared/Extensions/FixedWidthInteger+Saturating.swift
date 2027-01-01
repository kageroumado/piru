import Foundation

nonisolated extension FixedWidthInteger {
    /// `value` toward zero as an integer. The plain conversion traps on a value
    /// past the type's range and on one that is not a number; here those are
    /// the nearest end of the range and 0.
    init(saturating value: Double) {
        self = Self(exactly: value.rounded(.towardZero)) ?? (value.isNaN ? 0 : (value < 0 ? .min : .max))
    }
}
