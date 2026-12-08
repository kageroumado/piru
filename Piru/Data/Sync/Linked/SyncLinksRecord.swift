import CryptoKit
import Foundation

/// The people a journal is shared with and their devices (relay protocol, "Linked people"):
/// `share` and `stop` statements and linked devices' `admit` and `remove`, each signed by one of
/// the owner's devices under the links context. It lives beside the journal's membership record,
/// which it never changes, and travels among the owner's devices; each linked person's devices
/// get their part of it (``part(for:in:)``).
///
/// Resolved against the membership record (`own`):
///
/// 1. **Signers.** A statement counts when its signature verifies under its signer's key in
///    `own` and the signer is active there. A removed signer's `share` or `stop` counts when
///    every standing removal of it names it in its `links`; its `admit`s and `remove`s never
///    count.
/// 2. **Sharing.** Each signer's latest share or stop about a person is the one of its highest
///    epoch (a stop before a share, then the first by id). The person's latest are the first
///    ``maxLatest`` of those by epoch, highest first, stops first, then by id; those of the
///    highest epoch decide. A `stop` among them stops sharing; otherwise the journal is shared in
///    the narrowest scope among them, since the earliest of them.
/// 3. **Steward.** The person's share in force is the first by id of their shares of the
///    highest epoch among shares. Its signer is their steward, the one device that signs their
///    devices in and out, and its `follows` the anchor of their own journal's record it follows.
/// 4. **Devices.** A person's devices are what the steward's `admit`s and `remove`s under the
///    share in force leave, read along the steward's `prior` chain from that share. A device
///    whose latest statements on every branch are admissions with one set of keys is theirs,
///    active while the journal is shared with them. Past ``maxAdmissions`` admissions on a
///    branch, or ``maxChain`` statements under a share, the rest count for nothing. A removed
///    steward admits nobody: the person has no devices until a share from an active owner device
///    is in force, which the person's accept of a new invite signs (``SyncLinkedFollow``).
/// 5. **Ids.** An id the membership record holds is no linked device's, and an id active under
///    two people is active under neither.
/// 6. **Caps.** At most ``maxSharedPeople`` people are shared with: those whose shares in force
///    come first by id. For the rest only stops count. The record keeps ``maxKeptPeople`` people,
///    those shared with, then those stopped most recently; of those, the first
///    ``maxPeopleWithDevices`` keep their share in force and devices.
/// 7. **Tombstones.** A stopped person past the kept people leaves their highest stop epoch
///    behind (``tombstones``), and no share of theirs at or below it counts: a stop is never
///    forgotten, so an older share an offline device still holds never shares again.
///
/// The record keeps only what can still count (``compacted(_:)``): each kept person's latest
/// shares and stops, and for those that keep devices, the share in force and the statements read
/// under it. Every replica computes the same from the same statements, so the caps hold in the
/// record itself, and its bytes stay within ``maxRecordBytes``.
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
    /// The most people whose share in force and devices the record keeps: those shared with,
    /// then those sharing stopped with most recently, whose devices are sent the stop.
    static let maxPeopleWithDevices = 8
    /// The most people the record keeps at all; a person past it is forgotten, stop and all. It
    /// also bounds what a removal of an owner device names (``heads(of:)``): its latest share or
    /// stop for each person kept and the shares in force of those with devices, at most 40, within
    /// ``SyncMembershipRecord/maxSeenCount``.
    static let maxKeptPeople = 32
    /// The most of a person's latest shares and stops, one per signer, that count and are kept.
    static let maxLatest = 4
    /// The highest epoch a share or stop carries. A stop at it still stops sharing, since a stop
    /// comes before a share of its epoch; no share is signed past it.
    static let maxEpoch: Int64 = 1 << 40
    /// How far above the highest epoch other devices hold for a person a removed device's share or
    /// stop may stand and still be named by its removal (``heads(of:)``). An honest device moves a
    /// person's epoch by one per Share or Stop, so it never gets near; a thief that jumps further
    /// counts for nothing once removed, and ``maxEpoch`` takes 2^20 removed thieves to reach.
    static let maxEpochStep: Int64 = 1 << 20
    /// The most people whose stop the record remembers past the kept ones (``tombstones``): the
    /// highest epochs are kept.
    static let maxTombstones = 1024
    /// The most bytes the record's statements take (``SignedSyncMembershipStatement/size``): it
    /// travels in one sealed envelope, and a decoded record past it is refused whole.
    ///
    /// The caps keep a compacted record within it. A well-formed statement
    /// (``isWellFormed(_:signed:journal:)``) sets only its kind's fields, each in as many JSON
    /// bytes as it holds, so its size has a ceiling: the 64-byte signature, braces, commas and
    /// keys, UUIDs at 38 bytes quoted, 32-byte keys at 46 in base64, the `under` and `prior` of a
    /// statement read under a share at 45 (they name counting statements), `follows` and a
    /// share's or stop's `prior` at 66 (``isID(_:)`` at its longest), `at` at 20 digits
    /// (`Int64.min`), and an epoch at 13 (``maxEpoch``):
    ///
    /// - an admission, its name at 64 bytes and platform at 32: **659 B**;
    /// - a removal: **418 B**;
    /// - a share, `everything` in scope: **504 B**; a stop is smaller (405 B).
    ///
    /// The record keeps the latest shares and stops of ``maxKeptPeople`` people, at most
    /// ``maxLatest`` each, and for the first ``maxPeopleWithDevices`` the share in force and at
    /// most ``maxChain`` statements read under it:
    /// 32 × 4 × 504 + 8 × (504 + 64 × 659) = 64,512 + 341,440 = **405,952 B** of 524,288.
    static let maxRecordBytes = SyncMembershipRecord.maxRecordBytes

    enum SignError: Error, Equatable {
        /// The signer is not an active device of the membership record.
        case notAMember
        /// The journal is not shared with the person now, or not under the share named.
        case notShared
        /// The journal is shared with ``maxSharedPeople`` people, or the person's epoch is at
        /// ``maxEpoch``.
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
        /// The highest epoch of their latest shares and stops.
        var epoch: Int64
        /// The share in force: the first by id of the shares of the highest epoch among shares.
        /// `nil` for a person stopped with whose devices the record does not keep.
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
        /// The ids of the statements whose signers count (rule 1).
        let counting: Set<String>
        /// The ids of the statements the record keeps.
        let kept: Set<String>
        /// The stopped people past the kept ones, with their highest stop epoch: what
        /// ``compacted(_:)`` turns into tombstones.
        let forgotten: [UUID: Int64]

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
        /// when not active; under the person it is active for when two people list it), every
        /// person it was ever shared with as a writer, and those it is shared with now as readers.
        func membership(over own: SyncMembershipRecord.Resolved) -> SyncMembership {
            var membership = own.membership
            let people = people.values.sorted { $0.person.uuidString < $1.person.uuidString }
            for person in people {
                membership.writers.insert(person.person)
                if let scope = person.scope {
                    membership.readers[person.person] = scope
                }
            }
            let listed = people.flatMap { $0.devices.values.sorted { $0.device < $1.device } }
            for device in listed.filter(\.active) + listed.filter({ !$0.active }) where membership.devices[device.device] == nil {
                membership.devices[device.device] = SyncMembership.Device(
                    person: device.person, signingKey: device.signingKey, agreementKey: device.agreementKey,
                    retired: !device.active,
                )
            }
            return membership
        }
    }

    let journal: UUID
    private(set) var statements: [String: SignedSyncMembershipStatement]
    /// For each stopped person the record no longer keeps, the highest epoch of their stops: a
    /// share of theirs at or below it never counts (rule 7). Owner devices exchange them with the
    /// record; a linked person's part never carries them.
    private(set) var tombstones: [UUID: Int64] = [:]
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
        lhs.journal == rhs.journal && lhs.statements == rhs.statements && lhs.tombstones == rhs.tombstones
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(journal)
        hasher.combine(statements)
        hasher.combine(tombstones)
    }

    var bytes: Int {
        statements.values.reduce(0) { $0 + $1.size }
    }

    /// What identifies the record's content: SHA-256 over its statement ids in order, then its
    /// tombstones, when it has any.
    var digest: Data {
        var lines = statements.keys.sorted()
        if !tombstones.isEmpty {
            lines.append("#")
            lines += tombstones.map { "\($0.key.uuidString)=\($0.value)" }.sorted()
        }
        return Data(SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)))
    }

    /// The people the record's statements are about.
    var persons: Set<UUID> {
        Set(decoded.values.compactMap(\.person))
    }

    /// The statements about `person`.
    func projection(for person: UUID) -> Self {
        projection(for: [person])
    }

    /// The statements about any of `people`, without the tombstones.
    func projection(for people: Set<UUID>) -> Self {
        var projection = Self(journal: journal)
        for (id, statement) in decoded where statement.person.map({ people.contains($0) }) == true {
            projection.statements[id] = statements[id]
            projection.decoded[id] = statement
            projection.signedWith[id] = signedWith[id]
        }
        return projection
    }

    /// What `person`'s devices are sent, as `resolved`, this record resolved, has it: while the
    /// journal is shared with them, the statements about everyone it is shared with, so their
    /// devices know the other readers' devices and take what those wrote, and the stops of
    /// everyone sharing with stopped, which a reader's device keeps (``stops()``) so an older part
    /// that still shares a stopped reader never brings them back there; once sharing with them
    /// stopped, the statements about them alone.
    func part(for person: UUID, in resolved: Resolved) -> Self {
        guard resolved.people[person]?.scope != nil else { return projection(for: person) }
        let stopped = Set(resolved.people.values.filter { $0.scope == nil }.map(\.person))
        return projection(for: Set(resolved.shared).union([person])).union(stops().projection(for: stopped))
    }

    /// The stops the record holds, without the tombstones.
    func stops() -> Self {
        var stops = Self(journal: journal)
        for (id, statement) in decoded where statement.kind == .stop {
            stops.statements[id] = statements[id]
            stops.decoded[id] = statement
            stops.signedWith[id] = signedWith[id]
        }
        return stops
    }

    /// This record with the tombstones of `records` added, the highest epoch for each person, so a
    /// reader's device keeps those its compaction left when it rebuilds from projections.
    func keepingTombstones(of records: Self...) -> Self {
        var kept = self
        for record in records where record.journal == journal {
            kept.tombstones.merge(record.tombstones, uniquingKeysWith: max)
        }
        kept.tombstones = Self.bounded(kept.tombstones)
        return kept
    }

    /// The statements of both records, uncompacted and without tombstones: a reader's own part
    /// beside the other readers' parts it was sent, resolved together.
    func union(_ other: Self) -> Self {
        var union = Self(journal: journal)
        for record in [self, other] where record.journal == journal {
            for (id, statement) in record.decoded where union.statements[id] == nil {
                union.statements[id] = record.statements[id]
                union.decoded[id] = statement
                union.signedWith[id] = record.signedWith[id]
            }
        }
        return union
    }

    /// The shares and stops `device` signed that the record keeps: what a removal of it names
    /// (``SyncMembershipRecord/remove(_:by:now:links:)``), so they still count once it is out.
    /// A kept record holds at most one latest per person and signer and one share in force per
    /// person with devices, so these are at most ``maxKeptPeople`` + ``maxPeopleWithDevices``.
    /// One whose epoch is more than ``maxEpochStep`` + 1 above the highest the other devices'
    /// shares and stops, or a tombstone, hold for its person is left out, so it never counts once
    /// the device is out: a removed thief never pushes a person to ``maxEpoch``.
    func heads(of device: SyncDeviceID) -> [String] {
        var others: [UUID: Int64] = [:]
        for statement in decoded.values where statement.signer != device && (statement.kind == .share || statement.kind == .stop) {
            if let person = statement.person, let epoch = statement.epoch {
                others[person] = max(others[person] ?? 0, epoch)
            }
        }
        return decoded.filter { _, statement in
            guard statement.signer == device, statement.kind == .share || statement.kind == .stop,
                  let person = statement.person, let epoch = statement.epoch
            else { return false }
            return epoch <= max(others[person] ?? 0, tombstones[person] ?? 0) + 1 + Self.maxEpochStep
        }.keys.sorted()
    }

    // MARK: Well-formed statements

    /// Whether `statement` has the shape a links statement of `journal` takes, whatever signed it:
    /// it sets only the fields its kind carries in the links record
    /// (``SignedSyncMembershipStatement/keepsLimits(_:context:)``), its `follows`, `under` and
    /// `prior` are statement ids (``isID(_:)``), and its name and platform are plain
    /// (``isPlain(_:)``). Each field then encodes in as many bytes as it holds, which is what
    /// bounds the record (``maxRecordBytes``).
    private static func isWellFormed(_ statement: SyncMembershipStatement, signed: SignedSyncMembershipStatement, journal: UUID) -> Bool {
        guard statement.journal == journal, statement.seen.isEmpty, statement.person != nil,
              !statement.signer.isAdmissionKey,
              signed.keepsLimits(statement, context: SignedSyncMembershipStatement.linksContext),
              [statement.follows, statement.under, statement.prior].allSatisfy({ $0.map(isID) ?? true }),
              [statement.name, statement.platform].allSatisfy({ $0.map(isPlain) ?? true })
        else { return false }
        let epoch = statement.epoch.map { 1 ... maxEpoch ~= $0 } ?? false
        switch statement.kind {
        case .share:
            return statement.device == statement.signer && epoch
                && statement.scope.flatMap(SyncShareScope.init(rawValue:)) != nil
        case .stop:
            return statement.device == statement.signer && epoch
        case .admit:
            guard let signingKey = statement.signingKey, signingKey.count == 32,
                  statement.agreementKey?.count == 32, statement.under != nil
            else { return false }
            return statement.device == .derived(from: signingKey)
        case .remove:
            return statement.under != nil
        case .found, .rekey, .present:
            return false
        }
    }

    /// Whether `text` takes the shape of a statement id, the form `follows`, `under` and `prior`
    /// name statements in: at most ``SyncMembershipRecord/maxSeenIDBytes`` bytes of the
    /// base64url alphabet, which JSON writes as they are.
    static func isID(_ text: String) -> Bool {
        text.utf8.count <= SyncMembershipRecord.maxSeenIDBytes && text.utf8.allSatisfy { byte in
            (0x30 ... 0x39).contains(byte) || (0x41 ... 0x5A).contains(byte) || (0x61 ... 0x7A).contains(byte)
                || byte == 0x2D || byte == 0x5F
        }
    }

    /// Whether `text` holds no control character, quote or backslash: the characters JSON
    /// escapes into more bytes than they take, which a linked device's name and platform never
    /// carry (``sanitized(_:_:)``).
    static func isPlain(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            scalar.properties.generalCategory != .control && scalar != "\"" && scalar != "\\"
        }
    }

    // MARK: Resolution

    /// The record as `own`, its journal's membership record resolved, makes it.
    func resolve(_ own: SyncMembershipRecord.Resolved) -> Resolved {
        let counting = counting(own)
        var byPerson: [UUID: [String]] = [:]
        for id in counting.sorted() {
            if let person = decoded[id]?.person {
                byPerson[person, default: []].append(id)
            }
        }
        var people: [UUID: Person] = [:]
        var latest: [UUID: [String]] = [:]
        var visited: [UUID: Set<String>] = [:]
        func take(_ person: UUID, ids: [String]) {
            let resolved = resolve(person, ids: ids, own: own)
            people[person] = resolved?.0
            latest[person] = resolved?.latest
            visited[person] = resolved?.visited
        }
        for (person, ids) in byPerson {
            take(person, ids: ids)
        }
        // Rule 6: the first people by share in force are shared with; for the rest only stops count.
        for person in Self.sharedFirst(people).dropFirst(Self.maxSharedPeople) {
            take(person.person, ids: byPerson[person.person, default: []].filter { decoded[$0]?.kind == .stop })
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
        // Rule 6: the people kept, those shared with, then those stopped most recently.
        let stopped = people.values.filter { $0.scope == nil }
            .sorted { ($0.since, $0.person.uuidString) > ($1.since, $1.person.uuidString) }
        var kept: Set<String> = []
        var forgotten: [UUID: Int64] = [:]
        for (rank, person) in (Self.sharedFirst(people) + stopped).enumerated() {
            guard rank < Self.maxKeptPeople else {
                people[person.person] = nil
                if person.scope == nil {
                    // A stop more than a step above every other signer's latest and the person's
                    // tombstone leaves a tombstone at that bound: a thief's stop at the epoch
                    // limit leaves the person shareable, and a stop above an earlier tombstone
                    // stays whole.
                    let others = (latest[person.person] ?? []).dropFirst().compactMap { decoded[$0]?.epoch }.max() ?? 0
                    let held = max(others, tombstones[person.person] ?? 0)
                    forgotten[person.person] = min(person.epoch, held + 1 + Self.maxEpochStep)
                }
                continue
            }
            kept.formUnion(latest[person.person] ?? [])
            if rank < Self.maxPeopleWithDevices {
                kept.formUnion(visited[person.person] ?? [])
                if let share = person.share {
                    kept.insert(share)
                }
            } else {
                people[person.person]?.devices = [:]
                people[person.person]?.admissions = 0
                people[person.person]?.share = nil
                people[person.person]?.steward = nil
                people[person.person]?.follows = nil
            }
        }
        return Resolved(journal: journal, people: people, counting: counting, kept: kept, forgotten: forgotten)
    }

    /// The people shared with now, their shares in force first by id.
    private static func sharedFirst(_ people: [UUID: Person]) -> [Person] {
        people.values.filter { $0.scope != nil }
            .sorted { ($0.share ?? "", $0.person.uuidString) < ($1.share ?? "", $1.person.uuidString) }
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
            // Named by every standing removal of it, and never through a `prior` chain, whose
            // links compaction may drop: what counts must not change as the record compacts.
            let endorsed = member.removalLinks.dropFirst().reduce(Set(member.removalLinks.first ?? [])) { $0.intersection($1) }
            counting.formUnion(ids.filter { id in
                endorsed.contains(id) && (decoded[id]?.kind == .share || decoded[id]?.kind == .stop)
            })
        }
        return counting
    }

    /// Rule 2: each signer's latest share or stop among `sharing`, then the first ``maxLatest``
    /// of those, highest epoch first, a stop before a share, then by id.
    private static func latest(of sharing: [(id: String, statement: SyncMembershipStatement)]) -> [String] {
        func precedes(_ lhs: (id: String, statement: SyncMembershipStatement), _ rhs: (id: String, statement: SyncMembershipStatement)) -> Bool {
            let left = (lhs.statement.epoch ?? 0, lhs.statement.kind == .stop ? 1 : 0)
            let right = (rhs.statement.epoch ?? 0, rhs.statement.kind == .stop ? 1 : 0)
            return left == right ? lhs.id < rhs.id : left > right
        }
        var bySigner: [SyncDeviceID: (id: String, statement: SyncMembershipStatement)] = [:]
        for entry in sharing where bySigner[entry.statement.signer].map({ precedes(entry, $0) }) ?? true {
            bySigner[entry.statement.signer] = entry
        }
        return bySigner.values.sorted(by: precedes).prefix(maxLatest).map(\.id)
    }

    /// Rules 2 to 4 for one person, from their counting statements `ids`: the person, their
    /// latest shares and stops, and the statements read under the share in force. `nil` for a
    /// person with no counting share or stop. A share at or below their tombstone counts for
    /// nothing (rule 7).
    private func resolve(
        _ person: UUID, ids: [String], own: SyncMembershipRecord.Resolved,
    ) -> (Person, latest: [String], visited: Set<String>)? {
        let tombstone = tombstones[person] ?? 0
        let sharing = ids.filter { id in
            guard let statement = decoded[id] else { return false }
            return statement.kind == .stop || (statement.kind == .share && (statement.epoch ?? 0) > tombstone)
        }
        let latest = Self.latest(of: sharing.compactMap { id in decoded[id].map { (id, $0) } })
        guard let first = latest.first.flatMap({ decoded[$0] }) else { return nil }
        let epoch = first.epoch ?? 0
        let top = latest.filter { decoded[$0]?.epoch == epoch }
        let stopped = first.kind == .stop
        let shares = sharing.filter { decoded[$0]?.kind == .share }
        let shareEpoch = shares.compactMap { decoded[$0]?.epoch }.max()
        let inForce = shares.filter { decoded[$0]?.epoch == shareEpoch }.min()
        var resolved = Person(person: person, scope: nil, since: 0, epoch: epoch)
        if stopped {
            resolved.since = top.filter { decoded[$0]?.kind == .stop }.compactMap { decoded[$0]?.at }.max() ?? 0
        } else {
            resolved.scope = top.compactMap { decoded[$0]?.scope.flatMap(SyncShareScope.init(rawValue:)) }
                .reduce(SyncShareScope.everything) { $0.narrowed(by: $1) }
            resolved.since = top.compactMap { decoded[$0]?.at }.min() ?? 0
        }
        guard let inForce, let share = decoded[inForce] else { return (resolved, latest, []) }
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
        return (resolved, latest, walk.visited)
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

    /// The record holding only what can still count in `own`, with a tombstone left for each
    /// stopped person it no longer keeps.
    func compacted(_ own: SyncMembershipRecord.Resolved) -> Self {
        let resolved = resolve(own)
        var compacted = Self(journal: journal)
        for id in resolved.kept {
            compacted.statements[id] = statements[id]
            compacted.decoded[id] = decoded[id]
            compacted.signedWith[id] = decoded[id].flatMap { own.members[$0.signer]?.signingKey }
        }
        compacted.tombstones = Self.bounded(tombstones.merging(resolved.forgotten, uniquingKeysWith: max))
        return compacted
    }

    /// `tombstones` within ``maxTombstones``: the highest epochs, then by person.
    private static func bounded(_ tombstones: [UUID: Int64]) -> [UUID: Int64] {
        guard tombstones.count > maxTombstones else { return tombstones }
        let kept = tombstones.sorted { ($0.value, $1.key.uuidString) > ($1.value, $0.key.uuidString) }.prefix(maxTombstones)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    /// Takes in `other`'s statements, those about `person` alone when it is given, and keeps what
    /// can still count in `own`. With `takingTombstones`, and no `person`, it takes `other`'s
    /// tombstones too: only from another of the owner's active devices, since nothing signs them.
    /// A tombstone more than ``maxEpochStep`` + 1 above the highest epoch held for its person, in
    /// a statement or a tombstone, is left out. Answers whether the record changed. A result past
    /// ``maxRecordBytes`` is refused whole; the caps keep a compacted record within it.
    @discardableResult
    mutating func merge(_ other: Self, own: SyncMembershipRecord.Resolved, person: UUID? = nil, takingTombstones: Bool = true) -> Bool {
        guard other.journal == journal else { return false }
        var union = self
        for (id, signed) in other.statements where union.statements[id] == nil {
            guard let statement = other.decoded[id], person.map({ statement.person == $0 }) ?? true else { continue }
            union.statements[id] = signed
            union.decoded[id] = statement
        }
        if takingTombstones, person == nil {
            var held = union.tombstones
            for statement in union.decoded.values {
                if let about = statement.person, let epoch = statement.epoch {
                    held[about] = max(held[about] ?? 0, epoch)
                }
            }
            for (about, epoch) in other.tombstones where epoch <= (held[about] ?? 0) + 1 + Self.maxEpochStep {
                union.tombstones[about] = max(union.tombstones[about] ?? 0, epoch)
            }
        }
        let compacted = union.compacted(own)
        guard compacted != self, compacted.bytes <= Self.maxRecordBytes else { return false }
        self = compacted
        return true
    }

    // MARK: Signing

    /// Share My Journal: shares the journal with `person` in `scope` on `identity`'s signature,
    /// following `follows`, the anchor of their own record their accept brought. With `nil` it
    /// keeps the anchor of the share in force only when the signer is already their steward: a pin
    /// another device set may be a thief's, so a share from any other device follows nothing until
    /// the person's accept of its invite signs one that does. The signer becomes their steward.
    /// Answers the share's id.
    @discardableResult
    mutating func share(
        with person: UUID, scope: SyncShareScope, follows: String? = nil, by identity: SyncIdentity,
        own: SyncMembershipRecord.Resolved, now: Int64,
    ) throws -> String {
        try checkSigner(identity, own: own)
        let resolved = resolve(own)
        let current = resolved.people[person]
        let epoch = max(current?.epoch ?? 0, tombstones[person] ?? 0)
        guard current?.scope != nil || resolved.shared.count < Self.maxSharedPeople, epoch < Self.maxEpoch else {
            throw SignError.full
        }
        return try sign(SyncMembershipStatement(
            kind: .share, journal: journal, device: identity.device, signer: identity.device, person: person,
            scope: scope.rawValue, follows: follows ?? (current?.steward == identity.device ? current?.follows : nil), epoch: epoch + 1,
            prior: head(of: identity.device, about: person), at: now, seen: [],
        ), with: identity, own: own)
    }

    /// Stop Sharing: nothing more is sealed to `person`'s devices. Always signed while the
    /// signer is active: it comes first among the person's latest, at ``maxEpoch`` too.
    mutating func stop(sharingWith person: UUID, by identity: SyncIdentity, own: SyncMembershipRecord.Resolved, now: Int64) throws {
        try checkSigner(identity, own: own)
        guard let current = resolve(own).people[person], current.scope != nil else { throw SignError.notShared }
        try sign(SyncMembershipStatement(
            kind: .stop, journal: journal, device: identity.device, signer: identity.device, person: person,
            epoch: current.epoch < Self.maxEpoch ? current.epoch + 1 : Self.maxEpoch,
            prior: head(of: identity.device, about: person), at: now, seen: [],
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

    @discardableResult
    private mutating func sign(_ statement: SyncMembershipStatement, with identity: SyncIdentity, own: SyncMembershipRecord.Resolved) throws -> String {
        let signed = try SignedSyncMembershipStatement.sign(statement, with: identity.signingKey, context: SignedSyncMembershipStatement.linksContext)
        guard Self.isWellFormed(statement, signed: signed, journal: journal) else { throw SignError.full }
        var copy = self
        copy.statements[signed.id] = signed
        copy.decoded[signed.id] = statement
        let compacted = copy.compacted(own)
        guard compacted.statements[signed.id] != nil else { throw SignError.full }
        self = compacted
        return signed.id
    }

    /// `text` with quotes and backslashes taken out, cleaned and cut to `bytes`
    /// (``SyncMembershipRecord/fitted(_:_:)``, which takes control characters out too): what a
    /// linked device's name and platform take in an admission, plain (``isPlain(_:)``), so its
    /// JSON is never longer than its bytes.
    static func sanitized(_ text: String, _ bytes: Int) -> String {
        let unquoted = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 != "\"" && $0 != "\\" }))
        return SyncMembershipRecord.fitted(unquoted, bytes)
    }
}

nonisolated extension SyncLinksRecord: Codable {
    private enum CodingKeys: String, CodingKey {
        case journal
        case statements
        case tombstones
    }

    /// Statements past ``maxRecordBytes`` all together are refused whole, before any is decoded.
    /// Tombstones travel as `{person: epoch}`; one whose epoch is outside 1 … ``maxEpoch`` is
    /// dropped, and past ``maxTombstones`` the highest are kept.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let statements = try container.decode([String: SignedSyncMembershipStatement].self, forKey: .statements)
        guard statements.values.reduce(0, { $0 + $1.size }) <= Self.maxRecordBytes else {
            throw DecodingError.dataCorruptedError(forKey: .statements, in: container, debugDescription: "Over the record limit")
        }
        try self.init(journal: container.decode(UUID.self, forKey: .journal), statements: statements)
        let stored = try container.decodeIfPresent([String: Int64].self, forKey: .tombstones) ?? [:]
        var tombstones: [UUID: Int64] = [:]
        for (person, epoch) in stored where 1 ... Self.maxEpoch ~= epoch {
            if let person = UUID(uuidString: person) {
                tombstones[person] = epoch
            }
        }
        self.tombstones = Self.bounded(tombstones)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(journal, forKey: .journal)
        try container.encode(statements, forKey: .statements)
        if !tombstones.isEmpty {
            try container.encode(
                Dictionary(uniqueKeysWithValues: tombstones.map { ($0.key.uuidString, $0.value) }), forKey: .tombstones,
            )
        }
    }
}
