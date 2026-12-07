import Foundation

/// Whose device signed a statement, for ``SyncMembershipRecord/withoutLinkedOverreach(_:)``:
/// the local resolution's member when it knows the signer under the statement's key, and
/// otherwise the incoming record's admissions naming that key. A device an owner device admitted
/// belongs to the person the admission names; a device a linked device admitted belongs to that
/// device's person, whatever its admission names. An owner device's or a key's admission under
/// the owner wins over any other.
nonisolated struct SyncLinkedPlacer {
    /// What a linked signer's statements count against.
    enum Budget: Hashable {
        /// A linked device an owner device admitted: its own.
        case device(SyncDeviceID)
        /// Every device a linked device admitted for one person: one shared.
        case admittedByLinked(UUID)
    }

    enum Place: Equatable {
        case owner
        case linked(UUID, Budget)
        case unknown
    }

    private struct Signer: Hashable {
        let device: SyncDeviceID
        let key: Data?
    }

    let resolved: SyncMembershipRecord.Resolved
    /// The incoming admissions by id.
    let admissions: [String: SyncMembershipStatement]
    /// The key each incoming statement verified with.
    let signedWith: [String: Data]
    private var byDevice: [SyncDeviceID: [String]] = [:]
    private var placed: [Signer: Place] = [:]

    init(
        resolved: SyncMembershipRecord.Resolved, admissions: [String: SyncMembershipStatement],
        signedWith: [String: Data],
    ) {
        self.resolved = resolved
        self.admissions = admissions
        self.signedWith = signedWith
        for (id, statement) in admissions {
            byDevice[statement.device, default: []].append(id)
        }
    }

    /// Where `device`, signing with `key`, belongs: `unknown` when neither the resolution nor an
    /// admission chain places it, which ``SyncMembershipRecord/withoutLinkedOverreach(_:)``
    /// drops.
    mutating func place(_ device: SyncDeviceID, key: Data?) -> Place {
        place(device, key: key, visiting: [])
    }

    private mutating func place(_ device: SyncDeviceID, key: Data?, visiting: Set<Signer>) -> Place {
        if device.isAdmissionKey { return .owner }
        let signer = Signer(device: device, key: key)
        if let known = placed[signer] { return known }
        guard !visiting.contains(signer) else { return .unknown }
        let result: Place
        if let member = resolved.members[device], key == nil || member.signingKey == key {
            result = local(member)
        } else {
            var found: [Place] = []
            for id in (byDevice[device] ?? []).sorted() {
                guard let admission = admissions[id], let person = admission.person,
                      key == nil || admission.signingKey == key
                else { continue }
                switch place(admission.signer, key: signedWith[id], visiting: visiting.union([signer])) {
                case .owner:
                    found.append(person == resolved.owner ? .owner : .linked(person, .device(device)))
                case let .linked(admitterPerson, _):
                    found.append(.linked(admitterPerson, .admittedByLinked(admitterPerson)))
                case .unknown:
                    break
                }
            }
            result = found.contains(.owner) ? .owner : found.first ?? resolved.members[device].map(local) ?? .unknown
        }
        // Only a whole walk is kept: one cut short by a cycle depends on where it started.
        if visiting.isEmpty {
            placed[signer] = result
        }
        return result
    }

    private func local(_ member: SyncMembershipRecord.Member) -> Place {
        if member.person == resolved.owner { return .owner }
        if let admitter = resolved.members[member.addedBy], admitter.person != resolved.owner {
            return .linked(member.person, .admittedByLinked(member.person))
        }
        return .linked(member.person, .device(member.device))
    }
}
