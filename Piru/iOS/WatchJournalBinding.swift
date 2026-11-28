import Foundation
import os

/// Which journal each generation of the watch's quick log belonged to, and
/// the watch doses waiting for a journal that cannot take them now.
///
/// The watch logs from the last manifest it was sent. When another journal
/// takes the watch over (the decoy journal, or the way back), the generation
/// advances, so a dose made from the previous list can be told apart: it is
/// held here for its own journal and logged when that journal is bound again.
/// It never lands in the journal on screen. A dose that arrives while the
/// journal is sealed on a locked phone waits here the same way.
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

    /// The App Group container: held doses sit beside the stores, one file
    /// each, named `held-watch-<journal>-<dose>.json`, out of device backups.
    static var holdFolderURL: URL {
        ProfileRegistry.containerURL
    }

    private static func prefix(for journal: UUID) -> String {
        "held-watch-\(journal.uuidString.lowercased())-"
    }

    /// Hold `payload` for `journal`. One file per dose, so holding never
    /// reads what is already held: on a locked phone that could not be read.
    ///
    /// With the journal sealed (`sealed`) the file is written
    /// `completeUnlessOpen`: it can be made while the phone is locked, and
    /// once closed it is ciphertext until the unlock.
    static func hold(
        _ payload: WatchDosePayload, for journal: UUID, in folder: URL = holdFolderURL,
        sealed: Bool = PrivacySettings.sealsWhenLocked(),
    ) {
        let file = folder.appendingPathComponent("\(prefix(for: journal))\(payload.id.uuidString.lowercased()).json")
        do {
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
                if sealed { options.insert(.completeFileProtectionUnlessOpen) }
            #endif
            try JSONEncoder().encode(payload).write(to: file, options: options)
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            Logger.watchSync.error("Held watch dose not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The files holding doses for `journal`.
    static func heldFiles(for journal: UUID, in folder: URL = holdFolderURL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix(for: journal)) }.sorted().map(folder.appendingPathComponent)
    }

    /// The doses held for `journal`, removed from the hold. A file that
    /// cannot be read yet (the phone is locked) stays where it is.
    static func takeHeld(for journal: UUID, from folder: URL = holdFolderURL) -> [WatchDosePayload] {
        heldFiles(for: journal, in: folder).compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let payload = try? JSONDecoder().decode(WatchDosePayload.self, from: data) else { return nil }
            try? FileManager.default.removeItem(at: file)
            return payload
        }
    }
}
