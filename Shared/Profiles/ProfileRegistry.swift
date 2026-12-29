import Foundation
import Synchronization

/// The list of profiles on this device, as `profiles.json` in the App Group
/// container, and which one is active, as `activeProfileID` in the App Group
/// defaults. A file rather than SwiftData because it is read before any store
/// opens, and by the widgets.
///
/// The decoy journal's profiles are kept apart, as `profiles.json` in the
/// container's ``deviceOnlyFolderName`` folder, which device backups leave
/// out; so is which of them is active (``DeviceOnlyDefaults``). A device
/// backup then lists the user's own profiles alone and says nothing of a
/// decoy, and a restore brings back no decoy journal.
///
/// With no file on disk the registry is the owner alone, under the legacy id,
/// until the app mints the owner's own id (``migrateLegacyOwner(in:newID:)``).
nonisolated enum ProfileRegistry {
    static let fileName = "profiles.json"

    /// Bumped when the file changes shape, so an older build reading a newer
    /// file falls back to the owner instead of half-decoding it. 2: the owner
    /// has an id of its own, which a version-1 build would read as a second
    /// profile on the owner's store. 3: a profile can carry a
    /// ``PiruProfile/Role``, which a version-2 build would list like any
    /// other; only the device-only file holds one, and it is written as 3.
    static let formatVersion = 3

    /// What `profiles.json` is written as: it never holds a role.
    static let sharedFormatVersion = 2

    /// The folder in the App Group container that device backups leave out,
    /// for what must stay on this device alone.
    static let deviceOnlyFolderName = "ThisDeviceOnly"

    private struct File: Codable {
        var version: Int
        var profiles: [PiruProfile]
    }

    static func deviceOnlyFolder(in directory: URL) -> URL {
        directory.appendingPathComponent(deviceOnlyFolderName, isDirectory: true)
    }

    /// Make the folder holding `file` and flag it out of device backups. The
    /// flag is on the folder, so a file replaced inside it by an atomic write
    /// is left out from its first byte.
    static func prepareDeviceOnlyFolder(for file: URL) throws {
        var folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) != true else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    private static func deviceOnlyURL(in directory: URL) -> URL {
        deviceOnlyFolder(in: directory).appendingPathComponent(fileName)
    }

    /// The App Group container, with the fallbacks the store uses so a
    /// misconfigured entitlement still launches. Looked up once: the system
    /// answers each lookup through its container service, and every read of
    /// the registry starts here.
    static let containerURL: URL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentity.appGroup)
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSTemporaryDirectory())

    /// The App Group defaults the app, the widgets and the Live Activity
    /// share. One instance for the process: the journal lens is read from it
    /// on every profile lookup, and making a suite's defaults each time is a
    /// round trip to the preferences daemon. `UserDefaults` is thread-safe;
    /// the SDK does not mark it `Sendable`.
    nonisolated(unsafe) static let groupDefaults = UserDefaults(suiteName: AppIdentity.appGroup) ?? .standard

    /// The name the owner shows under until renamed.
    static var defaultOwnerName: String {
        String(localized: "Me")
    }

    // MARK: - Reading

    private struct Cached {
        let path: String
        let modified: [Date?]
        let profiles: [PiruProfile]
    }

    private static let cache = Mutex<Cached?>(nil)

    /// The profiles the journal that is showing holds: the user's own, or
    /// the decoy's while it shows (``JournalLens``). Everything that lists
    /// profiles reads this, so nothing can show one lens's people in the other.
    static func load(from directory: URL = containerURL, defaults: UserDefaults = groupDefaults) -> [PiruProfile] {
        visible(loadAll(from: directory), lens: PrivacySettings.lens(defaults: defaults))
    }

    /// `profiles` as `lens` shows them. A decoy lens with no decoy profile
    /// shows the user's own: there is nothing else to open.
    static func visible(_ profiles: [PiruProfile], lens: JournalLens) -> [PiruProfile] {
        let shown = profiles.filter { $0.lens == lens }
        return shown.isEmpty ? profiles.filter { $0.lens == .real } : shown
    }

    /// Every profile on disk whatever the lens, the owner first: for the
    /// registry's own bookkeeping and for whoever changes the lens. The files
    /// are re-read only when a modification date moves, so the hot paths
    /// (notification identifiers, the store generation) cost a `stat` each.
    ///
    /// A file on disk that can't be read yet (a device not unlocked since it
    /// started) answers the owner alone and is never cached: its modification
    /// date reads fine while its bytes don't, so a cached answer would outlive
    /// the unlock.
    static func loadAll(from directory: URL = containerURL) -> [PiruProfile] {
        let urls = [directory.appendingPathComponent(fileName), deviceOnlyURL(in: directory)]
        let modified = urls.map { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }
        if let hit = cache.withLock({ $0 }), hit.path == urls[0].path, hit.modified == modified {
            return hit.profiles
        }
        guard let shared = decode(at: urls[0]), let deviceOnly = decode(at: urls[1]) else {
            return [PiruProfile.defaultOwner(name: defaultOwnerName)]
        }
        let profiles = normalized(shared + deviceOnly)
        cache.withLock { $0 = Cached(path: urls[0].path, modified: modified, profiles: profiles) }
        return profiles
    }

    /// The profiles in the file at `url`: none when there is no file or it
    /// doesn't decode, and `nil` when the file is there but can't be read.
    private static func decode(at url: URL) -> [PiruProfile]? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return FileManager.default.fileExists(atPath: url.path) ? nil : []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(File.self, from: data),
              file.version <= formatVersion
        else { return [] }
        return file.profiles
    }

    /// The owner first and exactly once (the last profile on the owner's store
    /// wins), every other id once, in file order.
    static func normalized(_ profiles: [PiruProfile]) -> [PiruProfile] {
        var seen = Set<UUID>()
        var others: [PiruProfile] = []
        var owner: PiruProfile?
        for profile in profiles where seen.insert(profile.id).inserted {
            if profile.isOwner { owner = profile } else { others.append(profile) }
        }
        return [owner ?? .defaultOwner(name: defaultOwnerName)] + others
    }

    /// Whether the journal that is showing holds more than one profile.
    static func hasMultipleProfiles(in directory: URL = containerURL, defaults: UserDefaults = groupDefaults) -> Bool {
        load(from: directory, defaults: defaults).count > 1
    }

    /// The owner's id on this device: whoever is on the owner's store,
    /// whatever lens shows. Per-profile keys hang off it (``ProfileScope``),
    /// so it never follows the lens.
    static func ownerID(in directory: URL = containerURL) -> UUID {
        loadAll(from: directory)[0].id
    }

    /// `id`, or the owner's for the legacy owner id.
    static func canonical(_ id: UUID, in directory: URL = containerURL) -> UUID {
        id == PiruProfile.legacyOwnerID ? ownerID(in: directory) : id
    }

    /// Whether the registry in `directory` holds a decoy journal, shown or
    /// not: for telling which journal shows when that was lost.
    static func holdsDecoy(in directory: URL = containerURL) -> Bool {
        loadAll(from: directory).contains(where: \.isDecoy)
    }

    // MARK: - The user's own people

    /// `PeopleRegistry`'s `people.json`, which lists the people the user's own
    /// journal paired with.
    private static func sharedPeopleURL(in directory: URL) -> URL {
        directory.appendingPathComponent("people.json")
    }

    /// The part of `PeopleRegistry`'s file read here: each person's profile id and role.
    private struct PeopleIDs: Decodable {
        struct Person: Decodable {
            struct Profile: Decodable {
                let id: UUID
                let role: String?
            }

            let profile: Profile
        }

        let people: [Person]
    }

    private struct CachedPeople {
        let path: String
        let modified: Date?
        let ids: Set<UUID>
    }

    private static let peopleCache = Mutex<CachedPeople?>(nil)

    /// Whether `people.json` in `directory` lists `id` as a person of the
    /// user's own journal. `false` when the file can't be read. Re-read only
    /// when its modification date moves, and a missing file is remembered as
    /// listing no one, so asking costs a `stat`.
    static func listsOwnPerson(_ id: UUID, in directory: URL = containerURL) -> Bool {
        let url = sharedPeopleURL(in: directory)
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let hit = peopleCache.withLock({ $0 }), hit.path == url.path, hit.modified == modified {
            return hit.ids.contains(id)
        }
        let ids: Set<UUID>
        if modified == nil, !FileManager.default.fileExists(atPath: url.path) {
            ids = []
        } else {
            guard let data = try? Data(contentsOf: url) else { return false }
            let people = (try? JSONDecoder().decode(PeopleIDs.self, from: data))?.people ?? []
            ids = Set(people.filter { $0.profile.role == nil }.map(\.profile.id))
        }
        peopleCache.withLock { $0 = CachedPeople(path: url.path, modified: modified, ids: ids) }
        return ids.contains(id)
    }

    static func isOwner(_ id: UUID, in directory: URL = containerURL) -> Bool {
        id == PiruProfile.legacyOwnerID || id == ownerID(in: directory)
    }

    /// The profile with `id` whatever the lens: code that already holds an
    /// id (a pinned scope, a notification identifier) resolves it here.
    static func profile(id: UUID, in directory: URL = containerURL) -> PiruProfile? {
        let id = canonical(id, in: directory)
        return loadAll(from: directory).first { $0.id == id }
    }

    // MARK: - Writing

    /// Writes the list atomically, so a widget reading mid-write sees the old
    /// file or the new one, never half of either. A profile with a role goes
    /// to the device-only file, every other one to `profiles.json`. The
    /// device-only file is written first: a save cut short between the two
    /// leaves a profile in both, which reads once, rather than in neither.
    static func save(_ profiles: [PiruProfile], to directory: URL = containerURL) throws {
        let all = normalized(profiles)
        let deviceOnly = all.filter { $0.role != nil }
        let deviceURL = deviceOnlyURL(in: directory)
        if !deviceOnly.isEmpty || FileManager.default.fileExists(atPath: deviceURL.path) {
            try prepareDeviceOnlyFolder(for: deviceURL)
            try write(File(version: formatVersion, profiles: deviceOnly), to: deviceURL)
        }
        try write(
            File(version: sharedFormatVersion, profiles: all.filter { $0.role == nil }),
            to: directory.appendingPathComponent(fileName),
        )
        cache.withLock { $0 = nil }
    }

    private static func write(_ file: File, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(file).write(to: url, options: .atomic)
    }

    /// Moves a profile with a role out of `profiles.json`, where a build that
    /// kept the decoy journal's profile beside the user's own wrote it, into
    /// the device-only file. `true` when there was one to move.
    @discardableResult
    static func moveDeviceOnlyProfiles(in directory: URL = containerURL) throws -> Bool {
        guard let shared = decode(at: directory.appendingPathComponent(fileName)),
              shared.contains(where: { $0.role != nil })
        else { return false }
        try save(loadAll(from: directory), to: directory)
        return true
    }

    /// Gives an owner still on the legacy id an id of its own, writing the
    /// registry, and returns it. `nil` when the owner already has one, and
    /// when a file is on disk that doesn't decode: rewriting that would drop
    /// whoever it lists.
    static func migrateLegacyOwner(in directory: URL = containerURL, newID: UUID = UUID()) throws -> UUID? {
        let url = directory.appendingPathComponent(fileName)
        let profiles: [PiruProfile]
        if FileManager.default.fileExists(atPath: url.path) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let data = try? Data(contentsOf: url),
                  let file = try? decoder.decode(File.self, from: data),
                  file.version <= formatVersion,
                  let deviceOnly = decode(at: deviceOnlyURL(in: directory))
            else { return nil }
            profiles = normalized(file.profiles + deviceOnly)
        } else {
            profiles = [.defaultOwner(name: defaultOwnerName)]
        }
        guard profiles[0].id == PiruProfile.legacyOwnerID else { return nil }
        let owner = profiles[0].reidentified(as: newID, asOwner: true)
        try save([owner] + profiles.dropFirst(), to: directory)
        return newID
    }

    // MARK: - Active profile

    /// The profile the app, the widgets and the watch open: the stored one
    /// when the journal that is showing holds it, and otherwise that
    /// journal's first (the owner; the decoy while the decoy shows). So the
    /// lens alone decides which journal a launch opens.
    static func activeProfileID(defaults: UserDefaults = groupDefaults, directory: URL = containerURL) -> UUID {
        let shown = load(from: directory, defaults: defaults)
        let stored = PrivacySettings.lens(defaults: defaults) == .decoy
            ? DeviceOnlyDefaults.beside(defaults)[.deviceOnlyActiveProfileID]
            : defaults[.activeProfileID]
        if let stored, let id = UUID(uuidString: stored),
           shown.contains(where: { $0.id == canonical(id, in: directory) }) {
            return canonical(id, in: directory)
        }
        return shown.first?.id ?? ownerID(in: directory)
    }

    /// Records the active profile; the owner is recorded as no value, so a
    /// fresh install and one switched back to the owner read alike. A
    /// profile of the decoy journal is recorded on this device alone, and
    /// the user's own journal keeps the one it was left on.
    static func setActiveProfileID(_ id: UUID, defaults: UserDefaults = groupDefaults, directory: URL = containerURL) {
        if profile(id: id, in: directory)?.lens == .decoy {
            let device = DeviceOnlyDefaults.beside(defaults)
            device[.deviceOnlyActiveProfileID] = id.uuidString
        } else if isOwner(id, in: directory) {
            defaults.remove(.activeProfileID)
        } else {
            defaults[.activeProfileID] = id.uuidString
        }
    }

    /// Drops a decoy profile recorded as active in the defaults, where a
    /// build that kept it there wrote it.
    static func moveDeviceOnlyActiveProfile(defaults: UserDefaults = groupDefaults, directory: URL = containerURL) {
        guard let stored = defaults[.activeProfileID], let id = UUID(uuidString: stored),
              profile(id: id, in: directory)?.lens == .decoy
        else { return }
        let device = DeviceOnlyDefaults.beside(defaults)
        device[.deviceOnlyActiveProfileID] = stored
        defaults.remove(.activeProfileID)
    }

    static func activeProfile(defaults: UserDefaults = groupDefaults, directory: URL = containerURL) -> PiruProfile {
        let id = activeProfileID(defaults: defaults, directory: directory)
        return profile(id: id, in: directory) ?? .defaultOwner(name: defaultOwnerName)
    }

    /// Where the active profile's store lives — what a widget opens.
    static func activeStoreURL(defaults: UserDefaults = groupDefaults, directory: URL = containerURL) -> URL {
        directory.appendingPathComponent(activeProfile(defaults: defaults, directory: directory).storeFileName)
    }
}

/// Whose journal the code running now reads and writes: the active profile,
/// unless a task pinned another one with ``$pinned`` to work in a profile's
/// store that is not on screen (a watch dose for the owner, another profile's
/// reminder sync, a backup).
///
/// Everything keyed per profile goes through here: notification identifiers,
/// the dose log's store generation, launch-pass tokens and caches. The owner's
/// keys are unscoped, so an owner's existing identifiers and caches keep working.
/// The decoy journal's keys are kept on this device alone
/// (``deviceOnlyStore(for:beside:)``).
///
/// While the app shows a linked profile (a paired person's journal, mirrored
/// here), ``linkedProfile`` names it, and it is the active profile for the
/// code running in the app's process. The app sets it on every switch; the
/// widgets, the Live Activity and the other extensions never do, so they keep
/// the journal `profiles.json` names.
nonisolated enum ProfileScope {
    @TaskLocal static var pinned: UUID?

    /// Where the linked profile on screen is kept.
    final nonisolated class LinkedSlot: Sendable {
        private let profile = Mutex<PiruProfile?>(nil)

        fileprivate var value: PiruProfile? {
            get { profile.withLock { $0 } }
            set { profile.withLock { $0 = newValue } }
        }
    }

    /// The slot the running code reads: the app has one for the process. A
    /// test binds its own, so the linked profile it shows stays out of the
    /// scope every other test reads.
    @TaskLocal static var linkedSlot: LinkedSlot = .init()

    /// The linked profile the app shows, or `nil` while it shows a journal of
    /// its own. Set by the app's profile switch alone.
    static var linkedProfile: PiruProfile? {
        get { linkedSlot.value }
        set { linkedSlot.value = newValue }
    }

    /// The profile on screen: the linked profile while one shows, else the
    /// one `profiles.json` records.
    static var activeID: UUID {
        linkedProfile?.id ?? ProfileRegistry.activeProfileID()
    }

    static var currentID: UUID {
        pinned ?? activeID
    }

    static var isOwner: Bool {
        ProfileRegistry.isOwner(currentID)
    }

    /// Whether the code running now works in the journal on screen, as
    /// opposed to writing into someone else's (a dose logged for them).
    static var isActive: Bool {
        guard let pinned else { return true }
        let active = activeID
        return pinned == active || (ProfileRegistry.isOwner(pinned) && ProfileRegistry.isOwner(active))
    }

    static var current: PiruProfile {
        if let linkedProfile, linkedProfile.id == currentID { return linkedProfile }
        return ProfileRegistry.profile(id: currentID) ?? .defaultOwner(name: ProfileRegistry.defaultOwnerName)
    }

    /// `key` for the owner; `key.<uuid>` for anyone else.
    static func key(_ base: String) -> String {
        key(base, for: currentID)
    }

    static func key(_ base: String, for id: UUID) -> String {
        key(base, for: id, isOwner: ProfileRegistry.isOwner(id))
    }

    /// ``key(_:for:)`` for a caller that already knows whether `id` is the owner's.
    static func key(_ base: String, for id: UUID, isOwner: Bool) -> String {
        isOwner ? base : "\(base).\(id.uuidString.lowercased())"
    }

    /// Where the keys kept for `id` and read and written through `defaults`
    /// live instead of in them: `nil`, keeping them in `defaults`, only for a
    /// profile or person the user's own journal lists in a readable
    /// `profiles.json` or `people.json` of the container those defaults pair
    /// with. Every other id (the decoy journal's profiles and people, an id no
    /// file lists, a profile just removed) keeps them in the device-only file
    /// beside them (``DeviceOnlyDefaults/profileValues(in:)``), so no key named
    /// for a decoy ever reaches a suite that device backups carry.
    ///
    /// Before the device is first unlocked neither file can be read, so every
    /// profile but the owner on its unscoped keys goes to the device-only
    /// file, which can't be read either and refuses the write: a launch-pass
    /// token, an arrivals count, a store generation or a tracked-alarm list
    /// written then is lost, and the pass it records runs again. Losing one is
    /// a rerun; a guess that kept it in the defaults could name the decoy in
    /// a device backup.
    static func deviceOnlyStore(for id: UUID, beside defaults: UserDefaults) -> DeviceOnlyDefaults? {
        let container = DeviceOnlyDefaults.beside(defaults).container
        let listed = ProfileRegistry.loadAll(from: container).contains { $0.id == id && !$0.isDecoy }
            || ProfileRegistry.listsOwnPerson(id, in: container)
        return listed ? nil : DeviceOnlyDefaults.profileValues(in: DeviceOnlyDefaults.unlistedProfilesContainer ?? container)
    }

    /// The name a key stored as `name` in `suite` has in the device-only file.
    /// The App Group's carry a prefix, so its keys and the standard defaults'
    /// never share an entry; where the two suites are one store (Android),
    /// neither does.
    static func deviceOnlyName(_ name: String, in suite: DefaultsSuite) -> String {
        suite == .appGroup && DefaultsSuite.appGroup.store !== UserDefaults.standard ? "appGroup:\(name)" : name
    }

    /// Remove every key kept for `id` from `defaults` and from the device-only
    /// file beside them, once its profile is deleted. The owner's keys are
    /// unscoped, and the owner is never deleted.
    static func removeKeys(for id: UUID, from defaults: UserDefaults) {
        let suffix = ".\(id.uuidString.lowercased())"
        for key in defaults.dictionaryRepresentation().keys where key.hasSuffix(suffix) {
            defaults.removeObject(forKey: key)
        }
        DeviceOnlyDefaults.beside(defaults).profileValues.removeObjects(forKeysWithSuffix: suffix)
    }

    /// Move the keys kept for each of `ids` (the decoy journal's profiles and
    /// people) out of `suites`, each with the suite it is, into `store`, where
    /// a build that kept them in the defaults wrote them. The defaults' copy
    /// wins over one `store` already holds: it was written after the last move
    /// (by a downgraded build, or before the first unlock). A key leaves a
    /// suite only once `store` holds it.
    static func moveKeys(
        of ids: some Sequence<UUID>, from suites: [(defaults: UserDefaults, suite: DefaultsSuite)],
        into store: DeviceOnlyDefaults,
    ) {
        let suffixes = ids.map { ".\($0.uuidString.lowercased())" }
        guard !suffixes.isEmpty else { return }
        var seen: [ObjectIdentifier] = []
        for (defaults, suite) in suites where !seen.contains(ObjectIdentifier(defaults)) {
            seen.append(ObjectIdentifier(defaults))
            for (key, value) in defaults.dictionaryRepresentation() where suffixes.contains(where: { key.hasSuffix($0) }) {
                if store.setPropertyList(value, forKey: deviceOnlyName(key, in: suite)) {
                    defaults.removeObject(forKey: key)
                }
            }
        }
    }

    /// The segment after `piru.notif.` that keeps one profile's requests apart
    /// from another's: empty for the owner, so its identifiers stay as shipped.
    static var notificationNamespace: String {
        notificationNamespace(for: currentID)
    }

    static func notificationNamespace(for id: UUID) -> String {
        ProfileRegistry.isOwner(id) ? "" : "\(id.uuidString.lowercased())."
    }

    /// Whose journal a notification request belongs to, read back from its
    /// identifier (`piru.notif.<uuid>.<type>…`); the owner for every request
    /// without an id there, which includes everything scheduled before
    /// profiles existed.
    static func profileID(fromNotificationIdentifier identifier: String) -> UUID {
        let prefix = "piru.notif."
        guard identifier.hasPrefix(prefix) else { return ProfileRegistry.ownerID() }
        let segment = identifier.dropFirst(prefix.count).prefix { $0 != "." }
        return UUID(uuidString: String(segment)) ?? ProfileRegistry.ownerID()
    }

    /// A notification title that names the person when more than one profile
    /// exists: "Alice · Concerta".
    static func personalized(_ title: String) -> String {
        guard ProfileRegistry.hasMultipleProfiles() else { return title }
        return "\(current.name) · \(title)"
    }
}

/// Commits made to the active profile's store from outside the app, such as a widget's Take
/// button, counted in the App Group's defaults. The app tells its screens about them when it
/// comes back, since a commit in another process moves none of its own counters.
nonisolated enum OutsideDoseWrites {
    static func count(in defaults: UserDefaults?) -> Int {
        defaults?[.outsideDoseWrites] ?? 0
    }

    static func record(in defaults: UserDefaults?) {
        defaults?[.outsideDoseWrites] = count(in: defaults) + 1
    }
}
