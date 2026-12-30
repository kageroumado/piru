import Foundation

extension SubstanceStore {
    /// One read of the bundled database file from start to end, off the main actor.
    ///
    /// The store reads its name, alias and product indexes on the main actor when it opens. On a
    /// phone that has just restarted the file is not in memory and the flash is busy, so each of
    /// those reads can wait seconds, and iOS ends an app whose first frame takes 45 s
    /// (0x8BADF00D, scene-create). Read through first, the file is in the system's cache, and the
    /// open on the main actor costs only its own work.
    private static let fileReadThrough: Task<Void, Never> = {
        let url = bundledSubstancesDBURL()
        return Task(name: "Read substance database", priority: .userInitiated) { @concurrent in
            readThrough(url)
        }
    }()

    /// Starts reading the database file in the background. Called first thing at launch, so the
    /// read is under way before any view asks for a substance.
    static func beginLoading() {
        _ = fileReadThrough
    }

    /// Opens the store once its file is read and waits for the batch catalog. The way into the
    /// store from any async path that resolves substances: awaiting `shared.ensureAllLoaded()`
    /// opens the store before the `await`, on the main actor, against a file that may not be read
    /// yet.
    static func loaded() async {
        await fileReadThrough.value
        await shared.ensureAllLoaded()
    }

    private nonisolated static func readThrough(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {}
    }
}
