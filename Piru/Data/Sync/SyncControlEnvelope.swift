import Foundation

/// What travels between devices besides the engine's batches and catch-up steps: the journal's
/// membership record, and the welcome the old device sends a new one. It shares the engine
/// envelope's JSON shape, one key naming the kind (`{"membership":…}`, `{"welcome":…}` beside
/// `{"batch":…}` and `{"reconcile":…}`), so a build that reads only engine envelopes refuses it as
/// one it cannot read and acknowledges it.
///
/// Neither kind needs a signature of its own: every statement of a record is signed by a member,
/// and a welcome is signed by the old device under the join context.
nonisolated enum SyncControlEnvelope: Codable, Sendable {
    case membership(SyncMembershipRecord)
    case welcome(SignedSyncJoinWelcome)

    private static let prefixes = [#"{"membership":"#, #"{"welcome":"#].map { Data($0.utf8) }

    /// The control envelope `data` holds, or `nil` for an engine envelope. Only bytes that begin
    /// with a control key are decoded, so a batch is parsed once, by the engine.
    static func peek(_ data: Data) -> Self? {
        guard prefixes.contains(where: { data.starts(with: $0) }) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    /// Whether `data` begins as a control envelope, decoded or not.
    static func isControl(_ data: Data) -> Bool {
        prefixes.contains { data.starts(with: $0) }
    }

    var encoded: Data {
        get throws {
            try JSONEncoder().encode(self)
        }
    }
}

/// How the journal's membership record travels with sync traffic. Each pass sends the record to
/// every other active member whenever it holds a statement this device has not sent yet (an
/// admission or removal signed here, or one that arrived from another device), and merges every
/// record that arrives. A device forwards what is new to it, so every member converges on the same
/// record, and a removed device's peers learn of the removal and stop sealing to it. The device
/// that signed a removal also sends the removed device that record once, so it learns it is out.
nonisolated enum SyncMembershipGossip {
    /// Sends `journal`'s record to its other active members when it changed since the last send,
    /// and to each device this one removed that has not been told yet.
    static func share(
        journal: UUID, members: SyncMembershipStore, identity: SyncIdentity, transport: any SyncTransport,
    ) async throws {
        guard let record = try members.record(for: journal) else { return }
        try await tellRemoved(record, members: members, identity: identity, transport: transport)
        guard members.needsSharing(record) else { return }
        let peers = try record.resolve().active.map(\.device).filter { $0 != identity.device }.sorted()
        if !peers.isEmpty {
            do {
                try await transport.send(SyncControlEnvelope.membership(record).encoded, to: peers)
            } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
                // Sent again whole on a later pass; merging a record twice changes nothing.
                return
            }
        }
        try members.markShared(record)
    }

    /// Sends each device this one removed the record that removes it, once: its only word that it
    /// is out, since nothing else is sealed to it again. A device whose mailbox is full is told on
    /// a later pass.
    private static func tellRemoved(
        _ record: SyncMembershipRecord, members: SyncMembershipStore, identity: SyncIdentity,
        transport: any SyncTransport,
    ) async throws {
        let owed = members.removalNotices(record.journal)
        guard !owed.isEmpty else { return }
        let resolved = try record.resolve()
        for device in owed.sorted() {
            if resolved.members[device]?.removed == true, device != identity.device {
                do {
                    try await transport.send(SyncControlEnvelope.membership(record).encoded, to: [device])
                } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
                    continue
                }
            }
            try members.noticeSent(to: device, journal: record.journal)
        }
    }

    /// The name of the device that removed this one from `journal`, when this device's record says
    /// it was removed: a record that arrived from the remover, or from any member, after the
    /// removal.
    static func removal(
        of identity: SyncIdentity, journal: UUID, members: SyncMembershipStore,
    ) -> String? {
        guard let record = try? members.record(for: journal), let resolved = try? record.resolve(),
              resolved.members[identity.device]?.removed == true
        else { return nil }
        let remover = record.statements.values.compactMap(\.statement)
            .first { $0.kind == .remove && $0.device == identity.device }?.signer
        return remover.flatMap { resolved.members[$0]?.name } ?? ""
    }

    /// Takes in a control envelope that arrived: a record for `journal` is merged into the one
    /// kept here. A welcome belongs to a join, which reads its own. Answers whether the record
    /// changed.
    static func take(
        _ control: SyncControlEnvelope?, journal: UUID, members: SyncMembershipStore, identity: SyncIdentity,
    ) throws -> Bool {
        guard case let .membership(record) = control, record.journal == journal else { return false }
        return try members.merge(record, identity: identity)
    }
}
