import Foundation
import SwiftData

/// One person a session of the owner's is shared with: a linked profile, by the id the owner
/// paired with them (`PiruPerson.id`). Under a share of Only Sessions with them, their devices
/// receive every session whose audience names them, with its doses and notes, whether or not they
/// logged anything in it.
///
/// The owner's own record: it syncs between the owner's devices, so each computes the same set
/// of sessions a person reads, and never to a linked person's, whose share carries journal
/// records alone. One row per person per session, so two devices adding different people at once
/// both stand, and removing someone deletes their row.
///
/// SwiftData `@Model` shared across the main Piru app, the Home Screen widget and the Lock Screen
/// Live Activity extension, like every other model in `Shared/`. Opened with
/// `cloudKitDatabase: .none`, so the `.unique` `id` is fine.
@Model
final class SessionAudienceMember {
    @Attribute(.unique) var id: UUID

    /// The linked person's pairing id.
    var person: UUID

    /// The session they are added to. Deleting the session deletes the row.
    var session: Session?

    init(id: UUID = UUID(), person: UUID, session: Session? = nil) {
        self.id = id
        self.person = person
        self.session = session
    }
}

extension Session {
    /// The linked people this session is shared with (``SessionAudienceMember``).
    nonisolated var audiencePeople: Set<UUID> {
        Set((audience ?? []).filter { !$0.isDeleted }.map(\.person))
    }

    /// Shares the session with `person`. A person already in its audience stays as they are.
    func addToAudience(_ person: UUID) {
        guard !audiencePeople.contains(person), let context = modelContext else { return }
        context.insert(SessionAudienceMember(person: person, session: self))
    }

    /// Takes `person` out of the session's audience.
    func removeFromAudience(_ person: UUID) {
        guard let context = modelContext else { return }
        for member in audience ?? [] where member.person == person {
            context.delete(member)
        }
    }
}
