import Foundation
import Testing
@testable import Piru

/// What a device backup carries is every file in the App Group container but
/// those flagged out of backups, and every `UserDefaults` key. None of it may
/// say that a decoy journal exists.
@Suite("Privacy — a device backup says nothing of the decoy", .serialized)
@MainActor
struct DecoyDeviceBackupTests {
    /// Everything in `folder` a device backup would carry, by path below it.
    private func backedUp(_ folder: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        func walk(_ url: URL, _ prefix: String) throws {
            guard !DeviceBackupExclusion.isExcluded(url) else { return }
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            if isFolder.boolValue {
                for name in try FileManager.default.contentsOfDirectory(atPath: url.path) {
                    try walk(url.appendingPathComponent(name), prefix + "/" + name)
                }
            } else {
                files[prefix] = try Data(contentsOf: url)
            }
        }
        try walk(folder, "")
        return files
    }

    /// What a device restore leaves of `folder`: everything a backup
    /// carries, and nothing else.
    private func restore(_ folder: URL) throws {
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: folder.path) {
            let url = folder.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isFolder)
            if DeviceBackupExclusion.isExcluded(url) {
                try fm.removeItem(at: url)
            } else if isFolder.boolValue {
                try restore(url)
            }
        }
    }

    /// Every key and value the defaults hold, as text.
    private func defaultsText(_ defaults: UserDefaults) -> String {
        defaults.dictionaryRepresentation().map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
    }

    @Test
    func `Neither the files nor the defaults a backup carries name the decoy, its profile or its choices`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        let alice = try directory.addProfile(name: "Alice")
        let realOwner = directory.owner
        try await fixture.vault.setPasscode("111111")
        let journal = fixture.journal()
        try await journal.turnOn()
        try await journal.setPasscode("222222")
        journal.setShowsEveryLaunch(true)
        await journal.opening(.decoy)
        let decoy = try #require(directory.decoyProfile)
        // Choices the decoy keeps for itself, and a profile of its own.
        PrivacySettings.setHidesDetails(false, defaults: fixture.lens.defaults)
        PrivacySettings.setBlursAppSwitcher(false, defaults: fixture.lens.defaults)
        let decoyFriend = try directory.addProfile(name: "Sam")
        _ = directory.activate(decoyFriend.id)
        #if os(iOS)
            // The watch was the user's own journal's and is the decoy's now,
            // and Delete Everything emptied the decoy: through the fixture's
            // defaults, and through the app's own as the phone does.
            let saved = savedWatchBinding()
            defer { restore(saved) }
            for defaults in [fixture.lens.defaults, UserDefaults.standard] {
                WatchJournalBinding.note(realOwner.id, defaults: defaults)
                WatchJournalBinding.note(decoy.id, defaults: defaults)
                let bound = JournalResetGeneration.current(in: defaults)
                JournalResetGeneration.advance(in: defaults)
                #expect(WatchJournalBinding.noteReset(of: decoy.id, defaults: defaults))
                #expect(WatchJournalBinding.journal(ofGeneration: bound, defaults: defaults) == decoy.id)
                #expect(WatchJournalBinding.wasEmptied(decoy.id, after: bound, defaults: defaults))
            }
        #endif

        let decoyID = decoy.id.uuidString.lowercased()
        let carried = try backedUp(fixture.lens.folder)
        // The decoy's store, its sidecars and its people's stores are in no backup.
        #expect(!carried.keys.contains { $0.contains(decoyID) || $0.contains(decoyFriend.id.uuidString.lowercased()) })
        #expect(carried.keys.contains("/" + PiruProfile.ownerStoreFileName))
        for (path, data) in carried where path.hasSuffix(".json") {
            let text = (String(bytes: data, encoding: .utf8) ?? "").lowercased()
            #expect(!text.contains("decoy"), "\(path)")
            #expect(!text.contains(decoyID), "\(path)")
            #expect(!text.contains(decoyFriend.id.uuidString.lowercased()), "\(path)")
        }
        let profiles = try #require(try backedUp(fixture.lens.folder)["/" + ProfileRegistry.fileName])
        let listed = String(bytes: profiles, encoding: .utf8) ?? ""
        #expect(listed.contains(alice.id.uuidString))
        let stored = defaultsText(fixture.lens.defaults)
        #expect(!stored.lowercased().contains("decoy"))
        #expect(!stored.contains(decoy.id.uuidString))
        #expect(!stored.contains(decoyFriend.id.uuidString))
        // The app's standard defaults ride in the backup too.
        let standard = defaultsText(.standard)
        #expect(!standard.contains(decoy.id.uuidString))
        #expect(!standard.contains(decoyID))

        // This device still knows all of it.
        let relaunched = fixture.lens.relaunched()
        #expect(relaunched.lens == .decoy)
        #expect(relaunched.decoyProfile?.id == decoy.id)
        #expect(relaunched.activeProfileID == decoyFriend.id)
        #expect(!PrivacySettings.hidesDetails(defaults: fixture.lens.defaults))
        #expect(!PrivacySettings.blursAppSwitcher(defaults: fixture.lens.defaults))
        let again = fixture.journal(over: relaunched)
        #expect(again.showsEveryLaunch)
        #expect(again.usesPasscode)

        // The way back leaves the user's own journal as it was.
        await again.opening(.real)
        #expect(relaunched.lens == .real)
        #expect(PrivacySettings.hidesDetails(defaults: fixture.lens.defaults) == PrivacySettings.appLockEnabled(defaults: fixture.lens.defaults))
        #expect(PrivacySettings.blursAppSwitcher(defaults: fixture.lens.defaults))
    }

    #if os(iOS)
        private static let watchBindingKeys = [
            "watchSync.boundJournal", "watchSync.generationOwners", "watchSync.resetGenerations",
        ]

        /// The watch binding and generation the app's own stores hold, so a
        /// test that writes through them can put them back.
        private func savedWatchBinding() -> (binding: [String: String], generation: Any?, resetDate: Any?) {
            var binding: [String: String] = [:]
            for key in Self.watchBindingKeys {
                binding[key] = DeviceOnlyDefaults.shared.string(forKey: key)
            }
            return (
                binding,
                UserDefaults.standard.object(forKey: DefaultsKey<Int>.journalResetGeneration.name),
                UserDefaults.standard.object(forKey: DefaultsKey<Date?>.journalResetDate.name),
            )
        }

        private func restore(_ saved: (binding: [String: String], generation: Any?, resetDate: Any?)) {
            for key in Self.watchBindingKeys {
                if let value = saved.binding[key] {
                    DeviceOnlyDefaults.shared.set(value, forKey: key)
                } else {
                    DeviceOnlyDefaults.shared.removeObject(forKey: key)
                }
            }
            UserDefaults.standard.set(saved.generation, forKey: DefaultsKey<Int>.journalResetGeneration.name)
            UserDefaults.standard.set(saved.resetDate, forKey: DefaultsKey<Date?>.journalResetDate.name)
        }
    #endif

    #if os(iOS)
        @Test
        func `A watch binding an earlier build kept in the defaults moves to this device alone`() throws {
            let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let defaults = try #require(UserDefaults(suiteName: "piru.tests.watch-move.\(UUID().uuidString)"))
            let real = UUID()
            let decoy = UUID()
            defaults.set(decoy.uuidString, forKey: "watchSync.boundJournal")
            defaults.set(["3": real.uuidString, "4": decoy.uuidString], forKey: "watchSync.generationOwners")
            defaults.set(["4": decoy.uuidString], forKey: "watchSync.resetGenerations")
            defaults[.journalResetGeneration] = 4
            DeviceOnlyDefaults.pair(defaults, in: folder)
            #expect(WatchJournalBinding.journal(ofGeneration: 3, defaults: defaults) == real)
            #expect(WatchJournalBinding.journal(ofGeneration: 4, defaults: defaults) == decoy)
            #expect(WatchJournalBinding.wasEmptied(decoy, after: 3, defaults: defaults))
            #expect(!WatchJournalBinding.note(decoy, defaults: defaults))
            #expect(!defaultsText(defaults).contains(decoy.uuidString))
            #expect(!defaultsText(defaults).contains(real.uuidString))
            #expect(JournalResetGeneration.current(in: defaults) == 4)
        }
    #endif

    @Test
    func `A registry and defaults written with the decoy beside the user's own move on read`() throws {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("lens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.decoy-move.\(UUID().uuidString)"))
        let owner = PiruProfile.defaultOwner(name: "Me", id: UUID())
        let decoy = PiruProfile.new(name: "Me", avatar: owner.avatar, color: owner.color, role: .decoy)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        struct Old: Encodable {
            let version: Int
            let profiles: [PiruProfile]
        }
        try encoder.encode(Old(version: 3, profiles: [owner, decoy]))
            .write(to: folder.appendingPathComponent(ProfileRegistry.fileName))
        defaults.set("decoy", forKey: "privacy.lens")
        defaults.set(true, forKey: "privacy.decoy.everyLaunch")
        defaults.set(false, forKey: "privacy.hidesDetails.decoy")
        defaults.set(true, forKey: "backup.autoICloudEnabled.decoy")
        defaults.set(1_795_000_000.0, forKey: "backup.lastSuccessDate.decoy")
        defaults.set(decoy.id.uuidString, forKey: "activeProfileID")

        let directory = ProfileDirectory(
            directory: folder, defaults: defaults,
            identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
        ) { _, url in
            StoreRecovery.openContainer(at: url).container
        }
        #expect(directory.lens == .decoy)
        #expect(directory.decoyProfile?.id == decoy.id)
        #expect(directory.activeProfileID == decoy.id)
        #expect(!PrivacySettings.hidesDetails(defaults: defaults))
        let decoyChoices = PrivacySettings.journalChoices(defaults: defaults)
        #expect(decoyChoices.bool(forKey: "backup.autoICloudEnabled"))
        #expect(decoyChoices.double(forKey: "backup.lastSuccessDate") == 1_795_000_000)
        let shared = try String(contentsOf: folder.appendingPathComponent(ProfileRegistry.fileName), encoding: .utf8)
        #expect(!shared.contains(decoy.id.uuidString))
        #expect(!defaultsText(defaults).lowercased().contains("decoy"))
        #expect(!defaultsText(defaults).contains(decoy.id.uuidString))
    }

    @Test
    func `After a restore the decoy passcode opens nothing, and Decoy Journal is made again from its template`() async throws {
        let fixture = try DecoyFixture()
        try await fixture.vault.setPasscode("111111")
        let journal = fixture.journal()
        try await journal.turnOn()
        try await journal.setPasscode("222222")
        #expect(await fixture.vault.match("222222") == .decoy)
        let before = try #require(fixture.lens.directory.decoyProfile)

        // The restore: the files and defaults a backup carries come back,
        // and the passcode item with them; the decoy does not.
        try restore(fixture.lens.folder)
        #expect(!FileManager.default.fileExists(atPath: fixture.lens.directory.storeURL(for: before).path))
        let restoredDefaults = try #require(UserDefaults(suiteName: fixture.lens.suiteName))
        let restored = ProfileDirectory(
            directory: fixture.lens.folder, defaults: restoredDefaults,
            identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
        ) { _, url in
            StoreRecovery.openContainer(at: url).container
        }
        restored.openActiveStore()
        let after = DecoyJournal(
            directory: restored, vault: fixture.vault, defaults: restoredDefaults,
            switchTo: { id, directory in _ = directory.activate(id) },
        )
        #expect(!after.isEnabled)
        await after.reconcile()
        #expect(await fixture.vault.match("222222") == .none)
        #expect(await fixture.vault.match("111111") == .passcode)

        try await after.turnOn()
        let made = try #require(restored.decoyProfile)
        #expect(made.id != before.id)
        #expect(try fixture.entries(in: #require(restored.decoyContainer())).count > 150)
        #expect(!after.usesPasscode)
    }

    @Test
    func `The backup page in the decoy keeps its own choices on this device, and the real ones stay as they were`() async throws {
        let fixture = try DecoyFixture()
        let journal = fixture.journal()
        try await journal.turnOn()
        let sealed = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("sealed-\(UUID().uuidString)")
        let manager = BackupManager(
            defaults: fixture.lens.defaults, directory: fixture.lens.directory, localBackup: sealed,
            sealer: BackupManager.AutomaticSealer(seal: { $0 }, identity: { nil }, kind: { .deviceKey }), minInterval: 0,
        )
        await journal.opening(.decoy)
        manager.iCloud.isEnabled = true
        manager.iCloud.lastBackupDate = Date(timeIntervalSince1970: 1_795_000_000)
        let stored = defaultsText(fixture.lens.defaults)
        #expect(!stored.contains("backup.autoICloudEnabled"))
        #expect(!stored.contains("backup.lastSuccessDate"))

        await journal.opening(.real)
        #expect(!manager.iCloud.isEnabled)
        #expect(manager.iCloud.lastBackupDate == nil)
        await journal.opening(.decoy)
        #expect(manager.iCloud.isEnabled)
        #expect(manager.iCloud.lastBackupDate == Date(timeIntervalSince1970: 1_795_000_000))
    }

    @Test
    func `A launch cache is kept out of device backups whatever the journal's files do`() throws {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = folder.appendingPathComponent("timeline-strip.cache")
        try JournalCacheFile.write(Data("Caffeine".utf8), to: cache, sealed: false)
        #expect(DeviceBackupExclusion.isExcluded(cache))
    }

    @Test
    func `Every instance of the App Group suite reads one store, and a container's suites read its own`() throws {
        let another = try #require(UserDefaults(suiteName: AppIdentity.appGroup))
        #expect(DeviceOnlyDefaults.beside(another) === DeviceOnlyDefaults.shared)
        #expect(DeviceOnlyDefaults.beside(ProfileRegistry.groupDefaults) === DeviceOnlyDefaults.shared)

        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = "piru.tests.pair.\(UUID().uuidString)"
        let first = try #require(UserDefaults(suiteName: name))
        let second = try #require(UserDefaults(suiteName: name))
        let store = DeviceOnlyDefaults.pair(first, in: folder)
        #expect(DeviceOnlyDefaults.pair(second, in: folder) === store)
        PrivacySettings.setLens(.decoy, defaults: first)
        #expect(PrivacySettings.lens(defaults: second) == .decoy)
        #expect(DeviceOnlyDefaults.beside(first) !== DeviceOnlyDefaults.shared)
    }

    @Test
    func `A choice leaves the defaults only once this device's own file holds it`() throws {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A file where the device-only folder goes: nothing can be written there.
        try Data().write(to: ProfileRegistry.deviceOnlyFolder(in: folder))
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.pair.\(UUID().uuidString)"))
        defaults.set("decoy", forKey: "privacy.lens")
        defaults.set(true, forKey: "privacy.decoy.everyLaunch")

        DeviceOnlyDefaults.pair(defaults, in: folder)
        #expect(defaults.string(forKey: "privacy.lens") == "decoy")
        #expect(defaults.bool(forKey: "privacy.decoy.everyLaunch"))
    }

    @Test
    func `An extension that reads before the app moved the choices still sees the decoy showing`() throws {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.pair.\(UUID().uuidString)"))
        defaults.set("decoy", forKey: "privacy.lens")
        defaults.set(false, forKey: "privacy.hidesDetails.decoy")
        let file = DeviceOnlyDefaults.file(in: folder)

        // The widget's view: the store reads, and nothing moves.
        let widget = DeviceOnlyDefaults(file: file, legacy: defaults)
        #expect(widget.string(forKey: "privacy.lens") == "decoy")
        #expect(widget.object(forKey: "privacy.hidesDetails") as? Bool == false)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(defaults.string(forKey: "privacy.lens") == "decoy")

        // The app moves them, and both read the same.
        DeviceOnlyDefaults.pair(defaults, in: folder)
        #expect(defaults.object(forKey: "privacy.lens") == nil)
        #expect(PrivacySettings.lens(defaults: defaults) == .decoy)
        #expect(!PrivacySettings.hidesDetails(defaults: defaults))
        #expect(widget.string(forKey: "privacy.lens") == "decoy")
    }

    @Test
    func `A removed choice never comes back from where it was kept before`() throws {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.pair.\(UUID().uuidString)"))
        defaults.set(true, forKey: "privacy.decoy.everyLaunch")
        defaults.set("decoy", forKey: "privacy.lens")
        // A store that reads the old keys and has not moved them.
        let store = DeviceOnlyDefaults(file: DeviceOnlyDefaults.file(in: folder), legacy: defaults)
        #expect(store.bool(forKey: "privacy.decoy.everyLaunch"))

        store.removeObject(forKey: "privacy.decoy.everyLaunch")
        #expect(store.object(forKey: "privacy.decoy.everyLaunch") == nil)
        #expect(defaults.object(forKey: "privacy.decoy.everyLaunch") == nil)

        // Moved, then removed: the same.
        let moved = DeviceOnlyDefaults.pair(defaults, in: folder)
        #expect(moved.string(forKey: "privacy.lens") == "decoy")
        moved.removeObject(forKey: "privacy.lens")
        #expect(PrivacySettings.lens(defaults: defaults) == .real)
        #expect(DeviceOnlyDefaults(file: DeviceOnlyDefaults.file(in: folder), legacy: defaults)
            .object(forKey: "privacy.lens") == nil)
    }

    @Test
    func `A move the file could not take yet is made at a later read`() throws {
        let fm = FileManager.default
        let folder = fm.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        let file = DeviceOnlyDefaults.file(in: folder)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: file)
        // Unreadable, as before the first unlock: nothing moves.
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.pair.\(UUID().uuidString)"))
        defaults.set(true, forKey: "privacy.decoy.everyLaunch")
        let store = DeviceOnlyDefaults.pair(defaults, in: folder)
        #expect(defaults.bool(forKey: "privacy.decoy.everyLaunch"))

        // The unlock: the next read moves it.
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(store.bool(forKey: "privacy.decoy.everyLaunch"))
        #expect(defaults.object(forKey: "privacy.decoy.everyLaunch") == nil)
        #expect(DeviceOnlyDefaults(file: file).bool(forKey: "privacy.decoy.everyLaunch"))
    }

    /// The device-only file's copies set aside in `folder`, and what each holds.
    private func setAside(in folder: URL) throws -> [String] {
        let deviceOnly = ProfileRegistry.deviceOnlyFolder(in: folder)
        return try FileManager.default.contentsOfDirectory(atPath: deviceOnly.path)
            .filter { $0.hasPrefix(DeviceOnlyDefaults.fileName + ".damaged-") }
            .map { try String(contentsOf: deviceOnly.appendingPathComponent($0), encoding: .utf8) }
    }

    @Test
    func `A damaged device-only file opens the decoy until the real passcode, and is kept aside`() async throws {
        let fixture = try DecoyFixture()
        let journal = fixture.journal()
        try await journal.turnOn()
        await journal.opening(.decoy)
        #expect(journal.isShowing)
        try Data("{ \"privacy.lens\": ".utf8).write(to: DeviceOnlyDefaults.file(in: fixture.lens.folder))

        let relaunched = fixture.lens.relaunched()
        #expect(relaunched.lens == .decoy)
        #expect(try setAside(in: fixture.lens.folder) == ["{ \"privacy.lens\": "])

        // The real passcode: the user's own journal, and it stays.
        await fixture.journal(over: relaunched).opening(.real)
        #expect(relaunched.lens == .real)
        #expect(fixture.lens.relaunched().lens == .real)
        #expect(try setAside(in: fixture.lens.folder).count == 1)
    }

    @Test
    func `A damaged device-only file with no decoy journal opens the user's own`() throws {
        let fixture = try LensFixture()
        try fixture.directory.addProfile(name: "Alice")
        let file = DeviceOnlyDefaults.file(in: fixture.folder)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)

        #expect(fixture.relaunched().lens == .real)
        #expect(try setAside(in: fixture.folder) == ["not json"])
    }

    @Test
    func `A lens that can't be told is the decoy`() throws {
        let fm = FileManager.default
        let unreadable = fm.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: unreadable) }
        let file = DeviceOnlyDefaults.file(in: unreadable)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: file)
        // A file iOS refuses to open, as before the first unlock.
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let locked = try #require(UserDefaults(suiteName: "piru.tests.pair.\(UUID().uuidString)"))
        DeviceOnlyDefaults.pair(locked, in: unreadable)
        #expect(PrivacySettings.lens(defaults: locked) == .decoy)

        let unknown = fm.backedUpTemporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: unknown) }
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.pair.\(UUID().uuidString)"))
        DeviceOnlyDefaults.pair(defaults, in: unknown).set("sideways", forKey: "privacy.lens")
        #expect(PrivacySettings.lens(defaults: defaults) == .decoy)
        DeviceOnlyDefaults.pair(defaults, in: unknown).removeObject(forKey: "privacy.lens")
        #expect(PrivacySettings.lens(defaults: defaults) == .real)
    }

    @Test
    func `Device-only choices round-trip through a file kept out of device backups`() {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("device-only-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = ProfileRegistry.deviceOnlyFolder(in: folder).appendingPathComponent(DeviceOnlyDefaults.fileName)
        let store = DeviceOnlyDefaults(file: file)
        let date = Date(timeIntervalSince1970: 1_795_000_000)
        store.set(true, forKey: "b")
        store.set(42, forKey: "i")
        store.set(1.5, forKey: "d")
        store.set("s", forKey: "s")
        store.set(date, forKey: "t")
        #expect(DeviceBackupExclusion.isExcluded(ProfileRegistry.deviceOnlyFolder(in: folder)))

        let reread = DeviceOnlyDefaults(file: file)
        #expect(reread.bool(forKey: "b"))
        #expect(reread.integer(forKey: "i") == 42)
        #expect(reread.double(forKey: "d") == 1.5)
        #expect(reread.string(forKey: "s") == "s")
        #expect(reread.object(forKey: "t") as? Date == date)
        reread.removeObject(forKey: "b")
        // Another process's change is read on the next read.
        #expect(store.object(forKey: "b") == nil)
    }

    @Test
    func `The integrity check remembers the decoy's store on this device alone, and forgets it with the decoy`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        try await fixture.vault.setPasscode("111111")
        let journal = fixture.journal()
        try await journal.turnOn()
        let decoy = try #require(directory.decoyProfile)
        _ = try #require(directory.decoyContainer())
        let store = directory.storeURL(for: decoy)
        let deviceOnly = DeviceOnlyDefaults.beside(fixture.lens.defaults)
        StoreHealth.forgetCheck(ofStore: store.lastPathComponent, checkedFiles: deviceOnly)
        #expect(StoreHealth.isReadable(at: store, checkedFiles: deviceOnly))
        // The check passed, and only the device-only file says so.
        #expect(deviceOnly[.storeHealthCheckedFiles][store.lastPathComponent] != nil)

        let decoyID = decoy.id.uuidString.lowercased()
        let named = { (text: String) in text.lowercased().contains(decoyID) || text.contains(store.deletingLastPathComponent().path) }
        #expect(!named(defaultsText(fixture.lens.defaults)))
        #expect(!named(defaultsText(.standard)))
        for (path, data) in try backedUp(fixture.lens.folder) {
            #expect(!named(String(bytes: data, encoding: .utf8) ?? ""), "\(path)")
        }
        let scope = DataExportImport.SettingsScope(standard: .standard, appGroup: fixture.lens.defaults, sources: nil)
        let exported = try JSONEncoder().encode(DataExportImport.exportSettings(from: scope))
        #expect(!named(String(bytes: exported, encoding: .utf8) ?? ""))

        try directory.removeDecoyJournal()
        #expect(deviceOnly[.storeHealthCheckedFiles][store.lastPathComponent] == nil)
    }

    // MARK: - Keys kept per profile

    private static let alarm = UUID()
    private static let slot = MedAlarmManager.TrackedSlot(
        medSyncID: UUID(), occurrenceSlot: 2, titlePrivacy: .hidesNames,
    )
    private static let session = UUID()

    /// What every caller that keeps a key per profile writes for `id`, through
    /// `group` (the App Group's suite) and `standard` (the app's own).
    private func writePerProfileValues(for id: UUID, searched: String, group: UserDefaults, standard: UserDefaults) {
        ProfileScope.$pinned.withValue(id) {
            SearchHistoryStore.forTesting(defaults: group) { .searchHistory.perProfile }.record(searched)
            group[.doseLogStoreGeneration.perProfile] += 1
            standard[.launchPassToken("timelineStrip").perProfile] = "token-\(searched)"
            standard[.journalArrivals.perProfile] += 1
            standard[.morningCheckInReminderHandled.perProfile] = true
            standard[.didRepairOverlongSessionsV2.perProfile] = true
            standard[.friendCheckInSessions.perProfile] = [Self.session.uuidString]
        }
        MedAlarmManager.saveTrackedIDs([Self.alarm], for: id, defaults: standard)
        MedAlarmManager.saveTrackedSlots([Self.alarm: Self.slot], for: id, defaults: standard)
    }

    /// Whether everything ``writePerProfileValues(for:searched:group:standard:)`` wrote for
    /// `id` reads back through the same keys.
    private func readsBack(for id: UUID, searched: String, group: UserDefaults, standard: UserDefaults) -> Bool {
        let scoped: [Bool] = ProfileScope.$pinned.withValue(id) {
            let history = SearchHistoryStore.forTesting(defaults: group) { .searchHistory.perProfile }
            let token: String? = standard[.launchPassToken("timelineStrip").perProfile]
            let generation: Int = group[.doseLogStoreGeneration.perProfile]
            let arrivals: Int = standard[.journalArrivals.perProfile]
            let handled: Bool = standard[.morningCheckInReminderHandled.perProfile]
            let repaired: Bool = standard[.didRepairOverlongSessionsV2.perProfile]
            let sessions: [String] = standard[.friendCheckInSessions.perProfile]
            return [
                history.recent == [searched], token == "token-\(searched)", generation == 1, arrivals == 1,
                handled, repaired, sessions == [Self.session.uuidString],
            ]
        }
        let alarms = [
            MedAlarmManager.trackedIDs(for: id, defaults: standard) == [Self.alarm],
            MedAlarmManager.trackedSlots(for: id, defaults: standard) == [Self.alarm: Self.slot],
        ]
        return !(scoped + alarms).contains(false)
    }

    /// The names the per-profile keys are stored under for `id`: the first two in the App
    /// Group's suite, the rest in the standard defaults.
    private func perProfileNames(for id: UUID) -> [String] {
        [
            "piru.searchHistory.v1", "doseLogStoreGeneration", "launchPass.timelineStrip.token", "journalArrivals",
            "morningCheckInReminderHandled", "didRepairOverlongSessionsV2", "friendCheckInSessions",
            "medAlarmScheduledIDs", "medAlarmScheduledSlots",
        ].map { ProfileScope.key($0, for: id) }
    }

    /// ``perProfileNames(for:)`` as the device-only file names them.
    private func deviceOnlyNames(for id: UUID) -> [String] {
        perProfileNames(for: id).enumerated().map { index, name in
            ProfileScope.deviceOnlyName(name, in: index < 2 ? .appGroup : .standard)
        }
    }

    /// Whether `text` names `id`, in either case.
    private func names(_ id: UUID, in text: String) -> Bool {
        text.lowercased().contains(id.uuidString.lowercased())
    }

    @Test
    func `The decoy's per-profile values stay on this device, and an ordinary profile's stay in the defaults`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        let alice = try directory.addProfile(name: "Alice")
        let owner = directory.owner
        let journal = fixture.journal()
        try await journal.turnOn()
        await journal.opening(.decoy)
        let decoy = try #require(directory.decoyProfile)
        let group = fixture.lens.defaults
        // The app's standard defaults pair with the App Group's container, as this one does.
        let standard = try #require(UserDefaults(suiteName: "piru.tests.decoy-keys.\(UUID().uuidString)"))
        DeviceOnlyDefaults.pair(standard, in: fixture.lens.folder)

        writePerProfileValues(for: decoy.id, searched: "decoy-searched-ketamine", group: group, standard: standard)
        writePerProfileValues(for: alice.id, searched: "alice-searched", group: group, standard: standard)
        writePerProfileValues(for: owner.id, searched: "owner-searched", group: group, standard: standard)

        // Nothing a device backup carries names the decoy or what it looked up.
        let searchData = try JSONEncoder().encode(["decoy-searched-ketamine"])
        for suite in [group, standard, UserDefaults.standard] {
            let text = defaultsText(suite)
            #expect(!names(decoy.id, in: text))
            #expect(!text.contains("decoy-searched-ketamine"))
            #expect(!suite.dictionaryRepresentation().values.contains { ($0 as? Data) == searchData })
        }
        // This device keeps them, and they read back through the same keys.
        let kept = DeviceOnlyDefaults.profileValues(in: fixture.lens.folder)
        for name in deviceOnlyNames(for: decoy.id) {
            #expect(kept.object(forKey: name) != nil, "\(name)")
        }
        #expect(DeviceBackupExclusion.isExcluded(ProfileRegistry.deviceOnlyFolder(in: fixture.lens.folder)))
        #expect(readsBack(for: decoy.id, searched: "decoy-searched-ketamine", group: group, standard: standard))
        // A relaunch reads the same file.
        _ = fixture.lens.relaunched()
        #expect(readsBack(for: decoy.id, searched: "decoy-searched-ketamine", group: group, standard: standard))

        // The user's own profiles keep theirs in the defaults, where they always were.
        for (profile, searched) in [(alice, "alice-searched"), (owner, "owner-searched")] {
            #expect(readsBack(for: profile.id, searched: searched, group: group, standard: standard))
            let keyNames = perProfileNames(for: profile.id)
            #expect(group.object(forKey: keyNames[0]) != nil)
            #expect(group.object(forKey: keyNames[1]) != nil)
            for name in keyNames.dropFirst(2) {
                #expect(standard.object(forKey: name) != nil, "\(name)")
            }
            #expect(deviceOnlyNames(for: profile.id).allSatisfy { kept.object(forKey: $0) == nil })
        }

        // Removing the decoy forgets them; Alice's stay.
        await journal.opening(.real)
        try directory.removeDecoyJournal()
        #expect(deviceOnlyNames(for: decoy.id).allSatisfy { kept.object(forKey: $0) == nil })
        #expect(readsBack(for: alice.id, searched: "alice-searched", group: group, standard: standard))
    }

    @Test
    func `Per-profile keys an earlier build kept in the defaults for the decoy move to this device at launch`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        let alice = try directory.addProfile(name: "Alice")
        let journal = fixture.journal()
        try await journal.turnOn()
        let decoy = try #require(directory.decoyProfile)
        var friend = PiruPerson.new(
            personID: UUID(), name: "Kai", avatar: decoy.avatar, color: decoy.color, publicKey: Data(repeating: 7, count: 32),
        )
        friend.profile.role = .decoy
        try PeopleRegistry.save([friend], to: fixture.lens.folder)
        let group = fixture.lens.defaults
        let searched = try JSONEncoder().encode(["decoy-searched-ketamine"])
        // As an earlier build wrote them: in the App Group's suite and the app's own.
        group.set(searched, forKey: ProfileScope.key("piru.searchHistory.v1", for: decoy.id))
        group.set(4, forKey: ProfileScope.key("doseLogStoreGeneration", for: decoy.id))
        group.set(searched, forKey: ProfileScope.key("piru.searchHistory.v1", for: friend.id))
        group.set(searched, forKey: ProfileScope.key("piru.searchHistory.v1", for: alice.id))
        let standardNames = [
            ProfileScope.key("launchPass.timelineStrip.token", for: decoy.id),
            ProfileScope.key("journalArrivals", for: decoy.id),
            ProfileScope.key("morningCheckInReminderHandled", for: decoy.id),
            ProfileScope.key("medAlarmScheduledIDs", for: decoy.id),
            ProfileScope.key("medAlarmScheduledSlots", for: decoy.id),
        ]
        defer { standardNames.forEach(UserDefaults.standard.removeObject(forKey:)) }
        UserDefaults.standard.set("token", forKey: standardNames[0])
        UserDefaults.standard.set(2, forKey: standardNames[1])
        UserDefaults.standard.set(true, forKey: standardNames[2])
        UserDefaults.standard.set([Self.alarm.uuidString], forKey: standardNames[3])
        UserDefaults.standard[DefaultsKey<TrackedSlots>(standardNames[4], default: TrackedSlots())] =
            TrackedSlots(slots: [Self.alarm: Self.slot])

        _ = fixture.lens.relaunched()
        #expect(!names(decoy.id, in: defaultsText(group)))
        #expect(!names(friend.id, in: defaultsText(group)))
        #expect(!names(decoy.id, in: defaultsText(.standard)))
        // Alice's key is hers, and stays.
        #expect(group.data(forKey: ProfileScope.key("piru.searchHistory.v1", for: alice.id)) == searched)
        // Each reads back as the type it was written as.
        let kept = DeviceOnlyDefaults.profileValues(in: fixture.lens.folder)
        let history = { (id: UUID) in ProfileScope.deviceOnlyName(ProfileScope.key("piru.searchHistory.v1", for: id), in: .appGroup) }
        #expect(kept.object(forKey: history(decoy.id)) as? Data == searched)
        #expect(kept.object(forKey: history(friend.id)) as? Data == searched)
        #expect(group[DefaultsKey<Data?>.searchHistory.forProfile(friend.id)] == searched)
        #expect(group[DefaultsKey<Int>.doseLogStoreGeneration.forProfile(decoy.id)] == 4)
        #expect(group[DefaultsKey<String?>.launchPassToken("timelineStrip").forProfile(decoy.id)] == "token")
        #expect(group[DefaultsKey<Int>.journalArrivals.forProfile(decoy.id)] == 2)
        #expect(group[DefaultsKey<Bool>.morningCheckInReminderHandled.forProfile(decoy.id)])
        #expect(MedAlarmManager.trackedIDs(for: decoy.id, defaults: group) == [Self.alarm])
        #expect(MedAlarmManager.trackedSlots(for: decoy.id, defaults: group) == [Self.alarm: Self.slot])
    }

    @Test
    func `Before the first unlock nothing a profile writes reaches the defaults`() throws {
        let fm = FileManager.default
        let folder = fm.backedUpTemporaryDirectory.appendingPathComponent("locked-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let owner = PiruProfile.defaultOwner(name: "Me", id: UUID())
        let alice = PiruProfile.new(name: "Alice", avatar: owner.avatar, color: owner.color)
        let decoy = PiruProfile.new(name: "Me", avatar: owner.avatar, color: owner.color, role: .decoy)
        try ProfileRegistry.save([owner, alice, decoy], to: folder)
        let deviceOnly = ProfileRegistry.deviceOnlyFolder(in: folder)
        let values = deviceOnly.appendingPathComponent(DeviceOnlyDefaults.profileValuesFileName)
        try Data("{}".utf8).write(to: values)
        // Files iOS refuses to open, as before the first unlock.
        let locked = [
            folder.appendingPathComponent(ProfileRegistry.fileName),
            deviceOnly.appendingPathComponent(ProfileRegistry.fileName),
            values,
        ]
        func lock(_ permissions: Int) throws {
            for url in locked {
                try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
            }
        }
        try lock(0o000)
        defer {
            try? lock(0o644)
            try? fm.removeItem(at: folder)
        }
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.locked.\(UUID().uuidString)"))
        DeviceOnlyDefaults.pair(defaults, in: folder)
        let searched = try JSONEncoder().encode(["decoy-searched-ketamine"])

        // The registry can't say who is whose: every write drops, the user's own profiles' too.
        for id in [decoy.id, alice.id] {
            defaults[DefaultsKey<Data?>.searchHistory.forProfile(id)] = searched
            defaults[DefaultsKey<Int>.journalArrivals.forProfile(id)] = 1
        }
        #expect(!names(decoy.id, in: defaultsText(defaults)))
        #expect(!names(alice.id, in: defaultsText(defaults)))
        #expect(!defaults.dictionaryRepresentation().values.contains { ($0 as? Data) == searched })

        // The unlock: nothing was kept, and the decoy's next write lands on this device.
        try lock(0o644)
        #expect(defaults[DefaultsKey<Data?>.searchHistory.forProfile(decoy.id)] == nil)
        defaults[DefaultsKey<Data?>.searchHistory.forProfile(decoy.id)] = searched
        let name = ProfileScope.deviceOnlyName(ProfileScope.key("piru.searchHistory.v1", for: decoy.id), in: .appGroup)
        #expect(DeviceOnlyDefaults.profileValues(in: folder).object(forKey: name) as? Data == searched)
        #expect(!names(decoy.id, in: defaultsText(defaults)))
        defaults[DefaultsKey<Int>.journalArrivals.forProfile(alice.id)] = 1
        #expect(defaults.integer(forKey: ProfileScope.key("journalArrivals", for: alice.id)) == 1)
    }

    @Test
    func `When this device and the defaults both hold a decoy's key, the defaults' copy wins and leaves`() throws {
        let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("move-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.move.\(UUID().uuidString)"))
        let decoy = UUID()
        let store = DeviceOnlyDefaults.profileValues(in: folder)
        let name = ProfileScope.key("journalArrivals", for: decoy)
        #expect(store.setPropertyList(1, forKey: name))
        // Written after the last move: before the first unlock, or by a build that kept it here.
        defaults.set(5, forKey: name)

        ProfileScope.moveKeys(of: [decoy], from: [(defaults, .standard)], into: store)
        #expect(store.object(forKey: name) as? Int == 5)
        #expect(defaults.object(forKey: name) == nil)
    }

    @Test
    func `A settings export and import while the decoy shows keep its search history on this device`() async throws {
        let fixture = try DecoyFixture()
        try await fixture.vault.setPasscode("111111")
        let journal = fixture.journal()
        try await journal.turnOn()
        try await journal.setPasscode("222222")
        await journal.opening(.decoy)
        let decoy = try #require(fixture.lens.directory.decoyProfile)
        let group = fixture.lens.defaults
        let standard = try #require(UserDefaults(suiteName: "piru.tests.decoy-export.\(UUID().uuidString)"))
        let searched = try JSONEncoder().encode(["decoy-searched-ketamine"])
        let imported = try JSONEncoder().encode(["imported-search"])
        group[DefaultsKey<Data?>.searchHistory.forProfile(decoy.id)] = searched
        let scope = DataExportImport.SettingsScope(standard: standard, appGroup: group, sources: nil)

        ProfileScope.$pinned.withValue(decoy.id) {
            var settings = DataExportImport.exportSettings(from: scope)
            #expect(settings.appGroup["piru.searchHistory.v1"] == .some(.data(searched)))
            settings.appGroup["piru.searchHistory.v1"] = .some(.data(imported))
            DataExportImport.applySettings(settings, mode: .replace, to: scope)
            #expect(group[.searchHistory.perProfile] == imported)
        }
        for suite in [group, standard] {
            #expect(!names(decoy.id, in: defaultsText(suite)))
            #expect(!suite.dictionaryRepresentation().values.contains { ($0 as? Data) == imported })
        }
    }
}
