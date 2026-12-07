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
/// - A device their record does not hold active under its owner goes: one it removed, one under
///   another person, and one it does not hold at all, such as a device whose admission fell and
///   was dropped. One it holds active comes in, or back in after a removal, up to
///   ``SyncMembershipRecord/maxLinkedDevices`` active and
///   ``SyncMembershipRecord/maxLinkedAdmissions`` admissions since the owner last shared with
///   them. A device an owner removed by hand stays out until the owner shares with them again.
/// - Each admission and removal names the copy it was decided from (`basis`): how many
///   statements each of the person's active devices and admission keys had signed there. A copy
///   covers it when it holds at least as many of each signer's, or the signer is not active
///   there. A statement a copy lacks then counts for nothing in it: whatever an active signer
///   admitted is in its own chain, and a device the copy has not heard of was admitted by one. A device absent from a copy goes only when the copy
///   covers its admission's basis, and one a follower removed comes back only from a copy
///   covering that removal's. So a copy older than another owner device's neither removes what
///   that one admitted nor admits again what that one removed; it waits until the owner devices,
///   which send each other the records they follow, bring it up to date.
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
            if let resolved = try? followed.resolve() {
                views[followed.anchor] = View(resolved: resolved, counts: followed.signedCounts(resolved))
            }
        }
        guard !views.isEmpty else { return false }
        var changed = false
        // What their record removed goes first, making room under the caps.
        for member in linked(person, in: resolved) {
            guard let anchor = member.follows, let view = views[anchor], isDisowned(member, in: view) else { continue }
            let basis = view.basis.count <= SyncMembershipRecord.maxBasisHeads ? view.basis : nil
            changed = sign(&record, within: removalCeiling) {
                try $0.remove(member.device, by: identity, now: now, follows: anchor, basis: basis)
            } || changed
        }
        changed = admit(person, into: &record, views: views, by: identity, now: now) || changed
        // A device admitted under an anchor no longer followed goes once one following the
        // current anchors is active, so a share answered from a fresh journal moves the person.
        guard let current = try? record.resolve(),
              linked(person, in: current).contains(where: { $0.follows.map(pins.contains) == true })
        else { return changed }
        for member in linked(person, in: current) where !(member.follows.map(pins.contains) ?? false) {
            changed = sign(&record, within: removalCeiling) {
                try $0.remove(member.device, by: identity, now: now, follows: member.follows ?? "")
            } || changed
        }
        return changed
    }

    /// Admits each device `views` hold active under their owner that is not active in `record`,
    /// earliest first, within the caps: one an owner removed by hand since the last share stays
    /// out, and one a follower removed comes back only from a copy covering that removal's basis.
    /// A copy whose basis is longer than ``SyncMembershipRecord/maxBasisHeads`` admits nothing.
    private static func admit(
        _ person: UUID, into record: inout SyncMembershipRecord, views: [String: View], by identity: SyncIdentity,
        now: Int64,
    ) -> Bool {
        var candidates: [(device: SyncMembershipRecord.Member, anchor: String)] = []
        var named: Set<SyncDeviceID> = []
        for (anchor, view) in views.sorted(by: { $0.key < $1.key }) where view.basis.count <= SyncMembershipRecord.maxBasisHeads {
            for device in view.resolved.ownerDevices where named.insert(device.device).inserted {
                candidates.append((device, anchor))
            }
        }
        candidates.sort { ($0.device.addedAt, $0.device.device) < ($1.device.addedAt, $1.device.device) }
        var changed = false
        for (device, anchor) in candidates {
            guard let current = try? record.resolve(), let view = views[anchor] else { break }
            if let held = current.members[device.device] {
                guard held.removed, !record.isRemovedByOwner(device.device, person: person) else { continue }
                if held.removalFollows == anchor, !view.covers(held.removalBasis) { continue }
            }
            let active = linked(person, in: current).count { $0.follows.map(views.keys.contains) == true }
            guard active < SyncMembershipRecord.maxLinkedDevices,
                  record.linkedAdmissionsSinceShare(of: person) < SyncMembershipRecord.maxLinkedAdmissions
            else { break }
            changed = sign(&record, within: admissionCeiling) {
                try $0.admitLinked(device, person: person, follows: anchor, basis: view.basis, by: identity, now: now)
            } || changed
        }
        return changed
    }

    /// A copy of a followed record as resolved, with how many statements each signer has there.
    private struct View {
        let resolved: SyncMembershipRecord.Resolved
        let counts: [String: Int]

        /// What a statement decided from this copy names in `basis`: the counts of its active
        /// signers.
        var basis: [String: Int] {
            counts.filter { signs($0.key) }
        }

        /// Whether `id` names an active device of the copy's owner or a current admission key.
        func signs(_ id: String) -> Bool {
            guard let device = UUID(uuidString: id).map(SyncDeviceID.init) else { return false }
            return resolved.isActive(device) && resolved.members[device]?.person == resolved.owner
                || resolved.admissionKeys[device] != nil
        }

        /// Whether this copy is at least as new as the one `basis` names: it holds as many
        /// statements of each signer there, or the signer is not active here.
        func covers(_ basis: [String: Int]?) -> Bool {
            (basis ?? [:]).allSatisfy { signer, count in (counts[signer] ?? 0) >= count || !signs(signer) }
        }
    }

    /// `person`'s active devices in `resolved`, by id.
    private static func linked(_ person: UUID, in resolved: SyncMembershipRecord.Resolved) -> [SyncMembershipRecord.Member] {
        resolved.members.values.filter { $0.person == person && !$0.removed }.sorted { $0.device < $1.device }
    }

    /// Whether `view`, the copy of the record `member`'s admission follows, does not hold `member`
    /// as an active device of its owner: it removed it, holds it under another person, or holds
    /// no admission of it while covering the basis that admission was decided from.
    private static func isDisowned(_ member: SyncMembershipRecord.Member, in view: View) -> Bool {
        guard let held = view.resolved.members[member.device] else { return view.covers(member.basis) }
        return held.removed || held.person != view.resolved.owner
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
