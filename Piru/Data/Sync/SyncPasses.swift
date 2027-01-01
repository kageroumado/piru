/// Runs sync's passes one at a time. A pass asked for while one runs makes that one go round
/// again, and the asker returns at once; ``waitUntilIdle()`` waits out the pass under way and every
/// round queued behind it.
@DatabaseActor
final class SyncPasses {
    /// The pass under way with the rounds queued behind it; `nil` between passes.
    private var task: Task<Void, Never>?
    /// Another round follows the one under way.
    var again = false

    nonisolated init() {}

    var isRunning: Bool {
        task != nil
    }

    /// Runs `round`, and again for as long as ``again`` was set during it and `goesOn` holds. While
    /// a pass runs, this only queues one more round of it. The pass runs in a task of its own, so
    /// others can wait for it, and cancelling the caller that started it cancels it, as if it ran
    /// in the caller's task.
    func run(
        _ round: @escaping @DatabaseActor () async -> Void,
        while goesOn: @escaping @DatabaseActor () -> Bool = { true },
    ) async {
        guard task == nil else {
            again = true
            return
        }
        let pass = Task(name: "Sync pass") {
            repeat {
                again = false
                await round()
            } while again && goesOn()
            task = nil
        }
        task = pass
        await withTaskCancellationHandler {
            await pass.value
        } onCancel: {
            pass.cancel()
        }
    }

    /// Returns once no pass runs.
    func waitUntilIdle() async {
        while let task {
            await task.value
        }
    }
}
