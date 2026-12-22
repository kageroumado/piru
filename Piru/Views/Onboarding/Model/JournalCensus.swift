import Foundation
import SwiftData

/// What the journal holds, counted for the screen that says an import arrived.
nonisolated struct JournalCensus: Equatable, Sendable {
    var doses = 0
    var notes = 0
    var substances = 0
    var since: Date?
    /// Logged names the catalog doesn't know, kept as they were written.
    var unknownNames: [String] = []

    var isEmpty: Bool {
        doses == 0 && notes == 0
    }

    @MainActor
    static func take(container: ModelContainer) async -> JournalCensus {
        var (census, names) = await count(container: container)
        await SubstanceStore.shared.ensureAllLoaded()
        census.unknownNames = names.filter { SubstanceLibrary.lookup($0) == nil }.sorted()
        return census
    }

    @DatabaseActor
    private static func count(container: ModelContainer) -> (JournalCensus, Set<String>) {
        let context = ModelContext(container)
        var census = JournalCensus()
        census.notes = (try? context.fetchCount(FetchDescriptor<SessionNote>())) ?? 0
        var doses = FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)])
        doses.propertiesToFetch = [\.substance, \.timestamp]
        let entries = (try? context.fetch(doses)) ?? []
        census.doses = entries.count
        census.since = entries.first?.timestamp
        let names = Set(entries.map(\.substance))
        census.substances = names.count
        return (census, names)
    }
}
