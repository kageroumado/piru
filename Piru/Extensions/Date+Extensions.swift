import Foundation

extension Date {
    /// Whole milliseconds since 1970, at the nearest end of `Int64` for a time
    /// past it: `Int64(_:)` traps there, and a stored date can be that far out.
    nonisolated var msSince1970: Int64 {
        Int64(saturating: timeIntervalSince1970 * 1_000)
    }

    /// A file's millisecond timestamp, held to `distantPast ... distantFuture`.
    /// That keeps `.distantPast`, which a model stores for "no date", exactly
    /// as written, and every date inside it converts back to milliseconds.
    nonisolated init(ms: Int64) {
        self = min(max(Date(timeIntervalSince1970: Double(ms) / 1_000.0), .distantPast), .distantFuture)
    }
}
