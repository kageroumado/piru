import CryptoKit
import Foundation

/// A journal another person shares with this device's owner: the sharer's journal, which this
/// device mirrors into the sharer's profile store, and who both people are.
nonisolated struct SyncLinkedJournal: Codable, Hashable, Sendable {
    let journal: UUID
    /// The sharer's person id, as pairing named them.
    let sharer: UUID
    /// This device's owner as the sharer's journal names them: their pairing person id.
    let me: UUID
    /// What the People list shows for the sharer on a device that never paired with them.
    let sharerName: String
    /// The sharer's X25519 pairing key, raw.
    let sharerKey: Data
}

/// An invite the sharer sent and the other person has not answered yet.
nonisolated struct SyncPendingInvite: Codable, Hashable, Sendable {
    let id: UUID
    let journal: UUID
    let scope: SyncShareScope
    /// When it went out, in milliseconds: an invite unanswered for a day is sent again, since the
    /// relay keeps an item for a mailbox nobody has read for 24 hours.
    let sentAt: Int64
}

/// The files linking keeps beside the membership records: the journals shared with this device's
/// owner (`linked.json`), the invites the owner sent (`invites.json`), the stop notices sent
/// (`<journal>.stopped`), and the own records of the people the owner's journal follows
/// (`followed/`).
nonisolated extension SyncMembershipStore {
    private var linkedFile: URL {
        directory.appending(path: "linked.json")
    }

    private var invitesFile: URL {
        directory.appending(path: "invites.json")
    }

    var linkedJournals: [SyncLinkedJournal] {
        (try? Data(contentsOf: linkedFile)).flatMap { try? JSONDecoder().decode([SyncLinkedJournal].self, from: $0) } ?? []
    }

    func linked(_ journal: UUID) -> SyncLinkedJournal? {
        linkedJournals.first { $0.journal == journal }
    }

    /// Installs a journal shared with this device: its record, merged into any kept already, and
    /// the link. Answers whether the link is new here.
    @discardableResult
    func installLinked(_ link: SyncLinkedJournal, record: SyncMembershipRecord) throws -> Bool {
        guard record.journal == link.journal else { return false }
        if var existing = try self.record(for: link.journal) {
            guard existing.anchor == record.anchor else { return false }
            existing.merge(record)
            try save(existing)
        } else {
            guard let resolved = try? record.resolve(), resolved.owner != link.me else { return false }
            try save(record)
        }
        var links = linkedJournals
        guard !links.contains(where: { $0.journal == link.journal }) else { return false }
        links.append(link)
        try writeJSON(links, to: linkedFile)
        SyncLinkedSharers.record(links)
        return true
    }

    /// Forgets a journal shared with this device: the link, its record and its sync state.
    func removeLinked(_ journal: UUID, stateDirectory: URL) throws {
        let links = linkedJournals.filter { $0.journal != journal }
        try writeJSON(links, to: linkedFile)
        SyncLinkedSharers.record(links)
        let fileManager = FileManager.default
        for url in [
            directory.appending(path: "\(journal.uuidString).json"),
            directory.appending(path: "\(journal.uuidString).shared"),
            toldFile(journal),
            ownSentFile(journal),
            stateDirectory.appending(path: journal.uuidString),
        ]
            where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    // MARK: Invites

    var pendingInvites: [UUID: SyncPendingInvite] {
        (try? Data(contentsOf: invitesFile)).flatMap { try? JSONDecoder().decode([UUID: SyncPendingInvite].self, from: $0) } ?? [:]
    }

    func setPendingInvite(_ invite: SyncPendingInvite?, for person: UUID) throws {
        var invites = pendingInvites
        invites[person] = invite
        try writeJSON(invites, to: invitesFile)
    }

    // MARK: Stop notices

    private func stoppedFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).stopped")
    }

    /// The `stop` statements whose notice went out.
    func stopNoticesSent(_ journal: UUID) -> Set<String> {
        (try? Data(contentsOf: stoppedFile(journal))).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    func stopNoticeSent(_ id: String, journal: UUID) throws {
        try writeJSON(stopNoticesSent(journal).union([id]), to: stoppedFile(journal))
    }

    // MARK: Link notices

    private func toldFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).told")
    }

    /// The owner's devices told of the linked `journal` (``SignedSyncLinkNotice``).
    func linkNoticesSent(_ journal: UUID) -> Set<SyncDeviceID> {
        (try? Data(contentsOf: toldFile(journal))).flatMap { try? JSONDecoder().decode(Set<SyncDeviceID>.self, from: $0) } ?? []
    }

    func linkNoticeSent(to devices: Set<SyncDeviceID>, journal: UUID) throws {
        try writeJSON(linkNoticesSent(journal).union(devices), to: toldFile(journal))
    }

    // MARK: The owner's own record, sent to sharers

    private func ownSentFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).own")
    }

    /// The digest (``digest(_:)``) of the owner's own record as last sent to the sharer's devices
    /// of the linked `journal`.
    func ownRecordSent(_ journal: UUID) -> Data? {
        try? Data(contentsOf: ownSentFile(journal))
    }

    func setOwnRecordSent(_ digest: Data, journal: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try digest.write(to: ownSentFile(journal), options: .atomic)
    }

    // MARK: Followed records

    /// Where the own records of the people the owner's journal is shared with are kept, each by
    /// its journal and anchor (`<journal>.<anchor>.record`) beside the digest last sent of it to
    /// the owner's other devices (`.shared`), and the person each anchor is bound to
    /// (`bindings.json`): the one whose accept, or whose admission in the owner's record, brought it.
    private var followedDirectory: URL {
        directory.appending(path: "followed")
    }

    private var bindingsFile: URL {
        followedDirectory.appending(path: "bindings.json")
    }

    private func followedFile(_ record: SyncMembershipRecord, _ suffix: String) -> URL {
        followedDirectory.appending(path: "\(record.journal.uuidString).\(record.anchor).\(suffix)")
    }

    /// The person each followed anchor is bound to.
    private var followedBindings: [String: UUID] {
        (try? Data(contentsOf: bindingsFile)).flatMap { try? JSONDecoder().decode([String: UUID].self, from: $0) } ?? [:]
    }

    /// The people's own records this device holds (``SyncLinkedFollow``), each with the person it
    /// is bound to.
    var followedRecords: [(person: UUID, record: SyncMembershipRecord)] {
        let bindings = followedBindings
        let files = (try? FileManager.default.contentsOfDirectory(at: followedDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "record" }.sorted { $0.path < $1.path }.compactMap { file in
            guard let record = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(SyncMembershipRecord.self, from: $0) }),
                  let person = bindings[record.anchor]
            else { return nil }
            return (person, record)
        }
    }

    /// The own records bound to `person`.
    func followedRecords(of person: UUID) -> [SyncMembershipRecord] {
        followedRecords.filter { $0.person == person }.map(\.record)
    }

    /// Takes in `person`'s own record: merged into the one kept for its journal and anchor, or
    /// kept and its anchor bound to them when there is none. Answers whether it brought anything
    /// new. A record whose anchor is bound to another person is refused; a kept file that does not
    /// decode to that journal and anchor throws ``SyncMembershipStore/Unreadable``.
    @discardableResult
    func takeFollowed(_ incoming: SyncMembershipRecord, person: UUID) throws -> Bool {
        var bindings = followedBindings
        guard bindings[incoming.anchor].map({ $0 == person }) ?? true else { return false }
        let file = followedFile(incoming, "record")
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file),
                  var record = try? JSONDecoder().decode(SyncMembershipRecord.self, from: data),
                  record.journal == incoming.journal, record.anchor == incoming.anchor
            else { throw SyncMembershipStore.Unreadable() }
            guard record.merge(incoming) else { return false }
            try writeJSON(record, to: file)
            return true
        }
        guard (try? incoming.resolve()) != nil else { return false }
        if bindings[incoming.anchor] == nil {
            bindings[incoming.anchor] = person
            try writeJSON(bindings, to: bindingsFile)
        }
        try writeJSON(incoming, to: file)
        return true
    }

    /// Whether `record` holds anything this device has not sent the owner's other devices.
    func followedNeedsSharing(_ record: SyncMembershipRecord) -> Bool {
        (try? Data(contentsOf: followedFile(record, "shared"))) != SyncMembershipStore.digest(record)
    }

    func followedShared(_ record: SyncMembershipRecord) throws {
        try writeData(SyncMembershipStore.digest(record), to: followedFile(record, "shared"))
    }

    private func writeJSON(_ value: some Encodable, to file: URL) throws {
        try writeData(JSONEncoder().encode(value), to: file)
    }

    private func writeData(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

/// The people whose journals this device mirrors, readable from any isolation: their stores are
/// written by sync alone, so a session they share the old way is linked and never copied in.
nonisolated enum SyncLinkedSharers {
    private static let key = "sync.linkedSharers"

    /// Sharer to the owner's id in the sharer's journal, as strings.
    private static var stored: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static var all: Set<UUID> {
        Set(stored.keys.compactMap(UUID.init(uuidString:)))
    }

    /// The owner's id in `sharer`'s journal: what the owner's records there are bound to.
    static func me(for sharer: UUID) -> UUID? {
        stored[sharer.uuidString].flatMap(UUID.init(uuidString:))
    }

    static func record(_ links: [SyncLinkedJournal]) {
        UserDefaults.standard.set(
            Dictionary(links.map { ($0.sharer.uuidString, $0.me.uuidString) }, uniquingKeysWith: { first, _ in first }), forKey: key,
        )
    }
}

/// A linked journal as one of the owner's devices tells the owner's other devices of it, so each
/// mirrors it too: the link and the sharer's record, signed by the telling device under its own
/// context. A device takes it only from an active owner device of its own journal.
nonisolated struct SignedSyncLinkNotice: Codable, Hashable, Sendable {
    static let signingContext = Data("glass.kagerou.piru.sync.linked.v1\n".utf8)

    struct Notice: Codable, Hashable, Sendable {
        /// The journal of the devices this notice is for: the teller's own.
        let journal: UUID
        let link: SyncLinkedJournal
        let record: SyncMembershipRecord
    }

    let device: SyncDeviceID
    let payload: Data
    let signature: Data

    static func sign(_ notice: Notice, identity: SyncIdentity) throws -> Self {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(notice)
        return try Self(device: identity.device, payload: payload, signature: identity.signingKey.signature(for: signingContext + payload))
    }

    /// The notice, when the signer is an active device of `own`'s owner under the key it signed
    /// with, and it names `own`'s journal.
    func open(own: SyncMembershipRecord.Resolved) -> Notice? {
        guard let member = own.members[device], !member.removed, member.person == own.owner,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: member.signingKey),
              key.isValidSignature(signature, for: Self.signingContext + payload),
              let notice = try? JSONDecoder().decode(Notice.self, from: payload), notice.journal == own.journal
        else { return nil }
        return notice
    }
}
