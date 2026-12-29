import SwiftData

extension ModelContainer {
    /// Whether this is the temporary in-memory store a launch put in place of
    /// a journal file that would not open. Nothing derived from it may leave
    /// the process: it holds none of the person's data, and what is logged
    /// into it is gone at the next quit. So the automatic backup, the Watch
    /// sync and the reminder schedule hold off while it is open.
    var isLaunchFallback: Bool {
        StoreLaunchState.shared.storeUnavailable && configurations.contains { $0.isStoredInMemoryOnly }
    }
}
