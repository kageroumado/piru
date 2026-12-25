import Foundation
import SwiftData

/// Assigns `DoseEntry`s to ``Session``s — the app-side bridge between the pure
/// ``SessionClustering`` heuristic and the SwiftData store.
///
/// Two entry points:
/// - ``assignSession(for:in:)`` places a single freshly-logged dose (join the
///   session it follows, or start a new one). Used at every log site.
/// - ``ensureSessionsPopulated(in:)`` backfills sessions over all history once,
///   at launch, for stores that predate the session model. Idempotent and
///   failure-isolated: it only ever sets the optional ``DoseEntry/session``
///   relationship, never touching dose data.
///
/// Sessions are decided here at log time and persisted; they are **not** re-run
/// on render. The user owns the result afterwards via merge / split / reassign.
@MainActor
enum SessionService {
    /// Map a dose to clustering input, resolving its modeled effect duration from
    /// the substance library (the curve length the timeline would draw).
    static func clusterDose(for entry: DoseEntry) -> SessionClustering.Dose {
        SessionClustering.Dose(
            timestamp: entry.timestamp,
            effectDurationMinutes: ActiveSubstanceState.from(entry: entry, tint: .neutral)?.totalMinutes,
            isBackgroundMed: entry.isBackgroundMed,
        )
    }

    // MARK: - Single-dose assignment (log time)

    /// Assign `entry` to the session it belongs to, or a new one. Precedence:
    /// 1. **In-span** — if the dose's timestamp falls inside an existing
    ///    session's `[first … last]` dose range, it belongs to that session
    ///    (even when logged out of order), so it joins rather than spawning an
    ///    overlapping session. Among any transitional overlaps the most recent
    ///    start wins. A session already spanning a horizon or more takes no
    ///    further doses, so a stretched session never grows.
    /// 2. **Extend** — otherwise the candidate is the most recent session whose
    ///    last dose is at or before this dose; the clustering heuristic decides
    ///    join-vs-new from the trailing gap.
    /// 3. **Prepend** — a back-dated dose just before a session joins it when
    ///    the clustering would, and the joined span stays within a horizon.
    /// 4. **New** — failing all three, start a fresh session.
    ///
    /// No rule ever leaves a session spanning ``SessionClustering/Constants/horizon``
    /// or more. The user still owns the result afterwards via merge / split / reassign.
    @discardableResult
    static func assignSession(for entry: DoseEntry, in context: ModelContext) -> Session {
        let target = entry.timestamp
        // Candidate window: every placement rule needs the joined span to fit
        // inside `SessionClustering.Constants.horizon`, so only sessions whose
        // persisted dose bounds come within one horizon of the target can matter
        // (rule 1's in-span sessions satisfy both bounds, rule 2 needs
        // `lastDoseDate` within a horizon behind the target, rule 3 needs
        // `startDate` within a horizon ahead). The persisted bounds only bound
        // this fetch; placement re-derives the true span from the doses. Rows
        // with `lastDoseDate == nil` are always fetched and self-heal. Without the
        // window every logged dose would realize every dose in the store; the
        // prefetch then realizes only the candidates' doses, so a span check
        // never takes a lazy per-relationship fault.
        let lower = target.addingTimeInterval(-SessionClustering.Constants.horizon)
        let upper = target.addingTimeInterval(SessionClustering.Constants.horizon)
        // `?? lower` only gives the nil case a value that the first arm already
        // admitted; SwiftData's translator rejects forced unwrap here.
        var descriptor = FetchDescriptor<Session>(
            predicate: #Predicate<Session> { session in
                session.lastDoseDate == nil
                    || ((session.lastDoseDate ?? lower) >= lower && session.startDate <= upper)
            },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)],
        )
        descriptor.relationshipKeyPathsForPrefetching = [\.doses]
        // In a linked journal a dose joins only a session of the owner's own: joining the
        // sharer's would rewrite its bounds, a change their devices refuse.
        let editor = JournalEditor.of()
        let sessions = ((try? context.fetch(descriptor)) ?? []).filter { editor.canEdit($0.id) }

        // Each session's doses (minus the entry being (re)assigned) and time
        // span, computed once in a single unsorted pass — min/max need no sort —
        // and shared by all three placement rules below. Order mirrors
        // `sessions` (newest `startDate` first), which rule 1 relies on.
        let spans: [(session: Session, doses: [DoseEntry], firstDose: DoseEntry, last: Date)] = sessions.compactMap { session in
            let doses = (session.doses ?? []).filter { $0 !== entry }
            guard var firstDose = doses.first else { return nil }
            var last = firstDose.timestamp
            for dose in doses.dropFirst() {
                if dose.timestamp < firstDose.timestamp { firstDose = dose }
                if dose.timestamp > last { last = dose.timestamp }
            }
            return (session, doses, firstDose, last)
        }

        // 1. In-span join — a dose inside a session's active window is part of
        //    it, no gap to weigh. Keeps sessions from overlapping.
        for span in spans where target >= span.firstDose.timestamp && target <= span.last
            && SessionClustering.fitsHorizon(first: span.firstDose.timestamp, last: span.last) {
            entry.session = span.session
            span.session.refreshDoseBounds()
            return span.session
        }

        // 2. Extend the session this dose follows.
        var candidate: (session: Session, doses: [DoseEntry], firstDose: DoseEntry, last: Date)?
        for span in spans where span.last <= target {
            if candidate == nil || span.last > candidate!.last {
                candidate = span
            }
        }

        // `OpenSession(doses:)` anchors its start on the first element, so the
        // one candidate's doses get sorted here — no other session pays for a
        // sort.
        let openState = candidate.flatMap { span in
            SessionClustering.OpenSession(doses: span.doses.sorted { $0.timestamp < $1.timestamp }.map(clusterDose))
        }

        if case .join = SessionClustering.placement(of: clusterDose(for: entry), into: openState),
           let candidate {
            entry.session = candidate.session
            candidate.session.refreshDoseBounds()
            return candidate.session
        }

        // 3. Prepend — a back-dated dose may immediately precede an existing
        //    session (logged late, e.g. "15 minutes ago" right after a dose
        //    that already opened one). Mirror the extend heuristic: would the
        //    session's first dose join a session that ends with this one? The
        //    heuristic only weighs that first dose, so the joined span's own
        //    horizon is checked against the session's last dose.
        var next: (session: Session, doses: [DoseEntry], firstDose: DoseEntry, last: Date)?
        for span in spans where span.firstDose.timestamp >= target {
            if next == nil || span.firstDose.timestamp < next!.firstDose.timestamp {
                next = span
            }
        }
        if let next, SessionClustering.fitsHorizon(first: target, last: next.last) {
            let endingWithEntry = SessionClustering.OpenSession(doses: [clusterDose(for: entry)])
            if case .join = SessionClustering.placement(of: clusterDose(for: next.firstDose), into: endingWithEntry) {
                entry.session = next.session
                next.session.refreshDoseBounds()
                return next.session
            }
        }

        let session = Session(startDate: entry.timestamp)
        context.insert(session)
        entry.session = session
        return session
    }

    // MARK: - Bulk backfill (history / import)

    /// Cluster every session-less dose into new sessions. Used by the launch
    /// populate pass and after a data import. Clusters the unassigned doses among
    /// themselves (existing sessions are left intact), so a fresh store gets a
    /// complete, correct grouping and an import builds its own sessions.
    static func assignUnassignedDoses(in context: ModelContext) {
        // Only the session-less rows: this runs every launch, and fetching the
        // whole log to filter it in memory costs ~75 ms of main-thread time for
        // a result that is normally empty.
        let unassigned = (try? context.fetch(
            FetchDescriptor<DoseEntry>(
                predicate: #Predicate { $0.session == nil },
                sortBy: [SortDescriptor(\.timestamp)],
            ),
        )) ?? []
        guard !unassigned.isEmpty else { return }

        let groups = SessionClustering.cluster(unassigned.map(clusterDose))
        for group in groups {
            let doses = group.map { unassigned[$0] }
            guard let start = doses.map(\.timestamp).min() else { continue }
            let session = Session(startDate: start)
            context.insert(session)
            for dose in doses {
                dose.session = session
            }
            session.refreshDoseBounds()
        }
        try? context.save()
        DoseLogService.shared.changed()
    }

    // MARK: - Manual overrides (the user owns the grouping)

    /// Whether merging `a` and `b` keeps the result within
    /// ``SessionClustering/Constants/horizon`` — the gate on offering a merge.
    /// Reads the persisted dose bounds, so it costs no relationship fault.
    static func canMerge(_ a: Session, _ b: Session) -> Bool {
        let first = min(a.startDate, b.startDate)
        let last = max(a.lastDoseDate ?? a.startDate, b.lastDoseDate ?? b.startDate)
        return SessionClustering.fitsHorizon(first: first, last: last)
    }

    /// Move the source session's doses and notes to the target, then delete
    /// the source. The user's explicit say-so, so no
    /// heuristic re-evaluation beyond ``canMerge(_:_:)``, which the caller checks
    /// before offering it. No-op if they're the same session, or when either
    /// holds a row this device may not change (``JournalEditor``).
    static func merge(_ source: Session, into target: Session, in context: ModelContext) {
        guard source.persistentModelID != target.persistentModelID, source.isEditableThroughout,
              target.isEditableThroughout else { return }
        for dose in source.orderedDoses {
            dose.session = target
        }
        let targetSummary = SessionNoteService.ensureSummaryNote(for: target)
        let sourceSummary = SessionNoteService.ensureSummaryNote(for: source)
        for note in source.orderedNotes {
            if note === sourceSummary {
                if targetSummary == nil {
                    target.note = note.text.isEmpty ? nil : note.text
                } else {
                    // A session has one summary. Keep the source summary on the timeline.
                    note.kind = .observation
                }
            }
            note.session = target
        }
        // The merged session is shared with the people the target was: taking the source's
        // audience too would show them the target's entries, which nobody chose to share.
        // The merged session keeps asking when either half did: the target's schedule, else the source's.
        if target.checkInIntervalMinutes == nil, source.checkInIntervalMinutes != nil {
            target.checkInIntervalMinutes = source.checkInIntervalMinutes
            target.checkInOffsetMinutes = source.checkInOffsetMinutes
            target.checkInFollowsDoses = source.checkInFollowsDoses
        }
        endCheckIns(of: source)
        context.delete(source)
        target.refreshDoseBounds()
        if target.checkInIntervalMinutes != nil {
            CheckInScheduler.sync(session: target)
        }
        DoseLogService.shared.changed()
    }

    /// Split `session` so that `pivot` and every later dose move into a new
    /// session, returned. No-op (returns `nil`) if `pivot` is the first dose —
    /// there'd be nothing left in the original, or when the session holds a
    /// row this device may not change (``JournalEditor``).
    @discardableResult
    static func split(_ session: Session, at pivot: DoseEntry, in context: ModelContext) -> Session? {
        guard session.isEditableThroughout else { return nil }
        let doses = session.orderedDoses
        guard let index = doses.firstIndex(where: { $0 === pivot }), index > 0 else { return nil }
        let moving = Array(doses[index...])
        let newSession = Session(id: JournalEditor.of().newID(), startDate: pivot.timestamp)
        context.insert(newSession)
        for dose in moving {
            dose.session = newSession
        }
        // Both halves were spent with the same people: the later half, often the live one, stays
        // shared with them, in a shared experience of its own for its graph to find theirs by.
        let people = session.audiencePeople
        for person in people {
            newSession.addToAudience(person)
        }
        if !people.isEmpty {
            newSession.sharedExperienceID = UUID()
            TogetherQuestion.carryAnswers(from: session.id, to: newSession.id)
        }
        session.refreshDoseBounds()
        newSession.refreshDoseBounds()
        if !people.isEmpty {
            // The shared index reads committed rows: saved before it re-reads, or it caches the
            // new half without its people until the next change.
            try? context.save()
            SharedExperienceStore.shared.invalidate()
        }
        DoseLogService.shared.changed()
        return newSession
    }

    /// Stop a session's check-ins and remove the ones pending. For a session that is about to
    /// be deleted or holds no dose: nothing in the journal shows it, so its prompts could be
    /// turned off from nowhere but Settings.
    static func endCheckIns(of session: Session) {
        guard session.checkInIntervalMinutes != nil else { return }
        session.checkInIntervalMinutes = nil
        CheckInScheduler.sync(session: session)
    }

    /// Move a single `dose` to `target`. The source session is deleted if it
    /// becomes empty, otherwise its `startDate` is refreshed. No-op unless this
    /// device may change the dose and both sessions (``JournalEditor``).
    static func move(_ dose: DoseEntry, to target: Session, in context: ModelContext) {
        let source = dose.session
        guard source?.persistentModelID != target.persistentModelID, dose.isEditableHere, target.isEditableHere,
              source?.isEditableHere ?? true else { return }
        dose.session = target
        target.refreshDoseBounds()
        if let source {
            if (source.doses ?? []).isEmpty {
                endCheckIns(of: source)
                context.delete(source)
            } else {
                source.refreshDoseBounds()
            }
        }
        DoseLogService.shared.changed()
    }

    /// Set (or clear) a session's user title; blank trims to `nil`. Signals the
    /// dose-log change so the Journal's day cards — which bake the title in at
    /// build time — re-bucket and pick it up.
    static func setTitle(_ title: String, for session: Session) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : trimmed
        guard session.title != value, session.isEditableHere else { return }
        session.title = value
        DoseLogService.shared.changed()
    }

    /// Set (or clear) a session's summary note; blank trims to `nil`. Writes
    /// through to the timeline's `.summary` note as well (``SessionNoteService``).
    static func setNote(_ note: String, for session: Session) {
        SessionNoteService.setSummary(note, for: session)
    }

    /// Sweep every session-less dose into a session. Safe and cheap to call on
    /// each launch: ``assignUnassignedDoses(in:)`` only touches `session == nil`
    /// doses (a no-op once everything is grouped) and never disturbs the user's
    /// manual merges / splits.
    ///
    /// Never gate this on an "already done" flag: a launch on an empty in-memory
    /// store (the persistent store temporarily unavailable, see StoreRecovery)
    /// would set it with zero doses, and every dose recovered later would stay
    /// session-less and render as its own session. Sweeping unconditionally
    /// heals that and any imported or recovered history, without re-clustering
    /// doses that already have a session.
    static func ensureSessionsPopulated(in context: ModelContext) {
        assignUnassignedDoses(in: context)
        backfillDoseBounds(in: context)
    }

    /// Fill ``Session/lastDoseDate`` on rows that predate the field. Candidate
    /// iff `nil`, so the sweep is idempotent and data-driven (the
    /// `PSIDBackfillMigration` pattern — no flag). Correctness never depends on
    /// this having run: ``assignSession(for:in:)`` always fetches `nil`-bound
    /// rows; this pass just lets them graduate into the windowed predicate.
    private static func backfillDoseBounds(in context: ModelContext) {
        let stale = (try? context.fetch(FetchDescriptor<Session>(
            predicate: #Predicate<Session> { $0.lastDoseDate == nil },
        ))) ?? []
        guard !stale.isEmpty else { return }
        for session in stale {
            session.refreshDoseBounds()
            // An empty session has no bounds to derive; pin the fetch bound to
            // its startDate so it leaves the nil (always-fetched) bucket.
            if session.lastDoseDate == nil {
                session.lastDoseDate = session.startDate
            }
        }
        try? context.save()
    }

    // MARK: - One-time repair of overlong sessions

    /// Per-profile `UserDefaults` flag so ``repairOverlongSessions(in:defaults:)``
    /// runs once per journal.
    private static let didRepairOverlongKey = "didRepairOverlongSessionsV2"

    /// One-time repair for sessions that span ``SessionClustering/Constants/horizon``
    /// or more, the bound every join, retime and merge keeps: each is re-clustered
    /// under the current rule so it breaks at its real rest gaps.
    ///
    /// Nothing is deleted. The original ``Session`` keeps the first piece with
    /// its title, summary, check-in schedule and shared-experience link; each
    /// later piece is a new session. Every other note moves to the piece it was
    /// written in (the latest piece starting at or before it, the first piece for
    /// a note older than every dose).
    static func repairOverlongSessions(in context: ModelContext, defaults: UserDefaults = .standard) {
        let key = ProfileScope.key(didRepairOverlongKey)
        guard !defaults.bool(forKey: key) else { return }
        defer { defaults.set(true, forKey: key) }

        // The persisted bounds pick the candidates (``backfillDoseBounds`` ran
        // first), so only an overlong session's doses are ever realized.
        let candidates = ((try? context.fetch(FetchDescriptor<Session>())) ?? []).filter { session in
            guard let last = session.lastDoseDate else { return true }
            return !SessionClustering.fitsHorizon(first: session.startDate, last: last)
        }
        var didSplit = false
        for session in candidates where resplit(session, in: context) {
            didSplit = true
        }
        guard didSplit else { return }
        try? context.save()
        DoseLogService.shared.changed()
    }

    /// Re-cluster one session's doses and move every piece after the first into
    /// a new session, with the notes written during it. Returns whether the
    /// session was split.
    private static func resplit(_ session: Session, in context: ModelContext) -> Bool {
        let doses = session.orderedDoses
        guard let first = doses.first?.timestamp, let last = doses.last?.timestamp,
              !SessionClustering.fitsHorizon(first: first, last: last) else { return false }
        let groups = SessionClustering.cluster(doses.map(clusterDose))
        guard groups.count > 1 else { return false }

        var pieces: [Session] = [session]
        for group in groups.dropFirst() {
            let moving = group.map { doses[$0] }
            guard let start = moving.map(\.timestamp).min() else { continue }
            let piece = Session(startDate: start)
            context.insert(piece)
            for dose in moving {
                dose.session = piece
            }
            piece.refreshDoseBounds()
            pieces.append(piece)
        }
        session.refreshDoseBounds()

        for note in session.notes ?? [] where note.kind != .summary {
            guard let home = pieces.last(where: { $0.startDate <= note.timestamp }), home !== session else { continue }
            note.session = home
        }
        return true
    }
}
