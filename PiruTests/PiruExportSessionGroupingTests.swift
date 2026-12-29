import Foundation
import SwiftData
import Testing
@testable import Piru

/// A Piru file groups the log's doses and notes under their sessions from one read of each
/// table. These pin that grouping to what each session's own relationship holds.
@Suite("Export — doses and notes under their sessions")
@MainActor
struct PiruExportSessionGroupingTests {
    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
    }

    @Test
    func `Each session carries its own doses and notes in time order, and the rest stay orphans`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let sessions = (0 ..< 3).map { Session(startDate: start.addingTimeInterval(Double($0) * 86400), title: "S\($0)") }
        for session in sessions {
            context.insert(session)
        }
        // Inserted out of time order, so a grouping that kept insertion order would fail.
        for (index, offset) in [3, 1, 2, 0, 5, 4].enumerated() {
            let dose = DoseEntry(substance: "Caffeine", amount: Double(10 + index), timestamp: start.addingTimeInterval(Double(offset) * 600))
            context.insert(dose)
            dose.session = sessions[index % 2]
            let note = SessionNote(timestamp: start.addingTimeInterval(Double(offset) * 700), text: "n\(index)")
            context.insert(note)
            note.session = sessions[(index + 1) % 2]
        }
        let orphan = DoseEntry(substance: "Caffeine", amount: 99, timestamp: start)
        context.insert(orphan)
        try context.save()

        let suite = "piru.tests.export-grouping.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = try DataExportImport.makePiruFile(
            context: context, customStore: .inactiveProfile(container: container),
            settings: DataExportImport.SettingsScope(standard: defaults, appGroup: defaults, sources: nil),
        )

        #expect(file.sessions.map(\.id) == sessions.map(\.id))
        for (exported, session) in zip(file.sessions, sessions) {
            #expect(exported.doses.compactMap(\.id) == session.orderedDoses.map(\.id))
            #expect((exported.notes ?? []).map(\.id) == session.orderedNotes.map(\.id))
        }
        #expect(file.sessions[2].doses.isEmpty && (file.sessions[2].notes ?? []).isEmpty)
        #expect(file.sessions.map(\.doses.count) == [3, 3, 0])
        #expect(file.orphanDoses.compactMap(\.id) == [orphan.id])
    }
}
