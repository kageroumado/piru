import SwiftData

extension AppNavigator {
    /// Opens the note sheet on the current session (``ActiveSessionManager/currentSession(in:)``): a new note, or with
    /// `summary` that session's summary (the one it has, else a new one). The
    /// dock's Add Note and Add Summary slots and the Add Session Note shortcut
    /// all land here. Returns `false` when there is no session to write on, or the current one is
    /// not this device's to change (a sharer's, in a linked profile: ``JournalEditor``).
    @discardableResult
    func presentNoteEditorOnCurrentSession(summary: Bool, in context: ModelContext) -> Bool {
        guard let session = ActiveSessionManager.shared.currentSession(in: context), session.isEditableHere else {
            return false
        }
        if summary {
            let note = SessionNoteService.ensureSummaryNote(for: session)
            present(.sessionNoteEditor(sessionID: session.id, noteID: note?.id, summary: note == nil))
        } else {
            present(.sessionNoteEditor(sessionID: session.id))
        }
        return true
    }
}
