import CoreLocation
import Foundation
import Observation
import SwiftData

/// The Journal's "Is your current session with…?": during the owner's live session, someone whose journal
/// is shared with the owner logged a session around the same time and is not marked in it yet.
/// Yes marks them (``SessionAudience``); No keeps the question from coming back for that session.
@MainActor
enum TogetherQuestion {
    /// Who to ask about, and the session it is about.
    struct Ask: Equatable {
        let sessionID: UUID
        let person: PiruPerson
    }

    /// The first person to ask about for the live session in `context`, or `nil` when there is
    /// nobody: no live session, nobody sharing a journal with the owner logged around then, or
    /// everyone who did is marked, already in its shared experience, or was answered No.
    static func ask(in context: ModelContext, directory: ProfileDirectory = .shared) -> Ask? {
        guard isEnabled(), directory.showsSyncedOwnerJournal, !directory.activeProfile.isDecoy else { return nil }
        return ask(about: ActiveSessionManager.shared.liveSession(in: context), directory: directory, declined: declined())
    }

    /// The first person to ask about for `live`, the owner's live session.
    static func ask(
        about live: Session?, directory: ProfileDirectory, declined: Set<String>, defaults: UserDefaults = .standard,
    ) -> Ask? {
        guard isEnabled(defaults), directory.showsSyncedOwnerJournal, !directory.activeProfile.isDecoy, let live else { return nil }
        let marked = live.audiencePeople
        // Someone Always Together is put in the session by the sweep, or was taken out of it by hand.
        let together = AlwaysTogetherStore.shared
        for person in directory.people where directory.isLinkedMirror(person.id) && !marked.contains(person.id) && !together.contains(person.id) {
            guard !declined.contains(key(session: live.id, person: person.id)),
                  let theirs = SessionAudience.theirSession(person.id, around: live, directory: directory)
            else { continue }
            if let experience = live.sharedExperienceID, theirs.sharedExperienceID == experience { continue }
            if wereApart(live, theirs) { continue }
            return Ask(sessionID: live.id, person: person)
        }
        return nil
    }

    /// The farthest two logged places may be apart and still be one night together, in meters.
    nonisolated static let nearby: Double = 2000

    /// Whether the places logged in the two sessions say the people were apart: both logged a
    /// place, and no two of them are within ``nearby``. With no place on either side, the time
    /// alone decides.
    static func wereApart(_ session: Session, _ other: Session) -> Bool {
        wereApart(places(in: session), places(in: other))
    }

    /// Whether two sessions' logged places (``places(in:)``) say the people were apart.
    nonisolated static func wereApart(_ mine: [CLLocationCoordinate2D], _ theirs: [CLLocationCoordinate2D]) -> Bool {
        guard !mine.isEmpty, !theirs.isEmpty else { return false }
        return !mine.contains { place in theirs.contains { meters(from: place, to: $0) <= nearby } }
    }

    /// The session's logged places. An out-of-range coordinate, and 0,0, which an import writes
    /// for a missing place, are left out: either would read as far from everything. Reads the
    /// stored latitude and longitude, so a reader off the main actor can call it.
    nonisolated static func places(in session: Session) -> [CLLocationCoordinate2D] {
        (session.doses ?? []).compactMap { dose -> CLLocationCoordinate2D? in
            guard let latitude = dose.latitude, let longitude = dose.longitude else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }.filter { place in
            (-90 ... 90).contains(place.latitude) && (-180 ... 180).contains(place.longitude)
                && !(place.latitude == 0 && place.longitude == 0)
        }
    }

    /// The great-circle distance between two places, in meters (haversine). Android has the
    /// coordinate type and none of CoreLocation's distance.
    nonisolated static func meters(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let radius = 6_371_000.0
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1, dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * asin(min(1, sqrt(h)))
    }

    /// Whether the Journal asks at all: the Ask About Sessions Together switch in Settings › Profiles.
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The defaults key of ``isEnabled(_:)``.
    static let enabledKey = "togetherQuestionEnabled"

    /// Yes: marks the person in the session.
    static func accept(_ ask: Ask, in context: ModelContext, directory: ProfileDirectory = .shared) throws {
        let id = ask.sessionID
        var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let session = try context.fetch(descriptor).first else { return }
        try SessionAudience.add(ask.person.id, to: session, directory: directory)
    }

    /// The key an answer of No is kept under.
    nonisolated static func key(session: UUID, person: UUID) -> String {
        "\(session.uuidString)|\(person.uuidString)"
    }

    /// No: the question about this person and this session is not asked again on this device.
    static func decline(_ ask: Ask, defaults: UserDefaults = .standard) {
        decline(session: ask.sessionID, person: ask.person.id, defaults: defaults)
    }

    /// The question about `person` and `session` is not asked again on this device: answered No,
    /// or they were taken out of the session.
    static func decline(session: UUID, person: UUID, defaults: UserDefaults = .standard) {
        let declined = key(session: session, person: person)
        var keys = (defaults.stringArray(forKey: Keys.declined) ?? []).filter { $0 != declined }
        keys.append(declined)
        defaults.set(Array(keys.suffix(Keys.kept)), forKey: Keys.declined)
    }

    /// Answers of No about `old` hold for `new` too: the later half of a split session, which
    /// takes the live session's place and would otherwise be asked about afresh.
    static func carryAnswers(from old: UUID, to new: UUID, defaults: UserDefaults = .standard) {
        let prefix = "\(old.uuidString)|"
        for answer in declined(defaults: defaults) where answer.hasPrefix(prefix) {
            guard let person = UUID(uuidString: String(answer.dropFirst(prefix.count))) else { continue }
            decline(session: new, person: person, defaults: defaults)
        }
    }

    /// The answers of No this device keeps.
    static func declined(defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: Keys.declined) ?? [])
    }

    /// The question on screen, re-asked with the Journal's shared-session marks after every commit
    /// to any journal, and each minute, so a session that ends by the clock takes it away.
    @Observable
    @MainActor
    final class Current {
        static let shared = Current()
        private(set) var ask: Ask?

        func refresh(in context: ModelContext, directory: ProfileDirectory = .shared) {
            let next = TogetherQuestion.ask(in: context, directory: directory)
            if next != ask { ask = next }
        }

        /// Takes the question off screen once it is answered.
        func answered() {
            ask = nil
        }
    }

    private enum Keys {
        static let declined = "togetherQuestionDeclined"
        /// The newest answers kept; a session is long over before this many go by.
        static let kept = 64
    }
}
