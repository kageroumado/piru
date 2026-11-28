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
        await DecoyNotifications.hide(profiles: Set(hidden.map(\.id)))
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The user's own journal is back.
    static func left() async {
        await DecoyNotifications.restore(hidesDetails: PrivacySettings.hidesDetails())
        WidgetCenter.shared.reloadAllTimelines()
    }
}
