import Foundation
import SwiftData

/// The linked people the owner was with in a session of theirs (``SessionAudienceMember``): what
/// Add People and the Journal's "Is your current session with…?" question change for a linked profile,
/// what the For chip sets when it logs for one during the owner's live session, and what Always
/// Together (``AlwaysTogether``) sets for someone on its own.
///
/// Marking someone puts the session in a shared experience of the owner's
/// (``Session/sharedExperienceID``), and their session from that time, in the journal they share
/// with the owner, shows on its graph and its Journal row: matched by time, since each person marks
/// only their own sessions. Under a share of Only Sessions with someone, the sessions they are
/// marked in are the ones their devices receive. Marking someone shares no journal with them by
/// itself: that is chosen on their page in Sharing.
///
/// Never give the session the id their session carries: ``SyncEngine/sharedSessionRecords(for:includeDeleted:)``
/// sends a session to anyone whose own journal carries its id, so an adopted id would reach
/// whoever else adopted it, people the owner never chose.
@MainActor
enum SessionAudience {
    /// The linked profiles Add People offers beside the local ones: the paired people, while the
    /// owner's synced journal is on screen. A local profile's journal and the decoy's reach nobody.
    static func linkedPeople(directory: ProfileDirectory = .shared) -> [PiruPerson] {
        directory.showsSyncedOwnerJournal ? directory.people : []
    }

    /// Whether the session menu offers Add People: another local profile, or a linked person.
    static func offersAddPeople(directory: ProfileDirectory = .shared) -> Bool {
        directory.hasMultipleProfiles || !linkedPeople(directory: directory).isEmpty
    }

    /// Whether `person` can be marked in a session on screen: a paired person, with the owner's own
    /// journal showing, where the mark is synced and read.
    static func canHold(_ person: UUID, directory: ProfileDirectory = .shared) -> Bool {
        let active = directory.activeProfile
        return active.isOwner && !active.isDecoy && directory.person(id: person) != nil
    }

    /// Marks `person` as with the owner in `session` and saves. Nothing changes for someone
    /// ``canHold(_:directory:)`` refuses.
    static func add(_ person: UUID, to session: Session, directory: ProfileDirectory = .shared) throws {
        guard canHold(person, directory: directory), !session.audiencePeople.contains(person) else { return }
        mark(person, in: session, directory: directory)
        try save(session, directory: directory)
    }

    /// Marks `person` in `session` without saving, for a caller that saves the store itself.
    static func mark(_ person: UUID, in session: Session, directory: ProfileDirectory = .shared) {
        guard canHold(person, directory: directory) else { return }
        session.addToAudience(person)
        if session.sharedExperienceID == nil {
            session.sharedExperienceID = UUID()
        }
    }

    /// Gives each session with someone marked in it a shared experience when it has none, which
    /// is what its graph and Journal row find the other person's session by. Reads only the
    /// audience rows, a handful, so it is cheap at every launch.
    static func giveMarkedSessionsExperiences(in context: ModelContext) {
        guard let members = try? context.fetch(FetchDescriptor<SessionAudienceMember>()) else { return }
        let bare = Set(members.compactMap(\.session).filter { $0.sharedExperienceID == nil })
        guard !bare.isEmpty else { return }
        for session in bare {
            session.sharedExperienceID = UUID()
        }
        context.saveOrLog("session audience")
    }

    /// Takes `person` out of `session` and saves. The session leaves its shared experience when
    /// nobody else is in it, and the Journal stops asking whether it is with them.
    /// Someone Always Together (``AlwaysTogetherStore``) stays out of the session after.
    static func remove(_ person: UUID, from session: Session, directory: ProfileDirectory = .shared) throws {
        guard session.audiencePeople.contains(person) else { return }
        takeOut(person, from: session, directory: directory)
        TogetherQuestion.decline(session: session.id, person: person)
        AlwaysTogetherStore.shared.keepOut(session: session.id, person: person)
        try save(session, directory: directory)
    }

    /// Takes `person` out of `session` without saving, and the session out of its shared
    /// experience when nobody else is in it. Records no answer: ending Always Together takes
    /// people out this way, and the Journal may still ask about them later.
    static func takeOut(_ person: UUID, from session: Session, directory: ProfileDirectory = .shared) {
        session.removeFromAudience(person)
        if let experience = session.sharedExperienceID {
            leave(experience, person: person, directory: directory)
        }
        if let experience = session.sharedExperienceID, session.audiencePeople.isEmpty, !directory.everyone.contains(where: {
            $0.id != directory.owner.id && SharedExperienceLinker.isLinked($0.id, to: experience, directory: directory)
        }) {
            session.sharedExperienceID = nil
        }
    }

    /// `person`'s session from the time of `session`, in the journal they share with the owner.
    static func theirSession(_ person: UUID, around session: Session, directory: ProfileDirectory = .shared) -> Session? {
        guard let container = directory.container(for: person, writable: false) else { return nil }
        return SharedExperienceLinker.overlappingSession(SharedExperienceLinker.window(of: session), in: container.mainContext)
    }

    /// Takes the owner's `experience` out of `person`'s sessions, where the For chip wrote it when
    /// it logged for them. While their journal carries it, the session keeps reaching their devices.
    /// Each session gets an id of its own rather than none: they may have marked people in it
    /// themselves, and their audience is invisible from this device.
    private static func leave(_ experience: UUID, person: UUID, directory: ProfileDirectory) {
        guard directory.person(id: person) != nil,
              let context = directory.container(for: person, writable: true)?.mainContext else { return }
        let carrying = FetchDescriptor<Session>(predicate: #Predicate { $0.sharedExperienceID == experience })
        guard let sessions = try? context.fetch(carrying), !sessions.isEmpty else { return }
        for theirs in sessions {
            theirs.sharedExperienceID = UUID()
        }
        context.saveOrLog("leave session")
        DoseLogService.shared.changed(in: person)
    }

    /// Commits the change; the store's save is what sync captures it from, and the generation
    /// moving is what the shared graph and the Journal's marks re-read on.
    static func save(_ session: Session, directory: ProfileDirectory = .shared) throws {
        try session.modelContext?.save()
        SharedExperienceStore.shared.invalidate()
        DoseLogService.shared.changed(in: directory.owner.id)
    }
}
