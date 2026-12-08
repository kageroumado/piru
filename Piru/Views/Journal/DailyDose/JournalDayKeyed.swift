import SwiftUI

extension View {
    /// Rebuilds this view, its state and its query windows included, when the
    /// journal day turns over (Settings ▸ Journal ▸ Day Starts At). A card that
    /// lists "today's" meds otherwise keeps yesterday's list in an app left
    /// open, or suspended, across the boundary.
    func rebuildsEachJournalDay() -> some View {
        modifier(JournalDayKeyed())
    }
}

private struct JournalDayKeyed: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var day = Calendar.current.journalDay(for: .now)

    func body(content: Content) -> some View {
        content
            .id(day)
            .task(id: day) {
                while !Task.isCancelled {
                    let calendar = Calendar.current
                    let next = calendar.journalDayStart(of: calendar.journalDay(after: day))
                    try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)))
                    if refresh() { return }
                }
            }
            .onChange(of: scenePhase) {
                if scenePhase == .active { _ = refresh() }
            }
    }

    /// Moves to the current journal day; true when it changed.
    private func refresh() -> Bool {
        let current = Calendar.current.journalDay(for: .now)
        guard current != day else { return false }
        day = current
        return true
    }
}
