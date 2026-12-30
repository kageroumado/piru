import Foundation
import SwiftData

/// Keeps the links that follow a live session up to date while the app is open, and takes what
/// was deleted from a session off every other link of it
/// (``PublicShareService/followLiveSessions(in:afterLocalEdit:now:)``).
///
/// An edit made on this device is uploaded five seconds after the last one, one upload at a
/// time. An edit that arrived through sync is the uploading of the device that made it
/// (``SyncLocalChangeGate``). While a link follows a session, the session is looked at again
/// every few minutes, so the moment it stops being live is caught with no edit to announce it:
/// the link then gets one last snapshot and stops following. Coming forward runs a pass too,
/// which sends what an earlier one could not.
///
/// Only the journal on screen is followed. A link in another journal of this device's is
/// brought up to date when that journal is shown.
@MainActor
final class PublicShareAutoUpdater {
    static let shared = PublicShareAutoUpdater()

    private enum Timing {
        /// How long after the last edit an upload waits.
        static let debounce: Duration = .seconds(5)
        /// How often a followed session is checked for having ended.
        static let liveCheck: Duration = .seconds(300)
    }

    private let service: PublicShareService
    private let context: @MainActor () -> ModelContext?

    private var following: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    private var passing: Task<Void, Never>?
    private var liveCheck: Task<Void, Never>?
    /// Whether an edit arrived while a pass was running: one more pass follows it.
    private var again = false
    /// Whether the pass asked for answers an edit made on this device.
    private var editPending = false

    /// - Parameter context: The journal to follow, `nil` while there is none to publish from.
    init(
        service: PublicShareService = .shared,
        context: @escaping @MainActor () -> ModelContext? = { PublicShareAutoUpdater.shownJournal() },
    ) {
        self.service = service
        self.context = context
        service.removalFound = { [weak self] in self?.edited() }
    }

    /// The journal on screen when it is one of this device's own, and never the decoy's.
    static func shownJournal(in directory: ProfileDirectory = .shared) -> ModelContext? {
        guard directory.lens == .real, !directory.showsLinkedProfile else { return nil }
        return directory.openedActiveContainer?.mainContext
    }

    /// The app came forward. The first call starts following the journal's edits; every call
    /// brings the followed links up to date and asks again for the deletions a server has not
    /// confirmed (``PublicShareService/resume(directory:)``).
    func follow() {
        if following == nil {
            following = Task(name: "Public links follow the journal") {
                var gate = SyncLocalChangeGate(
                    revision: DoseLogService.shared.revision, announced: SyncLocalChangeGate.announced,
                )
                for await _ in DoseLogService.shared.changeStream() {
                    // A switch of journal arrives as a tick too: the new journal's saves are
                    // watched before anything is edited in it.
                    if let context = context() { service.watch(context) }
                    let local = gate.takeLocalChange(
                        revision: DoseLogService.shared.revision, announced: SyncLocalChangeGate.announced,
                    )
                    guard local else { continue }
                    edited()
                }
            }
        }
        if let context = context() { service.watch(context) }
        service.resume()
        startPass()
    }

    /// An edit was made on this device: a pass runs once no other has followed it for
    /// ``Timing/debounce``.
    func edited() {
        editPending = true
        waiting?.cancel()
        waiting = Task(name: "Public link upload debounce") {
            try? await Task.sleep(for: Timing.debounce)
            guard !Task.isCancelled else { return }
            startPass()
        }
    }

    /// A relabel was added, changed or deleted on this device: it can change a name on any
    /// session, so every link of the journal is compared on the pass that follows.
    func relabeled() {
        if let context = context() { service.checkEveryLink(in: context) }
        edited()
    }

    /// Runs a pass, or one more after the pass that is running.
    private func startPass() {
        guard passing == nil else {
            again = true
            return
        }
        passing = Task(name: "Update public links") {
            repeat {
                again = false
                await pass()
            } while again
            passing = nil
        }
    }

    private func pass() async {
        liveCheck?.cancel()
        liveCheck = nil
        let afterEdit = editPending
        editPending = false
        guard let context = context() else { return }
        let result = await service.followLiveSessions(in: context, afterLocalEdit: afterEdit)
        if result.passAgain { again = true }
        guard result.isFollowing else { return }
        liveCheck = Task(name: "Public link live check") {
            try? await Task.sleep(for: Timing.liveCheck)
            guard !Task.isCancelled else { return }
            startPass()
        }
    }
}
