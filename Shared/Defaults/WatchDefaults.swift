import Foundation

// The keys the watch app reads, which the phone app reads too. Each device keeps its own
// copy in its own standard defaults.

nonisolated extension DefaultsKey {
    /// A counter that moves when the journal is erased or another journal takes the watch,
    /// so late watch doses and stale async work against the old journal are dropped.
    static var journalResetGeneration: DefaultsKey<Int> {
        .init("journalResetGeneration", default: 0)
    }

    /// On the watch, the number of the last My Meds change it made; on the phone, the number
    /// of the last watch change it handled.
    static var watchMedChange: DefaultsKey<Int> {
        .init("watchMedChange", default: 0)
    }
}
