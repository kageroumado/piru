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
    static func entered(hidden _: [PiruProfile]) async {
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The user's own journal is back.
    static func left() async {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
