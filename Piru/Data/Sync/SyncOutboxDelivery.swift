import Foundation
import Synchronization

/// The devices each outbox batch still has to reach, by batch sequence: what a relay send left
/// out because their mailboxes had no room (``SyncRelayError/undelivered(_:)``). Kept across
/// launches, so a batch goes to those devices only and never twice to the others.
final nonisolated class SyncUndeliveredStore: Sendable {
    private let pending: Mutex<[UInt64: [SyncDeviceID]]>
    /// Where the store is kept: in the sync state, which no backup holds, since it names peers.
    private let file: URL?

    /// A store kept in memory only.
    init() {
        pending = Mutex([:])
        file = nil
    }

    /// The store kept in `file` across launches.
    init(file: URL) {
        self.file = file
        let stored = (try? Data(contentsOf: file))
            .flatMap { try? JSONDecoder().decode([String: [UUID]].self, from: $0) } ?? [:]
        pending = Mutex(Dictionary(uniqueKeysWithValues: stored.compactMap { key, devices in
            UInt64(key).map { ($0, devices.map { SyncDeviceID($0) }) }
        }))
    }

    func devices(for sequence: UInt64) -> [SyncDeviceID]? {
        pending.withLock { $0[sequence] }
    }

    func set(_ devices: [SyncDeviceID]?, for sequence: UInt64) {
        pending.withLock { pending in
            pending[sequence] = devices
            guard let file else { return }
            let stored = Dictionary(uniqueKeysWithValues: pending.map { (String($0.key), $0.value.map(\.rawValue)) })
            SyncStateFile.write(stored, to: file)
        }
    }
}

/// Small JSON files in the sync state directory, which no backup holds.
nonisolated enum SyncStateFile {
    /// Writes `value` to `file` whole, in a folder excluded from backup. A failure leaves the
    /// file as it was; what it holds is kept again on the next change.
    static func write(_ value: some Encodable, to file: URL) {
        var folder = file.deletingLastPathComponent()
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              let data = try? JSONEncoder().encode(value)
        else { return }
        #if canImport(Darwin)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        #endif
        try? data.write(to: file, options: .atomic)
    }
}

/// Sends the outbox, oldest batch first, and forgets each batch once every recipient's mailbox
/// holds it. A batch that reached only some goes, on later passes, to the rest alone; the outbox
/// stops at it until then, so the batches after it keep their order.
nonisolated enum SyncOutboxDelivery {
    /// Devices that get each batch in one form: as it is, or as `transform` makes it for a reader
    /// of part of the journal (`nil` when nothing in a batch is for them). Each audience keeps its
    /// own account of who a partial send left out.
    struct Audience {
        let recipients: [SyncDeviceID]
        var undelivered: SyncUndeliveredStore
        var transform: ((Data) throws -> Data?)?
    }

    static func send(
        _ items: [(sequence: UInt64, envelope: Data)], to recipients: [SyncDeviceID], over transport: any SyncTransport,
        undelivered: SyncUndeliveredStore, acknowledge: (UInt64) throws -> Void,
        isCurrent: () -> Bool = { true },
    ) async throws {
        try await send(
            items, to: [Audience(recipients: recipients, undelivered: undelivered)], over: transport,
            acknowledge: acknowledge, isCurrent: isCurrent,
        )
    }

    /// Sends each batch to every audience and forgets it once all of them hold it.
    static func send(
        _ items: [(sequence: UInt64, envelope: Data)], to audiences: [Audience], over transport: any SyncTransport,
        acknowledge: (UInt64) throws -> Void, isCurrent: () -> Bool = { true },
    ) async throws {
        let audiences = audiences.filter { !$0.recipients.isEmpty }
        guard !audiences.isEmpty else { return }
        for item in items {
            guard isCurrent() else { return }
            for audience in audiences {
                let recipients = audience.recipients
                // Devices removed since the partial send are left out.
                let targets = audience.undelivered.devices(for: item.sequence).map { left in left.filter(recipients.contains) }
                    ?? recipients
                guard !targets.isEmpty else { continue }
                let envelope = try audience.transform.map { try $0(item.envelope) } ?? item.envelope
                guard let envelope else { continue }
                do {
                    try await transport.send(envelope, to: targets)
                } catch let SyncRelayError.undelivered(left) {
                    audience.undelivered.set(left, for: item.sequence)
                    throw SyncRelayError.undelivered(left)
                }
                audience.undelivered.set([], for: item.sequence)
            }
            try acknowledge(item.sequence)
            for audience in audiences {
                audience.undelivered.set(nil, for: item.sequence)
            }
        }
    }
}
