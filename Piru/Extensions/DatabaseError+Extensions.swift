import GRDB

extension DatabaseError {
    /// Whether SQLite is saying the file itself is bad — not a database, or a
    /// malformed one — as opposed to a condition of the moment (permissions,
    /// a lock, an interrupt, I/O) that a later open would not see.
    nonisolated var indicatesCorruption: Bool {
        resultCode == .SQLITE_CORRUPT || resultCode == .SQLITE_NOTADB
    }
}
