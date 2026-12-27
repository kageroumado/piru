import Foundation

/// The custom substances and units a task reads in place of the ones bound to
/// the journal on screen.
///
/// While a linked profile shows, ``CustomSubstanceStore/shared`` and
/// ``CustomUnitStore/shared`` hold the sharer's relabels, overrides and units.
/// Work done for this device's owner away from the screen (an agent's call, a
/// shortcut's query) binds the owner's stores here for its whole length, and
/// every overlay read in that task and the tasks it starts takes them through
/// ``CustomSubstanceStore/current`` and ``CustomUnitStore/current``:
/// ``SubstanceLibrary``, ``DoseTitle``, staging and the interaction classes.
/// The `shared` stores stay the screen's whatever is bound, so binding,
/// reloading and switching profiles inside a bound task still act on them.
nonisolated enum CustomsScope {
    /// The custom substances the task reads, or `nil` for the screen's.
    @TaskLocal static var substances: CustomSubstanceStore?
    /// The custom units the task reads, or `nil` for the screen's.
    @TaskLocal static var units: CustomUnitStore?

    /// Whether a task-bound store is in force. A cache the screen shares is
    /// then neither read nor filled, so neither side sees the other's overlay.
    static var isBound: Bool {
        substances != nil || units != nil
    }

    /// Run `operation` with `substances` and `units` bound for it and every
    /// task it starts.
    @MainActor
    static func reading<Result>(
        substances: CustomSubstanceStore, units: CustomUnitStore, _ operation: () async throws -> Result,
    ) async throws -> Result {
        try await $substances.withValue(substances) {
            try await $units.withValue(units) {
                try await operation()
            }
        }
    }
}
