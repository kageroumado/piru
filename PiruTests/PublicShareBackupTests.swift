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

    private static func share(sessionID: UUID, host: String = PublicShareServer.piru.name) -> PublishedShare {
        PublishedShare(
            sessionID: sessionID, shareID: "AAECAwQFBgcICQoL", host: host,
            keyData: Data(repeating: 1, count: 32), manageTokenData: Data(repeating: 2, count: 32),
            state: .revoking, createdAt: day, updatedAt: day.addingTimeInterval(60),
            expiresAt: day.addingTimeInterval(86400), timeMode: .clock, includeNotes: true, includeBackgroundMeds: true,
            includeHeartRate: true, autoUpdateWhileLive: true, titleMode: .custom, customTitle: "A night in",
            contentDigest: Data(repeating: 3, count: 32),
        )
    }

    /// A journal with one session and a link to it on `host`.
    private static func journal(
        in directory: ProfileDirectory, host: String = PublicShareServer.piru.name,
    ) throws -> (ModelContext, PublishedShare) {
        try journal(in: directory.activeContainer.mainContext, host: host)
    }

    private static func journal(in context: ModelContext, host: String = PublicShareServer.piru.name) throws -> (ModelContext, PublishedShare) {
        let session = Session(startDate: day)
        context.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: day)
        dose.session = session
        context.insert(dose)
        let share = share(sessionID: session.id, host: host)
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
        try Self.restoreSealed(data, into: target)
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
        try Self.restoreSealed(data, into: target)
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
        try Self.restoreSealed(data, into: target)
        #expect(try target.activeContainer.mainContext.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
    }

    // MARK: Where a restored link may come from

    @Test
    func `A file not sealed with this device's own key restores no link, whatever it carries`() throws {
        let (source, _) = try makeScratchProfileDirectory()
        let (context, _) = try Self.journal(in: source)
        let data = try DataExportImport.exportBackupJSON(context: context, directory: source, forSealedBackup: true)
        #expect(try JSONDecoder().decode(PiruFile.self, from: data).publishedShares?.count == 1)

        let (target, _) = try makeScratchProfileDirectory()
        let journal = target.activeContainer.mainContext
        try BackupManager.shared.apply(plaintext: data, strategy: .merge, context: journal, directory: target)
        try BackupFileImport.importJSON(data, context: journal, directory: target)
        #expect(try journal.fetchCount(FetchDescriptor<Session>()) == 1)
        #expect(try journal.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
    }

    @Test
    func `A sealed backup's link on a share server this device never chose is not restored`() throws {
        let (source, _) = try makeScratchProfileDirectory()
        let (context, _) = try Self.journal(in: source, host: "shares.example.org")
        let data = try DataExportImport.exportBackupJSON(context: context, directory: source, forSealedBackup: true)

        let (target, _) = try makeScratchProfileDirectory()
        try Self.restoreSealed(data, into: target)
        #expect(try target.activeContainer.mainContext.fetchCount(FetchDescriptor<PublishedShare>()) == 0)
    }

    @Test
    func `A link made after the restore is not restored, and one changed after it is restored as changed now`() throws {
        let (source, _) = try makeScratchProfileDirectory()
        let (context, share) = try Self.journal(in: source)
        share.updatedAt = .now.addingTimeInterval(365 * 86400)
        try context.save()
        let changedLater = try DataExportImport.exportBackupJSON(context: context, directory: source, forSealedBackup: true)
        share.createdAt = share.updatedAt
        try context.save()
        let madeLater = try DataExportImport.exportBackupJSON(context: context, directory: source, forSealedBackup: true)

        let (target, _) = try makeScratchProfileDirectory()
        let journal = target.activeContainer.mainContext
        try Self.restoreSealed(madeLater, into: target)
        #expect(try journal.fetchCount(FetchDescriptor<Session>()) == 1)
        #expect(try journal.fetchCount(FetchDescriptor<PublishedShare>()) == 0)

        try Self.restoreSealed(changedLater, into: target)
        let restored = try #require(try journal.fetch(FetchDescriptor<PublishedShare>()).first)
        #expect(restored.createdAt == Self.day)
        #expect(restored.updatedAt <= .now)
    }

    @Test
    func `A live link is not restored for a session that already has a live link`() throws {
        let (source, _) = try makeScratchProfileDirectory()
        let (context, share) = try Self.journal(in: source)
        share.state = .live
        try context.save()
        let data = try DataExportImport.exportBackupJSON(context: context, directory: source, forSealedBackup: true)

        let (target, _) = try makeScratchProfileDirectory()
        let journal = target.activeContainer.mainContext
        let held = Self.share(sessionID: share.sessionID)
        held.shareID = "DAECAwQFBgcICQoL"
        held.state = .live
        journal.insert(held)
        try journal.save()
        try Self.restoreSealed(data, into: target)
        #expect(try journal.fetch(FetchDescriptor<PublishedShare>()).map(\.shareID) == [held.shareID])

        // Once the journal's own link is being revoked, the session has no live link to keep.
        held.state = .revoking
        try journal.save()
        try Self.restoreSealed(data, into: target)
        #expect(try Set(journal.fetch(FetchDescriptor<PublishedShare>()).map(\.shareID)) == [held.shareID, share.shareID])
    }

    /// Restores `data` as the bytes this device's own backup key opened.
    private static func restoreSealed(_ data: Data, into directory: ProfileDirectory) throws {
        try BackupManager.shared.apply(
            plaintext: data, strategy: .merge, context: directory.activeContainer.mainContext, directory: directory,
            sealedWithOwnKey: true,
        )
    }

    // MARK: A profile's journal deleted

    @Test
    func `A profile's journal is read for its links before its store is deleted, open or not`() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("profile-dir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.profile-dir.\(UUID().uuidString)"))
        let read = ReadLinks()
        func directory() -> ProfileDirectory {
            let directory = ProfileDirectory(
                directory: dir, defaults: defaults, identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
                opener: { _, url in StoreRecovery.openContainer(at: url).container }, unpairing: { _ in },
                journalWillBeDeleted: { context in
                    read.ids += ((try? context.fetch(FetchDescriptor<PublishedShare>())) ?? []).map(\.shareID)
                },
            )
            directory.openActiveStore()
            return directory
        }

        // Open in this directory.
        let first = directory()
        let alice = try first.addProfile(name: "Alice")
        _ = try Self.journal(in: #require(first.container(for: alice.id, writable: true)).mainContext)
        try first.deleteProfile(id: alice.id)
        #expect(read.ids == ["AAECAwQFBgcICQoL"])

        // The decoy journal.
        let decoy = try first.addDecoyProfile()
        _ = try Self.journal(in: #require(first.decoyContainer()).mainContext)
        #expect(try first.removeDecoyJournal() == [decoy.id])
        #expect(read.ids.count == 2)

        // Never opened by the directory that deletes it.
        let bob = try first.addProfile(name: "Bob")
        _ = try Self.journal(in: #require(first.container(for: bob.id, writable: true)).mainContext)
        try directory().deleteProfile(id: bob.id)
        #expect(read.ids.count == 3)
    }
}

/// The share ids a profile's journal held when it was read before its deletion.
@MainActor
private final class ReadLinks {
    var ids: [String] = []
}
