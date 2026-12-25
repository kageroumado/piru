import Foundation

/// Groups multi-ingredient compound dose entries into a single collapsible
/// journal row without changing the underlying SwiftData schema.
///
/// Entries collapse when two or more rows in the same session share:
/// - the same non-empty ``DoseEntry/combinationName`` within ``timestampTolerance``, or
/// - the same non-empty ``DoseEntry/productName`` within ``timestampTolerance``
///   across at least two distinct substances (e.g. a 30-ingredient multivitamin).
///
/// Single-ingredient entries, repeated doses of a single-ingredient brand, and
/// administrations taken more than ``timestampTolerance`` apart remain separate.
nonisolated enum CompoundEntryGrouping {
    /// Maximum timestamp spread (seconds) between ingredients of one compound intake.
    static let timestampTolerance: TimeInterval = 60

    struct Candidate: Sendable {
        let id: UUID
        let substance: String
        let combinationName: String?
        let productName: String?
        let timestamp: Date
        let sessionID: UUID?
    }

    struct Compound: Identifiable, Equatable, Sendable {
        /// Stable identifier anchored to the first member in input order.
        let id: UUID
        /// Compound title shown on the collapsed row (`combinationName` or `productName`).
        let name: String
        /// Earliest timestamp among the grouped ingredients.
        let timestamp: Date
        /// Indices into the input array, in input order.
        let indices: [Int]
        /// Session shared by the grouped ingredients, if any.
        let sessionID: UUID?

        var ingredientCount: Int {
            indices.count
        }
    }

    enum Row: Equatable, Sendable {
        case single(Int)
        case compound(Compound)
    }

    private enum KeyKind: Hashable {
        case combination
        case product
    }

    private struct GroupKey: Hashable {
        let kind: KeyKind
        let normalizedName: String
        let sessionID: UUID?
    }

    /// Partition `candidates` into standalone entries and collapsible multi-ingredient
    /// compound rows while preserving the caller's input ordering.
    static func group(
        _ candidates: [Candidate],
        tolerance: TimeInterval = timestampTolerance,
    ) -> [Row] {
        guard candidates.count >= 2 else {
            return candidates.indices.map(Row.single)
        }

        var keyedIndices: [GroupKey: (displayName: String, indices: [Int])] = [:]
        for (index, candidate) in candidates.enumerated() {
            let trimmedCombo = candidate.combinationName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmedProduct = candidate.productName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key: GroupKey
            let displayName: String
            if !trimmedCombo.isEmpty {
                key = GroupKey(kind: .combination, normalizedName: trimmedCombo.lowercased(), sessionID: candidate.sessionID)
                displayName = trimmedCombo
            } else if !trimmedProduct.isEmpty {
                key = GroupKey(kind: .product, normalizedName: trimmedProduct.lowercased(), sessionID: candidate.sessionID)
                displayName = trimmedProduct
            } else {
                continue
            }
            if var existing = keyedIndices[key] {
                existing.indices.append(index)
                keyedIndices[key] = existing
            } else {
                keyedIndices[key] = (displayName, [index])
            }
        }

        var compoundsByLead: [Int: Compound] = [:]
        var foldedIndices: Set<Int> = []

        for (key, bucket) in keyedIndices where bucket.indices.count >= 2 {
            // Cluster chronologically so entries within `tolerance` of a cluster's
            // anchor time stay together regardless of input sort direction.
            let chronological = bucket.indices.sorted { lhs, rhs in
                let tL = candidates[lhs].timestamp
                let tR = candidates[rhs].timestamp
                return tL == tR ? lhs < rhs : tL < tR
            }

            var clusters: [[Int]] = []
            var current: [Int] = []
            var anchorTime: Date?

            for index in chronological {
                let time = candidates[index].timestamp
                if let anchor = anchorTime, time.timeIntervalSince(anchor) <= tolerance {
                    current.append(index)
                } else {
                    if !current.isEmpty { clusters.append(current) }
                    current = [index]
                    anchorTime = time
                }
            }
            if !current.isEmpty { clusters.append(current) }

            for cluster in clusters where cluster.count >= 2 {
                if key.kind == .product {
                    let distinctSubstances = Set(cluster.map { candidates[$0].substance.lowercased() })
                    guard distinctSubstances.count >= 2 else { continue }
                }

                let ordered = cluster.sorted()
                let leadIndex = ordered[0]
                let earliest = cluster.map { candidates[$0].timestamp }.min() ?? candidates[leadIndex].timestamp
                compoundsByLead[leadIndex] = Compound(
                    id: candidates[leadIndex].id,
                    name: bucket.displayName,
                    timestamp: earliest,
                    indices: ordered,
                    sessionID: key.sessionID,
                )
                for member in ordered.dropFirst() {
                    foldedIndices.insert(member)
                }
            }
        }

        var rows: [Row] = []
        rows.reserveCapacity(candidates.count)
        for index in candidates.indices {
            if let compound = compoundsByLead[index] {
                rows.append(.compound(compound))
            } else if !foldedIndices.contains(index) {
                rows.append(.single(index))
            }
        }
        return rows
    }

    /// Localized badge copy naming how many ingredients a compound row holds.
    static func ingredientCountLabel(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 ingredient")
            : String(localized: "\(count) ingredients")
    }
}

/// Tracks which collapsed compound rows are currently expanded in a journal view.
nonisolated struct CompoundExpansionState: Equatable, Sendable {
    private(set) var expandedIDs: Set<UUID> = []

    func isExpanded(_ id: UUID) -> Bool {
        expandedIDs.contains(id)
    }

    mutating func toggle(_ id: UUID) {
        if expandedIDs.contains(id) {
            expandedIDs.remove(id)
        } else {
            expandedIDs.insert(id)
        }
    }

    mutating func expand(_ id: UUID) {
        expandedIDs.insert(id)
    }

    mutating func collapse(_ id: UUID) {
        expandedIDs.remove(id)
    }

    mutating func collapseAll() {
        expandedIDs.removeAll()
    }
}
