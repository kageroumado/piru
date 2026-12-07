import Foundation

/// The devices each outbox batch still has to reach, by batch sequence: what a relay send left
/// out because their mailboxes had no room (``SyncRelayError/undelivered(_:)``). Kept across
/// launches, so a batch goes to those devices only and never twice to the others.
final nonisolated class SyncUndeliveredStore: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [UInt64: [SyncDeviceID]]
    private let defaultsKey: String?

    /// A store kept in memory only.
    init() {
        pending = [:]
        defaultsKey = nil
    }

    /// The store for `journal`'s outbox on this install, in `UserDefaults`.
    init(journal: UUID) {
        let key = "sync.outbox.undelivered.\(journal.uuidString)"
        defaultsKey = key
        let stored = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([String: [UUID]].self, from: $0) } ?? [:]
        pending = Dictionary(uniqueKeysWithValues: stored.compactMap { key, devices in
            UInt64(key).map { ($0, devices.map { SyncDeviceID($0) }) }
        })
    }

    func devices(for sequence: UInt64) -> [SyncDeviceID]? {
        lock.withLock { pending[sequence] }
    }

    func set(_ devices: [SyncDeviceID]?, for sequence: UInt64) {
        lock.withLock {
            pending[sequence] = devices
            guard let defaultsKey else { return }
            let stored = Dictionary(uniqueKeysWithValues: pending.map { (String($0.key), $0.value.map(\.rawValue)) })
            UserDefaults.standard.set(try? JSONEncoder().encode(stored), forKey: defaultsKey)
        }
    }
}

/// Sends the outbox, oldest batch first, and forgets each batch once every recipient's mailbox
/// holds it. A batch that reached only some goes, on later passes, to the rest alone; the outbox
/// stops at it until then, so the batches after it keep their order.
nonisolated enum SyncOutboxDelivery {
    static func send(
        _ items: [(sequence: UInt64, envelope: Data)], to recipients: [SyncDeviceID], over transport: any SyncTransport,
        undelivered: SyncUndeliveredStore, acknowledge: (UInt64) throws -> Void,
        isCurrent: () -> Bool = { true },
    ) async throws {
        guard !recipients.isEmpty else { return }
        for item in items {
            guard isCurrent() else { return }
            // Devices removed since the partial send are left out.
            let targets = undelivered.devices(for: item.sequence).map { left in left.filter(recipients.contains) } ?? recipients
            if !targets.isEmpty {
                do {
                    try await transport.send(item.envelope, to: targets)
                } catch let SyncRelayError.undelivered(left) {
                    undelivered.set(left, for: item.sequence)
                    throw SyncRelayError.undelivered(left)
                }
            }
            try acknowledge(item.sequence)
            undelivered.set(nil, for: item.sequence)
        }
    }
}
