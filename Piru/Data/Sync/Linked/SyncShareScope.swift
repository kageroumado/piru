import Foundation

/// What a linked person reads of a journal shared with them.
nonisolated enum SyncShareScope: String, Codable, Hashable, Sendable {
    /// Every dose, session and note.
    case everything
    /// Only the sessions marked shared (``Session/sharedExperienceID`` set), with their doses
    /// and notes.
    case sessions

    /// The narrower of two scopes.
    func narrowed(by other: Self) -> Self {
        self == .sessions || other == .sessions ? .sessions : .everything
    }
}
