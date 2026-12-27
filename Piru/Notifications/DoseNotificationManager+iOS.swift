import BackgroundTasks
import SwiftData

extension DoseNotificationManager {
    /// The background refresh that resyncs the med reminders once a daily
    /// slot taken early has passed its time, so its repeating trigger comes
    /// back without the app being opened. Listed in `BGTaskSchedulerPermittedIdentifiers`.
    static let reminderResyncTaskIdentifier = "com.piru.app.med-reminder-resync"

    /// Registers the resync's launch handler; called once at launch, before
    /// the app finishes launching.
    static func registerReminderResync() {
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
        let request = BGAppRefreshTaskRequest(identifier: reminderResyncTaskIdentifier)
        request.earliestBeginDate = date
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handleReminderResync(_ task: BGAppRefreshTask) {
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
