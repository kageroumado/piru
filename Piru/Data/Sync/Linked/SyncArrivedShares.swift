import Foundation
import Synchronization

/// The people who began sharing their journal with the owner and whose share the owner has yet to
/// see: each is named once at the top of the Journal (``ShareArrivedBanner``), until their journal
/// is opened or the notice is dismissed. Sync adds and drops from its own actor while the banner
/// acknowledges from the main actor, so every change is made under one lock.
nonisolated enum SyncArrivedShares {
    /// The sharers' ids joined by commas, oldest first, so a view can watch it with `@AppStorage`.
    static let key = DefaultsKey<String>.syncArrivedShares.name

    private static let lock = Mutex(())

    /// The ids in a value stored under ``key``.
    static func ids(in stored: String) -> [UUID] {
        stored.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }

    /// Everyone waiting to be named, oldest first.
    static func all(in defaults: UserDefaults = .standard) -> [UUID] {
        ids(in: defaults[.syncArrivedShares])
    }

    /// A journal `sharer` shares arrived on this device.
    static func add(_ sharer: UUID, in defaults: UserDefaults = .standard) {
        change(defaults) { $0.contains(sharer) ? $0 : $0 + [sharer] }
    }

    /// The owner saw that `sharer` shares with them.
    static func acknowledge(_ sharer: UUID, in defaults: UserDefaults = .standard) {
        change(defaults) { $0.filter { $0 != sharer } }
    }

    /// Drops everyone who no longer shares: `sharers` is who does.
    static func keep(only sharers: Set<UUID>, in defaults: UserDefaults = .standard) {
        change(defaults) { $0.filter(sharers.contains) }
    }

    private static func change(_ defaults: UserDefaults, _ body: ([UUID]) -> [UUID]) {
        lock.withLock { _ in
            let current = all(in: defaults)
            let next = body(current)
            guard next != current else { return }
            if next.isEmpty {
                defaults.remove(.syncArrivedShares)
            } else {
                defaults[.syncArrivedShares] = next.map(\.uuidString).joined(separator: ",")
            }
        }
    }
}
