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
    /// The sharer's name as pairing gave it: what the local profile their mirror leaves behind
    /// is called (``SyncLinkedMirror/endMirror(_:directory:)``).
    let sharerName: String
    /// The sharer's X25519 pairing key, raw.
    let sharerKey: Data
}

/// An invite this device sent and the other person has not answered yet, tied to the share it
/// was sent under: once that share is no longer in force, on a stop or a newer share from any
/// owner device, it is dropped (``SyncLinkedFollow/isInForce(_:for:in:)``).
nonisolated struct SyncPendingInvite: Codable, Hashable, Sendable {
    let id: UUID
    let journal: UUID
    /// The id of the share it was sent under.
    let share: String
    let scope: SyncShareScope
    /// When it went out, in milliseconds: an invite unanswered for a day is sent again, since the
    /// relay keeps an item for a mailbox nobody has read for 24 hours.
    let sentAt: Int64
}

/// The files linking keeps beside the membership records: the journals shared with this device's
/// owner (`linked.json`), the invites the owner sent (`invites.json`), each journal's links record
/// (`<journal>.links.json`, ``SyncLinksRecord``) with what was last sent of it, and the own records
/// of the people the owner's journal follows (`followed/`).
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

    /// Installs a journal shared with this device: its record and the part of its links record
    /// about this device's owner, each merged into any kept already, and the link. A journal the
    /// owner left under the share that part holds stays out (``hasLeft(_:share:)``). Answers
    /// whether the link is new here.
    @discardableResult
    func installLinked(_ link: SyncLinkedJournal, record: SyncMembershipRecord, links: SyncLinksRecord) throws -> Bool {
        guard record.journal == link.journal, links.journal == link.journal else { return false }
        if let sharer = try? record.resolve(), hasLeft(link.journal, share: links.resolve(sharer).people[link.me]?.share) {
            return false
        }
        if var existing = try self.record(for: link.journal) {
            guard existing.anchor == record.anchor else { return false }
            existing.merge(record)
            try save(existing)
        } else {
            guard (try? record.resolve()) != nil else { return false }
            try save(record)
        }
        try mergeLinked(links, link: link)
        var all = linkedJournals
        guard !all.contains(where: { $0.journal == link.journal }) else { return false }
        all.append(link)
        try writeJSON(all, to: linkedFile)
        SyncLinkedSharers.record(all)
        return true
    }

    /// Takes in what a sharer's device sent of a shared journal's links record, checked against
    /// the sharer's record kept here: the statements about this device's owner go into its links
    /// record, and those about the other people it is shared with replace the other readers' parts
    /// kept (``peers(for:)``), as far as each is still sent: a person no longer in it is no longer
    /// shared with. Every stop and tombstone kept stays, so an older part never shares a stopped
    /// reader again here. Answers whether it brought anything new.
    @discardableResult
    func mergeLinked(_ incoming: SyncLinksRecord, link: SyncLinkedJournal) throws -> Bool {
        guard let sharer = try? record(for: link.journal)?.resolve() else { return false }
        var links = links(for: link.journal)
        let mine = links.merge(incoming, own: sharer, person: link.me)
        if mine {
            try saveLinks(links)
        }
        let others = incoming.persons.subtracting([link.me])
        let kept = peers(for: link.journal)
        var peers = kept.projection(for: others).union(kept.stops()).keepingTombstones(of: kept)
        peers.merge(incoming.projection(for: others), own: sharer, takingTombstones: false)
        guard peers != kept else { return mine }
        try writeJSON(peers, to: peersFile(link.journal))
        return true
    }

    /// What a shared journal's engine merges under: the sharer's devices, this device's owner's
    /// and the other readers', as the sharer's records kept here resolve them. The other readers'
    /// devices let it take what they wrote, which the sharer's devices pass on in catch-up.
    func linkedMembership(_ link: SyncLinkedJournal) -> SyncMembership? {
        guard let sharer = try? record(for: link.journal)?.resolve() else { return nil }
        let mine = links(for: link.journal)
        let peers = peers(for: link.journal)
        return mine.union(peers).keepingTombstones(of: mine, peers).resolve(sharer).membership(over: sharer)
    }

    private func peersFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).peers.json")
    }

    /// The parts of a shared journal's links record about the other people it is shared with, as
    /// the sharer's devices last sent them. Empty when there are none or they do not decode.
    func peers(for journal: UUID) -> SyncLinksRecord {
        (try? Data(contentsOf: peersFile(journal))).flatMap { try? JSONDecoder().decode(SyncLinksRecord.self, from: $0) }
            ?? SyncLinksRecord(journal: journal)
    }

    /// Forgets a journal shared with this device: the link, its records and its sync state.
    func removeLinked(_ journal: UUID, stateDirectory: URL) throws {
        let links = linkedJournals.filter { $0.journal != journal }
        try writeJSON(links, to: linkedFile)
        SyncLinkedSharers.record(links)
        let fileManager = FileManager.default
        for url in [
            directory.appending(path: "\(journal.uuidString).json"),
            recordSentFile(journal),
            linksFile(journal),
            peersFile(journal),
            toldFile(journal),
            ownSentFile(journal),
            stateDirectory.appending(path: journal.uuidString),
        ]
            where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    // MARK: Links records

    private func linksFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).links.json")
    }

    /// `journal`'s links record kept here: whole for the owner's journal, the part about the owner
    /// for a journal shared with them. Empty when there is none or it does not decode.
    func links(for journal: UUID) -> SyncLinksRecord {
        (try? Data(contentsOf: linksFile(journal))).flatMap { try? JSONDecoder().decode(SyncLinksRecord.self, from: $0) }
            ?? SyncLinksRecord(journal: journal)
    }

    func saveLinks(_ links: SyncLinksRecord) throws {
        try writeJSON(links, to: linksFile(links.journal))
    }

    /// What a copy sent is checked against: the links record's digest and the membership
    /// record's, which says whose statements count.
    private static func linksDigest(_ links: SyncLinksRecord, _ record: SyncMembershipRecord) -> Data {
        links.digest + digest(record)
    }

    private func linksSentFile(_ journal: UUID, _ person: UUID?) -> URL {
        directory.appending(path: "\(journal.uuidString).links.\(person?.uuidString ?? "owner").sent")
    }

    /// Whether `links`, with `record` beside it, holds anything not sent yet: to the owner's other
    /// devices for `person` `nil`, to that person's devices otherwise.
    func linksNeedSending(_ links: SyncLinksRecord, record: SyncMembershipRecord, to person: UUID?) -> Bool {
        (try? Data(contentsOf: linksSentFile(links.journal, person))) != Self.linksDigest(links, record)
    }

    func linksSent(_ links: SyncLinksRecord, record: SyncMembershipRecord, to person: UUID?) throws {
        try writeData(Self.linksDigest(links, record), to: linksSentFile(links.journal, person))
    }

    // MARK: The membership record, sent

    private func recordSentFile(_ journal: UUID) -> URL {
        directory.appending(path: "\(journal.uuidString).record.sent")
    }

    /// The digest (``digest(_:)``) of `journal`'s record as last sent to each device, so a device
    /// admitted later, an owner device or a reader device, is sent the record as it is then.
    func recordSent(_ journal: UUID) -> [SyncDeviceID: Data] {
        (try? Data(contentsOf: recordSentFile(journal))).flatMap { try? JSONDecoder().decode([SyncDeviceID: Data].self, from: $0) } ?? [:]
    }

    /// Notes that `devices` were sent `record` as it stands.
    func recordSent(_ record: SyncMembershipRecord, to devices: [SyncDeviceID]) throws {
        guard !devices.isEmpty else { return }
        var sent = recordSent(record.journal)
        for device in devices {
            sent[device] = Self.digest(record)
        }
        try writeJSON(sent, to: recordSentFile(record.journal))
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

    /// Drops each pending invite whose share is no longer in force in `resolved`, the owner's
    /// links record. Answers the invites left.
    @discardableResult
    func dropStaleInvites(_ resolved: SyncLinksRecord.Resolved) throws -> [UUID: SyncPendingInvite] {
        let invites = pendingInvites
        let kept = invites.filter { SyncLinkedFollow.isInForce($0.value, for: $0.key, in: resolved) }
        if kept != invites {
            try writeJSON(kept, to: invitesFile)
        }
        return kept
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

    /// The digest (``digest(_:)``) of the owner's own record as last sent to each of the sharer's
    /// devices of the linked `journal`, so a device the sharer adds later is sent it too.
    func ownRecordSent(_ journal: UUID) -> [SyncDeviceID: Data] {
        (try? Data(contentsOf: ownSentFile(journal))).flatMap { try? JSONDecoder().decode([SyncDeviceID: Data].self, from: $0) } ?? [:]
    }

    func setOwnRecordSent(_ digest: Data, to devices: [SyncDeviceID], journal: UUID) throws {
        var sent = ownRecordSent(journal)
        for device in devices {
            sent[device] = digest
        }
        try writeJSON(sent, to: ownSentFile(journal))
    }

    // MARK: Followed records

    /// Where the own records of the people the owner's journal is shared with are kept, each by
    /// its journal and anchor (`<journal>.<anchor>.record`) beside the digest last sent of it to
    /// each of the owner's other devices (`.shared`).
    private var followedDirectory: URL {
        directory.appending(path: "followed")
    }

    private func followedFile(journal: UUID, anchor: String, _ suffix: String) -> URL {
        followedDirectory.appending(path: "\(journal.uuidString).\(anchor).\(suffix)")
    }

    /// The people's own records this device holds (``SyncLinkedFollow``).
    var followedRecords: [SyncMembershipRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: followedDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "record" }.sorted { $0.path < $1.path }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SyncMembershipRecord.self, from: $0) }
        }
    }

    /// The own record kept for `anchor`.
    func followedRecord(anchor: String) -> SyncMembershipRecord? {
        followedRecords.first { $0.anchor == anchor }
    }

    /// Takes in a person's own record: merged into the one kept for its journal and anchor, or kept
    /// when there is none. Answers whether it brought anything new. A kept file that does not
    /// decode to that journal and anchor throws ``SyncMembershipStore/Unreadable``.
    @discardableResult
    func takeFollowed(_ incoming: SyncMembershipRecord) throws -> Bool {
        let file = followedFile(journal: incoming.journal, anchor: incoming.anchor, "record")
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
        try writeJSON(incoming, to: file)
        return true
    }

    /// The digest of `record` as last sent to each of the owner's other devices.
    private func followedSent(_ record: SyncMembershipRecord) -> [SyncDeviceID: Data] {
        (try? Data(contentsOf: followedFile(journal: record.journal, anchor: record.anchor, "shared")))
            .flatMap { try? JSONDecoder().decode([SyncDeviceID: Data].self, from: $0) } ?? [:]
    }

    /// Those of `devices`, the owner's other devices, that have not been sent `record` as it is:
    /// a device that became steward, or joined, since the last send is sent it too.
    func followedOwed(_ record: SyncMembershipRecord, to devices: [SyncDeviceID]) -> [SyncDeviceID] {
        let sent = followedSent(record), digest = SyncMembershipStore.digest(record)
        return devices.filter { sent[$0] != digest }
    }

    func followedShared(_ record: SyncMembershipRecord, with devices: [SyncDeviceID]) throws {
        var sent = followedSent(record)
        for device in devices {
            sent[device] = SyncMembershipStore.digest(record)
        }
        try writeJSON(sent, to: followedFile(journal: record.journal, anchor: record.anchor, "shared"))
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

    /// The defaults the sharers are kept in. `UserDefaults` is thread-safe; the SDK does not mark
    /// it `Sendable`.
    final nonisolated class Storage: @unchecked Sendable {
        let defaults: UserDefaults

        init(_ defaults: UserDefaults) {
            self.defaults = defaults
        }
    }

    /// Where the running code keeps them: the app's standard defaults. A test binds its own suite,
    /// so the links it installs stay out of every other test's.
    @TaskLocal static var storage = Storage(.standard)

    /// Sharer to the owner's id in the sharer's journal, as strings.
    private static var stored: [String: String] {
        storage.defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static var all: Set<UUID> {
        Set(stored.keys.compactMap(UUID.init(uuidString:)))
    }

    /// The owner's id in `sharer`'s journal: what the owner's records there are bound to.
    static func me(for sharer: UUID) -> UUID? {
        stored[sharer.uuidString].flatMap(UUID.init(uuidString:))
    }

    static func record(_ links: [SyncLinkedJournal]) {
        let next = Dictionary(links.map { ($0.sharer.uuidString, $0.me.uuidString) }, uniquingKeysWith: { first, _ in first })
        let changed = next != stored
        storage.defaults.set(next, forKey: key)
        SyncArrivedShares.keep(only: Set(links.map(\.sharer)), in: storage.defaults)
        if changed {
            // UserDefaults is not observed: the switcher and the For chip redraw on this.
            Task(name: "Linked sharers changed") { @MainActor in ProfileDirectory.shared.linkedSharersChanged() }
        }
    }
}

/// A linked journal as one of the owner's devices tells the owner's other devices of it, so each
/// mirrors it too: the link, the sharer's record and the part of its links record about the owner,
/// signed by the telling device under its own context. A device takes it only from an active owner
/// device of its own journal.
nonisolated struct SignedSyncLinkNotice: Codable, Hashable, Sendable {
    static let signingContext = Data("glass.kagerou.piru.sync.linked.v1\n".utf8)

    struct Notice: Codable, Hashable, Sendable {
        /// The journal of the devices this notice is for: the teller's own.
        let journal: UUID
        let link: SyncLinkedJournal
        let record: SyncMembershipRecord
        let links: SyncLinksRecord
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
