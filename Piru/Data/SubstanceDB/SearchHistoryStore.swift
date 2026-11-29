import Foundation

/// Observable singleton recording the substances a user has tapped from search
/// results — the "Recently Searched" list on the Search landing. Stored as a
/// capped, most-recent-first list of canonical substance names in the App Group
/// UserDefaults (same suite as the other stores), one list per profile
/// (``ProfileScope/key(_:)``): what one journal looked up is no part of another.
///
/// This is search *history*, deliberately distinct from the dose-log "Recent"
/// list: it remembers what you looked up, not what you took.
@Observable @MainActor
final class SearchHistoryStore {
    static let shared = SearchHistoryStore()

    nonisolated static let storageKey = "piru.searchHistory.v1"
    private static let appGroupID = AppIdentity.appGroup
    private static let limit = 5

    /// Canonical substance names, most-recent first.
    private(set) var recent: [String] = []

    private let defaults: UserDefaults
    /// The key of the list for the profile whose journal is open.
    private let key: () -> String

    /// Designated init used by the shared singleton; tests use `forTesting`.
    private init(defaults: UserDefaults, key: @escaping () -> String) {
        self.defaults = defaults
        self.key = key
        load()
    }

    private convenience init() {
        let suite = UserDefaults(suiteName: Self.appGroupID) ?? .standard
        self.init(defaults: suite) { ProfileScope.key(Self.storageKey) }
    }

    /// Test-only factory that takes an explicit UserDefaults instance, and
    /// the profile's key when the test switches profiles.
    static func forTesting(
        defaults: UserDefaults, key: @escaping () -> String = { SearchHistoryStore.storageKey },
    ) -> SearchHistoryStore {
        SearchHistoryStore(defaults: defaults, key: key)
    }

    // MARK: - Mutations

    /// Record a tapped substance by its canonical name. Moves an existing entry
    /// to the front (case-insensitive), caps the list, and persists.
    func record(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recent.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recent.insert(trimmed, at: 0)
        if recent.count > Self.limit {
            recent.removeLast(recent.count - Self.limit)
        }
        persist()
    }

    func clear() {
        recent.removeAll()
        persist()
    }

    /// Re-reads the list from the suite: an import rewrote it, or another
    /// profile's journal opened.
    func reloadFromDefaults() {
        load()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = defaults.data(forKey: key()),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else {
            recent = []
            return
        }
        recent = Array(decoded.prefix(Self.limit))
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(recent) {
            defaults.set(data, forKey: key())
        }
    }
}
