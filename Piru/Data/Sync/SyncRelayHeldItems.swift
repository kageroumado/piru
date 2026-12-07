import Foundation

/// Relay items this device cannot open yet because their sender is not a member here, by item id
/// with when each was first seen. The inbox pages past them, so they never hold back newer items;
/// one waits at most ``maxAge``, and at most ``maxCount`` wait, the oldest dropped first.
final nonisolated class SyncRelayHeldItems: @unchecked Sendable {
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60
    static let maxCount = 256

    /// The held items of this install, kept in `UserDefaults` across launches.
    static let shared = SyncRelayHeldItems(defaultsKey: "sync.relay.held")

    private let lock = NSLock()
    private var items: [String: Date]
    private let defaultsKey: String?

    /// A set kept in memory only.
    init() {
        items = [:]
        defaultsKey = nil
    }

    private init(defaultsKey: String) {
        self.defaultsKey = defaultsKey
        let stored = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Double] ?? [:]
        items = stored.mapValues { Date(timeIntervalSince1970: $0) }
    }

    /// Holds `id`, first seen now unless it already waits. Answers `false` once it has waited
    /// ``maxAge``: the caller drops it, and it is held no longer.
    func hold(_ id: String, now: Date) -> Bool {
        update { items in
            let first = items[id] ?? now
            guard now.timeIntervalSince(first) < Self.maxAge else {
                items[id] = nil
                return false
            }
            items[id] = first
            return true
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

    /// The ids past their age or past ``maxCount``, the oldest first, no longer held: the caller
    /// acknowledges them so the relay deletes them.
    func expired(now: Date) -> [String] {
        update { items in
            var out = items.filter { now.timeIntervalSince($0.value) >= Self.maxAge }.map(\.key)
            for id in out {
                items[id] = nil
            }
            if items.count > Self.maxCount {
                let oldest = items.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.prefix(items.count - Self.maxCount).map(\.key)
                for id in oldest {
                    items[id] = nil
                }
                out += oldest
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

    private func update<T>(_ body: (inout [String: Date]) -> T) -> T {
        lock.withLock {
            let before = items
            let result = body(&items)
            if let defaultsKey, items != before {
                UserDefaults.standard.set(items.mapValues(\.timeIntervalSince1970), forKey: defaultsKey)
            }
            return result
        }
    }
}
