/// Runs `work` on the global concurrent executor, inheriting the caller's
/// priority, cancellation and task-locals.
///
/// The one-line form of a `@concurrent` function, for a synchronous call that
/// must not run on the caller's actor. A body longer than a line gets its own
/// named `@concurrent` function beside its caller.
@concurrent
nonisolated func offMain<T: Sendable, E: Error>(_ work: @Sendable () throws(E) -> T) async throws(E) -> T {
    try work()
}
