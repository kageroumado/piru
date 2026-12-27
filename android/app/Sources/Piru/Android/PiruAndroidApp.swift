// The Android entry point, standing in for Piru/PiruApp.swift (excluded: its `@main App`
// is Darwin-only). Skip's generated MainActivity shows `PiruRootView` and forwards the
// activity lifecycle to `PiruAppDelegate`. Launch and lifecycle policy is AppLaunch's, the
// same calls PiruApp makes; this host adds only what Android owns.

import Foundation
import SkipFuse
import SwiftData
import SwiftUI

/* SKIP @bridge */ public struct PiruRootView: View {
    /* SKIP @bridge */ public init() {}

    /// The store, the launch passes and every view sit behind `CatalogGate`, which copies the
    /// substance catalog onto the phone before anything can read it.
    public var body: some View {
        CatalogGate {
            JournalRoot()
                .task {
                    await PiruAndroidLaunch.finishLaunching()
                }
        }
        .modifier(ProblemReportPrompt())
    }
}

/// The journal that is showing, under App Lock's lock screen. `ProfileRoot` hands the tree
/// the active profile's store and rebuilds it when that changes, which is how the decoy
/// journal takes the place of the user's own and gives it back.
///
/// While Piru is locked the journal's views are not built at all, only the lock screen: a
/// sheet is drawn above everything in the window, so one a view opened itself would stay up
/// over a lock screen layered on top. Unbuilt, every view takes what it presented with it.
/// The navigator's sheets are dismissed too, or they would open again with the journal.
private struct JournalRoot: View {
    @State private var lock = AppLockStore.shared
    @State private var navigator = AppNavigator.shared

    var body: some View {
        // The journal opens on the first read of the launch's container.
        let _ = PiruAndroidLaunch.container
        Group {
            if lock.isLocked {
                AppLockScreen(isActive: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
            } else {
                ProfileRoot {
                    ContentView()
                }
            }
        }
        .onChange(of: lock.isLocked) { _, locked in
            if locked { navigator.dismissAll() }
        }
        .onChange(of: navigator.sheetStack.isEmpty) { _, isEmpty in
            if lock.isLocked, !isEmpty { navigator.dismissAll() }
        }
    }
}

/* SKIP @bridge */ public final class PiruAppDelegate: Sendable {
    /* SKIP @bridge */ public static let shared = PiruAppDelegate()

    private init() {}

    /// Runs from Application.onCreate, before any view or model reads the time zone.
    /* SKIP @bridge */ public func onInit() {
        CrashedTabRecovery.run()
        AndroidPlatform.adoptDeviceTimeZone()
        UNUserNotificationCenter.current().delegate = AndroidNotificationDelegate.shared
        PortableDataLog.install { category, message in
            Logger(subsystem: "PortableData", category: category).error("\(message, privacy: .public)")
        }
    }

    /// The user's languages, handed over before ``onInit()`` and whenever they change.
    /* SKIP @bridge */ public func onLanguagesChanged(_ tags: String) {
        AndroidPlatform.adoptDeviceLanguages(tags)
    }

    /* SKIP @bridge */ public func onTimeZoneChanged(_ identifier: String) {
        AndroidPlatform.adoptDeviceTimeZone(identifier)
    }

    /* SKIP @bridge */ public func onLaunch() {
        #if DEBUG
            Task.detached(name: "Sync interop vectors") { SyncInteropProbe.runIfAsked() }
        #endif
    }

    /// A return to the foreground. The activity also resumes as it launches, which on iOS is
    /// the launch task's work, so a resume counts only once the launch passes have run.
    /* SKIP @bridge */ public func onResume() {
        guard PiruAndroidLaunch.finishedLaunching else { return }
        AndroidPlatform.adoptDeviceTimeZone()
        MainActor.assumeIsolated {
            // Lock After counts from the last stop.
            AppLockStore.shared.returningToForeground()
        }
        AppLaunch.becameActive(container: PiruAndroidLaunch.activeContainer)
    }

    /// Pending edits are saved before Android may stop the process: autosave waits for the
    /// next main-actor turn, which a killed process never reaches.
    /* SKIP @bridge */ public func onPause() {
        guard PiruAndroidLaunch.finishedLaunching else { return }
        MainActor.assumeIsolated {
            try? PiruAndroidLaunch.activeContainer.flush()
        }
        Task { await AppLaunch.enteredBackground(container: PiruAndroidLaunch.activeContainer) }
    }

    /// Piru left the screen: the Lock After clock starts. A pause alone does not start it,
    /// since the biometric prompt and a permission dialog pause the activity without
    /// leaving it.
    /* SKIP @bridge */ public func onStop() {
        guard PiruAndroidLaunch.finishedLaunching else { return }
        MainActor.assumeIsolated {
            AppLockStore.shared.movedToBackground()
        }
    }
    /* SKIP @bridge */ public func onDestroy() {}
    /* SKIP @bridge */ public func onLowMemory() {}
}

/// After a crash, Piru opens on the first stock tab in the bar instead of the pinned screen it
/// last showed: a screen that crashes as it is drawn would otherwise end every launch, and the
/// user could never reach Settings ▸ Tabs to take it out. Runs before the navigator first reads
/// its saved selection.
nonisolated enum CrashedTabRecovery {
    /// Set as a process starts and cleared once its launch passes finish, which is after the
    /// first frame. Still set at the next start means that launch died early. Android 9 and 10
    /// report no exit reasons, so this marker is the only crash signal there.
    private static let unsettledKey = "CrashedTabRecovery.launchUnsettled"

    static func run(defaults: UserDefaults = .standard) {
        let previousLaunchDied = defaults.bool(forKey: unsettledKey)
        defaults.set(true, forKey: unsettledKey)
        guard let key = defaults.string(forKey: AppNavigator.selectedTabKey),
              case .pinned? = TabID(storageKey: key),
              previousLaunchDied || AndroidDiagnostics.hasUnseenProblem else { return }
        let layout = defaults.stringArray(forKey: TabLayoutStore.layoutKey)
            .map { TabLayout(storageKeys: $0).normalized() } ?? .default
        let stock = layout.visible.first { tab in
            if case .stock = tab { true } else { false }
        }
        guard let stock else { return }
        defaults.set(stock.storageKey, forKey: AppNavigator.selectedTabKey)
    }

    static func launchSettled(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: unsettledKey)
    }
}

@MainActor
enum PiruAndroidLaunch {
    /// Set once the launch passes have run; lifecycle callbacks wait for it.
    private(set) static var finishedLaunching = false
    private static var launch: Task<Void, Never>?

    /// Runs the launch passes once per process. Android recreates the root view with its
    /// activity, and a recreated root joins the launch already running, or returns at once
    /// when it has finished. The launch belongs to the process, so a root that goes away
    /// while waiting leaves it running.
    static func finishLaunching() async {
        if let launch {
            await launch.value
            return
        }
        let task = Task(name: "Finish launching") {
            AppUpdateCheck.shared.startLaunchCheck()
            await AppLaunch.finishLaunching(container: container)
            finishedLaunching = true
            CrashedTabRecovery.launchSettled()
        }
        launch = task
        await task.value
    }

    static let container: ModelContainer = {
        // iOS creates an app's Documents folder with its sandbox; Android's files/Documents
        // exists only once made, and the stores inside it cannot open without it.
        for directory in [FileManager.SearchPathDirectory.documentDirectory, .applicationSupportDirectory, .cachesDirectory] {
            if let url = FileManager.default.urls(for: directory, in: .userDomainMask).first {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
        let container = AppLaunch.openStore()
        AndroidRecentsCard.install()
        return container
    }()

    /// The store of the journal that is showing: the launch's, until the decoy journal
    /// takes its place or gives it back.
    static var activeContainer: ModelContainer {
        ProfileDirectory.shared.openedActiveContainer ?? container
    }
}
