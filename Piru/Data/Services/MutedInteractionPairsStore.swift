import Foundation
import Observation

/// Recurring medication interaction pairs the user chose not to be prompted
/// about again in My Meds. Pairs are stored order-independently (`(A, B) == (B, A)`),
/// matched case- and alias-insensitively, and surfaced in Settings so any pair
/// can be unmuted. The manual Interaction Checker tool never reads this store.
@Observable @MainActor
final class MutedInteractionPairsStore {
    static let shared = MutedInteractionPairsStore()

    nonisolated static let storageKey = "mutedInteractionPairs"

    nonisolated struct MutedPair: Identifiable, Hashable, Sendable {
        /// Canonical lowercased sorted `"a|b"` key.
        let key: String
        let substanceA: String
        let substanceB: String

        var id: String {
            key
        }
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    private(set) var pairs: [MutedPair] {
        didSet {
            guard pairs != oldValue else { return }
            let encoded = pairs.map { "\($0.substanceA)|\($0.substanceB)" }
            if encoded.isEmpty {
                defaults.removeObject(forKey: Self.storageKey)
            } else {
                defaults.set(encoded, forKey: Self.storageKey)
            }
        }
    }

    var isEmpty: Bool {
        pairs.isEmpty
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pairs = Self.decode(defaults.stringArray(forKey: Self.storageKey) ?? [])
    }

    func reloadFromDefaults() {
        let stored = Self.decode(defaults.stringArray(forKey: Self.storageKey) ?? [])
        if stored != pairs { pairs = stored }
    }

    /// Order-independent normalized key for a pair of substance names.
    nonisolated static func pairKey(_ a: String, _ b: String) -> String {
        let left = a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let right = b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !left.isEmpty, !right.isEmpty else { return "" }
        return left <= right ? "\(left)|\(right)" : "\(right)|\(left)"
    }

    /// Resolves a substance name to its canonical library name when the batch
    /// cache is warm so brands and aliases collapse onto the same pair key.
    static func canonicalName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard SubstanceStore.shared.isBatchCacheWarm else { return trimmed }
        return SubstanceLibrary.lookup(trimmed)?.name ?? trimmed
    }

    /// Canonical order-independent pair key, resolving library aliases when warm.
    static func canonicalPairKey(_ a: String, _ b: String) -> String {
        pairKey(canonicalName(a), canonicalName(b))
    }

    /// Human-facing title for one side of a muted pair.
    static func displayTitle(for name: String, warmed: Bool = SubstanceStore.shared.isBatchCacheWarm) -> String {
        if warmed, let substance = SubstanceLibrary.lookup(name) {
            return substance.displayTitle
        }
        return CustomSubstanceStore.shared.first(whereName: name)?.resolvedDisplayName ?? name
    }

    func isMuted(_ a: String, _ b: String) -> Bool {
        let canonical = Self.canonicalPairKey(a, b)
        let raw = Self.pairKey(a, b)
        guard !canonical.isEmpty || !raw.isEmpty else { return false }
        return pairs.contains { $0.key == canonical || $0.key == raw }
    }

    func mute(_ a: String, _ b: String) {
        let nameA = Self.canonicalName(a)
        let nameB = Self.canonicalName(b)
        let key = Self.pairKey(nameA, nameB)
        guard !key.isEmpty, !pairs.contains(where: { $0.key == key }) else { return }
        let ordered = nameA.lowercased() <= nameB.lowercased() ? (nameA, nameB) : (nameB, nameA)
        pairs.append(MutedPair(key: key, substanceA: ordered.0, substanceB: ordered.1))
    }

    func unmute(_ a: String, _ b: String) {
        let canonical = Self.canonicalPairKey(a, b)
        let raw = Self.pairKey(a, b)
        pairs.removeAll { $0.key == canonical || $0.key == raw }
    }

    func unmute(key: String) {
        pairs.removeAll { $0.key == key }
    }

    func unmuteAll() {
        pairs = []
    }

    /// Removes any warning whose substance pair has been muted.
    func filteringUnmuted(_ warnings: [InteractionResult]) -> [InteractionResult] {
        guard !pairs.isEmpty else { return warnings }
        return warnings.filter { !isMuted($0.substanceA, $0.substanceB) }
    }

    private nonisolated static func decode(_ raw: [String]) -> [MutedPair] {
        var seen = Set<String>()
        var decoded: [MutedPair] = []
        for entry in raw {
            let parts = entry.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let a = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let b = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let key = pairKey(a, b)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            let ordered = a.lowercased() <= b.lowercased() ? (a, b) : (b, a)
            decoded.append(MutedPair(key: key, substanceA: ordered.0, substanceB: ordered.1))
        }
        return decoded
    }
}
