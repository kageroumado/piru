import CryptoKit
import Foundation
import os
#if !os(Android)
    import CoreGraphics
    import ImageIO
    import Synchronization
#endif

/// The owner's profile card as a paired person sees it: the name the owner goes by, the avatar's
/// letters or emoji, and the profile photo's bytes, or none. It travels as a ``SyncPersonLink``
/// message through the mailbox of each pairing this device made, sealed with the pairing keys, so
/// it opens only from the person it claims to be from. Each owner device sends it again whenever
/// it differs from what that person was last sent (``SyncMembershipStore/cardsSent()``).
nonisolated struct SyncPersonCard: Codable, Hashable, Sendable {
    /// The name the owner shares under.
    let name: String
    let avatarKind: ProfileAvatar.Kind
    let avatarText: String
    /// The profile photo's file bytes as the owner's device saved them.
    let photo: Data?

    /// The largest photo a card carries or a device takes: a saved avatar is ~20 KB
    /// (``ProfilePhotoImporter/savedSide`` square, HEIC), and a card at this size still fits the
    /// relay's 256 KiB bucket after base64 twice over.
    static let maxPhotoBytes = 64 * 1024
    /// The longest side, in pixels, of a photo a device takes. A photo larger than
    /// ``ProfilePhotoImporter/savedSide`` up to this is re-encoded at the saved size.
    static let maxPhotoSide = 2048

    /// The letters or emoji, with no photo.
    var avatar: ProfileAvatar {
        ProfileAvatar(kind: avatarKind, text: avatarText)
    }

    /// What identifies this card as sent to the person paired as `key`: SHA-256 over the card's
    /// sorted-key JSON and the key, so pairing again under a new key sends it again.
    func digest(to key: Data) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var hash = SHA256()
        hash.update(data: (try? encoder.encode(self)) ?? Data())
        hash.update(data: key)
        return Data(hash.finalize())
    }

    /// Those of `peers` whose last card, by `sent`, is other than this one.
    func owed(to peers: [SyncPairedPeer], sent: [UUID: Data]) -> [SyncPairedPeer] {
        peers.filter { sent[$0.person] != digest(to: $0.key) }
    }

    // MARK: The received photo

    /// What a received card's photo comes to on this device.
    enum ReceivedPhoto: Equatable, Sendable {
        /// The card carries no photo: the person's photo is cleared.
        case absent
        /// The bytes failed a check: the person keeps the photo they have.
        case refused
        /// This device draws no photos (Android): the person keeps the photo they have.
        case ignored
        /// The bytes to save, and the file extension they are saved under.
        case file(Data, fileExtension: String)
    }

    /// `photo` checked as untrusted input: at most `maxBytes`, an image that decodes, at most
    /// `maxSide` pixels on its long side. One larger than ``ProfilePhotoImporter/savedSide``, or
    /// in a format other than HEIC, JPEG or PNG, is cropped square and re-encoded at the saved
    /// size, as the importer saves a picked photo.
    static func received(
        _ photo: Data?, maxBytes: Int = SyncPersonCard.maxPhotoBytes, maxSide: Int = SyncPersonCard.maxPhotoSide,
    ) async -> ReceivedPhoto {
        guard let photo else { return .absent }
        #if os(Android)
            return .ignored
        #else
            guard photo.count <= maxBytes, let source = CGImageSourceCreateWithData(photo as CFData, nil),
                  let longSide = longSide(of: source), longSide <= maxSide,
                  let image = ProfilePhotoImporter.thumbnail(of: photo, maxSide: ProfilePhotoImporter.savedSide)
            else { return .refused }
            let type = CGImageSourceGetType(source).map { $0 as String }
            if longSide <= ProfilePhotoImporter.savedSide, let fileExtension = type.flatMap({ Self.keptExtensions[$0] }) {
                return .file(photo, fileExtension: fileExtension)
            }
            guard let encoded = await square(image) else { return .refused }
            return .file(encoded.data, fileExtension: encoded.fileExtension)
        #endif
    }

    // MARK: The sent photo

    /// This card with a photo every device takes (``received(_:maxBytes:maxSide:)``): one over
    /// ``maxPhotoBytes`` or ``maxPhotoSide`` (a file a backup made elsewhere brought) is cropped
    /// square and re-encoded at ``ProfilePhotoImporter/savedSide``, as the importer saves a picked
    /// photo, and one that cannot be read goes as none. The re-encode is kept for the launch, so
    /// each pass sends the same bytes.
    func fitted() async -> SyncPersonCard {
        #if os(Android)
            return self
        #else
            guard let photo else { return self }
            if photo.count <= Self.maxPhotoBytes, let source = CGImageSourceCreateWithData(photo as CFData, nil),
               let longSide = Self.longSide(of: source), longSide <= Self.maxPhotoSide {
                return self
            }
            let key = Data(SHA256.hash(data: photo))
            var fitted = Self.fittedPhotos.withLock { $0[key] }
            if fitted == nil, let image = ProfilePhotoImporter.thumbnail(of: photo, maxSide: ProfilePhotoImporter.savedSide),
               let encoded = await Self.square(image), encoded.data.count <= Self.maxPhotoBytes {
                fitted = encoded.data
                Self.fittedPhotos.withLock { $0 = [key: encoded.data] }
            }
            return SyncPersonCard(name: name, avatarKind: avatarKind, avatarText: avatarText, photo: fitted)
        #endif
    }

    #if !os(Android)
        /// The image types a photo within the saved size is kept in as it came, by UTI.
        private static let keptExtensions = ["public.heic": "heic", "public.jpeg": "jpg", "public.png": "png"]

        /// The owner's photo re-encoded to fit (``fitted()``), by the SHA-256 of the file it came from.
        private static let fittedPhotos = Mutex<[Data: Data]>([:])

        /// The long side, in pixels, of the first image in `source`; `nil` when it holds none.
        private static func longSide(of source: CGImageSource) -> Int? {
            guard CGImageSourceGetCount(source) > 0,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0
            else { return nil }
            return max(width, height)
        }

        /// `image` cropped to its centered square and encoded at ``ProfilePhotoImporter/savedSide``.
        private static func square(_ image: CGImage) async -> (data: Data, fileExtension: String)? {
            let side = min(image.width, image.height)
            let crop = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
            return await ProfilePhotoImporter.encode(ProfilePhotoSource(image: image, face: nil), crop: crop)
        }
    #endif
}

/// The digest of the card last sent to each person this device paired with, kept beside the
/// membership records (`cards.sent`): a person whose digest differs, or who has none, is sent
/// the card on the next pass.
nonisolated extension SyncMembershipStore {
    private var cardsSentFile: URL {
        directory.appending(path: "cards.sent")
    }

    /// The digest of the card last sent to each person, by person id.
    func cardsSent() -> [UUID: Data] {
        (try? Data(contentsOf: cardsSentFile)).flatMap { try? JSONDecoder().decode([UUID: Data].self, from: $0) } ?? [:]
    }

    func setCardsSent(_ sent: [UUID: Data]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(sent).write(to: cardsSentFile, options: .atomic)
    }
}

extension SyncCoordinator {
    /// Sends the owner's card (``ProfileDirectory/ownerCard()``, its photo ``SyncPersonCard/fitted()``)
    /// to each person this device paired with whose last card differs, and forgets the digests of people no longer paired here, so
    /// pairing with them again sends it again. A send that fails is tried again on the next pass.
    func sendPersonCards(_ running: Running, relay: SyncRelayTransport) async {
        let prepared = await MainActor.run { () -> (card: SyncPersonCard, peers: [SyncPairedPeer])? in
            guard let pairings = SyncLinkedMirror.ownPairings(), let card = ProfileDirectory.shared.ownerCard() else { return nil }
            return (card, pairings.compactMap(\.peer))
        }
        guard let prepared else { return }
        let card = await prepared.card.fitted()
        let kept = running.members.cardsSent()
        let paired = Set(prepared.peers.map(\.person))
        var sent = kept.filter { paired.contains($0.key) }
        for peer in card.owed(to: prepared.peers, sent: sent) {
            do {
                guard let key = peer.publicKey, let mailbox = try peer.outboxMailbox() else { continue }
                let blob = try SyncPersonLink.seal(.card(card), from: peer.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [mailbox])
                sent[peer.person] = card.digest(to: peer.key)
            } catch {
                log.error("Card not sent: \(String(describing: error), privacy: .public)")
            }
        }
        guard sent != kept else { return }
        do {
            try running.members.setCardsSent(sent)
        } catch {
            log.error("Sent cards not recorded: \(String(describing: error), privacy: .public)")
        }
    }

    /// Takes `card` from `peer`'s mailbox into the person filed for them
    /// (``ProfileDirectory/take(_:photo:from:key:)``). Answers whether it is done with: every
    /// card but one for a person this device has not filed, which waits for the owner device
    /// that has them.
    func takeCard(_ card: SyncPersonCard, from peer: SyncPairedPeer) async -> Bool {
        let photo = await SyncPersonCard.received(card.photo)
        if photo == .refused {
            log.notice("A paired person's card photo was refused; their photo stays")
        }
        do {
            let outcome = try await MainActor.run {
                try ProfileDirectory.shared.take(card, photo: photo, from: peer.person, key: peer.key)
            }
            switch outcome {
            case .taken:
                log.notice("Took a paired person's card")
                return true
            case .unchanged:
                return true
            case .wrongKey:
                log.notice("A card from a key the person is not filed under was refused")
                return true
            case .notFiled:
                return false
            }
        } catch {
            log.error("Card not taken: \(String(describing: error), privacy: .public)")
            return false
        }
    }
}
