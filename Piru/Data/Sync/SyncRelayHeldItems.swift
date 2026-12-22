import Foundation

/// Relay items this device cannot open yet because their sender is not a member here, by item id
/// with the relay mailbox that sent each and when each was first seen. The inbox pages past them,
/// so they never hold back newer items. One waits at most ``maxAge``.
///
/// Anyone can send to a mailbox, so a flood from one sender must never push out another's item,
/// such as the first one from a device about to join. Each sender keeps at most ``maxPerSender``,
/// its oldest dropped first; past ``maxCount`` in all, the oldest item of the sender holding the
/// most goes, so a sender holding no more than its share keeps everything.
final nonisolated class SyncRelayHeldItems: @unchecked Sendable {
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60
    static let maxCount = 256
    static let maxPerSender = 32

    private struct Item: Codable, Equatable {
        let from: String
        let first: Date
    }

    private let lock = NSLock()
    private var items: [String: Item]
    /// Where the set is kept across launches: in the sync state, which no backup holds, since
    /// it names peers' mailboxes.
    private let file: URL?

    /// A set kept in memory only.
    init() {
        items = [:]
        file = nil
    }

    private init(file: URL) {
        self.file = file
        items = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Item].self, from: $0) } ?? [:]
    }

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var cache: [URL: SyncRelayHeldItems] = [:]

    /// The set kept in `file`, one instance per file, so every transport over it shares it.
    static func stored(in file: URL) -> SyncRelayHeldItems {
        cacheLock.withLock {
            if let held = cache[file] { return held }
            let held = SyncRelayHeldItems(file: file)
            cache[file] = held
            return held
        }
    }

    /// Holds `id`, sent from the relay mailbox `from`, first seen now unless it already waits.
    /// Answers `false` once it has waited ``maxAge``: the caller drops it, and it is held no longer.
    func hold(_ id: String, from: String, now: Date) -> Bool {
        holdBatch([(id: id, from: from)], now: now).isEmpty
    }

    /// Holds a page of `(id, from)` items in one atomic disk write, returning the ids that have
    /// already exceeded ``maxAge`` and should be dropped.
    func holdBatch(_ batch: [(id: String, from: String)], now: Date) -> [String] {
        guard !batch.isEmpty else { return [] }
        return update { items in
            var dropped: [String] = []
            for entry in batch {
                let item = items[entry.id] ?? Item(from: entry.from, first: now)
                if now.timeIntervalSince(item.first) >= Self.maxAge {
                    items[entry.id] = nil
                    dropped.append(entry.id)
                } else {
                    items[entry.id] = item
                }
            }
            return dropped
        }
    }

    func contains(_ id: String) -> Bool {
        lock.withLock { items[id] != nil }
    }

    /// Stops holding `ids`: they opened, or were dropped.
    func release(_ ids: some Sequence<String>) {
        update { items in
            for id in ids {
                items[id] = nil
            }
        }
    }

    /// The ids past their age, past their sender's ``maxPerSender`` or past ``maxCount``, no
    /// longer held: the caller acknowledges them so the relay deletes them.
    func expired(now: Date) -> [String] {
        update { items in
            var out = items.filter { now.timeIntervalSince($0.value.first) >= Self.maxAge }.map(\.key)
            for id in out {
                items[id] = nil
            }
            // Each sender's items, oldest first; the item id breaks ties, since ids sort by arrival.
            var bySender = Dictionary(grouping: items, by: \.value.from).mapValues { held in
                held.sorted { ($0.value.first, $0.key) < ($1.value.first, $1.key) }.map(\.key)
            }
            for (sender, ids) in bySender where ids.count > Self.maxPerSender {
                out += ids.prefix(ids.count - Self.maxPerSender)
                bySender[sender] = Array(ids.suffix(Self.maxPerSender))
            }
            var count = bySender.values.reduce(0) { $0 + $1.count }
            while count > Self.maxCount, let sender = bySender.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) })?.key {
                out.append(bySender[sender]!.removeFirst())
                count -= 1
            }
            for id in out {
                items[id] = nil
            }
            return out
        }
    }

    func removeAll() {
        update { $0 = [:] }
    }

    var count: Int {
        lock.withLock { items.count }
    }

    private func update<T>(_ body: (inout [String: Item]) -> T) -> T {
        lock.withLock {
            let before = items
            let result = body(&items)
            if let file, items != before {
                SyncStateFile.write(items, to: file)
            }
            return result
        }
    }
}
