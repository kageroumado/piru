import Foundation
import SwiftData

/// The choices for a new public link, what they would publish, and the attempt to publish it.
@Observable
final class PublicShareDraft {
    var timeMode: PublishedShare.TimeMode = .relative
    var showsTitle = true
    var includeNotes = false
    var includeHeartRate = false
    var includeBackgroundMeds = false
    var autoUpdate = true
    var lifetime: PublicLinkLifetime = .week

    /// What the link would show, `nil` before the first build and when it would show nothing.
    private(set) var preview: PublicSharePreview?
    private(set) var hasPreview = false
    /// The offline link for the same choices, `nil` when the session is too long for one.
    private(set) var offlineLink: URL?
    private(set) var resolution: PublicShareHost.Resolution = .unknown
    private(set) var problem: PublicLinkProblem?
    private(set) var isPublishing = false
    /// Moves each time the screen shows again, so where links go is read again after Settings.
    private(set) var visits = 0
    @ObservationIgnored private var hasAppeared = false

    var options: PublicSessionSnapshotBuilder.Options {
        PublicSessionSnapshotBuilder.Options(
            timeMode: timeMode,
            includeNotes: includeNotes,
            includeBackgroundMeds: includeBackgroundMeds,
            includeHeartRate: includeNotes && includeHeartRate,
            autoUpdate: autoUpdate,
            title: showsTitle ? .session : .omitted,
        )
    }

    struct RefreshKey: Equatable {
        let options: PublicSessionSnapshotBuilder.Options
        let visits: Int
    }

    /// What the preview is built from.
    var refreshKey: RefreshKey {
        RefreshKey(options: options, visits: visits)
    }

    var offer: PublicLinkOffer {
        PublicLinkOffer.make(resolution: resolution, problem: problem, offlineLinkFits: offlineLink != nil)
    }

    /// The screen showed. Every showing after the first reads the share server again.
    func appeared() {
        if hasAppeared { visits += 1 }
        hasAppeared = true
    }

    /// Builds what the link would show under the current choices, and the offline link.
    func refresh(session: Session, in context: ModelContext) async {
        let service = PublicShareService.shared
        resolution = service.resolution
        problem = nil
        await SubstanceStore.shared.ensureAllLoaded()
        guard !Task.isCancelled else { return }
        let options = options
        preview = service.preview(session: session, options: options, in: context)
        offlineLink = service.offlineLink(session: session, options: options, in: context)
        hasPreview = true
    }

    /// Creates the link. `true` once it exists.
    func publish(session: Session, in context: ModelContext) async -> Bool {
        guard !isPublishing else { return false }
        isPublishing = true
        problem = nil
        defer { isPublishing = false }
        do {
            try await PublicShareService.shared.publish(
                session: session, options: options, lifetime: lifetime.lifetime, in: context,
            )
            return true
        } catch {
            problem = PublicLinkProblem(error)
            resolution = PublicShareService.shared.resolution
            return false
        }
    }
}
