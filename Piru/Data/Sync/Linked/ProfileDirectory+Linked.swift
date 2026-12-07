import Foundation

extension ProfileDirectory {
    /// The profiles of the people whose journals are shared with the owner: their mirrors, which
    /// the For chip offers beside the owner's own profiles. Only the owner's real journal has any.
    var linkedMirrors: [PiruProfile] {
        guard offersSync else { return [] }
        let sharers = SyncLinkedSharers.all
        return people.filter { sharers.contains($0.id) }.map(\.profile)
    }

    /// Whether `id` is a linked mirror.
    func isLinkedMirror(_ id: UUID) -> Bool {
        linkedMirrors.contains { $0.id == id }
    }
}
