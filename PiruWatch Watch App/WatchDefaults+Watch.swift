import Foundation

// The keys only the watch app reads, in its own standard defaults.

nonisolated extension DefaultsKey {
    /// The med slots ticked or unticked on the watch whose change the phone has not
    /// answered yet, as JSON of `WatchSyncCoordinator`'s holds by slot.
    static var watchMedHolds: DefaultsKey<Data?> {
        .init("watchMedHolds", default: nil)
    }
}
