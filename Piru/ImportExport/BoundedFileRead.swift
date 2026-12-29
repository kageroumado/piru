import Foundation

/// Reads a file into memory only when it is within a size ceiling, so a
/// hostile or corrupt file can't exhaust memory before it is parsed.
nonisolated enum BoundedFileRead {
    /// The contents of `url`, or `tooLarge` thrown for a file over `maxBytes`.
    static func contents(of url: URL, atMost maxBytes: Int, tooLarge: any Error) throws -> Data {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxBytes else { throw tooLarge }
        return try Data(contentsOf: url)
    }

    /// ``contents(of:atMost:tooLarge:)`` off the caller's actor.
    @concurrent
    static func read(_ url: URL, atMost maxBytes: Int, tooLarge: any Error) async throws -> Data {
        try contents(of: url, atMost: maxBytes, tooLarge: tooLarge)
    }
}
