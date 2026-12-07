import Foundation

/// How an owner device keeps a linked person's devices in the owner's record in step with the
/// person's own record (relay protocol, "Linked people"). Only the owner's devices sign the
/// owner's record, so a linked person's devices enter and leave it by what their own journal
/// resolves, under the own-device rules: their record is the authority on which devices are
/// theirs, and an owner device copies it.
///
/// - Each admission names the anchor of the record it follows (`follows`), which the accept
///   answering the owner's invite carried through the pairing mailbox. The latest admissions'
///   anchors are the ones followed; a device admitted under another anchor goes once one of
///   theirs is active.
/// - A device their record holds as removed or under another person, or names only in admissions
///   that fell, goes; one it holds active comes in, or back in after a removal, up to
///   ``SyncMembershipRecord/maxLinkedDevices`` active and
///   ``SyncMembershipRecord/maxLinkedAdmissions`` admissions since the owner last shared with
///   them. A device their record has not heard of stays as it is.
/// - Admissions stop past ``admissionCeiling`` and removals past ``removalCeiling``, so Stop
///   Sharing always has room.
///
/// The statements are the owner device's own, checked against the record before signing, so an
/// owner device that already holds the intent signs nothing, and concurrent owner devices sign at
/// most one copy each.
nonisolated enum SyncLinkedFollow {
    /// The settled bytes past which no linked admission is signed: what is left holds removals,
    /// Stop Sharing and the owner's own devices.
    static let admissionCeiling = settledCapacity - 64 * 1024
    /// The settled bytes past which no linked removal is signed: what is left holds Stop Sharing.
    static let removalCeiling = settledCapacity - 8 * 1024

    private static let settledCapacity = SyncMembershipRecord.maxRecordBytes - SyncMembershipRecord.maxHeldBytes

    /// A record of the person's own journal as this device holds it, and its resolution.
    private struct View {
        let record: SyncMembershipRecord
        let resolved: SyncMembershipRecord.Resolved
    }

    /// Signs into `record`, on `identity`'s signature, what brings `person`'s devices there in
    /// step with `own`, the records of their own journal this device holds. `pins` names the
    /// anchors to follow, the ones the record's latest admissions of `person` follow when `nil`:
    /// an accept passes the anchor it carries. Answers whether the record changed.
    @discardableResult
    static func follow(
        _ person: UUID, in record: inout SyncMembershipRecord, own: [SyncMembershipRecord], pins: Set<String>? = nil,
        by identity: SyncIdentity, now: Int64,
    ) -> Bool {
        guard let resolved = try? record.resolve(), resolved.shares[person]?.scope != nil,
              let me = resolved.members[identity.device], !me.removed, me.person == resolved.owner
        else { return false }
        let pins = pins ?? record.follows(of: person)
        var views: [String: View] = [:]
        for followed in own where pins.contains(followed.anchor) && views[followed.anchor] == nil {
            views[followed.anchor] = (try? followed.resolve()).map { View(record: followed, resolved: $0) }
        }
        guard !views.isEmpty else { return false }
        var changed = false
        // What their record removed goes first, making room under the caps.
        for member in linked(person, in: resolved) where isDisowned(member, views: views) {
            changed = sign(&record, within: removalCeiling) { try $0.remove(member.device, by: identity, now: now) } || changed
        }
        changed = admit(person, into: &record, views: views, by: identity, now: now) || changed
        // A device admitted under an anchor no longer followed goes once one following the
        // current anchors is active, so a share answered from a fresh journal moves the person.
        guard let current = try? record.resolve(),
              linked(person, in: current).contains(where: { $0.follows.map(pins.contains) == true })
        else { return changed }
        for member in linked(person, in: current) where !(member.follows.map(pins.contains) ?? false) {
            changed = sign(&record, within: removalCeiling) { try $0.remove(member.device, by: identity, now: now) } || changed
        }
        return changed
    }

    /// Admits each device `views` hold active under their owner that is not active in `record`,
    /// earliest first, within the caps.
    private static func admit(
        _ person: UUID, into record: inout SyncMembershipRecord, views: [String: View],
        by identity: SyncIdentity, now: Int64,
    ) -> Bool {
        var candidates: [(device: SyncMembershipRecord.Member, anchor: String)] = []
        var named: Set<SyncDeviceID> = []
        for (anchor, view) in views.sorted(by: { $0.key < $1.key }) {
            for device in view.resolved.ownerDevices where named.insert(device.device).inserted {
                candidates.append((device, anchor))
            }
        }
        candidates.sort { ($0.device.addedAt, $0.device.device) < ($1.device.addedAt, $1.device.device) }
        var changed = false
        for (device, anchor) in candidates {
            guard let current = try? record.resolve() else { break }
            if current.members[device.device].map({ !$0.removed }) == true { continue }
            let active = linked(person, in: current).count { $0.follows.map(views.keys.contains) == true }
            guard active < SyncMembershipRecord.maxLinkedDevices,
                  record.linkedAdmissionsSinceShare(of: person) < SyncMembershipRecord.maxLinkedAdmissions
            else { break }
            changed = sign(&record, within: admissionCeiling) {
                try $0.admitLinked(device, person: person, follows: anchor, by: identity, now: now)
            } || changed
        }
        return changed
    }

    /// `person`'s active devices in `resolved`, by id.
    private static func linked(_ person: UUID, in resolved: SyncMembershipRecord.Resolved) -> [SyncMembershipRecord.Member] {
        resolved.members.values.filter { $0.person == person && !$0.removed }.sorted { $0.device < $1.device }
    }

    /// Whether the record `member`'s admission follows disowns it: holds it as removed, as another
    /// person's device than its owner's, or names it only in admissions that fell. A device that
    /// record has not heard of stays.
    private static func isDisowned(_ member: SyncMembershipRecord.Member, views: [String: View]) -> Bool {
        guard let view = member.follows.flatMap({ views[$0] }) else { return false }
        guard let own = view.resolved.members[member.device] else { return view.record.removal(of: member.device) != nil }
        return own.removed || own.person != view.resolved.owner
    }

    /// Signs with `body` into a copy of `record`, and keeps the copy when it changed and its
    /// settled statements stay within `ceiling`.
    private static func sign(
        _ record: inout SyncMembershipRecord, within ceiling: Int, _ body: (inout SyncMembershipRecord) throws -> Void,
    ) -> Bool {
        var copy = record
        guard (try? body(&copy)) != nil, copy != record, copy.settledBytes <= ceiling else { return false }
        record = copy
        return true
    }
}
