import Foundation
import SwiftData

/// What asks the running sync for a pass while the app is open: the dose log's changes
/// (`DoseLogService.changeStream()`) and, on Apple platforms, the saves of synced models by any
/// context but an engine's own, each through ``SyncCoordinator/requestPass()``, plus a poll. On
/// Android an edit to a model the dose log does not cover goes out with the next dose change,
/// poll or return to the front.
@DatabaseActor
final class SyncLocalChangeWatch {
    private var watchers: [Task<Void, Never>] = []
    /// The pass a local change asked for, 2 s after the last ask (``debounce(_:)``).
    private var requestedPass: Task<Void, Never>?

    var isWatching: Bool {
        !watchers.isEmpty
    }

    /// Starts watching over again, with `poll` every `pollSeconds`. A pass still waiting on its
    /// debounce is dropped.
    func start(pollSeconds: Int, poll: @escaping @Sendable @DatabaseActor () async -> Void) {
        stop()
        watchers = [
            Task(name: "Sync after dose changes") { @MainActor in
                var gate = SyncLocalChangeGate(revision: DoseLogService.shared.revision, announced: SyncLocalChangeGate.announced)
                for await _ in DoseLogService.shared.changeStream() {
                    guard gate.takeLocalChange(revision: DoseLogService.shared.revision, announced: SyncLocalChangeGate.announced)
                    else { continue }
                    await SyncCoordinator.shared.requestPass()
                }
            },
            Task(name: "Sync poll") {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(pollSeconds))
                    await poll()
                }
            },
        ]
        #if canImport(Darwin)
            watchers.append(Self.savesOutside())
        #endif
    }

    /// Runs `pass` 2 s after the last call: a save and the dose log's change for it arrive
    /// together and make one pass. A pass under way is never cancelled by a later call.
    func debounce(_ pass: @escaping @Sendable @DatabaseActor () async -> Void) {
        requestedPass?.cancel()
        requestedPass = Task(name: "Debounced sync after a local change") {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            requestedPass = nil
            await pass()
        }
    }

    func stop() {
        for watcher in watchers {
            watcher.cancel()
        }
        watchers = []
        requestedPass?.cancel()
        requestedPass = nil
    }

    #if canImport(Darwin)
        /// A pass 2 s after the last save of a synced model by any context but an engine's own:
        /// the owner's journal's, or one mirroring a journal shared with the owner, whose saves
        /// are what a pass wrote (``SyncCoordinator/isEngineContext(_:)``).
        private static func savesOutside() -> Task<Void, Never> {
            Task(name: "Sync after SwiftData saves") { @DatabaseActor in
                for await note in NotificationCenter.default.notifications(named: ModelContext.didSave) {
                    if let saved = note.object as? ModelContext, SyncCoordinator.shared.isEngineContext(ObjectIdentifier(saved)) {
                        continue
                    }
                    guard touchesSyncedModel(note.userInfo) else { continue }
                    SyncCoordinator.shared.requestPass()
                }
            }
        }

        /// The entity names of the models sync leaves out.
        private static let unsyncedEntityNames = Set(SyncStore.excludedRecordTypes.map { String(describing: $0) })

        /// Whether a save wrote any model sync carries: `false` only when every record it names
        /// is of a model sync leaves out (``SyncStore/excludedRecordTypes``).
        private static func touchesSyncedModel(_ userInfo: [AnyHashable: Any]?) -> Bool {
            let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
            var named = false
            for key in keys {
                guard let value = userInfo?[key.rawValue] else { continue }
                guard let ids = value as? [PersistentIdentifier] else { return true }
                if ids.contains(where: { !unsyncedEntityNames.contains($0.entityName) }) { return true }
                named = named || !ids.isEmpty
            }
            return !named
        }
    #endif
}
