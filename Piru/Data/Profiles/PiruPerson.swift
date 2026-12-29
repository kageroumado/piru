import CryptoKit
import Foundation

/// Someone on another device this one has paired with: their public key, and a
/// profile that holds what they share. The profile's id is their person id,
/// and its store holds only their shared sessions, written by
/// ``ShareReceiver`` and never logged into here.
///
/// `profile.name` is the name this device shows for them everywhere: the one
/// they chose on their own device, or the one the user gave them here
/// (``localName``), which nothing they send changes.
nonisolated struct PiruPerson: Codable, Hashable, Identifiable, Sendable {
    var profile: PiruProfile
    /// The name they chose on their own device, kept while the user's name
    /// for them stands in `profile.name`. `nil` while the two are the same.
    var ownName: String?
    /// Their X25519 public key, raw.
    let publicKey: Data
    let pairedAt: Date
    /// The local profile whose key they hold: the one whose code they were
    /// shown back, or that their shares are sealed to. `nil` in a record
    /// written before it was kept, read as the active profile. A person filed
    /// from a pairing another of the owner's devices made holds that pairing's
    /// key, and this is its person id, which names no local profile
    /// (``SyncAdoptedPairings``).
    var pairedAs: UUID?

    var id: UUID {
        profile.id
    }

    /// The name they go by on their own device, as their codes and shares carry it.
    var theirName: String {
        ownName ?? profile.name
    }

    /// The name the user gave them on this device, or `nil` when they show
    /// under their own.
    var localName: String? {
        ownName == nil ? nil : profile.name
    }

    /// Takes the name they now go by. With a local name it changes only
    /// ``theirName``.
    mutating func take(theirName name: String) {
        if ownName == nil {
            profile.name = name
        } else {
            ownName = name
        }
    }

    /// Gives them `name` on this device, or with `nil` shows them under
    /// their own again.
    mutating func setLocalName(_ name: String?) {
        let own = theirName
        if let name, name != own {
            ownName = own
            profile.name = name
        } else {
            profile.name = own
            ownName = nil
        }
    }

    var key: Curve25519.KeyAgreement.PublicKey? {
        try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
    }

    static func new(
        personID: UUID, name: String, avatar: ProfileAvatar, color: ProfileColor, publicKey: Data, now: Date = .now,
    ) -> PiruPerson {
        PiruPerson(
            profile: PiruProfile(
                id: personID,
                name: name,
                avatar: avatar,
                color: color,
                storeFileName: storeFileName(for: personID),
                createdAt: now,
            ),
            publicKey: publicKey,
            pairedAt: now,
        )
    }

    /// `person-<uuid>.store`, beside the profiles' stores and outside the
    /// owner store's recovery candidates.
    static func storeFileName(for id: UUID) -> String {
        "person-\(id.uuidString.lowercased()).store"
    }
}

/// The paired people, as `people.json` beside `profiles.json`. Only the app
/// reads it: the widgets and the Live Activity draw the active journal alone.
///
/// The people the decoy journal paired with are kept apart, as `people.json`
/// in the device-only folder (``ProfileRegistry/deviceOnlyFolderName``), so a
/// device backup says nothing of a decoy.
nonisolated enum PeopleRegistry {
    /// Never renamed, nor its shape changed: `ProfileRegistry.listsOwnPerson` reads each
    /// person's `profile.id` and `profile.role` from it, and keeps the keys of anyone it does
    /// not find on this device alone.
    static let fileName = "people.json"
    static let formatVersion = 1

    private struct File: Codable {
        var version: Int
        var people: [PiruPerson]
    }

    private static func urls(in directory: URL) -> (shared: URL, deviceOnly: URL) {
        (
            directory.appendingPathComponent(fileName),
            ProfileRegistry.deviceOnlyFolder(in: directory).appendingPathComponent(fileName),
        )
    }

    static func load(from directory: URL) -> [PiruPerson] {
        let (shared, deviceOnly) = urls(in: directory)
        var seen = Set<UUID>()
        return (decode(at: shared) + decode(at: deviceOnly))
            .filter { $0.id != PiruProfile.legacyOwnerID && seen.insert($0.id).inserted }
    }

    private static func decode(at url: URL) -> [PiruPerson] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let file = try? decoder.decode(File.self, from: data),
              file.version <= formatVersion
        else { return [] }
        return file.people
    }

    /// The device-only file is written first, as ``ProfileRegistry/save(_:to:)``
    /// writes its own.
    static func save(_ people: [PiruPerson], to directory: URL) throws {
        let (shared, deviceOnly) = urls(in: directory)
        let decoys = people.filter { $0.profile.role != nil }
        if !decoys.isEmpty || FileManager.default.fileExists(atPath: deviceOnly.path) {
            try ProfileRegistry.prepareDeviceOnlyFolder(for: deviceOnly)
            try write(decoys, to: deviceOnly)
        }
        try write(people.filter { $0.profile.role == nil }, to: shared)
    }

    private static func write(_ people: [PiruPerson], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(File(version: formatVersion, people: people)).write(to: url, options: .atomic)
    }

    /// Moves a person with a role out of `people.json`, where a build that
    /// kept the decoy's people beside the user's own wrote them.
    static func moveDeviceOnlyPeople(in directory: URL) throws {
        guard decode(at: urls(in: directory).shared).contains(where: { $0.profile.role != nil }) else { return }
        try save(load(from: directory), to: directory)
    }
}
