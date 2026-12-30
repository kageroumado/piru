import BackgroundTasks
import SwiftData

extension DoseNotificationManager {
    /// The background refresh that resyncs the med reminders once a daily
    /// slot taken early has passed its time, so its repeating trigger comes
    /// back without the app being opened. Listed in `BGTaskSchedulerPermittedIdentifiers`.
    static let reminderResyncTaskIdentifier = "com.piru.app.med-reminder-resync"

    /// How long a resync that found the journal sealed waits before it asks again.
    private static let sealedResyncRetry: TimeInterval = 30 * 60

    /// The latest resync submission, which the next one waits for.
    private static var resyncSubmission: Task<Void, Never>?

    /// Whether ``registerReminderResync()`` ran in this process. iOS raises an
    /// Objective-C exception, which `try?` does not catch, for a request whose
    /// identifier has no launch handler, as in the unit-test host.
    private static var resyncRegistered = false

    /// Registers the resync's launch handler; called once at launch, before
    /// the app finishes launching.
    static func registerReminderResync() {
        resyncRegistered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: reminderResyncTaskIdentifier, using: .main) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            MainActor.assumeIsolated {
                handleReminderResync(task)
            }
        }
    }

    /// Asks iOS for the resync no earlier than `date`. A later request
    /// replaces this one; iOS runs it when it sees fit, or not at all, so a
    /// foreground sync still does the same work.
    static func requestReminderResync(after date: Date) {
        guard resyncRegistered else { return }
        let request = BGAppRefreshTaskRequest(identifier: reminderResyncTaskIdentifier)
        request.earliestBeginDate = date
        // Submission blocks, so it runs off the main actor, after the one before it: the last
        // request submitted is the one iOS keeps. The hold, taken here, keeps a request made
        // as the app leaves the foreground from being suspended before it reaches iOS.
        let previous = resyncSubmission
        let hold = BackgroundActivity.hold("Request reminder resync")
        resyncSubmission = Task(name: "Request reminder resync") { @concurrent in
            defer { hold.end() }
            await previous?.value
            try? await BGTaskScheduler.shared.submitTaskRequest(request)
        }
    }

    private static func handleReminderResync(_ task: BGAppRefreshTask) {
        // A sealed journal on a locked phone can't be read (StoreSeal.isShutNow): ask again later,
        // and the next return to the foreground resyncs in any case.
        guard !StoreSeal.isShutNow else {
            requestReminderResync(after: .now.addingTimeInterval(sealedResyncRetry))
            task.setTaskCompleted(success: true)
            return
        }
        let work = Task {
            if let container = modelContainer {
                await DatabaseSuspension.withResumedInWake {
                    // A launch into the background runs no launch passes, so the catalog the
                    // reminders resolve names against is still cold here.
                    await SubstanceStore.shared.ensureAllLoaded()
                    await syncMedRemindersIfNeeded(container: container)
                    await pendingReplacement?.value
                }
            }
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { @Sendable in
            work.cancel()
        }
    }
}
