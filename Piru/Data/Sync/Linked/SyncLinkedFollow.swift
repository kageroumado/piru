import Foundation

/// How a linked person's steward (``SyncLinksRecord``, rule 3) keeps their devices in the links
/// record in step with their own journal's membership record (relay protocol, "Linked people").
/// Their record is the authority on which devices are theirs, and the steward copies it: one
/// device signs each person's changes, so they form one chain and nothing races.
///
/// - The record followed is the one whose anchor the share in force names (`follows`). It changes
///   only with a new share: an accept the owner's device takes signs one.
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

    /// Takes `person`'s accept, which brought `record`, their own journal's: unless their share in
    /// force already follows its anchor, `identity` shares again in the scope they read (`scope`,
    /// the invite's, when the journal is not shared with them), following it, and so becomes their
    /// steward. Then follows `followed`, this device's copy of that record.
    static func accept(
        _ record: SyncMembershipRecord, from person: UUID, scope: SyncShareScope, links: inout SyncLinksRecord,
        own: SyncMembershipRecord.Resolved, followed: SyncMembershipRecord?, by identity: SyncIdentity, now: Int64,
    ) throws {
        let current = links.resolve(own).people[person]
        if current?.scope == nil || current?.follows != record.anchor {
            try links.share(
                with: person, scope: current?.scope ?? scope, follows: record.anchor, by: identity, own: own, now: now,
            )
        }
        follow(person, links: &links, own: own, followed: followed ?? record, by: identity, now: now)
    }

    /// Signs with `body` into a copy of `links`, kept when the signature went in.
    private static func sign(_ links: inout SyncLinksRecord, _ body: (inout SyncLinksRecord) throws -> Void) -> Bool {
        var copy = links
        guard (try? body(&copy)) != nil, copy != links else { return false }
        links = copy
        return true
    }
}
