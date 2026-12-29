import CryptoKit
import Foundation

/// The signed, versioned record of a journal's devices: a set of statements that only grows.
/// Devices exchange it whole or in part and merge by union, so every device holding the same
/// statements resolves the same members, whatever order they arrived in.
///
/// Resolution starts from the anchor (the journal's founding statement, which a device learns
/// when it founds the journal or from its welcome) and admits a device only on the signature of a
/// device already admitted. Removing an owner device is final: a removed device id never returns, and a removed
/// device's statements stand only if every removal of it had seen them. ``resolve()`` states the
/// rules and their accepted limit.
nonisolated struct SyncMembershipRecord: Hashable, Codable, Sendable {
    enum ResolveError: Error, Equatable {
        case noAnchor
    }

    enum SignError: Error, Equatable {
        /// The signer is not an active member of the record.
        case notAMember
        /// The device id is already in the record with other keys, or was removed.
        case deviceTaken
        case unknownDevice
        /// The record refused the signed statement: it is full.
        case refused
    }

    /// One device as the record resolves it.
    struct Member: Hashable, Sendable {
        let device: SyncDeviceID
        let person: UUID
        let signingKey: Data
        let agreementKey: Data
        let name: String
        let platform: String
        /// The device that admitted it; itself for the founder.
        let addedBy: SyncDeviceID
        let addedAt: Int64
        var removed: Bool
        /// The signer of the first standing removal of it, in causal order. `nil` for a device
        /// removed because two standing admissions name its id with different keys.
        var removedBy: SyncDeviceID?
        /// The id of the standing admission that admitted it: the anchor, for the founder.
        var admission = ""
        /// For a removed device: the `links` of each standing removal of it, in causal order
        /// (``SyncLinksRecord``).
        var removalLinks: [[String]] = []
    }

    /// A statement a new one may cite in `seen`: one no other citable statement had seen.
    struct Head: Hashable, Sendable {
        let id: String
        let signer: SyncDeviceID
        /// Its signer is an active member or a current admission key.
        let active: Bool
    }

    /// An admission key as a statement names it.
    struct AdmissionKey: Hashable, Sendable {
        let signingKey: Data
        let agreementKey: Data
        /// The statement that named it: the founding statement or a rekey.
        let introducedBy: String
        var retired = false
    }

    /// The record resolved from its anchor.
    struct Resolved: Hashable, Sendable {
        let journal: UUID
        let owner: UUID
        /// Every device ever admitted, removed ones included.
        let members: [SyncDeviceID: Member]
        /// Ids of the statements whose signature verified in their own past.
        let verified: Set<String>
        /// The statements a new one may cite: the verified ones that stand or whose signer is
        /// active, leaving out a removed device's standing removals, less those another of them
        /// saw. A new statement cites at most ``maxSeenCount`` of them
        /// (``frontier(for:citing:)``), so it never waits on one that cannot count.
        let heads: [Head]
        /// Ids of the counting statements that stand (rule 5), whoever signed them.
        let standing: Set<String>
        /// The admission keys no counting removal has retired, by their signer id: usually one,
        /// two after concurrent removals.
        let admissionKeys: [SyncDeviceID: AdmissionKey]
        /// The signer ids of the admission keys a standing removal retired.
        let retiredKeys: Set<SyncDeviceID>

        /// The owner's active devices, the earliest admitted first: Your Devices. Every member
        /// is the owner's (rule 7 of ``SyncMembershipRecord/resolve()``).
        var active: [Member] {
            members.values.filter { !$0.removed }.sorted { ($0.addedAt, $0.device) < ($1.addedAt, $1.device) }
        }

        func isActive(_ device: SyncDeviceID) -> Bool {
            members[device].map { !$0.removed } ?? false
        }

        /// Every head, sorted.
        var frontier: [String] {
            heads.map(\.id).sorted()
        }

        /// What a statement `signer` makes now lists as `seen`, sorted: every head when they fit
        /// in ``maxSeenCount``, since `required` is then in their past. Past that, `required`
        /// whole (what the statement must have in its past to count or to do its work: the
        /// signer's admission, a removal's target's, every current admission key's `found` or
        /// `rekey`), then its own heads, then active signers' heads, then the rest. A head left
        /// out is concurrent with the new statement, which is all it costs, so a flood of
        /// concurrent statements never stops a member from signing, nor cuts what a removal must
        /// retire. `required` is never cut: past ``maxSeenCount`` the statement is refused.
        func frontier(for signer: SyncDeviceID, citing required: [String] = []) -> [String] {
            // Each required statement stands, so a head is it or has it in its past.
            guard heads.count > SyncMembershipRecord.maxSeenCount else { return frontier }
            var picked: [String] = []
            var taken: Set<String> = []
            for id in required where !id.isEmpty && taken.insert(id).inserted {
                picked.append(id)
            }
            let ordered = heads.filter { $0.signer == signer }.map(\.id)
                + heads.filter { $0.active && $0.signer != signer }.map(\.id) + heads.map(\.id)
            for id in ordered where picked.count < SyncMembershipRecord.maxSeenCount && taken.insert(id).inserted {
                picked.append(id)
            }
            return picked.sorted()
        }

        /// What the engine merges under, before links (``SyncLinksRecord/Resolved/membership(over:)``):
        /// every device ever admitted, a removed one as `retired`, so the writes it made before
        /// removal still merge when another device forwards them.
        var membership: SyncMembership {
            var membership = SyncMembership(owner: owner)
            for member in members.values {
                membership.devices[member.device] = SyncMembership.Device(
                    person: member.person, signingKey: member.signingKey, agreementKey: member.agreementKey,
                    retired: member.removed,
                )
            }
            return membership
        }

        /// The devices that signed a statement this record verified with the key they were
        /// admitted under: the founding statement, an admission, removal or rekey, or their own
        /// `present`. What a sharer asks of a device before admitting it (``SyncLinkedFollow``).
        let provers: Set<SyncDeviceID>
    }

    /// What every stored statement was found to be when it was inserted, so neither inserting
    /// nor resolving decodes or verifies a statement twice, and an insert reads only its own
    /// statement's entries.
    private struct Index: Sendable {
        var decoded: [String: SyncMembershipStatement] = [:]
        /// The key each statement's signature verified with.
        var signedWith: [String: Data] = [:]
        /// The journal's owner, as the anchor names them.
        var owner: UUID?
        /// The signing keys that stored admissions, and the anchor, name for each device, in the
        /// order they arrived; which one a device signs with is its standing admission's
        /// (``resolve()``).
        var keys: [SyncDeviceID: [Data]] = [:]
        /// For each absent id, the held statements that list it.
        var waiters: [String: [String]] = [:]
        /// The stored statements' sizes (``SignedSyncMembershipStatement/size``), all together.
        var bytes = 0
        /// The sizes of the stored statements outside ``settled``, all together.
        var heldBytes = 0
        /// The active members' keys in the last resolution.
        var active: [SyncDeviceID: Data] = [:]
        /// The devices the last resolution marks removed, and the admission keys it retires.
        var retired: Set<SyncDeviceID> = []
        /// Every device the last resolution admits, removed ones included.
        var admitted: Set<SyncDeviceID> = []
        /// The verified statements of the last resolution that stand or are signed by an active
        /// member, and those inserted since, signed by an active member with their whole past
        /// present and settled. These fill the main budget; every other stored statement is
        /// unsettled and fills the held one, verified or not.
        var settled: Set<String> = []
        /// How many unsettled statements each signer has stored.
        var unsettledPerSigner: [SyncDeviceID: Int] = [:]
        /// Removals, and statements by members active here, taken past the unsettled limits
        /// because they stand in the record they came from, with the past they lacked: the next
        /// resolution keeps those that settle here and what they stand on.
        var provisional: Set<String> = []
    }

    let journal: UUID
    /// The id of the founding statement this record trusts.
    let anchor: String
    private(set) var statements: [String: SignedSyncMembershipStatement] = [:]
    private var index = Index()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.journal == rhs.journal && lhs.anchor == rhs.anchor && lhs.statements == rhs.statements
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(journal)
        hasher.combine(anchor)
        hasher.combine(statements)
    }

    private enum CodingKeys: String, CodingKey {
        case journal
        case anchor
        case statements
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let list = try container.decode([SignedSyncMembershipStatement].self, forKey: .statements)
        do {
            try self.init(
                journal: container.decode(UUID.self, forKey: .journal),
                anchor: container.decode(String.self, forKey: .anchor),
                statements: Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            )
        } catch is RecordError {
            throw DecodingError.dataCorruptedError(
                forKey: .statements, in: container, debugDescription: "Over a record limit",
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(journal, forKey: .journal)
        try container.encode(anchor, forKey: .anchor)
        try container.encode(statements.keys.sorted().compactMap { statements[$0] }, forKey: .statements)
    }

    /// A new journal's record, founded by `identity` for `person`, naming `admission` as the key
    /// a device signed into the same account admits itself with.
    static func found(
        journal: UUID, person: UUID, identity: SyncIdentity, name: String, platform: String,
        admission: SyncAdmissionKey.Public? = nil, now: Int64,
    ) throws -> Self {
        let statement = SyncMembershipStatement(
            kind: .found, journal: journal, device: identity.device, signer: identity.device, person: person,
            signingKey: identity.signingKey.publicKey.rawRepresentation,
            agreementKey: identity.agreementKey.publicKey.rawRepresentation,
            name: fitted(name, maxNameBytes), platform: fitted(platform, maxPlatformBytes),
            admissionKey: admission?.signingKey, admissionAgreementKey: admission?.agreementKey, at: now, seen: [],
        )
        let signed = try SignedSyncMembershipStatement.sign(statement, with: identity.signingKey)
        return try Self(journal: journal, anchor: signed.id, statements: [signed.id: signed])
    }

    /// `text` as a name from another device is shown (``PairingCode/cleanName(_:)``: bidi
    /// overrides, control and invisible characters taken out), cut to at most `bytes` UTF-8
    /// bytes on a character boundary: how a device's name and platform fit a statement.
    static func fitted(_ text: String, _ bytes: Int) -> String {
        var fitted = ""
        var count = 0
        for character in PairingCode.cleanName(text) {
            count += character.utf8.count
            guard count <= bytes else { break }
            fitted.append(character)
        }
        return fitted
    }

    enum RecordError: Error, Equatable {
        /// Over ``maxRecordBytes`` across its statements. Insert keeps the limit, so a record this
        /// device saved always decodes again.
        case tooLarge
    }

    private struct Pending {
        let id: String
        let signed: SignedSyncMembershipStatement
        let statement: SyncMembershipStatement
    }

    /// The record of those of `statements` that ``insert(_:)`` takes in from `anchor`, keeping at
    /// most ``maxUnsettledPerSigner`` statements per signer that wait on absent predecessors, the
    /// first by id.
    /// Throws ``RecordError/tooLarge`` before verifying any signature when the statements pass
    /// ``maxRecordBytes``. Each statement is verified once its
    /// signer's key is known, and waits at most once, until an admission names its signer's key.
    /// A statement naming a second key for a device is refused on its own, as insert refuses it,
    /// and only a verified statement ever names a device's key.
    init(journal: UUID, anchor: String, statements: [String: SignedSyncMembershipStatement]) throws {
        self.journal = journal
        self.anchor = anchor
        guard statements.values.reduce(0, { $0 + $1.size }) <= Self.maxRecordBytes else { throw RecordError.tooLarge }
        var pending: [Pending] = []
        var heldBySigner: [SyncDeviceID: Int] = [:]
        // By id, so the cap keeps the same statements in every process.
        for id in statements.keys.sorted() {
            guard let signed = statements[id], signed.id == id, let statement = signed.statement else { continue }
            // Past the cap, a signer's statements that wait on absent predecessors are left out:
            // only statements that wait too can cite them, and gossip brings them again.
            if statement.seen.contains(where: { statements[$0] == nil }) {
                heldBySigner[statement.signer, default: 0] += 1
                guard heldBySigner[statement.signer, default: 0] <= Self.maxUnsettledPerSigner else { continue }
            }
            if id != anchor {
                pending.append(Pending(id: id, signed: signed, statement: statement))
            }
        }
        if let founding = statements[anchor] {
            storeAnchor(founding)
        }
        var waiting: [SyncDeviceID: [Pending]] = [:]
        let byID = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
        // Popped from the end: predecessors first.
        var ready = Self.predecessorsFirst(byID.mapValues(\.statement.seen)).reversed().compactMap { byID[$0] }
        while let next = ready.popLast() {
            let named = keyCounts(next.statement.namedSigners)
            switch insert(next.signed, id: next.id, next.statement, capped: false, cited: true) {
            case .stored:
                for (signer, count) in named where keyCount(signer) > count {
                    ready += waiting.removeValue(forKey: signer) ?? []
                }
            case .unknownKey:
                waiting[next.statement.signer, default: []].append(next)
            case .refused:
                break
            }
        }
        refresh()
    }

    /// The ids of `seen` in an order that puts each statement after every predecessor of it that
    /// is there, each layer by id; statements on a cycle come last, by id.
    static func predecessorsFirst(_ seen: [String: [String]]) -> [String] {
        var waitingOn: [String: Int] = [:]
        var dependents: [String: [String]] = [:]
        for (id, predecessors) in seen {
            let present = Set(predecessors).filter { seen[$0] != nil && $0 != id }
            waitingOn[id] = present.count
            for predecessor in present {
                dependents[predecessor, default: []].append(id)
            }
        }
        var order: [String] = []
        var layer = waitingOn.filter { $0.value == 0 }.keys.sorted()
        while !layer.isEmpty {
            order += layer
            var next: [String] = []
            for id in layer {
                for dependent in dependents[id] ?? [] {
                    waitingOn[dependent, default: 1] -= 1
                    if waitingOn[dependent] == 0 {
                        next.append(dependent)
                    }
                }
            }
            layer = next.sorted()
        }
        if order.count < seen.count {
            let placed = Set(order)
            order += seen.keys.filter { !placed.contains($0) }.sorted()
        }
        return order
    }

    private mutating func storeAnchor(_ founding: SignedSyncMembershipStatement) {
        guard founding.id == anchor, let statement = founding.statement, statement.kind == .found,
              statement.journal == journal, statement.seen.isEmpty, statement.signer == statement.device,
              let key = statement.signingKey, founding.keepsLimits(statement), founding.isSigned(by: key)
        else { return }
        index.owner = statement.person
        store(founding, id: anchor, statement, key: key, absent: [], counts: true)
    }

    // MARK: Merging

    /// The most bytes a record's statements take, all together
    /// (``SignedSyncMembershipStatement/size``). The record travels whole in one sealed envelope,
    /// whose largest padded size is 1 MiB; its JSON is at most 4/3 of this plus a few dozen bytes
    /// a statement, which leaves room for the envelope's header and wraps even when compression
    /// gains nothing.
    static let maxRecordBytes = 512 * 1024
    /// The part of ``maxRecordBytes`` that statements outside the last resolution's verified set
    /// may fill: held ones, waiting on predecessors, and ones whose signer was not admitted in
    /// their past. A statement that counts on arrival fills the rest, so what a removed device or
    /// its puppets send never crowds out a member's admission or removal.
    static let maxHeldBytes = 64 * 1024
    /// The most bytes a statement's payload takes beside the ids in its `seen` list, each of
    /// which takes at most ``maxSeenIDBytes``.
    static let maxStatementBytes = 2048
    static let maxSeenIDBytes = 64
    /// The most ids in a statement's `seen`: its frontier, which is one id when its signer had
    /// heard of everything before, and one per concurrent branch it merged otherwise.
    static let maxSeenCount = 64
    /// The most UTF-8 bytes of a statement's `name`, and of its `platform`.
    static let maxNameBytes = 64
    static let maxPlatformBytes = 32
    /// The most unsettled statements one signer may have stored: held ones, waiting on
    /// predecessors, and ones by a signer the last resolution leaves inactive. At this many the
    /// record refuses that signer's next, unless a statement names it in `seen`.
    static let maxUnsettledPerSigner = 16

    /// What the unsettled statements fill, against ``maxHeldBytes``.
    var unsettledBytes: Int {
        index.heldBytes
    }

    /// Takes in every statement of `other` for the same journal and anchor that ``insert(_:)``
    /// accepts, predecessors first, then resolves once. A statement in the past of a statement of
    /// `other` by a member active here goes in past the limits on unsettled statements, since that
    /// one cannot count without it. Answers whether the record changed: a statement taken in
    /// provisionally that does not settle here leaves it as it was.
    @discardableResult
    mutating func merge(_ other: Self) -> Bool {
        guard other.journal == journal, other.anchor == anchor else { return false }
        let held = Set(statements.keys)
        let citers = other.index.decoded.filter { id, statement in
            index.active[statement.signer].map { $0 == other.index.signedWith[id] } == true
        }.keys
        let cited = other.past(of: citers.flatMap { other.index.decoded[$0]?.seen ?? [] })
        let fresh = other.index.decoded.filter { statements[$0.key] == nil }
        var changed = false
        // A statement whose signer's key arrives later in this merge waits for it: its order
        // among the fresh ones says nothing of predecessors that are already here.
        var waiting: [SyncDeviceID: [String]] = [:]
        var ready = Array(Self.predecessorsFirst(fresh.mapValues(\.seen)).reversed())
        while let id = ready.popLast() {
            guard let signed = other.statements[id], let statement = fresh[id] else { continue }
            let named = keyCounts(statement.namedSigners)
            switch insert(signed, id: id, statement, capped: true, cited: cited.contains(id)) {
            case .stored:
                changed = true
                for (signer, count) in named where keyCount(signer) > count {
                    ready += (waiting.removeValue(forKey: signer) ?? []).reversed()
                }
            case .unknownKey:
                waiting[statement.signer, default: []].append(id)
            case .refused:
                break
            }
        }
        // A removal, or a statement by a member active here, that stands in `other` but is
        // refused here, or lacks part of its past here (a signer's limits, filled by statements
        // that never count, refused it or them), goes in provisionally with the past it lacks.
        let lackingPast = other.lackingPast(here: self, among: fresh.keys.filter { id in
            fresh[id]?.kind == .remove || fresh[id].map { index.active[$0.signer] == other.index.signedWith[id] } == true
        })
        let standing = lackingPast.isEmpty ? [] : (try? other.resolve().standing) ?? []
        for id in lackingPast.sorted() where standing.contains(id) {
            let lacking = other.past(of: [id]).filter { statements[$0] == nil }
            for next in Self.predecessorsFirst(other.index.decoded.filter { lacking.contains($0.key) }.mapValues(\.seen)) {
                guard let signed = other.statements[next], let decoded = other.index.decoded[next],
                      index.bytes - index.heldBytes + signed.size <= Self.maxRecordBytes - Self.maxHeldBytes,
                      insert(signed, id: next, decoded, capped: false, cited: false) == .stored
                else { break }
                index.provisional.insert(next)
                changed = true
            }
        }
        if changed {
            refresh()
        }
        return changed && Set(statements.keys) != held
    }

    /// Stores one statement as it arrived, keyed by its own hash, when it could count: it
    /// decodes, names this journal, founds nothing, keeps the statement limits
    /// (``SignedSyncMembershipStatement/keepsLimits(_:)``), names a predecessor, and is signed by
    /// a key that an admission in the record already names for its signer. A `seen` that names
    /// a statement already in the past of another it names is taken as it is: the past is the
    /// same, and ``maxSeenCount`` bounds the bytes. An admission naming another key for a device
    /// already named goes in like any statement: it binds only its own key, so one that never
    /// stands shadows no other (``resolve()``, rule 3). Any statement that takes the record past
    /// ``maxRecordBytes`` is refused.
    ///
    /// A statement counts on arrival when its signer is a member active in the last resolution
    /// and its whole past is present and settled; it goes in while the settled statements stay
    /// within ``maxRecordBytes`` less ``maxHeldBytes``. Any other is unsettled: it goes in while
    /// its signer has fewer than ``maxUnsettledPerSigner`` stored and the unsettled ones stay
    /// within ``maxHeldBytes``, or past both when a statement by an active member that waits on it,
    /// or that arrives beside it, has it in its past. Resolving drops the unsettled statements of
    /// a signer it finds removed, retired or never admitted that no statement left names in
    /// `seen` (``droppable()``). A statement by a removed device is still taken in up to the cap:
    /// a concurrent removal it signed can stand (``resolve()``, rule 5), and then it and what it
    /// stands on count. The caller resolves after its inserts.
    @discardableResult
    mutating func insert(_ statement: SignedSyncMembershipStatement) -> Bool {
        guard let decoded = statement.statement else { return false }
        return insert(statement, id: statement.id, decoded, capped: true, cited: false) == .stored
    }

    private enum InsertOutcome {
        case stored
        /// No key the record names for the signer verifies the signature.
        case unknownKey
        case refused
    }

    private mutating func insert(
        _ statement: SignedSyncMembershipStatement, id: String, _ decoded: SyncMembershipStatement, capped: Bool,
        cited: Bool,
    ) -> InsertOutcome {
        guard statements[id] == nil, decoded.journal == journal, Self.belongs(decoded, owner: index.owner),
              !decoded.seen.isEmpty, statement.keepsLimits(decoded),
              index.bytes + statement.size <= Self.maxRecordBytes
        else { return .refused }
        // An admission key signs admissions only.
        guard !decoded.signer.isAdmissionKey || decoded.kind == .admit else { return .refused }
        // Until an admission naming a key that verifies it arrives, the statement waits.
        guard let key = index.keys[decoded.signer]?.first(where: { statement.isSigned(by: $0) }) else { return .unknownKey }
        let seen = Set(decoded.seen)
        let absent = seen.filter { statements[$0] == nil }
        let counts = absent.isEmpty && index.active[decoded.signer] == key && seen.isSubset(of: index.settled)
        if capped {
            if counts {
                guard index.bytes - index.heldBytes + statement.size <= Self.maxRecordBytes - Self.maxHeldBytes else {
                    return .refused
                }
            } else if !cited, !isAwaitedByActiveMember(id) {
                let fits = index.unsettledPerSigner[decoded.signer, default: 0] < Self.maxUnsettledPerSigner
                    && index.heldBytes + statement.size <= Self.maxHeldBytes
                guard fits else { return .refused }
            }
        }
        store(statement, id: id, decoded, key: key, absent: absent, counts: counts)
        return .stored
    }

    /// Whether `statement` is one a membership record holds: the owner's own devices only. A
    /// `share`, a `stop` or an admission under another person belongs to the links record
    /// (``SyncLinksRecord``), and a `present` is about its own signer.
    private static func belongs(_ statement: SyncMembershipStatement, owner: UUID?) -> Bool {
        switch statement.kind {
        case .found, .share, .stop: false
        case .admit: statement.person == owner
        case .present: statement.device == statement.signer && !statement.signer.isAdmissionKey
        case .remove, .rekey: true
        }
    }

    private func keyCount(_ signer: SyncDeviceID) -> Int {
        index.keys[signer]?.count ?? 0
    }

    /// How many keys the record names for each of `signers`, so a caller can tell which gained one.
    private func keyCounts(_ signers: [SyncDeviceID]) -> [SyncDeviceID: Int] {
        Dictionary(signers.map { ($0, keyCount($0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether a stored statement by a member active in the last resolution waits on `id`, itself
    /// or through other stored statements that wait.
    private func isAwaitedByActiveMember(_ id: String) -> Bool {
        var visited: Set<String> = [id]
        var stack = [id]
        while let next = stack.popLast() {
            for waiter in index.waiters[next] ?? [] where visited.insert(waiter).inserted {
                if let signer = index.decoded[waiter]?.signer, index.active[signer] == index.signedWith[waiter] {
                    return true
                }
                stack.append(waiter)
            }
        }
        return false
    }

    /// Those of `candidates` whose past in this record, themselves included, is not all in `here`.
    private func lackingPast(here: Self, among candidates: [String]) -> Set<String> {
        guard !candidates.isEmpty else { return [] }
        var whole: Set<String> = []
        for id in Self.predecessorsFirst(index.decoded.mapValues(\.seen)) where here.statements[id] != nil
            && index.decoded[id]?.seen.allSatisfy({ statements[$0] == nil || whole.contains($0) }) == true {
            whole.insert(id)
        }
        return Set(candidates.filter { !whole.contains($0) })
    }

    /// The statements of this record in the past of `ids`, `ids` included.
    private func past(of ids: [String]) -> Set<String> {
        var past = Set(ids)
        var stack = ids
        while let next = stack.popLast() {
            for predecessor in index.decoded[next]?.seen ?? [] where statements[predecessor] != nil {
                if past.insert(predecessor).inserted {
                    stack.append(predecessor)
                }
            }
        }
        return past
    }

    private mutating func store(
        _ signed: SignedSyncMembershipStatement, id: String, _ statement: SyncMembershipStatement, key: Data,
        absent: Set<String>, counts: Bool,
    ) {
        statements[id] = signed
        index.decoded[id] = statement
        index.signedWith[id] = key
        index.bytes += signed.size
        if statement.kind == .found || (statement.kind == .admit && statement.person == index.owner),
           let named = statement.signingKey {
            addKey(named, for: statement.device)
        }
        if statement.kind == .found || statement.kind == .rekey, let admission = statement.admissionKey {
            addKey(admission, for: .admission(admission))
        }
        if counts {
            index.settled.insert(id)
            // The device it admits counts as active until the next resolution, so its own
            // statements later in the same merge count on arrival too.
            if statement.kind == .admit, statement.person == index.owner, let named = statement.signingKey,
               index.active[statement.device] == nil, !index.retired.contains(statement.device) {
                index.active[statement.device] = named
            }
        } else {
            index.unsettledPerSigner[statement.signer, default: 0] += 1
            index.heldBytes += signed.size
        }
        for predecessor in absent {
            index.waiters[predecessor, default: []].append(id)
        }
        index.waiters[id] = nil
    }

    private mutating func addKey(_ key: Data, for device: SyncDeviceID) {
        if index.keys[device]?.contains(key) != true {
            index.keys[device, default: []].append(key)
        }
    }

    /// Settles the statements that count in a fresh resolution, by the members it leaves active,
    /// then drops what ``droppable()`` finds.
    private mutating func refresh() {
        guard let resolved = try? resolve() else {
            index.active = [:]
            index.retired = []
            index.admitted = []
            index.settled = []
            index.heldBytes = index.bytes
            index.unsettledPerSigner = unsettledPerSigner(settled: [])
            return
        }
        // The signers whose statements count: the owner's active devices and current keys.
        var active = Dictionary(uniqueKeysWithValues: resolved.active.map { ($0.device, $0.signingKey) })
        for (signer, key) in resolved.admissionKeys {
            active[signer] = key.signingKey
        }
        let index = index
        let settled = resolved.verified.filter { id in
            resolved.standing.contains(id) || index.decoded[id].map { active[$0.signer] == index.signedWith[id] } == true
        }
        self.index.settled = settled
        self.index.heldBytes = statements.reduce(0) { $0 + (settled.contains($1.key) ? 0 : $1.value.size) }
        self.index.active = active
        self.index.retired = Set(resolved.members.values.filter(\.removed).map(\.device)).union(resolved.retiredKeys)
        self.index.admitted = Set(resolved.members.keys)
        self.index.unsettledPerSigner = unsettledPerSigner(settled: settled)
        let unsettled = self.index.provisional.subtracting(settled)
        let stays = past(of: statements.keys.filter { !unsettled.contains($0) }.flatMap { index.decoded[$0]?.seen ?? [] })
        let dropped = droppable().union(unsettled.subtracting(stays))
        self.index.provisional = []
        if !dropped.isEmpty, let kept = try? Self(
            journal: journal, anchor: anchor, statements: statements.filter { !dropped.contains($0.key) },
        ) {
            self = kept
        }
    }

    private func unsettledPerSigner(settled: Set<String>) -> [SyncDeviceID: Int] {
        statements.keys.reduce(into: [:]) { counts, id in
            if !settled.contains(id), let signer = index.decoded[id]?.signer {
                counts[signer, default: 0] += 1
            }
        }
    }

    /// The unsettled statements by a removed device, a retired admission key, or a device no
    /// standing admission admits, that no statement left names in `seen`: none of them counts
    /// now, and nothing waits on them. Should a later statement make one count, its signer, or a
    /// device that kept it, sends it again, and what an active signer sends goes in settled. A
    /// removed device's removal of an admitted device stays: a removal of its signer that arrives
    /// later can put the two on a ring, where both stand.
    private func droppable() -> Set<String> {
        var remaining = Set(statements.keys.filter { id in
            guard !index.settled.contains(id), let statement = index.decoded[id] else { return false }
            let signer = statement.signer
            if !signer.isAdmissionKey, !index.admitted.contains(signer) {
                return true
            }
            return index.retired.contains(signer)
                && !(statement.kind == .remove && index.admitted.contains(statement.device))
        })
        guard !remaining.isEmpty else { return [] }
        var cited = Set(statements.keys.filter { !remaining.contains($0) }.flatMap { index.decoded[$0]?.seen ?? [] })
        var named = remaining.intersection(cited)
        while !named.isEmpty {
            remaining.subtract(named)
            for id in named {
                cited.formUnion(index.decoded[id]?.seen ?? [])
            }
            named = remaining.intersection(cited)
        }
        return remaining
    }

    /// What a device that `remover` removed is sent to learn it is out: `remover`'s removal of it
    /// and its whole past, the lowest id when there are several. `nil` when the record holds no
    /// such removal.
    func removalNotice(of device: SyncDeviceID, by remover: SyncDeviceID) -> Self? {
        guard let id = index.decoded.filter({ $0.value.kind == .remove && $0.value.device == device && $0.value.signer == remover })
            .keys.min()
        else { return nil }
        let held = past(of: [id])
        return try? Self(journal: journal, anchor: anchor, statements: statements.filter { held.contains($0.key) })
    }

    /// How `device` is out of the journal, or `nil` while it is active or the record has no
    /// verified admission of it yet.
    struct Removal: Equatable, Sendable {
        /// The signer of the first standing removal of it, in causal order. `nil` when no
        /// removal names it: its admission fell, or its id was contested.
        let remover: SyncDeviceID?
        /// It was out in a fight it took part in (``isRemovedMutually(_:)``).
        let mutual: Bool
    }

    /// How `device` is out: a standing removal names it, two standing admissions contest its
    /// id, or its own admission verified and then fell, as a key-signed one does when a removal
    /// it had not seen retires the key. `nil` while it is active, or while no verified admission
    /// of it is here, as for a device still joining.
    func removal(of device: SyncDeviceID) -> Removal? {
        guard let resolved = try? resolve() else { return nil }
        if let member = resolved.members[device] {
            return member.removed ? Removal(remover: member.removedBy, mutual: isRemovedMutually(device)) : nil
        }
        let admitted = resolved.verified.contains { id in
            index.decoded[id].map { $0.kind == .admit && $0.device == device } == true
        }
        return admitted ? Removal(remover: nil, mutual: isRemovedMutually(device)) : nil
    }

    /// Whether `device` is out in a fight it took part in: a removal it signed stands, and no
    /// standing removal of it had seen that removal. That holds on a ring of removals, for the
    /// remover of a device that removed it through a puppet, and for a remover whose own
    /// admission fell in the fight.
    func isRemovedMutually(_ device: SyncDeviceID) -> Bool {
        guard let resolved = try? resolve(), !resolved.isActive(device) else { return false }
        let removals = resolved.standing.filter { index.decoded[$0]?.kind == .remove }
        let byIt = removals.filter { index.decoded[$0]?.signer == device }
        let ofIt = removals.filter { index.decoded[$0]?.device == device }.map { past(of: [$0]) }
        return byIt.contains { id in !ofIt.contains { $0.contains(id) } }
    }

    // MARK: Signing

    /// Admits `device` with its keys as one of the owner's devices on `identity`'s signature. A
    /// linked person's device goes in the links record (``SyncLinksRecord``). Throws when
    /// `identity` is not an active member, when the id is removed or held by other keys, or when
    /// the record is full.
    mutating func admit(
        _ device: SyncDeviceID, signingKey: Data, agreementKey: Data, name: String, platform: String,
        by identity: SyncIdentity, now: Int64,
    ) throws {
        let resolved = try resolve()
        guard resolved.isActive(identity.device),
              resolved.members[identity.device]?.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        if let existing = resolved.members[device] {
            guard !existing.removed, existing.signingKey == signingKey, existing.agreementKey == agreementKey else {
                throw SignError.deviceTaken
            }
            return
        }
        try sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: device, signer: identity.device, person: resolved.owner,
            signingKey: signingKey, agreementKey: agreementKey, name: Self.fitted(name, Self.maxNameBytes), platform: Self.fitted(platform, Self.maxPlatformBytes), at: now,
            seen: resolved.frontier(for: identity.device, citing: [resolved.members[identity.device]?.admission ?? ""]),
        ), with: identity)
    }

    /// Names `admission` as a current admission key on `identity`'s signature, retiring none:
    /// Turn On Automatic Joining. Throws when `identity` is not an active member, or the record
    /// is full.
    mutating func rekey(to admission: SyncAdmissionKey.Public, by identity: SyncIdentity, now: Int64) throws {
        let resolved = try resolve()
        guard resolved.isActive(identity.device),
              resolved.members[identity.device]?.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        let required = [resolved.members[identity.device]?.admission ?? ""] + keyIntroducers(resolved)
        try sign(SyncMembershipStatement(
            kind: .rekey, journal: journal, device: identity.device, signer: identity.device,
            admissionKey: admission.signingKey, admissionAgreementKey: admission.agreementKey, at: now,
            seen: resolved.frontier(for: identity.device, citing: minimal(required)),
        ), with: identity)
    }

    /// Removes `device` on `identity`'s signature. Nothing is wrapped to it from then on. The
    /// removal retires every admission key this device knows of, so a removed device holding a
    /// key cannot admit itself again until a rekey names a fresh one: its `seen` holds the `found` or `rekey` of every current key whatever a flood of
    /// concurrent heads leaves out, less those `device` signed, which fall with it. `links` names
    /// the shares and stops of `device` this device's links record keeps
    /// (``SyncLinksRecord/heads(of:)``, at most 40): those still count once it is out, and nothing
    /// else it signed there does.
    mutating func remove(_ device: SyncDeviceID, by identity: SyncIdentity, now: Int64, links: [String] = []) throws {
        let resolved = try resolve()
        guard let me = resolved.members[identity.device], !me.removed,
              me.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        guard let member = resolved.members[device], device != identity.device else { throw SignError.unknownDevice }
        guard !member.removed else { return }
        let required = [member.admission] + keyIntroducers(resolved, besides: device)
        try sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: device, signer: identity.device,
            links: links.isEmpty ? nil : Array(links.sorted().prefix(Self.maxSeenCount)),
            at: now, seen: resolved.frontier(for: identity.device, citing: minimal([me.admission] + required)),
        ), with: identity.signingKey)
    }

    /// Signs this device's `present` (``SyncMembershipStatement/Kind/present``) when it has signed
    /// nothing here yet that the record verified, so a sharer following this journal can see the
    /// device holds its key. Answers whether it signed. Throws when `identity` is not an active
    /// member or the record is full.
    @discardableResult
    mutating func present(by identity: SyncIdentity, now: Int64) throws -> Bool {
        let resolved = try resolve()
        guard let me = resolved.members[identity.device], !me.removed,
              me.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
        guard !resolved.provers.contains(identity.device) else { return false }
        try sign(SyncMembershipStatement(
            kind: .present, journal: journal, device: identity.device, signer: identity.device, at: now,
            seen: resolved.frontier(for: identity.device, citing: [me.admission]),
        ), with: identity)
        return true
    }

    /// The `found` or `rekey` that named each current admission key, less those `signer` signed.
    private func keyIntroducers(_ resolved: Resolved, besides signer: SyncDeviceID? = nil) -> [String] {
        resolved.admissionKeys.values.map(\.introducedBy).filter { index.decoded[$0]?.signer != signer }
    }

    /// `ids` less every one in the past of another, sorted: the same past in fewer ids.
    private func minimal(_ ids: [String]) -> [String] {
        let unique = Set(ids.filter { !$0.isEmpty })
        let earlier = past(of: unique.flatMap { index.decoded[$0]?.seen ?? [] })
        return unique.subtracting(earlier).sorted()
    }

    /// Admits `identity` as one of the owner's devices on the signature of `admission`, which must
    /// be a current admission key of the record: how a device signed into the same account joins.
    /// Throws when the key is not current, or when the id is removed or held by other keys.
    mutating func admit(
        _ identity: SyncIdentity, name: String, platform: String, with admission: SyncAdmissionKey, now: Int64,
    ) throws {
        let resolved = try resolve()
        let key = admission.publicKeys
        guard resolved.admissionKeys[key.signer]?.signingKey == key.signingKey else { throw SignError.notAMember }
        let signingKey = identity.signingKey.publicKey.rawRepresentation
        let agreementKey = identity.agreementKey.publicKey.rawRepresentation
        if let existing = resolved.members[identity.device] {
            guard !existing.removed, existing.signingKey == signingKey, existing.agreementKey == agreementKey else {
                throw SignError.deviceTaken
            }
            return
        }
        try sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: identity.device, signer: key.signer, person: resolved.owner,
            signingKey: signingKey, agreementKey: agreementKey, name: Self.fitted(name, Self.maxNameBytes), platform: Self.fitted(platform, Self.maxPlatformBytes), at: now,
            seen: resolved.frontier(for: key.signer, citing: [resolved.admissionKeys[key.signer]?.introducedBy ?? ""]),
        ), with: admission.signingKey)
    }

    private mutating func sign(_ statement: SyncMembershipStatement, with identity: SyncIdentity) throws {
        try sign(statement, with: identity.signingKey)
    }

    private mutating func sign(_ statement: SyncMembershipStatement, with key: Curve25519.Signing.PrivateKey) throws {
        guard try insert(SignedSyncMembershipStatement.sign(statement, with: key)) else {
            throw SignError.refused
        }
        refresh()
    }

    // MARK: Resolution

    /// The members the statements establish from the anchor, decided by the set of statements
    /// alone, whatever order they arrived in, in one pass over them in causal order:
    ///
    /// 1. **Grounding.** A statement takes part only once its `seen` names at least one statement
    ///    and every id in it is present and grounded, down to the anchor. Its past is what `seen`
    ///    names and, transitively, everything those saw; every rule that asks whether a statement
    ///    had seen another asks whether the other is in its past. Until then it waits. Statements
    ///    are taken in causal order, layer by layer, each layer by id.
    /// 2. **Verified.** A statement is verified when its signer is admitted in the state its past
    ///    builds (rule 5) and its signature verifies with the key the signer was admitted under.
    /// 3. **Admission.** A verified admission counts when its signer is active in that state and
    ///    the state has never admitted the id.
    /// 4. **Removal.** A verified removal counts when its signer is active in that state and the
    ///    state has admitted the target, another device than the signer. Any device can be
    ///    removed this way, the founder too. A removal of the signer itself counts for nothing: a
    ///    device leaves by turning sync off, and a removed device's backdated removal of itself
    ///    would otherwise retire the admission key (rule 6) under every device it had not seen.
    /// 5. **State.** The state of a set of statements is built from the counting statements that
    ///    stand. A statement stands when its signer's admission (the anchor, for the founder)
    ///    stands in its past, and no standing removal of its signer had not seen it, whatever its
    ///    kind and however it is dated: a removed device's statements stand only if every removal
    ///    of it had seen them, and so does everything down a chain from them. Removals that
    ///    defeat each other (A and B remove each other, neither having seen the other, or a
    ///    longer ring) all stand, so every device on the ring is removed, and each one's
    ///    concurrent statements fall as any removed device's do. A conflict that runs through a
    ///    support instead (a removal of the device that admitted another removal's signer) has
    ///    every removal in it stand. Conflicts are settled earliest
    ///    first, from the statements alone (``Resolution``). The state's devices are those its
    ///    standing admissions admit, each under the keys its admission names, with every device a
    ///    standing removal names marked removed. Each admission binds only its own keys: an id
    ///    that two standing admissions name with different keys is marked removed, and one
    ///    that a later admission names with the same keys keeps its first. A removed id never
    ///    returns.
    /// 6. **Admission keys.** The state also holds the admission keys that the anchor and its
    ///    standing `rekey` statements name. Every standing removal
    ///    retires each admission key named in its past. An admission signed by an admission key
    ///    is verified when the key is held and not retired in the state its past builds, and
    ///    counts as rule 3 says when it admits a device of the journal's owner. Rule 5 treats the
    ///    key as a device that each retiring removal removes: an admission the key signed that a
    ///    retiring removal had not seen does not stand. A key signs nothing else, and its
    ///    admissions are never removals' signers.
    /// 7. **Own devices only.** Every admission names the owner. Sharing and linked people's
    ///    devices live in the links record (``SyncLinksRecord``), which never changes what this
    ///    record resolves. A `present` counts for nothing; it shows its signer holds its key.
    ///
    /// Each rule reads a statement's own past alone, so concurrent statements never decide each
    /// other, except as rule 5 lets a removal void what its target signed concurrently.
    ///
    /// Accepted limit: with no trusted clock, a removed device can backdate a removal of the
    /// device that removed it, and that counts as a concurrent mutual removal, in which both
    /// devices go. A thief on a stolen device is out once any device removes it, and so is the
    /// device that removed it. Its removals of other devices fall, since the removal of it had
    /// not seen them, except those on a conflict with that removal: a removal of a device in
    /// the chain that admitted the remover, or of any device when the remover joined by the
    /// admission key, which every removal retires. Those stand, and take with them what they
    /// void (the protocol spec's accepted limit). The remover resets as any removed device does (sync off, a new
    /// identity, its data kept) and joins again with a code from a device still in. Should a
    /// fight leave no device standing, Remove This Device on any device starts a fresh journal from that
    /// device's data, and the others join it with a code.
    ///
    /// The answer depends on the journal, the anchor and the statements with the keys they
    /// verified with alone, which is all ``Resolution`` reads.
    func resolve() throws -> Resolved {
        try Resolution(journal: journal, anchor: anchor, statements: index.decoded, keys: index.signedWith).resolved()
    }

    /// Rule 1 over `seen`, each statement's `seen` by id: the anchor and every statement whose
    /// `seen` names at least one statement, each present and grounded. Walks with an explicit
    /// stack, so a chain of any depth costs no call stack.
    static func grounded(_ seen: [String: Set<String>], anchor: String) -> Set<String> {
        var result: [String: Bool] = [anchor: true]
        var onPath: Set<String> = []
        for start in seen.keys where result[start] == nil {
            var stack: [(id: String, expanded: Bool)] = [(start, false)]
            while let (id, expanded) = stack.popLast() {
                guard result[id] == nil else { continue }
                guard let past = seen[id], !past.isEmpty else {
                    result[id] = false
                    continue
                }
                if expanded {
                    onPath.remove(id)
                    // A predecessor still on the path is a cycle: it never grounds.
                    result[id] = past.allSatisfy { result[$0] == true }
                    continue
                }
                onPath.insert(id)
                stack.append((id, true))
                for predecessor in past where result[predecessor] == nil && !onPath.contains(predecessor) {
                    stack.append((predecessor, false))
                }
            }
        }
        return Set(result.filter(\.value).keys)
    }
}
