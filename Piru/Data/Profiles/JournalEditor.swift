import Foundation

/// Which rows of a journal this device may change: the one rule every edit and delete surface,
/// and the services under them, ask.
///
/// A journal of this device's is the device's to change throughout. A linked journal (a paired
/// person's, mirrored here, whether on screen as a linked profile or picked with the For chip)
/// holds the sharer's rows and the ones the owner logged into it; only the owner's own can change
/// here, since the sharer's devices refuse any other write and it would stay on this device alone
/// (``SyncAuthorship``). A linked journal whose owner id is not known lets nothing change.
nonisolated enum JournalEditor: Hashable, Sendable {
    /// A journal of this device's.
    case everything
    /// A linked journal: rows bound to this person, the owner's id in it.
    case authoredBy(UUID)
    /// A linked journal whose owner id cannot be read.
    case nothing

    /// The editor of `profileID`'s journal, by default the one the running code works in
    /// (``ProfileScope/currentID``).
    static func of(_ profileID: UUID = ProfileScope.currentID) -> JournalEditor {
        if let reader = SyncLinkedSharers.me(for: profileID) { return .authoredBy(reader) }
        return ProfileScope.linkedProfile?.id == profileID ? .nothing : .everything
    }

    /// Whether the row with `id` may be edited or deleted.
    func canEdit(_ id: UUID) -> Bool {
        switch self {
        case .everything: true
        case let .authoredBy(reader): SyncAuthorship.isBound(id, to: reader)
        case .nothing: false
        }
    }

    /// Whether every row of `ids` may change: what a merge, split or move of them needs.
    func canEditAll(_ ids: some Sequence<UUID>) -> Bool {
        ids.allSatisfy(canEdit)
    }

    /// Whether the journal is linked: some of its rows may be someone else's.
    var isLinked: Bool {
        self != .everything
    }

    /// The id of a row this device adds to the journal: bound to the owner in a linked journal
    /// (``SyncAuthorship``), so the row stays the owner's to change and the sharer's devices take
    /// it; a plain one in a journal of this device's.
    func newID() -> UUID {
        if case let .authoredBy(reader) = self { return SyncAuthorship.id(for: reader) }
        return UUID()
    }
}

extension ProfileDirectory {
    /// Whether the row with `id`, in the journal on screen, may be edited or deleted here. What a
    /// view's body asks (``shownJournalEditor``); services ask ``JournalEditor/of(_:)``, which
    /// follows the journal their task works in.
    func canEditShown(_ id: UUID) -> Bool {
        shownJournalEditor.canEdit(id)
    }

    /// Whether `session`, in the journal on screen, and every dose and note in it may change: what
    /// a split or a merge needs. A journal of this device's answers without reading the session.
    func canEditShownThroughout(_ session: Session) -> Bool {
        let editor = shownJournalEditor
        guard editor.isLinked else { return true }
        return editor.canEdit(session.id) && editor.canEditAll((session.doses ?? []).map(\.id))
            && editor.canEditAll((session.notes ?? []).map(\.id))
    }
}

extension DoseEntry {
    /// Whether this device may edit or delete the dose (``JournalEditor``).
    var isEditableHere: Bool {
        JournalEditor.of().canEdit(id)
    }
}

extension Session {
    /// Whether this device may edit or delete the session itself: its title, summary, check-ins,
    /// people, and what joins or leaves it (``JournalEditor``).
    var isEditableHere: Bool {
        JournalEditor.of().canEdit(id)
    }

    /// Whether the session and every dose and note in it may change: what a split or a merge,
    /// which move them to another session, needs.
    var isEditableThroughout: Bool {
        let editor = JournalEditor.of()
        return editor.canEdit(id) && editor.canEditAll((doses ?? []).map(\.id)) && editor.canEditAll((notes ?? []).map(\.id))
    }
}

extension SessionNote {
    /// Whether this device may edit or delete the note (``JournalEditor``).
    var isEditableHere: Bool {
        JournalEditor.of().canEdit(id)
    }
}
