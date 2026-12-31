import Foundation

/// Which doses are copies of another, and which copy of each stays.
///
/// An exact duplicate shares ``JournalDose/dedupKey`` with another dose, the key the import
/// skips repeats by, and its ``JournalDose/form``. A near duplicate has the same substance,
/// form, amount, unit and route, with µ (U+00B5) and μ (U+03BC) read as one, and lies within
/// ``Constants/nearWindow`` of the dose before it in its chain, so three doses 40 seconds apart
/// are one group.
nonisolated enum JournalDuplicates {
    enum Constants {
        /// The longest gap between two doses of a near-duplicate chain.
        static let nearWindow: TimeInterval = 60
    }

    /// One dose and its copies.
    struct Group: Identifiable, Sendable {
        /// The copy that stays.
        let keep: JournalDose
        /// The copies that go, oldest first.
        let copies: [JournalDose]
        /// Found by the 60-second rule rather than an identical key.
        let isNear: Bool

        var id: UUID {
            keep.id
        }
    }

    /// The groups among `doses`: every exact group, and with `includingNear` the near groups among
    /// what the exact pass keeps. `sessionSizes` (dose counts by session id) decides which copy
    /// stays. Every dose is in one group at most, so the copy a group keeps is never removed.
    static func groups(_ doses: [JournalDose], includingNear: Bool, sessionSizes: [UUID: Int]) -> [Group] {
        let exact = exactGroups(doses, sessionSizes: sessionSizes)
        guard includingNear else { return exact }
        let removed = Set(exact.flatMap { $0.copies.map(\.id) })
        let near = nearGroups(doses.filter { !removed.contains($0.id) }, sessionSizes: sessionSizes)
        // A near group can hold the copy an exact group keeps: that group's copies then go with
        // it, and the near group's keep stays for all of them.
        var exactByKeep = Dictionary(uniqueKeysWithValues: exact.map { ($0.keep.id, $0) })
        var merged = near.map { group in
            let absorbed = ([group.keep] + group.copies).compactMap { exactByKeep.removeValue(forKey: $0.id) }
            guard !absorbed.isEmpty else { return group }
            let copies = (group.copies + absorbed.flatMap(\.copies)).sorted(by: oldestFirst)
            return Group(keep: group.keep, copies: copies, isNear: true)
        }
        merged += exactByKeep.values
        return merged.sorted { $0.keep.timestamp < $1.keep.timestamp }
    }

    /// Doses that share ``JournalDose/dedupKey`` and ``JournalDose/form``, oldest group first.
    static func exactGroups(_ doses: [JournalDose], sessionSizes: [UUID: Int]) -> [Group] {
        Dictionary(grouping: doses) { "\($0.dedupKey)|\($0.form)" }.values
            .filter { $0.count > 1 }
            .map { group(of: $0, isNear: false, sessionSizes: sessionSizes) }
            .sorted { $0.keep.timestamp < $1.keep.timestamp }
    }

    /// Chains of doses with one ``nearKey(_:)``, each within ``Constants/nearWindow`` of the one
    /// before it.
    static func nearGroups(_ doses: [JournalDose], sessionSizes: [UUID: Int]) -> [Group] {
        var groups: [Group] = []
        for members in Dictionary(grouping: doses, by: nearKey).values where members.count > 1 {
            let ordered = members.sorted(by: oldestFirst)
            var chain: [JournalDose] = []
            for dose in ordered {
                if let last = chain.last, dose.timestamp.timeIntervalSince(last.timestamp) > Constants.nearWindow {
                    if chain.count > 1 { groups.append(group(of: chain, isNear: true, sessionSizes: sessionSizes)) }
                    chain = []
                }
                chain.append(dose)
            }
            if chain.count > 1 { groups.append(group(of: chain, isNear: true, sessionSizes: sessionSizes)) }
        }
        return groups.sorted { $0.keep.timestamp < $1.keep.timestamp }
    }

    /// What two near duplicates share: substance, form, amount (or none, for an unknown dose),
    /// unit with the micro signs folded, and route.
    static func nearKey(_ dose: JournalDose) -> String {
        let amount = dose.isUnknownDose ? "?" : "\(dose.amount)"
        return "\(dose.substanceKey)|\(dose.form)|\(amount)|\(foldedUnit(dose.unit))|\(dose.routeKey)"
    }

    /// `unit` lowercased with the Greek mu (U+03BC) written as the micro sign (U+00B5).
    static func foldedUnit(_ unit: String) -> String {
        unit.lowercased().replacingOccurrences(of: "\u{03BC}", with: "\u{00B5}")
    }

    /// The copy that stays is one this device can't remove, then the one in the larger session,
    /// then the earliest, then the lowest id.
    private static func group(of members: [JournalDose], isNear: Bool, sessionSizes: [UUID: Int]) -> Group {
        let ranked = members.sorted { lhs, rhs in
            if lhs.isEditable != rhs.isEditable { return !lhs.isEditable }
            let lhsSize = lhs.sessionID.flatMap { sessionSizes[$0] } ?? 0
            let rhsSize = rhs.sessionID.flatMap { sessionSizes[$0] } ?? 0
            if lhsSize != rhsSize { return lhsSize > rhsSize }
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return Group(keep: ranked[0], copies: ranked.dropFirst().sorted(by: oldestFirst), isNear: isNear)
    }

    /// The earlier dose first, the lower id between two at one moment.
    private static func oldestFirst(_ lhs: JournalDose, _ rhs: JournalDose) -> Bool {
        lhs.timestamp == rhs.timestamp ? lhs.id.uuidString < rhs.id.uuidString : lhs.timestamp < rhs.timestamp
    }
}

/// Doses a change would make exact duplicates of another.
nonisolated enum JournalCollisions {
    /// How many of the changed doses, `newKeys` by dose id, would share their new key with a dose
    /// left as it is or with another changed dose, counting only those that shared their key with
    /// nothing before.
    static func count(newKeys: [UUID: String], among doses: [JournalDose]) -> Int {
        guard !newKeys.isEmpty else { return 0 }
        var before: [String: Int] = [:]
        for dose in doses {
            before[dose.dedupKey, default: 0] += 1
        }
        var held = Set<String>()
        for dose in doses where newKeys[dose.id] == nil {
            held.insert(dose.dedupKey)
        }
        var collisions = 0
        for dose in doses {
            guard let key = newKeys[dose.id] else { continue }
            let wasUnique = before[dose.dedupKey, default: 0] <= 1
            if !held.insert(key).inserted, wasUnique { collisions += 1 }
        }
        return collisions
    }
}
