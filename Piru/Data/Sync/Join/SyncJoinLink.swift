import CryptoKit
import Foundation

/// Where the new device finds its welcome: its own mailbox, sealed to its agreement key by the
/// old device the person confirmed.
nonisolated protocol SyncJoinWelcomeInbox: Sendable {
    /// The welcome waiting for the new device of `confirmation`, from its old device, if one has
    /// arrived. Takes it out of the inbox.
    func takeWelcome(for confirmation: SyncJoinConfirmation) async throws -> SignedSyncJoinWelcome?
    /// Waits up to `wait` seconds for a welcome (when the transport supports long-polling).
    func takeWelcome(for confirmation: SyncJoinConfirmation, wait: Int) async throws -> SignedSyncJoinWelcome?
}

nonisolated extension SyncJoinWelcomeInbox {
    func takeWelcome(for confirmation: SyncJoinConfirmation, wait _: Int) async throws -> SignedSyncJoinWelcome? {
        try await takeWelcome(for: confirmation)
    }
}

/// What joining runs over: the code's rendezvous, the way a welcome is sent, and the way it
/// arrives. `nil` while this build links nowhere.
nonisolated struct SyncJoinLink: Sendable {
    let rendezvous: any SyncJoinRendezvous
    let delivery: any SyncJoinWelcomeDelivery
    let inbox: any SyncJoinWelcomeInbox

    /// The link for this device's mailbox: the relay this device uses
    /// (``SyncCoordinator/relayURL``), the development folder when a debug launch names one, and
    /// `nil` while the address of the person's own server is lost.
    static func current(identity: SyncIdentity) -> Self? {
        if let base = SyncCoordinator.relayURL {
            let relay = SyncRelayJoin(base: base, identity: identity)
            return Self(rendezvous: relay, delivery: relay, inbox: relay)
        }
        guard let root = SyncCoordinator.folder else { return nil }
        let folder = SyncFolderJoin(root: root.appending(path: "join"), mailbox: SyncJoinParty.mailbox(
            signingKey: identity.signingKey.publicKey.rawRepresentation,
        ))
        return Self(rendezvous: folder, delivery: folder, inbox: folder)
    }
}

/// The development folder standing in for the relay's join slots and mailboxes, so two
/// simulators on one Mac can join each other. A slot is a folder of numbered message files; a
/// welcome is a file named for the new device.
nonisolated struct SyncFolderJoin: SyncJoinRendezvous, SyncJoinWelcomeDelivery, SyncJoinWelcomeInbox {
    enum FolderError: Error {
        case slotClosed
    }

    let root: URL
    let mailbox: String

    private static let maxMessages = 8

    private func slotFolder(_ slot: String) -> URL {
        root.appending(path: "slots").appending(path: slot)
    }

    func post(_ body: Data, to slot: String) async throws {
        let folder = slotFolder(slot)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: folder.appending(path: "spent").path) else {
            throw FolderError.slotClosed
        }
        for _ in 0 ..< 20 {
            let existing = messageFiles(folder)
            let senders = Set(existing.map(\.from))
            guard existing.count < Self.maxMessages, senders.count < 2 || senders.contains(mailbox) else {
                throw FolderError.slotClosed
            }
            let name = String(format: "%04d", existing.count + 1) + "." + mailbox + ".msg"
            do {
                try body.write(to: folder.appending(path: name), options: .withoutOverwriting)
                return
            } catch {
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        throw FolderError.slotClosed
    }

    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage] {
        let folder = slotFolder(slot)
        let deadline = ContinuousClock.now + .seconds(wait)
        repeat {
            let found = messageFiles(folder).filter { $0.number > after }.compactMap { file in
                (try? Data(contentsOf: folder.appending(path: file.name)))
                    .map { SyncJoinSlotMessage(number: file.number, from: file.from, body: $0) }
            }
            if !found.isEmpty { return found }
            if FileManager.default.fileExists(atPath: folder.appending(path: "spent").path) {
                throw FolderError.slotClosed
            }
            try await Task.sleep(for: .milliseconds(300))
        } while ContinuousClock.now < deadline
        return []
    }

    func spend(_ slot: String) async throws {
        let folder = slotFolder(slot)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appending(path: "spent"))
    }

    private func messageFiles(_ folder: URL) -> [(name: String, number: Int, from: String)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name in
            let parts = name.split(separator: ".")
            guard parts.count == 3, parts[2] == "msg", let number = Int(parts[0]) else { return nil }
            return (name, number, String(parts[1]))
        }.sorted { $0.number < $1.number }
    }

    private func welcomeFile(_ device: SyncDeviceID) -> URL {
        root.appending(path: "welcome").appending(path: "\(device.rawValue.uuidString).json")
    }

    func deliver(_ welcome: SignedSyncJoinWelcome, to guest: SyncJoinParty) async throws {
        let file = welcomeFile(guest.device)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(welcome).write(to: file, options: .atomic)
    }

    func takeWelcome(for confirmation: SyncJoinConfirmation) async throws -> SignedSyncJoinWelcome? {
        let file = welcomeFile(confirmation.guest.device)
        guard let data = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.removeItem(at: file)
        return try JSONDecoder().decode(SignedSyncJoinWelcome.self, from: data)
    }
}
