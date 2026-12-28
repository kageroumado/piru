import CoreLocation
import Foundation
import Observation
import SwiftData

/// The people who are Always Together with the owner, and what this device did for each.
///
/// Always Together is the widest of the three ways to share with someone: the owner's whole
/// journal is shared with them, and every session of the owner's in which they logged around the
/// same time has them in it (``SessionAudience``), past sessions included, with no Add People and
/// no "Is your current session with…?". Their curve is on the owner's session graphs and their
/// avatar on the Journal's rows, with no profile switch.
///
/// The choice and the marks it made live in this device's defaults, like the times in
/// ``ShareLimitStore``; the marks themselves are audience rows and sync with the owner's journal.
/// Ending it takes out the marks this device made and leaves the ones added by hand.
@Observable
@MainActor
final class AlwaysTogetherStore {
    static let shared = AlwaysTogetherStore()

    /// What this device keeps about one person.
    nonisolated struct Person: Codable, Equatable, Sendable {
        /// Always Together is on for them.
        var isOn = true
        /// The sessions this device put them in.
        var marked: Set<UUID> = []
        /// The sessions they were taken out of, by hand, by a time, or on another device. The
        /// sweep never puts them back, and turning Always Together off and on again keeps them.
        var keptOut: Set<UUID> = []
    }

    private(set) var people: [UUID: Person]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        people = defaults[.alwaysTogether]
            .flatMap { try? JSONDecoder().decode([UUID: Person].self, from: $0) } ?? [:]
    }

    /// Whether `person` is Always Together.
    func contains(_ person: UUID) -> Bool {
        people[person]?.isOn == true
    }

    /// The people who are Always Together.
    var together: [UUID] {
        people.filter(\.value.isOn).map(\.key).sorted { $0.uuidString < $1.uuidString }
    }

    /// Makes `person` Always Together, keeping the sessions they were taken out of.
    func start(_ person: UUID) {
        guard !contains(person) else { return }
        people[person, default: Person()].isOn = true
        save()
    }

    /// Ends Always Together for `person`, once the sessions this device put them in are out of
    /// them. The sessions they were taken out of stay recorded.
    func stop(_ person: UUID) {
        guard var record = people[person] else { return }
        record.isOn = false
        record.marked = []
        people[person] = record.keptOut.isEmpty ? nil : record
        save()
    }

    /// Records that this device put `person` in `sessions`.
    func recordMarked(_ sessions: some Sequence<UUID>, for person: UUID) {
        guard contains(person) else { return }
        people[person]?.marked.formUnion(sessions)
        save()
    }

    /// `person` was taken out of `sessions`: the sweep never puts them back, whenever Always
    /// Together is on.
    func keepOut(sessions: some Sequence<UUID>, person: UUID) {
        var record = people[person] ?? Person(isOn: false)
        record.keptOut.formUnion(sessions)
        record.marked.subtract(record.keptOut)
        people[person] = record
        save()
    }

    func keepOut(session: UUID, person: UUID) {
        keepOut(sessions: [session], person: person)
    }

    /// Forgets `person`: they are no longer paired.
    func forget(_ person: UUID) {
        guard people.removeValue(forKey: person) != nil else { return }
        save()
    }

    /// Forgets everyone: the journal they were chosen in is gone (Delete Everything).
    func clear() {
        people = [:]
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(people) {
            defaults[.alwaysTogether] = data
        }
    }
}

/// Puts the people who are Always Together (``AlwaysTogetherStore``) in the owner's sessions, and
/// takes them out when it ends.
@MainActor
enum AlwaysTogether {
    /// What the last sweep read: it runs again only when a journal it reads or the store moved.
    private struct SweepKey: Equatable {
        let generations: [UUID: Int]
        let people: [UUID: AlwaysTogetherStore.Person]
        let declined: Set<String>
    }

    private static var lastSweep: SweepKey?

    /// Makes `person` Always Together and fills in the owner's sessions with them in the
    /// background.
    static func start(_ person: UUID, directory: ProfileDirectory = .shared, store: AlwaysTogetherStore = .shared) {
        store.start(person)
        Task(name: "Fill in sessions together") { await sweep(directory: directory, store: store) }
    }

    /// Marks each person who is Always Together and shares their journal with the owner in every
    /// session of the owner's they logged a session around
    /// (``sessions(toMark:mine:theirs:marked:keptOut:declined:reach:apart:)``). Someone the
    /// owner's journal is no longer shared with in full, as another of the owner's devices may
    /// have chosen, stops being Always Together.
    ///
    /// Reads off the main actor and writes the marks in one save, re-checking each against the
    /// store, so a choice made while it reads stands. Returns at once when nothing it reads has
    /// moved since the last sweep. Runs only while the owner's synced journal is on screen, where
    /// the marks are kept.
    ///
    /// `scopes` reads what each person sees of the owner's journal, or `nil` while sync cannot
    /// say, when the sweep waits for the next time.
    static func sweep(
        directory: ProfileDirectory = .shared,
        store: AlwaysTogetherStore = .shared,
        scopes: ([UUID]) async -> [UUID: SyncShareScope]? = liveScopes,
    ) async {
        guard directory.showsSyncedOwnerJournal, !directory.activeProfile.isDecoy, !directory.showsDemo,
              !store.together.isEmpty else { return }
        guard let sees = await scopes(store.together) else { return }
        for person in store.together where sees[person] != .everything {
            stop(person, directory: directory, store: store)
        }
        let owner = directory.activeProfileID
        let people = store.together.filter { person in
            directory.isLinkedMirror(person) && SessionAudience.canHold(person, directory: directory)
        }
        guard !people.isEmpty else { return }
        let declined = TogetherQuestion.declined()
        let generations = Dictionary(uniqueKeysWithValues: ([owner] + people).map { ($0, DoseLogService.storeGeneration(for: $0)) })
        let key = SweepKey(generations: generations, people: store.people, declined: declined)
        guard key != lastSweep else { return }

        let inputs = people.compactMap { person in
            directory.container(for: person, writable: false).map { container in
                SweepInput.Person(
                    id: person, container: container,
                    marked: store.people[person]?.marked ?? [], keptOut: store.people[person]?.keptOut ?? [],
                )
            }
        }
        let found = await read(SweepInput(owner: directory.activeContainer, people: inputs, declined: declined, reach: SharedExperienceLinker.reach))
        // A switch while reading leaves the marks for a journal that is no longer on screen.
        guard directory.activeProfileID == owner, directory.showsSyncedOwnerJournal, !directory.showsDemo else { return }
        for (person, sessions) in found.takenOutElsewhere {
            store.keepOut(sessions: sessions, person: person)
        }
        guard !found.additions.isEmpty else {
            lastSweep = found.takenOutElsewhere.isEmpty ? key : nil
            return
        }
        // The marks move the owner's generation, so the next sweep reads once more and finds them.
        lastSweep = nil
        apply(found.additions, in: directory.activeContainer.mainContext, store: store, directory: directory)
    }

    /// What `people` see of the owner's journal now, from sync's saved records; `nil` before sync
    /// has started this launch.
    static func liveScopes(_ people: [UUID]) async -> [UUID: SyncShareScope]? {
        guard let status = try? await SyncCoordinator.shared.linkedStatus() else { return nil }
        return Dictionary(uniqueKeysWithValues: people.compactMap { person in status.sees(person).map { (person, $0) } })
    }

    /// What a sweep reads, as values the reader off the main actor takes.
    nonisolated struct SweepInput: Sendable {
        nonisolated struct Person: Sendable {
            let id: UUID
            let container: ModelContainer
            let marked: Set<UUID>
            let keptOut: Set<UUID>
        }

        let owner: ModelContainer
        let people: [Person]
        let declined: Set<String>
        let reach: ExperienceReach
    }

    /// What a sweep found: the people to put in each session, and the sessions this device put
    /// someone in that they are no longer in, taken out on another of the owner's devices.
    nonisolated struct SweepResult: Sendable {
        var additions: [UUID: [UUID]] = [:]
        var takenOutElsewhere: [UUID: [UUID]] = [:]
    }

    /// Reads the owner's sessions and each person's, and matches them. A session's doses are read
    /// only for a pair matched by time, to weigh their places.
    @DatabaseActor
    private static func read(_ input: SweepInput) -> SweepResult {
        let context = ModelContext(input.owner)
        let mine = sessionsWithDoses(in: context)
        let byID = Dictionary(mine.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var audience: [UUID: Set<UUID>] = [:]
        for member in (try? context.fetch(FetchDescriptor<SessionAudienceMember>())) ?? [] {
            if let session = member.session?.id { audience[session, default: []].insert(member.person) }
        }
        let mySpans = mine.map { SessionSpan(id: $0.id, window: ExperienceReach.window(of: $0), people: audience[$0.id] ?? []) }

        var result = SweepResult()
        for person in input.people {
            let theirs = sessionsWithDoses(in: ModelContext(person.container))
            let theirByID = Dictionary(theirs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let found = sessions(
                toMark: person.id, mine: mySpans,
                theirs: theirs.map { SessionSpan(id: $0.id, window: ExperienceReach.window(of: $0), people: []) },
                marked: person.marked, keptOut: person.keptOut, declined: input.declined, reach: input.reach,
            ) { mine, theirs in
                guard let a = byID[mine.id], let b = theirByID[theirs.id] else { return false }
                return TogetherQuestion.wereApart(TogetherQuestion.places(in: a), TogetherQuestion.places(in: b))
            }
            for session in found.mark {
                result.additions[session, default: []].append(person.id)
            }
            if !found.takenOutElsewhere.isEmpty {
                result.takenOutElsewhere[person.id] = found.takenOutElsewhere
            }
        }
        return result
    }

    /// A journal's sessions with a dose, read by their stored dose bounds.
    @DatabaseActor
    private static func sessionsWithDoses(in context: ModelContext) -> [Session] {
        (try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { $0.lastDoseDate != nil }))) ?? []
    }

    /// The owner's sessions to put `person` in: each that does not have them yet, that they were
    /// never taken out of or answered No about, where they logged a session within the same reach
    /// the Journal's question uses (``ExperienceReach/closest(to:in:)``) and `apart` does not say
    /// the two were apart. Also the sessions in `marked` that no longer have them: taken out on
    /// another of the owner's devices.
    ///
    /// Their sessions are searched by start, from a horizon before each of the owner's, so a long
    /// journal costs a sort and a few comparisons per session.
    nonisolated static func sessions(
        toMark person: UUID,
        mine: [SessionSpan],
        theirs: [SessionSpan],
        marked: Set<UUID>,
        keptOut: Set<UUID>,
        declined: Set<String>,
        reach: ExperienceReach,
        apart: (_ mine: SessionSpan, _ theirs: SessionSpan) -> Bool,
    ) -> (mark: [UUID], takenOutElsewhere: [UUID]) {
        let sorted = theirs.sorted { $0.window.start < $1.window.start }
        var mark: [UUID] = []
        var takenOut: [UUID] = []
        for span in mine where !span.people.contains(person) {
            if marked.contains(span.id) {
                takenOut.append(span.id)
                continue
            }
            guard !keptOut.contains(span.id), !declined.contains(TogetherQuestion.key(session: span.id, person: person)),
                  let match = closest(to: span.window, in: sorted, reach: reach), !apart(span, match)
            else { continue }
            mark.append(span.id)
        }
        return (mark, takenOut)
    }

    /// ``ExperienceReach/closest(to:in:)`` over spans sorted by start: only those starting from
    /// the tolerance and a horizon before `window` to the tolerance after it can reach it.
    private nonisolated static func closest(to window: DateInterval, in sorted: [SessionSpan], reach: ExperienceReach) -> SessionSpan? {
        let earliest = window.start.addingTimeInterval(-reach.tolerance - reach.horizon)
        let latest = window.end.addingTimeInterval(reach.tolerance)
        var low = 0, high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle].window.start < earliest { low = middle + 1 } else { high = middle }
        }
        var candidates: [SessionSpan] = []
        while low < sorted.count, sorted[low].window.start <= latest {
            candidates.append(sorted[low])
            low += 1
        }
        return reach.closest(to: window, in: candidates.map(\.window)).map { candidates[$0] }
    }

    /// Marks each session's people in it and saves once. Each mark is checked against the store
    /// as it stands now: someone whose Always Together ended, or who was taken out of the session,
    /// while the sweep read is left out.
    private static func apply(
        _ additions: [UUID: [UUID]], in context: ModelContext, store: AlwaysTogetherStore, directory: ProfileDirectory,
    ) {
        let ids = Array(additions.keys)
        guard let sessions = try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { ids.contains($0.id) })) else { return }
        let declined = TogetherQuestion.declined()
        var marked: [UUID: [UUID]] = [:]
        for session in sessions {
            for person in additions[session.id] ?? [] {
                guard store.contains(person), store.people[person]?.keptOut.contains(session.id) != true,
                      !declined.contains(TogetherQuestion.key(session: session.id, person: person)),
                      !session.audiencePeople.contains(person)
                else { continue }
                SessionAudience.mark(person, in: session, directory: directory)
                if session.audiencePeople.contains(person) { marked[person, default: []].append(session.id) }
            }
        }
        guard !marked.isEmpty, context.saveOrLog("always together marks") else { return }
        for (person, sessions) in marked {
            store.recordMarked(sessions, for: person)
        }
        SharedExperienceStore.shared.invalidate()
        DoseLogService.shared.changed(in: directory.owner.id)
    }

    /// Ends Always Together for `person`: they leave the sessions this device put them in and stay
    /// in the ones added by hand. Their journal share is left as it is. Works on the owner's store
    /// whichever of the owner's or a linked profile is on screen, since a share that ends by its
    /// time can end under either; it stays on when the store cannot be written, for the next try.
    static func stop(_ person: UUID, directory: ProfileDirectory = .shared, store: AlwaysTogetherStore = .shared) {
        guard let record = store.people[person], record.isOn else { return }
        if !record.marked.isEmpty {
            let owner = directory.owner.id
            guard let context = directory.syncContainer?.mainContext else { return }
            let ids = Array(record.marked)
            guard let sessions = try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { ids.contains($0.id) })) else { return }
            for session in sessions where session.audiencePeople.contains(person) {
                SessionAudience.takeOut(person, from: session, directory: directory)
            }
            guard ProfileScope.$pinned.withValue(owner, operation: { context.saveOrLog("always together stop") }) else { return }
            SharedExperienceStore.shared.invalidate()
            DoseLogService.shared.changed(in: owner)
        }
        store.stop(person)
    }
}

/// One session as the Always Together sweep weighs it: its time and the people marked in it.
nonisolated struct SessionSpan: Sendable {
    let id: UUID
    let window: DateInterval
    let people: Set<UUID>
}
