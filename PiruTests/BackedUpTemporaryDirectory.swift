import Foundation

extension FileManager {
    /// A scratch root whose files device backups include unless a test excludes them. macOS leaves
    /// its temporary folder out of every backup, so there it is a folder in Application Support.
    var backedUpTemporaryDirectory: URL {
        #if os(macOS)
            let root = urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("tests")
            try? createDirectory(at: root, withIntermediateDirectories: true)
            return root
        #else
            temporaryDirectory
        #endif
    }
}
