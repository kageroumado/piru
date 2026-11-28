import Foundation
import os

/// Which journal each generation of the watch's quick log belonged to, and
/// the watch doses waiting for a journal that is not the one bound.
///
/// The watch logs from the last manifest it was sent. When another journal
/// takes the watch over (the decoy journal, or the way back), the generation
/// advances, so a dose made from the previous list can be told apart: it is
/// held here for its own journal and logged when that journal is bound again.
/// It never lands in the journal on screen.
nonisolated enum WatchJournalBinding {
    static let boundJournalKey = "watchSync.boundJournal"
    static let generationOwnersKey = "watchSync.generationOwners"

    /// Record that `journal` is the one the watch logs into now. `true` when
    /// it is another journal than last time, in which case the generation was
    /// advanced.
    @discardableResult
    static func note(_ journal: UUID, defaults: UserDefaults = .standard) -> Bool {
        let previous = defaults.string(forKey: boundJournalKey).flatMap(UUID.init(uuidString:))
        defaults.set(journal.uuidString, forKey: boundJournalKey)
        guard let previous, previous != journal else { return false }
        var owners = defaults.dictionary(forKey: generationOwnersKey) as? [String: String] ?? [:]
        owners[String(JournalResetGeneration.current(in: defaults))] = previous.uuidString
        let next = JournalResetGeneration.advanceForJournalChange(in: defaults)
        owners[String(next)] = journal.uuidString
        defaults.set(owners, forKey: generationOwnersKey)
        return true
    }

    /// The journal the watch logged into under `generation`, when a journal
    /// change recorded it.
    static func journal(ofGeneration generation: Int, defaults: UserDefaults = .standard) -> UUID? {
        (defaults.dictionary(forKey: generationOwnersKey) as? [String: String])?[String(generation)]
            .flatMap(UUID.init(uuidString:))
    }

    // MARK: - Held doses

    private struct Held: Codable {
        var journal: UUID
        var payload: WatchDosePayload
    }

    /// Beside the stores, under the same protection, and out of device
    /// backups: a held dose names what the stores name.
    static var holdFileURL: URL {
        ProfileRegistry.containerURL.appendingPathComponent("held-watch-doses.json")
    }

    static func hold(_ payload: WatchDosePayload, for journal: UUID, in file: URL = holdFileURL) {
        var held = load(file)
        guard !held.contains(where: { $0.payload.id == payload.id }) else { return }
        held.append(Held(journal: journal, payload: payload))
        save(held, to: file)
    }

    /// The doses held for `journal`, removed from the hold.
    static func takeHeld(for journal: UUID, from file: URL = holdFileURL) -> [WatchDosePayload] {
        let held = load(file)
        let mine = held.filter { $0.journal == journal }
        guard !mine.isEmpty else { return [] }
        save(held.filter { $0.journal != journal }, to: file)
        return mine.map(\.payload)
    }

    private static func load(_ file: URL) -> [Held] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Held].self, from: data)) ?? []
    }

    private static func save(_ held: [Held], to file: URL) {
        guard !held.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        do {
            try JSONEncoder().encode(held).write(to: file, options: .atomic)
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            Logger.watchSync.error("Held watch doses not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
