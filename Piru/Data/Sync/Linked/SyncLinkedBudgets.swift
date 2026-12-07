import Foundation

/// Which statements of a record a member keeps under rule 7.10, read from the statements alone:
/// every member holding the same statements keeps the same, whatever order they arrived in or
/// what it held before (``SyncMembershipRecord/mergeWithinLinkedBudgets(_:)``).
///
/// - Every statement the owner's signers made stays, and so does its whole past. The owner's
///   signers are the founder, each device one of them admits under the owner, and each admission
///   key the founding statement or one of their `rekey` statements names.
/// - A linked device's statement can stay only when rule 7 may let it count: an admission under
///   the person its signer belongs to, or a removal of a device that is not the owner's.
/// - A linked signer an owner device admitted for a person signs into a budget of its own. A
///   device that a kept admission by a linked device of that person admits signs into the
///   person's shared budget, whatever person its admission names. A signer nothing places keeps
///   nothing.
/// - Each budget keeps ``SyncMembershipRecord/maxLinkedBudget`` statements: those in an owner
///   statement's past first, all of them, then the rest by ``Rank``. A statement that could stay
///   in two budgets stays when either keeps it.
nonisolated struct SyncLinkedBudgets {
    /// The budget of a device an owner signer admitted for `person`. Each person's shared
    /// budget is kept by ``keepShared(person:roots:owners:)``.
    private struct DeviceBudget: Hashable {
        let person: UUID
        let device: SyncDeviceID
    }

    private struct Signer: Hashable {
        let device: SyncDeviceID
        let key: Data
    }

    /// Where a statement stands in its budget: its signer's clock, then its id. It never depends
    /// on which other statements are held, so the first statements of a union are the first of
    /// the first statements of its parts, and gossip settles. A causal order (each statement after
    /// its predecessors) would move as eviction removes predecessors. A device placed within the
    /// shared budget ranks its statements no earlier than one step past the admission that placed
    /// it (`hops`), so a kept statement's placing admissions are kept too.
    private struct Rank: Comparable {
        static let first = Self(at: .min, id: "", hops: 0)

        let at: Int64
        let id: String
        let hops: Int

        static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.at, lhs.id, lhs.hops) < (rhs.at, rhs.id, rhs.hops)
        }

        var next: Self {
            Self(at: at, id: id, hops: hops + 1)
        }
    }

    /// The ids of the statements kept, the anchor among them.
    private(set) var kept: Set<String>

    private let statements: [String: SyncMembershipStatement]
    private let pinned: Set<String>
    private let ownerDevices: Set<SyncDeviceID>
    private var bySigner: [Signer: [String]] = [:]

    /// The statements kept of `statements`, which hold the anchor, each verified with
    /// `signedWith`'s key for it.
    init(anchor: String, statements: [String: SyncMembershipStatement], signedWith: [String: Data]) {
        self.statements = statements
        for (id, statement) in statements where id != anchor {
            if let key = signedWith[id] {
                bySigner[Signer(device: statement.signer, key: key), default: []].append(id)
            }
        }
        guard let founding = statements[anchor], let owner = founding.person, let founderKey = founding.signingKey else {
            kept = Set(statements.keys)
            pinned = Set(statements.keys)
            ownerDevices = []
            return
        }
        let (owners, ownerStatements) = Self.owners(
            founder: Signer(device: founding.device, key: founderKey), admissionKey: founding.admissionKey,
            owner: owner, statements: statements, bySigner: bySigner,
        )
        pinned = Self.past(of: ownerStatements + [anchor], in: statements)
        ownerDevices = Set(owners.map(\.device))
        kept = pinned

        // A device budget per linked device an owner signer admitted.
        var deviceBudgets: [DeviceBudget: Set<Signer>] = [:]
        for id in ownerStatements {
            guard let statement = statements[id], statement.kind == .admit, let person = statement.person,
                  person != owner, let key = statement.signingKey
            else { continue }
            let signer = Signer(device: statement.device, key: key)
            if !owners.contains(signer) {
                deviceBudgets[DeviceBudget(person: person, device: statement.device), default: []].insert(signer)
            }
        }
        // The devices the kept admissions of each person's linked devices place in the shared budget.
        var roots: [UUID: Set<Signer>] = [:]
        for (budget, signers) in deviceBudgets {
            let ranked = signers.flatMap { signer in
                candidates(of: signer, for: budget.person).map { (own($0), $0) }
            }
            for id in keep(ranked) {
                if let admitted = placed(by: id, for: budget.person, owners: owners) {
                    roots[budget.person, default: []].insert(admitted)
                }
            }
        }
        for (person, root) in roots {
            keepShared(person: person, roots: root, owners: owners)
        }
    }

    /// The owner's signers, and every statement they made.
    private static func owners(
        founder: Signer, admissionKey: Data?, owner: UUID, statements: [String: SyncMembershipStatement],
        bySigner: [Signer: [String]],
    ) -> (Set<Signer>, [String]) {
        var owners: Set<Signer> = [founder]
        var queue = [founder]
        var made: [String] = []
        func introduce(_ signer: Signer) {
            if owners.insert(signer).inserted {
                queue.append(signer)
            }
        }
        if let admissionKey {
            introduce(Signer(device: .admission(admissionKey), key: admissionKey))
        }
        while let signer = queue.popLast() {
            for id in bySigner[signer] ?? [] {
                guard let statement = statements[id] else { continue }
                made.append(id)
                if statement.kind == .admit, statement.person == owner, let key = statement.signingKey {
                    introduce(Signer(device: statement.device, key: key))
                } else if statement.kind == .rekey, let key = statement.admissionKey {
                    introduce(Signer(device: .admission(key), key: key))
                }
            }
        }
        return (owners, made)
    }

    private static func past(of ids: [String], in statements: [String: SyncMembershipStatement]) -> Set<String> {
        var past = Set(ids)
        var stack = ids
        while let next = stack.popLast() {
            for predecessor in statements[next]?.seen ?? [] where statements[predecessor] != nil {
                if past.insert(predecessor).inserted {
                    stack.append(predecessor)
                }
            }
        }
        return past
    }

    /// The statements of `signer` that rule 7 may let count for `person`.
    private func candidates(of signer: Signer, for person: UUID) -> [String] {
        (bySigner[signer] ?? []).filter { id in
            guard let statement = statements[id] else { return false }
            return switch statement.kind {
            case .admit: statement.person == person
            case .remove: !ownerDevices.contains(statement.device)
            case .found, .rekey, .share, .stop: false
            }
        }
    }

    /// The signer the admission `id` places in `person`'s shared budget, unless it is one of the owner's.
    private func placed(by id: String, for person: UUID, owners: Set<Signer>) -> Signer? {
        guard let statement = statements[id], statement.kind == .admit, statement.person == person,
              let key = statement.signingKey
        else { return nil }
        let signer = Signer(device: statement.device, key: key)
        return owners.contains(signer) ? nil : signer
    }

    /// Keeps the pinned among `ranked` and the first of the rest, to the budget. Answers both.
    @discardableResult
    private mutating func keep(_ ranked: [(Rank, String)]) -> [String] {
        let pinnedCount = ranked.count { pinned.contains($0.1) }
        let open = ranked.filter { !pinned.contains($0.1) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .prefix(max(0, SyncMembershipRecord.maxLinkedBudget - pinnedCount)).map(\.1)
        let taken = ranked.map(\.1).filter(pinned.contains) + open
        kept.formUnion(taken)
        return taken
    }

    /// `person`'s shared budget: the devices `roots` and those their admissions place in turn,
    /// each ranked from the earliest chain of admissions that places it (a minimax shortest path,
    /// so the answer is the one fixed point whatever order the walk takes).
    private mutating func keepShared(person: UUID, roots: Set<Signer>, owners: Set<Signer>) {
        var rank = Dictionary(roots.map { ($0, Rank.first) }, uniquingKeysWith: { first, _ in first })
        var done: Set<Signer> = []
        while let (signer, from) = rank.lazy.filter({ !done.contains($0.key) }).min(by: { $0.value < $1.value }) {
            done.insert(signer)
            for id in candidates(of: signer, for: person) {
                guard let admitted = placed(by: id, for: person, owners: owners), !done.contains(admitted) else { continue }
                let reached = Swift.max(own(id), from).next
                if rank[admitted].map({ reached < $0 }) ?? true {
                    rank[admitted] = reached
                }
            }
        }
        let ranked = rank.flatMap { signer, from in
            candidates(of: signer, for: person).map { (Swift.max(own($0), from), $0) }
        }
        keep(ranked)
    }

    /// A statement's own rank: first when an owner statement has it in its past.
    private func own(_ id: String) -> Rank {
        pinned.contains(id) ? .first : Rank(at: statements[id]?.at ?? 0, id: id, hops: 0)
    }
}
