import Foundation
import SwiftData

/// One public web link to a session: where it is hosted, the key that opens it, the token that
/// lets this journal's devices replace or delete it, and what the owner chose to publish.
///
/// ``shareID``, ``host``, ``keyData`` and ``manageTokenData`` are written when the row is made
/// and never changed, so a merge between two devices can never pair one link's id with another
/// link's key. A session may have several rows: the newest ``State/live`` one is its link, and
/// an older one is revoked.
@Model
final class PublishedShare {
    /// Whether the link is up, or waiting for the server to confirm it is gone.
    nonisolated enum State: String, Codable, CaseIterable, Sendable {
        case live
        /// The owner deleted the link, its session, or everything. The row stays until the
        /// server answers that the link is gone.
        case revoking
    }

    /// How a viewer reads the session's times.
    nonisolated enum TimeMode: String, Codable, CaseIterable, Sendable {
        /// Time since the first dose, with no date.
        case relative
        /// Clock times, which lets a viewer see where "now" is in a live session.
        case clock
    }

    /// What the link shows as the session's title.
    nonisolated enum TitleMode: String, Codable, CaseIterable, Sendable {
        /// The session's own title, as it reads at each update.
        case session
        /// ``PublishedShare/customTitle``.
        case custom
        /// No title.
        case omitted
    }

    var id: UUID = UUID()
    /// The session the link shows. A plain id, since a session's row can be deleted while its
    /// link is still being revoked.
    var sessionID: UUID = UUID()
    /// The link's id on the server: 16 base64url characters.
    var shareID: String = ""
    /// The server that holds the link, as ``PublicShareHost`` names one.
    var host: String = ""
    /// The 32-byte AES-256-GCM key in the link's fragment.
    var keyData: Data = Data()
    /// The 32-byte token whose hash the server keeps; it authorizes an update or a delete.
    var manageTokenData: Data = Data()
    var stateRaw: String = "live"
    var createdAt: Date = Date.distantPast
    /// When one of this journal's devices last uploaded a snapshot for this link, by that
    /// device's clock.
    var updatedAt: Date = Date.distantPast
    /// When the server drops the link, as the server named it: a whole UTC hour. `nil` for one
    /// that stays while it is viewed.
    var expiresAt: Date?
    var timeModeRaw: String = "relative"
    var includeNotes: Bool = false
    var includeBackgroundMeds: Bool = false
    var includeHeartRate: Bool = false
    /// Whether edits made while the session is live are uploaded as they happen.
    var autoUpdateWhileLive: Bool = false
    var titleModeRaw: String = "session"
    /// The title the owner typed for the link, read when ``titleMode`` is ``TitleMode/custom``.
    var customTitle: String?
    /// SHA-256 of the snapshot the server holds, with its publication hour left out, so an
    /// update with nothing new to show is not uploaded.
    var contentDigest: Data?
    /// The snapshot the server holds, as it was sealed, with the record behind each dose and
    /// note (``PublicShareShown``). A removal is taken out of this, never rebuilt from the
    /// session, so nothing added or changed since reaches a snapshot link.
    var shownSnapshot: Data?
    /// A removal this device found is still to be uploaded. Kept on this device alone; the
    /// device that made the removal sends it.
    var removalOwed: Bool = false
    /// An edit made on this device may have taken something from the session: the link is
    /// compared with it on the next pass. Set in the save that made the edit. Kept on this
    /// device alone.
    var removalCheckOwed: Bool = false
    /// The doses and notes of the link's session known deleted or changed since the link was
    /// last sent, by id (JSON): by this device, or deleted on another as sync's tombstone says.
    /// Only these can be taken off it as gone, since a record sync has not brought yet looks
    /// gone too. Set in the save that made the edit or the merge that brought the tombstone, and
    /// cut to what the server may show after each send. Kept on this device alone.
    var localChanges: Data?
    /// The dose and note ids of pages sent without an answer that proves the server refused
    /// them (a timeout, a lost connection, a server error), by id (JSON): the server may show
    /// any of them. Cleared by the next send the server confirms. Kept on this device alone.
    var attemptedRecords: Data?

    /// An unreadable state reads as ``State/revoking``: a row this build cannot place is never
    /// shown as a working link.
    var state: State {
        get { State(rawValue: stateRaw) ?? .revoking }
        set { stateRaw = newValue.rawValue }
    }

    var timeMode: TimeMode {
        get { TimeMode(rawValue: timeModeRaw) ?? .relative }
        set { timeModeRaw = newValue.rawValue }
    }

    /// An unreadable choice reads as ``TitleMode/omitted``, the one that publishes least.
    var titleMode: TitleMode {
        get { TitleMode(rawValue: titleModeRaw) ?? .omitted }
        set { titleModeRaw = newValue.rawValue }
    }

    init(
        id: UUID = UUID(),
        sessionID: UUID,
        shareID: String,
        host: String,
        keyData: Data,
        manageTokenData: Data,
        state: State = .live,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        expiresAt: Date? = nil,
        timeMode: TimeMode = .relative,
        includeNotes: Bool = false,
        includeBackgroundMeds: Bool = false,
        includeHeartRate: Bool = false,
        autoUpdateWhileLive: Bool = false,
        titleMode: TitleMode = .session,
        customTitle: String? = nil,
        contentDigest: Data? = nil,
        shownSnapshot: Data? = nil,
    ) {
        self.id = id
        self.sessionID = sessionID
        self.shareID = shareID
        self.host = host
        self.keyData = keyData
        self.manageTokenData = manageTokenData
        stateRaw = state.rawValue
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.expiresAt = expiresAt
        timeModeRaw = timeMode.rawValue
        self.includeNotes = includeNotes
        self.includeBackgroundMeds = includeBackgroundMeds
        self.includeHeartRate = includeHeartRate
        self.autoUpdateWhileLive = autoUpdateWhileLive
        titleModeRaw = titleMode.rawValue
        self.customTitle = customTitle
        self.contentDigest = contentDigest
        self.shownSnapshot = shownSnapshot
    }
}
