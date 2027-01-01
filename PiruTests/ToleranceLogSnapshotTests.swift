import Foundation
import SwiftData
import Testing
@testable import Piru

/// The tolerance tool replays the shared dose log from value snapshots. A snapshot read from the
/// start of the lookback window holds what every replay keeps of the whole log's, and
/// ``ToleranceStore/logSnapshots(in:now:)`` reads it once per log revision.
@MainActor
@Suite("ToleranceStore log snapshots", .serialized)
struct ToleranceLogSnapshotTests {
    static let now = Date(timeIntervalSince1970: 1_700_000_000)
    static let cutoff = now.addingTimeInterval(-ToleranceReplay.defaultLookbackDays * 86_400)

    /// Absent from the substance library, so the tests are independent of bundled data.
    private let unknown = "ZZToleranceLogSnapshotSubstance"

    /// A snapshot's fields, comparable.
    private struct Fields: Equatable {
        let substance: String
        let dose: DoseQuantity
        let timestamp: Date
        let productName: String?
        let releaseForm: String?

        init(_ snapshot: ToleranceStore.DoseSnapshot) {
            substance = snapshot.substance
            dose = snapshot.dose
            timestamp = snapshot.timestamp
            productName = snapshot.productName
            releaseForm = snapshot.releaseForm
        }
    }

    private func entry(_ amount: Double, at timestamp: Date, route: RouteOfAdministration = .oral, isUnknownDose: Bool = false) -> DoseEntry {
        DoseEntry(substance: unknown, amount: amount, unit: "mg", route: route, timestamp: timestamp, isUnknownDose: isUnknownDose)
    }

    /// An in-memory store with the full current schema, and the container that keeps it readable.
    private func makeStore() throws -> (ModelContext, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return (ModelContext(container), container)
    }

    @Test
    func `A snapshot read from a cutoff keeps the doses at or after it, unchanged and in order`() {
        let entries = [
            entry(100, at: Self.now.addingTimeInterval(86_400)),
            entry(200, at: Self.now),
            entry(300, at: Self.now, route: .topical),
            entry(0, at: Self.now, isUnknownDose: true),
            entry(80, at: Self.cutoff),
            entry(60, at: Self.cutoff.addingTimeInterval(-1)),
            entry(40, at: Self.cutoff.addingTimeInterval(-400 * 86_400)),
        ]
        let whole = ToleranceStore.snapshots(of: entries)
        let windowed = ToleranceStore.snapshots(of: entries, since: Self.cutoff)

        #expect(whole.map(\.dose.value) == [100, 200, 80, 60, 40])
        #expect(windowed.map(Fields.init) == whole.filter { $0.timestamp >= Self.cutoff }.map(Fields.init))
        #expect(windowed.map(\.dose.value) == [100, 200, 80])
    }

    @Test
    func `One read serves a log revision, and the next revision is read again`() throws {
        let (context, container) = try makeStore()
        defer { withExtendedLifetime(container) {} }
        let store = ToleranceStore()
        let recent = entry(200, at: Self.now.addingTimeInterval(-3_600))
        DoseLogService.shared.logBatch(
            [(recent, nil), (entry(40, at: Self.cutoff.addingTimeInterval(-86_400)), nil)], colors: [], in: context,
        )

        let first = store.logSnapshots(in: context, now: Self.now)
        let direct = ToleranceStore.snapshots(of: DoseLogEntries.shared.entries(in: context), since: Self.cutoff)
        #expect(first.map(Fields.init) == direct.map(Fields.init))
        #expect(first.map(\.dose.value) == [200])

        // A later clock is served by the same read: its replays drop what has left the window.
        recent.amount = 250
        #expect(store.logSnapshots(in: context, now: Self.now.addingTimeInterval(3_600)).map(\.dose.value) == [200])
        // An earlier clock reaches further back than the read did.
        #expect(store.logSnapshots(in: context, now: Self.now.addingTimeInterval(-2 * 86_400)).map(\.dose.value) == [250, 40])

        DoseLogService.shared.log(entry(100, at: Self.now.addingTimeInterval(-60)), in: context)
        #expect(store.logSnapshots(in: context, now: Self.now).map(\.dose.value) == [100, 250])
    }

    @Test
    func `Another store's log is read on its own`() throws {
        let (first, firstContainer) = try makeStore()
        let (second, secondContainer) = try makeStore()
        defer { withExtendedLifetime((firstContainer, secondContainer)) {} }
        let store = ToleranceStore()
        DoseLogService.shared.log(entry(200, at: Self.now.addingTimeInterval(-3_600)), in: first)
        DoseLogService.shared.log(entry(300, at: Self.now.addingTimeInterval(-7_200)), in: second)

        #expect(store.logSnapshots(in: first, now: Self.now).map(\.dose.value) == [200])
        #expect(store.logSnapshots(in: second, now: Self.now).map(\.dose.value) == [300])
    }
}
