import Foundation
import os

/// What the watch sends: a dose, or the untick of a My Meds slot.
nonisolated enum WatchMessage: Codable, Hashable, Sendable {
    case dose(WatchDosePayload)
    case untake(WatchMedUntake)

    /// The generation of the manifest it was made from.
    var journalGeneration: Int? {
        get {
            switch self {
            case let .dose(payload): payload.journalGeneration
            case let .untake(untake): untake.journalGeneration
            }
        }
        set {
            switch self {
            case var .dose(payload):
                payload.journalGeneration = newValue
                self = .dose(payload)
            case var .untake(untake):
                untake.journalGeneration = newValue
                self = .untake(untake)
            }
        }
    }

    /// Its number when it is a My Meds tick or untick (``WatchMedChange``).
    var medChange: Int? {
        switch self {
        case let .dose(payload): payload.medChange
        case let .untake(untake): untake.medChange
        }
    }

    /// The word the device log names it by.
    var kind: String {
        switch self {
        case .dose: "dose"
        case .untake: "untake"
        }
    }

    /// Names its hold file. A dose goes by its own id, so one delivered twice
    /// is held once.
    var holdID: String {
        switch self {
        case let .dose(payload): payload.id.uuidString.lowercased()
        case .untake: UUID().uuidString.lowercased()
        }
    }
}

/// Which journal each generation of the watch's quick log belonged to, and
/// the watch messages waiting for a journal that cannot take them now.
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

    // MARK: - Routing

    /// What becomes of a message from the watch.
    enum Route: Equatable {
        /// Logged into the bound journal now.
        case apply
        /// Held for that journal, and logged when it is bound and open.
        case hold(UUID)
        /// Made from a list no journal takes any more: refused.
        case refuse
    }

    /// Where `message` goes, decided by the journal whose list it was made
    /// from before anything else: a message is only ever logged into that
    /// journal. Made from `bound`'s current list, it is logged now, or held
    /// for `bound` while the journal is `sealed` on a locked phone. Made from
    /// another journal's list, it is held for that journal, sealed or not.
    /// Made from an older list of `bound`'s own, or one no journal change
    /// recorded, it is refused, since the unlock logs what it holds under the
    /// current generation.
    static func route(_ message: WatchMessage, bound: UUID, sealed: Bool, defaults: UserDefaults = .standard) -> Route {
        let generation = message.journalGeneration ?? 0
        if generation == JournalResetGeneration.current(in: defaults) {
            return sealed ? .hold(bound) : .apply
        }
        guard let owner = journal(ofGeneration: generation, defaults: defaults), owner != bound else { return .refuse }
        return .hold(owner)
    }

    // MARK: - Held messages

    /// The App Group container: held messages sit beside the stores, one
    /// file each, named `held-watch-<journal>-<arrival>-<id>.json`, out of
    /// device backups.
    static var holdFolderURL: URL {
        ProfileRegistry.containerURL
    }

    private static func prefix(for journal: UUID) -> String {
        "held-watch-\(journal.uuidString.lowercased())-"
    }

    /// Hold `message` for `journal`. One file per message, so holding never
    /// reads what is already held: on a locked phone that could not be read.
    /// The name starts with the arrival time, so they come back in the order
    /// they came: an untick after the tick it undoes.
    ///
    /// With the journal sealed (`sealed`) the file is written
    /// `completeUnlessOpen`: it can be made while the phone is locked, and
    /// once closed it is ciphertext until the unlock.
    static func hold(
        _ message: WatchMessage, for journal: UUID, in folder: URL = holdFolderURL,
        sealed: Bool = PrivacySettings.sealsWhenLocked(), arrived: Date = Date(),
    ) {
        let suffix = "-\(message.holdID).json"
        guard !heldFiles(for: journal, in: folder).contains(where: { $0.lastPathComponent.hasSuffix(suffix) }) else { return }
        let arrival = String(format: "%017.0f", arrived.timeIntervalSince1970 * 1_000_000)
        let file = folder.appendingPathComponent("\(prefix(for: journal))\(arrival)\(suffix)")
        do {
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
                if sealed { options.insert(.completeFileProtectionUnlessOpen) }
            #endif
            try JSONEncoder().encode(message).write(to: file, options: options)
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            Logger.watchSync.error("Held watch \(message.kind, privacy: .public) not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The files holding messages for `journal`, oldest first.
    static func heldFiles(for journal: UUID, in folder: URL = holdFolderURL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix(for: journal)) }.sorted().map(folder.appendingPathComponent)
    }

    /// The messages held for `journal`, oldest first, removed from the hold.
    /// A file that cannot be read yet (the phone is locked) stays where it is.
    static func takeHeld(for journal: UUID, from folder: URL = holdFolderURL) -> [WatchMessage] {
        heldFiles(for: journal, in: folder).compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let message = try? JSONDecoder().decode(WatchMessage.self, from: data) else { return nil }
            try? FileManager.default.removeItem(at: file)
            return message
        }
    }
}
