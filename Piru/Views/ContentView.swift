import SwiftData
import SwiftUI
import TipKit

#if canImport(UIKit)
    import UIKit
#endif

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext
    /// Substance titles resolve outside SwiftUI's dependency tracking (see
    /// `LocalizedSubstanceName`), so flipping the preference rebuilds the tab
    /// tree to redraw them. Navigation state lives in `AppNavigator` and the
    /// sheet stack is presented above this view, so nothing the user was on is lost.
    @AppStorage(LocalizedSubstanceName.englishNamesKey) private var englishSubstanceNames = false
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
                    await SubstanceStore.shared.ensureAllLoaded()
                    handleDeepLink(url)
                } else if let tour = RouteTour(arguments: args) {
                    await SubstanceStore.shared.ensureAllLoaded()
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
                    await SubstanceStore.shared.ensureAllLoaded()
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
            await SubstanceStore.shared.ensureAllLoaded()
            let name = link.slug.flatMap(SubstanceLibrary.name(forDosewikiSlug:))
            guard let outcome = link.outcome(substanceName: name) else { return }
            navigator.apply(outcome)
        }
    }
}

// MARK: - Launch Chrome Modifiers

/// Hides the underlying tab tree, bottom accessory, and covered modal layers
/// from assistive tech while any modal sheet, full-screen cover, or alert is
/// presented above them.
private struct RootSheetAccessibilityModifier: ViewModifier {
    let navigator: AppNavigator

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(!navigator.sheetStack.isEmpty)
        #if os(iOS)
            .background(ModalAccessibilityIsolator(
                trigger: navigator.sheetStack.count,
                keepsFullScreenCoverWithDock: navigator.sheetStack.first?.presentsAsFullScreenCover == true,
            ))
        #endif
    }
}

#if os(iOS)
    /// Synchronizes UIKit `accessibilityElementsHidden` across the window's
    /// modal presentation chain whenever any `.sheet`, `.fullScreenCover`, or
    /// alert presents or dismisses (including local sheets not routed through
    /// `AppNavigator`). SwiftUI's `.accessibilityHidden(true)` does not hide a
    /// `UITabBarController` or covered presenter views from `AXUIElement` /
    /// VoiceOver clients on iOS 27; setting `accessibilityElementsHidden` on
    /// covered presenters' UIKit views prunes them cleanly while keeping Quick
    /// Log's undimmed dock cover and `.popover` tips reachable.
    private struct ModalAccessibilityIsolator: UIViewRepresentable {
        let trigger: Int
        let keepsFullScreenCoverWithDock: Bool

        func makeUIView(context _: Context) -> IsolatorView {
            IsolatorView()
        }

        func updateUIView(_ uiView: IsolatorView, context _: Context) {
            uiView.keepsFullScreenCoverWithDock = keepsFullScreenCoverWithDock
            uiView.scheduleSync()
        }

        final class IsolatorView: UIView {
            var keepsFullScreenCoverWithDock = false
            private var windowSublayersObserver: NSKeyValueObservation?
            private var rootSublayersObserver: NSKeyValueObservation?
            private var hiddenViews = NSHashTable<UIView>.weakObjects()
            private var pendingResyncs: [DispatchWorkItem] = []

            init() {
                super.init(frame: .zero)
                isUserInteractionEnabled = false
                isAccessibilityElement = false
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) {
                nil
            }

            override func willMove(toWindow newWindow: UIWindow?) {
                if newWindow == nil {
                    teardown()
                }
                super.willMove(toWindow: newWindow)
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                installObservers()
                scheduleSync()
            }

            private func installObservers() {
                windowSublayersObserver?.invalidate()
                rootSublayersObserver?.invalidate()
                windowSublayersObserver = nil
                rootSublayersObserver = nil

                guard let window else { return }
                windowSublayersObserver = window.layer.observe(\.sublayers, options: [.new, .old]) { [weak self] _, _ in
                    DispatchQueue.main.async { [weak self] in
                        self?.scheduleSync()
                    }
                }
                if let rootLayer = window.rootViewController?.view.layer {
                    rootSublayersObserver = rootLayer.observe(\.sublayers, options: [.new, .old]) { [weak self] _, _ in
                        DispatchQueue.main.async { [weak self] in
                            self?.scheduleSync()
                        }
                    }
                }
            }

            private func teardown() {
                windowSublayersObserver?.invalidate()
                rootSublayersObserver?.invalidate()
                windowSublayersObserver = nil
                rootSublayersObserver = nil
                cancelPendingResyncs()
                restoreAllHiddenViews()
            }

            private func cancelPendingResyncs() {
                for work in pendingResyncs {
                    work.cancel()
                }
                pendingResyncs.removeAll()
            }

            func scheduleSync() {
                syncNow()
                DispatchQueue.main.async { [weak self] in
                    self?.syncNow()
                }
                cancelPendingResyncs()
                for delay in [0.15, 0.45, 0.75] {
                    let work = DispatchWorkItem { [weak self] in
                        self?.syncNow()
                    }
                    pendingResyncs.append(work)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                }
            }

            private func syncNow() {
                guard let root = window?.rootViewController else {
                    restoreAllHiddenViews()
                    return
                }
                let chain = Self.activePresentationChain(from: root)
                for controller in chain {
                    if let coordinator = controller.transitionCoordinator {
                        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                            DispatchQueue.main.async { [weak self] in
                                self?.syncNow()
                            }
                        }
                    }
                }
                guard chain.count > 1 else {
                    restoreAllHiddenViews()
                    return
                }

                let visible = Self.visibleViewControllers(
                    in: chain,
                    keepsFullScreenCoverWithDock: keepsFullScreenCoverWithDock,
                )
                let visibleIDs = Set(visible.map(ObjectIdentifier.init))
                let visibleViews = visible.compactMap(\.view)
                var desiredHidden: [UIView] = []

                for controller in chain where !visibleIDs.contains(ObjectIdentifier(controller)) {
                    guard let view = controller.view else { continue }
                    Self.collectViewsToHide(from: view, preserving: visibleViews, into: &desiredHidden)
                }

                let desiredIDs = Set(desiredHidden.map(ObjectIdentifier.init))
                for previous in hiddenViews.allObjects where !desiredIDs.contains(ObjectIdentifier(previous)) {
                    if previous.accessibilityElementsHidden {
                        previous.accessibilityElementsHidden = false
                    }
                }

                let nextHidden = NSHashTable<UIView>.weakObjects()
                for view in desiredHidden {
                    if !view.accessibilityElementsHidden {
                        view.accessibilityElementsHidden = true
                    }
                    nextHidden.add(view)
                }
                hiddenViews = nextHidden

                // Reinforce VoiceOver modal containment on single topmost
                // modals without overriding Quick Log's unmasked dock cover.
                if visible.count == 1, let topView = visible[0].view {
                    if topView.accessibilityElementsHidden {
                        topView.accessibilityElementsHidden = false
                    }
                    if !topView.accessibilityViewIsModal {
                        topView.accessibilityViewIsModal = true
                    }
                } else {
                    for controller in visible {
                        if let view = controller.view, view.accessibilityElementsHidden {
                            view.accessibilityElementsHidden = false
                        }
                    }
                }
            }

            private func restoreAllHiddenViews() {
                for view in hiddenViews.allObjects where view.accessibilityElementsHidden {
                    view.accessibilityElementsHidden = false
                }
                hiddenViews.removeAllObjects()
            }

            private static func activePresentationChain(from root: UIViewController) -> [UIViewController] {
                var chain: [UIViewController] = [root]
                var current = root
                while let next = nextPresented(from: current) {
                    if next is UISearchController {
                        break
                    }
                    if next.modalPresentationStyle == .popover, !(next is UIAlertController) {
                        break
                    }
                    if !next.isBeingDismissed, next.viewIfLoaded?.window != nil {
                        chain.append(next)
                    }
                    current = next
                }
                return chain
            }

            private static func nextPresented(from controller: UIViewController) -> UIViewController? {
                if let presented = controller.presentedViewController {
                    return presented
                }
                for child in controller.children {
                    if let presented = nextPresented(from: child) {
                        return presented
                    }
                }
                return nil
            }

            private static func visibleViewControllers(
                in chain: [UIViewController],
                keepsFullScreenCoverWithDock: Bool,
            ) -> [UIViewController] {
                guard chain.count > 1, let top = chain.last else { return chain }
                // Quick Log presents a persistent undimmed dock sheet on top of
                // its full-screen cover (chain: [root, cover, dock]). Keep both
                // cover and dock reachable while hiding the tab root underneath;
                // once a deeper modal or confirmation dialog stacks above the
                // dock (chain.count >= 4), isolate that topmost modal alone.
                if keepsFullScreenCoverWithDock, chain.count == 3 {
                    return [chain[1], top]
                }
                return [top]
            }

            private static func collectViewsToHide(
                from candidate: UIView,
                preserving visibleViews: [UIView],
                into result: inout [UIView],
            ) {
                if visibleViews.contains(where: { $0 === candidate }) {
                    return
                }
                if visibleViews.contains(where: { $0.isDescendant(of: candidate) }) {
                    for subview in candidate.subviews {
                        collectViewsToHide(from: subview, preserving: visibleViews, into: &result)
                    }
                    return
                }
                result.append(candidate)
            }
        }
    }
#endif

/// Presents onboarding until the user completes it. Owns the `@AppStorage` flag
/// so its toggling never re-runs the root body.
private struct OnboardingGateModifier: ViewModifier {
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .accessibilityHidden(!hasCompletedOnboarding)
                .fullScreenCover(isPresented: .init(
                    get: { !hasCompletedOnboarding },
                    set: { if !$0 { hasCompletedOnboarding = true } },
                ), onDismiss: { OnboardingFlow.openLanding() }) {
                    OnboardingView()
                        .accessibilityAddTraits(.isModal)
                }
        #else
            content
                .accessibilityHidden(!hasCompletedOnboarding)
                .sheet(isPresented: .init(
                    get: { !hasCompletedOnboarding },
                    set: { if !$0 { hasCompletedOnboarding = true } },
                ), onDismiss: { OnboardingFlow.openLanding() }) {
                    OnboardingView()
                        .accessibilityAddTraits(.isModal)
                }
        #endif
    }
}

/// Launch-time store-health reassurance: when the persistent store can't be
/// opened the app runs in-memory and this surfaces a "your data is safe" alert
/// plus an off-main diagnostics export. Owns all of that churning `@State`.
private struct StoreDiagnosticsModifier: ViewModifier {
    @State private var storeLaunch = StoreLaunchState.shared
    @State private var dismissedStoreAlert = false
    @State private var preparingDiagnostics = false
    @State private var diagnosticsFile: DiagnosticsFile?
    @State private var diagnosticsError: String?

    func body(content: Content) -> some View {
        content
            .alert("Your Data Is Safe", isPresented: storeUnavailableAlertBinding) {
                Button("Send Logs to Developer") { prepareDiagnostics() }
                Button("OK", role: .cancel) {}
            } message: {
                Text("Piru couldn't open your journal this time, so it's running with temporary storage. **Nothing has been deleted.** Your doses and sessions are safe on this device and a future update will restore them automatically.\n\nSending diagnostic logs helps fix this faster. They describe the storage issue only, never your dose data.")
            }
            .sheet(item: $diagnosticsFile, onDismiss: cleanupDiagnostics) { file in
                ShareSheet(items: [file.url])
            }
            .alert("Couldn't Prepare Logs", isPresented: diagnosticsErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(diagnosticsError ?? "")
            }
            .accessibilityHidden(preparingDiagnostics)
            .overlay {
                if preparingDiagnostics {
                    ProgressView().controlSize(.large)
                        .padding(Spacing.xxxl)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.container))
                        .accessibilityAddTraits(.isModal)
                }
            }
    }

    private var diagnosticsErrorBinding: Binding<Bool> {
        Binding(get: { diagnosticsError != nil }, set: { if !$0 { diagnosticsError = nil } })
    }

    /// Shows the reassurance alert when the store is unavailable, until dismissed.
    private var storeUnavailableAlertBinding: Binding<Bool> {
        Binding(
            get: { storeLaunch.storeUnavailable && !dismissedStoreAlert },
            set: { if !$0 { dismissedStoreAlert = true } },
        )
    }

    /// Build the diagnostics report off the main actor, then present a share sheet.
    /// On failure, surface an error — never leave the user tapping with no result.
    private func prepareDiagnostics() {
        preparingDiagnostics = true
        Task {
            defer { preparingDiagnostics = false }
            do {
                let url = try await StoreDiagnostics.writeReport()
                diagnosticsFile = DiagnosticsFile(url: url)
            } catch {
                diagnosticsError = error.localizedDescription
            }
        }
    }

    private func cleanupDiagnostics() {
        if let url = diagnosticsFile?.url { try? FileManager.default.removeItem(at: url) }
        diagnosticsFile = nil
    }
}

// MARK: - Main Tab View

/// The tab bar, its five navigation stacks, and the session bottom accessory.
///
/// A separate view with no stored inputs, so the root's re-runs on every sheet
/// present and dismiss (it observes `navigator.sheetStack` to drive them) skip
/// it. Its body reads only the selected tab and the tab layout. Everything that follows the
/// journal's path or the live session — the accessory's face, the first-run
/// tip, the "viewing the active day" check — is read inside
/// ``SessionAccessoryHost``, so a push, a pop or a session update re-renders
/// the accessory and never the tab tree behind it.
private struct MainTabView: View {
    @Environment(\.appNavigator) private var navigator

    @State private var searchScope: SearchTabScope = .library
    @State private var searchText = ""
    @State private var librarySearchText = ""

    var body: some View {
        @Bindable var navigator = navigator
        let layout = TabLayoutStore.shared.layout
        return TabView(selection: $navigator.selectedTab) {
            ForEach(layout.tabs) { tab in
                Tab(value: tab) {
                    SplitNavigationView(tab: tab) {
                        TabRootView(
                            tab: tab,
                            searchText: $searchText,
                            librarySearchText: $librarySearchText,
                        )
                    }
                } label: {
                    Label {
                        TabLayoutStore.shared.label(for: tab)
                    } icon: {
                        Image(systemName: tab.systemImage)
                    }
                }
            }
            if layout.showsSearch {
                Tab(value: TabID.search, role: .search) {
                    SplitNavigationView(tab: .search) {
                        SearchView(
                            scope: $searchScope,
                            searchText: $searchText,
                        )
                    }
                } label: {
                    Label {
                        TabLayoutStore.shared.label(for: .search)
                    } icon: {
                        Image(systemName: TabID.search.systemImage)
                    }
                }
            }
        }
        // Apple-Music-style fold: scrolling down minimizes the tab bar and slides
        // the session accessory into its inline placement, which
        // `BottomAccessoryContent` adapts to.
        #if os(iOS)
            #if canImport(UIKit)
                .tabBarMinimizeBehavior(.onScrollDown)
            #endif
        #endif
            .withSessionAccessory()
        #if os(macOS)
            .tabViewStyle(.tabBarOnly)
            .macWindowActions()
        #endif
            .onChange(of: navigator.selectedTab) { oldValue, newValue in
                if newValue == .search {
                    // Seed the scope from where the user came from; Library is the
                    // natural default from Tools/Insights/Search itself.
                    searchScope = (oldValue == .journal) ? .journal : .library
                }
                searchText = ""
                librarySearchText = ""
            }
            // Settings ▸ Tabs and a backup restore both land here.
            .onChange(of: layout.visible) { _, visible in
                navigator.reconcile(visible: visible)
            }
    }
}

/// One tab's root screen: a stock tab's hub, or the screen the user pinned.
struct TabRootView: View {
    let tab: TabID
    @Binding var searchText: String
    @Binding var librarySearchText: String

    var body: some View {
        switch tab {
        case .stock(.journal): EntryListView(searchText: $searchText)
        case .stock(.library): SubstanceLibraryView(searchText: $librarySearchText)
        case .stock(.tools): ToolsView()
        case .stock(.insights): InsightsView()
        // Search is its own `role: .search` tab in the bar, never a slot here.
        case .stock(.search): EmptyView()
        case let .pinned(screen): PinnedTabRoot(screen: screen)
        }
    }
}

// MARK: - Unified Search

/// The two datasets the Search tab can query. Surfaced as a native search-scope
/// segmented control so the user can search across everything from one place,
/// regardless of which tab they entered search from.
enum SearchTabScope: String, CaseIterable, Identifiable {
    // Order matters: `allCases` drives the segmented picker, and Journal-left /
    // Library-right mirrors the tab bar (Journal precedes Library there).
    case journal
    case library

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .library: "Library"
        case .journal: "Journal"
        }
    }

    var prompt: LocalizedStringKey {
        switch self {
        case .library: "Search substances"
        case .journal: "Search entries"
        }
    }

    var accessibilityPrompt: String {
        switch self {
        case .library: String(localized: "Search substances")
        case .journal: String(localized: "Search entries")
        }
    }
}

/// The Search tab. Declares the `.searchable` field and hands its content to
/// ``SearchSurface``, which reads `\.isSearching` to pick its phase.
///
/// `.searchable` is declared *here* (the parent) but `\.isSearching` is read in
/// the child `SearchSurface` — that split is required: a view reading
/// `\.isSearching` in the same body that declares `.searchable` always sees
/// `false`. Crucially we do **not** pass `isPresented:` — on a `role: .search`
/// tab that binding makes the system auto-focus the field on tab entry (you'd
/// never see the landing) and treat the cancel button as "leave the tab". Letting
/// the system own focus gives the Music behavior: enter → landing, tap field →
/// keyboard, cancel → back to the landing (staying on the tab).
struct SearchView: View {
    @Binding var scope: SearchTabScope
    @Binding var searchText: String

    var body: some View {
        SearchSurface(scope: $scope, searchText: $searchText)
            .alwaysVisibleSearch(text: $searchText, prompt: Text(scope.prompt))
            // The system's scope bar, shown under the field once it is focused —
            // the control Music uses for "Apple Music | Library".
            .searchScopes($scope, activation: .onSearchPresentation) {
                ForEach(SearchTabScope.allCases) { scope in
                    Text(scope.title).tag(scope)
                }
            }
        #if canImport(UIKit)
            .background(
                SearchBarAccessibilityConfigurator(
                    label: scope.accessibilityPrompt,
                    identifier: "search.tab.field",
                ),
            )
        #endif
    }
}

/// The Search tab's content, with three phases driven by `\.isSearching`:
///
/// - **landing** (field not focused): a browse screen (`SearchLandingView`) with
///   the large "Search" title and *no* keyboard.
/// - **focusedEmpty** (focused, nothing typed): recent activity
///   (`SearchActivityList`) above the keyboard.
/// - **typing**: results from the catalog or the journal, by the search scope.
///
/// The navbar *modifier* stays permanently mounted — only its visibility varies
/// per phase, so focus changes never flash chrome.
private struct SearchSurface: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.isSearching) private var isSearching
    @Binding var scope: SearchTabScope
    @Binding var searchText: String

    /// Captures `isSearching` before a NavigationLink push resets it to `false`.
    /// The path-change `onChange` fires *after* the push, at which point
    /// `isSearching` is already gone — reading the live value there would always
    /// see `.landing` and never record anything.
    @State private var wasSearching = false

    private enum Phase { case landing, focusedEmpty, typing }
    private var phase: Phase {
        guard isSearching else { return .landing }
        return searchText.isEmpty ? .focusedEmpty : .typing
    }

    var body: some View {
        content
            .scrollEdgeEffectStyle(.soft, for: .top)
            // Large "Search" title at rest; suppressed once focused (the
            // `enabled: false` branch returns the view untouched).
            .appNavigationBar("Search", enabled: phase == .landing)
            .onChange(of: isSearching) { _, searching in
                if searching {
                    wasSearching = true
                } else {
                    // Cancel and push-dismissal both land here. A push's path
                    // append arrives in the same transaction, so defer the
                    // reset one tick: the recording onChange still sees the
                    // flag for a real search push, while Cancel followed by
                    // browsing the landing grid records nothing.
                    Task { wasSearching = false }
                }
            }
            .onChange(of: navigator.path(for: .search)) { _, newPath in
                // `isSearching` too: beside the results, picking a second one keeps the
                // field focused, so no focus change re-arms `wasSearching`.
                guard isSearching || wasSearching, case let .substance(name, _) = newPath.last else { return }
                SearchHistoryStore.shared.record(name)
                wasSearching = false
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .landing:
            SearchLandingView()
        case .focusedEmpty:
            SearchActivityList()
        case .typing:
            switch scope {
            case .library:
                SubstanceLibraryView(searchText: $searchText, isSearchSurface: true)
            case .journal:
                EntryListView(
                    searchText: $searchText,
                    isSearchSurface: true,
                    onSwitchToLibrary: { scope = .library },
                )
            }
        }
    }
}

// MARK: - Session Bottom Accessory

private extension View {
    /// The tab bar's bottom accessory — Piru's "now logging" surface, the analog
    /// of Music's now-playing bar. It is always mounted and morphs
    /// between two faces: the live-session pill when a session is active, and an
    /// idle "Record an Entry" call-to-action otherwise. Anchoring the primary action
    /// here (rather than a floating button) keeps it pinned to the tab bar — it
    /// never looks orphaned, and it folds into the bar's inline placement for
    /// free when the tab bar minimizes on scroll.
    ///
    /// Never add a grow-from-button zoom to the sheets launched from here: iOS
    /// hosts accessory content in a context separate from the main view tree,
    /// so a `matchedTransitionSource` inside the accessory cannot anchor a
    /// sheet's zoom. The transition silently does nothing and the sheet slides
    /// up anyway. A zoom needs a source control in the main view tree, and
    /// keeping the primary action here is worth giving it up.
    @ViewBuilder
    func withSessionAccessory() -> some View {
        #if os(iOS)
            tabViewBottomAccessory {
                SessionAccessoryHost()
            }
        #else
            self
        #endif
    }
}

// MARK: - Session Accessory Host

#if os(iOS)
    /// Decides the accessory's face and wires its two actions. Reading the
    /// journal's path and the live session here, inside the accessory, is what
    /// keeps a push, a pop or a session update from re-rendering the tab tree.
    private struct SessionAccessoryHost: View {
        @Environment(\.appNavigator) private var navigator
        @Environment(\.modelContext) private var modelContext

        /// Whether the selected tab's top screen is the active session's detail —
        /// with Journal out of the bar, session links land on whatever tab is
        /// showing.
        /// Computed in `.task(id:)` so the membership `fetch` it needs never runs
        /// during a body pass.
        @State private var viewingActiveSessionDay = false

        var body: some View {
            BottomAccessoryContent(
                showSessionPill: sessionAccessoryActive,
                // The "log a dose" tip may only appear on the home root (Journal's,
                // or the first tab's when Journal is out of the bar) — the
                // accessory it anchors to is otherwise on every tab and every pushed
                // screen. Attaching the popover only here (rather than gating it with
                // a TipKit rule) is what dismisses it on navigate-away: TipKit
                // doesn't retract a shown popover when a rule flips false.
                showLogTip: onHomeRoot,
                // Plain actions, never sheetStack-reading bindings: a getter that
                // reads `sheetStack` subscribes this view to every sheet present and
                // dismiss. Closures read it only when tapped.
                onShowSessionDetail: {
                    guard navigator.sheetStack.isEmpty else { return }
                    navigator.revealOrPresentSessionDetail(
                        currentSessionID: ActiveSessionManager.shared.currentSession(in: modelContext)?.id,
                    )
                },
                onAdd: {
                    // Tapping the CTA retires the "log a dose" tip whether or not the
                    // log is completed — the point has been made.
                    OnboardingTips.logDoseInvoked()
                    guard navigator.sheetStack.isEmpty else { return }
                    navigator.present(.quickLog(routine: nil))
                },
            )
            // The key changes when the journal's top route, the selected tab, or
            // the active doses change — exactly when the answer can flip.
            .task(id: activeSessionDayKey) {
                viewingActiveSessionDay = computeViewingActiveSessionDay()
            }
        }

        /// Whether the accessory shows the live-session pill rather than the idle
        /// "Record an Entry" call-to-action. The accessory is always mounted; this only
        /// chooses its content. It falls back to the CTA while the journal already
        /// surfaces the live session — its day detail, or the journal root, where
        /// the hero card carries it — since the pill would only duplicate them.
        private var sessionAccessoryActive: Bool {
            ActiveSessionManager.shared.hasActiveSession
                && !viewingActiveSessionDay
                && !(onHomeRoot && home == .journal)
        }

        /// Where the first-run tip anchors (`TabLayout.accessoryHome`).
        private var home: TabID {
            TabLayoutStore.shared.layout.accessoryHome
        }

        /// The home tab's root screen — nothing pushed. Gates the first-run tip
        /// and, when home is Journal with a live session, stands in for the hero
        /// card that already carries it (the journal root is never a search
        /// surface, so this matches `EntryListView`'s own hero condition). No
        /// other root has that card, so elsewhere the pill stays.
        private var onHomeRoot: Bool {
            navigator.selectedTab == home && navigator.path(for: home).isEmpty
        }

        /// Identity for the `viewingActiveSessionDay` task: the selected tab, its
        /// top route and the active doses.
        private var activeSessionDayKey: String {
            let top = navigator.path(for: navigator.selectedTab).last.map { "\($0)" } ?? "none"
            let stamps = ActiveSessionManager.shared.activeSubstanceStates
                .map { "\($0.doseTimestamp.timeIntervalSince1970)" }
                .joined(separator: ",")
            return "\(navigator.selectedTab)|\(top)|\(stamps)"
        }

        /// True when the selected tab's top screen is the detail for the session
        /// the active doses belong to. Matches by membership: the viewed session
        /// holds any active dose — covering the current cluster even when a
        /// separate, overlapping session also has a still-active long-acting dose.
        private func computeViewingActiveSessionDay() -> Bool {
            guard case let .session(id) = navigator.path(for: navigator.selectedTab).last
            else { return false }
            let activeStamps = ActiveSessionManager.shared.activeSubstanceStates.map(\.doseTimestamp)
            guard !activeStamps.isEmpty else { return false }
            var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let session = try? modelContext.fetch(descriptor).first else { return false }
            return session.orderedDoses.contains { dose in
                activeStamps.contains { abs($0.timeIntervalSince(dose.timestamp)) < 1 }
            }
        }
    }
#endif

// MARK: - Bottom Accessory Content

// The tab bar's bottom-accessory content, with two faces: the live-session
// pill and the idle action bar (shortcut slots · label · "+"), configured in
// the Log sheet's Edit surface (`DockPreferences`).
//
// Layout is one full-width body button with the "+" overlaid as its own
// button, so a tap anywhere logs a dose (idle) or opens the session (live)
// while the "+" still logs directly. The "+" sits outside the crossfading body,
// pinned trailing, so it stays solid between the two faces. No
// `matchedGeometryEffect` across the swap: iOS hosts accessory content in a
// context separate from the main view tree, so a geometry match there snaps
// rather than animates.
#if os(iOS)
    private struct BottomAccessoryContent: View {
        @Environment(\.tabViewBottomAccessoryPlacement) private var placement

        let showSessionPill: Bool
        /// Whether to offer the first-run "log a dose" tip — true only on the home
        /// root. See ``LogTipAnchor``.
        let showLogTip: Bool
        var onShowSessionDetail: () -> Void
        var onAdd: () -> Void

        /// The tab bar is minimized — the accessory is in its folded, inline slot.
        private var compact: Bool {
            placement == .inline
        }
        /// One control footprint for the leading glyph and the "+", shrunk when
        /// folded so the idle CTA keeps its label + glyph rather than collapsing.
        private var controlSide: CGFloat {
            compact ? 34 : IconSize.touchTarget
        }

        @State private var preferences = DockPreferences.shared
        @Environment(\.profileDirectory) private var directory
        /// Med slots due right now — the "+" badge; set by the idle label's
        /// derivation so the badge and the "N due" label never disagree.
        @State private var dueCount = 0

        var body: some View {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let currentTime = DebugClock.override ?? context.date
                let activeStates = ActiveSessionManager.shared.activeSubstanceStates
                ZStack {
                    Button(action: showSessionPill ? onShowSessionDetail : onAdd) {
                        bodyContent(currentTime: currentTime, states: activeStates)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(statusAccessibilityLabel(states: activeStates, currentTime: currentTime))
                    .accessibilityValue(statusAccessibilityValue)
                    .accessibilityIdentifier("accessory.status")
                    // The visible text changes every minute ("Next: … in 12h 2m"),
                    // so Voice Control gets names that hold still.
                    .accessibilityInputLabels(showSessionPill ? [Text("Session")] : [Text("Next dose"), Text("Log")])

                    HStack(spacing: 0) {
                        // Shortcuts need the width the session curve takes, so
                        // they show only on the idle face.
                        if !showSessionPill {
                            DockShortcutSlots(currentTime: currentTime, compact: compact, controlSide: controlSide)
                                .transition(.opacity)
                        }
                        Spacer()
                        plusButton
                    }
                }
                .padding(.leading, Spacing.xxl)
                .padding(.trailing, 11)
                .animation(.snappy, value: showSessionPill)
            }
            // Attached outside the periodic closure, because re-creating the anchor on
            // the 60 s tick resurrects a dismissed tip; and only while on the home
            // root, so leaving tears the popover down.
            .modifier(LogTipAnchor(active: showLogTip))
        }

        private func statusAccessibilityLabel(states: [ActiveSubstanceState], currentTime: Date) -> Text {
            if showSessionPill {
                Text(verbatim: SessionAccessoryInfo.accessibilitySummary(states: states, currentTime: currentTime))
            } else {
                Text("Record an Entry")
            }
        }

        private var statusAccessibilityValue: Text {
            if !showSessionPill, dueCount > 0 {
                Text(verbatim: SessionAccessoryInfo.medsDueText(dueCount))
            } else {
                Text(verbatim: "")
            }
        }

        private func bodyContent(currentTime: Date, states: [ActiveSubstanceState]) -> some View {
            HStack(spacing: Spacing.lg) {
                if showSessionPill {
                    SessionAccessoryInfo(
                        states: states,
                        currentTime: currentTime,
                        placement: placement,
                    )
                    .transition(.opacity)

                    Spacer(minLength: 0)
                } else {
                    // Reserve the width the overlaid shortcut slots occupy, so the
                    // label centers between them and the "+". No slots, no room.
                    Color.clear
                        .frame(
                            width: DockShortcutSlots.reservedWidth(
                                slots: DockShortcutSlots.visibleCount(
                                    of: preferences.shownShortcuts(linkedProfile: directory.showsLinkedProfile).count,
                                    compact: compact,
                                ),
                                controlSide: controlSide,
                            ),
                            height: controlSide,
                        )

                    Spacer(minLength: 0)

                    DockLabelText(currentTime: currentTime, compact: compact, dueCount: $dueCount)
                        .transition(.opacity)

                    Spacer(minLength: 0)
                }

                // Reserve the slot the overlaid "+" occupies, so the body's centered
                // label accounts for it and lands on true center.
                Color.clear
                    .frame(width: controlSide, height: controlSide)
            }
        }

        /// Log another dose. Pinned trailing in every face — no background fill (a
        /// bare accent glyph avoids glass-on-glass concentricity issues against the
        /// accessory's own capsule); 11pt trailing so its center lines up with the
        /// tab bar's search button. Carries the meds-due count badge in both faces.
        private var plusButton: some View {
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font((compact ? Font.subheadline : Font.title3).weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: controlSide, height: controlSide)
                    .contentShape(Circle())
                    .overlay(alignment: .topTrailing) {
                        if dueCount > 0 {
                            DockDueBadge(count: dueCount)
                                .accessibilityLabel(Text(verbatim: SessionAccessoryInfo.medsDueText(dueCount)))
                                .accessibilityHidden(true)
                                .offset(x: compact ? 2 : 0, y: compact ? -2 : 2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Add Entry"))
            .accessibilityValue(dueCount > 0 ? Text(verbatim: SessionAccessoryInfo.medsDueText(dueCount)) : Text(verbatim: ""))
            .accessibilityIdentifier("accessory.quickLog")
            .accessibilityInputLabels([Text("Add Entry"), Text("Record an Entry"), Text("Record"), Text("Add")])
        }
    }
#endif

/// Attaches the first-run "log a dose" popover only while `active` (the home
/// root) and the journal on screen holds no dose. Removing the `.popoverTip`
/// modifier — rather than gating the tip with a TipKit rule — is what dismisses
/// the popover when the user navigates away: TipKit gates when a tip may first
/// appear, but won't retract one already on screen when a rule flips false.
///
/// The journal is read on each commit to it and each switch of profile, beside
/// the launch read (`AppLaunch.finishLaunching`'s engagement hook): a dose
/// reaches it by more than the accessory's button (My Meds, a widget, the
/// watch, Shortcuts, sync, an import, the debug seed after the launch read),
/// and the profile on screen may not be the one read at launch.
private struct LogTipAnchor: ViewModifier {
    let active: Bool
    @State private var journalHasDose = false

    func body(content: Content) -> some View {
        Group {
            if active, !journalHasDose {
                content.popoverTip(LogDoseTip(), arrowEdge: .bottom)
            } else {
                content
            }
        }
        .task(id: DoseLogService.shared.shownRevision) {
            var descriptor = FetchDescriptor<DoseEntry>()
            descriptor.fetchLimit = 1
            let count = (try? ProfileDirectory.shared.activeContainer.mainContext.fetchCount(descriptor)) ?? 0
            journalHasDose = count > 0
            if journalHasDose { OnboardingTips.journalHasDose() }
        }
    }
}

// MARK: - Session Accessory Info

/// The live-session summary shown in the accessory's pill face: a compact
/// timeline, the substance names, and elapsed/remaining times. Collapses to just
/// the names when the tab bar minimizes (`.inline`).
struct SessionAccessoryInfo: View {
    @AppStorage("stackRedoses", store: UserDefaults(suiteName: AppIdentity.appGroup)) private var stackRedoses = true

    let states: [ActiveSubstanceState]
    let currentTime: Date
    let placement: TabViewBottomAccessoryPlacement?

    var body: some View {
        HStack(spacing: Spacing.lg) {
            // The mini timeline stays in *both* placements — in the folded bar a
            // name + "+" alone read ambiguously; the graph anchors it as a live
            // session and balances the trailing glyph.
            TimelineGraphView(
                substances: states,
                currentTime: currentTime,
                compact: true,
                stackRedoses: stackRedoses,
            )
            .equatable()
            .frame(width: 60, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                let title = Self.titleParts(from: uniqueDisplayNames, compact: placement == .inline)
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(verbatim: title.primary)
                        .sectionLabel()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if title.extraCount > 0 {
                        Text(verbatim: "+\(title.extraCount)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize()
                    }
                }

                if placement != .inline {
                    Text("\(elapsedText) ago \u{00B7} ~\(remainingText) left")
                        .captionSecondary()
                        .lineLimit(1)
                }
            }
        }
    }

    struct TitleParts: Equatable, Sendable {
        let primary: String
        let extraCount: Int
    }

    /// Formats active substance names for the accessory pill so 390pt widths show
    /// `FirstSubstance +N` instead of truncating a comma-joined list.
    nonisolated static func titleParts(from names: [String], compact: Bool) -> TitleParts {
        guard let first = names.first else { return TitleParts(primary: "", extraCount: 0) }
        guard names.count > 1 else { return TitleParts(primary: first, extraCount: 0) }
        if !compact, names.count == 2 {
            let joined = names.joined(separator: ", ")
            if joined.count <= 18 {
                return TitleParts(primary: joined, extraCount: 0)
            }
        }
        return TitleParts(primary: first, extraCount: names.count - 1)
    }

    /// Grammatically accurate due-meds count ("1 med due", "2 meds due").
    /// Foundation's English inflector leaves the informal noun "med" uninflected,
    /// so singular and plural forms are selected explicitly while keeping the
    /// localized `"%lld meds due"` string for plural counts.
    static func medsDueText(_ count: Int) -> String {
        if count == 1 {
            String(localized: "1 med due")
        } else {
            String(localized: "\(count) meds due")
        }
    }

    static func accessibilitySummary(states: [ActiveSubstanceState], currentTime: Date) -> String {
        let names = uniqueDisplayNames(from: states)
        guard !names.isEmpty else { return String(localized: "Session") }
        let elapsed = elapsedText(for: states, currentTime: currentTime)
        let remaining = remainingText(for: states, currentTime: currentTime)
        let timing = String(localized: "\(elapsed) ago \u{00B7} ~\(remaining) left")
        return "\(names.joined(separator: ", ")), \(timing)"
    }

    private var uniqueDisplayNames: [String] {
        Self.uniqueDisplayNames(from: states)
    }

    private static func uniqueDisplayNames(from states: [ActiveSubstanceState]) -> [String] {
        var seen = Set<String>()
        return states.compactMap { state in
            let key = state.substanceName.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            return state.displayLabel()
        }
    }

    private var elapsedText: String {
        Self.elapsedText(for: states, currentTime: currentTime)
    }

    private var remainingText: String {
        Self.remainingText(for: states, currentTime: currentTime)
    }

    private static func elapsedText(for states: [ActiveSubstanceState], currentTime: Date) -> String {
        guard let start = states.map(\.doseTimestamp).min() else { return String(localized: "0m") }
        return formatDuration(currentTime.timeIntervalSince(start))
    }

    private static func remainingText(for states: [ActiveSubstanceState], currentTime: Date) -> String {
        let end = states.map { $0.doseTimestamp.addingTimeInterval($0.totalMinutes * 60) }.max() ?? currentTime
        return formatDuration(max(0, end.timeIntervalSince(currentTime)))
    }

    private static func formatDuration(_ interval: TimeInterval) -> String {
        interval.durationHM
    }
}

/// Identifiable wrapper so a generated diagnostics file can drive a `.sheet(item:)`.
private struct DiagnosticsFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// What the tab tree is rebuilt on: the inputs a substance title or a looked-up
/// string reads outside SwiftUI's dependency tracking.
private struct RootIdentity: Hashable {
    let englishSubstanceNames: Bool
    let localization: String
}
