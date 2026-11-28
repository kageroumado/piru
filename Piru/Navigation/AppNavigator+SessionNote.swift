import SwiftData

extension AppNavigator {
    /// Opens the note sheet on the most recent session: a new note, or with
    /// `summary` that session's summary (the one it has, else a new one). The
    /// dock's Add Note and Add Summary slots and the Add Session Note shortcut
    /// all land here. Returns `false` when there is no session to write on.
    @discardableResult
    func presentNoteEditorOnLatestSession(summary: Bool, in context: ModelContext) -> Bool {
        var descriptor = FetchDescriptor<Session>(sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let session = try? context.fetch(descriptor).first else { return false }
        if summary {
            let note = SessionNoteService.ensureSummaryNote(for: session)
            present(.sessionNoteEditor(sessionID: session.id, noteID: note?.id, summary: note == nil))
        } else {
            present(.sessionNoteEditor(sessionID: session.id))
        }
        return true
    }
}
