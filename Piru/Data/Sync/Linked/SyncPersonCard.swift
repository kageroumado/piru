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
/// it differs from what that person was last sent (``SyncMembershipStore/cardsSent()``), and
/// while the person's own cards say they do not hold it (``SyncCardExchange``).
nonisolated struct SyncPersonCard: Codable, Hashable, Sendable {
    /// The name the owner shares under.
    let name: String
    let avatarKind: ProfileAvatar.Kind
    let avatarText: String
    /// The profile photo's file bytes as the owner's device saved them.
    let photo: Data?
    /// The ``content`` of the recipient's card the sender holds: empty when it holds none yet.
    /// `nil` in a hello, and from a build that does not say, whose cards count as held once the
    /// relay takes them. A build that does not know the field ignores it.
    var heard: Data?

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

    /// What a card says of its sender, without ``heard``: SHA-256 over its sorted-key JSON. What a
    /// recipient names in ``heard`` when it took this card.
    var content: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var plain = self
        plain.heard = nil
        return Data(SHA256.hash(data: (try? encoder.encode(plain)) ?? Data()))
    }

    /// This card naming `heard` as the recipient's card the sender holds.
    func hearing(_ heard: Data) -> SyncPersonCard {
        var card = self
        card.heard = heard
        return card
    }

    /// A card owed to one person, as it goes to them.
    struct Owed {
        let peer: SyncPairedPeer
        /// This card, naming what the sender holds of theirs (``heard``).
        let card: SyncPersonCard
        /// The same card was sent them already, and their cards say they do not hold it.
        let again: Bool
    }

    /// The card owed to each of `peers`: to those whose last card, by `sent`, is other than this
    /// one as it goes to them, and again to those whose cards say they do not hold it
    /// (``SyncCardExchange/isOwedAgain(_:now:)``).
    func owed(to peers: [SyncPairedPeer], sent: [UUID: Data], exchanges: [UUID: SyncCardExchange] = [:], now: Int64 = 0) -> [Owed] {
        let content = content
        return peers.compactMap { peer in
            let exchange = exchanges[peer.person] ?? SyncCardExchange()
            let card = hearing(exchange.took ?? Data())
            if sent[peer.person] != card.digest(to: peer.key) {
                return Owed(peer: peer, card: card, again: false)
            }
            return exchange.isOwedAgain(content, now: now) ? Owed(peer: peer, card: card, again: true) : nil
        }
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
    /// photo, and one that cannot be read goes as none. The re-encode is kept on disk under the
    /// hash of the file it came from, so every pass and every launch sends the same bytes: an
    /// encoder that answered differently would change the card and send it to everyone again.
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
            let file = Self.fittedFolder.appending(path: key.map { String(format: "%02x", $0) }.joined())
            var fitted = Self.fittedPhotos.withLock { $0[key] } ?? (try? Data(contentsOf: file))
            if fitted == nil, let image = ProfilePhotoImporter.thumbnail(of: photo, maxSide: ProfilePhotoImporter.savedSide),
               let encoded = await Self.square(image), encoded.data.count <= Self.maxPhotoBytes {
                fitted = encoded.data
                // One owner photo at a time: a new one replaces the folder's last.
                try? FileManager.default.removeItem(at: Self.fittedFolder)
                try? FileManager.default.createDirectory(at: Self.fittedFolder, withIntermediateDirectories: true)
                try? encoded.data.write(to: file, options: .atomic)
            }
            if let fitted {
                Self.fittedPhotos.withLock { $0 = [key: fitted] }
            }
            return SyncPersonCard(name: name, avatarKind: avatarKind, avatarText: avatarText, photo: fitted)
        #endif
    }

    #if !os(Android)
        /// The image types a photo within the saved size is kept in as it came, by UTI.
        private static let keptExtensions = ["public.heic": "heic", "public.jpeg": "jpg", "public.png": "png"]

        /// The owner's photo re-encoded to fit (``fitted()``), by the SHA-256 of the file it came from.
        private static let fittedPhotos = Mutex<[Data: Data]>([:])

        /// Where ``fitted()`` keeps the re-encode between launches.
        private static var fittedFolder: URL {
            URL.cachesDirectory.appending(path: "Fitted Card Photo", directoryHint: .isDirectory)
        }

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

/// What this device and one paired person know of each other's cards: the person's card it took,
/// what their cards say they hold of the owner's, and the owner's card sent them. A card the
/// relay took and they never did (dropped unread, or failed to open or save) is sent again: at
/// once when a card of theirs arrives after it still holding another, else a day later before the
/// relay drops the first, ``maxSends`` times in all. A person whose cards never say
/// (``SyncPersonCard/heard``) is sent each card once.
nonisolated struct SyncCardExchange: Codable, Equatable, Sendable {
    /// How long a card they have not said they hold waits before it is sent again.
    static let resendMillis: Int64 = 20 * 3600 * 1000
    /// How many times one card is sent them in all.
    static let maxSends = 3

    /// The ``SyncPersonCard/content`` of their card this device took, photo and all.
    var took: Data?
    /// Whether a card of theirs said what it holds of the owner's.
    var says = false
    /// The content of the owner's card their last card said they hold; `nil` for none.
    var held: Data?
    /// When their last card arrived, in milliseconds.
    var heardAt: Int64?
    /// When the owner's card was last sent them, and how many times as it is.
    var sentAt: Int64?
    var sends = 0

    /// Whether the owner's card, of `content`, sent them already, is sent again at `now`.
    func isOwedAgain(_ content: Data, now: Int64) -> Bool {
        guard says, held != content, sends < Self.maxSends, let sentAt else { return false }
        return now - sentAt >= Self.resendMillis || heardAt.map { $0 > sentAt } == true
    }

    /// The owner's card was sent them at `now`: `again` when it was sent as it is before.
    mutating func sent(at now: Int64, again: Bool) {
        sentAt = now
        sends = again ? sends + 1 : 1
    }

    /// Their `card` arrived at `now`; `taken` when this device holds all of it, photo included.
    /// A card that holds none of the owner's leaves ``held`` as it was: it comes from a device of
    /// theirs that another of their devices read the owner's cards before. Answers whether what
    /// the owner's card to them names (``took``) changed.
    mutating func heard(_ card: SyncPersonCard, taken: Bool, at now: Int64) -> Bool {
        heardAt = now
        if let heard = card.heard {
            says = true
            if !heard.isEmpty {
                held = heard
            }
        }
        guard taken else { return false }
        let content = card.content
        defer { took = content }
        return took != content
    }
}

/// The digest of the card last sent to each person this device paired with, kept beside the
/// membership records (`cards.sent`): a person whose digest differs, or who has none, is sent
/// the card on the next pass. Beside it, `cards.exchanges` keeps each person's
/// ``SyncCardExchange``.
nonisolated extension SyncMembershipStore {
    private var cardExchangesFile: URL {
        directory.appending(path: "cards.exchanges")
    }

    /// What this device knows of each person's cards and of the owner's sent them, by person id.
    func cardExchanges() -> [UUID: SyncCardExchange] {
        (try? Data(contentsOf: cardExchangesFile)).flatMap { try? JSONDecoder().decode([UUID: SyncCardExchange].self, from: $0) } ?? [:]
    }

    func setCardExchanges(_ exchanges: [UUID: SyncCardExchange]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(exchanges).write(to: cardExchangesFile, options: .atomic)
    }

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
    /// to each person this device paired with whose last card differs, or whose cards say they do
    /// not hold it (``SyncCardExchange``), each naming the card of theirs this device holds, and
    /// forgets what it kept of people no longer paired here, so pairing with them again sends it
    /// again. A send that fails is tried again on the next pass.
    func sendPersonCards(_ running: Running, relay: SyncRelayTransport) async {
        let prepared = await MainActor.run { () -> (card: SyncPersonCard, peers: [SyncPairedPeer])? in
            guard let pairings = SyncLinkedMirror.ownPairings(), let card = ProfileDirectory.shared.ownerCard() else { return nil }
            return (card, pairings.compactMap(\.peer))
        }
        guard let prepared else { return }
        let card = await prepared.card.fitted()
        let kept = running.members.cardsSent()
        let keptExchanges = running.members.cardExchanges()
        let paired = Set(prepared.peers.map(\.person))
        var sent = kept.filter { paired.contains($0.key) }
        var exchanges = keptExchanges.filter { paired.contains($0.key) }
        let now = Self.now
        for owed in card.owed(to: prepared.peers, sent: sent, exchanges: exchanges, now: now) {
            let peer = owed.peer
            do {
                guard let key = peer.publicKey, let mailbox = try peer.outboxMailbox() else { continue }
                let blob = try SyncPersonLink.seal(.card(owed.card), from: peer.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [mailbox])
                sent[peer.person] = owed.card.digest(to: peer.key)
                exchanges[peer.person, default: SyncCardExchange()].sent(at: now, again: owed.again)
            } catch {
                log.error("Card not sent: \(String(describing: error), privacy: .public)")
            }
        }
        do {
            if sent != kept {
                try running.members.setCardsSent(sent)
            }
            if exchanges != keptExchanges {
                try running.members.setCardExchanges(exchanges)
            }
        } catch {
            log.error("Sent cards not recorded: \(String(describing: error), privacy: .public)")
        }
    }

    /// Takes `card` from `peer`'s mailbox into the person filed for them
    /// (``ProfileDirectory/take(_:photo:from:key:)``), and notes in their ``SyncCardExchange``
    /// what it says they hold of the owner's and, when all of it was taken, that this device
    /// holds it, which the owner's next card to them says. Answers whether it is done with: every
    /// card but one for a person this device has not filed, which waits for the owner device
    /// that has them.
    func takeCard(_ card: SyncPersonCard, from peer: SyncPairedPeer, members: SyncMembershipStore) async -> Bool {
        let photo = await SyncPersonCard.received(card.photo)
        if photo == .refused {
            log.notice("A paired person's card photo was refused; their photo stays")
        }
        do {
            let outcome = try await MainActor.run {
                try ProfileDirectory.shared.take(card, photo: photo, from: peer.person, key: peer.key)
            }
            switch outcome {
            case .taken, .unchanged:
                if outcome == .taken {
                    log.notice("Took a paired person's card")
                }
                heard(card, from: peer.person, taken: photo != .refused, members: members)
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

    /// Notes that `person`'s `card` arrived (``SyncCardExchange/heard(_:taken:at:)``); a pass
    /// follows when the owner's card to them names another card of theirs. One owed again goes
    /// with the next pass.
    private func heard(_ card: SyncPersonCard, from person: UUID, taken: Bool, members: SyncMembershipStore) {
        var exchanges = members.cardExchanges()
        var exchange = exchanges[person] ?? SyncCardExchange()
        let now = Self.now
        let changed = exchange.heard(card, taken: taken, at: now)
        exchanges[person] = exchange
        do {
            try members.setCardExchanges(exchanges)
        } catch {
            log.error("Card exchange not recorded: \(String(describing: error), privacy: .public)")
            return
        }
        if changed {
            passes.again = true
        }
    }
}
