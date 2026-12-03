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
///
/// The binding names the decoy's profile while the decoy is bound, so it is
/// kept on this device alone (``DeviceOnlyDefaults``), beside `defaults`;
/// the generation itself stays in `defaults`.
nonisolated enum WatchJournalBinding {
    static let boundJournalKey = "watchSync.boundJournal"
    static let generationOwnersKey = "watchSync.generationOwners"
    static let resetGenerationsKey = "watchSync.resetGenerations"

    /// Record that `journal` is the one the watch logs into now. `true` when
    /// it is another journal than last time, in which case the generation was
    /// advanced.
    @discardableResult
    static func note(_ journal: UUID, defaults: UserDefaults = .standard) -> Bool {
        let store = DeviceOnlyDefaults.beside(defaults)
        let previous = store.string(forKey: boundJournalKey).flatMap(UUID.init(uuidString:))
        store.set(journal.uuidString, forKey: boundJournalKey)
        guard let previous, previous != journal else { return false }
        var owners = store.stringMap(forKey: generationOwnersKey)
        owners[String(JournalResetGeneration.current(in: defaults))] = previous.uuidString
        let next = JournalResetGeneration.advanceForJournalChange(in: defaults)
        owners[String(next)] = journal.uuidString
        store.set(owners, forKey: generationOwnersKey)
        return true
    }

    /// The journal the watch logged into under `generation`, when a journal
    /// change recorded it.
    static func journal(ofGeneration generation: Int, defaults: UserDefaults = .standard) -> UUID? {
        DeviceOnlyDefaults.beside(defaults).stringMap(forKey: generationOwnersKey)[String(generation)]
            .flatMap(UUID.init(uuidString:))
    }

    /// Record that Delete Everything emptied `deleted`'s journal and started
    /// the current generation; called right after that advance. A journal
    /// change advances the generation too, so this marker is what tells the
    /// two apart: a message made from the emptied journal's list before it is
    /// never logged. `true` when the watch's journal is the one emptied.
    ///
    /// Another profile's journal emptied leaves the watch's alone: the
    /// generation it just left is recorded as the watch's journal's, so a
    /// dose made from that list is still logged there.
    @discardableResult
    static func noteReset(of deleted: UUID, defaults: UserDefaults = .standard) -> Bool {
        let store = DeviceOnlyDefaults.beside(defaults)
        guard let bound = store.string(forKey: boundJournalKey) else { return true }
        let current = JournalResetGeneration.current(in: defaults)
        guard bound == deleted.uuidString else {
            var owners = store.stringMap(forKey: generationOwnersKey)
            owners[String(current - 1)] = bound
            store.set(owners, forKey: generationOwnersKey)
            return false
        }
        var resets = store.stringMap(forKey: resetGenerationsKey)
        resets[String(current)] = bound
        store.set(resets, forKey: resetGenerationsKey)
        return true
    }

    /// Whether Delete Everything emptied `journal` after `generation`.
    static func wasEmptied(_ journal: UUID, after generation: Int, defaults: UserDefaults = .standard) -> Bool {
        DeviceOnlyDefaults.beside(defaults).stringMap(forKey: resetGenerationsKey).contains { key, value in
            (Int(key) ?? .min) > generation && value == journal.uuidString
        }
    }

    // MARK: - Routing

    /// What becomes of a message from the watch.
    enum Route: Equatable {
        /// Logged into the bound journal now, as this message: stamped with
        /// the current generation, since its list was the bound journal's.
        case apply(WatchMessage)
        /// Held for that journal, and logged when it is bound and open.
        case hold(UUID)
        /// Made from a list no journal takes any more: refused.
        case refuse
    }

    /// Where `message` goes, decided by the journal whose list it was made
    /// from before anything else: a message is only ever logged into that
    /// journal. Made from `bound`'s list, under this generation or one before
    /// the journal switched away, it is logged now, or held for `bound` while
    /// the journal is `sealed` on a locked phone. Made from another journal's
    /// list, it is held for that journal, sealed or not. Made from a list that
    /// Delete Everything emptied since, or under a generation no journal
    /// change recorded, it is refused.
    static func route(_ message: WatchMessage, bound: UUID, sealed: Bool, defaults: UserDefaults = .standard) -> Route {
        let generation = message.journalGeneration ?? 0
        let current = JournalResetGeneration.current(in: defaults)
        let owner = generation == current ? bound : journal(ofGeneration: generation, defaults: defaults)
        guard let owner, !wasEmptied(owner, after: generation, defaults: defaults) else { return .refuse }
        guard owner == bound else { return .hold(owner) }
        if sealed { return .hold(bound) }
        var stamped = message
        stamped.journalGeneration = current
        return .apply(stamped)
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

    /// Forget `journal`, deleted with its profile: the messages held for it
    /// are deleted, and its generations are no journal's any more, so a
    /// message still on its way from one of its lists is refused.
    static func forget(_ journal: UUID, in folder: URL = holdFolderURL, defaults: UserDefaults = .standard) {
        let store = DeviceOnlyDefaults.beside(defaults)
        let owners = store.stringMap(forKey: generationOwnersKey)
        store.set(owners.filter { $0.value != journal.uuidString }, forKey: generationOwnersKey)
        for file in heldFiles(for: journal, in: folder) {
            try? FileManager.default.removeItem(at: file)
        }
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
