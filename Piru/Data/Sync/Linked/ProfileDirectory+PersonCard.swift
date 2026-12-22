import Foundation

/// Profile cards (``SyncPersonCard``): the owner's, which sync sends to the people this device
/// paired with, and a paired person's, taken into the person filed for them.
extension ProfileDirectory {
    /// What taking a paired person's card did.
    enum CardOutcome: Equatable, Sendable {
        /// The person shows the card's name, avatar or photo now.
        case taken
        /// The person showed it all already.
        case unchanged
        /// The card's key is other than the one the person is filed under: nothing changed.
        case wrongKey
        /// No person is filed under that id here.
        case notFiled
    }

    /// The owner's card: the owner's name and avatar, and the photo's bytes when it has one no
    /// larger than ``SyncPersonCard/maxPhotoBytes``. Android sends no photo. `nil` while the files
    /// cannot be read, or while the decoy journal shows.
    func ownerCard() -> SyncPersonCard? {
        let owner = owner
        guard !owner.isDecoy, protectedData.isAvailable else { return nil }
        #if os(Android)
            let photo: Data? = nil
        #else
            let photo = owner.avatar.photo.flatMap { ProfilePhotoStore.data(named: $0, in: containerURL) }
                .flatMap { $0.count <= SyncPersonCard.maxPhotoBytes ? $0 : nil }
        #endif
        return SyncPersonCard(name: owner.name, avatarKind: owner.avatar.kind, avatarText: owner.avatar.text, photo: photo)
    }

    /// Takes `card`, sealed by the pairing key `key`, into the person filed as `id`: the name they
    /// go by (a name the user gave them here stays, ``PiruPerson/take(theirName:)``, and so does
    /// their current name when the card's reads as another person's or as a profile's on this
    /// device), the avatar's letters or emoji as pairing cleans them (``PairingCode/cleanAvatar(_:name:)``), and `photo`,
    /// checked already (``SyncPersonCard/received(_:maxBytes:maxSide:)``), saved under a name of
    /// this device's choosing. The person keeps their color, and the file they showed before is
    /// swept.
    func take(_ card: SyncPersonCard, photo: SyncPersonCard.ReceivedPhoto, from id: UUID, key: Data) throws -> CardOutcome {
        guard let current = person(id: id) else { return .notFiled }
        guard current.publicKey == key else { return .wrongKey }
        var next = current
        let name = PairingCode.cleanName(card.name)
        if !name.isEmpty, !isPersonNameTaken(name, besides: id), !isLocalProfileName(name) {
            next.take(theirName: name)
        }
        let kept = current.profile.avatar.photo
        let photoName: String? = switch photo {
        case .absent:
            nil
        case .refused, .ignored:
            kept
        case let .file(data, fileExtension):
            if let kept, ProfilePhotoStore.data(named: kept, in: containerURL) == data {
                kept
            } else {
                try ProfilePhotoStore.write(data, fileExtension: fileExtension, in: containerURL)
            }
        }
        next.profile.avatar = PairingCode.cleanAvatar(card.avatar, name: next.theirName).withPhoto(photoName)
        guard next != current else { return .unchanged }
        try replacePerson(next)
        return .taken
    }

    /// Asks sync for a pass when the owner's name or avatar changed, which sends the owner's card
    /// to the people paired with. Only the app's own directory asks.
    func ownerCardChanged(from previous: PiruProfile, to profile: PiruProfile) {
        guard self === ProfileDirectory.shared, profile.isOwner, !profile.isDecoy,
              previous.name != profile.name || previous.avatar != profile.avatar
        else { return }
        Task(name: "Send the owner's card") { await SyncCoordinator.shared.pass() }
    }
}
