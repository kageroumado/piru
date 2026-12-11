import Foundation

/// What travels between devices besides the engine's batches and catch-up steps: the journal's
/// membership and links records, the welcome the old device sends a new one, a link notice, the
/// pairings one owner device sends the others, a reader's leave, a device's departure, a pairing
/// key rotation and the acknowledgments of one. It shares the engine envelope's JSON shape, one
/// key naming the kind (`{"membership":…}`, `{"links":…}`, `{"welcome":…}`, `{"linked":…}`,
/// `{"pairings":…}`, `{"leave":…}`, `{"depart":…}`, `{"rotation":…}`, `{"acknowledged":…}` beside
/// `{"batch":…}` and `{"reconcile":…}`), so a build that reads only engine envelopes
/// refuses it as one it cannot read and acknowledges it.
///
/// None needs a signature of its own: every statement of a record is signed by a member, a
/// welcome by the old device under the join context, a notice under the linked context, and a
/// rotation under its own. The pairings, a leave, a departure and acknowledgments are taken only
/// from the sender the relay authenticated.
nonisolated enum SyncControlEnvelope: Codable, Sendable {
    case membership(SyncMembershipRecord)
    /// A journal's links record (``SyncLinksRecord``): whole among the owner's devices, the part
    /// about one person to that person's devices.
    case links(SyncLinksRecord)
    case welcome(SignedSyncJoinWelcome)
    /// A journal another person shares with the owner, told by one owner device to the others.
    case linked(SignedSyncLinkNotice)
    /// The pairings one owner device made, private keys included, sealed to the owner's other
    /// active devices alone (``SyncAdoptedPairings``).
    case pairings([SyncPairing])
    /// A reader stopped following the journal, sent to the sharer's devices.
    case leave(SyncLinkedLeave)
    /// A device is leaving its journal (Remove This Device), sent to the journal's other active devices.
    case depart(SyncDeviceDeparture)
    /// The owner's pairing key under one identity was rotated, sent by an owner device to the
    /// devices of the people linked with the owner.
    case rotation(SyncPairingRotation.Announcement)
    /// The people known to hold the owner's pairing keys, sent among the owner's active devices.
    case acknowledged([SyncPairingAcknowledgment])

    private static let prefixes = [
        #"{"membership":"#, #"{"welcome":"#, #"{"linked":"#, #"{"links":"#, #"{"pairings":"#, #"{"leave":"#,
        #"{"depart":"#, #"{"rotation":"#, #"{"acknowledged":"#,
    ].map { Data($0.utf8) }

    /// The control envelope `data` holds, or `nil` for an engine envelope. Only bytes that begin
    /// with a control key are decoded, so a batch is parsed once, by the engine.
    static func peek(_ data: Data) -> Self? {
        guard prefixes.contains(where: { data.starts(with: $0) }) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    /// Whether `data` begins as a control envelope, decoded or not.
    static func isControl(_ data: Data) -> Bool {
        prefixes.contains { data.starts(with: $0) }
    }

    /// Whether `data` begins as a membership record, decoded or not.
    static func isMembership(_ data: Data) -> Bool {
        data.starts(with: prefixes[0])
    }

    var encoded: Data {
        get throws {
            try JSONEncoder().encode(self)
        }
    }
}

/// A device's word that it is leaving its journal (Remove This Device). A removal is signed by another
/// member (``SyncMembershipRecord/resolve()`` counts none a device signs of itself), so the leaving
/// device asks: each active device that takes this signs the sender's removal, as Remove does.
/// The relay names the sending device, and only an active device of the journal is heard.
nonisolated struct SyncDeviceDeparture: Codable, Hashable, Sendable {
    /// The journal left.
    let journal: UUID
    /// `true` when the device leaves because it undid the merge that made this journal
    /// (``SyncMergeUndo``): the devices that hear it offer the same undo on their side.
    var undoesMerge: Bool?
}

/// How the journal's membership and links records travel with sync traffic. Each pass sends the
/// membership record to every other active device, the owner's and the linked people's, whenever
/// it holds a statement this device has not sent yet (an admission or removal signed here, or one
/// that arrived from another device), and merges every record that arrives. A device forwards what
/// is new to it, so every member converges on the same record, and a removed device's peers learn
/// of the removal and stop sealing to it. The device that signed a removal also sends the removed
/// device that record once, so it learns it is out. A device that admitted itself with the
/// journal's admission key is sent a welcome by each device that learns of it. The links record
/// goes whole to the owner's other active devices, and each linked person's part of it to that
/// person's devices, whenever it or the membership record changed since: the part about a person
/// sharing stopped with reaches the devices they had then, their last word from this journal.
nonisolated enum SyncMembershipGossip {
    /// Sends `journal`'s record to its other active members when it changed since the last send,
    /// to each device this one removed that has not been told yet, a welcome to each device that
    /// admitted itself with the admission key since, and the links record as it is owed. Each of
    /// the four goes ahead when another fails; the first failure is thrown once all four have run.
    static func share(
        journal: UUID, members: SyncMembershipStore, identity: SyncIdentity, transport: any SyncTransport,
    ) async throws {
        guard let record = try members.record(for: journal) else { return }
        var failure: (any Error)?
        do {
            try await tellRemoved(record, members: members, identity: identity, transport: transport)
        } catch {
            failure = error
        }
        do {
            try await welcome(record, members: members, identity: identity, transport: transport)
        } catch {
            failure = failure ?? error
        }
        do {
            try await shareRecord(record, members: members, identity: identity, transport: transport)
        } catch {
            failure = failure ?? error
        }
        do {
            try await shareLinks(record, members: members, identity: identity, transport: transport)
        } catch {
            failure = failure ?? error
        }
        if let failure {
            throw failure
        }
    }

    /// Sends the record to each of the owner's devices and those of the people the journal is
    /// shared with now, who check the links statements they are sent against it, that was not sent
    /// it as it stands: a device admitted since the last send gets it too.
    private static func shareRecord(
        _ record: SyncMembershipRecord, members: SyncMembershipStore, identity: SyncIdentity,
        transport: any SyncTransport,
    ) async throws {
        let resolved = try record.resolve()
        let digest = SyncMembershipStore.digest(record)
        let sent = members.recordSent(record.journal)
        let owed = members.links(for: record.journal).resolve(resolved).membership(over: resolved)
            .recipients(besides: identity.device).filter { sent[$0] != digest }
        guard !owed.isEmpty else { return }
        do {
            try await transport.send(SyncControlEnvelope.membership(record).encoded, to: owed)
        } catch let SyncRelayError.undelivered(full) {
            // The others are sent it again on a later pass; merging a record twice changes nothing.
            try members.recordSent(record, to: owed.filter { !full.contains($0) })
            return
        } catch let error as SyncRelayError where error == .mailboxFull {
            return
        }
        try members.recordSent(record, to: owed)
    }

    /// Sends each device this one removed the removal and the statements it saw, once: its only
    /// word that it is out, since nothing else is sealed to it again, and all it needs to verify
    /// it. Statements signed after the removal stay with the journal's members. A device whose
    /// mailbox is full is told on a later pass.
    private static func tellRemoved(
        _ record: SyncMembershipRecord, members: SyncMembershipStore, identity: SyncIdentity,
        transport: any SyncTransport,
    ) async throws {
        let owed = members.removalNotices(record.journal)
        guard !owed.isEmpty else { return }
        let resolved = try record.resolve()
        for device in owed.sorted() {
            if resolved.members[device]?.removed == true, device != identity.device,
               let notice = record.removalNotice(of: device, by: identity.device) {
                do {
                    try await transport.send(SyncControlEnvelope.membership(notice).encoded, to: [device])
                } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
                    continue
                }
            }
            try members.noticeSent(to: device, journal: record.journal)
        }
    }

    /// Sends the links record to the owner's other active devices, and each linked person's part
    /// of it (``SyncLinksRecord/part(for:in:)``) to their devices (those active, and for a person
    /// sharing stopped with, those they had then), whenever it or the membership record changed
    /// since. Only an active owner device sends it. A person stopped with who has no devices listed,
    /// since their steward was removed before an accept moved it, is sent the record and their part
    /// at the devices of the record their share in force follows (``stopRecipients(of:members:own:)``).
    private static func shareLinks(
        _ record: SyncMembershipRecord, members: SyncMembershipStore, identity: SyncIdentity,
        transport: any SyncTransport,
    ) async throws {
        let own = try record.resolve()
        guard own.members[identity.device]?.person == own.owner, own.isActive(identity.device) else { return }
        let links = members.links(for: record.journal)
        if members.linksNeedSending(links, record: record, to: nil) {
            let others = own.active.map(\.device).filter { $0 != identity.device }.sorted()
            if !others.isEmpty {
                do {
                    try await transport.send(SyncControlEnvelope.links(links).encoded, to: others)
                } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
                    return
                }
            }
            try members.linksSent(links, record: record, to: nil)
        }
        let resolved = links.resolve(own)
        for person in resolved.people.values.sorted(by: { $0.person.uuidString < $1.person.uuidString }) {
            let part = links.part(for: person.person, in: resolved)
            guard members.linksNeedSending(part, record: record, to: person.person) else { continue }
            let devices = person.devices.values.filter { person.scope == nil || $0.active }.map(\.device).sorted()
            do {
                if !devices.isEmpty {
                    try await transport.send(SyncControlEnvelope.links(part).encoded, to: devices)
                } else if person.scope == nil {
                    // A stop with nowhere to go yet stays owed until the record its share follows
                    // is here.
                    let recipients = stopRecipients(of: person, members: members, own: own)
                    guard let relay = transport as? SyncRelayTransport, !recipients.isEmpty else { continue }
                    try await relay.send(SyncControlEnvelope.membership(record).encoded, sealedFor: recipients)
                    try await relay.send(SyncControlEnvelope.links(part).encoded, sealedFor: recipients)
                }
            } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
                continue
            }
            try members.linksSent(part, record: record, to: person.person)
        }
    }

    /// Where a stop goes for `person` when no device of theirs is listed: the active devices of
    /// the record their share in force follows, held here, each whose id is its key's and none of
    /// the owner's. Those devices still know this journal's devices from the records they were
    /// last sent, so they open the envelopes, verify the stop against the record sent first, and
    /// end the link. A pin a removed thief set takes the stop to its own devices, which learn only
    /// that sharing stopped.
    static func stopRecipients(
        of person: SyncLinksRecord.Person, members: SyncMembershipStore, own: SyncMembershipRecord.Resolved,
    ) -> [SyncRelayTransport.Recipient] {
        guard person.scope == nil, let anchor = person.follows,
              let theirs = try? members.followedRecord(anchor: anchor)?.resolve()
        else { return [] }
        return theirs.active
            .filter { $0.device == .derived(from: $0.signingKey) && own.members[$0.device] == nil }
            .sorted { $0.device < $1.device }
            .map { SyncRelayTransport.Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey) }
    }

    /// Sends each device owed a welcome its welcome, once; one no longer active is owed nothing.
    private static func welcome(
        _ record: SyncMembershipRecord, members: SyncMembershipStore, identity: SyncIdentity,
        transport: any SyncTransport,
    ) async throws {
        let owed = members.welcomesOwed(record.journal)
        guard !owed.isEmpty else { return }
        let resolved = try record.resolve()
        for device in owed.sorted() {
            if resolved.isActive(device), resolved.isActive(identity.device), device != identity.device,
               let admission = SyncSameAccount.admission(of: device, in: record) {
                let welcome = try SyncJoinAdmission.welcome(device, admission: admission, record: record, identity: identity)
                do {
                    try await transport.send(SyncControlEnvelope.welcome(welcome).encoded, to: [device])
                } catch let error as SyncRelayError where error == .mailboxFull || error.isUndelivered {
                    continue
                }
            }
            try members.welcomeSent(to: device, journal: record.journal)
        }
    }

    /// Why this device is out of a journal, as Your Devices says it.
    struct Removal: Equatable {
        /// The name of the device that removed this one; empty when the record does not name it.
        let remover: String
        /// This device had itself removed the device that removed it: both are out.
        let mutual: Bool
    }

    /// How this device is out of `journal`, by the record kept here: a removal of it stands
    /// (arrived from the remover, or from any member, after the removal), its own admission
    /// fell in a fight (``SyncMembershipRecord/removal(of:)``), or the record admits it no more.
    /// A device's record holds its own admission from the moment it joins, so the last case is an
    /// admission that fell with its signer's and was dropped with that signer's statements.
    static func removal(
        of identity: SyncIdentity, journal: UUID, members: SyncMembershipStore,
    ) -> Removal? {
        guard let record = try? members.record(for: journal), let resolved = try? record.resolve() else { return nil }
        guard let out = record.removal(of: identity.device) else {
            return resolved.members[identity.device] == nil ? Removal(remover: "", mutual: false) : nil
        }
        return Removal(remover: out.remover.flatMap { resolved.members[$0]?.name } ?? "", mutual: out.mutual)
    }

    /// What taking a control envelope did.
    struct Taken: Equatable {
        /// The record kept here changed.
        var changed = false
        /// A welcome answered this device's own admission with the account's admission key.
        var answered = false
    }

    /// Takes in a control envelope that arrived. A record for `journal` is merged into the one kept
    /// here, and each device it newly makes active by an admission key's signature is owed a
    /// welcome. A welcome is taken only while this device waits on one for its own admission with
    /// the admission key (statement `awaiting`); a welcome after a code belongs to that join, which
    /// reads its own.
    static func take(
        _ control: SyncControlEnvelope?, journal: UUID, members: SyncMembershipStore, identity: SyncIdentity,
        awaiting: String? = nil,
    ) throws -> Taken {
        switch control {
        case let .membership(record) where record.journal == journal:
            let before = (try? members.record(for: journal)).flatMap { try? $0.resolve() }
            guard try members.merge(record, identity: identity) else { return Taken() }
            if let after = try members.record(for: journal).flatMap({ try? $0.resolve() }) {
                let newcomers = after.active.filter { member in
                    member.addedBy.isAdmissionKey && member.device != identity.device
                        && before?.isActive(member.device) != true
                }
                if !newcomers.isEmpty, after.isActive(identity.device) {
                    try members.oweWelcomes(to: Set(newcomers.map(\.device)), journal: journal)
                }
            }
            return Taken(changed: true)
        case let .welcome(welcome):
            guard let awaiting, let record = try members.record(for: journal),
                  let merged = try? welcome.openSameAccount(record: record, identity: identity, admission: awaiting)
            else { return Taken() }
            try members.save(merged)
            return Taken(changed: merged != record, answered: true)
        default:
            return Taken()
        }
    }

    /// Remove This Device on `identity`'s device: sends its departure to the journal's other active
    /// devices, marked when the device leaves to undo a merge. Answers whether there was anyone
    /// to tell.
    @discardableResult
    static func announceDeparture(
        journal: UUID, members: SyncMembershipStore, identity: SyncIdentity, transport: any SyncTransport,
        undoingMerge: Bool = false,
    ) async throws -> Bool {
        guard let resolved = try members.record(for: journal)?.resolve(), resolved.isActive(identity.device) else {
            return false
        }
        let others = resolved.active.filter { $0.device != identity.device }.sorted { $0.device < $1.device }
        guard !others.isEmpty else { return false }
        let departure = SyncDeviceDeparture(journal: journal, undoesMerge: undoingMerge ? true : nil)
        let envelope = try SyncControlEnvelope.depart(departure).encoded
        // Sealed to the record's keys where the transport can: one it syncs under may lack a
        // device merged since it was made.
        if let relay = transport as? SyncRelayTransport {
            try await relay.send(envelope, sealedFor: others.map {
                SyncRelayTransport.Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
            })
        } else {
            try await transport.send(envelope, to: others.map(\.device))
        }
        return true
    }

    /// Takes `sender`'s departure from `journal`: signs its removal on `identity`'s signature, with
    /// no last record owed to it, since its mailbox went with the reset. Heard only from another
    /// device active in the record held here. Answers whether the record changed, and hands
    /// `departed` the device as the record listed it before its removal was signed.
    static func takeDeparture(
        _ departure: SyncDeviceDeparture, from sender: SyncDeviceID, journal: UUID, members: SyncMembershipStore,
        identity: SyncIdentity, now: Int64, departed: ((SyncMembershipRecord.Member) -> Void)? = nil,
    ) throws -> Bool {
        guard departure.journal == journal, sender != identity.device,
              let resolved = try members.record(for: journal)?.resolve(),
              resolved.isActive(sender), resolved.isActive(identity.device)
        else { return false }
        try members.remove(sender, journal: journal, by: identity, now: now, owingNotice: false)
        if let member = resolved.active.first(where: { $0.device == sender }) {
            departed?(member)
        }
        return true
    }
}
