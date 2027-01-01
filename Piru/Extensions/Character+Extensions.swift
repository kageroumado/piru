import Foundation

nonisolated extension Character {
    /// ASCII A–Z, matching the pipeline's `isalpha() and isupper()` gate for the
    /// FAMILY alphabet without pulling in lowercase or Unicode letters.
    var isUppercaseASCIILetter: Bool {
        isASCII && isLetter && isUppercase
    }

    /// ASCII 0–9, matching the sentinel-digit test.
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}
