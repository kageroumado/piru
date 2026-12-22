import SwiftUI

/// What the person wrote about the session as a whole, in a card of its own at
/// the top of the screen. It has no time: it is about all of it, so it stays
/// out of the timestamped list below. Tap opens the editor; swipe deletes.
struct SessionSummaryCard: View {
    /// Read only by the delete actions, never in `body`.
    let note: SessionNote
    let noteID: UUID
    let text: String
    let sessionID: UUID

    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory

    private var editable: Bool {
        directory.canEditShown(noteID)
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Summary")
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.secondaryLabel)
                ExpandableNoteText(text: text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture {
                if editable { edit() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Edits the note"))
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if editable { deleteButton }
            }
            .contextMenu {
                if editable {
                    Button(action: edit) {
                        Label("Edit Summary", systemImage: "pencil")
                    }
                    Divider()
                    deleteButton
                }
            }
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            withAnimation { SessionNoteService.delete(note) }
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func edit() {
        navigator.present(.sessionNoteEditor(sessionID: sessionID, noteID: noteID))
    }
}
