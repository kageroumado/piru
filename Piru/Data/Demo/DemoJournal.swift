import Foundation
import os
import SwiftData

extension ModelContainer {
    /// Whether this is the demo journal (``DemoJournal``): an in-memory store
    /// of made-up weeks the guided tour shows in place of the person's own.
    nonisolated var isDemoJournal: Bool {
        configurations.contains { $0.name == DemoJournal.storeName }
    }

    /// Whether nothing derived from this store may leave the process: it is
    /// the launch's in-memory stand-in for a journal that would not open
    /// (``isLaunchFallback``), or the demo journal. The automatic backup,
    /// sync, the Watch and the reminder schedule hold off while it is open.
    var staysInProcess: Bool {
        isLaunchFallback || isDemoJournal
    }
}

/// The demo journal: weeks of one kind of person's log, seeded into memory and
/// shown in place of the person's own journal while the guided tour runs and
/// while they look around after it.
///
/// The person's own store stays open underneath
/// (``ProfileDirectory/journalContainer``): sync, sharing, backups, the
/// Watch, the widgets and the reminders keep to it, and nothing in the demo
/// is written anywhere but memory. Leaving binds the own store back, and a
/// quit leaves nothing behind: whether the demo shows is never stored.
@Observable
@MainActor
final class DemoJournal {
    static let shared = DemoJournal()

    /// The demo store's configuration name, which is how a container is told
    /// for the demo journal (``ModelContainer/isDemoJournal``).
    nonisolated static let storeName = "PiruDemoJournal"

    enum Phase: Equatable {
        case off
        /// Asked for, and seeding: the first run's cover is closing.
        case opening(OnboardingAudienceProfile)
        case showing(OnboardingAudienceProfile)
    }

    private(set) var phase = Phase.off
    /// Whether leaving the demo ends the first run.
    private(set) var isFirstRun = false
    @ObservationIgnored private var container: ModelContainer?
    /// A demo store seeded ahead of ``open(directory:navigator:)``, so the
    /// journal changes the moment the first run's cover closes.
    @ObservationIgnored private var prepared: (profile: OnboardingAudienceProfile, container: ModelContainer)?

    private static let log = Logger(subsystem: "glass.kagerou.piru", category: "demo")

    private init() {}

    var isShowing: Bool {
        if case .showing = phase { true } else { false }
    }

    var isOff: Bool {
        phase == .off
    }

    /// Whose weeks the demo shows, while it is asked for or showing.
    var profile: OnboardingAudienceProfile? {
        switch phase {
        case .off: nil
        case let .opening(profile), let .showing(profile): profile
        }
    }

    /// Asks for the demo. It opens with ``open(directory:navigator:)``, once
    /// whatever covers the app (the first run) is gone.
    func request(_ profile: OnboardingAudienceProfile, firstRun: Bool) {
        guard isOff else { return }
        isFirstRun = firstRun
        phase = .opening(profile)
    }

    /// Seeds a demo journal for `profile` ahead of showing it.
    func prepare(_ profile: OnboardingAudienceProfile) async {
        await SubstanceStore.shared.ensureAllLoaded()
        guard prepared?.profile != profile else { return }
        do {
            let demo = try Self.makeContainer()
            DemoJournalSeeder.seed(profile.persona, in: demo.mainContext, now: .now)
            prepared = (profile, demo)
        } catch {
            Self.log.error("Demo journal store failed to open: \(error, privacy: .public)")
        }
    }

    /// Shows the demo journal in place of the active profile's store, seeding
    /// it first unless ``prepare(_:)`` did, and starts the tour.
    func open(directory: ProfileDirectory = .shared, navigator: AppNavigator = .shared) async {
        guard case let .opening(profile) = phase else { return }
        await prepare(profile)
        guard case .opening = phase, directory.openedActiveContainer != nil,
              let demo = prepared?.container, prepared?.profile == profile
        else {
            Self.log.error("Demo journal not opened")
            endFirstRunIfNeeded()
            reset()
            return
        }
        prepared = nil
        container = demo
        // Before the store changes hands: the Live Activity, the reminders and
        // the inbox read this to keep to the person's own journal.
        phase = .showing(profile)
        LiveActivityManager.shared.holdForDemo()
        ActiveSessionManager.shared.clearSession()
        navigator.dismissAll()
        navigator.resetAllPaths()
        directory.showDemo(demo)
        Self.bind(demo)
        ActiveSessionManager.shared.recoverSession(container: demo)
        navigator.select(TabLayoutStore.shared.layout.accessoryHome)
        GuidedTour.shared.start(profile)
        Self.log.notice("Demo journal opened: \(profile.persona.rawValue, privacy: .public)")
    }

    /// Puts the person's own journal back: Start My Journal, the tour's Skip,
    /// or a link or reminder that has to open in it. Leaving the first run's
    /// demo ends the first run, offers My Meds setup when it applies, and
    /// presents the one-time Piru Pro offer for free-tier users.
    func leave(directory: ProfileDirectory = .shared, navigator: AppNavigator = .shared, offerPro: Bool = true) {
        guard !isOff else { return }
        Self.log.notice("Demo journal left")
        guard isShowing else {
            endFirstRunIfNeeded()
            reset()
            return
        }
        let profile = profile
        let firstRun = isFirstRun
        GuidedTour.shared.stop()
        endFirstRunIfNeeded()
        navigator.dismissAll()
        navigator.resetAllPaths()
        ActiveSessionManager.shared.clearSession()
        let own = directory.hideDemo()
        reset()
        guard let own else { return }
        Self.bind(own)
        // Its recovery re-arms the person's own Live Activity.
        ActiveSessionManager.shared.recoverSession(container: own)
        ShareInbox.shared.openHeld()
        if firstRun, let profile {
            FirstRunHandoff.shared.offerSetup(for: profile, in: own)
        }
        #if !os(Android)
            let isScreenshotTour: Bool = {
                #if DEBUG
                    ScreenshotTour.isRequested
                #else
                    false
                #endif
            }()
            if offerPro, Self.shouldOfferProOnLeave(
                firstRun: firstRun,
                standing: PiruClub.standing,
                alreadyShown: Defaults[.proDemoOfferShown],
                screenshotTour: isScreenshotTour,
            ) {
                if FirstRunHandoff.shared.setupKind != nil {
                    FirstRunHandoff.shared.deferProOffer()
                } else {
                    Defaults[.proDemoOfferShown] = true
                    navigator.present(.club)
                }
            }
        #endif
    }

    /// Pure eligibility check for presenting Piru Pro when exiting the demo journal.
    nonisolated static func shouldOfferProOnLeave(
        firstRun: Bool,
        standing: PiruClub.Standing,
        alreadyShown: Bool,
        screenshotTour: Bool,
    ) -> Bool {
        #if os(Android)
            return false
        #else
            return firstRun && standing == .visitor && !alreadyShown && !screenshotTour
        #endif
    }

    /// Lets the demo go without binding anything back: a profile switch is
    /// under way and binds the journal it opens.
    func abandon(directory: ProfileDirectory = .shared) {
        guard !isOff else { return }
        Self.log.notice("Demo journal abandoned for a profile switch")
        GuidedTour.shared.stop()
        endFirstRunIfNeeded()
        directory.hideDemo()
        reset()
    }

    private func endFirstRunIfNeeded() {
        if isFirstRun {
            Defaults[.hasCompletedOnboarding] = true
        }
    }

    private func reset() {
        phase = .off
        isFirstRun = false
        container = nil
        prepared = nil
    }

    /// What follows the store on screen, bound to `container`: the levels,
    /// the live session, the day caches and the filters. What belongs to the
    /// person whatever shows (their profile and weight, reminders, custom
    /// substances, the Watch and the Shortcuts) stays on their own store.
    private static func bind(_ container: ModelContainer) {
        for type in StoreBinding.followingTheScreen {
            type.bindStore(container)
        }
        DoseLogService.shared.storeSwitched()
        SharedExperienceStore.shared.invalidate()
    }

    private static func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(storeName, isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }
}

/// The first run's last step after the demo, or after skipping it: My Meds
/// setup for the scheduled kind the person chose, when their journal has no
/// meds yet. The root presents it while ``setupKind`` is set.
@Observable
@MainActor
final class FirstRunHandoff {
    static let shared = FirstRunHandoff()

    /// The kind whose setup is offered, until the person saves or puts it off.
    private(set) var setupKind: LogKind?
    /// Everything the person said they log, for the setup screen's options.
    private(set) var kinds: Set<LogKind> = []
    /// Whether Piru Pro should present once the setup cover finishes dismissing.
    private(set) var pendingProOffer = false

    private init() {}

    func offerSetup(for profile: OnboardingAudienceProfile, in container: ModelContainer) {
        guard let kind = profile.setupKind else { return }
        let meds = (try? container.mainContext.fetchCount(FetchDescriptor<DailyDoseItem>())) ?? 0
        guard meds == 0 else { return }
        kinds = profile.kinds
        setupKind = kind
    }

    func deferProOffer() {
        pendingProOffer = true
    }

    func consumePendingProOffer() -> Bool {
        guard pendingProOffer else { return false }
        pendingProOffer = false
        return true
    }

    func finished() {
        setupKind = nil
        kinds = []
    }
}

/// An action on the person's own journal, asked of the demo journal.
struct DemoJournalOnlyError: LocalizedError {
    var errorDescription: String? {
        String(localized: "Settings, custom substances, profiles, sync, sharing and imports change your own journal, not the demo.")
    }
}
