import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext
    /// Substance titles resolve outside SwiftUI's dependency tracking (see
    /// `LocalizedSubstanceName`), so flipping the preference rebuilds the tab
    /// tree to redraw them. Navigation state lives in `AppNavigator` and the
    /// sheet stack is presented above this view, so nothing the user was on is lost.
    @AppStorage(.substanceNamesInEnglish) private var englishSubstanceNames
    /// Settings ▸ Language rebuilds the tab tree the same way, so every string
    /// computed in a body is read again in the new language; the locale reaches
    /// the sheets above it through the environment.
    @State private var language = AppLanguageModel.shared
    #if DEBUG
        /// Whether `-piruRoute` / `-piruRouteTour` already ran this process.
        private static var handledLaunchRoute = false
    #endif

    /// A thin root. `MainTabView` owns its own search state and takes no inputs,
    /// so SwiftUI skips re-evaluating it whenever this body re-runs (a scene-phase
    /// change, a sheet present or dismiss). The launch chrome — onboarding, the
    /// launch sheets, the store-health alert and diagnostics — lives in
    /// self-owning `ViewModifier`s so their `@State` stays out of this body and
    /// out of the tab tree.
    var body: some View {
        rootNavigation
            .id(RootIdentity(englishSubstanceNames: englishSubstanceNames, localization: language.localization))
            .modifier(RootSheetAccessibilityModifier(navigator: navigator))
            .sheetStackPresenter(navigator)
            .dismissesKeyboardOnTap()
            .modifier(OnboardingGateModifier())
            .modifier(DemoJournalChrome())
        #if !os(Android)
            .modifier(ReviewPromptModifier())
        #endif
            .modifier(LaunchSheetModifier())
            .modifier(StoreDiagnosticsModifier())
            .onOpenURL { handleDeepLink($0) }
            .environment(\.locale, language.locale)
        #if DEBUG
            // `-piruRoute <piru://url>` lands on a screen at launch, for
            // simulator screenshots: `simctl openurl` is blocked by the
            // untappable "Open in Piru?" sheet. `-piruRouteTour` walks a list
            // of them in one session, for profiling (see `RouteTour`).
            .task {
                // Once per process: a profile switch rebuilds this view.
                guard !Self.handledLaunchRoute else { return }
                Self.handledLaunchRoute = true
                let args = ProcessInfo.processInfo.arguments
                if args.contains(ShareDemo.argument) {
                    await ShareDemo.run()
                    return
                }
                // A substance route resolves in the pushed view's body; a
                // cold `SubstanceStore.all` asserts in DEBUG.
                if let i = args.firstIndex(of: "-piruRoute"), args.indices.contains(i + 1),
                   let url = URL(string: args[i + 1]) {
                    await SubstanceStore.loaded()
                    handleDeepLink(url)
                } else if let tour = RouteTour(arguments: args) {
                    await SubstanceStore.loaded()
                    await tour.run(navigator: navigator) { url in
                        handleDeepLink(url.resolvingLatestSession(in: modelContext))
                    }
                }
            }
        #endif
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    DoseLogService.shared.announceOutsideWrites()
                    ActiveSessionManager.shared.refresh()
                    // The foreground tick died with the suspension; the Lock
                    // Screen widget gets a current push and a re-armed tick.
                    LiveActivityManager.shared.resumeIfRunning()
                    // Someone who took the owner's invite while Piru was away is asked about now.
                    SyncIntroductionsModel.shared.arrived(asks: true)
                }
            }
            // The Active Now card, the dock and the Live Activity read each
            // dose's title from the session's snapshot, which these settings
            // name again.
            .onChange(of: titleSettings) {
                Task(name: "Retitle the active doses") {
                    await SubstanceStore.loaded()
                    ActiveSessionManager.shared.retitle(in: ProfileDirectory.shared.activeContainer.mainContext)
                }
            }
    }

    /// What a dose's title is resolved under beside the dose itself.
    private var titleSettings: String {
        "\(englishSubstanceNames)|\(language.localization)|\(UserProfileStore.shared.libraryMode.rawValue)"
    }

    /// The tab bar: floating at the top on iPad, at the bottom on iPhone, in the
    /// window toolbar's center on macOS.
    private var rootNavigation: some View {
        MainTabView()
    }

    // MARK: - Deep Linking

    private func handleDeepLink(_ url: URL) {
        // A link opens in the person's own journal.
        DemoJournal.shared.leave(offerPro: false)
        if ShareInbox.shared.handle(url) { return }
        if let link = DeepLink.decodeWebLink(url) {
            handleWebLink(link)
            return
        }
        // A link naming a profile switches to it first; the switch rebuilds
        // this view, so the route reads the navigator and store it lands on.
        ProfileSwitcher.open(url) { url in
            guard let outcome = DeepLink.decode(url) else { return }
            // A `piru://day` link targets the current session; resolving its
            // id here lets the navigator reveal an already-open session screen
            // instead of presenting a duplicate sheet over it.
            let context = ProfileDirectory.shared.activeContainer.mainContext
            let sessionID = outcome.sheet == .sessionDetail ? ActiveSessionManager.shared.currentSession(in: context)?.id : nil
            AppNavigator.shared.apply(outcome, currentSessionID: sessionID)
        }
    }

    /// A dose.wiki link names its substance by article slug, which resolves
    /// only against the loaded catalog. On a cold start the link arrives while
    /// the launch prewarm is still running, so it waits for it here and then
    /// lands exactly where the matching `piru://` link would.
    private func handleWebLink(_ link: DosewikiLink) {
        Task(name: "Open dose.wiki link") {
            await SubstanceStore.loaded()
            let name = link.slug.flatMap(SubstanceLibrary.name(forDosewikiSlug:))
            guard let outcome = link.outcome(substanceName: name) else { return }
            navigator.apply(outcome)
        }
    }
}

/// Presents onboarding until the user completes it. Owns the `@AppStorage` flag
/// so its toggling never re-runs the root body.
private struct OnboardingGateModifier: ViewModifier {
    @AppStorage(.hasCompletedOnboarding) private var hasCompletedOnboarding
    @State private var demo = DemoJournal.shared
    @State private var handoff = FirstRunHandoff.shared

    /// The first run, while it has not ended and its demo journal is not
    /// asked for; then My Meds setup, when the first run left it to do.
    private var cover: OnboardingCover? {
        if !hasCompletedOnboarding { return demo.isOff ? .firstRun : nil }
        return handoff.setupKind.map(OnboardingCover.setup)
    }

    private var presented: Binding<OnboardingCover?> {
        .init(
            get: { cover },
            set: { next in
                guard next == nil else { return }
                switch cover {
                // Closed for the demo journal, the first run ends when the demo does.
                case .firstRun: if demo.isOff { hasCompletedOnboarding = true }
                case .setup: handoff.finished()
                case nil: break
                }
            },
        )
    }

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .accessibilityHidden(cover != nil)
                .fullScreenCover(item: presented, onDismiss: { OnboardingFlow.openLanding() }) { cover in
                    OnboardingView(cover)
                        .accessibilityAddTraits(.isModal)
                }
        #else
            content
                .accessibilityHidden(cover != nil)
                .sheet(item: presented, onDismiss: { OnboardingFlow.openLanding() }) { cover in
                    OnboardingView(cover)
                        .accessibilityAddTraits(.isModal)
                }
        #endif
    }
}

/// On a phone, the window the tour's steps draw in. The demo journal's bar
/// is on each screen of a tab's stack (``DemoJournalBarInset``).
private struct DemoJournalChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
        #if os(iOS)
            .background(GuidedTourWindowHost())
        #endif
    }
}

/// What the onboarding cover holds.
enum OnboardingCover: Hashable, Identifiable {
    case firstRun
    /// My Meds setup for this kind, after the first run.
    case setup(LogKind)

    var id: Self {
        self
    }
}

/// What the tab tree is rebuilt on: the inputs a substance title or a looked-up
/// string reads outside SwiftUI's dependency tracking.
private struct RootIdentity: Hashable {
    let englishSubstanceNames: Bool
    let localization: String
}
