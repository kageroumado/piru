import CryptoKit
import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Piru

/// The demo journal is on screen and the person taps around in it: sync,
/// backups, sharing, check-ins and a profile switch each run the way the app
/// runs them then, and none of them carries a demo row out or files the demo
/// as the person's store. Each test also runs its path once over real data, so
/// a path that carries nothing at all can't pass.
@MainActor
@Suite("Demo journal stays out of real data")
struct DemoJournalIsolationTests {
    private func demoContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(DemoJournal.storeName, isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    private func log(_ substance: String, in container: ModelContainer) throws {
        container.mainContext.insert(DoseEntry(substance: substance, amount: 10))
        try container.mainContext.save()
    }

    // MARK: - Sync

    /// One device on the fake relay, syncing `container`.
    private final class Device {
        let identity: SyncIdentity
        let container: ModelContainer
        let engine: SyncEngine
        let transport: SyncRelayTransport

        init(_ identity: SyncIdentity, container: ModelContainer, journal: UUID, membership: SyncMembership, relay: FakeRelay) throws {
            self.identity = identity
            self.container = container
            engine = try SyncEngine(
                container: container, state: SyncStateStore(url: nil), codec: identity.codec,
                membership: membership, journal: journal, device: identity.device,
            )
            var transport = SyncRelayTransport(base: relay.base, identity: identity, membership: membership)
            transport.session = RelayStub.session()
            transport.held = SyncRelayHeldItems()
            transport.clockOffset = SyncRelayClockOffset()
            self.transport = transport
        }

        var mailbox: String {
            transport.mailbox
        }

        func pass(now: Int64) async throws {
            try engine.captureLocalChanges(now: now)
            try await sendOutbox()
            let arrived = try await transport.incoming()
            var replies: [SyncReply] = []
            for item in arrived {
                replies += try engine.receive(item.envelope, now: now)
            }
            try await transport.acknowledge(arrived.map(\.id))
            for reply in replies {
                try await transport.send(reply.envelope, to: [reply.to])
            }
            try await sendOutbox()
        }

        private func sendOutbox() async throws {
            let others = engine.membership.devices.keys.filter { $0 != identity.device }.sorted()
            for item in try engine.outbox() {
                try await transport.send(item.envelope, to: others)
                try engine.acknowledge(sequence: item.sequence)
            }
        }

        func substances() throws -> [String] {
            try ModelContext(container).fetch(FetchDescriptor<DoseEntry>()).map(\.substance).sorted()
        }
    }

    @Test
    func `Sync runs over the person's own store while the demo shows, and the other device gets only real doses`() async throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = try #require(directory.openedActiveContainer)
        let demo = try demoContainer()
        directory.showDemo(demo)

        // The store the launch hands sync when the store on screen changes.
        let opened = try #require(directory.openedActiveContainer)
        #expect(opened === demo)
        let synced = try #require(AppLaunch.syncedJournal(opened: opened, directory: directory))
        #expect(synced === own)
        #expect(directory.syncContainer === own)

        // Sync is running over that store, with a second device on the journal.
        let relay = FakeRelay()
        let owner = UUID(), journal = UUID()
        let one = try SyncIdentity.load(from: InMemorySecretStorage())
        let two = try SyncIdentity.load(from: InMemorySecretStorage())
        var membership = SyncMembership(owner: owner)
        membership.devices[one.device] = one.member(person: owner)
        membership.devices[two.device] = two.member(person: owner)
        let phone = try Device(one, container: synced, journal: journal, membership: membership, relay: relay)
        let other = try Device(
            two,
            container: ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
            ),
            journal: journal, membership: membership, relay: relay,
        )
        let now: Int64 = 1_800_000_000_000
        var rounds = 0
        func passUntilQuiet() async throws {
            let start = rounds
            repeat {
                rounds += 1
                try await phone.pass(now: now + Int64(rounds))
                try await other.pass(now: now + Int64(rounds))
            } while rounds - start < 20 && !(relay.items(in: phone.mailbox).isEmpty && relay.items(in: other.mailbox).isEmpty)
        }
        // The two devices have caught up with each other, as they had long before the demo.
        try await phone.transport.send(phone.engine.startReconciliation(with: two.device, now: now), to: [two.device])
        try await other.transport.send(other.engine.startReconciliation(with: one.device, now: now), to: [one.device])
        try await passUntilQuiet()

        // Doses logged in the demo, and real ones that arrive meanwhile (the Watch, a shortcut).
        try log("Caffeine", in: own)
        try log("Demo Ketamine", in: demo)
        try log("Demo Sertraline", in: demo)
        try log("Tea", in: own)
        try await passUntilQuiet()

        let received = try other.substances()
        #expect(received == ["Caffeine", "Tea"])
        let kept = try demo.mainContext.fetch(FetchDescriptor<DoseEntry>()).map(\.substance).sorted()
        #expect(kept == ["Demo Ketamine", "Demo Sertraline"])
    }

    // MARK: - Backups

    @Test
    func `An automatic backup over the demo leaves the sealed copy as it was`() async throws {
        let fixture = try LensFixture()
        let own = try #require(fixture.directory.openedActiveContainer)
        try log("Ketamine", in: own)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sealed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sealedFile = folder.appendingPathComponent(BackupManager.backupFilename)
        let sealLog = BackupManagerSealedCopyTests.SealLog()
        let key = SymmetricKey(size: .bits256)
        let sealer = BackupManager.AutomaticSealer(
            seal: { plaintext in
                sealLog.sealed.withLock { $0.append(plaintext) }
                return try BackupCrypto.encrypt(plaintext, deviceKey: key)
            },
            identity: { "test-key" },
            kind: { .passphrase },
        )
        let manager = BackupManager(
            defaults: fixture.defaults, directory: fixture.directory, localBackup: sealedFile, sealer: sealer, minInterval: 0,
        )
        try await manager.setDeviceBackupChoice(.encryptedBackup, context: own.mainContext)
        let sealed = try Data(contentsOf: sealedFile)
        let seals = sealLog.sealed.withLock { $0.count }
        #expect(seals > 0)

        // The real journal changes, so a backup would have something to write;
        // the screen, and so the context the app's backup runs on, is the demo.
        try log("MDMA", in: own)
        let demo = try demoContainer()
        try log("Demo Ketamine", in: demo)
        fixture.directory.showDemo(demo)
        await manager.runAutomaticBackup(context: demo.mainContext)
        #expect(try Data(contentsOf: sealedFile) == sealed)
        #expect(sealLog.sealed.withLock { $0.count } == seals)
        await #expect(throws: (any Error).self) { _ = try await manager.sealedBackup(context: demo.mainContext) }

        // Back in the real journal, the next backup takes the MDMA dose.
        fixture.directory.hideDemo()
        await manager.runAutomaticBackup(context: own.mainContext)
        #expect(sealLog.sealed.withLock { $0.count } == seals + 1)
        #expect(try Data(contentsOf: sealedFile) != sealed)
    }

    // MARK: - Sharing

    @Test
    func `A demo session cannot be prepared for sharing`() async throws {
        let demo = try demoContainer()
        let session = Session(startDate: .now.addingTimeInterval(-3_600))
        demo.mainContext.insert(session)
        let dose = DoseEntry(substance: "Demo Ketamine", amount: 50)
        demo.mainContext.insert(dose)
        dose.session = session
        try demo.mainContext.save()

        do {
            _ = try await ShareSender.prepare(session: session, to: [])
            Issue.record("A demo session was prepared for sharing")
        } catch SessionSharingError.demoJournal {
            // Refused before anything is read or sealed.
        } catch {
            Issue.record("Refused for another reason first: \(error)")
        }
    }

    // MARK: - Notifications

    @Test
    func `A demo session schedules no check-ins, and a real one does`() async throws {
        let defaults = try #require(UserDefaults(suiteName: "DemoJournalIsolationTests.\(UUID().uuidString)"))
        defaults.set(true, forKey: "notificationTypeEnabled_\(NotificationType.checkIn.rawValue)")
        let center = CheckInReplacementTests.RecordingCenter()

        let demo = try demoContainer()
        let demoSession = Session(startDate: .now.addingTimeInterval(-10 * 60))
        demo.mainContext.insert(demoSession)
        demoSession.checkInIntervalMinutes = CheckInScheduler.Cadence.everyHour.storedMinutes
        await CheckInScheduler.sync(session: demoSession, center: center, defaults: defaults).value
        #expect(center.identifiers(of: demoSession).isEmpty)

        let real = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let realSession = Session(startDate: .now.addingTimeInterval(-10 * 60))
        real.mainContext.insert(realSession)
        realSession.checkInIntervalMinutes = CheckInScheduler.Cadence.everyHour.storedMinutes
        await CheckInScheduler.sync(session: realSession, center: center, defaults: defaults).value
        #expect(!center.identifiers(of: realSession).isEmpty)
    }

    // MARK: - Profile switches

    @Test
    func `A profile switch while the demo shows files the person's own store, never the demo`() throws {
        let (directory, dir) = try makeScratchProfileDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = try #require(directory.openedActiveContainer)
        let owner = directory.activeProfileID
        let other = try directory.addProfile(name: "Ely")
        let demo = try demoContainer()
        directory.showDemo(demo)

        let opened = try #require(directory.activate(other.id))
        #expect(opened !== demo)
        #expect(!directory.showsDemo)
        #expect(directory.journalContainer === opened)
        #expect(directory.container(for: owner, writable: true) === own)
        #expect(directory.syncContainer === own)

        let back = try #require(directory.activate(owner))
        #expect(back === own)
    }
}
