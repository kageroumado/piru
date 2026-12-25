import Foundation
import Observation

/// Substances pinned above search in ``InteractionCheckerView`` for one-tap
/// access. Order is preserved as pinned, deduplicated case-insensitively, and
/// capped at ``maxPinned`` so the strip stays compact.
@Observable @MainActor
final class PinnedInteractionSubstancesStore {
    static let shared = PinnedInteractionSubstancesStore()

    nonisolated static let storageKey = "interactionCheckerPinnedSubstances"
    nonisolated static let maxPinned = 12

    @ObservationIgnored
    private let defaults: UserDefaults

    private(set) var substances: [String] {
        didSet {
            guard substances != oldValue else { return }
            if substances.isEmpty {
                defaults.removeObject(forKey: Self.storageKey)
            } else {
                defaults.set(substances, forKey: Self.storageKey)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        substances = Self.normalized(defaults.stringArray(forKey: Self.storageKey) ?? [])
    }

    func reloadFromDefaults() {
        let stored = Self.normalized(defaults.stringArray(forKey: Self.storageKey) ?? [])
        if stored != substances { substances = stored }
    }

    func isPinned(_ name: String) -> Bool {
        let key = Self.canonicalKey(name)
        guard !key.isEmpty else { return false }
        return substances.contains { Self.canonicalKey($0) == key }
    }

    @discardableResult
    func pin(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isPinned(trimmed), substances.count < Self.maxPinned else {
            return false
        }
        substances.append(trimmed)
        return true
    }

    func unpin(_ name: String) {
        let key = Self.canonicalKey(name)
        guard !key.isEmpty else { return }
        substances.removeAll { Self.canonicalKey($0) == key }
    }

    func toggle(_ name: String) {
        if isPinned(name) {
            unpin(name)
        } else {
            pin(name)
        }
    }

    private nonisolated static func canonicalKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private nonisolated static func normalized(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmed.lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(trimmed)
            if result.count == maxPinned { break }
        }
        return result
    }
}
