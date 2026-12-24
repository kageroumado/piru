import Foundation
import SwiftData

/// A *session*: a set of `DoseEntry`s grouped by temporal proximity — the
/// Journal's primary organizing unit, replacing calendar-day bucketing.
///
/// A session is decided at log time by ``SessionClustering`` and persisted; it
/// is never silently re-clustered afterwards. The user owns it from then on via
/// merge / split / reassign. A lone dose (including a single daily medication)
/// is a session of one — the model is uniform, with no special-casing.
///
/// SwiftData `@Model` shared across the main Piru app, the Home Screen widget
/// (`PiruWidget`), and the Lock Screen Live Activity extension
/// (`PiruLiveActivityExtension`), like the other models in `Shared/`.
///
/// ## Maintenance sessions
/// A session whose doses are *all* background medications
/// (``DoseEntry/isBackgroundMed``) is a *maintenance* session — it renders as a
/// compact "Medications" row rather than a full timeline card. This is derived
/// (``isMaintenance``), not stored, so it stays correct as doses move.
///
/// ## CloudKit
/// Like the rest of the schema, this is opened with `cloudKitDatabase: .none`
/// (see `StoreRecovery.openContainer(at:)`), so the `.unique` `id` and the non-optional
/// `startDate` are fine. The ``doses`` relationship is optional with an explicit
/// inverse (``DoseEntry/session``) and a `.nullify` delete rule, so deleting a
/// session never deletes its doses — they simply become unassigned.
@Model
final class Session {
    // `startDate` drives every chronological session list and the journal's day-grouping/windowed
    // load, and `lastDoseDate` bounds `SessionService.assignSession`'s candidate fetch, so both are
    // indexed. `id` is already `@Attribute(.unique)` (an implicit index), so it needs no explicit one.
    #Index<Session>([\.startDate], [\.lastDoseDate])

    /// Stable identifier for routing and deep links (`PersistentIdentifier`
    /// isn't URL-stable). Unique; safe because CloudKit mirroring is disabled.
    @Attribute(.unique) var id: UUID

    /// Denormalized first-dose timestamp, cached for cheap sorting and
    /// day-header grouping. Keep in sync via ``refreshDoseBounds()`` whenever the
    /// earliest dose changes (insert / delete / time-edit / reassign).
    var startDate: Date

    /// Denormalized last-dose timestamp. Together with ``startDate`` it bounds
    /// `SessionService.assignSession`'s candidate fetch, so week-spanning merged
    /// sessions stay visible to in-span placement without fetching every session.
    /// It only ever *bounds the fetch* — placement re-derives the true span from
    /// the doses — so a stale value can over-fetch but never misplace, and `nil`
    /// (a row predating the field) is always fetched and self-heals via
    /// `SessionService.ensureSessionsPopulated`. Keep in sync via
    /// ``refreshDoseBounds()`` on every mutation class that can change the latest
    /// dose: dose insert, dose delete, timestamp edit, and merge / split /
    /// move / reassign.
    var lastDoseDate: Date?

    /// Optional user-authored session title (e.g. "Festival Saturday").
    var title: String?

    /// The session's summary text. Mirrors the `.summary` ``SessionNote`` (kept
    /// in step by ``SessionNoteService``) so every reader of this field keeps
    /// working while the timeline notes are the primary record.
    var note: String?

    /// The doses in this session. Optional relationship with an explicit inverse
    /// and `.nullify` rule — deleting the session never deletes the doses.
    @Relationship(deleteRule: .nullify, inverse: \DoseEntry.session)
    var doses: [DoseEntry]?

    /// Timestamped observations (see ``SessionNote``). Cascade: a note has no
    /// meaning outside its session.
    @Relationship(deleteRule: .cascade, inverse: \SessionNote.session)
    var notes: [SessionNote]?

    /// Which check-in schedule this session runs, as
    /// ``CheckInScheduler/Cadence/storedMinutes``. `nil` = off, the default.
    /// A positive value is an interval; the two sentinels are `0` (the fixed
    /// T+30 m / 1 h / 2 h / 4 h / 6 h ladder) and `-1` (the times in
    /// ``checkInOffsetMinutes``).
    var checkInIntervalMinutes: Double?

    /// Custom check-in times, in minutes after the session's latest dose. Read
    /// only while ``checkInIntervalMinutes`` holds the custom sentinel; JSON in
    /// a blob, like every other list on a model here.
    var checkInOffsetsData: Data = Data()

    /// ``checkInOffsetsData`` as minutes — ascending, unique, positive.
    var checkInOffsetMinutes: [Int] {
        get { (try? JSONDecoder().decode([Int].self, from: checkInOffsetsData)) ?? [] }
        set { checkInOffsetsData = (try? JSONEncoder().encode(CheckInOffsets.normalized(newValue))) ?? Data() }
    }

    /// Set once the check-in offer has been shown for this session (accepted or
    /// dismissed), so it is offered exactly once.
    var checkInOffered: Bool = false

    /// `true` while the check-in schedule is the app's own pick (the
    /// ``CheckInLadder`` suggestion, or the hourly run it falls back to), so
    /// every dose added to the session recomputes it. `false` once the person
    /// chose or edited the times, which a new dose then never overwrites.
    ///
    /// Defaults to `false` so a row from before the field keeps whatever times
    /// it holds: the store cannot tell a suggested list from a hand-built one.
    var checkInFollowsDoses: Bool = false

    /// Links this session to sessions in other profiles' stores that are one
    /// shared experience: every session with the same id, in any profile, is
    /// the same night out. `nil` for a session only this profile had.
    var sharedExperienceID: UUID?

    /// The linked people the owner shared this session with (``SessionAudienceMember``).
    /// Cascade: an audience has no meaning outside its session.
    @Relationship(deleteRule: .cascade, inverse: \SessionAudienceMember.session)
    var audience: [SessionAudienceMember]?

    init(id: UUID = UUID(), startDate: Date, title: String? = nil, note: String? = nil) {
        self.id = id
        self.startDate = startDate
        lastDoseDate = startDate
        self.title = title
        self.note = note
    }

    /// The session's live doses in ascending time order (the relationship array
    /// is unordered). A dose deleted in the context stays in the relationship
    /// until the deletion is processed, and reading any of its properties traps,
    /// so it is left out before the sort reads its timestamp.
    var orderedDoses: [DoseEntry] {
        (doses ?? []).filter { !$0.isDeleted }.sorted { $0.timestamp < $1.timestamp }
    }

    /// The session's notes in ascending time order (the relationship array is
    /// unordered). A note deleted in the context is left out for the reason a
    /// deleted dose is.
    var orderedNotes: [SessionNote] {
        (notes ?? []).filter { !$0.isDeleted }.sorted { $0.timestamp < $1.timestamp }
    }

    /// `true` when every dose is a background medication, so the session should
    /// render as a compact maintenance row. An empty session is not maintenance.
    var isMaintenance: Bool {
        let doses = doses ?? []
        return !doses.isEmpty && doses.allSatisfy(\.isBackgroundMed)
    }

    /// Recompute ``startDate`` and ``lastDoseDate`` from the current doses in
    /// one pass. Call after any membership or timestamp change. Leaves both
    /// untouched if the session is (transiently) empty so a soon-to-be-deleted
    /// session doesn't jump to `distantPast`. Skips doses already marked
    /// deleted — the relationship still contains them until the context
    /// processes the deletion, and the delete sites refresh before that.
    func refreshDoseBounds() {
        let live = (doses ?? []).filter { !$0.isDeleted }
        guard let first = live.first else { return }
        var earliest = first.timestamp
        var latest = max(first.timestamp, first.endTime ?? first.timestamp)
        for dose in live.dropFirst() {
            if dose.timestamp < earliest { earliest = dose.timestamp }
            let doseEnd = max(dose.timestamp, dose.endTime ?? dose.timestamp)
            if doseEnd > latest { latest = doseEnd }
        }
        startDate = earliest
        lastDoseDate = latest
    }
}
