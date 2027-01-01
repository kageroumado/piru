import Foundation
import WidgetKit

/// What showing and leaving the decoy journal do beyond the profile switch:
/// one step for each surface the ``JournalLens`` cannot cover, because it
/// holds something outside the profile list.
@MainActor
enum DecoyEffects {
    /// Wire the steps to ``DecoyJournal``. Called once, as the store opens.
    static func install() {
        DecoyJournal.shared.entered = { hidden in await entered(hidden: hidden) }
        DecoyJournal.shared.left = { await left() }
    }

    /// The decoy journal is showing; `hidden` are the profiles behind it.
    /// Every step can run again: a cold launch into the decoy runs them all.
    static func entered(hidden: [PiruProfile]) async {
        // Their reminders keep firing in the hidden form; their session
        // nudges, check-ins and stock alerts are held until the way back.
        let behind = Set(hidden.map(\.id))
        // A naming pass from the way back must not finish after the hiding one.
        namingPass?.cancel()
        await namingPass?.value
        namingPass = nil
        await DecoyNotifications.hide(profiles: behind)
        await MedAlarmManager.hideTitles(ofProfiles: behind)
        clearDerivedCaches()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The user's own journal is back.
    static func left() async {
        await DecoyNotifications.restore(hidesDetails: PrivacySettings.hidesDetails())
        nameOtherJournalsAlarms()
        clearDerivedCaches()
        WidgetCenter.shared.reloadAllTimelines()
        // A share that arrived while the decoy showed opens now.
        ShareInbox.shared.openHeld()
    }

    /// The user's own journals are back in view: set the reminders of the
    /// ones not on screen again, which puts their alarms back under their own
    /// titles. The journal on screen sets its own as it opens.
    private static func nameOtherJournalsAlarms() {
        namingPass = Task(name: "Name the other journals' alarms again") {
            await SubstanceStore.loaded()
            guard !Task.isCancelled, !DecoyJournal.shared.isShowing else { return }
            await AppLaunch.syncOtherProfilesReminders()
        }
    }

    private static var namingPass: Task<Void, Never>?

    /// Delete the derived caches on disk: the timeline strip, the journal
    /// rows, the body-levels trail and the Live Timeline widget's session.
    /// Each is keyed by profile, so the other journal's copy would miss and be
    /// rebuilt anyway; deleting it means the files hold nothing of the journal
    /// that just left the screen. The widget's file is written again at once
    /// from the journal now showing: the widget has no other source.
    static func clearDerivedCaches() {
        try? TimelineStripCache.clear()
        try? JournalDeriveCache.clear()
        try? BodyLevelsTrailCache.clear()
        TimelineWidgetCacheWriter.shared.rewrite()
    }
}
