import BackgroundTasks
import SwiftData
import SwiftUI
import UserNotifications
import WidgetKit
#if canImport(UIKit)
    import UIKit
#endif

// A UIKit background-execution assertion that ends itself exactly once —
// explicitly via ``end()`` when the protected work finishes, or from the
// system's expiration handler if time runs out first.
#if canImport(UIKit)
    @MainActor
    private final class BackgroundTaskAssertion {
        private var id: UIBackgroundTaskIdentifier = .invalid

        init(name: String) {
            id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
                self?.end()
            }
        }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
#endif

// MARK: - App

/// The iOS and macOS host. The launch and lifecycle policy is ``AppLaunch``,
/// shared with the Android host; this type adds what only Apple platforms have.
@main
struct PiruApp: App {
    /// True when Xcode launched the app solely as the unit-test host.
    /// Skipping production launch work keeps the main actor and global
    /// singletons idle while tests run.
    private static let isRunningUnitTests =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Whose journal is open, and its store. The root view reads the store from
    /// here, so a profile switch rebuilds the tree on the new one.
    private let profiles = ProfileDirectory.shared
    @Environment(\.scenePhase) private var scenePhase
    // Receives the push token and the relay's silent pushes (RemoteWake).
    #if canImport(UIKit)
        @UIApplicationDelegateAdaptor(PiruAppDelegate.self) private var appDelegate
    #else
        @NSApplicationDelegateAdaptor(PiruAppDelegate.self) private var appDelegate
    #endif

    init() {
        if Self.isRunningUnitTests {
            // Start the off-main catalog batch prewarm at host launch so
            // synchronous tests that read `SubstanceStore.shared.all` find
            // the cache warm without running the rest of production startup.
            _ = SubstanceStore.shared
            return
        }

        // Release every GRDB lock when the app is backgrounded, before the first
        // connection opens (the store probe in `openStore` is one): a lock held
        // into suspension is a 0xdead10cc kill. See DatabaseSuspension.
        DatabaseSuspension.install()
        SubstanceStore.beginLoading()

        // The lock screen and the app-switcher blur, over every scene from
        // its first frame.
        #if os(iOS)
            PrivacyShieldWindows.shared.install()
            // Seal When iPhone Locks: what waited for the unlock happens now.
            Self.unlockObserver = NotificationCenter.default.addObserver(
                of: UIApplication.self, for: .protectedDataDidBecomeAvailable,
            ) { _ in
                Task(name: "Protected data available") {
                    await PrivacyEffects.protectedDataBecameAvailable()
                }
            }
        #endif

        // Here on an ordinary launch; at the first unlock on one that came
        // before it, which reads every file as empty. See ProtectedData.
        let openedAtLaunch = ProtectedData.shared.isAvailable
        ProtectedData.shared.onAvailable {
            Self.openJournal(afterLockedLaunch: !openedAtLaunch)
        }

        // Routes notification taps (routine reminders carry a piru:// deep
        // link). The center holds its delegate weakly — the shared instance
        // keeps it alive.
        UNUserNotificationCenter.current().delegate = DoseNotificationDelegate.shared
        RemoteWake.install()

        #if os(macOS)
            // App Lock runs with or without a window open: the menu bar item
            // reads the journal without one.
            MacAppLock.install()
            Self.installMenuBar()
            AgentMenuBarPending.install()
            // Off until the person turns it on in Settings ▸ AI & Agents.
            AgentHost.shared.install()
        #endif

        #if os(iOS)
            BGTaskScheduler.shared.register(
                forTaskWithIdentifier: LiveActivityManager.backgroundTaskIdentifier,
                using: .main,
            ) { task in
                guard let task = task as? BGAppRefreshTask else { return }
                LiveActivityManager.shared.handleBackgroundRefresh(task)
            }
            DoseNotificationManager.registerReminderResync()
        #endif
    }

    #if os(iOS)
        /// Seal When iPhone Locks' unlock observer. The center removes an
        /// observer once its token is released.
        private static var unlockObserver: NotificationCenter.ObservationToken?

        /// Returns once the app is active: at once if it is.
        private static func untilActive() async {
            let activations = NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification)
            guard UIApplication.shared.applicationState != .active else { return }
            for await _ in activations {
                return
            }
        }
    #endif

    /// Everything that reads what the app keeps on disk, run once it can be
    /// read: the language and skin choices, the legacy handoff, the journal
    /// store and every store-backed singleton, and the skin purchases.
    private static func openJournal(afterLockedLaunch: Bool) {
        // Settings ▸ Language, before the journal's views look up a string.
        AppLanguageModel.applyAtLaunch()

        // The privacy choices read while the files were unreadable read as
        // unset, App Lock among them: they are read again before the journal
        // opens, so it opens behind its lock.
        if afterLockedLaunch { PrivacyEffects.reloadAfterLockedLaunch() }

        // Opening the store reads, and on an update migrates, the App Group
        // SQLite file, and `init` also runs for prewarmed and background
        // launches, which iOS may suspend at any point. A suspension while
        // SQLite holds a lock there is a 0xdead10cc kill, so ask for the
        // process to stay up until the store is open. See BackgroundActivity.
        let storeOpening = BackgroundActivity.hold("Open journal store")

        // Also binds every store-backed singleton (StoreBinding), among them
        // the Log Dose action's container — App Intents launch the app before
        // performing, so it is set before any `perform()` — and the Apple
        // Watch sync, which always writes into the owner's journal.
        AppLaunch.openStore()
        storeOpening.end()

        // A skin store made while the files were unreadable holds the default
        // skin; it reads the person's choice now.
        if afterLockedLaunch { SkinStore.shared.reloadFromDefaults() }

        // Reads what this person owns and starts listening for purchases that
        // land outside a purchase call (Ask to Buy, refunds, another device).
        SkinShop.shared.start()
        #if !os(Android)
            OutfitStore.shared.changed = MascotWidgetPictures.outfitChanged
            MascotWidgetPictures.refreshAtLaunch()
        #endif
        #if os(iOS)
            Task(name: "Rest a closed app icon") {
                await SkinShop.shared.handoverResolved()
                AppIconView.restIfClosed()
            }
        #endif
    }

    #if DEBUG
        private static let forcesDifferentiateWithoutColor =
            ProcessInfo.processInfo.arguments.contains("-piruDifferentiateWithoutColor")
    #endif

    #if os(macOS)
        /// The journal window's scene, which ``MainWindow`` opens again once
        /// every window was closed.
        static let mainWindowID = "main"
    #endif

    var body: some Scene {
        #if os(macOS)
            WindowGroup(id: Self.mainWindowID) {
                window
                    // The sidebar's minimum plus a record column the toolbar and its tabs fit over.
                    .frame(minWidth: 760, minHeight: 560)
            }
            // Room for the sidebar, a journal column and the Log sheet over it.
            .defaultSize(width: 1100, height: 760)
            .windowResizability(.contentMinSize)
            .commands {
                SettingsCommands()
                ProfileCommands(directory: profiles)
            }
            .onChange(of: scenePhase) { _, phase in scenePhaseChanged(phase) }

            PiruMenuBar()
        #else
            WindowGroup {
                window
            }
            .onChange(of: scenePhase) { _, phase in scenePhaseChanged(phase) }
        #endif
    }

    @ViewBuilder
    private var window: some View {
        if Self.isRunningUnitTests {
            Color.clear
                .task {
                    await SubstanceStore.loaded()
                }
        } else {
            ProfileRoot {
                SkinnedRoot {
                    root
                }
            }
            #if !os(iOS)
            .privacyShield()
            #endif
            #if DEBUG && os(iOS)
            .statusBarHidden(ScreenshotTour.wantsWallpapers)
            #endif
            .task {
                #if os(iOS)
                    // A push or background task woke the app: its own handler does that
                    // work with background time to cover it. The launch passes write the
                    // journal and sync files with none, and a write still running when iOS
                    // suspends the app is a 0xdead10cc kill, so they wait for the user.
                    if DatabaseSuspension.launchedInBackground() {
                        await Self.untilActive()
                        guard !Task.isCancelled else { return }
                    }
                #elseif os(macOS)
                    // Piru opened at login into the menu bar ran them without a window.
                    Self.windowOpened = true
                    if let windowless = Self.windowlessLaunch {
                        await windowless.value
                        return
                    }
                #endif
                await Self.runLaunchPasses()
            }
        }
    }

    private func scenePhaseChanged(_ phase: ScenePhase) {
        guard !Self.isRunningUnitTests else { return }
        // Only an unlocked device brings the app forward, so this is also
        // where a missed availability notification is caught up on.
        if phase == .active {
            ProtectedData.shared.refresh()
            StoreSeal.runWaitingWork()
        }
        if phase != .inactive { AppNavigator.shared.markForeground(phase == .active) }
        if phase == .active, let container = profiles.journalContainer {
            AppLaunch.becameActive(container: container)
        }
        if phase == .background {
            enterBackground()
        }
    }

    /// The launch passes over the open journal, once its files can be read.
    private static func runLaunchPasses() async {
        await ProtectedData.shared.waitUntilAvailable()
        guard ProtectedData.shared.isAvailable,
              let container = ProfileDirectory.shared.openedActiveContainer else { return }
        WidgetCenter.shared.reloadAllTimelines()
        await AppLaunch.finishLaunching(container: container, hooks: launchHooks)
    }

    #if os(macOS)
        /// A journal window ran the launch passes, or is waiting on the ones
        /// run without it.
        private static var windowOpened = false
        /// The launch passes run while no window had opened: Piru opened at
        /// login into the menu bar.
        private static var windowlessLaunch: Task<Void, Never>?

        private enum MenuBarLaunch {
            /// How long a launch with the menu bar item waits for its window
            /// before running the launch passes without one. A window macOS
            /// restores or opens at launch is up well inside it.
            static let windowGrace: Duration = .seconds(3)
        }

        /// Puts Piru in the menu bar while Settings ▸ Show Piru in Menu Bar
        /// is on, and runs the launch passes if no window opens to run them.
        private static func installMenuBar() {
            let settings = MenuBarSettings.shared
            settings.shownChanged = { shown in
                if shown {
                    MenuBarModel.shared.start()
                } else {
                    MenuBarModel.shared.stop()
                }
            }
            guard settings.isShown else { return }
            MenuBarModel.shared.start()
            Task(name: "Launch passes without a window") {
                try? await Task.sleep(for: MenuBarLaunch.windowGrace)
                guard !Self.windowOpened, Self.windowlessLaunch == nil else { return }
                Self.windowlessLaunch = Task(name: "Launch passes") { await Self.runLaunchPasses() }
            }
        }
    #endif

    @ViewBuilder
    private var root: some View {
        #if DEBUG
            if ScreenshotTour.wantsWallpapers {
                ScreenshotTour.WallpaperCanvas()
            } else {
                // `-piruDifferentiateWithoutColor` turns the setting on
                // for this launch: the simulator's Accessibility
                // preference can't be set from simctl.
                ContentView()
                    .modifier(ScreenshotTour.HostModifier())
                    .transformEnvironment(\._accessibilityDifferentiateWithoutColor) { value in
                        if Self.forcesDifferentiateWithoutColor { value = true }
                    }
            }
        #else
            ContentView()
        #endif
    }

    /// HealthKit work at the launch task's fixed points.
    private static var launchHooks: AppLaunch.Hooks {
        AppLaunch.Hooks(
            passesFinished: {
                // If the user connected Apple Health for body weight, silently refresh it
                // (no prompt). On a revoked/empty read we deliberately KEEP the last-known weight
                // rather than clear it — a slightly stale real weight beats reverting to the 60 kg
                // population default. The Body Weight screen surfaces the empty-read state so the
                // user can re-grant access or update it.
                if UserProfileStore.shared.weightSource == .healthKit {
                    Task { await HealthKitBodyMass.shared.syncLatest() }
                }
                if UserProfileStore.shared.sleepScheduleSource == .healthKit {
                    Task { await HealthKitVitals.shared.syncHabitualSleepSchedule() }
                }
            },
        )
    }

    private func enterBackground() {
        // Tear down any live keyboard before suspension. Suspending with
        // a first responder up can strand UIKit's scene-level keyboard
        // state, and every sheet presented after foregrounding then lays
        // out keyboard-avoiding — the QuickLog dock floats one keyboard
        // height above the bottom with a dead touch zone below it.
        #if canImport(UIKit)
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil,
            )
        #endif
        // The owner's journal is the one backed up, and the one every
        // shortcut and wake finds bound while the app is out of sight.
        let leaving = ProfileSwitcher.leaveLinkedProfile(directory: profiles)
        // A journal never opened has nothing to back up.
        guard let container = profiles.journalContainer else { return }
        // Hold a background-execution assertion across the await so
        // iOS can't suspend the process mid-write; ended on completion
        // or expiration, whichever comes first. The owner's journal
        // finishes opening first, so its passes write before the seal.
        #if canImport(UIKit)
            let assertion = BackgroundTaskAssertion(name: "AutomaticBackup")
            Task {
                defer { assertion.end() }
                await leaving?.value
                await AppLaunch.enteredBackground(container: container)
            }
        #else
            Task {
                await leaving?.value
                await AppLaunch.enteredBackground(container: container)
            }
        #endif
    }
}
