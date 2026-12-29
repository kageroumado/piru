import Foundation

extension Double {
    /// Exposure numbers span MME (tens), diazepam-mg (tens), common-doses (single
    /// digits) and raw mg (up to thousands) — round to whole units above 10, one
    /// decimal below.
    var exposureFormatted: String {
        self >= 10
            ? formatted(.number.precision(.fractionLength(0)))
            : formatted(.number.precision(.fractionLength(0 ... 1)))
    }
}
