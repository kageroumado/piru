import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("SessionService")
struct SessionServiceTests {
    /// An in-memory store with the full current schema.
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    /// A name guaranteed absent from the substance library, so effect duration
    /// falls back to the heuristic default (240 min → ~4.8 h effect window) and
    /// the tests are independent of bundled data.
    private let unknown = "ZZTestSubstanceNotInLibrary"

    private func insert(_ context: ModelContext, hoursFromNow: Double, background: Bool = false) -> DoseEntry {
        let entry = DoseEntry(
            substance: unknown,
            amount: 100,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000).addingTimeInterval(hoursFromNow * 3_600),
            isBackgroundMed: background,
        )
        context.insert(entry)
        return entry
    }

    private func sessions(_ context: ModelContext) throws -> [Session] {
        try context.fetch(FetchDescriptor<Session>())
    }

    // MARK: - Populate (history backfill)

    @Test
    func `Populate assigns every dose to exactly one session — none orphaned or duplicated`() throws {
        let context = try makeContext()
        let doses = [0.0, 1, 2, 20, 21, 48].map { insert(context, hoursFromNow: $0) }
        try context.save()

        SessionService.assignUnassignedDoses(in: context)

        for dose in doses {
            #expect(dose.session != nil)
        }
        let assigned = try sessions(context).flatMap(\.orderedDoses)
        #expect(assigned.count == doses.count) // no duplicates
        #expect(Set(assigned.map(\.persistentModelID)).count == doses.count)
    }

    @Test
    func `Populate splits widely-spaced doses and groups close ones`() throws {
        let context = try makeContext()
        // Three clusters: {0,1,2}, {20,21}, {48}.
        _ = [0.0, 1, 2, 20, 21, 48].map { insert(context, hoursFromNow: $0) }
        try context.save()

        SessionService.assignUnassignedDoses(in: context)
        #expect(try sessions(context).count == 3)
    }

    /// A fresh defaults suite, so the repair's one-time flag starts unset.
    private func freshDefaults() throws -> UserDefaults {
        let name = "SessionServiceTests.\(UUID().uuidString)"
        return try #require(UserDefaults(suiteName: name))
    }

    /// One session holding a dose every 2 h for 30 h — the stretched shape
    /// the repair exists for.
    private func stretchedSession(_ context: ModelContext, title: String? = nil) -> Session {
        let session = Session(startDate: Date(timeIntervalSince1970: 1_700_000_000), title: title)
        context.insert(session)
        for hours in stride(from: 0.0, through: 30.0, by: 2.0) {
            insert(context, hoursFromNow: hours).session = session
        }
        session.refreshDoseBounds()
        return session
    }

    @Test
    func `The overlong repair breaks a multi-day session at its rest gaps and keeps the title on the first piece`() throws {
        let context = try makeContext()
        _ = stretchedSession(context, title: "Bender")
        try context.save()
        #expect(try sessions(context).count == 1)

        try SessionService.repairOverlongSessions(in: context, defaults: freshDefaults())

        let result = try sessions(context)
        #expect(result.count > 1)
        for piece in result {
            let doses = piece.orderedDoses
            if let first = doses.first?.timestamp, let last = doses.last?.timestamp {
                #expect(SessionClustering.fitsHorizon(first: first, last: last))
            }
        }
        let earliest = result.min { $0.startDate < $1.startDate }
        #expect(earliest?.title == "Bender")
        #expect(result.flatMap(\.orderedDoses).count == 16)
    }

    @Test
    func `The overlong repair keeps every note, the summary on the first piece and the rest where they were written`() throws {
        let context = try makeContext()
        let session = stretchedSession(context)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let summary = SessionNote(timestamp: base.addingTimeInterval(29 * 3_600), text: "the whole run", kind: .summary)
        let early = SessionNote(timestamp: base.addingTimeInterval(1 * 3_600), text: "early")
        let late = SessionNote(timestamp: base.addingTimeInterval(29 * 3_600), text: "late", kind: .checkIn)
        for note in [summary, early, late] {
            context.insert(note)
            note.session = session
        }
        session.note = summary.text
        try context.save()

        try SessionService.repairOverlongSessions(in: context, defaults: freshDefaults())

        #expect(try context.fetchCount(FetchDescriptor<SessionNote>()) == 3)
        #expect(summary.session === session)
        #expect(session.note == "the whole run")
        #expect(early.session === session)
        let latePiece = try #require(late.session)
        #expect(latePiece !== session)
        #expect(latePiece.startDate <= late.timestamp)
    }

    @Test
    func `The overlong repair runs once per journal`() throws {
        let context = try makeContext()
        let defaults = try freshDefaults()
        SessionService.repairOverlongSessions(in: context, defaults: defaults)

        _ = stretchedSession(context)
        try context.save()

        SessionService.repairOverlongSessions(in: context, defaults: defaults)
        #expect(try sessions(context).count == 1)
    }

    @Test
    func `Populate is idempotent — a second run creates no new sessions`() throws {
        let context = try makeContext()
        _ = [0.0, 1, 20].map { insert(context, hoursFromNow: $0) }
        try context.save()

        SessionService.assignUnassignedDoses(in: context)
        let first = try sessions(context).count
        SessionService.assignUnassignedDoses(in: context)
        #expect(try sessions(context).count == first)
    }

    @Test
    func `ensureSessionsPopulated clusters session-less doses unconditionally (recovery regression)`() throws {
        // Mirrors the post-recovery state: doses exist with no session (e.g.
        // restored from a pre-session backup). This must cluster them even though
        // a prior empty launch may have set an "already populated" flag. Never
        // gate on that flag: it leaves every dose as its own session.
        let context = try makeContext()
        let doses = [0.0, 1, 2, 20, 21, 48].map { insert(context, hoursFromNow: $0) }
        try context.save()
        for dose in doses {
            #expect(dose.session == nil)
        }

        SessionService.ensureSessionsPopulated(in: context)

        for dose in doses {
            #expect(dose.session != nil)
        }
        #expect(try sessions(context).count == 3) // {0,1,2} {20,21} {48}
    }

    @Test
    func `startDate equals the session's earliest dose`() throws {
        let context = try makeContext()
        _ = [0.0, 1, 2].map { insert(context, hoursFromNow: $0) }
        try context.save()
        SessionService.assignUnassignedDoses(in: context)

        let session = try #require(try sessions(context).first)
        #expect(session.startDate == session.orderedDoses.first?.timestamp)
    }

    // MARK: - Log-time assignment

    @Test
    func `A close follow-up dose joins; a distant one starts a new session`() throws {
        let context = try makeContext()

        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)
        #expect(try sessions(context).count == 1)

        let b = insert(context, hoursFromNow: 1) // within the effect window → joins
        SessionService.assignSession(for: b, in: context)
        #expect(try sessions(context).count == 1)
        #expect(b.session === a.session)

        let c = insert(context, hoursFromNow: 20) // past the sleep ceiling → new
        SessionService.assignSession(for: c, in: context)
        #expect(try sessions(context).count == 2)
        #expect(c.session !== a.session)
    }

    @Test
    func `A back-dated dose just before a session's first dose prepends into it`() throws {
        // TestFlight feedback (build 15): a dose logged "15 minutes ago" right
        // after another dose had opened a session got its own session because
        // assignment only looked backwards (in-span / extend), never forwards.
        let context = try makeContext()

        let kratom = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: kratom, in: context)
        #expect(try sessions(context).count == 1)

        let backdated = insert(context, hoursFromNow: -0.25) // 15 min earlier
        SessionService.assignSession(for: backdated, in: context)

        #expect(backdated.session === kratom.session)
        #expect(try sessions(context).count == 1)
        // The session's start follows its new earliest dose.
        #expect(kratom.session?.startDate == backdated.timestamp)
    }

    @Test
    func `A back-dated dose far before a session still starts its own`() throws {
        let context = try makeContext()

        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)

        let distant = insert(context, hoursFromNow: -20) // past the ceiling
        SessionService.assignSession(for: distant, in: context)

        #expect(distant.session !== a.session)
        #expect(try sessions(context).count == 2)
    }

    // MARK: - Background medications

    @Test
    func `A lone background med forms its own maintenance session`() throws {
        let context = try makeContext()
        let med = insert(context, hoursFromNow: 0, background: true)
        SessionService.assignSession(for: med, in: context)

        let session = try #require(med.session)
        #expect(session.isMaintenance)
    }

    @Test
    func `A background med during an active session folds in and the session stays non-maintenance`() throws {
        let context = try makeContext()
        let rec = insert(context, hoursFromNow: 0) // recreational, ~4.8 h window
        SessionService.assignSession(for: rec, in: context)

        let med = insert(context, hoursFromNow: 2, background: true)
        SessionService.assignSession(for: med, in: context)

        #expect(med.session === rec.session)
        #expect(try sessions(context).count == 1)
        #expect(rec.session?.isMaintenance == false)
    }

    // MARK: - Manual overrides

    @Test
    func `Merge moves all doses into the target and deletes the source`() throws {
        let context = try makeContext()
        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)
        let b = insert(context, hoursFromNow: 20) // separate session
        SessionService.assignSession(for: b, in: context)
        let target = try #require(a.session)
        let source = try #require(b.session)
        #expect(try sessions(context).count == 2)

        SessionService.merge(source, into: target, in: context)

        #expect(try sessions(context).count == 1)
        #expect(b.session === target)
        #expect(target.orderedDoses.count == 2)
        #expect(target.startDate == a.timestamp) // earliest preserved
    }

    @Test
    func `Merge keeps the source's check-in schedule when the target has none`() throws {
        let context = try makeContext()
        // Days back, so no check-in of either session is still ahead to schedule.
        let a = insert(context, hoursFromNow: -200)
        SessionService.assignSession(for: a, in: context)
        let b = insert(context, hoursFromNow: -160)
        SessionService.assignSession(for: b, in: context)
        let target = try #require(a.session)
        let source = try #require(b.session)
        source.checkInIntervalMinutes = CheckInScheduler.Cadence.custom.storedMinutes
        source.checkInOffsetMinutes = [30, 90]

        SessionService.merge(source, into: target, in: context)

        #expect(target.checkInIntervalMinutes == CheckInScheduler.Cadence.custom.storedMinutes)
        #expect(target.checkInOffsetMinutes == [30, 90])
    }

    @Test
    func `Moving a session's only dose away ends that session's check-ins`() throws {
        let context = try makeContext()
        let a = insert(context, hoursFromNow: -200)
        SessionService.assignSession(for: a, in: context)
        let b = insert(context, hoursFromNow: -160)
        SessionService.assignSession(for: b, in: context)
        let target = try #require(a.session)
        let source = try #require(b.session)
        let hourly = CheckInScheduler.Cadence.everyHour.storedMinutes
        source.checkInIntervalMinutes = hourly
        target.checkInIntervalMinutes = hourly

        SessionService.move(b, to: target, in: context)

        #expect(source.checkInIntervalMinutes == nil)
        #expect(target.checkInIntervalMinutes == hourly)
        #expect(try sessions(context).count == 1)
    }

    @Test
    func `Merge with previous preserves both sessions' timeline notes after saving`() throws {
        let context = try makeContext()
        let earlier = insert(context, hoursFromNow: 0)
        let later = insert(context, hoursFromNow: 4)
        let source = Session(startDate: earlier.timestamp)
        let target = Session(startDate: later.timestamp)
        context.insert(source)
        context.insert(target)
        earlier.session = source
        later.session = target
        let earlierNote = try #require(SessionNoteService.add(
            to: source, timestamp: earlier.timestamp.addingTimeInterval(1_800), text: "Earlier note",
        ))
        let laterNote = try #require(SessionNoteService.add(
            to: target, timestamp: later.timestamp.addingTimeInterval(1_800), text: "Later note", kind: .checkIn,
        ))
        let noteIDs = [earlierNote.id, laterNote.id]
        let timestamps = [earlierNote.timestamp, laterNote.timestamp]
        let targetID = target.id
        try context.save()

        SessionService.merge(source, into: target, in: context)
        try context.save()

        let reader = ModelContext(context.container)
        let remaining = try sessions(reader)
        let merged = try #require(remaining.first)
        #expect(remaining.map(\.id) == [targetID])
        #expect(merged.orderedNotes.map(\.id) == noteIDs)
        #expect(merged.orderedNotes.map(\.timestamp) == timestamps)
        #expect(merged.orderedNotes.map(\.text) == ["Earlier note", "Later note"])
        #expect(merged.orderedNotes.map(\.kind) == [.observation, .checkIn])
    }

    @Test
    func `Merge preserves a legacy source summary even when the target has a summary`() throws {
        let context = try makeContext()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let source = Session(startDate: start, note: "Earlier summary")
        let target = Session(startDate: start.addingTimeInterval(3_600))
        context.insert(source)
        context.insert(target)
        SessionNoteService.setSummary("Later summary", for: target)
        try context.save()

        SessionService.merge(source, into: target, in: context)
        try context.save()

        let reader = ModelContext(context.container)
        let merged = try #require(try sessions(reader).first)
        #expect(merged.note == "Later summary")
        #expect(merged.orderedNotes.map(\.text) == ["Earlier summary", "Later summary"])
        #expect(merged.orderedNotes.map(\.kind) == [.observation, .summary])
    }

    @Test
    func `Ordered doses leave out a dose deleted but not yet saved`() throws {
        let context = try makeContext()
        let kept = insert(context, hoursFromNow: 0)
        let removed = insert(context, hoursFromNow: 1)
        let session = Session(startDate: kept.timestamp)
        context.insert(session)
        kept.session = session
        removed.session = session
        try context.save()

        context.delete(removed)

        #expect(session.orderedDoses.map(\.id) == [kept.id])
    }

    @Test
    func `Split moves the pivot and later doses into a new session`() throws {
        let context = try makeContext()
        let doses = [0.0, 1, 2, 3].map { insert(context, hoursFromNow: $0) }
        SessionService.assignUnassignedDoses(in: context)
        let original = try #require(doses[0].session)
        #expect(original.orderedDoses.count == 4)

        let newSession = try #require(SessionService.split(original, at: doses[2], in: context))

        #expect(original.orderedDoses.map(\.timestamp) == [doses[0], doses[1]].map(\.timestamp))
        #expect(newSession.orderedDoses.map(\.timestamp) == [doses[2], doses[3]].map(\.timestamp))
        #expect(newSession.startDate == doses[2].timestamp)
        #expect(try sessions(context).count == 2)
    }

    @Test
    func `Splitting at the first dose is a no-op`() throws {
        let context = try makeContext()
        let doses = [0.0, 1].map { insert(context, hoursFromNow: $0) }
        SessionService.assignUnassignedDoses(in: context)
        let original = try #require(doses[0].session)
        #expect(SessionService.split(original, at: doses[0], in: context) == nil)
        #expect(try sessions(context).count == 1)
    }

    @Test
    func `Moving the last dose out of a session deletes the empty source`() throws {
        let context = try makeContext()
        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)
        let b = insert(context, hoursFromNow: 20)
        SessionService.assignSession(for: b, in: context)
        let target = try #require(a.session)
        let source = try #require(b.session)

        SessionService.move(b, to: target, in: context)

        #expect(b.session === target)
        #expect(try sessions(context).count == 1)
        #expect((source.doses ?? []).isEmpty)
    }

    @Test
    func `Setting and clearing a title`() throws {
        let context = try makeContext()
        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)
        let session = try #require(a.session)

        SessionService.setTitle("  Festival  ", for: session)
        #expect(session.title == "Festival")
        SessionService.setTitle("   ", for: session)
        #expect(session.title == nil)
    }

    // MARK: - Candidate windowing (persisted dose bounds)

    @Test
    func `A dose inside a session already spanning days never joins it`() throws {
        // A stretched session (from before the horizon held everywhere) takes
        // no more doses, so it can never grow while it waits for the repair.
        let context = try makeContext()
        let early = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: early, in: context)
        let late = insert(context, hoursFromNow: 480) // day 20
        SessionService.assignSession(for: late, in: context)
        let target = try #require(early.session)
        let source = try #require(late.session)
        SessionService.merge(source, into: target, in: context)
        try context.save()
        #expect(try sessions(context).count == 1)

        let midSpan = insert(context, hoursFromNow: 240) // day 10, in-span
        let assigned = SessionService.assignSession(for: midSpan, in: context)

        #expect(assigned !== target)
        #expect(try sessions(context).count == 2)
    }

    @Test
    func `A back-dated dose never prepends a session past the horizon`() throws {
        let context = try makeContext()
        // One session running 0 h … 22 h, every 2 h.
        let doses = stride(from: 0.0, through: 22.0, by: 2.0).map { insert(context, hoursFromNow: $0) }
        SessionService.assignUnassignedDoses(in: context)
        let session = try #require(doses[0].session)
        #expect(try sessions(context).count == 1)

        // 2.5 h before its first dose: close enough to prepend, but the joined
        // span would be 24.5 h.
        let backdated = insert(context, hoursFromNow: -2.5)
        SessionService.assignSession(for: backdated, in: context)

        #expect(backdated.session !== session)
        #expect(try sessions(context).count == 2)
    }

    @Test
    func `A merge is offered only when the result stays inside the horizon`() throws {
        let context = try makeContext()
        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)
        let b = insert(context, hoursFromNow: 20)
        SessionService.assignSession(for: b, in: context)
        let c = insert(context, hoursFromNow: 30)
        SessionService.assignSession(for: c, in: context)
        let first = try #require(a.session)
        let second = try #require(b.session)
        let third = try #require(c.session)

        #expect(SessionService.canMerge(first, second))
        #expect(!SessionService.canMerge(first, third))
    }

    @Test
    func `A dose beyond the horizon of every session starts its own`() throws {
        let context = try makeContext()
        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)
        try context.save()

        let distant = insert(context, hoursFromNow: 30) // > 24 h horizon
        let assigned = SessionService.assignSession(for: distant, in: context)

        #expect(assigned !== a.session)
        #expect(try sessions(context).count == 2)
    }

    @Test
    func `lastDoseDate tracks the latest dose through assign, merge, split, move, and delete`() throws {
        let context = try makeContext()
        let a = insert(context, hoursFromNow: 0)
        SessionService.assignSession(for: a, in: context)
        let b = insert(context, hoursFromNow: 1)
        SessionService.assignSession(for: b, in: context)
        let session = try #require(a.session)
        #expect(session.lastDoseDate == b.timestamp) // assign-join refreshed it

        let far = insert(context, hoursFromNow: 480)
        SessionService.assignSession(for: far, in: context)
        let farSession = try #require(far.session)
        SessionService.merge(farSession, into: session, in: context)
        #expect(session.lastDoseDate == far.timestamp) // merge refreshed it

        let split = try #require(SessionService.split(session, at: far, in: context))
        #expect(session.lastDoseDate == b.timestamp) // split refreshed the remainder
        #expect(split.lastDoseDate == far.timestamp)

        SessionService.move(b, to: split, in: context)
        #expect(session.lastDoseDate == a.timestamp) // move refreshed the source
        #expect(split.lastDoseDate == far.timestamp)

        // Mirror the dose-delete sites: capture, delete, refresh.
        context.delete(far)
        split.refreshDoseBounds()
        #expect(split.lastDoseDate == b.timestamp)
    }

    @Test
    func `A nil-bound session (pre-migration row) still receives in-span doses and gets backfilled`() throws {
        let context = try makeContext()
        let session = Session(startDate: Date(timeIntervalSince1970: 1_700_000_000))
        context.insert(session)
        insert(context, hoursFromNow: 0).session = session
        insert(context, hoursFromNow: 20).session = session // inside the 24 h horizon
        session.startDate = Date(timeIntervalSince1970: 1_700_000_000)
        session.lastDoseDate = nil // simulate a row written before the field existed
        try context.save()

        let midSpan = insert(context, hoursFromNow: 10)
        let assigned = SessionService.assignSession(for: midSpan, in: context)
        #expect(assigned === session) // nil arm keeps the row visible

        session.lastDoseDate = nil
        try context.save()
        SessionService.ensureSessionsPopulated(in: context)
        #expect(session.lastDoseDate != nil) // launch sweep backfills
        #expect(session.lastDoseDate == session.orderedDoses.last?.timestamp)
    }

    // MARK: - Sessions on different days

    @Test
    func `A dose days after an earlier session opens its own session`() throws {
        let context = try makeContext()
        let earlier = [0.0, 1.5, 3].map { insert(context, hoursFromNow: $0) }
        try context.save()
        SessionService.assignUnassignedDoses(in: context)

        let current = insert(context, hoursFromNow: 72)
        let session = SessionService.assignSession(for: current, in: context)
        #expect(session !== earlier[0].session)
        #expect(try sessions(context).count == 2)
    }

    @Test
    func `Daily background meds between two days never join the days' sessions`() throws {
        let context = try makeContext()
        let earlier = [0.0, 1.5].map { insert(context, hoursFromNow: $0) }
        let meds = [10.0, 34, 58].map { insert(context, hoursFromNow: $0, background: true) }
        try context.save()
        SessionService.assignUnassignedDoses(in: context)

        let current = insert(context, hoursFromNow: 72)
        let session = SessionService.assignSession(for: current, in: context)
        #expect(session !== earlier[0].session)
        for med in meds {
            #expect(med.session !== session)
        }
    }
}
