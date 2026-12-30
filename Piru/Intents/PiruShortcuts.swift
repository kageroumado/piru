import AppIntents

/// The App Shortcuts the Shortcuts app and Siri offer without setup. Each
/// takes its parameters when invoked by voice ("Log a dose in Piru" asks for
/// the substance), and every parameter is available from the Shortcuts
/// editor.
nonisolated struct PiruShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogDoseIntent(),
            phrases: [
                "Log a dose in \(.applicationName)",
                "Log a dose with \(.applicationName)",
            ],
            shortTitle: "Log Dose",
            systemImageName: "pills",
        )
        AppShortcut(
            intent: StartDoseLogIntent(),
            phrases: [
                "Start a dose log in \(.applicationName)",
                "Start a dose log with \(.applicationName)",
            ],
            shortTitle: "Start Dose Log",
            systemImageName: "square.and.pencil",
        )
        AppShortcut(
            intent: AddSessionNoteIntent(kind: .note),
            phrases: [
                "Add a note in \(.applicationName)",
                "Add a session note in \(.applicationName)",
            ],
            shortTitle: "Add Note",
            systemImageName: "note.text.badge.plus",
        )
        AppShortcut(
            intent: AddSessionNoteIntent(kind: .summary),
            phrases: [
                "Add a summary in \(.applicationName)",
                "Add a session summary in \(.applicationName)",
            ],
            shortTitle: "Add Summary",
            systemImageName: "doc.text",
        )
        AppShortcut(
            intent: RestockInventoryIntent(),
            phrases: [
                "Restock inventory in \(.applicationName)",
                "Restock in \(.applicationName)",
            ],
            shortTitle: "Restock Inventory",
            systemImageName: "shippingbox",
        )
        AppShortcut(
            intent: RestockAllInventoryIntent(),
            phrases: [
                "Restock everything in \(.applicationName)",
                "Restock all inventory in \(.applicationName)",
            ],
            shortTitle: "Restock All",
            systemImageName: "shippingbox.fill",
        )
        AppShortcut(
            intent: OpenScreenIntent(),
            phrases: [
                "Open \(\.$screen) in \(.applicationName)",
                "Show \(\.$screen) in \(.applicationName)",
                "Open a screen in \(.applicationName)",
            ],
            shortTitle: "Open Screen",
            systemImageName: "rectangle.portrait.on.rectangle.portrait",
        )
        AppShortcut(
            intent: BackUpPiruIntent(),
            phrases: [
                "Back up \(.applicationName)",
                "Make a backup in \(.applicationName)",
            ],
            shortTitle: "Back Up Piru",
            systemImageName: "lock.doc",
        )
        // The last two of the system's ten App Shortcut slots. The other read
        // actions are in the Shortcuts editor without phrases.
        AppShortcut(
            intent: GetAgentContextIntent(),
            phrases: [
                "Get my \(.applicationName) brief",
                "Get a \(.applicationName) brief",
            ],
            shortTitle: "Get Piru Brief",
            systemImageName: "doc.text.magnifyingglass",
        )
        AppShortcut(
            intent: GetActiveStateIntent(),
            phrases: [
                "What is active in \(.applicationName)",
                "Get active state in \(.applicationName)",
            ],
            shortTitle: "Get Active State",
            systemImageName: "waveform.path.ecg",
        )
    }
}
