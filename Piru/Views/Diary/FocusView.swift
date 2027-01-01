import SwiftUI
import UserNotifications

/// A quiet timer, kept as the moment it ends: it goes on while Piru is closed.
@MainActor
@Observable
final class FocusTimer {
    static let shared = FocusTimer()

    static let lengths = [15, 25, 50]
    /// Under the app's own identifier grammar, with no type: the decoy journal
    /// puts it away with everything else that is not a med reminder.
    private static let notificationID = "piru.notif.focus.timer"

    private(set) var endsAt: Date?
    private(set) var minutes: Int
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults[.focusMinutes]
        minutes = Self.lengths.contains(stored) ? stored : 25
        endsAt = defaults[.focusEndsAt]
        // An end long past is a session that finished while Piru was away.
        if let endsAt, endsAt < .now { clear() }
    }

    func choose(_ minutes: Int) {
        guard endsAt == nil else { return }
        self.minutes = minutes
        defaults[.focusMinutes] = minutes
    }

    func start(now: Date = .now) {
        let end = now.addingTimeInterval(TimeInterval(minutes * 60))
        endsAt = end
        defaults[.focusEndsAt] = end
        schedule(at: end)
    }

    func stop() {
        clear()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }

    private func clear() {
        endsAt = nil
        defaults.remove(.focusEndsAt)
    }

    /// The share of the session that has gone by.
    func progress(at date: Date) -> Double {
        guard let endsAt else { return 0 }
        return min(1, max(0, 1 - endsAt.timeIntervalSince(date) / TimeInterval(minutes * 60)))
    }

    private func schedule(at end: Date) {
        let content = UNMutableNotificationContent(
            title: String(localized: "Time’s up"), body: String(localized: "Your focus session has ended."), category: "focus",
        )
        let minutes = minutes
        Task(name: "Schedule focus end") {
            guard await DoseNotificationManager.requestAuthorization(), endsAt == end else { return }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(minutes * 60), repeats: false)
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
        }
    }
}

/// Focus with Piru: they sit down with a book while you do your thing.
///
/// It counts nothing and earns nothing. Stopping early is only stopping.
struct FocusView: View {
    @State private var timer = FocusTimer.shared
    @State private var store = OutfitStore.shared
    @State private var pleased = 0
    @State private var isDone = false

    private enum Metrics {
        static let stageMinHeight: CGFloat = 220
        static let stageMaxHeight: CGFloat = 340
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                MascotStage(outfit: store.drawn, mood: .calm, pleased: pleased, atDesk: true)
                    .frame(minHeight: Metrics.stageMinHeight, maxHeight: Metrics.stageMaxHeight)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius))
                if let end = timer.endsAt {
                    FocusRunning(timer: timer, end: end) { finish() }
                } else {
                    FocusSetup(timer: timer, isDone: isDone) {
                        isDone = false
                        timer.start()
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.xxl)
        }
        .tabAccessoryClearance()
        .skinBackdrop()
        .navigationTitle("Focus with Piru")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .platformTopBarTrailing) { SceneryMenu() }
        }
    }

    private func finish() {
        timer.stop()
        isDone = true
        pleased += 1
    }
}

private struct FocusSetup: View {
    let timer: FocusTimer
    let isDone: Bool
    let start: () -> Void

    var body: some View {
        VStack(spacing: Spacing.xl) {
            Text(isDone ? "Focus session complete." : "Choose a focus duration.")
                .font(.headline)
                .multilineTextAlignment(.center)
            Picker("Minutes", selection: Binding(get: { timer.minutes }, set: timer.choose)) {
                ForEach(FocusTimer.lengths, id: \.self) { Text("\($0) min").tag($0) }
            }
            .pickerStyle(.segmented)
            Button(action: start) {
                Text("Start").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            if isDone {
                NavigationLink("Write Today’s Page", value: PushRoute.diary)
                    .font(.subheadline)
            }
        }
    }
}

private struct FocusRunning: View {
    let timer: FocusTimer
    let end: Date
    let finish: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: Spacing.xl) {
            Text(timerInterval: Date.now ... max(end, .now), countsDown: true)
                .font(.system(size: 52, weight: .semibold, design: .rounded).monospacedDigit())
                .multilineTextAlignment(.center)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ProgressView(value: timer.progress(at: context.date))
                    .onChange(of: context.date >= end, initial: true) { _, isOver in
                        if isOver { finish() }
                    }
            }
            .accessibilityHidden(true)
            Button(action: timer.stop) {
                Text("Stop")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 88, minHeight: IconSize.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("focus.stop")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, Date.now >= end { finish() }
        }
    }
}

/// What is behind Piru, from a menu.
struct SceneryMenu: View {
    @Environment(\.appNavigator) private var navigator
    @State private var store = OutfitStore.shared

    var body: some View {
        let access = WardrobeAccess.drawing
        Menu("Background", systemImage: "photo") {
            ForEach(MascotScenery.allCases.filter(access.shows)) { scenery in
                // A Toggle draws its checkmark in the menu's own leading column, so the
                // titles stay aligned.
                Toggle(isOn: Binding(
                    get: { store.outfit.background == scenery },
                    set: { _ in choose(scenery, access: access) },
                )) {
                    Text(scenery.title)
                    // A second Text in a menu item is its subtitle.
                    if !access.opens(scenery) { Text("Piru Pro") }
                }
            }
        }
    }

    private func choose(_ scenery: MascotScenery, access: WardrobeAccess) {
        if access.opens(scenery) {
            store.outfit.scenery = scenery.rawValue
        } else {
            navigator.present(.club(lead: .scenery))
        }
    }
}
