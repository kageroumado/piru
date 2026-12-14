import Foundation
import SwiftData

/// The linked people a session of the owner's is shared with (``SessionAudienceMember``): what
/// Add People changes for a linked profile, and what the For chip sets when it logs for one during
/// the owner's live session. Under a share of Only Sessions with someone, these are the sessions
/// their devices receive. Adding someone shares no journal with them by itself: that is chosen on
/// their page in Sharing.
@MainActor
enum SessionAudience {
    /// The linked profiles Add People offers beside the local ones: the paired people, while the
    /// owner's synced journal is on screen. A local profile's journal and the decoy's reach nobody.
    static func linkedPeople(directory: ProfileDirectory = .shared) -> [PiruPerson] {
        directory.showsSyncedOwnerJournal ? directory.people : []
    }

    /// Whether the session menu offers Add People: another local profile, or a linked person who
    /// does not already read the whole journal. Someone `sees` names as reading everything gets
    /// every session already, so adding them would change nothing.
    static func offersAddPeople(
        directory: ProfileDirectory = .shared,
        sees: (UUID) -> SyncShareScope? = { SyncPeopleModel.shared.sees($0) },
    ) -> Bool {
        directory.hasMultipleProfiles || linkedPeople(directory: directory).contains { sees($0.id) != .everything }
    }

    /// Whether `person` can be in the audience of a session on screen: a paired person, with the
    /// owner's own journal showing, where the audience is synced and read.
    static func canHold(_ person: UUID, directory: ProfileDirectory = .shared) -> Bool {
        let active = directory.activeProfile
        return active.isOwner && !active.isDecoy && directory.person(id: person) != nil
    }

    /// Shares `session` with `person` and saves. Nothing changes for someone ``canHold(_:directory:)``
    /// refuses.
    static func add(_ person: UUID, to session: Session, directory: ProfileDirectory = .shared) throws {
        guard canHold(person, directory: directory), !session.audiencePeople.contains(person) else { return }
        session.addToAudience(person)
        try save(session)
    }

    /// Takes `person` out of the audience of `session` and saves.
    static func remove(_ person: UUID, from session: Session) throws {
        guard session.audiencePeople.contains(person) else { return }
        session.removeFromAudience(person)
        try save(session)
    }

    /// Commits the audience change; the store's save is what sync captures it from.
    private static func save(_ session: Session) throws {
        try session.modelContext?.save()
    }
}
