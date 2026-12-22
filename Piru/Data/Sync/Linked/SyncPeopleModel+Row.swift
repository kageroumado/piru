import Foundation

/// What a person's row in Profiles and Sharing draws of what is shared between the owner and them:
/// one value per person, so a row redraws only when its own person's state moves.
nonisolated struct PersonShareState: Equatable, Sendable {
    /// What they see of the owner's journal, counting an invite they have not received yet.
    let sees: SyncShareScope?
    /// They see everything and are Always Together (``AlwaysTogetherStore``).
    let isTogether: Bool
    /// Shared with them, and they have not opened Piru since.
    let isWaiting: Bool
    /// They share their journal with the owner.
    let sharesWithOwner: Bool
    /// A share, a stop or a leave is under way for them.
    let isWorking: Bool
    /// Why the last one failed for them.
    let failure: SyncPeopleModel.Failure?
}

extension SyncPeopleModel {
    /// What `person`'s row draws.
    func row(for person: UUID) -> PersonShareState {
        PersonShareState(
            sees: sees(person),
            isTogether: sees(person) == .everything && AlwaysTogetherStore.shared.contains(person),
            isWaiting: isWaiting(on: person),
            sharesWithOwner: sharesWithOwner(person),
            isWorking: working.contains(person),
            failure: failures[person],
        )
    }
}
