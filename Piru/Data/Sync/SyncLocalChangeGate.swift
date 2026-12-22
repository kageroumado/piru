import Foundation

/// Tells a change of the dose log made on this device from one sync announced itself.
///
/// The log's change ticks coalesce and a tick sent while nobody listens is lost, so ticks cannot
/// be paired with announcements one to one. The gate compares two totals between the moments it
/// is asked: how far `DoseLogService.revision` moved, and how many of those moves sync made
/// (`SyncCoordinator.announcedChanges`). Any surplus is a change this device made.
nonisolated struct SyncLocalChangeGate: Sendable {
    private var revision: Int
    private var announced: Int

    init(revision: Int, announced: Int) {
        self.revision = revision
        self.announced = announced
    }

    /// Whether the log moved on this device's account since the gate was last asked.
    mutating func takeLocalChange(revision: Int, announced: Int) -> Bool {
        defer {
            self.revision = revision
            self.announced = announced
        }
        return revision - self.revision > announced - self.announced
    }
}
