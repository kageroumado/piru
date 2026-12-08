import Foundation

/// How a linked person's steward (``SyncLinksRecord``, rule 3) keeps their devices in the links
/// record in step with their own journal's membership record (relay protocol, "Linked people").
/// Their record is the authority on which devices are theirs, and the steward copies it: one
/// device signs each person's changes, so they form one chain and nothing races.
///
/// - The record followed is the one whose anchor the share in force names (`follows`). It changes
///   only with a new share: an accept the owner's device takes signs one.
/// - An accept answers one share by its id, and is taken only while that share is in force, by
///   the device that sent its invite. It never shares with a person sharing stopped with.
/// - A removed steward's admissions count for nothing, and nobody follows for it: the pin it set
///   may be a thief's. Each owner device paired with the person invites them again under the
///   share in force; the first accept taken shares again following the anchor it brings, and
///   that device is steward from then on. Concurrent accepts on two devices sign two shares of
///   one epoch, and only the first by id is in force, so one chain counts.
/// - A device comes in when that record holds it active under its owner, its id is derived from
///   its signing key, and the record holds a verified statement it signed with that key: its
///   admission of another device, a removal, a rekey or its `present`. An id the owner's
///   membership record holds, or that is active under another person, stays out.
/// - A device the followed record does not hold so goes, first, making room under the caps:
///   ``SyncLinksRecord/maxDevices`` active and ``SyncLinksRecord/maxAdmissions`` admissions under
///   one share.
nonisolated enum SyncLinkedFollow {
    /// Signs into `links`, on `identity`'s signature, what brings `person`'s devices in step with
    /// `followed`, the copy of their own record this device holds. Signs nothing unless `identity`
    /// is the person's steward and `followed` is the record the share in force follows. Answers
    /// whether `links` changed.
    @discardableResult
    static func follow(
        _ person: UUID, links: inout SyncLinksRecord, own: SyncMembershipRecord.Resolved, followed: SyncMembershipRecord?,
        by identity: SyncIdentity, now: Int64,
    ) -> Bool {
        let resolved = links.resolve(own)
        guard let current = resolved.people[person], current.scope != nil, current.steward == identity.device,
              let followed, followed.anchor == current.follows, let theirs = try? followed.resolve()
        else { return false }
        let desired = Dictionary(theirs.ownerDevices.filter { device in
            device.device == .derived(from: device.signingKey) && theirs.provers.contains(device.device)
                && own.members[device.device] == nil
                && resolved.person(of: device.device).map { $0 == person } ?? true
        }.map { ($0.device, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for device in current.devices.values.filter(\.admitted).sorted(by: { $0.device < $1.device })
            where desired[device.device].map({ $0.agreementKey != device.agreementKey }) ?? true {
            changed = sign(&links) { try $0.remove(device.device, person: person, by: identity, own: own, now: now) } || changed
        }
        let candidates = desired.values.sorted { ($0.addedAt, $0.device) < ($1.addedAt, $1.device) }
        for device in candidates {
            guard let held = links.resolve(own).people[person] else { break }
            if held.devices[device.device]?.admitted == true { continue }
            guard held.activeDevices.count < SyncLinksRecord.maxDevices, held.admissions < SyncLinksRecord.maxAdmissions else { break }
            changed = sign(&links) { try $0.admit(device, person: person, by: identity, own: own, now: now) } || changed
        }
        return changed
    }

    /// Takes `person`'s accept of the invite sent under `share`, which brought `record`, their
    /// own journal's. Throws ``SyncLinksRecord/SignError/notShared`` unless `share` is the
    /// person's share in force and the journal is shared with them. Unless `identity` is already
    /// their steward following that record's anchor, it shares again in the scope they read,
    /// following it, and so becomes their steward. Then follows `followed`, this device's copy of
    /// that record.
    static func accept(
        _ record: SyncMembershipRecord, from person: UUID, answering share: String, links: inout SyncLinksRecord,
        own: SyncMembershipRecord.Resolved, followed: SyncMembershipRecord?, by identity: SyncIdentity, now: Int64,
    ) throws {
        guard let current = links.resolve(own).people[person], let scope = current.scope, current.share == share else {
            throw SyncLinksRecord.SignError.notShared
        }
        if current.steward != identity.device || current.follows != record.anchor {
            try links.share(with: person, scope: scope, follows: record.anchor, by: identity, own: own, now: now)
        }
        follow(person, links: &links, own: own, followed: followed ?? record, by: identity, now: now)
    }

    /// Takes `person`'s leave (``SyncLinkedLeave``), sent by `device`: when `device` is one of
    /// their active devices in `links` and the journal is shared with them, signs a stop for them
    /// on `identity`'s signature, as Stop Sharing does. Any active owner device signs it. Answers
    /// whether `links` changed.
    @discardableResult
    static func leave(
        _ person: UUID, from device: SyncDeviceID, links: inout SyncLinksRecord, own: SyncMembershipRecord.Resolved,
        by identity: SyncIdentity, now: Int64,
    ) -> Bool {
        let resolved = links.resolve(own)
        guard resolved.people[person]?.scope != nil, resolved.person(of: device) == person else { return false }
        return sign(&links) { try $0.stop(sharingWith: person, by: identity, own: own, now: now) }
    }

    /// Whether `person` is shared with under a share whose signer is no active device of `own`:
    /// then no one follows for them, and each owner device paired with them invites them again
    /// under that share.
    static func needsInvite(_ person: SyncLinksRecord.Person, own: SyncMembershipRecord.Resolved) -> Bool {
        person.scope != nil && person.share != nil && !(person.steward.map(own.isActive) ?? false)
    }

    /// Whether `invite`, sent to `person`, is still answerable: its share is their share in force
    /// and the journal is shared with them. One that is not is dropped, and an accept of it is
    /// refused.
    static func isInForce(_ invite: SyncPendingInvite, for person: UUID, in resolved: SyncLinksRecord.Resolved) -> Bool {
        resolved.people[person].map { $0.scope != nil && $0.share == invite.share } ?? false
    }

    /// What a device reading the link mailbox does with an accept from `person`.
    enum AcceptHandling: Equatable {
        /// It answers this device's invite, under the share in force: take it.
        case take
        /// It answers the share in force under an invite another owner device sent, which reads
        /// the same mailbox through the pairing it sent this one (``SyncAdoptedPairings``): leave
        /// it in the mailbox for that device.
        case leave
        /// It answers a share no longer in force: acknowledge it and take nothing.
        case drop
    }

    static func handling(
        _ accept: SyncPersonLink.Accept, from person: UUID, pending: SyncPendingInvite?, in resolved: SyncLinksRecord.Resolved,
    ) -> AcceptHandling {
        guard let current = resolved.people[person], current.scope != nil, current.share == accept.share else { return .drop }
        guard let pending, pending.id == accept.invite, pending.share == accept.share else { return .leave }
        return .take
    }

    /// Signs with `body` into a copy of `links`, kept when the signature went in.
    private static func sign(_ links: inout SyncLinksRecord, _ body: (inout SyncLinksRecord) throws -> Void) -> Bool {
        var copy = links
        guard (try? body(&copy)) != nil, copy != links else { return false }
        links = copy
        return true
    }
}
