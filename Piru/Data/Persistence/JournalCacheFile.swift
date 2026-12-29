import Foundation
import Synchronization

/// The launch caches derived from the journal, each a payload and a key file
/// in the app's Application Support: the timeline strip
/// (``TimelineStripCache``), the journal rows (``JournalDeriveCache``) and the
/// body-levels trail (``BodyLevelsTrailCache``). Each holds substance names,
/// amounts and times, so each is written as the journal's own files are:
/// sealed with them while Seal When iPhone Locks is on (``StoreSeal``).
///
/// Each is kept out of device backups whatever the journal's own files do: a
/// cache is rebuilt from the journal on any device, and it holds whichever
/// journal showed last, the decoy's included, under that journal's profile.
nonisolated enum JournalCacheFile {
    /// The start of every cache file's name.
    static let prefixes = ["timeline-strip.", "journal-derive.", "body-levels."]

    /// The folder holding every cache file.
    static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    static func url(named name: String) -> URL? {
        folder?.appendingPathComponent(name)
    }

    static func isCacheFile(_ name: String) -> Bool {
        prefixes.contains(where: name.hasPrefix)
    }

    /// Write `data` to `url` whole, with the protection the journal's files
    /// have, and out of device backups. A sealed write on a locked phone
    /// fails, and the cache then misses until the next build.
    static func write(_ data: Data, to url: URL, sealed: Bool = PrivacySettings.sealsWhenLocked()) throws {
        try data.write(to: url, options: StoreSeal.writingOptions(sealed: sealed))
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}

/// What a launch cache is valid for. Beside whatever its builder read, every
/// key names the profile whose store it was built from and that store's
/// generation at the time.
nonisolated protocol JournalCacheKey: Codable, Equatable, Sendable {
    var profileID: UUID { get }
    var storeGeneration: Int { get }
}

/// One launch cache on disk: a payload file and, beside it, a header with the
/// key and build time alone, so a miss is decided without decoding the
/// payload.
final nonisolated class JournalCacheSlot<Key: JournalCacheKey, Value: Codable & Sendable>: Sendable {
    private let name: String
    /// How old a hit may be; `nil` when the key alone decides.
    private let maxAge: TimeInterval?
    /// Bumped by ``clear()``, so a save that started before it never writes
    /// the files back.
    private let writeEpoch = Mutex(0)

    /// The files are `<name>.cache` and `<name>.key`; `name` starts with one of
    /// ``JournalCacheFile/prefixes``.
    init(name: String, maxAge: TimeInterval? = nil) {
        self.name = name
        self.maxAge = maxAge
    }

    private var url: URL? {
        JournalCacheFile.url(named: "\(name).cache")
    }

    private var headerURL: URL? {
        JournalCacheFile.url(named: "\(name).key")
    }

    func clear() throws {
        try writeEpoch.withLock { epoch in
            epoch += 1
            for file in [url, headerURL].compactMap(\.self) where FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    /// The value cached for exactly `key`, younger than the slot's age limit
    /// at `now`; `nil` otherwise. Reads and decodes on the calling thread.
    func load(matching key: Key, now: Date) -> Value? {
        guard let url, let headerURL,
              let headerData = try? Data(contentsOf: headerURL),
              let header = try? JSONDecoder().decode(Header.self, from: headerData),
              header.key == key,
              isFresh(builtAt: header.builtAt, now: now),
              let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.key == key
        else { return nil }
        return payload.value
    }

    /// Writes `value` as the cache for `key`, encoding off the main actor. The
    /// header is written after the payload, so a reader never trusts a key
    /// whose payload is still being replaced.
    ///
    /// The write is dropped when the slot was cleared since this call, or when
    /// `key` no longer describes the journal on screen: another profile shows,
    /// or its store has committed since. A save made for a profile written in
    /// the background (a dose logged for someone else) is dropped too; the
    /// slot holds the journal that shows.
    func save(_ value: Value, key: Key, builtAt: Date) {
        guard let url, let headerURL else { return }
        let epoch = writeEpoch.withLock { $0 }
        Task(name: "Save journal cache", priority: .utility) { @concurrent in
            guard let data = try? JSONEncoder().encode(Payload(key: key, builtAt: builtAt, value: value)),
                  let headerData = try? JSONEncoder().encode(Header(key: key, builtAt: builtAt)) else { return }
            self.writeEpoch.withLock { current in
                guard current == epoch,
                      key.profileID == ProfileScope.activeID,
                      key.storeGeneration == DoseLogService.storeGeneration(for: key.profileID) else { return }
                try? JournalCacheFile.write(data, to: url)
                try? JournalCacheFile.write(headerData, to: headerURL)
            }
        }
    }

    private func isFresh(builtAt: Date, now: Date) -> Bool {
        guard let maxAge else { return true }
        return now.timeIntervalSince(builtAt) < maxAge
    }

    private nonisolated struct Header: Codable {
        let key: Key
        let builtAt: Date
    }

    private nonisolated struct Payload: Codable {
        let key: Key
        let builtAt: Date
        let value: Value
    }
}
