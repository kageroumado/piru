import AppIntents
import Foundation

/// "Switch Journal": shows the decoy journal, for a Back Tap shortcut that
/// works from any app. Its name says nothing about a decoy, and it only ever
/// switches one way: the way back is the passcode at the lock screen. With no
/// decoy journal, with Back Tap off, or with App Lock off, it does nothing.
struct SwitchJournalIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Journal"
    static let description = IntentDescription(
        "Switches the journal Piru shows.",
        categoryName: "Journal",
    )
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await DecoyJournal.shared.shortcutRan()
        return .result()
    }
}
