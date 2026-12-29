import CryptoKit
import Foundation
import Synchronization

nonisolated extension SyncMembershipRecord {
    /// ``SyncMembershipRecord/resolve()`` over one record's statements, in one pass in causal
    /// order under the rules that method states. It reads the journal, the anchor, and each stored
    /// statement with the key its signature verified with on insert, and nothing else of the
    /// record, so the last few answers are kept by a digest of those (``RecentAnswers``): a record
    /// decoded again from the same bytes, or resolved again unchanged, takes its answer from there.
    struct Resolution {
        private let journal: UUID
        private let anchor: String
        /// Each stored statement, decoded, by id.
        private let statements: [String: SyncMembershipStatement]
        /// The key each statement's signature verified with.
        private let keys: [String: Data]

        init(journal: UUID, anchor: String, statements: [String: SyncMembershipStatement], keys: [String: Data]) {
            self.journal = journal
            self.anchor = anchor
            self.statements = statements
            self.keys = keys
        }

        /// The members the statements establish from the anchor.
        func resolved() throws -> Resolved {
            let key = contentDigest
            if let known = Self.answers.answer(for: key) {
                return try known.get()
            }
            let answer: Result<Resolved, ResolveError>
            do throws(ResolveError) {
                answer = try .success(resolving())
            } catch {
                answer = .failure(error)
            }
            Self.answers.keep(answer, for: key)
            return try answer.get()
        }

        /// The recent answers of ``resolved()``, by ``contentDigest``.
        private static let answers = RecentAnswers()

        /// SHA-256 over the journal, the anchor, and each statement's id with the key it verified
        /// with, by id: everything a resolution reads.
        private var contentDigest: Data {
            var hash = SHA256()
            hash.update(data: Data("\(journal.uuidString)\n\(anchor)\n".utf8))
            for id in statements.keys.sorted() {
                hash.update(data: Data("\(id)\n".utf8))
                hash.update(data: keys[id] ?? Data())
            }
            return Data(hash.finalize())
        }

        /// The last ``capacity`` answers of ``resolved()``, the most recent first: enough for the
        /// journal's own record, a followed one and a sharer's in one pass.
        private final nonisolated class RecentAnswers: Sendable {
            private static let capacity = 8
            private let answers = Mutex<[(key: Data, answer: Result<Resolved, ResolveError>)]>([])

            func answer(for key: Data) -> Result<Resolved, ResolveError>? {
                answers.withLock { list in
                    guard let index = list.firstIndex(where: { $0.key == key }) else { return nil }
                    let hit = list.remove(at: index)
                    list.insert(hit, at: 0)
                    return hit.answer
                }
            }

            func keep(_ answer: Result<Resolved, ResolveError>, for key: Data) {
                answers.withLock { list in
                    list.removeAll { $0.key == key }
                    list.insert((key, answer), at: 0)
                    if list.count > Self.capacity {
                        list.removeLast(list.count - Self.capacity)
                    }
                }
            }
        }

        private func resolving() throws(ResolveError) -> Resolved {
            guard let founding = statements[anchor], founding.kind == .found, keys[anchor] != nil,
                  let owner = founding.person, Resolution.member(from: founding) != nil
            else { throw ResolveError.noAnchor }
            let order = causalOrder()
            let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
            var entries: [Entry] = []
            entries.reserveCapacity(order.count)
            for (place, id) in order.enumerated() {
                guard let statement = statements[id], let key = keys[id] else { continue }
                var past = Positions(count: order.count)
                for predecessor in statement.seen {
                    // Grounding put every predecessor earlier in the order.
                    guard let earlier = position[predecessor], earlier < place else { continue }
                    past.insert(earlier)
                    past.formUnion(entries[earlier].past)
                }
                entries.append(Entry(id: id, statement: statement, key: key, index: place, past: past))
            }

            var judge = Judge(entries: entries, owner: owner, position: position)
            for entry in entries {
                judge.judge(entry)
            }
            let verified = judge.verified.members
            let state = judge.state(of: judge.verified)
            // What a new statement cites: the verified statements that stand or whose signer is
            // active, less those another of them saw. What a removed device or its puppets signed
            // that does not stand never widens an honest frontier, and neither does a standing
            // removal whose signer is out: copies of one removal, each on a ring with the removal of
            // its signer, all stand, and a past holding some of a fight and not the rest could void
            // the signer's own admission there. Both sides of a fight are left out together.
            let active = Set(state.members.values.filter { !$0.removed }.map(\.device))
                .union(state.admissionKeys.filter { !$0.value.retired }.keys)
            let current = verified.filter { place in
                let statement = entries[place].statement
                if active.contains(statement.signer) { return true }
                return state.standing.contains(entries[place].id) && statement.kind != .remove
            }
            var seenByCurrent = Positions(count: entries.count)
            for place in current {
                seenByCurrent.formUnion(entries[place].past)
            }
            let heads = current.filter { !seenByCurrent.contains($0) }.map { place in
                Head(id: entries[place].id, signer: entries[place].statement.signer, active: active.contains(entries[place].statement.signer))
            }
            let provers = Set(verified.compactMap { place -> SyncDeviceID? in
                let signer = entries[place].statement.signer
                return signer.isAdmissionKey ? nil : signer
            })
            return Resolved(
                journal: journal, owner: owner, members: state.members, verified: Set(verified.map { entries[$0].id }),
                heads: heads.sorted { $0.id < $1.id },
                standing: state.standing, admissionKeys: state.admissionKeys.filter { !$0.value.retired },
                retiredKeys: Set(state.admissionKeys.filter(\.value.retired).keys), provers: provers,
            )
        }

        /// The ids of the grounded statements in causal order, the anchor first: each layer holds the
        /// statements whose whole past is in earlier layers, taken by id.
        private func causalOrder() -> [String] {
            let seen = statements.filter { keys[$0.key] != nil }
                .compactMapValues { $0.kind == .found ? nil : Set($0.seen) }
            let grounded = SyncMembershipRecord.grounded(seen, anchor: anchor)
            return SyncMembershipRecord.predecessorsFirst(
                seen.filter { grounded.contains($0.key) }.mapValues(Array.init).merging([anchor: []]) { first, _ in first },
            )
        }

        private struct Entry {
            let id: String
            let statement: SyncMembershipStatement
            /// The key the signature verified with on insert.
            let key: Data
            /// Its place in causal order.
            let index: Int
            /// Its whole causal past: what its `seen` names and, transitively, everything they saw.
            let past: Positions
        }

        /// A set of grounded statements by their place in causal order, one bit each, so a
        /// statement's whole past costs a bit per statement however deep the record is.
        private struct Positions {
            private var words: [UInt64]

            init(count: Int) {
                words = Array(repeating: 0, count: (count + 63) / 64)
            }

            func contains(_ index: Int) -> Bool {
                words[index >> 6] & (1 << UInt64(index & 63)) != 0
            }

            mutating func insert(_ index: Int) {
                words[index >> 6] |= 1 << UInt64(index & 63)
            }

            mutating func formUnion(_ other: Self) {
                for word in words.indices {
                    words[word] |= other.words[word]
                }
            }

            func isSubset(of other: Self) -> Bool {
                zip(words, other.words).allSatisfy { $0 & ~$1 == 0 }
            }

            /// The positions held, in causal order.
            var members: [Int] {
                var members: [Int] = []
                for (word, bits) in words.enumerated() where bits != 0 {
                    var rest = bits
                    while rest != 0 {
                        members.append(word << 6 + rest.trailingZeroBitCount)
                        rest &= rest - 1
                    }
                }
                return members
            }
        }

        /// The devices and admission keys a set of statements establishes.
        private struct State {
            var members: [SyncDeviceID: Member] = [:]
            var admissionKeys: [SyncDeviceID: AdmissionKey] = [:]
            var standing: Set<String> = []
        }

        private struct Judge {
            /// In causal order, the anchor first.
            let entries: [Entry]
            let owner: UUID
            let position: [String: Int]
            /// Rule 2.
            private(set) var verified: Positions
            /// Rules 3 and 4.
            private(set) var counting: Positions

            init(entries: [Entry], owner: UUID, position: [String: Int]) {
                self.entries = entries
                self.owner = owner
                self.position = position
                verified = Positions(count: entries.count)
                counting = verified
            }

            /// Rules 2 to 4 for one statement, whose predecessors have all been judged.
            mutating func judge(_ entry: Entry) {
                if entry.index == 0 {
                    verified.insert(entry.index)
                    counting.insert(entry.index)
                    return
                }
                guard entry.past.isSubset(of: verified) else { return }
                let past = state(of: entry.past)
                let statement = entry.statement
                // Rule 3: an id is admitted once.
                let admits = Resolution.member(from: statement) != nil && past.members[statement.device] == nil
                if statement.signer.isAdmissionKey {
                    // Rule 6.
                    guard statement.kind == .admit, let key = past.admissionKeys[statement.signer], !key.retired,
                          entry.key == key.signingKey
                    else { return }
                    verified.insert(entry.index)
                    if admits, statement.person == owner {
                        counting.insert(entry.index)
                    }
                    return
                }
                guard let signer = past.members[statement.signer], entry.key == signer.signingKey else { return }
                verified.insert(entry.index)
                guard !signer.removed else { return }
                let counts = switch statement.kind {
                case .found, .present, .share, .stop: false
                case .admit: admits
                case .remove: past.members[statement.device] != nil && statement.device != statement.signer
                case .rekey: statement.device == statement.signer
                }
                if counts {
                    counting.insert(entry.index)
                }
            }

            /// Rules 5 and 6: the members and admission keys a set of judged statements establishes.
            func state(of places: Positions) -> State {
                let taken = places.members.filter { counting.contains($0) }.map { entries[$0] }
                let standing = Standing(taken: taken).decide()
                var state = State(standing: standing)
                for entry in taken where standing.contains(entry.id) && entry.statement.kind != .admit {
                    if let key = Resolution.admissionKey(named: entry.statement, id: entry.id) {
                        state.admissionKeys[.admission(key.signingKey)] = key
                    }
                }
                for entry in taken where standing.contains(entry.id) && (entry.index == 0 || entry.statement.kind == .admit) {
                    let statement = entry.statement
                    guard statement.person == owner, var member = Resolution.member(from: statement) else { continue }
                    if let first = state.members[statement.device] {
                        // Rule 3: an id that standing admissions name with different keys is taken
                        // by neither.
                        if first.signingKey != member.signingKey || first.agreementKey != member.agreementKey {
                            state.members[statement.device]?.removed = true
                        }
                        continue
                    }
                    member.admission = entry.id
                    state.members[statement.device] = member
                }
                for entry in taken where standing.contains(entry.id) && entry.statement.kind == .remove {
                    let statement = entry.statement
                    state.members[statement.device]?.removed = true
                    if state.members[statement.device]?.removedBy == nil {
                        state.members[statement.device]?.removedBy = statement.signer
                    }
                    state.members[statement.device]?.removalLinks.append(statement.links ?? [])
                    for (signer, key) in state.admissionKeys where position[key.introducedBy].map(entry.past.contains) == true {
                        state.admissionKeys[signer]?.retired = true
                    }
                }
                return state
            }
        }

        /// Rule 5's standing over a causally ordered set of counting statements. A statement depends
        /// on its supports (the statements in its past that admit its signer, or name the admission
        /// key that signed it) and on its defeaters (the removals of its signer, or retirements of
        /// its key, that had not seen it). It stands when one support stands and no defeater does.
        /// Supports lie in a statement's past, so only removals that defeat each other can leave
        /// statements undecided; ``settle(_:graph:)`` decides those conflicts, and the rest follows.
        private struct Standing {
            /// In causal order.
            let taken: [Entry]

            /// Who depends on whom among `taken`, by index.
            private struct Graph {
                var anchorIndex = 0
                var founder: SyncDeviceID?
                var admissionsOf: [SyncDeviceID: [Int]] = [:]
                var removals: [Int] = []
                var isRemoval: [Bool] = []
                var supports: [[Int]] = []
                /// For a removal these are all removals: the ones that remove its signer and had not
                /// seen it.
                var defeaters: [[Int]] = []
            }

            private enum Label {
                case undecided
                case stands
                case falls
            }

            private func graph() -> Graph? {
                guard let anchorIndex = taken.firstIndex(where: { $0.index == 0 }) else { return nil }
                var graph = Graph(anchorIndex: anchorIndex, founder: taken[anchorIndex].statement.device)
                var introducersOf: [SyncDeviceID: [Int]] = [:]
                var removalsOf: [SyncDeviceID: [Int]] = [:]
                graph.isRemoval = taken.map { $0.statement.kind == .remove }
                for (index, entry) in taken.enumerated() {
                    let statement = entry.statement
                    if statement.kind == .admit {
                        graph.admissionsOf[statement.device, default: []].append(index)
                    } else if statement.kind == .remove {
                        graph.removals.append(index)
                        removalsOf[statement.device, default: []].append(index)
                    }
                    if let key = Resolution.admissionKey(named: statement, id: entry.id) {
                        introducersOf[.admission(key.signingKey), default: []].append(index)
                    }
                }
                graph.supports = [[Int]](repeating: [], count: taken.count)
                graph.defeaters = graph.supports
                for (index, entry) in taken.enumerated() where index != anchorIndex {
                    let signer = entry.statement.signer
                    if signer.isAdmissionKey {
                        let introducers = introducersOf[signer] ?? []
                        graph.supports[index] = introducers.filter { entry.past.contains(taken[$0].index) }
                        graph.defeaters[index] = graph.removals.filter { removal in
                            let past = taken[removal].past
                            return !past.contains(entry.index)
                                && introducers.contains { past.contains(taken[$0].index) }
                        }
                    } else {
                        let admitting = (graph.admissionsOf[signer] ?? []) + (signer == graph.founder ? [anchorIndex] : [])
                        // Only an admission naming the key the statement verified with supports it.
                        graph.supports[index] = admitting.filter { admission in
                            entry.past.contains(taken[admission].index)
                                && (admission == anchorIndex || taken[admission].statement.signingKey == entry.key)
                        }
                        graph.defeaters[index] = (removalsOf[signer] ?? []).filter { removal in
                            removal != index && !taken[removal].past.contains(entry.index)
                        }
                    }
                }
                return graph
            }

            /// The ids of the statements that stand.
            func decide() -> Set<String> {
                guard let graph = graph() else { return [] }
                var labels = Labels(graph: graph)
                labels.set(graph.anchorIndex, .stands)
                for index in taken.indices {
                    labels.check(index)
                }
                labels.propagate()
                while labels.label.contains(.undecided) {
                    let picks = Self.settle(labels.label, graph: graph)
                    guard !picks.isEmpty else { break }
                    for pick in picks {
                        labels.set(pick, .stands)
                    }
                    labels.propagate()
                }
                return Set(taken.indices.filter { labels.label[$0] == .stands }.map { taken[$0].id })
            }

            /// The removals that stand to settle the conflicts propagation leaves open. The undecided
            /// statements form cycles, each through a removal, since supports point into the past.
            /// Every conflict that waits on no other open one (a strongly connected component of the
            /// undecided statements with no dependency outside it) is settled at once:
            ///
            /// - Every removal on a ring of removals that each defeat the next (A removes B and B
            ///   removes A, neither having seen the other, or a longer ring) stands, so every device
            ///   on the ring is removed.
            /// - A conflict with no such ring runs through a support: a removal of the device that
            ///   admitted another removal's signer, which had not seen that admission. Then every
            ///   removal in it stands. The two sides of such a conflict are the same shape whichever
            ///   is honest, so any choice of a winner would hand some attacker the journal; this one
            ///   removes every device in the fight and leaves the rest.
            ///
            /// The answer depends on the statements alone, never on who was admitted first, so every
            /// device that holds the same statements settles the same way, whatever order they
            /// arrived in.
            private static func settle(_ label: [Label], graph: Graph) -> [Int] {
                let open = label.indices.filter { label[$0] == .undecided }
                var isOpen = [Bool](repeating: false, count: label.count)
                for index in open {
                    isOpen[index] = true
                }
                let dependencies: (Int) -> [Int] = { index in
                    (graph.supports[index] + graph.defeaters[index]).filter { isOpen[$0] }
                }
                var picks: [Int] = []
                for component in Resolution.stronglyConnected(open, edges: dependencies) where component.count > 1 {
                    let members = Set(component)
                    guard component.allSatisfy({ dependencies($0).allSatisfy(members.contains) }) else { continue }
                    let removals = component.filter { graph.isRemoval[$0] }
                    let rings = Resolution.stronglyConnected(removals) { removal in
                        graph.defeaters[removal].filter(members.contains)
                    }.filter { $0.count > 1 }.flatMap(\.self)
                    picks += rings.isEmpty ? removals : rings
                }
                return picks
            }

            /// Each statement's label, settled by propagation from the decided ones.
            private struct Labels {
                private(set) var label: [Label]
                private var supporting: [[Int]]
                private var defeating: [[Int]]
                private var supported: [Bool]
                private var pendingSupports: [Int]
                private var pendingDefeaters: [Int]
                private var decided: [Int] = []

                init(graph: Graph) {
                    let count = graph.supports.count
                    label = Array(repeating: .undecided, count: count)
                    supporting = Array(repeating: [], count: count)
                    defeating = supporting
                    for index in 0 ..< count {
                        for support in graph.supports[index] {
                            supporting[support].append(index)
                        }
                        for defeater in graph.defeaters[index] {
                            defeating[defeater].append(index)
                        }
                    }
                    supported = Array(repeating: false, count: count)
                    pendingSupports = graph.supports.map(\.count)
                    pendingDefeaters = graph.defeaters.map(\.count)
                }

                mutating func set(_ index: Int, _ value: Label) {
                    guard label[index] == .undecided else { return }
                    label[index] = value
                    decided.append(index)
                }

                /// A statement stands once a support stands and every defeater fell, and falls once
                /// every support fell.
                mutating func check(_ index: Int) {
                    guard label[index] == .undecided else { return }
                    if supported[index], pendingDefeaters[index] == 0 {
                        set(index, .stands)
                    } else if !supported[index], pendingSupports[index] == 0 {
                        set(index, .falls)
                    }
                }

                mutating func propagate() {
                    while let index = decided.popLast() {
                        let stands = label[index] == .stands
                        for dependent in supporting[index] {
                            pendingSupports[dependent] -= 1
                            supported[dependent] = supported[dependent] || stands
                            check(dependent)
                        }
                        for dependent in defeating[index] {
                            pendingDefeaters[dependent] -= 1
                            if stands {
                                set(dependent, .falls)
                            } else {
                                check(dependent)
                            }
                        }
                    }
                }
            }
        }

        /// The strongly connected components of `nodes` under `edges` (Tarjan's algorithm, with an
        /// explicit stack, so a long chain costs no call stack). Edges to nodes outside `nodes` are
        /// left out.
        private static func stronglyConnected(_ nodes: [Int], edges: (Int) -> [Int]) -> [[Int]] {
            let included = Set(nodes)
            var order: [Int: Int] = [:]
            var low: [Int: Int] = [:]
            var onStack: Set<Int> = []
            var stack: [Int] = []
            var components: [[Int]] = []
            var work: [(node: Int, next: Int, successors: [Int])] = []
            func visit(_ node: Int) {
                order[node] = order.count
                low[node] = order[node]
                stack.append(node)
                onStack.insert(node)
                work.append((node, 0, edges(node).filter(included.contains)))
            }
            for root in nodes where order[root] == nil {
                visit(root)
                while let top = work.last {
                    if top.next < top.successors.count {
                        work[work.count - 1].next += 1
                        let successor = top.successors[top.next]
                        if order[successor] == nil {
                            visit(successor)
                        } else if onStack.contains(successor), let reached = order[successor] {
                            low[top.node] = min(low[top.node] ?? reached, reached)
                        }
                        continue
                    }
                    work.removeLast()
                    if let parent = work.last?.node, let reached = low[top.node] {
                        low[parent] = min(low[parent] ?? reached, reached)
                    }
                    guard low[top.node] == order[top.node] else { continue }
                    var component: [Int] = []
                    while let member = stack.popLast() {
                        onStack.remove(member)
                        component.append(member)
                        if member == top.node { break }
                    }
                    components.append(component)
                }
            }
            return components
        }

        /// The admission key a founding statement or a rekey names, when it names a whole one.
        private static func admissionKey(named statement: SyncMembershipStatement, id: String) -> AdmissionKey? {
            guard statement.kind == .found || statement.kind == .rekey, let signingKey = statement.admissionKey, signingKey.count == 32,
                  let agreementKey = statement.admissionAgreementKey, agreementKey.count == 32
            else { return nil }
            return AdmissionKey(signingKey: signingKey, agreementKey: agreementKey, introducedBy: id)
        }

        private static func member(from statement: SyncMembershipStatement) -> Member? {
            guard !statement.device.isAdmissionKey, let person = statement.person,
                  let signingKey = statement.signingKey, signingKey.count == 32,
                  let agreementKey = statement.agreementKey, agreementKey.count == 32
            else { return nil }
            return Member(
                device: statement.device, person: person, signingKey: signingKey, agreementKey: agreementKey,
                name: statement.name ?? "", platform: statement.platform ?? "", addedBy: statement.signer,
                addedAt: statement.at, removed: false,
            )
        }
    }
}
