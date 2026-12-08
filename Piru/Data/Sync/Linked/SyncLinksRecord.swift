import CryptoKit
import Foundation

/// The people a journal is shared with and their devices (relay protocol, "Linked people"):
/// `share` and `stop` statements and linked devices' `admit` and `remove`, each signed by one of
/// the owner's devices under the links context. It lives beside the journal's membership record,
/// which it never changes, and travels among the owner's devices; each linked person's devices
/// get their own part of it (``projection(for:)``).
///
/// Resolved against the membership record (`own`):
///
/// 1. **Signers.** A statement counts when its signature verifies under its signer's key in
///    `own` and the signer is active there, or removed by standing removals that each name in
///    their `links` a statement of the signer's whose `prior` chain holds it.
/// 2. **Sharing.** A person's latest statements are their counting `share`s and `stop`s of the
///    highest `epoch`. A `stop` among them stops sharing; otherwise the journal is shared in the
///    narrowest scope among them, since the earliest of them.
/// 3. **Steward.** The person's share in force is the first by id of their shares of the
///    highest epoch among shares. Its signer is their steward, the one device that signs their
///    devices in and out, and its `follows` the anchor of their own journal's record it follows.
/// 4. **Devices.** A person's devices are what the steward's `admit`s and `remove`s under the
///    share in force leave, read along the steward's `prior` chain from that share. A device
///    whose latest statements on every branch are admissions with one set of keys is theirs,
///    active while the journal is shared with them. Past ``maxAdmissions`` admissions on a
///    branch, or ``maxChain`` statements under a share, the rest count for nothing.
/// 5. **Ids.** An id the membership record holds is no linked device's, and an id active under
///    two people is active under neither.
///
/// The record keeps only what can still count (``compacted(_:)``): a person's latest shares and
/// stops, their share in force and the statements under it, and for a person sharing stopped
/// with only while fewer than ``maxPeopleWithDevices`` people's devices are kept.
nonisolated struct SyncLinksRecord: Hashable, Sendable {
    /// The most active devices of one person a steward admits.
    static let maxDevices = 16
    /// The most admissions a steward signs under one share: what a thief on a linked person's
    /// device can make it sign by churning their own record.
    static let maxAdmissions = 32
    /// The most admissions and removals under one share that count.
    static let maxChain = 2 * maxAdmissions
    /// The most people the journal is shared with at once.
    static let maxSharedPeople = 8
    /// The most people whose devices the record keeps, those it is shared with first, then those
    /// sharing stopped with most recently: whose devices are sent the stop.
    static let maxPeopleWithDevices = 8
    /// The bytes past which no share is signed. A stop is always signed: it leaves the person's
    /// devices at most where they were.
    static let shareCeiling = maxRecordBytes - 64 * 1024
    /// The most bytes the record's statements take: it travels in one sealed envelope.
    static let maxRecordBytes = SyncMembershipRecord.maxRecordBytes

    enum SignError: Error, Equatable {
        /// The signer is not an active device of the membership record.
        case notAMember
        /// The journal is not shared with the person now.
        case notShared
        /// The record is full, or the journal is shared with ``maxSharedPeople`` people.
        case full
        /// The id is an owner device's, or is not derived from its signing key.
        case deviceTaken
    }

    /// A linked person's device as the record resolves it.
    struct Device: Hashable, Sendable {
        let device: SyncDeviceID
        let person: UUID
        let signingKey: Data
        let agreementKey: Data
        let name: String
        let platform: String
        /// When the steward first admitted it under the share in force (its clock, milliseconds).
        let addedAt: Int64
        /// Its latest statements on every branch admit it, with one set of keys.
        let admitted: Bool
        /// Admitted, shared with now, and active under no other person.
        var active: Bool
    }

    /// Sharing with one person.
    struct Person: Hashable, Sendable {
        let person: UUID
        /// What they read; `nil` once sharing stopped.
        var scope: SyncShareScope?
        /// When the latest shares were signed (the earliest of them), or sharing stopped.
        var since: Int64
        /// The highest epoch of their shares and stops.
        var epoch: Int64
        /// The share in force: the first by id of the shares of the highest epoch among shares.
        var share: String?
        /// The share in force's signer.
        var steward: SyncDeviceID?
        /// The anchor of the person's own record the share in force follows.
        var follows: String?
        var devices: [SyncDeviceID: Device] = [:]
        /// The admissions under the share in force, on the branch with most.
        var admissions = 0

        var activeDevices: [Device] {
            devices.values.filter(\.active).sorted { ($0.addedAt, $0.device) < ($1.addedAt, $1.device) }
        }
    }

    /// Sharing as one person's settings show it.
    struct Share: Hashable, Sendable {
        var scope: SyncShareScope?
        var since: Int64
    }

    struct Resolved: Hashable, Sendable {
        let journal: UUID
        let people: [UUID: Person]
        /// The ids of the statements that count.
        let counting: Set<String>
        /// The ids of the statements the record keeps.
        let kept: Set<String>

        var shares: [UUID: Share] {
            people.mapValues { Share(scope: $0.scope, since: $0.since) }
        }

        /// The people the journal is shared with now.
        var shared: [UUID] {
            people.values.filter { $0.scope != nil }.map(\.person).sorted { $0.uuidString < $1.uuidString }
        }

        /// The person `device` is an active linked device of.
        func person(of device: SyncDeviceID) -> UUID? {
            people.values.first { $0.devices[device]?.active == true }?.person
        }

        /// What the engine merges under: `own`'s membership, every linked device listed (retired
        /// when not active), every person it was ever shared with as a writer, and those it is
        /// shared with now as readers.
        func membership(over own: SyncMembershipRecord.Resolved) -> SyncMembership {
            var membership = own.membership
            for person in people.values {
                membership.writers.insert(person.person)
                if let scope = person.scope {
                    membership.readers[person.person] = scope
                }
                for device in person.devices.values where membership.devices[device.device] == nil {
                    membership.devices[device.device] = SyncMembership.Device(
                        person: device.person, signingKey: device.signingKey, agreementKey: device.agreementKey,
                        retired: !device.active,
                    )
                }
            }
            return membership
        }
    }

    let journal: UUID
    private(set) var statements: [String: SignedSyncMembershipStatement]
    /// Each stored statement decoded, by id.
    private var decoded: [String: SyncMembershipStatement] = [:]
    /// The key each statement kept by the last compaction verified with, so a statement is
    /// verified once.
    private var signedWith: [String: Data] = [:]

    init(journal: UUID, statements: [String: SignedSyncMembershipStatement] = [:]) {
        self.journal = journal
        self.statements = [:]
        for (id, signed) in statements where signed.id == id {
            guard let statement = signed.statement, Self.isWellFormed(statement, signed: signed, journal: journal) else { continue }
            self.statements[id] = signed
            decoded[id] = statement
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.journal == rhs.journal && lhs.statements == rhs.statements
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(journal)
        hasher.combine(statements)
    }

    var bytes: Int {
        statements.values.reduce(0) { $0 + $1.size }
    }

    /// What identifies the record's content: SHA-256 over its statement ids in order.
    var digest: Data {
        Data(SHA256.hash(data: Data(statements.keys.sorted().joined(separator: "\n").utf8)))
    }

    /// The statements about `person`: what their devices are sent.
    func projection(for person: UUID) -> Self {
        var projection = Self(journal: journal)
        for (id, statement) in decoded where statement.person == person {
            projection.statements[id] = statements[id]
            projection.decoded[id] = statement
            projection.signedWith[id] = signedWith[id]
        }
        return projection
    }

    /// The latest links statements `device` signed, one per branch of each person's chain: what
    /// a removal of it names (``SyncMembershipRecord/remove(_:by:now:links:)``).
    func heads(of device: SyncDeviceID) -> [String] {
        let own = decoded.filter { $0.value.signer == device }
        let named = Set(own.values.compactMap(\.prior))
        return own.keys.filter { !named.contains($0) }.sorted()
    }

    // MARK: Well-formed statements

    /// Whether `statement` has the shape a links statement of `journal` takes, whatever signed it.
    private static func isWellFormed(_ statement: SyncMembershipStatement, signed: SignedSyncMembershipStatement, journal: UUID) -> Bool {
        guard statement.journal == journal, statement.seen.isEmpty, statement.links == nil,
              statement.person != nil, !statement.signer.isAdmissionKey, signed.keepsLimits(statement),
              statement.admissionKey == nil, statement.admissionAgreementKey == nil,
              [statement.follows, statement.under, statement.prior].allSatisfy({ ($0?.utf8.count ?? 0) <= SyncMembershipRecord.maxSeenIDBytes })
        else { return false }
        switch statement.kind {
        case .share:
            return statement.device == statement.signer && (statement.epoch ?? 0) > 0 && statement.under == nil
                && statement.scope.flatMap(SyncShareScope.init(rawValue:)) != nil && statement.signingKey == nil
        case .stop:
            return statement.device == statement.signer && (statement.epoch ?? 0) > 0 && statement.under == nil
                && statement.scope == nil && statement.follows == nil && statement.signingKey == nil
        case .admit:
            guard let signingKey = statement.signingKey, signingKey.count == 32,
                  statement.agreementKey?.count == 32, statement.under != nil, statement.epoch == nil
            else { return false }
            return statement.device == .derived(from: signingKey)
        case .remove:
            return statement.under != nil && statement.epoch == nil && statement.signingKey == nil
        case .found, .rekey, .present:
            return false
        }
    }

    // MARK: Resolution

    /// The record as `own`, its journal's membership record resolved, makes it.
    func resolve(_ own: SyncMembershipRecord.Resolved) -> Resolved {
        let counting = counting(own)
        var people: [UUID: Person] = [:]
        var kept: Set<String> = []
        var byPerson: [UUID: [String]] = [:]
        for id in counting.sorted() {
            if let person = decoded[id]?.person {
                byPerson[person, default: []].append(id)
            }
        }
        var visitedByPerson: [UUID: Set<String>] = [:]
        for (person, ids) in byPerson {
            guard let (resolved, latest, visited) = resolve(person, ids: ids, own: own) else { continue }
            people[person] = resolved
            kept.formUnion(latest)
            visitedByPerson[person] = visited
        }
        // Rule 5: an id active under two people is active under neither.
        var activeUnder: [SyncDeviceID: Int] = [:]
        for person in people.values {
            for device in person.devices.values where device.active {
                activeUnder[device.device, default: 0] += 1
            }
        }
        for (device, count) in activeUnder where count > 1 {
            for person in people.keys where people[person]?.devices[device] != nil {
                people[person]?.devices[device]?.active = false
            }
        }
        // The people whose devices are kept: those shared with, then those stopped most recently.
        let stopped = people.values.filter { $0.scope == nil }.sorted { ($0.since, $0.person.uuidString) > ($1.since, $1.person.uuidString) }
        let slots = max(0, Self.maxPeopleWithDevices - people.values.count { $0.scope != nil })
        let dropped = Set(stopped.dropFirst(slots).map(\.person))
        for person in people.keys {
            if dropped.contains(person) {
                people[person]?.devices = [:]
                people[person]?.admissions = 0
            } else {
                kept.formUnion(visitedByPerson[person] ?? [])
                if let share = people[person]?.share {
                    kept.insert(share)
                }
            }
        }
        return Resolved(journal: journal, people: people, counting: counting, kept: kept)
    }

    /// Rule 1: the ids of the statements that count.
    private func counting(_ own: SyncMembershipRecord.Resolved) -> Set<String> {
        var verified: [SyncDeviceID: [String]] = [:]
        for (id, statement) in decoded {
            guard let member = own.members[statement.signer], member.person == own.owner,
                  signedWith[id] == member.signingKey
                  || statements[id]?.isSigned(by: member.signingKey, context: SignedSyncMembershipStatement.linksContext) == true
            else { continue }
            verified[statement.signer, default: []].append(id)
        }
        var counting: Set<String> = []
        for (signer, ids) in verified {
            guard let member = own.members[signer] else { continue }
            guard member.removed else {
                counting.formUnion(ids)
                continue
            }
            guard !member.removalLinks.isEmpty else { continue }
            var endorsed: Set<String>?
            for links in member.removalLinks {
                var chains: Set<String> = []
                for head in links {
                    chains.formUnion(chain(from: head, signer: signer))
                }
                endorsed = endorsed.map { $0.intersection(chains) } ?? chains
            }
            counting.formUnion(Set(ids).intersection(endorsed ?? []))
        }
        return counting
    }

    /// `head` and every statement before it in its signer's chain about the same person.
    private func chain(from head: String, signer: SyncDeviceID) -> Set<String> {
        var chain: Set<String> = []
        var next: String? = head
        while let id = next, let statement = decoded[id], statement.signer == signer, chain.insert(id).inserted {
            next = statement.prior.flatMap { prior in decoded[prior]?.person == statement.person ? prior : nil }
        }
        return chain
    }

    /// Rules 2 to 4 for one person, from their counting statements `ids`: the person, their
    /// latest shares and stops, and the statements read under the share in force. `nil` for a
    /// person with no counting share or stop.
    private func resolve(
        _ person: UUID, ids: [String], own: SyncMembershipRecord.Resolved,
    ) -> (Person, latest: Set<String>, visited: Set<String>)? {
        let sharing = ids.filter { decoded[$0]?.kind == .share || decoded[$0]?.kind == .stop }
        guard !sharing.isEmpty else { return nil }
        let epoch = sharing.compactMap { decoded[$0]?.epoch }.max() ?? 0
        let latest = sharing.filter { decoded[$0]?.epoch == epoch }
        let latestShares = latest.filter { decoded[$0]?.kind == .share }
        let stopped = latest.contains { decoded[$0]?.kind == .stop } || latestShares.isEmpty
        let shares = sharing.filter { decoded[$0]?.kind == .share }
        let shareEpoch = shares.compactMap { decoded[$0]?.epoch }.max()
        let inForce = shares.filter { decoded[$0]?.epoch == shareEpoch }.min()
        var resolved = Person(person: person, scope: nil, since: 0, epoch: epoch)
        if stopped {
            resolved.since = latest.filter { decoded[$0]?.kind == .stop }.compactMap { decoded[$0]?.at }.max() ?? 0
        } else {
            resolved.scope = latestShares.compactMap { decoded[$0]?.scope.flatMap(SyncShareScope.init(rawValue:)) }
                .reduce(SyncShareScope.everything) { $0.narrowed(by: $1) }
            resolved.since = latestShares.compactMap { decoded[$0]?.at }.min() ?? 0
        }
        guard let inForce, let share = decoded[inForce] else { return (resolved, Set(latest), []) }
        resolved.share = inForce
        resolved.steward = share.signer
        resolved.follows = share.follows
        let counting = Set(ids)
        var children: [String: [String]] = [:]
        for id in ids {
            guard let statement = decoded[id], statement.kind == .admit || statement.kind == .remove,
                  statement.under == inForce, statement.signer == share.signer, let prior = statement.prior,
                  counting.contains(prior) || prior == inForce
            else { continue }
            children[prior, default: []].append(id)
        }
        var walk = Walk(record: self, children: children)
        walk.visit(inForce, path: [:], admissions: 0)
        for (device, tips) in walk.tips {
            guard own.members[device] == nil else { continue }
            let admissions = walk.admissions(of: device)
            guard let first = admissions.first, let firstStatement = decoded[first],
                  let signingKey = firstStatement.signingKey, let agreementKey = firstStatement.agreementKey
            else { continue }
            let sameKeys = admissions.allSatisfy {
                decoded[$0]?.signingKey == signingKey && decoded[$0]?.agreementKey == agreementKey
            }
            let admitted = tips.allSatisfy { decoded[$0]?.kind == .admit }
            let last = tips.compactMap { decoded[$0] }.filter { $0.kind == .admit }.max { ($0.at, $0.name ?? "") < ($1.at, $1.name ?? "") }
            resolved.devices[device] = Device(
                device: device, person: person, signingKey: signingKey, agreementKey: agreementKey,
                name: last?.name ?? firstStatement.name ?? "", platform: last?.platform ?? firstStatement.platform ?? "",
                addedAt: firstStatement.at, admitted: sameKeys && admitted, active: !stopped && sameKeys && admitted,
            )
        }
        resolved.admissions = walk.mostAdmissions
        return (resolved, Set(latest), walk.visited)
    }

    /// Rule 4's reading of the steward's chain under a share: depth first, children by id, each
    /// branch keeping the latest statement about each device.
    private struct Walk {
        let record: SyncLinksRecord
        let children: [String: [String]]
        /// The latest statements about each device on any branch.
        private(set) var tips: [SyncDeviceID: Set<String>] = [:]
        private(set) var visited: Set<String> = []
        private(set) var mostAdmissions = 0
        private var admitted: [SyncDeviceID: [String]] = [:]

        init(record: SyncLinksRecord, children: [String: [String]]) {
            self.record = record
            self.children = children
        }

        func admissions(of device: SyncDeviceID) -> [String] {
            admitted[device] ?? []
        }

        mutating func visit(_ id: String, path: [SyncDeviceID: String], admissions: Int) {
            mostAdmissions = max(mostAdmissions, admissions)
            var leaf = true
            for child in (children[id] ?? []).sorted() {
                guard visited.count < SyncLinksRecord.maxChain, let statement = record.decoded[child] else { break }
                if statement.kind == .admit {
                    guard admissions < SyncLinksRecord.maxAdmissions else { continue }
                } else if path[statement.device] == nil {
                    continue
                }
                visited.insert(child)
                leaf = false
                if statement.kind == .admit {
                    admitted[statement.device, default: []].append(child)
                }
                var next = path
                next[statement.device] = child
                visit(child, path: next, admissions: admissions + (statement.kind == .admit ? 1 : 0))
            }
            if leaf {
                for (device, tip) in path {
                    tips[device, default: []].insert(tip)
                }
            }
        }
    }

    // MARK: Merging

    /// The record holding only what can still count in `own`.
    func compacted(_ own: SyncMembershipRecord.Resolved) -> Self {
        let kept = resolve(own).kept
        var compacted = Self(journal: journal)
        for id in kept {
            compacted.statements[id] = statements[id]
            compacted.decoded[id] = decoded[id]
            compacted.signedWith[id] = decoded[id].flatMap { own.members[$0.signer]?.signingKey }
        }
        return compacted
    }

    /// Takes in `other`'s statements, those about `person` alone when it is given, and keeps what
    /// can still count in `own`. Answers whether the record changed. A result past
    /// ``maxRecordBytes`` is refused whole.
    @discardableResult
    mutating func merge(_ other: Self, own: SyncMembershipRecord.Resolved, person: UUID? = nil) -> Bool {
        guard other.journal == journal else { return false }
        var union = self
        for (id, signed) in other.statements where union.statements[id] == nil {
            guard let statement = other.decoded[id], person.map({ statement.person == $0 }) ?? true else { continue }
            union.statements[id] = signed
            union.decoded[id] = statement
        }
        let compacted = union.compacted(own)
        guard compacted != self, compacted.bytes <= Self.maxRecordBytes else { return false }
        self = compacted
        return true
    }

    // MARK: Signing

    /// Share My Journal: shares the journal with `person` in `scope` on `identity`'s signature,
    /// following `follows`, the anchor of their own record, when it is known; the person's share
    /// in force's when it is `nil`. The signer becomes their steward.
    mutating func share(
        with person: UUID, scope: SyncShareScope, follows: String? = nil, by identity: SyncIdentity,
        own: SyncMembershipRecord.Resolved, now: Int64,
    ) throws {
        try checkSigner(identity, own: own)
        let resolved = resolve(own)
        let current = resolved.people[person]
        guard current?.scope != nil || resolved.shared.count < Self.maxSharedPeople, bytes <= Self.shareCeiling else {
            throw SignError.full
        }
        try sign(SyncMembershipStatement(
            kind: .share, journal: journal, device: identity.device, signer: identity.device, person: person,
            scope: scope.rawValue, follows: follows ?? current?.follows, epoch: (current?.epoch ?? 0) + 1,
            prior: head(of: identity.device, about: person), at: now, seen: [],
        ), with: identity, own: own)
    }

    /// Stop Sharing: nothing more is sealed to `person`'s devices. Always signed while the
    /// signer is active: it drops what was under the person's earlier shares.
    mutating func stop(sharingWith person: UUID, by identity: SyncIdentity, own: SyncMembershipRecord.Resolved, now: Int64) throws {
        try checkSigner(identity, own: own)
        guard let current = resolve(own).people[person], current.scope != nil else { throw SignError.notShared }
        try sign(SyncMembershipStatement(
            kind: .stop, journal: journal, device: identity.device, signer: identity.device, person: person,
            epoch: current.epoch + 1, prior: head(of: identity.device, about: person), at: now, seen: [],
        ), with: identity, own: own)
    }

    /// Admits `device` as `person`'s, on the signature of `identity`, their steward.
    mutating func admit(
        _ device: SyncMembershipRecord.Member, person: UUID, by identity: SyncIdentity, own: SyncMembershipRecord.Resolved,
        now: Int64,
    ) throws {
        try checkSigner(identity, own: own)
        guard let current = resolve(own).people[person], current.scope != nil, current.steward == identity.device,
              let share = current.share
        else { throw SignError.notShared }
        guard own.members[device.device] == nil, device.device == .derived(from: device.signingKey) else {
            throw SignError.deviceTaken
        }
        try sign(SyncMembershipStatement(
            kind: .admit, journal: journal, device: device.device, signer: identity.device, person: person,
            signingKey: device.signingKey, agreementKey: device.agreementKey, name: Self.sanitized(device.name, SyncMembershipRecord.maxNameBytes),
            platform: Self.sanitized(device.platform, SyncMembershipRecord.maxPlatformBytes), under: share,
            prior: head(of: identity.device, about: person), at: now, seen: [],
        ), with: identity, own: own)
    }

    /// Removes `person`'s `device`, on the signature of `identity`, their steward.
    mutating func remove(
        _ device: SyncDeviceID, person: UUID, by identity: SyncIdentity, own: SyncMembershipRecord.Resolved, now: Int64,
    ) throws {
        try checkSigner(identity, own: own)
        guard let current = resolve(own).people[person], current.steward == identity.device, let share = current.share else {
            throw SignError.notShared
        }
        try sign(SyncMembershipStatement(
            kind: .remove, journal: journal, device: device, signer: identity.device, person: person, under: share,
            prior: head(of: identity.device, about: person), at: now, seen: [],
        ), with: identity, own: own)
    }

    private func checkSigner(_ identity: SyncIdentity, own: SyncMembershipRecord.Resolved) throws {
        guard let me = own.members[identity.device], !me.removed, me.person == own.owner,
              me.signingKey == identity.signingKey.publicKey.rawRepresentation
        else { throw SignError.notAMember }
    }

    /// The latest statement `signer` made about `person` here: the first by id when its chain forked.
    private func head(of signer: SyncDeviceID, about person: UUID) -> String? {
        let own = decoded.filter { $0.value.signer == signer && $0.value.person == person }
        let named = Set(own.values.compactMap(\.prior))
        return own.keys.filter { !named.contains($0) }.min()
    }

    private mutating func sign(_ statement: SyncMembershipStatement, with identity: SyncIdentity, own: SyncMembershipRecord.Resolved) throws {
        let signed = try SignedSyncMembershipStatement.sign(statement, with: identity.signingKey, context: SignedSyncMembershipStatement.linksContext)
        guard Self.isWellFormed(statement, signed: signed, journal: journal) else { throw SignError.full }
        var copy = self
        copy.statements[signed.id] = signed
        copy.decoded[signed.id] = statement
        let compacted = copy.compacted(own)
        guard compacted.statements[signed.id] != nil else { throw SignError.full }
        self = compacted
    }

    /// `text` with control characters, quotes and backslashes taken out, cut to `bytes`: what a
    /// linked device's name and platform take in an admission, so its JSON is never longer.
    static func sanitized(_ text: String, _ bytes: Int) -> String {
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar) && scalar != "\"" && scalar != "\\"
        }))
        return SyncMembershipRecord.fitted(plain, bytes)
    }
}

nonisolated extension SyncLinksRecord: Codable {
    private enum CodingKeys: String, CodingKey {
        case journal
        case statements
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            journal: container.decode(UUID.self, forKey: .journal),
            statements: container.decode([String: SignedSyncMembershipStatement].self, forKey: .statements),
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(journal, forKey: .journal)
        try container.encode(statements, forKey: .statements)
    }
}
