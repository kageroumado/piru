import CryptoKit
import Foundation
import Synchronization
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import SystemConfiguration
#endif

/// Where this device keeps its journal's membership record: `<sync state>/membership/`, beside
/// the sync state and wiped with it, since a device whose state starts over takes a new identity
/// and joins again. It also names the journal this device joined by code, which outranks the one
/// a development link names.
nonisolated struct SyncMembershipStore: Sendable {
    let directory: URL

    init(stateDirectory: URL) {
        directory = stateDirectory.appending(path: "membership")
    }

    init(directory: URL) {
        self.directory = directory
    }

    private struct Joined: Codable {
        let journal: UUID
    }

    private var joinedFile: URL {
        directory.appending(path: "joined.json")
    }

    private func recordFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).json")
    }

    private struct Server: Codable {
        let host: String
    }

    private var serverFile: URL {
        directory.appending(path: "server.json")
    }

    /// The relay this device's journal syncs through, once sync has run on it
    /// (``SyncServerChoice/bind(to:settings:defaults:)``). Wiped with the sync state, so a journal
    /// founded afterwards takes the setting.
    var server: SyncServerChoice? {
        guard let data = try? Data(contentsOf: serverFile), let kept = try? JSONDecoder().decode(Server.self, from: data),
              let host = RelayHost(canonicalizing: kept.host), host.name == kept.host
        else { return nil }
        return SyncServerChoice(host)
    }

    func record(server: SyncServerChoice) throws {
        try prepareDirectory()
        try JSONEncoder().encode(Server(host: server.host.name)).write(to: serverFile, options: .atomic)
    }

    /// The journal this device joined with a code, if it joined one.
    var joinedJournal: UUID? {
        (try? Data(contentsOf: joinedFile)).flatMap { try? JSONDecoder().decode(Joined.self, from: $0) }?.journal
    }

    /// The file holds a record that does not decode, resolve or name the journal. Sync stays off
    /// on this device until Remove This Device starts a fresh journal; nothing founds over it.
    struct Unreadable: Error {}

    /// The journal's record, or nil when this device has none. Throws ``Unreadable`` when the
    /// file is there and does not hold the journal's record.
    func record(for journal: UUID) throws -> SyncMembershipRecord? {
        let file = recordFile(journal)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let data = try? Data(contentsOf: file) else { throw Unreadable() }
        if let read = Self.read.withLock({ $0[file.path] }), read.data == data { return read.record }
        guard let record = try? JSONDecoder().decode(SyncMembershipRecord.self, from: data), record.journal == journal
        else { throw Unreadable() }
        Self.read.withLock { $0[file.path] = (data, record) }
        return record
    }

    /// The record each file held when last decoded, by path, with the bytes it was decoded
    /// from: a pass reads the record many times, and decoding verifies every statement's
    /// signature. A file whose bytes are the same decodes to the same record.
    private static let read = Mutex<[String: (data: Data, record: SyncMembershipRecord)]>([:])

    func save(_ record: SyncMembershipRecord) throws {
        try prepareDirectory()
        try JSONEncoder().encode(record).write(to: recordFile(record.journal), options: .atomic)
    }

    /// Takes in a record that arrived from another device of the journal. Answers whether it
    /// brought anything new. With no record of its own, this device takes the incoming one when it
    /// resolves to this device as an active member under `identity`'s keys: another device
    /// founded the journal's record while this one synced through the development folder.
    @discardableResult
    func merge(_ incoming: SyncMembershipRecord, identity: SyncIdentity) throws -> Bool {
        if var record = try record(for: incoming.journal) {
            guard record.merge(incoming) else { return false }
            try save(record)
            return true
        }
        guard let resolved = try? incoming.resolve(), let me = resolved.members[identity.device], !me.removed,
              me.signingKey == identity.signingKey.publicKey.rawRepresentation,
              me.agreementKey == identity.agreementKey.publicKey.rawRepresentation
        else { return false }
        try save(incoming)
        return true
    }

    // MARK: Digest

    /// What identifies a record's content: SHA-256 over its statement ids in order. Two records
    /// with the same statements digest alike whatever order they were stored in.
    static func digest(_ record: SyncMembershipRecord) -> Data {
        Data(SHA256.hash(data: Data(record.statements.keys.sorted().joined(separator: "\n").utf8)))
    }

    // MARK: Removal notices

    private func noticesFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).removed")
    }

    /// Signs `device`'s removal into the journal's record on `identity`'s signature, retiring the
    /// journal's admission keys and naming the device's shares and stops held here. With
    /// `owingNotice`, notes that the removed device is owed one last copy of the record, so it
    /// learns it was removed (``SyncMembershipGossip/share(journal:members:identity:transport:)``);
    /// a device that left by itself is owed none. Answers the record.
    @discardableResult
    func remove(
        _ device: SyncDeviceID, journal: UUID, by identity: SyncIdentity, now: Int64, owingNotice: Bool = true,
    ) throws -> SyncMembershipRecord {
        guard var record = try record(for: journal) else { throw SyncMembershipRecord.SignError.unknownDevice }
        try record.remove(device, by: identity, now: now, links: links(for: journal).heads(of: device))
        try save(record)
        if owingNotice {
            try saveDevices(removalNotices(journal).union([device]), to: noticesFile(journal))
        }
        return record
    }

    /// Signs a fresh admission key into the journal's record on `identity`'s signature. Answers
    /// the record.
    func rekey(
        journal: UUID, to admission: SyncAdmissionKey.Public, by identity: SyncIdentity, now: Int64,
    ) throws -> SyncMembershipRecord {
        guard var record = try record(for: journal) else { throw SyncMembershipRecord.SignError.notAMember }
        try record.rekey(to: admission, by: identity, now: now)
        try save(record)
        return record
    }

    /// Devices this one removed that have not yet been sent the record that removes them.
    func removalNotices(_ journal: UUID) -> Set<SyncDeviceID> {
        devices(in: noticesFile(journal))
    }

    func noticeSent(to device: SyncDeviceID, journal: UUID) throws {
        try saveDevices(removalNotices(journal).subtracting([device]), to: noticesFile(journal))
    }

    // MARK: Welcomes for devices on the same account

    private func welcomesFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).welcome")
    }

    /// Devices that admitted themselves with the journal's admission key and that this device
    /// has not yet sent a welcome.
    func welcomesOwed(_ journal: UUID) -> Set<SyncDeviceID> {
        devices(in: welcomesFile(journal))
    }

    func oweWelcomes(to devices: Set<SyncDeviceID>, journal: UUID) throws {
        try saveDevices(welcomesOwed(journal).union(devices), to: welcomesFile(journal))
    }

    func welcomeSent(to device: SyncDeviceID, journal: UUID) throws {
        try saveDevices(welcomesOwed(journal).subtracting([device]), to: welcomesFile(journal))
    }

    private func devices(in file: URL) -> Set<SyncDeviceID> {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Set<SyncDeviceID>.self, from: $0) } ?? []
    }

    private func saveDevices(_ devices: Set<SyncDeviceID>, to file: URL) throws {
        try prepareDirectory()
        try JSONEncoder().encode(devices).write(to: file, options: .atomic)
    }

    /// The journal's record, founded by `identity` when there is none yet: the first device of a
    /// journal admits itself. A record founded here names `admission` as its admission key.
    func foundIfNeeded(
        journal: UUID, owner: UUID, identity: SyncIdentity, name: String, platform: String,
        admission: SyncAdmissionKey.Public? = nil, now: Int64,
    ) throws -> (record: SyncMembershipRecord, founded: Bool) {
        if let record = try record(for: journal) { return (record, false) }
        let record = try SyncMembershipRecord.found(
            journal: journal, person: owner, identity: identity, name: name, platform: platform,
            admission: admission, now: now,
        )
        try save(record)
        return (record, true)
    }

    /// What the relay transport also accepts envelopes from: the courier of each current
    /// admission key, which seals a joining device's admission before its own keys are known.
    func couriers(for journal: UUID) -> [SyncDeviceID: SyncMembership.Device] {
        guard let record = try? record(for: journal), let resolved = try? record.resolve() else { return [:] }
        return resolved.admissionKeys.mapValues { SyncAdmissionKey.courier($0, owner: resolved.owner) }
    }

    /// What the engine merges under: the record's members and the people its links record shares
    /// it with (``SyncLinksRecord``), plus any device `link` lists that the record has never heard
    /// of (the development folder registers devices without joining). With no record it is
    /// `link`'s; a record that is there and does not resolve throws.
    func membership(for journal: UUID, link: SyncMembership) throws -> SyncMembership {
        guard let record = try record(for: journal) else { return link }
        guard let resolved = try? record.resolve() else { throw Unreadable() }
        var membership = links(for: journal).resolve(resolved).membership(over: resolved)
        for (device, entry) in link.devices where membership.devices[device] == nil {
            membership.devices[device] = entry
        }
        return membership
    }

    /// Installs a verified welcome on the new device: the record, the journal it joined, and a
    /// fresh sync state that waits for a catch-up with the journal's devices before anything of
    /// its own goes out. The state is saved now, so the next start keeps this device's identity.
    func install(_ verified: VerifiedSyncJoinWelcome, device: SyncDeviceID, stateDirectory: URL) throws {
        try install(verified.welcome.record, device: device, stateDirectory: stateDirectory)
    }

    /// Installs `record`, which admits `device`, as the journal this device syncs, with a fresh
    /// sync state that waits for a catch-up: a welcome's record, or the one this device signed
    /// itself into with the account's admission key.
    ///
    /// A record held here under the same journal id and another founding is replaced, with the
    /// sync state kept under it: a phone restored from a backup carries the old phone's journal
    /// id in its settings and founds its own record under it before it joins the old phone.
    func install(_ record: SyncMembershipRecord, device: SyncDeviceID, stateDirectory: URL) throws {
        let journal = record.journal
        if var existing = try self.record(for: journal) {
            if existing.anchor == record.anchor {
                existing.merge(record)
                try save(existing)
            } else {
                try discard(journal, stateDirectory: stateDirectory)
                try save(record)
            }
        } else {
            try save(record)
        }
        let state = try SyncStateStore(url: stateDirectory.appending(path: journal.uuidString).appending(path: "state.sqlite"))
        var replica = try state.load(journal: journal, device: device)
        replica.awaitingCatchUp = true
        try state.commit(&replica)
        try JSONEncoder().encode(Joined(journal: journal)).write(to: joinedFile, options: .atomic)
    }

    /// Deletes what this device keeps under `journal` beside its record, which the caller
    /// overwrites: the notices and links files, and the sync state.
    private func discard(_ journal: UUID, stateDirectory: URL) throws {
        let files = FileManager.default
        let record = recordFile(journal).lastPathComponent
        let kept = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in kept where file.lastPathComponent.hasPrefix("\(journal.uuidString).") && file.lastPathComponent != record {
            try files.removeItem(at: file)
        }
        let state = stateDirectory.appending(path: journal.uuidString)
        if files.fileExists(atPath: state.path) {
            try files.removeItem(at: state)
        }
    }

    /// Names a fresh journal for the next start, which this device founds. Call on an emptied
    /// state directory.
    func startFresh() throws {
        try prepareDirectory()
        try JSONEncoder().encode(Joined(journal: UUID())).write(to: joinedFile, options: .atomic)
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        #endif
    }
}

/// How this device names itself in the journal's device list.
@MainActor
enum SyncDeviceInfo {
    static var name: String {
        #if os(iOS)
            // iOS answers with the device's kind ("iPhone") for every app that lacks the
            // user-assigned-name entitlement, so the model tells two of them apart.
            let given = UIDevice.current.name
            guard given == UIDevice.current.model || given == UIDevice.current.localizedModel else { return given }
            return SyncDeviceModelNames.byIdentifier[hardwareIdentifier] ?? given
        #elseif os(macOS)
            // The Sharing name in System Settings, read from the local configuration store:
            // `Host.current()` resolves the name through DNS on the calling thread.
            (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
        #else
            AndroidDeviceName.current
        #endif
    }

    #if os(iOS)
        /// `hw.machine`, such as `iPhone18,1`; a simulator answers with the model it stands for.
        private nonisolated static var hardwareIdentifier: String {
            #if targetEnvironment(simulator)
                ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
            #else
                var system = utsname()
                uname(&system)
                return withUnsafeBytes(of: &system.machine) {
                    String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) ?? ""
                }
            #endif
        }
    #endif

    nonisolated static var platform: String {
        #if os(iOS)
            "iOS"
        #elseif os(macOS)
            "macOS"
        #else
            "Android"
        #endif
    }
}

extension SyncMembershipRecord.Member {
    /// The device's display name, falling back to its platform when unnamed.
    nonisolated var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? platform : trimmed
    }

    /// Labels for `members` that leave unique names unchanged and disambiguate identical or
    /// look-alike device names (such as two `"iPhone"`s or two `"iPhone 17 Pro"`s) as
    /// `"<name> (1)"`, `"<name> (2)"`, ordered deterministically by `(addedAt, device)` so every
    /// device in the journal assigns the same labels.
    nonisolated static func disambiguatedNames(in members: [Self]) -> [SyncDeviceID: String] {
        let ordered = members.sorted { ($0.addedAt, $0.device) < ($1.addedAt, $1.device) }
        var groups: [[Self]] = []
        for member in ordered {
            let label = member.displayName
            if let index = groups.firstIndex(where: { PairingCode.namesLookAlike($0[0].displayName, label) }) {
                groups[index].append(member)
            } else {
                groups.append([member])
            }
        }
        var names: [SyncDeviceID: String] = [:]
        for group in groups {
            if group.count == 1 {
                names[group[0].device] = group[0].displayName
            } else {
                for (offset, member) in group.enumerated() {
                    names[member.device] = "\(member.displayName) (\(offset + 1))"
                }
            }
        }
        return names
    }

    /// Device ids in `members` that share a name (or look-alike name) with another member.
    nonisolated static func sharedNameDeviceIDs(in members: [Self]) -> Set<SyncDeviceID> {
        let names = disambiguatedNames(in: members)
        return Set(members.compactMap { member in
            names[member.device] != member.displayName ? member.device : nil
        })
    }
}
