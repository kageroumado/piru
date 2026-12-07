import Foundation

/// An envelope waiting for this device, and the id the transport acknowledges it by.
nonisolated struct SyncIncoming: Hashable, Sendable {
    let id: String
    let envelope: Data
    /// The device whose key sealed it, when the transport authenticates senders (the relay).
    var sender: SyncDeviceID?
}

/// What carries sealed envelopes between a journal's devices: the relay, or in development a
/// shared folder. It sees only sealed bytes and device ids.
nonisolated protocol SyncTransport: Sendable {
    /// Delivers `envelope` to each of `devices`. Returns once the transport holds it for them.
    func send(_ envelope: Data, to devices: [SyncDeviceID]) async throws
    /// Envelopes waiting for this device, oldest first.
    func incoming() async throws -> [SyncIncoming]
    /// Forgets envelopes this device has taken.
    func acknowledge(_ ids: [String]) async throws
}

/// Where one journal syncs: its id, who takes part, and the transport.
nonisolated struct SyncLink: Sendable {
    let journal: UUID
    let membership: SyncMembership
    let transport: any SyncTransport
}

/// A folder every device can reach, standing in for the relay in development: two simulators on
/// one Mac sync through it. Each device has a mailbox folder; sending writes a file into each
/// recipient's. The folder also holds the journal's id and every device's public keys, which is
/// how devices find each other here, in place of joining.
nonisolated struct SyncFolderTransport: SyncTransport {
    let root: URL
    let device: SyncDeviceID

    private var mailbox: URL {
        root.appending(path: "mailbox").appending(path: device.rawValue.uuidString)
    }

    func send(_ envelope: Data, to devices: [SyncDeviceID]) async throws {
        for recipient in devices {
            let folder = root.appending(path: "mailbox").appending(path: recipient.rawValue.uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let micros = String(Int64(Date().timeIntervalSince1970 * 1_000_000))
            let name = String(repeating: "0", count: max(0, 20 - micros.count)) + micros + "-\(UUID().uuidString).envelope"
            try envelope.write(to: folder.appending(path: name), options: .atomic)
        }
    }

    func incoming() async throws -> [SyncIncoming] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: mailbox.path)) ?? []
        return names.filter { $0.hasSuffix(".envelope") }.sorted().compactMap { name in
            (try? Data(contentsOf: mailbox.appending(path: name))).map { SyncIncoming(id: name, envelope: $0) }
        }
    }

    func acknowledge(_ ids: [String]) async throws {
        for id in ids {
            try? FileManager.default.removeItem(at: mailbox.appending(path: id))
        }
    }

    private struct Journal: Codable {
        let journal: UUID
        let owner: UUID
    }

    private struct Member: Codable {
        let device: SyncDeviceID
        let entry: SyncMembership.Device
    }

    /// The folder's journal id, making the journal when the folder has none.
    static func journal(root: URL) throws -> UUID {
        try folderJournal(root: root).journal
    }

    private static func folderJournal(root: URL) throws -> Journal {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let journalFile = root.appending(path: "journal.json")
        if !FileManager.default.fileExists(atPath: journalFile.path) {
            try? JSONEncoder().encode(Journal(journal: UUID(), owner: UUID())).write(to: journalFile, options: .withoutOverwriting)
        }
        return try JSONDecoder().decode(Journal.self, from: Data(contentsOf: journalFile))
    }

    /// Joins the folder's journal as one of the owner's devices, making the journal if the folder
    /// has none, and answers the link with every device registered so far.
    static func link(root: URL, identity: SyncIdentity) throws -> SyncLink {
        let members = root.appending(path: "members")
        try FileManager.default.createDirectory(at: members, withIntermediateDirectories: true)
        let journal = try folderJournal(root: root)
        let mine = members.appending(path: "\(identity.device.rawValue.uuidString).json")
        try JSONEncoder().encode(Member(device: identity.device, entry: identity.member(person: journal.owner)))
            .write(to: mine, options: .atomic)
        var membership = SyncMembership(owner: journal.owner)
        for name in try FileManager.default.contentsOfDirectory(atPath: members.path) where name.hasSuffix(".json") {
            if let member = try? JSONDecoder().decode(Member.self, from: Data(contentsOf: members.appending(path: name))) {
                membership.devices[member.device] = member.entry
            }
        }
        return SyncLink(
            journal: journal.journal, membership: membership, transport: Self(root: root, device: identity.device),
        )
    }
}
