#if DEBUG
    import SwiftData
    import SwiftUI
    #if canImport(UIKit)
        import UIKit
    #endif
    #if os(macOS)
        import AppKit
    #endif

    /// Walks the app through every screen worth a screenshot and has the host
    /// capture each one — the in-process half of `pipeline/screenshots.py`.
    /// The screens are ``ScreenshotCatalog``, one run is a ``ScreenshotPass``,
    /// and the host is reached through ``ScreenshotHostLink``; this type holds
    /// the launch arguments, the seams the app's views read, and ``Stage``.
    ///
    /// The tour is enabled by `-piruScreenshots <dir>` (an absolute path on the
    /// host, which a simulator app can write to). For each screen it navigates
    /// through `AppNavigator`, waits for the screen to settle, and then writes
    /// `<dir>/.tour/request.json` naming the file it wants. The host takes the
    /// screenshot with `simctl io screenshot` — so the status-bar override and
    /// every real pixel are in the picture — and answers with `<dir>/.tour/ack`.
    /// `<dir>/.tour/done.json` closes the run.
    ///
    /// A sandboxed Mac app can write to no directory the host can read, so on
    /// macOS the host passes `-piruScreenshotHost <url>` instead: each request
    /// is POSTed to `<url>/request` and the response is the ack; the report goes
    /// to `<url>/done`. The window is sized to `-piruScreenshotWindow <w>x<h>`
    /// (default 1280x820) so every capture has one frame. Either way the tour
    /// runs on its own store (`StoreRecovery.activeStoreName`).
    ///
    /// Screens are captured in the `piru` skin first, then a subset again in
    /// every other skin the picker offers (`Skin.available`), so a skin added to
    /// the enum is in the next pass with no change here. The language is the
    /// process's own (`-AppleLanguages`), so one launch is one locale.
    ///
    /// Arguments, all optional after the first:
    /// - `-piruScreenshots <dir>` — output directory; enables the tour.
    /// - `-piruScreenshotScreens all|charts|charts-static|<name,…>` — which
    ///   screens (default all). `charts` is every chart screen that draws the
    ///   journal, to run once per persona; `charts-static` the chart screens
    ///   that draw only the substance catalog, to run once.
    /// - `-piruScreenshotSkins all|none|<skin,…>` — which skins beyond `piru`.
    /// - `-piruScreenshotSkinScreens all|<name,…>` — screens per skin.
    /// - `-piruScreenshotSettle <seconds>` — wait after navigating (default 1.2).
    /// - `-piruWallpapers` — the root shows only the skin backdrop (no chrome,
    ///   no status bar) and the tour captures one frame per skin, as
    ///   `<skin>.png`, so each skin's scene can be used as a wallpaper.
    @MainActor
    enum ScreenshotTour {
        // MARK: - Launch arguments

        static var isRequested: Bool {
            argument(after: "-piruScreenshots") != nil
        }

        static var wantsWallpapers: Bool {
            ProcessInfo.processInfo.arguments.contains("-piruWallpapers")
        }

        private static func argument(after flag: String) -> String? {
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
            return args[i + 1]
        }

        private static func list(after flag: String) -> [String]? {
            guard let raw = argument(after: flag) else { return nil }
            return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }

        // MARK: - Seams

        /// Substances the interaction checker adds on its next appearance;
        /// `.tool(.interactions)` carries no payload, so the tour hands them
        /// over here. Read once by `takeStagedInteraction()`.
        private static var stagedInteraction: [String] = []

        static func takeStagedInteraction() -> [String] {
            defer { stagedInteraction = [] }
            return stagedInteraction
        }

        /// A search the quick-log dock runs on its next appearance, staging the
        /// recent it finds with the editor open; `.quickLog` carries no search
        /// text. Read once by `takeStagedDockSearch()`.
        private static var stagedDockSearch: String?

        static func takeStagedDockSearch() -> String? {
            defer { stagedDockSearch = nil }
            return stagedDockSearch
        }

        private static var stagedReceptorTarget: String?

        static func takeStagedReceptorTarget() -> String? {
            defer { stagedReceptorTarget = nil }
            return stagedReceptorTarget
        }

        private static var stagedTravelSubstance: String?

        static func takeStagedTravelSubstance() -> String? {
            defer { stagedTravelSubstance = nil }
            return stagedTravelSubstance
        }

        private static var stagedOpenEffectEstimates = false
        private static var mechanisticGeneration = 0
        private static var mechanisticTargetGeneration = 0

        static func takeStagedOpenEffectEstimates() -> Bool {
            defer { stagedOpenEffectEstimates = false }
            return stagedOpenEffectEstimates
        }

        static func signalMechanisticFinished() {
            mechanisticGeneration &+= 1
        }

        /// Chart control state with no route to carry it, each read once by the
        /// view that owns the control (`takeStagedChart(_:)`).
        struct ChartStage {
            var usageRange: UsageTimeRange?
            var usageMetric: UsageRankMetric?
            var usageSubstances: Set<String>?
            var usageEditsSections: Bool?
            var toleranceMode: ToleranceDetailMode?
            var calculatorSubstance: String?
            var doseTier: Int?
        }

        /// A chart with a selectable point the tour can preselect.
        enum ChartSelection: Hashable {
            case usageTrends
            case modeledLevels
            case receptorLoad
            case tolerance
        }

        private static var stagedChart = ChartStage()
        private static var stagedSelections: [ChartSelection: Date] = [:]

        static func takeStagedChart<Value>(_ field: WritableKeyPath<ChartStage, Value?>) -> Value? {
            defer { stagedChart[keyPath: field] = nil }
            return stagedChart[keyPath: field]
        }

        static func takeStagedSelection(_ chart: ChartSelection) -> Date? {
            stagedSelections.removeValue(forKey: chart)
        }

        // MARK: - Run

        private static var hasStarted = false

        /// Runs the whole tour. Call once the store is seeded and the substance
        /// batch cache is warm; returns when `done.json` is on disk.
        static func run(container: ModelContainer) async {
            // The launch hook re-runs when the root view reappears, as it does
            // after a full-screen presentation is dismissed; one tour per launch.
            guard let root = argument(after: "-piruScreenshots"), !hasStarted else { return }
            hasStarted = true
            let started = Date.now
            print("ScreenshotTour: now is \(DebugClock.now.formatted(date: .abbreviated, time: .shortened))\(DebugClock.override == nil ? " (wall clock)" : " (pinned)")")
            let settle = argument(after: "-piruScreenshotSettle").flatMap(Double.init) ?? 1.2
            let persona = argument(after: "-piruPersona")
            // A wallpaper is the backdrop alone, so there is nothing to stage.
            let wallpaper = ScreenshotCatalog.Screen(name: "wallpaper", stage: { _ in })
            let mainScreens = wantsWallpapers
                ? [wallpaper] : ScreenshotCatalog.select(list(after: "-piruScreenshotScreens"), persona: persona)
            let skinScreens = wantsWallpapers
                ? [wallpaper]
                : ScreenshotCatalog.select(list(after: "-piruScreenshotSkinScreens") ?? ScreenshotCatalog.skinScreenNames, persona: persona)
            let skins = selectSkins(list(after: "-piruScreenshotSkins"))

            let host = argument(after: "-piruScreenshotHost").flatMap(URL.init(string:))
            let tourDirectory = URL(filePath: root).appending(path: ".tour")
            try? FileManager.default.createDirectory(at: tourDirectory, withIntermediateDirectories: true)
            let link = ScreenshotHostLink(host: host, directory: tourDirectory)

            // No onboarding cover, no launch sheet on top of a capture.
            Defaults[.hasCompletedOnboarding] = true
            if let host {
                print("ScreenshotTour: posting each request to \(host.absoluteString)")
            }
            try? await Task.sleep(for: .seconds(1.5))
            print("ScreenshotTour: waiting for the substance catalog")
            await SubstanceStore.loaded()
            await waitForOwnership()

            // The stock bar in every capture, whatever this device's own layout.
            TabLayoutStore.shared.setEphemeral(.default)
            // Keep the owner profile's name and monogram in the running locale ("Me", not a
            // stale name or avatar persisted from an earlier locale's screenshot pass).
            if persona != "sharedNight" {
                let localizedMe = String(localized: "Me")
                let expectedAvatar = ProfileAvatar.monogram(for: localizedMe)
                var owner = ProfileDirectory.shared.owner
                if owner.name != localizedMe || owner.avatar != expectedAvatar {
                    owner.name = localizedMe
                    owner.avatar = expectedAvatar
                    try? ProfileDirectory.shared.update(owner)
                }
            }
            #if os(macOS)
                sizeWindow()
            #endif
            let stage = Stage(context: container.mainContext)
            let originalGrouping = stage.currentGrouping
            var pass = ScreenshotPass(
                mainScreens: mainScreens, skinScreens: skinScreens, skins: skins,
                settle: settle, persona: persona, wallpapers: wantsWallpapers, link: link,
            )
            var report = await pass.run(on: stage)
            await stage.reset()
            report.data = stage.journalFacts()
            stage.restoreGrouping(originalGrouping)
            TabLayoutStore.shared.setEphemeral(nil)

            report.seconds = Date.now.timeIntervalSince(started)
            await link.finish(report)
            print("ScreenshotTour: done — \(report.captured.count) captured, \(report.failed.count) failed, \(report.skipped.count) skipped")
        }

        private static func selectSkins(_ names: [String]?) -> [Skin] {
            let offered = Skin.available.filter { $0 != .piru }
            guard let names, names != ["all"] else { return offered }
            if names == ["none"] { return [] }
            let unknown = names.filter { name in !offered.contains { $0.rawValue == name } }
            if !unknown.isEmpty {
                print("ScreenshotTour: unknown skins \(unknown) — known: \(offered.map(\.rawValue).joined(separator: ", "))")
            }
            return offered.filter { names.contains($0.rawValue) }
        }

        /// `-piruOwnEverything` lands through `SkinShop.refreshOwned()`, which
        /// is async; a paid skin worn before it lands is refused.
        private static func waitForOwnership() async {
            guard ProcessInfo.processInfo.arguments.contains("-piruOwnEverything") else { return }
            print("ScreenshotTour: waiting for -piruOwnEverything")
            for _ in 0 ..< 100 where !SkinShop.shared.ownsEverything {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !SkinShop.shared.ownsEverything {
                print("ScreenshotTour: -piruOwnEverything did not land in 10 s; paid skins will be skipped")
            }
        }

        #if os(macOS)
            /// One frame for every capture, whatever size the window was restored at.
            private static func sizeWindow() {
                let raw = argument(after: "-piruScreenshotWindow") ?? "1280x820"
                let parts = raw.split(separator: "x").compactMap { Double($0) }
                guard parts.count == 2, let window = NSApp.windows.first(where: { $0.isVisible }) else {
                    print("ScreenshotTour: no visible window to size to \(raw) (\(NSApp.windows.count) windows)")
                    return
                }
                window.setContentSize(NSSize(width: parts[0], height: parts[1]))
                window.center()
            }
        #endif

        // MARK: - Stage

        /// The moves a screen is staged with.
        @MainActor
        struct Stage {
            let context: ModelContext
            private let navigator = AppNavigator.shared

            init(context: ModelContext) {
                self.context = context
            }

            /// Every sheet down, every stack popped to root, and the state a
            /// chart screen changed put back.
            func reset() async {
                var hadSheet = !navigator.sheetStack.isEmpty
                if HostState.shared.onboarding != nil {
                    HostState.shared.onboarding = nil
                    hadSheet = true
                }
                if HostState.shared.settings != nil {
                    HostState.shared.settings = nil
                    hadSheet = true
                }
                #if canImport(UIKit)
                    if let hosted = Self.hosted {
                        hosted.dismiss(animated: false)
                        Self.hosted = nil
                        hadSheet = true
                    }
                #endif
                navigator.dismissAll()
                navigator.resetAllPaths()
                ScreenshotTour.stagedChart = ChartStage()
                ScreenshotTour.stagedSelections = [:]
                ScreenshotTour.stagedReceptorTarget = nil
                ScreenshotTour.stagedTravelSubstance = nil
                ScreenshotTour.stagedOpenEffectEstimates = false
                restoreTouchedState()
                #if canImport(UIKit)
                    if hadSheet {
                        // A full-screen cover holding a nested dock sheet (Quick Log) or
                        // keyboard can take longer than 0.6 s to finish tearing down; wait
                        // until UIKit's presentation queue is empty so the next cover's
                        // nested sheet isn't dropped.
                        for _ in 0 ..< 60 where Self.hasPresentedController() {
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                        try? await Task.sleep(for: .seconds(0.3))
                    } else {
                        try? await Task.sleep(for: .seconds(0.2))
                    }
                #else
                    try? await Task.sleep(for: .seconds(hadSheet ? 0.6 : 0.2))
                #endif
            }

            // MARK: Chart state

            /// The defaults a screen changed, by name, each with the move that
            /// puts back the value it had before (or clears it when it was unset).
            private static var touchedDefaults: [String: () -> Void] = [:]
            private static var originalDisclosure: UserProfile?
            private static var originalLibraryMode: LibraryMode?
            private static var originalOwnerName: String?
            private static var originalOwnerAvatar: ProfileAvatar?

            func setOwnerName(_ name: String) {
                var owner = ProfileDirectory.shared.owner
                if Self.originalOwnerName == nil {
                    Self.originalOwnerName = owner.name
                    Self.originalOwnerAvatar = owner.avatar
                }
                owner.name = name
                owner.avatar = .monogram(for: name)
                try? ProfileDirectory.shared.update(owner)
            }

            func setShared<Value: DefaultsValue>(_ key: DefaultsKey<Value>, _ value: Value) {
                if Self.touchedDefaults[key.name] == nil {
                    let wasSet = Defaults.contains(key)
                    let original = Defaults[key]
                    Self.touchedDefaults[key.name] = {
                        if wasSet { Defaults[key] = original } else { Defaults.remove(key) }
                    }
                }
                Defaults[key] = value
            }

            func disclosure(_ tier: UserProfile) {
                if Self.originalDisclosure == nil {
                    Self.originalDisclosure = UserProfileStore.shared.disclosureTier
                }
                UserProfileStore.shared.setDisclosureTier(tier)
            }

            func libraryMode(_ mode: LibraryMode) {
                if Self.originalLibraryMode == nil {
                    Self.originalLibraryMode = UserProfileStore.shared.libraryMode
                }
                UserProfileStore.shared.setLibraryMode(mode)
            }

            func restoreTouchedState() {
                for restore in Self.touchedDefaults.values {
                    restore()
                }
                Self.touchedDefaults = [:]
                if let tier = Self.originalDisclosure {
                    UserProfileStore.shared.setDisclosureTier(tier)
                    Self.originalDisclosure = nil
                }
                if let mode = Self.originalLibraryMode {
                    UserProfileStore.shared.setLibraryMode(mode)
                    Self.originalLibraryMode = nil
                }
                if let name = Self.originalOwnerName {
                    var owner = ProfileDirectory.shared.owner
                    owner.name = name
                    if let avatar = Self.originalOwnerAvatar {
                        owner.avatar = avatar
                    }
                    try? ProfileDirectory.shared.update(owner)
                    Self.originalOwnerName = nil
                    Self.originalOwnerAvatar = nil
                }
            }

            /// Waits up to 15 s for `SessionDetailView`'s off-main mechanistic
            /// effect simulation to complete (Debug builds run unoptimized ODE
            /// ensembles that can take 2–5 s).
            func waitForMechanistic() async {
                let target = ScreenshotTour.mechanisticTargetGeneration
                for _ in 0 ..< 150 {
                    if ScreenshotTour.mechanisticGeneration >= target { return }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }

            /// Marks the start of a wait for `SessionDetailView`'s mechanistic
            /// simulation; `waitForMechanistic()` returns once it finishes.
            func prepareMechanisticWait() {
                ScreenshotTour.mechanisticTargetGeneration = ScreenshotTour.mechanisticGeneration &+ 1
            }

            func interaction(_ substances: [String]) {
                ScreenshotTour.stagedInteraction = substances
            }

            func dockSearch(_ query: String) {
                ScreenshotTour.stagedDockSearch = query
            }

            func receptorTarget(_ target: String) {
                ScreenshotTour.stagedReceptorTarget = target
            }

            func travelSubstance(_ substance: String) {
                ScreenshotTour.stagedTravelSubstance = substance
            }

            func openEffectEstimates() {
                ScreenshotTour.stagedOpenEffectEstimates = true
            }

            func onboarding(path: [OnboardingRoute] = [], selected: Set<LogKind> = []) {
                HostState.shared.onboarding = .init(flow: .staged(path: path, selected: selected))
            }

            func settingsScreen(_ screen: HostState.SettingsDetail) {
                HostState.shared.settings = .init(screen: screen)
            }

            /// Opens Usage with its range, measure and substance filter set.
            func usage(
                range: UsageTimeRange, metric: UsageRankMetric = .commonDoses, substances: Set<String> = [],
                editsSections: Bool = false,
            ) async {
                ScreenshotTour.stagedChart.usageRange = range
                ScreenshotTour.stagedChart.usageMetric = metric
                ScreenshotTour.stagedChart.usageSubstances = substances
                ScreenshotTour.stagedChart.usageEditsSections = editsSections
                await push(.insight(.usage), in: .insights)
            }

            func select(_ chart: ChartSelection, at date: Date) {
                ScreenshotTour.stagedSelections[chart] = date
            }

            func toleranceMode(_ mode: ToleranceDetailMode) {
                ScreenshotTour.stagedChart.toleranceMode = mode
            }

            func calculator(_ substance: String) {
                ScreenshotTour.stagedChart.calculatorSubstance = substance
            }

            func doseTier(_ tier: Int) {
                ScreenshotTour.stagedChart.doseTier = tier
            }

            func busiestSession() -> Session? {
                let sessions = (try? context.fetch(FetchDescriptor<Session>())) ?? []
                return sessions.max { lhs, rhs in
                    let left = lhs.doses?.count ?? 0
                    let right = rhs.doses?.count ?? 0
                    return left == right ? lhs.startDate < rhs.startDate : left < right
                }
            }

            func newestEntry() -> DoseEntry? {
                var descriptor = FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            /// The `count` substances with the most entries in the last `days`
            /// days, each by its dose title: the name Usage's substance filter
            /// keys on ("Estradiol Valerate", "Concerta").
            func mostLoggedSubstances(_ count: Int, days: Int) -> [String] {
                let since = DebugClock.now.addingTimeInterval(-Double(days) * 86_400)
                let entries = (try? context.fetch(FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.timestamp >= since }))) ?? []
                let tally = Dictionary(grouping: entries) { DoseTitle.resolve(for: $0) }.mapValues(\.count)
                return tally.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                    .prefix(count).map(\.key)
            }

            /// What the journal holds, for the capture index.
            func journalFacts() -> [String: String] {
                let entries = (try? context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))) ?? []
                let calendar = Calendar.current
                var facts = [
                    "entries": "\(entries.count)",
                    "substances": "\(Set(entries.map(\.substance)).count)",
                    "sessions": "\((try? context.fetchCount(FetchDescriptor<Session>())) ?? 0)",
                    "myMeds": "\((try? context.fetchCount(FetchDescriptor<DailyDoseItem>())) ?? 0)",
                    "labs": "\((try? context.fetchCount(FetchDescriptor<LabMeasurement>())) ?? 0)",
                    "daysWithEntries": "\(Set(entries.map { calendar.startOfDay(for: $0.timestamp) }).count)",
                    "now": DebugClock.now.formatted(.iso8601),
                ]
                if let first = entries.first?.timestamp, let last = entries.last?.timestamp {
                    facts["first"] = first.formatted(.iso8601)
                    facts["last"] = last.formatted(.iso8601)
                    facts["spanDays"] = "\(Int((DebugClock.now.timeIntervalSince(first) / 86_400).rounded(.up)))"
                }
                return facts
            }

            /// Scrolls the frontmost screen's main scroll view down `pages`
            /// screens, one at a time so lazy content lays out on the way.
            func scroll(pages: Int) async {
                #if canImport(UIKit)
                    try? await Task.sleep(for: .seconds(1.2))
                    for _ in 0 ..< pages {
                        guard let scrollView = Self.mainScrollView() else {
                            print("ScreenshotTour: no scroll view on screen")
                            return
                        }
                        let inset = scrollView.adjustedContentInset
                        let step = (scrollView.bounds.height - inset.top - inset.bottom) * 0.85
                        let bottom = max(-inset.top, scrollView.contentSize.height - scrollView.bounds.height + inset.bottom)
                        let y = min(scrollView.contentOffset.y + step, bottom)
                        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
                        try? await Task.sleep(for: .seconds(0.5))
                    }
                #endif
            }

            /// Waits (up to 60 s) until the frontmost screen shows no spinning
            /// progress indicator, so a slow model is captured with its result.
            func waitWhileLoading() async {
                #if canImport(UIKit)
                    try? await Task.sleep(for: .seconds(0.8))
                    for _ in 0 ..< 120 {
                        guard let root = Self.topViewController()?.view, Self.hasSpinner(in: root) else { return }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    print("ScreenshotTour: still loading after 60 s")
                #endif
            }

            #if canImport(UIKit)
                private static func hasSpinner(in view: UIView) -> Bool {
                    guard !view.isHidden, view.alpha > 0.01, view.window != nil else { return false }
                    if let spinner = view as? UIActivityIndicatorView, spinner.isAnimating { return true }
                    return view.subviews.contains(where: hasSpinner(in:))
                }

                /// A screen with no route of its own, presented over the app.
                private static var hosted: UIViewController?

                /// The interaction timeline for a pair, as the checker opens it
                /// from a warning row.
                func hostInteractionTimeline(_ first: String, _ second: String) {
                    guard let warning = InteractionChecker.checkBatch([first, second], against: [], policy: .explore).first,
                          let top = Self.topViewController()
                    else {
                        print("ScreenshotTour: no interaction between \(first) and \(second)")
                        return
                    }
                    let root = NavigationStack {
                        InteractionTimelineView(
                            substanceA: warning.substanceA, substanceB: warning.substanceB,
                            severity: warning.severity, mechanism: warning.description,
                        )
                    }
                    .modelContainer(context.container)
                    let host = UIHostingController(rootView: root)
                    host.modalPresentationStyle = .overFullScreen
                    top.present(host, animated: false)
                    Self.hosted = host
                }

                /// Whether a navigation controller in the key window is mid-transition.
                private static func hasNavigationTransition() -> Bool {
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows).first(where: \.isKeyWindow)
                    func transitioning(_ controller: UIViewController) -> Bool {
                        if let navigation = controller as? UINavigationController, navigation.transitionCoordinator != nil {
                            return true
                        }
                        return controller.children.contains(where: transitioning)
                    }
                    return window?.rootViewController.map(transitioning) ?? false
                }

                private static func hasPresentedController() -> Bool {
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows).first(where: \.isKeyWindow)
                    return window?.rootViewController?.presentedViewController != nil
                }

                private static func topViewController() -> UIViewController? {
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows).first(where: \.isKeyWindow)
                    var top = window?.rootViewController
                    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
                        top = presented
                    }
                    return top
                }

                /// The largest vertically scrolling view on screen in the
                /// frontmost view controller.
                private static func mainScrollView() -> UIScrollView? {
                    guard let root = topViewController()?.view, let window = root.window else { return nil }
                    var best: UIScrollView?
                    var bestArea: CGFloat = 0
                    func visit(_ view: UIView) {
                        guard !view.isHidden, view.alpha > 0.01 else { return }
                        if let scroll = view as? UIScrollView,
                           scroll.contentSize.height > scroll.bounds.height + 20, scroll.bounds.height > 300 {
                            let frame = scroll.convert(scroll.bounds, to: window).intersection(window.bounds)
                            let area = frame.isNull ? 0 : frame.width * frame.height
                            if area > bestArea {
                                best = scroll
                                bestArea = area
                            }
                        }
                        view.subviews.forEach(visit)
                    }
                    visit(root)
                    return best
                }
            #else
                /// The Mac tour has no window of its own to present over.
                func hostInteractionTimeline(_ first: String, _ second: String) {
                    print("ScreenshotTour: the interaction timeline for \(first) and \(second) is hosted on iOS only")
                }
            #endif

            func tab(_ tab: TabID) {
                navigator.select(tab)
            }

            /// Opens `route` on `tab`'s root, once the tab shows and its stack
            /// has finished popping: a stack that goes straight from one pushed
            /// screen to another, or takes a push while a pop still animates,
            /// comes up without its navigation bar (no title, the content 52 pt
            /// higher).
            func push(_ route: PushRoute, in tab: TabID) async {
                navigator.select(tab)
                navigator.setPath([], in: tab)
                await settleNavigation()
                navigator.setPath([route], in: tab)
            }

            /// Waits until no navigation stack is animating a push or pop.
            private func settleNavigation() async {
                try? await Task.sleep(for: .milliseconds(150))
                #if canImport(UIKit)
                    for _ in 0 ..< 30 where Self.hasNavigationTransition() {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                #endif
            }

            /// The Library, in its own tab or pushed in Tools.
            func library() {
                navigator.setPath([], in: .tools)
                navigator.open(.library, home: .tools)
            }

            func present(_ sheet: SheetRoute) {
                navigator.present(sheet)
            }

            /// Waits out a sheet's presentation, so a push onto its stack
            /// lands on a settled sheet.
            func settleSheet() async {
                try? await Task.sleep(for: .seconds(0.8))
            }

            /// Pushes onto the top sheet's own stack.
            func pushInSheet(_ route: PushRoute) {
                navigator.push(route)
            }

            func med(product: String) -> DailyDoseItem? {
                var descriptor = FetchDescriptor<DailyDoseItem>(predicate: #Predicate { $0.productName == product })
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            func inventoryItem(of substance: String) -> InventoryItem? {
                var descriptor = FetchDescriptor<InventoryItem>(predicate: #Predicate { $0.substance == substance })
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            func grouping(_ grouping: JournalGrouping) {
                Defaults[.journalGrouping] = grouping
            }

            /// The grouping the device had before the tour, `nil` when it chose
            /// none, so the run can put it back: it lives in the App Group
            /// defaults the real app reads.
            var currentGrouping: JournalGrouping? {
                Defaults.contains(.journalGrouping) ? Defaults[.journalGrouping] : nil
            }

            func restoreGrouping(_ grouping: JournalGrouping?) {
                if let grouping { Defaults[.journalGrouping] = grouping } else { Defaults.remove(.journalGrouping) }
            }

            func sessionID(titled title: String) -> UUID? {
                session(titled: title)?.id
            }

            func session(titled title: String) -> Session? {
                var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.title == title })
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            func newestEntry(of substance: String) -> DoseEntry? {
                var descriptor = FetchDescriptor<DoseEntry>(
                    predicate: #Predicate { $0.substance == substance },
                    sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
                )
                descriptor.fetchLimit = 1
                return try? context.fetch(descriptor).first
            }

            /// Focuses the Search tab's field and types `query` through UIKit:
            /// the field is a `UISearchTextField` under SwiftUI's `.searchable`,
            /// and its `editingChanged` action is what feeds the text binding.
            func search(_ query: String) async {
                #if canImport(UIKit)
                    try? await Task.sleep(for: .seconds(0.6))
                    guard let field = Self.searchField() else {
                        print("ScreenshotTour: no search field on screen")
                        return
                    }
                    field.becomeFirstResponder()
                    try? await Task.sleep(for: .seconds(0.4))
                    field.text = query
                    field.sendActions(for: .editingChanged)
                #endif
            }

            #if canImport(UIKit)
                private static func searchField() -> UISearchTextField? {
                    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                        for window in scene.windows {
                            if let field = searchField(in: window) { return field }
                        }
                    }
                    return nil
                }

                private static func searchField(in view: UIView) -> UISearchTextField? {
                    if let field = view as? UISearchTextField { return field }
                    for subview in view.subviews {
                        if let field = searchField(in: subview) { return field }
                    }
                    return nil
                }
            #endif
        }
    }
#endif
