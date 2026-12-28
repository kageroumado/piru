import Foundation
import SwiftData

/// Whose journal a quick log writes into: the profile on screen, or someone
/// picked with the For chip for this one log. Either way the doses go through
/// the one batch path, ``DoseLogService/logBatch(_:colors:in:beforeSave:deferredBookkeeping:)``;
/// for someone else it runs pinned to their profile, so their store, their
/// reminders and their inventory take the dose, and the live session and Live
/// Activity on screen never do.
@MainActor
struct DoseRecipient {
    let profileID: UUID
    let context: ModelContext
    /// The recipient's substance colors, for minting a first-time substance's row.
    let colors: [SubstanceColor]
    /// The recipient's own recent doses, which their dose notifications weigh.
    let recentEntries: [DoseEntry]
    let isActive: Bool
    /// The profiles the recipient is one of, which say whether a linked profile joins the live
    /// session's audience.
    var directory: ProfileDirectory = .shared

    /// How far back another profile's doses are read, as the quick log reads
    /// the active profile's (``QuickLogContentModel/recentEntriesSpan``).
    private static let recentWindow = QuickLogContentModel.recentEntriesSpan

    /// The profile on screen, with the quick log's own snapshots.
    static func active(context: ModelContext, colors: [SubstanceColor], recentEntries: [DoseEntry]) -> DoseRecipient {
        DoseRecipient(
            profileID: ProfileScope.currentID,
            context: context,
            colors: colors,
            recentEntries: recentEntries,
            isActive: true,
        )
    }

    /// Someone else's journal, opened for writing, or `nil` for an unknown
    /// profile, the active one, or any while the demo journal shows: its doses
    /// stay in the demo.
    static func other(_ id: UUID, directory: ProfileDirectory = .shared) -> DoseRecipient? {
        guard !directory.showsDemo, id != directory.activeProfileID,
              let container = directory.container(for: id, writable: true) else { return nil }
        let context = container.mainContext
        return DoseRecipient(
            profileID: id,
            context: context,
            colors: (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? [],
            recentEntries: recentDoses(in: context),
            isActive: false,
            directory: directory,
        )
    }

    /// Someone else's doses from the last week, newest first, read without
    /// opening their store for writing: what the tray's interaction check
    /// weighs a dose for them against. Empty for an unknown profile.
    static func recentDoses(of id: UUID, directory: ProfileDirectory = .shared) -> [DoseEntry] {
        guard let container = directory.container(for: id, writable: false) else { return [] }
        return recentDoses(in: container.mainContext)
    }

    private static func recentDoses(in context: ModelContext) -> [DoseEntry] {
        let cutoff = Date.now.addingTimeInterval(-recentWindow)
        let recent = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.timestamp >= cutoff },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
        )
        return (try? context.fetch(recent)) ?? []
    }

    /// Logs `batch` into this journal. For someone else, the sessions their
    /// doses join or open are linked to `liveSession` (the active profile's
    /// running session, if any) as one shared experience, and a linked profile
    /// joins the live session's audience (``SessionAudience``), so the session
    /// is shared with them under Only Sessions with them by either route.
    ///
    /// `together`, the With chip's people, are marked in the sessions the active profile's doses
    /// join, which shares those sessions with them as Add People does.
    func log(
        _ batch: [(entry: DoseEntry, substance: Substance?)],
        liveSession: Session?,
        together: Set<UUID> = [],
        beforeSave: @escaping () -> Void = {},
        deferredBookkeeping: @escaping @MainActor () -> Void = {},
    ) {
        let commit = {
            DoseLogService.shared.logBatch(
                batch,
                colors: colors,
                in: context,
                beforeSave: {
                    beforeSave()
                    if isActive, !directory.showsDemo {
                        markTogether(together, in: batch.compactMap(\.entry.session))
                    }
                    if !isActive, let liveSession {
                        SharedExperienceLink.link(
                            batch.compactMap(\.entry.session),
                            to: liveSession,
                            adopting: directory.person(id: profileID) == nil,
                        )
                    }
                },
                deferredBookkeeping: deferredBookkeeping,
            )
        }
        guard !isActive else {
            commit()
            // The batch's one save carried the marks; the shared graph and the Journal's marks re-read.
            if !together.isEmpty { SharedExperienceStore.shared.invalidate() }
            return
        }
        ProfileScope.$pinned.withValue(profileID, operation: commit)
        guard let liveSession else { return }
        if SessionAudience.canHold(profileID, directory: directory) {
            SessionAudience.mark(profileID, in: liveSession, directory: directory)
        }
        // The link and the audience set on the live session live in the active
        // store, which the commit above did not save.
        try? SessionAudience.save(liveSession, directory: directory)
    }

    /// Marks `people` in each of `sessions`, for the batch's save to commit.
    private func markTogether(_ people: Set<UUID>, in sessions: [Session]) {
        for session in Set(sessions) {
            for person in people {
                SessionAudience.mark(person, in: session, directory: directory)
            }
        }
    }
}

/// Sessions in different profiles' stores that are one shared experience
/// carry the same `Session.sharedExperienceID`.
@MainActor
enum SharedExperienceLink {
    /// Joins `sessions` to `live`: they take its shared experience, which is
    /// minted when it has none yet, or taken from one of them when `adopting`.
    /// A session already part of another shared experience keeps that one.
    ///
    /// Never adopt from a linked person's journal: their id also marks sessions
    /// of people the owner never chose, and the owner's session would sync to them.
    static func link(_ sessions: [Session], to live: Session, adopting: Bool) {
        guard !sessions.isEmpty else { return }
        let theirs = adopting ? sessions.lazy.compactMap(\.sharedExperienceID).first : nil
        let shared = live.sharedExperienceID ?? theirs ?? UUID()
        if live.sharedExperienceID == nil { live.sharedExperienceID = shared }
        for session in sessions where session.sharedExperienceID == nil {
            session.sharedExperienceID = shared
        }
    }
}
