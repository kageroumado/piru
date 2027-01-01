import CryptoKit
import Foundation
import os
import SwiftData
import Synchronization

/// Why a public link was not created or changed.
nonisolated enum PublicShareFailure: Error, Equatable, Sendable {
    /// The session is not one this device may publish: the journal on screen is someone
    /// else's, or the session is theirs.
    case notOffered
    /// No share server to ask: a relay of the user's own with no share server named
    /// (``PublicShareHost/Resolution/unnamed``), or a relay whose address this device does not
    /// know (``PublicShareHost/Resolution/unknown``).
    case noServer(PublicShareHost.Resolution)
    /// The session holds no dose the chosen options publish.
    case nothingToPublish
    case tooLarge(PublicShareTooLarge)
    /// Another request for this link is still in flight.
    case busy
    /// The server no longer holds the link. Its row is gone from the journal.
    case linkGone
    case server(PublicShareError)
    /// The journal could not be saved.
    case storage
}

/// How far past a link's size a session is, and what would bring it under.
nonisolated struct PublicShareTooLarge: Equatable, Sendable {
    /// What the owner can leave out.
    nonisolated enum Option: String, CaseIterable, Sendable {
        case notes
        case backgroundMeds
        case heartRate
    }

    nonisolated struct Saving: Equatable, Sendable {
        let option: Option
        /// Compressed bytes the session loses with the option off.
        let bytes: Int
        /// Whether the session fits with this one option off.
        let fits: Bool
    }

    /// Compressed bytes past what the largest link holds.
    let bytesOver: Int
    /// The options that are on, by how much each saves, largest first.
    let savings: [Saving]
}

/// What a session would publish under some options, for the screen where they are chosen.
nonisolated struct PublicSharePreview: Equatable, Sendable {
    /// Every substance name the link would show, in the order a reader meets them.
    let names: [String]
    let doseCount: Int
    /// The session notes the link would show.
    let noteCount: Int
    let isLive: Bool
    /// `nil` when the session fits a link.
    let tooLarge: PublicShareTooLarge?
}

/// The links whose shares are still to be deleted and whose rows are gone: Delete Everything
/// and a restore that replaces the journal take the rows with them. Kept in the Keychain, on
/// this device only, until each server answers that the share is gone.
nonisolated struct PublicShareOwedRevocations: Sendable {
    static let shared = PublicShareOwedRevocations(storage: KeychainSecretStorage(
        service: "glass.kagerou.piru.public-share", account: "owed-revocations", availability: .afterFirstUnlockThisDevice,
    ))

    let storage: any SecretStorage

    /// The most entries kept. Past it the earliest owed are given back by ``add(_:)``.
    static let maxCount = 256

    nonisolated struct Entry: Codable, Hashable, Sendable {
        let host: String
        let shareID: String
        let manageToken: Data
    }

    /// Every deletion owed, the earliest first. Empty when the Keychain cannot be read yet or
    /// what it holds does not decode.
    func entries() -> [Entry] {
        stored() ?? []
    }

    /// Owes each of `added`, and answers the deletions it could not keep: every new one of
    /// `added` when the Keychain cannot be read or written (a write while it cannot be read
    /// would replace the deletions it already holds), and the earliest owed past
    /// ``maxCount``. The caller keeps what comes back some other way.
    @discardableResult
    func add(_ added: [Entry]) -> [Entry] {
        guard !added.isEmpty else { return [] }
        guard let before = stored() else { return added }
        var kept = before
        for entry in added where !kept.contains(entry) {
            kept.append(entry)
        }
        let overflow = Array(kept.dropLast(Self.maxCount))
        guard write(Array(kept.suffix(Self.maxCount))) else { return added.filter { !before.contains($0) } }
        if !overflow.isEmpty {
            PublicShareLog.logger.error("\(overflow.count, privacy: .public) owed link deletions are past the most kept")
        }
        return overflow
    }

    /// The server answered that `entry`'s share is gone.
    func settle(_ entry: Entry) {
        guard let stored = stored() else { return }
        let kept = stored.filter { $0 != entry }
        if kept.isEmpty {
            try? storage.delete()
        } else {
            write(kept)
        }
    }

    /// What the Keychain holds, `nil` while it cannot be read. An item that does not decode
    /// reads as empty, so the next write replaces it.
    private func stored() -> [Entry]? {
        let data: Data?
        do {
            data = try storage.read()
        } catch {
            return nil
        }
        guard let data else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    @discardableResult
    private func write(_ entries: [Entry]) -> Bool {
        guard let data = try? JSONEncoder().encode(entries) else { return false }
        do {
            try storage.write(data)
            return true
        } catch {
            return false
        }
    }
}

/// The links a journal held, read before a backup replaces it
/// (``PublicShareService/journalReplaced(holding:in:)``).
nonisolated struct PublicShareHeldLinks: Sendable {
    /// Every well-formed link, as the deletion it would be owed.
    let entries: [PublicShareOwedRevocations.Entry]
    /// The share ids of the links that were being revoked.
    let revoking: Set<String>
    /// What each link's server holds and the options the owner chose for it, by share id: a
    /// restored row of it takes these in place of what the backup kept.
    var shown: [String: Shown] = [:]

    /// What a row records of what its server shows, and of the owner's choices for it.
    nonisolated struct Shown: Sendable {
        let snapshot: Data?
        let digest: Data?
        let expiresAt: Date?
        let timeModeRaw: String
        let includeNotes: Bool
        let includeBackgroundMeds: Bool
        let includeHeartRate: Bool
        let titleModeRaw: String
        let customTitle: String?
        let attempted: Data?
    }
}

/// Which public links a restore takes from a backup sealed with a key this device holds
/// (``BackupCrypto/opensWithOwnKey(_:)``). Any other bytes have no policy and restore no link.
nonisolated struct PublicShareRestorePolicy: Sendable {
    /// The servers a restored link may name: Piru's and the one this device has named. A link
    /// on any other server is skipped, so a backup cannot point the owner's sessions at a
    /// server they never chose.
    let hosts: Set<String>
    /// The share ids whose deletion is owed. Never restored.
    let owed: Set<String>
    /// The latest a restored row was made: one made after it is skipped, and one changed after
    /// it is restored as changed now.
    let now: Date
    /// Owes the deletion of links the restore skipped though they may be live: one made after
    /// ``now``, and a live one for a session that already has one. The backup is the owner's,
    /// so the link is theirs to delete.
    let supersede: @MainActor @Sendable ([PublicShareOwedRevocations.Entry]) -> Void
}

/// Where public links log. A line never holds a share id, a link or a token.
nonisolated enum PublicShareLog {
    static let logger = Logger(subsystem: "glass.kagerou.piru", category: "publicShare")
}

extension PublishedShare {
    /// Whether the row's link parts have a link's shapes. A row that does not is never shown
    /// and never used for a request.
    var isWellFormed: Bool {
        PublicShareLink.isWellFormed(shareID: shareID, key: keyData, manageToken: manageTokenData, host: host)
    }

    /// The link itself, `nil` for a row that is not ``isWellFormed``.
    var link: URL? {
        guard isWellFormed, let server = PublicShareServer(stored: host) else { return nil }
        return PublicShareLink.url(base: server.base, id: shareID, key: keyData)
    }

    /// Whether the server has dropped the link by `now`, going by the end it named. A link
    /// that stays while it is viewed has no such end and answers `false`.
    func hasEnded(by now: Date = .now) -> Bool {
        expiresAt.map { $0 <= now } ?? false
    }

    fileprivate var owed: PublicShareOwedRevocations.Entry {
        PublicShareOwedRevocations.Entry(host: host, shareID: shareID, manageToken: manageTokenData)
    }

    fileprivate var held: PublicShareHeldLinks.Shown {
        PublicShareHeldLinks.Shown(
            snapshot: shownSnapshot, digest: contentDigest, expiresAt: expiresAt,
            timeModeRaw: timeModeRaw, includeNotes: includeNotes, includeBackgroundMeds: includeBackgroundMeds,
            includeHeartRate: includeHeartRate, titleModeRaw: titleModeRaw, customTitle: customTitle,
            attempted: attemptedRecords,
        )
    }

    /// Takes the options `held` records and what its server shows.
    fileprivate func take(_ held: PublicShareHeldLinks.Shown) {
        shownSnapshot = held.snapshot
        contentDigest = held.digest
        expiresAt = held.expiresAt
        // Never carried: following would rebuild the link from the restored journal, which can
        // still hold what the owner deleted after the backup.
        autoUpdateWhileLive = false
        timeModeRaw = held.timeModeRaw
        includeNotes = held.includeNotes
        includeBackgroundMeds = held.includeBackgroundMeds
        includeHeartRate = held.includeHeartRate
        titleModeRaw = held.titleModeRaw
        customTitle = held.customTitle
        attemptedRecords = held.attempted
    }
}

/// The one writer of ``PublishedShare``: it creates a session's public link, replaces what the
/// link shows, and revokes it.
///
/// A row is saved without signaling a dose-log change. The save alone starts the sync pass that
/// carries the row to the owner's other devices, and nothing a journal screen draws depends on
/// it; what shows a link reads ``revision``.
///
/// No request leaves a device that does not know its relay's address
/// (``PublicShareHost/allowsRequests(choice:)``). A new link goes to the share server in use
/// (``PublicShareHost/resolve(choice:settings:arguments:)``); an update or a revocation goes to
/// the server that holds the link.
@Observable
@MainActor
final class PublicShareService {
    static let shared = PublicShareService()

    /// Moves when a link is created, changed or removed on this device.
    private(set) var revision = 0

    /// Deletions owed that this device could not record: the Keychain could not be written, or
    /// held its most. Every sweep asks their servers again, and tries again to record them;
    /// they are lost when the app quits.
    private var unrecorded: [PublicShareOwedRevocations.Entry] = []

    /// How many public links lost their rows and are still owed a deletion, kept in the Keychain
    /// or, when it would not take them, in memory. When it is above zero after Delete Everything
    /// or a profile's deletion has asked their servers (``askOwed(waitingAtMost:)``), the person
    /// is told that this many links are still up. It falls as their servers answer.
    /// While the decoy shows it is zero: the decoy's journal has no link, and a count would
    /// tell that the real one has.
    var unrevokedLinkCount: Int {
        guard lens() == .real else { return 0 }
        return Set((owed.entries() + unrecorded).map(\.shareID)).count
    }

    /// Whether some of ``unrevokedLinkCount`` are kept in memory alone: they are asked for only
    /// while the app stays open.
    var holdsUnrecordedLinks: Bool {
        lens() == .real && !unrecorded.isEmpty
    }

    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let owed: PublicShareOwedRevocations
    @ObservationIgnored private let choice: @MainActor () -> SyncServerChoice?
    @ObservationIgnored private let settings: DeviceOnlyDefaults
    /// Which journal is on screen. No request is made for a link while the decoy shows.
    @ObservationIgnored private let lens: @MainActor () -> JournalLens
    /// How many times auto-update was switched off, by row: a request that began before the
    /// latest switch-off never switches it back on.
    @ObservationIgnored private var stops: [UUID: Int] = [:]
    /// The rows with a request in flight.
    @ObservationIgnored private var busy: Set<UUID> = []
    /// How many times each row was marked for a removal check or found to owe a removal, so an
    /// upload that was built before the latest one leaves it owed.
    @ObservationIgnored private var removalMarks: [UUID: Int] = [:]
    /// The journals whose saves mark the links they may take something from
    /// (``watch(_:)``), with the observer of each.
    @ObservationIgnored private var watched: [(context: WeakContext, token: any NSObjectProtocol)] = []
    /// Each row's shown dose and note ids, read from the bytes they came from.
    @ObservationIgnored private var shownIDs: [UUID: (stored: Data, ids: Set<UUID>)] = [:]
    /// Asks for a pass for a removal found outside an edit's own save: one made while a link was
    /// created, or one sync brought (``PublicShareAutoUpdater`` sets it).
    @ObservationIgnored var removalFound: (@MainActor () -> Void)?
    /// The dose and note ids of each page on its way to its server, by row.
    @ObservationIgnored private var sending: [UUID: Set<UUID>] = [:]
    @ObservationIgnored private var sweeping: Task<Void, Never>?

    private static let log = PublicShareLog.logger

    /// - Parameters:
    ///   - choice: The relay this device syncs with, `nil` while its address is not known.
    ///   - settings: Where the share server named for a relay of the user's own is kept.
    ///   - lens: Which journal is on screen.
    init(
        session: URLSession = SyncRelayTransport.sharedSession, owed: PublicShareOwedRevocations = .shared,
        choice: @escaping @MainActor () -> SyncServerChoice? = { SyncServerChoice.inUse },
        settings: DeviceOnlyDefaults = .shared,
        lens: @escaping @MainActor () -> JournalLens = { ProfileDirectory.shared.lens },
    ) {
        self.session = session
        self.owed = owed
        self.choice = choice
        self.settings = settings
        self.lens = lens
    }

    /// The share server new links go to, as this device knows it.
    var resolution: PublicShareHost.Resolution {
        PublicShareHost.resolve(choice: choice(), settings: settings)
    }

    /// Whether any request may leave this device.
    private var allowsRequests: Bool {
        PublicShareHost.allowsRequests(choice: choice())
    }

    // MARK: Reading

    /// Whether a public link is offered for session `id`: the journal on screen is this
    /// device's own, the real one, and the session may be changed here.
    /// The decoy journal is never offered one: its link would go to the real share server, chosen
    /// by the real relay.
    static func isOffered(for id: UUID, directory: ProfileDirectory = .shared) -> Bool {
        #if os(Android)
            false
        #else
            directory.lens == .real && !directory.showsLinkedProfile && !directory.showsDemo && directory.canEditShown(id)
        #endif
    }

    /// The session's link: its newest live row.
    func link(for sessionID: UUID, in context: ModelContext) -> PublishedShare? {
        Self.newest(Self.rows(in: context).filter { $0.sessionID == sessionID && $0.state == .live && $0.isWellFormed })
    }

    /// The link among one session's `rows`, as a screen's query holds them: the newest live one.
    static func shownLink(among rows: [PublishedShare]) -> PublishedShare? {
        newest(rows.filter { $0.state == .live && $0.isWellFormed })
    }

    /// Every session's link, by session, for a screen that marks many sessions at once.
    func links(in context: ModelContext) -> [UUID: PublishedShare] {
        watch(context)
        return Dictionary(grouping: Self.rows(in: context).filter { $0.state == .live && $0.isWellFormed }, by: \.sessionID)
            .compactMapValues { Self.newest($0) }
    }

    /// What `session` would publish under `options`, `nil` when that is nothing. The substance
    /// catalog must be loaded.
    func preview(session: Session, options: PublicSessionSnapshotBuilder.Options, in context: ModelContext, now: Date = .now) -> PublicSharePreview? {
        guard let snapshot = PublicSessionSnapshotBuilder.build(
            session: session, options: options, colors: Self.colors(in: context), now: now,
        ) else { return nil }
        var tooLarge: PublicShareTooLarge?
        do {
            _ = try Self.prepare(snapshot)
        } catch let PublicShareFailure.tooLarge(detail) {
            tooLarge = Self.detail(detail, session: session, options: options, in: context, now: now)
        } catch {
            tooLarge = nil
        }
        return PublicSharePreview(
            names: snapshot.publishedNames, doseCount: snapshot.doses.count, noteCount: snapshot.notes.count,
            isLive: snapshot.isLive, tooLarge: tooLarge,
        )
    }

    /// The link that carries the session itself, for a device with no share server or a reader
    /// with no connection. `nil` when the session is too long for one, when nothing would be
    /// published, or while the relay's address is not known. Nothing is sent to make it, and it
    /// can be neither updated nor revoked.
    func offlineLink(
        session: Session, options: PublicSessionSnapshotBuilder.Options, in context: ModelContext, now: Date = .now,
    ) -> URL? {
        var options = options
        options.autoUpdate = false
        guard let viewer = PublicShareHost.offlineViewer(for: resolution),
              let snapshot = PublicSessionSnapshotBuilder.build(
                  session: session, options: options, colors: Self.colors(in: context), now: now,
              ),
              let json = try? snapshot.encoded()
        else { return nil }
        return try? PublicShareWire.offlineLink(json: json, base: viewer)
    }

    /// What the share server in use says of itself: how long a link may last, and whether one
    /// may last while it is viewed.
    func health() async throws -> PublicShareClient.Health {
        let resolution = self.resolution
        guard case let .server(server) = resolution else { throw PublicShareFailure.noServer(resolution) }
        return try await Self.mapped { try await self.client(server).health() }
    }

    /// Whether `server` answers as a share server, before it is named in Settings.
    func check(_ server: PublicShareServer) async throws -> PublicShareClient.Health {
        try await Self.mapped { try await self.client(server).health() }
    }

    /// Whether `journal` is still the one on screen, the real one and the owner's own: a public
    /// link is made and updated only from it.
    private func shows(_ journal: UUID) -> Bool {
        lens() == .real && ProfileScope.activeID == journal && !JournalEditor.of(journal).isLinked
    }

    // MARK: Publishing

    /// Creates the session's link on the share server in use and records it. A link the session
    /// already had is revoked.
    @discardableResult
    func publish(
        session: Session, options: PublicSessionSnapshotBuilder.Options,
        lifetime: PublicShareClient.Lifetime = .unchanged, in context: ModelContext, now: Date = .now,
    ) async throws -> PublishedShare {
        let sessionID = session.id
        let journal = ProfileScope.activeID
        guard shows(journal), JournalEditor.of().canEdit(sessionID) else { throw PublicShareFailure.notOffered }
        watch(context)
        let resolution = self.resolution
        guard case let .server(server) = resolution else { throw PublicShareFailure.noServer(resolution) }
        await SubstanceStore.loaded()
        guard shows(journal) else { throw PublicShareFailure.notOffered }
        guard let session = Self.session(sessionID, in: context),
              let built = PublicSessionSnapshotBuilder.make(
                  session: session, options: options, colors: Self.colors(in: context), now: now,
              )
        else { throw PublicShareFailure.nothingToPublish }
        let snapshot = built.snapshot
        let prepared: Prepared
        do {
            prepared = try Self.prepare(snapshot)
        } catch let PublicShareFailure.tooLarge(detail) {
            throw PublicShareFailure.tooLarge(Self.detail(detail, session: session, options: options, in: context, now: now))
        }
        let key = PublicShareLink.newKey()
        let created = try await Self.mapped {
            try await self.client(server).create(frame: prepared.frame, key: key, lifetime: lifetime)
        }

        let share = PublishedShare(
            sessionID: sessionID, shareID: created.id, host: server.name, keyData: key, manageTokenData: created.manageToken,
            createdAt: now, updatedAt: now, expiresAt: created.receipt.expiresAt,
            contentDigest: prepared.digest, shownSnapshot: try? built.shown.stored(),
        )
        Self.write(options, to: share)
        share.autoUpdateWhileLive = options.autoUpdate && snapshot.isLive
        // The session can have been deleted while the server was asked: the share is then
        // owed a deletion and never becomes a link.
        guard Self.session(sessionID, in: context) != nil else {
            owe([share.owed])
            sweepSoon(in: context)
            throw PublicShareFailure.nothingToPublish
        }
        // A dose or note deleted or changed while the server was asked is on the page: the link
        // is compared with the session on the next pass, and loses it then.
        let found = Self.takenSince(built.shown, from: sessionID, options: options, in: context)
        if found.owed {
            share.localChanges = Self.encode(found.gone)
            share.removalCheckOwed = true
        }
        context.insert(share)
        for older in Self.rows(in: context) where older.sessionID == sessionID && older.state == .live && older !== share {
            older.state = .revoking
        }
        do {
            try context.save()
        } catch {
            context.delete(share)
            owe([share.owed])
            sweepSoon(in: context)
            throw PublicShareFailure.storage
        }
        revision += 1
        sweepSoon(in: context)
        if found.owed { removalFound?() }
        return share
    }

    /// What the session lost of `shown` while it was sent: the records it no longer holds, and
    /// whether anything is to be taken off at all, a field rewritten or a name hidden included.
    private static func takenSince(
        _ shown: PublicShareShown, from sessionID: UUID, options: PublicSessionSnapshotBuilder.Options,
        in context: ModelContext,
    ) -> (gone: Set<UUID>, owed: Bool) {
        guard let session = Self.session(sessionID, in: context) else { return ([], false) }
        let present = Set(session.orderedDoses.map(\.id) + session.orderedNotes.map(\.id))
        let gone = Set(shown.doseIDs + shown.noteIDs).subtracting(present)
        return (gone, !shown.taken(by: session, options: options, gone: gone).isEmpty)
    }

    /// Replaces what the link shows with the session as it is now, under `options` when given
    /// and the link's own otherwise. Each upload is sealed under a new nonce.
    func update(
        _ share: PublishedShare, options: PublicSessionSnapshotBuilder.Options? = nil,
        lifetime: PublicShareClient.Lifetime = .unchanged, in context: ModelContext, now: Date = .now,
    ) async throws {
        let journal = ProfileScope.activeID
        guard shows(journal) else { throw PublicShareFailure.notOffered }
        let mark = followMark(share)
        // Whether the link follows its session is the row's: only ``startAutoUpdate(_:in:now:)``
        // switches it on.
        var options = options ?? .init(share)
        options.autoUpdate = share.autoUpdateWhileLive
        await SubstanceStore.loaded()
        try await upload(
            share, options: options, lifetime: lifetime, always: true, mark: mark, journal: journal, in: context, now: now,
        )
    }

    /// Makes the link follow its session from now on, and uploads the session as it is now. The
    /// one call that switches auto-update on; a switch-off made while it runs still wins.
    func startAutoUpdate(_ share: PublishedShare, in context: ModelContext, now: Date = .now) async throws {
        let journal = ProfileScope.activeID
        guard shows(journal) else { throw PublicShareFailure.notOffered }
        let mark = followMark(share, enables: true)
        var options = PublicSessionSnapshotBuilder.Options(share)
        options.autoUpdate = true
        await SubstanceStore.loaded()
        try await upload(
            share, options: options, lifetime: .unchanged, always: true, mark: mark, journal: journal, in: context, now: now,
        )
    }

    /// What a request knew of auto-update when it was asked for.
    private struct FollowMark {
        /// The row followed its session.
        let following: Bool
        /// ``stops`` for the row.
        let stops: Int
        /// The request is the one that switches auto-update on.
        let enables: Bool
    }

    private func followMark(_ share: PublishedShare, enables: Bool = false) -> FollowMark {
        FollowMark(following: share.autoUpdateWhileLive, stops: stops[share.id, default: 0], enables: enables)
    }

    private enum Upload {
        case sent
        /// The server already shows this.
        case unchanged
        /// What was sent was built before a removal found while it was sent, or before another
        /// device changed what the row says the link shows: the removal stays owed.
        case stale
    }

    /// Seals and sends the session's snapshot for `share`, then records what was sent. With
    /// `always` off, a snapshot whose digest the row already holds is not sent. With `removal`,
    /// a link that does not follow its session is sent what it showed less what was taken away
    /// since (``PublicShareShown/removing(_:)``), worked out from the row as it is when sent;
    /// one that follows its session is sent the session.
    @discardableResult
    private func upload(
        _ share: PublishedShare, options: PublicSessionSnapshotBuilder.Options, lifetime: PublicShareClient.Lifetime,
        always: Bool, removal: Bool = false, mark: FollowMark, journal: UUID, in context: ModelContext,
        now: Date,
    ) async throws -> Upload {
        watch(context)
        // Checked right before the snapshot is built: the awaits before it can have switched the
        // journal on screen, and the builder reads the shown journal's relabels.
        guard shows(journal) else { throw PublicShareFailure.notOffered }
        guard share.state == .live, share.isWellFormed else { throw PublicShareFailure.linkGone }
        guard allowsRequests, let server = PublicShareServer(stored: share.host) else {
            throw PublicShareFailure.noServer(.unknown)
        }
        let next: PublicShareShown
        let prepared: Prepared
        let subtracts = removal && !share.autoUpdateWhileLive
        if subtracts {
            guard let session = Self.session(share.sessionID, in: context),
                  let shown = PublicShareShown(stored: share.shownSnapshot)
            else { throw PublicShareFailure.linkGone }
            let taken = shown.taken(by: session, options: options, gone: Self.localChanges(of: share))
            // A page the server may hold from a send nobody confirmed is replaced whatever was
            // taken: it can show what the stored page does not.
            let unconfirmed = !Self.attempted(of: share).isEmpty
            guard !taken.isEmpty || unconfirmed else {
                share.removalCheckOwed = false
                share.removalOwed = false
                share.localChanges = nil
                try save(context)
                return .unchanged
            }
            guard let removed = taken.isEmpty ? shown : shown.removing(taken) else {
                throw PublicShareFailure.nothingToPublish
            }
            next = removed
            prepared = try Self.prepare(removed.snapshot)
        } else {
            guard let session = Self.session(share.sessionID, in: context),
                  let built = PublicSessionSnapshotBuilder.make(
                      session: session, options: options, colors: Self.colors(in: context), now: now,
                  )
            else { throw PublicShareFailure.nothingToPublish }
            next = built.shown
            do {
                prepared = try Self.prepare(built.snapshot)
            } catch let PublicShareFailure.tooLarge(detail) {
                throw PublicShareFailure.tooLarge(Self.detail(detail, session: session, options: options, in: context, now: now))
            }
        }
        let shown = try? next.stored()
        // Read with what was built, before the first await: a removal found or a row synced
        // after this is not in what is sent.
        let marks = removalMarks[share.id, default: 0]
        let before = share.shownSnapshot
        let autoUpdates = !subtracts && options.autoUpdate && next.snapshot.isLive
        // An automatic upload goes only while the row still follows its session: one switched
        // off since the pass began sends nothing, not even a last snapshot. A removal reaches
        // every link.
        guard always || removal || share.autoUpdateWhileLive else { return .unchanged }
        if !always, prepared.digest == share.contentDigest {
            if share.autoUpdateWhileLive != autoUpdates || share.removalCheckOwed || (removal && share.removalOwed)
                || share.shownSnapshot == nil {
                share.autoUpdateWhileLive = autoUpdates
                share.shownSnapshot = shown
                // The server already shows what this would send.
                share.removalCheckOwed = false
                if removal { share.removalOwed = false }
                share.localChanges = nil
                try save(context)
            }
            return .unchanged
        }
        let rowID = share.id
        guard busy.insert(rowID).inserted else { throw PublicShareFailure.busy }
        sending[rowID] = Set(next.doseIDs + next.noteIDs)
        defer {
            busy.remove(rowID)
            sending[rowID] = nil
            // A sweep while the request ran skipped the row: a deletion asked for meanwhile goes
            // out now rather than at the next foreground.
            if Self.row(rowID, in: context)?.state == .revoking { sweepSoon(in: context) }
        }
        let (id, key, token) = (share.shareID, share.keyData, share.manageTokenData)
        let wire: Data
        do {
            wire = try PublicShareWire.seal(frame: prepared.frame, id: id, key: key, nonce: AES.GCM.Nonce())
        } catch {
            throw PublicShareFailure.storage
        }
        let receipt: PublicShareClient.Receipt
        do {
            receipt = try await Self.mapped {
                try await self.client(server).update(id: id, wire: wire, manageToken: token, lifetime: lifetime)
            }
        } catch let PublicShareFailure.server(error) where error.mayHaveStored {
            attempted(next, by: rowID, in: context)
            throw PublicShareFailure.server(error)
        } catch is CancellationError {
            attempted(next, by: rowID, in: context)
            throw CancellationError()
        } catch PublicShareFailure.server(.gone) {
            // Expired, or revoked from another device: nothing is left to manage.
            if let row = Self.row(rowID, in: context) {
                context.delete(row)
                try? context.save()
                revision += 1
            }
            throw PublicShareFailure.linkGone
        }
        // The row can have been revoked or deleted while the server was asked.
        guard let row = Self.row(rowID, in: context), row.state == .live else { return .sent }
        Self.write(options, to: row)
        // A switch-off made while the request ran wins, whatever the request was; only the request
        // that switches auto-update on may move it from off to on.
        let stopped = stops[rowID, default: 0] != mark.stops || (mark.following && !row.autoUpdateWhileLive)
        row.autoUpdateWhileLive = !stopped && autoUpdates && (mark.enables || row.autoUpdateWhileLive)
        row.updatedAt = now
        // The end is the server's to name. An update that names no lifetime leaves it as it was.
        if lifetime != .unchanged || receipt.expiresAt != nil {
            row.expiresAt = receipt.expiresAt
        }
        row.contentDigest = prepared.digest
        row.attemptedRecords = nil
        // What was sent is the session as it is, or what the link showed less what was taken,
        // as of the moment it was built. A removal marked while it was sent stays owed, and a
        // snapshot another device recorded meanwhile stays the one the next removal starts from.
        let synced = row.shownSnapshot != before
        let sent = Set(next.doseIDs + next.noteIDs)
        if synced {
            // Which of the two sends the server took last is unknown: it may show either page.
            // The synced one stays the one a removal starts from, this one counts as possibly
            // shown, and the next pass sends again.
            row.attemptedRecords = Self.encode(sent)
            row.contentDigest = nil
            row.removalCheckOwed = true
        } else {
            row.shownSnapshot = shown
        }
        let current = removalMarks[rowID, default: 0] == marks && !synced
        if current {
            row.removalOwed = false
            row.removalCheckOwed = false
            row.localChanges = nil
        } else {
            // Kept for every page the server may show: a record deleted while one was sent is
            // on it.
            let shownAnywhere = shownRecords(of: row).union(sent).union(Self.attempted(of: row))
            row.localChanges = Self.encode(Self.localChanges(of: row).intersection(shownAnywhere))
            if removal { row.removalOwed = true }
        }
        try save(context)
        return current ? .sent : .stale
    }

    /// Stops the link following its session, on this device's word alone. Never upload here:
    /// someone switching auto-update off expects nothing more to leave the device. The page keeps
    /// what it last showed, and its viewer stops checking for changes 19 hours after that upload.
    func stopAutoUpdate(_ share: PublishedShare, in context: ModelContext) throws {
        stops[share.id, default: 0] += 1
        guard share.autoUpdateWhileLive else { return }
        share.autoUpdateWhileLive = false
        try save(context)
    }

    // MARK: Revoking

    /// Deletes the link. Its row leaves every screen at once and stays in the journal, marked,
    /// until the server answers that the share is gone. Answers whether the server has.
    @discardableResult
    func revoke(_ share: PublishedShare, in context: ModelContext) async -> Bool {
        let rowID = share.id
        if share.state != .revoking {
            share.state = .revoking
            share.autoUpdateWhileLive = false
            try? context.save()
            revision += 1
        }
        await sweep(in: context)
        return Self.row(rowID, in: context) == nil
    }

    /// The session with `sessionID` is deleted, was absorbed into another, or holds no dose any
    /// more: nothing in the journal shows it, so its link is revoked. Called while the edit is
    /// being made; the rows are saved and the server asked once the edit has returned.
    func sessionRemoved(_ sessionID: UUID, in context: ModelContext) {
        let rows = Self.rows(in: context).filter { $0.sessionID == sessionID && $0.state == .live }
        guard !rows.isEmpty else { return }
        for row in rows {
            row.state = .revoking
            row.autoUpdateWhileLive = false
        }
        revision += 1
        sweepSoon(in: context)
    }

    /// Every link `context`'s journal holds. Read before the journal is replaced by a backup
    /// (``journalReplaced(holding:in:)``).
    func linksHeld(in context: ModelContext) -> PublicShareHeldLinks {
        let rows = Self.rows(in: context).filter(\.isWellFormed)
        return PublicShareHeldLinks(
            entries: rows.map(\.owed), revoking: Set(rows.filter { $0.state == .revoking }.map(\.shareID)),
            shown: Dictionary(rows.map { ($0.shareID, $0.held) }, uniquingKeysWith: { first, _ in first }),
        )
    }

    /// The journal in `context` is about to be deleted with everything in it. Its links are
    /// owed a deletion from here on, kept outside the journal, and the servers are asked now.
    ///
    /// Answers how many of its links could not be recorded as owed. Those are asked for from
    /// memory until their servers answer. Every link still owed counts in
    /// ``unrevokedLinkCount``, which the caller tells the person about.
    @discardableResult
    func journalWillBeDeleted(in context: ModelContext) -> Int {
        let held = linksHeld(in: context).entries
        guard !held.isEmpty else { return 0 }
        let missed = owe(held)
        revision += 1
        sweepSoon(in: nil)
        return missed
    }

    /// The journal copies at `urls` are about to be deleted: each that reads is read as
    /// ``journalWillBeDeleted(in:)`` reads a journal. Answers how many of their links could not
    /// be recorded as owed.
    @discardableResult
    func storesWillBeDeleted(at urls: [URL]) -> Int {
        var unrecorded = 0
        for url in urls where FileManager.default.fileExists(atPath: url.path) && StoreHealth.isReadable(at: url) {
            guard let container = try? ModelContainer(
                for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: url),
            ) else { continue }
            unrecorded += journalWillBeDeleted(in: container.mainContext)
        }
        return unrecorded
    }

    /// The journal in `context` was replaced by a backup; `held` is what it held before. A link
    /// the backup does not know has no row any more, and a link that was being revoked stays
    /// revoked: both are owed a deletion, and a restored row of one that was being revoked is
    /// marked again.
    func journalReplaced(holding held: PublicShareHeldLinks, in context: ModelContext) {
        let lost = carry(held, into: context)
        revision += 1
        guard !lost.isEmpty else { return }
        owe(lost)
        sweepSoon(in: nil)
    }

    /// Puts the saved copy at `copy` in place of the journal in `journal` by `restore`
    /// (``StoreRecovery/restore(from:to:settingAsideAs:)``), carrying its links over as
    /// ``journalReplaced(holding:in:)`` does for a backup.
    ///
    /// Before the copy moves, its row of every link whose deletion is owed, or that was being
    /// revoked, is marked for deletion, so no such link comes back live; the copy's bytes are
    /// the restored journal's. Each link the copy lacks, or that was being revoked, is owed its
    /// deletion before the journal is replaced too, and given back if `restore` throws with the
    /// journal back in place (any error but ``StoreRecovery/RestoreLeftStoreAside``), except
    /// the deletions the person asked for. A copy
    /// that cannot be read holds no link. The servers are asked by the caller
    /// (``askOwed(waitingAtMost:)``).
    ///
    /// Answers how many deletions could not be recorded: those are asked for from memory, and
    /// are lost when the app quits.
    @discardableResult
    func restoreSavedCopy(at copy: URL, replacing journal: ModelContext?, restore: () throws -> Void) throws -> Int {
        let held = journal.map(linksHeld(in:)) ?? PublicShareHeldLinks(entries: [], revoking: [])
        let before = Set(owed.entries() + unrecorded)
        var lost = held.entries
        if FileManager.default.fileExists(atPath: copy.path), StoreHealth.isReadable(at: copy),
           let container = try? ModelContainer(
               for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: copy, allowsSave: true),
           ) {
            // Released before the copy moves, so its files are closed when they are copied.
            lost = carry(held, into: container.mainContext, alsoRevoking: Set(before.map(\.shareID)))
        }
        let missed = owe(lost)
        do {
            try restore()
        } catch {
            // With the journal back in place its live links have their rows again, so their
            // deletions are given back. One the person asked for stays owed, and so does every
            // one while the journal is not back.
            guard !(error is StoreRecovery.RestoreLeftStoreAside) else { throw error }
            for entry in lost where !before.contains(entry) && !held.revoking.contains(entry.shareID) {
                owed.settle(entry)
                unrecorded.removeAll { $0 == entry }
            }
            throw error
        }
        revision += 1
        return missed
    }

    /// Marks `context`'s row of each link `held` was revoking, and of each in `alsoRevoking`, and
    /// answers the links owed a deletion: those `context` lacks, and those that were being revoked.
    /// A row of a link `held` knows takes what its server shows and the owner's options for it
    /// from `held`, never from the backup, so neither a removal sent nor an option narrowed
    /// since the backup is taken back, and is compared with the restored session on the next
    /// pass. No restored row follows its session until the owner turns it on again.
    private func carry(
        _ held: PublicShareHeldLinks, into context: ModelContext, alsoRevoking: Set<String> = [],
    ) -> [PublicShareOwedRevocations.Entry] {
        let rows = Self.rows(in: context)
        let revoking = held.revoking.union(alsoRevoking)
        var marked = false
        for row in rows where revoking.contains(row.shareID) && (row.state != .revoking || row.autoUpdateWhileLive) {
            row.state = .revoking
            row.autoUpdateWhileLive = false
            marked = true
        }
        for row in rows {
            guard let shown = held.shown[row.shareID] else {
                row.autoUpdateWhileLive = false
                continue
            }
            row.take(shown)
            // The restore replaced the journal on this device: whatever the link shows that the
            // restored session lacks was taken here.
            row.localChanges = Self.encode(shownRecords(of: row))
            row.removalCheckOwed = true
            removalMarks[row.id, default: 0] += 1
        }
        if !rows.isEmpty { marked = true }
        if marked {
            try? context.save()
        }
        let kept = Set(rows.map(\.shareID))
        return held.entries.filter { !kept.contains($0.shareID) || held.revoking.contains($0.shareID) }
    }

    /// What a restore from a backup sealed with this device's own key may take: links on Piru's
    /// share server or the one this device has named, whose deletion is not owed, made by `now`
    /// at the latest.
    func restorePolicy(now: Date = .now) -> PublicShareRestorePolicy {
        var hosts: Set<String> = [PublicShareServer.piru.name]
        if let named = PublicShareHost.named(settings: settings) { hosts.insert(named.name) }
        return PublicShareRestorePolicy(
            hosts: hosts, owed: Set((owed.entries() + unrecorded).map(\.shareID)), now: now,
            supersede: { [weak self] entries in
                guard let self, !entries.isEmpty else { return }
                owe(entries)
                sweepSoon(in: nil)
            },
        )
    }

    /// Owes `entries`, keeping in memory what the Keychain could not. Answers how many of
    /// `entries` were not recorded.
    @discardableResult
    private func owe(_ entries: [PublicShareOwedRevocations.Entry]) -> Int {
        let missed = owed.add(entries)
        guard !missed.isEmpty else { return 0 }
        for entry in missed where !unrecorded.contains(entry) {
            unrecorded.append(entry)
        }
        let ofThese = entries.count(where: { missed.contains($0) })
        if ofThese > 0 {
            Self.log.error("\(ofThese, privacy: .public) public link deletions could not be recorded; asking their servers now")
        }
        return ofThese
    }

    // MARK: Pending work

    /// The app came forward: asks again for every deletion a server has not confirmed, in each
    /// journal of this device's and in the list kept outside them.
    func resume(directory: ProfileDirectory = .shared) {
        guard sweeping == nil else { return }
        sweeping = Task(name: "Revoke public links") {
            defer { sweeping = nil }
            for profile in directory.profiles {
                let isShown = profile.id == directory.activeProfileID && !directory.showsLinkedProfile
                // A journal nobody has opened holds no link; leave its file uncreated.
                guard isShown || FileManager.default.fileExists(atPath: directory.storeURL(for: profile).path),
                      let container = directory.container(for: profile.id, writable: true)
                else { continue }
                await sweep(in: container.mainContext)
            }
            await sweepOwed()
        }
    }

    /// Asks now for every deletion owed outside a journal, and returns once each server has
    /// answered or `limit` has passed, whichever is first. Asking goes on past `limit`. While
    /// the decoy shows nothing is asked.
    func askOwed(waitingAtMost limit: Duration) async {
        guard lens() == .real else { return }
        let asking = Task(name: "Revoke owed public links") { await sweepOwed() }
        let once = Once()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let timer = Task(name: "Owed public links wait") {
                try? await Task.sleep(for: limit)
                if once.claim() { continuation.resume() }
            }
            Task(name: "Owed public links answered") {
                await asking.value
                timer.cancel()
                if once.claim() { continuation.resume() }
            }
        }
    }

    /// Lets the first of several callers through.
    private final nonisolated class Once: Sendable {
        private let claimed = Mutex(false)

        /// `true` for the first call alone.
        func claim() -> Bool {
            claimed.withLock { claimed in
                defer { claimed = true }
                return !claimed
            }
        }
    }

    private func sweepSoon(in context: ModelContext?) {
        // The container is held until the sweep ends: a fetch through a context whose container
        // was freed, as a journal closed mid-request frees it, traps in SwiftData.
        Task(name: "Revoke public links after an edit") { [container = context?.container] in
            if let context {
                await sweep(in: context)
            }
            withExtendedLifetime(container) {}
            await sweepOwed()
        }
    }

    /// Keeps one link a session: an older live row is marked for deletion. Then asks the server
    /// of each marked row to delete its share, and removes the rows of those that answer that
    /// it is gone. The others stay for the next call.
    func sweep(in context: ModelContext) async {
        var changed = false
        let live = Dictionary(grouping: Self.rows(in: context).filter { $0.state == .live && $0.isWellFormed }, by: \.sessionID)
        for rows in live.values where rows.count > 1 {
            let newest = Self.newest(rows)
            for row in rows where row !== newest {
                row.state = .revoking
                row.autoUpdateWhileLive = false
                changed = true
            }
        }
        if context.hasChanges || changed {
            try? context.save()
        }
        if changed { revision += 1 }
        guard lens() == .real, allowsRequests else { return }
        let pending = Self.rows(in: context).filter { $0.state == .revoking && $0.isWellFormed }.map { ($0.id, $0.owed) }
        for (rowID, entry) in pending {
            guard busy.insert(rowID).inserted else { continue }
            let gone = await delete(entry)
            busy.remove(rowID)
            guard gone, let row = Self.row(rowID, in: context) else { continue }
            context.delete(row)
            try? context.save()
            revision += 1
        }
    }

    /// Asks for each recorded deletion, and for each kept in memory. Those in memory are
    /// recorded first when the Keychain now takes them.
    private func sweepOwed() async {
        if !unrecorded.isEmpty {
            let missed = owed.add(unrecorded)
            unrecorded.removeAll { !missed.contains($0) }
        }
        guard lens() == .real, allowsRequests else { return }
        for entry in owed.entries() {
            if await delete(entry) { owed.settle(entry) }
        }
        for entry in unrecorded {
            if await delete(entry) { unrecorded.removeAll { $0 == entry } }
        }
    }

    /// Asks the entry's server to delete its share. `true` once the server answers that it is
    /// gone, by this request or before it. While the decoy shows nothing is asked: a request to
    /// a share server would tell whoever watches the network that the real journal has links.
    /// The deletion stays owed and goes out once the real journal is back.
    private func delete(_ entry: PublicShareOwedRevocations.Entry) async -> Bool {
        guard lens() == .real else { return false }
        guard let server = PublicShareServer(stored: entry.host) else { return false }
        do {
            try await client(server).delete(id: entry.shareID, manageToken: entry.manageToken)
            return true
        } catch PublicShareError.gone {
            return true
        } catch let error as PublicShareError {
            Self.log.error("A public link could not be revoked: \(String(describing: error), privacy: .public)")
            return false
        } catch {
            return false
        }
    }

    // MARK: Following a live session

    /// What one pass over the links that follow a live session left behind.
    nonisolated struct LivePass: Equatable, Sendable {
        /// Whether a link still follows a session: one that is live, or one whose last upload
        /// is still to be sent.
        var isFollowing = false
        /// Whether a removal was found while another was sent: one more pass sends it.
        var passAgain = false
    }

    /// Brings each link that follows a live session up to its session, in the journal in
    /// `context`: uploads when what the link would show changed, and when the session is no
    /// longer live sends one last snapshot and stops following it. A link held by a server
    /// other than the one in use is left for a device that uses that server. Then every other
    /// link of the journal loses what was taken away from its session.
    ///
    /// A link whose session has no dose left to show is revoked only when every dose it showed
    /// is known deleted, here or by sync's tombstone: a session sync is still filling in looks
    /// empty too.
    func followLiveSessions(in context: ModelContext, now: Date = .now) async -> LivePass {
        var pass = LivePass()
        // A link in the decoy's store is left as it is: neither updated nor revoked, since either
        // would send a request while the decoy shows.
        let journal = ProfileScope.activeID
        guard shows(journal) else { return pass }
        let server = resolution.server
        let following = links(in: context).values.filter { $0.autoUpdateWhileLive && $0.host == server?.name }
        await followSessions(following, in: context, journal: journal, now: now, pass: &pass)
        // Every other link loses what was taken, on the server it is held by.
        let followed = Set(following.map(\.id))
        let others = links(in: context).values.filter { !followed.contains($0.id) }
        await adoptShownSnapshots(others, in: context, now: now)
        await passRemovals(others, in: context, journal: journal, now: now, pass: &pass)
        return pass
    }

    /// Gives a row with no readable page (``PublishedShare/shownSnapshot``, written by a test
    /// build) the one this build makes of its session, when that is what the server holds: the
    /// same digest. Every other such row is deleted: without its page no removal can be worked
    /// out, so keeping it would leave whatever is later deleted public.
    private func adoptShownSnapshots(_ links: [PublishedShare], in context: ModelContext, now: Date) async {
        let rows = links.filter { $0.state == .live && PublicShareShown(stored: $0.shownSnapshot) == nil }
        guard !rows.isEmpty else { return }
        await SubstanceStore.loaded()
        var unmatched: [PublishedShare] = []
        for share in rows where share.state == .live && PublicShareShown(stored: share.shownSnapshot) == nil {
            guard let digest = share.contentDigest,
                  let session = Self.session(share.sessionID, in: context),
                  let built = PublicSessionSnapshotBuilder.make(
                      session: session, options: .init(share), colors: Self.colors(in: context), now: now,
                  ),
                  (try? Self.prepare(built.snapshot))?.digest == digest,
                  let shown = try? built.shown.stored()
            else {
                share.state = .revoking
                share.autoUpdateWhileLive = false
                unmatched.append(share)
                continue
            }
            share.shownSnapshot = shown
        }
        if !unmatched.isEmpty { revision += 1 }
        try? save(context)
        for share in unmatched {
            await revoke(share, in: context)
        }
    }

    /// Marks, in each save of `context`, the links the save may take something from: a link
    /// whose session, dose or note it deleted or changed, and every link when it changed a
    /// relabel. The mark is saved with the edit, so a quit before the next pass leaves the
    /// check owed; the doses and notes it deleted or changed are recorded on the row
    /// (``PublishedShare/localChanges``). Saves made elsewhere (a sync, another process) mark
    /// nothing: the device that made the edit sends it.
    func watch(_ context: ModelContext) {
        // Android offers no public link (``isOffered(for:directory:)``), and its SwiftData posts no willSave.
        #if !os(Android)
            watched.removeAll { $0.context.value == nil }
            guard !watched.contains(where: { $0.context.value === context }) else { return }
            let token = NotificationCenter.default.addObserver(
                forName: ModelContext.willSave, object: context, queue: nil,
            ) { [weak self] note in
                let saved = (note.object as? ModelContext).map(ObjectIdentifier.init)
                // A journal's main context saves on the main thread.
                MainActor.assumeIsolated {
                    guard let self, let saved,
                          let context = self.watched.first(where: { $0.context.value.map(ObjectIdentifier.init) == saved })?.context.value
                    else { return }
                    self.markLinks(beforeSaving: context)
                }
            }
            watched.append((WeakContext(value: context), token))
        #endif
    }

    isolated deinit {
        for watch in watched {
            NotificationCenter.default.removeObserver(watch.token)
        }
    }

    /// A change on this device that can reach any session (a relabel) was made: every link of
    /// the journal in `context` is to be compared with its session on the next pass.
    func checkEveryLink(in context: ModelContext) {
        guard shows(ProfileScope.activeID) else { return }
        for share in links(in: context).values {
            removalMarks[share.id, default: 0] += 1
            share.removalCheckOwed = true
        }
        try? save(context)
    }

    #if !os(Android)
        private func markLinks(beforeSaving context: ModelContext) {
            var records: Set<UUID> = []
            var bySession: [UUID: Set<UUID>] = [:]
            var sessions: Set<UUID> = []
            var everyLink = false
            for model in context.deletedModelsArray + context.changedModelsArray {
                switch model {
                case let dose as DoseEntry:
                    records.insert(dose.id)
                    if let session = dose.session?.id {
                        sessions.insert(session)
                        bySession[session, default: []].insert(dose.id)
                    }
                case let note as SessionNote:
                    records.insert(note.id)
                    if let session = note.session?.id {
                        sessions.insert(session)
                        bySession[session, default: []].insert(note.id)
                    }
                case let session as Session:
                    sessions.insert(session.id)
                case is CustomSubstanceRecord:
                    everyLink = true
                default:
                    continue
                }
            }
            if context.insertedModelsArray.contains(where: { $0 is CustomSubstanceRecord }) { everyLink = true }
            guard everyLink || !records.isEmpty || !sessions.isEmpty else { return }
            for share in Self.rows(in: context) where share.state == .live {
                // Every record of the session counts, not only those of the stored page: a page on
                // its way holds records the stored one does not.
                let shown = everyRecord(of: share)
                let touched = records.intersection(shown).union(bySession[share.sessionID] ?? [])
                guard everyLink || sessions.contains(share.sessionID) || !touched.isEmpty else { continue }
                removalMarks[share.id, default: 0] += 1
                share.removalCheckOwed = true
                if !touched.isEmpty {
                    share.localChanges = Self.encode(Self.localChanges(of: share).union(touched))
                }
            }
        }
    #endif

    /// The dose and note ids every live link of the journal in `container` shows, a page on its
    /// way and one the server may hold included, and the sessions they are of.
    func linkedRecords(in container: ModelContainer) -> (records: Set<UUID>, sessions: Set<UUID>) {
        let rows = Self.rows(in: container.mainContext).filter { $0.state == .live }
        return (rows.reduce(into: []) { $0.formUnion(everyRecord(of: $1)) }, Set(rows.map(\.sessionID)))
    }

    /// Sync deleted `ids` and `sessions` in the journal `container` holds, as tombstones say:
    /// each link of a deleted session is revoked; each live link that shows a deleted record is
    /// compared with its session on the next pass, and loses it then, or is revoked once nothing
    /// it showed is left. A link already marked for every one of them is left as it is.
    func syncDeleted(_ ids: Set<UUID>, sessions: Set<UUID> = [], in container: ModelContainer) {
        let context = container.mainContext
        var revoked = false
        var marked = false
        for sessionID in sessions where Self.rows(in: context).contains(where: { $0.sessionID == sessionID && $0.state == .live }) {
            sessionRemoved(sessionID, in: context)
            revoked = true
        }
        for share in Self.rows(in: context) where share.state == .live {
            let gone = everyRecord(of: share).intersection(ids)
            guard !gone.isEmpty else { continue }
            // An upload on its way finishes stale, and the pass after it sends the removal, even
            // when this device had already marked the record: that mark was taken before the
            // upload began, and the upload would clear it.
            removalMarks[share.id, default: 0] += 1
            let known = Self.localChanges(of: share)
            guard !gone.isSubset(of: known) || !share.removalCheckOwed else { continue }
            share.localChanges = Self.encode(known.union(gone))
            share.removalCheckOwed = true
            marked = true
        }
        guard revoked || marked else { return }
        try? save(context)
        if marked { removalFound?() }
    }

    /// The dose and note ids the server of `share` may show: the stored page, one on its way,
    /// and one sent without an answer.
    private func everyRecord(of share: PublishedShare) -> Set<UUID> {
        shownRecords(of: share).union(sending[share.id] ?? []).union(Self.attempted(of: share))
    }

    /// The dose and note ids `share` shows.
    private func shownRecords(of share: PublishedShare) -> Set<UUID> {
        guard let stored = share.shownSnapshot else { return [] }
        if let memo = shownIDs[share.id], memo.stored == stored { return memo.ids }
        let ids = PublicShareShown(stored: stored).map { Set($0.doseIDs + $0.noteIDs) } ?? []
        shownIDs[share.id] = (stored, ids)
        return ids
    }

    /// Whether `share` is to be deleted because nothing it may show can be kept: every dose its
    /// page shows is known deleted, or it keeps no page to subtract from and a removal was asked
    /// of it. A removal can't be worked out without the page, so such a link is deleted rather
    /// than left showing what was taken.
    private static func mustRevoke(_ share: PublishedShare) -> Bool {
        guard PublicShareShown(stored: share.shownSnapshot) != nil else {
            return share.removalCheckOwed || share.removalOwed || !localChanges(of: share).isEmpty
        }
        return deletedHere(everyDoseOf: share)
    }

    /// Whether every dose `share` shows is known deleted: here, or by sync's tombstone.
    private static func deletedHere(everyDoseOf share: PublishedShare) -> Bool {
        guard let doses = PublicShareShown(stored: share.shownSnapshot)?.doseIDs, !doses.isEmpty else { return false }
        return Set(doses).isSubset(of: localChanges(of: share))
    }

    /// Records that `page` may be what the server of row `rowID` shows, after a send with no
    /// answer either way. The digest goes with it, so the next pass sends again.
    private func attempted(_ page: PublicShareShown, by rowID: UUID, in context: ModelContext) {
        guard let row = Self.row(rowID, in: context), row.state == .live else { return }
        row.attemptedRecords = Self.encode(Self.attempted(of: row).union(page.doseIDs + page.noteIDs))
        row.contentDigest = nil
        try? save(context)
    }

    /// ``PublishedShare/attemptedRecords`` of `share`.
    static func attempted(of share: PublishedShare) -> Set<UUID> {
        share.attemptedRecords.flatMap { try? JSONDecoder().decode(Set<UUID>.self, from: $0) } ?? []
    }

    /// ``PublishedShare/localChanges`` of `share`.
    static func localChanges(of share: PublishedShare) -> Set<UUID> {
        share.localChanges.flatMap { try? JSONDecoder().decode(Set<UUID>.self, from: $0) } ?? []
    }

    private static func encode(_ ids: Set<UUID>) -> Data? {
        ids.isEmpty ? nil : try? JSONEncoder().encode(ids.sorted { $0.uuidString < $1.uuidString })
    }

    private func followSessions(
        _ following: [PublishedShare], in context: ModelContext, journal: UUID, now: Date,
        pass: inout LivePass,
    ) async {
        guard !following.isEmpty else { return }
        await SubstanceStore.loaded()
        for share in following.sorted(by: { $0.createdAt < $1.createdAt }) {
            let rowID = share.id
            do {
                let sent = try await upload(
                    share, options: .init(share), lifetime: .unchanged, always: false, mark: followMark(share),
                    journal: journal, in: context, now: now,
                )
                if sent == .stale { pass.passAgain = true }
                if Self.row(rowID, in: context)?.autoUpdateWhileLive == true { pass.isFollowing = true }
            } catch PublicShareFailure.nothingToPublish {
                // The session lost every dose the link shows while the link promised to follow
                // it, or lost the session with them. Only a deletion says so, here or by sync's
                // tombstone: a session sync is still filling in looks empty too.
                if Self.mustRevoke(share) {
                    await revoke(share, in: context)
                } else {
                    pass.isFollowing = true
                }
            } catch PublicShareFailure.linkGone {
                continue
            } catch PublicShareFailure.server(.rateLimited), PublicShareFailure.server(.unavailable) {
                // The server asked for a pause: the rest waits for the next pass too.
                pass.isFollowing = true
                break
            } catch {
                pass.isFollowing = true
            }
        }
    }

    /// Re-seals each of `links` that lost something it shows (``PublicShareShown/taken(by:options:relabel:)``)
    /// on the server it is held by. A link that does not follow its session is sent what it showed
    /// less what was taken away (``PublicShareShown/removing(_:)``): nothing is read from the
    /// session but what is gone, so nothing added or changed since reaches a snapshot. A link
    /// that follows its session on a server this device does not use is sent the session. Each
    /// keeps its own options and lifetime. A link left with no dose is revoked.
    ///
    /// Only a link a save on this device marked is compared (``watch(_:)``), since what sync has
    /// not yet brought would look taken away; the device that made the change sends it. Every
    /// marked link is compared, and each removal recorded on its row, before the first is sent,
    /// so one the server holds back stays owed and goes out on a later pass.
    private func passRemovals(
        _ links: [PublishedShare], in context: ModelContext, journal: UUID, now: Date, pass: inout LivePass,
    ) async {
        let marked = links.filter { $0.removalCheckOwed || $0.removalOwed }.sorted { $0.createdAt < $1.createdAt }
        guard !marked.isEmpty else { return }
        await SubstanceStore.loaded()
        guard shows(journal) else { return }
        var emptied: [PublishedShare] = []
        var owed: [PublishedShare] = []
        for share in marked where share.state == .live {
            guard !share.hasEnded(by: now) else {
                share.removalCheckOwed = false
                continue
            }
            guard let shown = PublicShareShown(stored: share.shownSnapshot) else {
                if Self.mustRevoke(share) { emptied.append(share) }
                share.removalCheckOwed = false
                continue
            }
            guard let session = Self.session(share.sessionID, in: context) else {
                // Gone with every dose the link showed: deleted. Otherwise the session may be
                // one sync has not brought yet, and the check waits for it.
                if Self.deletedHere(everyDoseOf: share) {
                    share.removalCheckOwed = false
                    emptied.append(share)
                }
                continue
            }
            share.removalCheckOwed = false
            let removal = shown.taken(by: session, options: .init(share), gone: Self.localChanges(of: share))
            guard !removal.isEmpty || !Self.attempted(of: share).isEmpty else {
                share.removalOwed = false
                share.localChanges = nil
                continue
            }
            share.removalOwed = true
            removalMarks[share.id, default: 0] += 1
            if !share.autoUpdateWhileLive, shown.removing(removal) == nil {
                // Nothing the link showed is left in the session.
                emptied.append(share)
            } else {
                owed.append(share)
            }
        }
        // Marked in the same save that clears their checks, so a quit before the requests leaves
        // each deletion owed.
        for share in emptied {
            share.state = .revoking
            share.autoUpdateWhileLive = false
        }
        if !emptied.isEmpty { revision += 1 }
        try? save(context)
        for share in emptied {
            await revoke(share, in: context)
        }
        // Each is worked out again from its row as it is sent, so a removal found while an
        // earlier one was sent goes out in full.
        for share in owed {
            do {
                let sent = try await upload(
                    share, options: .init(share), lifetime: .unchanged, always: false, removal: true, mark: followMark(share),
                    journal: journal, in: context, now: now,
                )
                if sent == .stale { pass.passAgain = true }
            } catch PublicShareFailure.nothingToPublish {
                // A link that follows its session is sent the session, which looks empty while
                // sync fills it in: only a deletion on this device empties it.
                if Self.deletedHere(everyDoseOf: share)
                    || !share.autoUpdateWhileLive && Self.session(share.sessionID, in: context) != nil {
                    await revoke(share, in: context)
                }
            } catch PublicShareFailure.linkGone {
                continue
            } catch PublicShareFailure.server(.rateLimited), PublicShareFailure.server(.unavailable) {
                pass.isFollowing = true
                break
            } catch {
                // Owed still: a later pass sends it.
                pass.isFollowing = true
            }
        }
    }

    // MARK: Building

    private struct Prepared {
        let frame: Data
        let digest: Data
    }

    /// The snapshot as the padded frame a link seals, with its digest.
    private static func prepare(_ snapshot: PublicSessionSnapshot) throws -> Prepared {
        do {
            let deflated = try PublicShareWire.deflate(snapshot.encoded())
            return try Prepared(frame: PublicShareWire.frame(deflated), digest: snapshot.contentDigest())
        } catch let PublicShareWire.WireError.tooLarge(deflatedBytes) {
            throw PublicShareFailure.tooLarge(PublicShareTooLarge(
                bytesOver: deflatedBytes - PublicShareWire.maxDeflatedBytes, savings: [],
            ))
        } catch {
            throw PublicShareFailure.storage
        }
    }

    /// `tooLarge` with what each option that is on would save, measured by building the session
    /// without it.
    private static func detail(
        _ tooLarge: PublicShareTooLarge, session: Session, options: PublicSessionSnapshotBuilder.Options,
        in context: ModelContext, now: Date,
    ) -> PublicShareTooLarge {
        let size = tooLarge.bytesOver + PublicShareWire.maxDeflatedBytes
        let colors = colors(in: context)
        let savings = PublicShareTooLarge.Option.allCases.compactMap { option -> PublicShareTooLarge.Saving? in
            var without = options
            switch option {
            case .notes:
                guard options.includeNotes else { return nil }
                without.includeNotes = false
            case .backgroundMeds:
                guard options.includeBackgroundMeds else { return nil }
                without.includeBackgroundMeds = false
            case .heartRate:
                guard options.includeHeartRate, options.includeNotes else { return nil }
                without.includeHeartRate = false
            }
            let smaller = PublicSessionSnapshotBuilder.build(session: session, options: without, colors: colors, now: now)
                .flatMap { try? PublicShareWire.deflate($0.encoded()).count } ?? 0
            guard smaller < size else { return nil }
            return PublicShareTooLarge.Saving(
                option: option, bytes: size - smaller, fits: smaller <= PublicShareWire.maxDeflatedBytes,
            )
        }
        return PublicShareTooLarge(bytesOver: tooLarge.bytesOver, savings: savings.sorted { $0.bytes > $1.bytes })
    }

    private static func write(_ options: PublicSessionSnapshotBuilder.Options, to share: PublishedShare) {
        share.timeMode = options.timeMode
        share.includeNotes = options.includeNotes
        share.includeBackgroundMeds = options.includeBackgroundMeds
        share.includeHeartRate = options.includeHeartRate
        switch options.title {
        case .session:
            share.titleMode = .session
            share.customTitle = nil
        case let .custom(title):
            share.titleMode = .custom
            share.customTitle = title
        case .omitted:
            share.titleMode = .omitted
            share.customTitle = nil
        }
    }

    // MARK: Rows

    private func client(_ server: PublicShareServer) -> PublicShareClient {
        PublicShareClient(server: server, session: session)
    }

    private func save(_ context: ModelContext) throws {
        do {
            try context.save()
        } catch {
            throw PublicShareFailure.storage
        }
        revision += 1
    }

    /// Runs a request and gives its failure as a ``PublicShareFailure``. A cancellation stays
    /// one.
    private static func mapped<Value: Sendable>(_ request: () async throws -> Value) async throws -> Value {
        do {
            return try await request()
        } catch let error as PublicShareError {
            throw PublicShareFailure.server(error)
        } catch let error as PublicShareWire.WireError {
            log.error("A public link could not be sealed: \(String(describing: error), privacy: .public)")
            throw PublicShareFailure.storage
        }
    }

    private static func rows(in context: ModelContext) -> [PublishedShare] {
        (try? context.fetch(FetchDescriptor<PublishedShare>())) ?? []
    }

    private static func row(_ id: UUID, in context: ModelContext) -> PublishedShare? {
        rows(in: context).first { $0.id == id }
    }

    /// The row a session shows: the one created last, by id between two of the same instant,
    /// so every device picks the same one.
    private static func newest(_ rows: [PublishedShare]) -> PublishedShare? {
        rows.max { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    private static func session(_ id: UUID, in context: ModelContext) -> Session? {
        let descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.first
    }

    private static func colors(in context: ModelContext) -> [SubstanceColor] {
        (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
    }
}

/// A journal whose saves are watched, held without keeping it open.
private struct WeakContext {
    weak var value: ModelContext?
}

private nonisolated extension PublicShareError {
    /// Whether the server may have taken the request though it did not say so: no answer came,
    /// or one that proves nothing was refused.
    var mayHaveStored: Bool {
        switch self {
        case .noAnswer, .unavailable, .notShareServer: true
        case let .refused(status): status >= 500
        case .gone, .unauthorized, .tooLarge, .rateLimited, .idTaken, .proofOfWork, .certificate: false
        }
    }
}
