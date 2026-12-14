import Foundation
import Testing
@testable import Piru

/// Synchronize For: a share with an end time is ended by the sharer's own
/// device once the time passes, and keeps its time until that worked.
@Suite("Share time limits")
@MainActor
struct ShareLimitTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func scratchDefaults() -> UserDefaults {
        UserDefaults(suiteName: "ShareLimitTests.\(UUID().uuidString)")!
    }

    @Test
    func `Until Turned Off has no end, and every other choice ends that long after it was made`() {
        #expect(ShareDuration.untilOff.end(from: now) == nil)
        #expect(ShareDuration.sixHours.end(from: now) == now.addingTimeInterval(6 * 3_600))
        #expect(ShareDuration.oneWeek.end(from: now) == now.addingTimeInterval(7 * 86_400))
        let ends = ShareDuration.allCases.compactMap { $0.end(from: now) }
        #expect(ends == ends.sorted())
        #expect(ends.count == ShareDuration.allCases.count - 1)
    }

    @Test
    func `The times survive a relaunch`() {
        let defaults = scratchDefaults()
        let person = UUID()
        let session = UUID()
        let store = ShareLimitStore(defaults: defaults)
        store.setJournalEnd(now.addingTimeInterval(60), for: person)
        store.setSessionEnd(now.addingTimeInterval(120), session: session, person: person)

        let reopened = ShareLimitStore(defaults: defaults)
        #expect(reopened.journalEnd(for: person) == now.addingTimeInterval(60))
        #expect(reopened.sessionEnd(session: session, person: person) == now.addingTimeInterval(120))
        #expect(reopened.next == now.addingTimeInterval(60))
    }

    @Test
    func `Choosing Until Turned Off clears the time`() {
        let store = ShareLimitStore(defaults: scratchDefaults())
        let person = UUID()
        let session = UUID()
        store.setJournalEnd(now, for: person)
        store.setSessionEnd(now, session: session, person: person)
        store.setJournalEnd(nil, for: person)
        store.setSessionEnd(nil, session: session, person: person)
        #expect(store.journalEnd(for: person) == nil)
        #expect(store.sessionEnd(session: session, person: person) == nil)
        #expect(store.next == nil)
    }

    @Test
    func `Delete Everything forgets every time`() {
        let defaults = scratchDefaults()
        let store = ShareLimitStore(defaults: defaults)
        store.setJournalEnd(now, for: UUID())
        store.setSessionEnd(now, session: UUID(), person: UUID())
        store.clear()
        #expect(store.next == nil)
        #expect(ShareLimitStore(defaults: defaults).next == nil)
    }

    @Test
    func `A new time for the same person in the same session replaces the old one`() {
        let store = ShareLimitStore(defaults: scratchDefaults())
        let person = UUID()
        let session = UUID()
        store.setSessionEnd(now, session: session, person: person)
        store.setSessionEnd(now.addingTimeInterval(3_600), session: session, person: person)
        #expect(store.limits.sessions.count == 1)
        #expect(store.sessionEnd(session: session, person: person) == now.addingTimeInterval(3_600))
    }

    @Test
    func `Only what has run out is due`() {
        let store = ShareLimitStore(defaults: scratchDefaults())
        let early = UUID()
        let late = UUID()
        let session = UUID()
        store.setJournalEnd(now.addingTimeInterval(-1), for: early)
        store.setJournalEnd(now.addingTimeInterval(3_600), for: late)
        store.setSessionEnd(now, session: session, person: early)
        store.setSessionEnd(now.addingTimeInterval(1), session: session, person: late)
        #expect(store.dueJournal(now: now) == [early])
        #expect(store.dueSessions(now: now).map(\.person) == [early])
    }

    @Test
    func `The sweep ends what is due and forgets it`() async {
        let store = ShareLimitStore(defaults: scratchDefaults())
        let due = UUID()
        let later = UUID()
        let session = UUID()
        store.setJournalEnd(now.addingTimeInterval(-60), for: due)
        store.setJournalEnd(now.addingTimeInterval(60), for: later)
        store.setSessionEnd(now.addingTimeInterval(-60), session: session, person: due)

        var stopped: [UUID] = []
        var removed: [(UUID, UUID)] = []
        let left = await ShareLimitSweeper.sweep(
            store: store,
            actions: .init(
                stopSharing: { stopped.append($0); return true },
                removeFromSession: { removed.append(($0, $1)); return true },
            ),
            now: now,
        )
        #expect(!left)
        #expect(stopped == [due])
        #expect(removed.map(\.0) == [session] && removed.map(\.1) == [due])
        #expect(store.journalEnd(for: due) == nil)
        #expect(store.sessionEnd(session: session, person: due) == nil)
        #expect(store.journalEnd(for: later) == now.addingTimeInterval(60))
    }

    @Test
    func `A share that could not be ended keeps its time for the next sweep`() async {
        let store = ShareLimitStore(defaults: scratchDefaults())
        let person = UUID()
        let session = UUID()
        store.setJournalEnd(now.addingTimeInterval(-60), for: person)
        store.setSessionEnd(now.addingTimeInterval(-60), session: session, person: person)

        let failing = ShareLimitSweeper.Actions(stopSharing: { _ in false }, removeFromSession: { _, _ in false })
        let leftAfterFailing = await ShareLimitSweeper.sweep(store: store, actions: failing, now: now)
        #expect(leftAfterFailing)
        #expect(store.journalEnd(for: person) != nil)
        #expect(store.sessionEnd(session: session, person: person) != nil)

        let working = ShareLimitSweeper.Actions(stopSharing: { _ in true }, removeFromSession: { _, _ in true })
        let leftAfterWorking = await ShareLimitSweeper.sweep(store: store, actions: working, now: now)
        #expect(!leftAfterWorking)
        #expect(store.next == nil)
    }

    /// The end time passed while Piru was closed: the first sweep runs before sync has started,
    /// when the share status cannot be read yet. It must wait, never read that as stopped.
    @Test
    func `A share keeps its time while the status cannot be read yet`() async {
        struct NotRunning: Error {}
        let person = UUID()
        var stopped: [UUID] = []
        let ended = await ShareLimitSweeper.stopSharing(person, status: { throw NotRunning() }) { stopped.append($0); return true }
        #expect(!ended)
        #expect(stopped.isEmpty)
    }

    @Test
    func `A share is stopped only while the status still shows it`() async {
        let person = UUID()
        var stopped: [UUID] = []
        let shared = SyncLinkedStatus(shares: [person: SyncLinksRecord.Share(scope: .everything, since: 1)])
        #expect(await ShareLimitSweeper.stopSharing(person, status: { shared }) { stopped.append($0); return true })
        #expect(stopped == [person])

        let stoppedByHand = SyncLinkedStatus(shares: [person: SyncLinksRecord.Share(scope: nil, since: 2)])
        #expect(await ShareLimitSweeper.stopSharing(person, status: { stoppedByHand }) { stopped.append($0); return false })
        #expect(await ShareLimitSweeper.stopSharing(person, status: { nil }) { stopped.append($0); return false })
        #expect(stopped == [person])

        #expect(await !(ShareLimitSweeper.stopSharing(person, status: { shared }) { _ in false }))
    }

    @Test
    func `An invite nobody answered yet is withdrawn when its time runs out`() async {
        let person = UUID()
        var stopped: [UUID] = []
        let invite = SyncPendingInvite(id: UUID(), journal: UUID(), share: "s", scope: .everything, sentAt: 0)
        let pending = SyncLinkedStatus(pending: [person: invite])
        #expect(await ShareLimitSweeper.stopSharing(person, status: { pending }) { stopped.append($0); return true })
        #expect(stopped == [person])
    }
}
