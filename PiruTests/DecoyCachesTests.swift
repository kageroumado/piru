import Foundation
import Testing
@testable import Piru

@Suite("Privacy — derived caches while the decoy shows", .serialized)
@MainActor
struct DecoyCachesTests {
    @Test
    func `Switching journals deletes every derived cache file`() throws {
        let support = try #require(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let names = [
            "timeline-strip.cache", "timeline-strip.key", "journal-derive.cache", "journal-derive.key",
            "body-levels.cache", "body-levels.key",
        ]
        for name in names {
            try Data("left behind".utf8).write(to: support.appendingPathComponent(name))
        }
        DecoyEffects.clearDerivedCaches()
        for name in names {
            #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent(name).path), "\(name)")
        }
        // The same names the device-backup flag covers: one list of caches.
        for name in names {
            #expect(DeviceBackupExclusion.cacheFilePrefixes.contains(where: name.hasPrefix), "\(name)")
        }
    }
}
