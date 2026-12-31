import Foundation
import SwiftData
import Testing
@testable import Piru

/// Regression coverage for ``ActiveSessionManager/recoverSession(container:)``.
///
/// Recovery must never trust a running Live Activity over SwiftData. ActivityKit
/// keeps `.ended` activities around with a content state frozen at the moment
/// they ended, so an activity-first recovery resurrects the same dead dose list
/// on every cold launch: a five-dose session renders as the one dose the
/// activity started with.
///
/// The ActivityKit half can't be exercised here (an `Activity` can't be
/// fabricated in a test process), so these cover the half that can be: SwiftData
/// is authoritative, recovers *every* still-active dose, and reaches back far
/// enough to prove it. The activity is consulted only when the store yields
/// nothing; see `LiveActivityManager.recoverEntriesFromActivity()`.
///
/// Serialized: `ActiveSessionManager` is a `@MainActor` singleton, so parallel
/// cases would race on `activeEntries`.
@MainActor
@Suite("ActiveSessionManager — recovery", .serialized)
struct ActiveSessionRecoveryTests {
    /// Full schema, per the note in `DataExportImportTests`. Returned alongside
    /// its context: a bare context doesn't retain its container, and the
    /// container deallocating out from under it traps on the next insert.
    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
    }

    private func insert(_ entries: [DoseEntry], into container: ModelContainer) throws {
        let context = ModelContext(container)
        for entry in entries {
            context.insert(entry)
        }
        try context.save()
    }

    /// A substance whose acute oral curve is long enough to still be running
    /// well past a 12 h lookback, but inside the 24 h modeling ceiling.
    /// Resolved from the bundled DB rather than hardcoded so a data refresh
    /// re-picks instead of silently invalidating the test.
    private func longActingOralSubstance() -> Substance? {
        SubstanceStore.shared.all
            .sorted { $0.name < $1.name }
            .first { substance in
                guard let minutes = substance.timelineDuration(for: .oral)?.estimatedTotalMinutes
                else { return false }
                return minutes > 13 * 60 && minutes <= Substance.maxAcuteTimelineMinutes
            }
    }

    @Test
    func `Recovery restores every active dose, not just the earliest`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()
        let now = Date.now

        try insert([
            DoseEntry(
                substance: "Kratom",
                amount: 1,
                unit: "g",
                route: .oral,
                timestamp: now.addingTimeInterval(-3 * 3_600),
            ),
            DoseEntry(
                substance: "Caffeine",
                amount: 250,
                unit: "mg",
                route: .oral,
                timestamp: now.addingTimeInterval(-90 * 60),
            ),
            DoseEntry(
                substance: "Kratom",
                amount: 2,
                unit: "g",
                route: .oral,
                timestamp: now.addingTimeInterval(-20 * 60),
            ),
        ], into: container)

        ActiveSessionManager.shared.recoverSession(container: container)

        // Activity-first recovery collapses this to 1, the oldest dose alone, and
        // the Journal hero falls into its single-dose layout.
        #expect(ActiveSessionManager.shared.activeEntries.count == 3)
        #expect(ActiveSessionManager.shared.hasActiveSession)
        #expect(ActiveSessionManager.shared.activeSubstanceStates.count == 3)
    }

    @Test
    func `A dose older than the previous 12h lookback is still recovered while active`() throws {
        ActiveSessionManager.shared.clearSession()
        let substance = try #require(
            longActingOralSubstance(),
            "bundled DB has no oral substance with a 13–24 h acute curve",
        )
        let container = try makeContainer()

        try insert([
            DoseEntry(
                substance: substance.name,
                amount: 100,
                unit: "mg",
                route: .oral,
                timestamp: Date.now.addingTimeInterval(-13 * 3_600),
            ),
        ], into: container)

        ActiveSessionManager.shared.recoverSession(container: container)

        #expect(ActiveSessionManager.shared.activeEntries.count == 1)
    }

    @Test
    func `Expired doses are dropped, active ones kept`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()

        try insert([
            // Kratom's acute curve is ~6.5 h — long finished.
            DoseEntry(
                substance: "Kratom",
                amount: 1,
                unit: "g",
                route: .oral,
                timestamp: Date.now.addingTimeInterval(-20 * 3_600),
            ),
            DoseEntry(
                substance: "Caffeine",
                amount: 200,
                unit: "mg",
                route: .oral,
                timestamp: Date.now.addingTimeInterval(-30 * 60),
            ),
        ], into: container)

        ActiveSessionManager.shared.recoverSession(container: container)

        #expect(ActiveSessionManager.shared.activeEntries.count == 1)
        #expect(ActiveSessionManager.shared.activeEntries.first?.snapshot.substance == "Caffeine")
    }

    /// Membership, not expiry: a dose with no acute curve on any route is one
    /// ``ActiveSessionManager/resolveDuration(substance:entry:)`` declined to
    /// model, and admitting it would open an "active session" counting down a
    /// curve the app deliberately refuses to draw. The journal still renders it
    /// (as a marker, or via the half-life tier) — the live session is a narrower
    /// claim than the timeline.
    ///
    /// Note this is *not* the same as "long-acting": Memantine resolves a real
    /// ~18 h acute profile from its winning source and legitimately joins the
    /// session. Only a substance with no duration rows at all is excluded.
    @Test
    func `A dose with no modeled curve never joins the live session`() throws {
        ActiveSessionManager.shared.clearSession()
        let durationless = try #require(SubstanceLibrary.resolveFull("Omega-3 Fatty Acids"))
        #expect(durationless.timelineDuration(for: .oral) == nil)

        let container = try makeContainer()
        try insert([
            DoseEntry(
                substance: durationless.name,
                amount: 2_000,
                unit: "mg",
                route: .oral,
                timestamp: Date.now.addingTimeInterval(-60 * 60),
            ),
            DoseEntry(
                substance: "Caffeine",
                amount: 200,
                unit: "mg",
                route: .oral,
                timestamp: Date.now.addingTimeInterval(-60 * 60),
            ),
        ], into: container)

        ActiveSessionManager.shared.recoverSession(container: container)

        #expect(ActiveSessionManager.shared.activeEntries.count == 1)
        #expect(ActiveSessionManager.shared.activeEntries.first?.snapshot.substance == "Caffeine")
    }

    /// The counterpart to the above, and the reason the `pruneCompleted` doc
    /// distinguishes the two: a long-acting med with a real (if long) acute
    /// profile *is* a live-session member. Memantine at ~18 h was in the
    /// reported session and should have been on the card.
    @Test
    func `A long-acting med with a real acute profile does join the live session`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()

        try insert([
            DoseEntry(
                substance: "Memantine",
                amount: 20,
                unit: "mg",
                route: .oral,
                timestamp: Date.now.addingTimeInterval(-60 * 60),
            ),
        ], into: container)

        ActiveSessionManager.shared.recoverSession(container: container)

        #expect(ActiveSessionManager.shared.activeEntries.count == 1)
        #expect(ActiveSessionManager.shared.hasActiveSession)
    }

    @Test
    func `Recovery is a no-op once a session is already tracked`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()

        let entry = DoseEntry(substance: "Caffeine", amount: 200, unit: "mg", route: .oral)
        try insert([entry], into: container)
        ActiveSessionManager.shared.addDose(
            entry: entry,
            substance: SubstanceLibrary.resolveFull("Caffeine"),
            tint: .neutral,
            allColors: [],
        )
        #expect(ActiveSessionManager.shared.activeEntries.count == 1)

        ActiveSessionManager.shared.recoverSession(container: container)

        #expect(ActiveSessionManager.shared.activeEntries.count == 1)
        ActiveSessionManager.shared.clearSession()
    }

    @Test
    func `Refreshing from the store adds, edits, and deletes doses on an already-tracked session`() throws {
        ActiveSessionManager.shared.clearSession()
        defer { ActiveSessionManager.shared.clearSession() }
        let container = try makeContainer()
        let context = ModelContext(container)
        let now = Date.now

        let initial = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: now.addingTimeInterval(-30 * 60),
        )
        context.insert(initial)
        try context.save()

        ActiveSessionManager.shared.recoverSession(container: container)
        #expect(ActiveSessionManager.shared.activeEntries.count == 1)

        // A dose synced in from another device joins the already-running session.
        let synced = DoseEntry(
            substance: "Kratom",
            amount: 2,
            unit: "g",
            route: .oral,
            timestamp: now.addingTimeInterval(-15 * 60),
        )
        context.insert(synced)
        try context.save()

        ActiveSessionManager.shared.refreshFromStore(container: container)
        #expect(ActiveSessionManager.shared.activeEntries.count == 2)
        #expect(ActiveSessionManager.shared.activeEntries.map(\.snapshot.substance) == ["Caffeine", "Kratom"])

        // Editing an active dose in the store updates its tracked snapshot.
        initial.amount = 200
        try context.save()

        ActiveSessionManager.shared.refreshFromStore(container: container)
        let updatedCaffeine = try #require(ActiveSessionManager.shared.activeEntries.first { $0.snapshot.id == initial.id })
        #expect(updatedCaffeine.snapshot.amount == 200)

        // Deleting all active doses clears the live session.
        context.delete(initial)
        context.delete(synced)
        try context.save()

        ActiveSessionManager.shared.refreshFromStore(container: container)
        #expect(ActiveSessionManager.shared.activeEntries.isEmpty)
        #expect(!ActiveSessionManager.shared.hasActiveSession)
    }

    // MARK: - Current session

    /// A session of one Caffeine dose at `offset` seconds from now.
    private func session(at offset: TimeInterval, in context: ModelContext) -> Session {
        let timestamp = Date.now.addingTimeInterval(offset)
        let session = Session(startDate: timestamp)
        let entry = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: timestamp)
        context.insert(session)
        context.insert(entry)
        entry.session = session
        return session
    }

    @Test
    func `With nothing running, the current session is the latest that has started`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()
        let context = ModelContext(container)
        let past = session(at: -20 * 3_600, in: context)
        _ = session(at: 30 * 3_600, in: context)
        _ = session(at: 60 * 3_600, in: context)
        try context.save()

        #expect(ActiveSessionManager.shared.currentSession(in: context)?.id == past.id)
    }

    @Test
    func `A session whose doses were all deleted is never the current one`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()
        let context = ModelContext(container)
        let past = session(at: -20 * 3_600, in: context)
        let emptied = session(at: -2 * 3_600, in: context)
        try context.save()
        for dose in emptied.doses ?? [] {
            context.delete(dose)
        }
        try context.save()

        #expect(ActiveSessionManager.shared.currentSession(in: context)?.id == past.id)
    }

    @Test
    func `A session planned for later never outranks the live one`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()
        let context = ModelContext(container)
        let live = session(at: -30 * 60, in: context)
        _ = session(at: 20 * 60, in: context)
        _ = session(at: 30 * 3_600, in: context)
        try context.save()

        ActiveSessionManager.shared.recoverSession(container: container)

        #expect(ActiveSessionManager.shared.liveSession(in: context)?.id == live.id)
        #expect(ActiveSessionManager.shared.currentSession(in: context)?.id == live.id)
        ActiveSessionManager.shared.clearSession()
    }

    /// A future timestamp that stays inside the current session day even in the
    /// last 90 minutes before ``Calendar/sessionDayBoundaryHour``.
    private func laterToday(from now: Date = .now) -> Date {
        let dayStart = Calendar.current.sessionDayStart(for: now)
        let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let remaining = endOfDay.timeIntervalSince(now)
        return now.addingTimeInterval(min(90 * 60, max(5, remaining / 2)))
    }

    @Test
    func `A dose logged for later is tracked, and joins the live session at its time`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()
        let now = Date.now

        try insert([
            DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-30 * 60)),
            DoseEntry(substance: "Kratom", amount: 1, unit: "g", route: .oral, timestamp: laterToday(from: now)),
        ], into: container)

        ActiveSessionManager.shared.recoverSession(container: container)

        // Both are tracked, so the manager can publish the later one when it starts.
        #expect(ActiveSessionManager.shared.activeEntries.count == 2)
        #expect(ActiveSessionManager.shared.hasActiveSession)
        let states = ActiveSessionManager.shared.activeSubstanceStates
        #expect(states.count == 1)
        #expect(states.first?.substanceName == "Caffeine")
        ActiveSessionManager.shared.clearSession()
    }

    @Test
    func `A session with only a dose logged for later is not running yet`() throws {
        ActiveSessionManager.shared.clearSession()
        let container = try makeContainer()

        try insert([
            DoseEntry(
                substance: "Caffeine", amount: 100, unit: "mg", route: .oral,
                timestamp: laterToday(),
            ),
        ], into: container)

        ActiveSessionManager.shared.recoverSession(container: container)

        #expect(ActiveSessionManager.shared.activeEntries.count == 1)
        #expect(!ActiveSessionManager.shared.hasActiveSession)
        #expect(ActiveSessionManager.shared.activeSubstanceStates.isEmpty)
        ActiveSessionManager.shared.clearSession()
    }

    @Test
    func `A retitle names each tracked dose from its entry again`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        ActiveSessionManager.shared.clearSession()
        defer { ActiveSessionManager.shared.clearSession() }
        let container = try makeContainer()
        let context = ModelContext(container)
        let entry = DoseEntry(
            substance: "Caffeine", amount: 100, unit: "mg", route: .oral,
            timestamp: Date.now.addingTimeInterval(-30 * 60),
        )
        context.insert(entry)
        try context.save()
        ActiveSessionManager.shared.restartFromEntries([entry], allColors: [])
        let before = try #require(ActiveSessionManager.shared.activeEntries.first)
        #expect(before.snapshot.title != "No-Doz")

        // A setting the title reads, stood in for by the entry's own product
        // name: the snapshot is made again from the entry.
        entry.productName = "No-Doz"
        try context.save()
        ActiveSessionManager.shared.retitle(in: context)

        let after = try #require(ActiveSessionManager.shared.activeEntries.first)
        #expect(after.snapshot.title == "No-Doz")
        #expect(after.snapshot.id == entry.id)
        #expect(after.tint == before.tint)
        #expect(after.duration?.estimatedTotalMinutes == before.duration?.estimatedTotalMinutes)
    }
}
