import Foundation
import Synchronization

/// The list of profiles on this device, as `profiles.json` in the App Group
/// container, and which one is active, as `activeProfileID` in the App Group
/// defaults. A file rather than SwiftData because it is read before any store
/// opens, and by the widgets.
///
/// With no file on disk the registry is the owner alone, under the legacy id,
/// until the app mints the owner's own id (``migrateLegacyOwner(in:newID:)``).
nonisolated enum ProfileRegistry {
    static let fileName = "profiles.json"
    static let activeProfileKey = "activeProfileID"

    /// Bumped when the file changes shape, so an older build reading a newer
    /// file falls back to the owner instead of half-decoding it. 2: the owner
    /// has an id of its own, which a version-1 build would read as a second
    /// profile on the owner's store. 3: a profile can carry a
    /// ``PiruProfile/Role``, which a version-2 build would list like any
    /// other; only a file holding one is written as 3.
    static let formatVersion = 3

    private struct File: Codable {
        var version: Int
        var profiles: [PiruProfile]
    }

    /// The App Group container, with the fallbacks the store uses so a
    /// misconfigured entitlement still launches.
    static var containerURL: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentity.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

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
        let modified: Date?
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
    /// registry's own bookkeeping and for whoever changes the lens. The file
    /// is re-read only when its modification date moves, so the hot paths
    /// (notification identifiers, the store generation) cost a `stat`.
    ///
    /// A file on disk that can't be read yet (a device not unlocked since it
    /// started) answers the owner alone and is never cached: its modification
    /// date reads fine while its bytes don't, so a cached answer would outlive
    /// the unlock.
    static func loadAll(from directory: URL = containerURL) -> [PiruProfile] {
        let url = directory.appendingPathComponent(fileName)
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let hit = cache.withLock({ $0 }), hit.path == url.path, hit.modified == modified {
            return hit.profiles
        }
        guard let profiles = decode(at: url) else { return [PiruProfile.defaultOwner(name: defaultOwnerName)] }
        cache.withLock { $0 = Cached(path: url.path, modified: modified, profiles: profiles) }
        return profiles
    }

    /// The registry at `url`; the owner alone when there is no file or it
    /// doesn't decode, and `nil` when the file is there but can't be read.
    private static func decode(at url: URL) -> [PiruProfile]? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return FileManager.default.fileExists(atPath: url.path) ? nil : [PiruProfile.defaultOwner(name: defaultOwnerName)]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(File.self, from: data),
              file.version <= formatVersion
        else { return [PiruProfile.defaultOwner(name: defaultOwnerName)] }
        return normalized(file.profiles)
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
    /// file or the new one, never half of either.
    static func save(_ profiles: [PiruProfile], to directory: URL = containerURL) throws {
        let file = File(version: profiles.contains { $0.role != nil } ? formatVersion : 2, profiles: normalized(profiles))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        let url = directory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        cache.withLock { $0 = nil }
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
                  file.version <= formatVersion
            else { return nil }
            profiles = normalized(file.profiles)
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
        if let raw = defaults.string(forKey: activeProfileKey), let id = UUID(uuidString: raw),
           shown.contains(where: { $0.id == canonical(id, in: directory) }) {
            return canonical(id, in: directory)
        }
        return shown.first?.id ?? ownerID(in: directory)
    }

    /// Records the active profile; the owner is recorded as no value, so a
    /// fresh install and one switched back to the owner read alike.
    static func setActiveProfileID(_ id: UUID, defaults: UserDefaults = groupDefaults, directory: URL = containerURL) {
        if isOwner(id, in: directory) {
            defaults.removeObject(forKey: activeProfileKey)
        } else {
            defaults.set(id.uuidString, forKey: activeProfileKey)
        }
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
nonisolated enum ProfileScope {
    @TaskLocal static var pinned: UUID?

    static var currentID: UUID {
        pinned ?? ProfileRegistry.activeProfileID()
    }

    static var isOwner: Bool {
        ProfileRegistry.isOwner(currentID)
    }

    /// Whether the code running now works in the journal on screen, as
    /// opposed to writing into someone else's (a dose logged for them).
    static var isActive: Bool {
        pinned.map { $0 == ProfileRegistry.activeProfileID() } ?? true
    }

    static var current: PiruProfile {
        ProfileRegistry.profile(id: currentID) ?? .defaultOwner(name: ProfileRegistry.defaultOwnerName)
    }

    /// `key` for the owner; `key.<uuid>` for anyone else.
    static func key(_ base: String) -> String {
        key(base, for: currentID)
    }

    static func key(_ base: String, for id: UUID) -> String {
        ProfileRegistry.isOwner(id) ? base : "\(base).\(id.uuidString.lowercased())"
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
