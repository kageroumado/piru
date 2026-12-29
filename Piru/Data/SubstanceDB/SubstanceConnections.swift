import Foundation
import GRDB
import os

/// The read-only connections ``SubstanceStore`` reads the substance database through, all opened
/// `immutable` on one file (see ``SubstanceStore/immutableSQLiteURI(for:)``), so they read
/// concurrently without taking a lock.
struct SubstanceConnections {
    /// The UI-interactive connection: the reads a tap is waiting on.
    let foreground: DatabaseQueue
    /// The connection reserved for heavy off-main batch reads, so they never queue a foreground
    /// read behind them.
    let batch: DatabaseQueue

    /// The file both connections opened: the requested one, or the bundled resource it fell back to.
    private let url: URL
    private let configuration: Configuration

    /// Opens `requested`. A database at any other URL (a test fixture) that fails to open falls back to
    /// the bundled resource; a bundled-database failure is fatal (see
    /// ``SubstanceStore/bundledSubstancesDBURL()``).
    init(url requested: URL) {
        var configuration = Configuration()
        configuration.readonly = true
        configuration.label = "piru-substances"
        #if DEBUG && !os(Android)
            PerfProbe.install(on: &configuration)
        #endif
        self.configuration = configuration
        let opened: URL
        do {
            foreground = try DatabaseQueue(path: SubstanceStore.immutableSQLiteURI(for: requested), configuration: configuration)
            opened = requested
        } catch {
            let bundleURL = SubstanceStore.bundledSubstancesDBURL()
            guard requested != bundleURL else {
                fatalError("Failed to open bundled substances DB at \(requested.path): \(error)")
            }
            Logger.substanceStore.error("Substances DB unopenable at \(requested.path, privacy: .public) (\(error.localizedDescription, privacy: .public)); falling back to bundled DB")
            do {
                foreground = try DatabaseQueue(path: SubstanceStore.immutableSQLiteURI(for: bundleURL), configuration: configuration)
            } catch {
                fatalError("Failed to open bundled substances DB at \(bundleURL.path): \(error)")
            }
            opened = bundleURL
        }
        url = opened

        // Second read-only connection for off-main batch reads. Same file, same
        // read-only config; a distinct `label` so it's identifiable in
        // Instruments / GRDB logs. Opens the file just verified openable above.
        var batchConfig = configuration
        batchConfig.label = "piru-substances-batch"
        #if DEBUG && !os(Android)
            PerfProbe.install(on: &batchConfig)
        #endif
        do {
            batch = try DatabaseQueue(path: SubstanceStore.immutableSQLiteURI(for: opened), configuration: batchConfig)
        } catch {
            fatalError("Failed to open substances batch DB at \(opened.path): \(error)")
        }
    }

    /// One more connection to the same file under `label`, or `nil` when it fails to open.
    func dedicated(label: String) -> DatabaseQueue? {
        var config = configuration
        config.label = label
        #if DEBUG && !os(Android)
            PerfProbe.install(on: &config)
        #endif
        return try? DatabaseQueue(path: SubstanceStore.immutableSQLiteURI(for: url), configuration: config)
    }
}

extension SubstanceStore {
    /// The `file:` URI that opens `url` with SQLite's `immutable=1` parameter:
    /// the file is declared unchanging, so SQLite takes no lock on it, reads no
    /// `-wal`, and creates no `-shm`. This is what keeps the substance
    /// connections out of the `0xdead10cc` suspension kill — there is no lock
    /// to be caught holding. Both files it is used on hold still: the bundled
    /// resource is immutable, and an applied update is replaced by unlink and
    /// rename, which leaves an open connection reading the old inode.
    /// Apple's SQLite is built with URI filenames enabled, so no open flag is
    /// needed. `?`, `#` and `%` in the path are percent-encoded, as the URI
    /// grammar requires.
    nonisolated static func immutableSQLiteURI(for url: URL) -> String {
        let path = url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
        return "file:\(path)?immutable=1"
    }

    /// The bundled substances DB the app shipped with. A missing resource is a
    /// build/packaging error — it is byte-identical for every install, so it
    /// can't be the device-specific launch crash; `fatalError` here asserts a
    /// true invariant (and would surface immediately in development).
    static func bundledSubstancesDBURL() -> URL {
        guard let bundleURL = Bundle.main.url(forResource: "piru-substances", withExtension: "sqlite") else {
            fatalError("Bundled piru-substances.sqlite missing from app bundle. Run `pipeline/build.sh` and add the result to the Piru target.")
        }
        return bundleURL
    }

    /// The SQLite file to open at launch: the database bundled with the app.
    static func resolveSubstancesDBURL() -> URL {
        removeDownloadedDatabaseCopy()
        return bundledSubstancesDBURL()
    }

    /// Frees the database copy a TestFlight build may have downloaded into
    /// `Documents/`, which is user-visible through file sharing.
    private static func removeDownloadedDatabaseCopy() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for name in ["piru-substances-updated.sqlite", "piru-substances-updated.manifest.json"] {
            try? FileManager.default.removeItem(at: documents.appendingPathComponent(name))
        }
    }
}
