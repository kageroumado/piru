import Foundation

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
