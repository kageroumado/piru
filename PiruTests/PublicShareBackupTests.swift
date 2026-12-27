import Foundation
import SwiftData
import Testing
@testable import Piru

/// A public link's row holds the key that opens it and the token that manages it. It syncs to
/// the owner's own devices and travels in a sealed backup; it never reaches a linked person
/// and never a file written in the clear.
@Suite("Public links: sync, backup and export")
@MainActor
struct PublicShareBackupTests {
    private static let day = Date(timeIntervalSince1970: 1_790_000_000)

    private static func share(sessionID: UUID) -> PublishedShare {
        PublishedShare(
            sessionID: sessionID, shareID: "AAECAwQFBgcICQoL", host: "shares.example.org",
            keyData: Data(repeating: 1, count: 32), manageTokenData: Data(repeating: 2, count: 32),
            state: .revoking, createdAt: day, updatedAt: day.addingTimeInterval(60),
            expiresAt: day.addingTimeInterval(86400), timeMode: .clock, includeNotes: true, includeBackgroundMeds: true,
            includeHeartRate: true, autoUpdateWhileLive: true, titleMode: .custom, customTitle: "A night in",
            contentDigest: Data(repeating: 3, count: 32),
        )
    }

    /// A journal with one session and a link to it.
    private static func journal(in directory: ProfileDirectory) throws -> (ModelContext, PublishedShare) {
        let context = directory.activeContainer.mainContext
        let session = Session(startDate: day)
        context.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: day)
        dose.session = session
        context.insert(dose)
        let share = share(sessionID: session.id)
        context.insert(share)
        try context.save()
        return (context, share)
    }

    @Test
    func `A link is the owner's alone: it syncs between their devices and never to a linked person`() {
        #expect(SyncStore.recordTypes.contains { $0.syncType == PublishedShare.syncType })
        #expect(!SyncMembership.linkedRecordTypes.contains(PublishedShare.syncType))
        #expect(PublishedShare.syncType == "publishedShare")
    }

    @Test
    func `A sealed backup carries every field of a link, and a restore takes it back without following its session`() throws {
        let (source, _) = try makeScratchProfileDirectory()
        let (context, share) = try Self.journal(in: source)
        let data = try DataExportImport.exportBackupJSON(context: context, directory: source, forSealedBackup: true)
        let file = try JSONDecoder().decode(PiruFile.self, from: data)
        #expect(file.publishedShares?.count == 1)

        let (target, _) = try makeScratchProfileDirectory()
        try BackupManager.shared.apply(plaintext: data, strategy: .merge, context: target.activeContainer.mainContext, directory: target)
        let restored = try #require(try target.activeContainer.mainContext.fetch(FetchDescriptor<PublishedShare>()).first)
        #expect(restored.id == share.id)
        #expect(restored.sessionID == share.sessionID)
        #expect(restored.shareID == share.shareID)
        #expect(restored.host == share.host)
        #expect(restored.keyData == share.keyData)
        #expect(restored.manageTokenData == share.manageTokenData)
        #expect(restored.state == .revoking)
        #expect(restored.createdAt == share.createdAt)
        #expect(restored.updatedAt == share.updatedAt)
        #expect(restored.expiresAt == share.expiresAt)
        #expect(restored.timeMode == .clock)
        #expect(restored.includeNotes && restored.includeBackgroundMeds && restored.includeHeartRate)
        #expect(restored.titleMode == .custom)
        #expect(restored.customTitle == "A night in")
        #expect(restored.contentDigest == share.contentDigest)
        // A file decides nothing that uploads without the owner asking.
        #expect(!restored.autoUpdateWhileLive)

        // A second restore of the same file adds no second row.
        try BackupManager.shared.apply(plaintext: data, strategy: .merge, context: target.activeContainer.mainContext, directory: target)
        #expect(try target.activeContainer.mainContext.fetchCount(FetchDescriptor<PublishedShare>()) == 1)
    }

    @Test
    func `A capture for a sealed backup carries the links, and one for anything else does not`() async throws {
        let (directory, _) = try makeScratchProfileDirectory()
        let (context, _) = try Self.journal(in: directory)
        let sealed = try await DataExportImport.captureBackup(container: context.container, forSealedBackup: true)
        #expect(sealed.file.publishedShares?.count == 1)
        let plain = try await DataExportImport.captureBackup(container: context.container)
        #expect(plain.file.publishedShares == nil)
        #expect(sealed.revision != plain.revision)
    }

    @Test
    func `No file written in the clear holds a link's key, token or id`() throws {
        let (directory, _) = try makeScratchProfileDirectory()
        let (context, share) = try Self.journal(in: directory)
        let secrets = [
            share.shareID, PublicShareBase64.encode(share.keyData), share.keyData.base64EncodedString(),
            PublicShareBase64.encode(share.manageTokenData), share.manageTokenData.base64EncodedString(), "publishedShares",
        ]
        let files = try [
            DataExportImport.exportJSON(format: .piru, context: context),
            DataExportImport.exportBackupJSON(context: context, directory: directory),
            DataExportImport.encodeJSON(DataExportImport.makeBackupFile(context: context, directory: directory)),
        ]
        for data in files {
            let text = try #require(String(bytes: data, encoding: .utf8))
            for secret in secrets {
                #expect(!text.contains(secret), "\(secret)")
            }
        }
    }

    @Test
    func `A link whose parts do not have a link's shapes is not restored`() throws {
        let (source, _) = try makeScratchProfileDirectory()
        let (context, share) = try Self.journal(in: source)
        share.keyData = Data(repeating: 1, count: 31)
        try context.save()
        let data = try DataExportImport.exportBackupJSON(context: context, directory: source, forSealedBackup: true)

        let (target, _) = try makeScratchProfileDirectory()
        try BackupManager.shared.apply(plaintext: data, strategy: .merge, context: target.activeContainer.mainContext, directory: target)
        #expect(try target.activeContainer.mainContext.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
    }
}
