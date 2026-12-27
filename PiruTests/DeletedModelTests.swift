import Foundation
import SwiftData
import Testing
@testable import Piru

/// A model deleted and saved must not reach a reader. The save detaches it:
/// `isDeleted` reads `false` again, its plain attributes answer from a snapshot,
/// and reading an enum or array attribute (`DoseEntry.route`,
/// `SessionNote.descriptors`) traps with "detached from a context without
/// resolving attribute faults". A deleted session still returns its deleted
/// doses and notes from the relationship, so the screens that kept it read them.
@MainActor
@Suite("Deleted models")
struct DeletedModelTests {
    /// An in-memory store with the full current schema. A `ModelContext` holds
    /// its container weakly, so the store carries both for the test's duration.
    private struct Store {
        let container: ModelContainer
        let context: ModelContext
    }

    private func makeStore() throws -> Store {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return Store(container: container, context: ModelContext(container))
    }

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    /// One saved session holding two caffeine doses and an observation.
    private func session(in context: ModelContext) throws -> (session: Session, doses: [DoseEntry], note: SessionNote) {
        let session = Session(startDate: base)
        context.insert(session)
        let doses = [0.0, 1.0].map { hour in
            let dose = DoseEntry(
                substance: "Caffeine", amount: 100, unit: "mg", route: .oral,
                timestamp: base.addingTimeInterval(hour * 3_600),
            )
            context.insert(dose)
            dose.session = session
            return dose
        }
        let note = SessionNote(timestamp: base, text: "Clear-headed")
        context.insert(note)
        note.session = session
        session.refreshDoseBounds()
        try context.save()
        return (session, doses, note)
    }

    @Test
    func `A model is gone once deleted, saved or not, and never before`() throws {
        let store = try makeStore()
        // No context and no store: the body-load tests build doses like this one.
        #expect(!DoseEntry(substance: "Caffeine", amount: 100, timestamp: base).isGone)

        let unsaved = DoseEntry(substance: "Caffeine", amount: 100, timestamp: base)
        store.context.insert(unsaved)
        #expect(!unsaved.isGone)

        let (session, doses, note) = try session(in: store.context)
        #expect(!session.isGone)
        #expect(!doses[0].isGone)
        #expect(!note.isGone)

        store.context.delete(doses[0])
        #expect(doses[0].isGone)
        try store.context.save()
        #expect(doses[0].isGone)
        #expect(!doses[1].isGone)
        #expect(!session.isGone)
    }

    @Test
    func `A deleted session lists none of its deleted doses and notes`() throws {
        let store = try makeStore()
        let (session, doses, _) = try session(in: store.context)
        #expect(session.orderedDoses.count == 2)
        #expect(session.orderedNotes.count == 1)

        // A screen still holds the session when it is deleted, and its doses go
        // in a later save. Deleted in one save, an arbitrary number of the doses
        // stay listed (none to all), so the two saves are what makes this exact.
        store.context.delete(session)
        try store.context.save()
        for dose in doses {
            store.context.delete(dose)
        }
        try store.context.save()

        #expect(session.orderedDoses.isEmpty)
        #expect(session.orderedNotes.isEmpty)
    }

    @Test
    func `A dose deleted before the save is left out, as one deleted and saved is`() throws {
        let store = try makeStore()
        let (session, doses, _) = try session(in: store.context)

        store.context.delete(doses[0])
        #expect(session.orderedDoses.map(\.id) == [doses[1].id])
        try store.context.save()
        #expect(session.orderedDoses.map(\.id) == [doses[1].id])
    }

    @Test
    func `The body-load model leaves out a deleted dose`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let store = try makeStore()
        let (_, doses, _) = try session(in: store.context)
        let now = base.addingTimeInterval(2 * 3_600)
        #expect(SessionBodyLoadModel.make(entries: doses, colorMap: [:], now: now).active.first?.count == 2)

        // The section rebuilds its model on its own clock from the doses it was
        // handed, so it can still hold one that was deleted since.
        store.context.delete(doses[0])
        try store.context.save()

        #expect(SessionBodyLoadModel.make(entries: doses, colorMap: [:], now: now).active.first?.count == 1)
        for dose in doses {
            store.context.delete(dose)
        }
        try store.context.save()
        #expect(SessionBodyLoadModel.make(entries: doses, colorMap: [:], now: now).isEmpty)
    }
}
