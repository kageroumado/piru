import AppKit
import Observation
import SwiftUI

// MARK: - Scene

/// Piru in the menu bar, while Settings ▸ Show Piru in Menu Bar is on.
struct PiruMenuBar: Scene {
    @State private var settings = MenuBarSettings.shared

    var body: some Scene {
        MenuBarExtra(isInserted: shownBinding) {
            MenuBarPopover()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }

    /// The person can also drag the item out of the menu bar, which turns
    /// the switch off.
    private var shownBinding: Binding<Bool> {
        Binding(
            get: { settings.isShown },
            set: { settings.setShown($0) },
        )
    }
}

// MARK: - Agent seams

/// What an agent puts in the menu bar's popover. Both are empty, and draw
/// nothing, until an agent feature sets them.
@Observable
@MainActor
final class MenuBarAgentSlots {
    static let shared = MenuBarAgentSlots()

    /// The agent action waiting on the person, drawn above the session.
    var pendingAction: AnyView?
    /// One line about the agent's connection, drawn as the popover's last row.
    var status: AnyView?

    private init() {}
}

// MARK: - Popover

/// Where the session is, and one click to log a dose or open Piru.
struct MenuBarPopover: View {
    @State private var lock = AppLockStore.shared
    @State private var privacy = PrivacyStore.shared
    @State private var slots = MenuBarAgentSlots.shared
    @State private var catalogReady = SubstanceStore.shared.isBatchCacheWarm

    private enum Layout {
        static let width: CGFloat = 360
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            if !lock.isLocked, MenuBarModel.journalIsOpen {
                if let pending = slots.pendingAction {
                    pending
                }
                if catalogReady {
                    MenuBarSession(hidesDetails: privacy.hidesDetails)
                }
                MenuBarActions(journalOpen: true)
                if let status = slots.status {
                    status
                }
            } else {
                MenuBarClosedNotice(isLocked: lock.isLocked || StoreLaunchState.shared.sealedUntilUnlock)
                MenuBarActions(journalOpen: false)
            }
        }
        .padding(Spacing.xxl)
        .frame(width: Layout.width)
        .fontDesign(SkinStore.shared.current.fontDesign)
        .tint(Theme.accent)
        // Lock After may have run out while Piru was in the background.
        .onAppear { lock.lockIfDue() }
        .task {
            guard !catalogReady else { return }
            await SubstanceStore.loaded()
            catalogReady = true
        }
    }
}

/// Why the popover shows no session: Piru is locked, or the journal isn't open.
/// A `ContentUnavailableView` has no height of its own in a menu bar window,
/// so it collapses to nothing there.
private struct MenuBarClosedNotice: View {
    let isLocked: Bool

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: isLocked ? "lock.fill" : "book.closed")
                .font(.title2)
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
            Group {
                if isLocked {
                    Text("Unlock to Open Your Journal")
                } else {
                    Text("Open Piru to see your session here.")
                }
            }
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The session's graph and one row per active dose, read again each minute.
private struct MenuBarSession: View {
    let hidesDetails: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let states = ActiveSessionManager.shared.activeSubstanceStates.filter { $0.endDate > context.date }
            if states.isEmpty {
                Text("Nothing active right now")
                    .foregroundStyle(Theme.secondaryLabel)
            } else {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    // Curve colors name the doses as surely as their titles.
                    if !hidesDetails {
                        MenuBarSessionGraph(states: states, now: context.date)
                    }
                    ForEach(states, id: \.self) { state in
                        MenuBarDoseRow(state: state, now: context.date, hidesDetails: hidesDetails)
                    }
                }
            }
        }
    }
}

private struct MenuBarSessionGraph: View {
    let states: [ActiveSubstanceState]
    let now: Date

    @AppStorage("stackRedoses", store: UserDefaults(suiteName: AppIdentity.appGroup)) private var stackRedoses = true

    private enum Layout {
        static let height: CGFloat = 64
    }

    var body: some View {
        TimelineGraphView(substances: states, currentTime: now, compact: true, stackRedoses: stackRedoses)
            .equatable()
            .frame(height: Layout.height)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.medium))
            .clipShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.medium))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A dose: its color and title, the phase it is in, and the next phase with
/// the time until it. With Hide Details on, only the phases and the time.
private struct MenuBarDoseRow: View {
    let state: ActiveSubstanceState
    let now: Date
    let hidesDetails: Bool

    var body: some View {
        let phase = DosePhase.at(state, elapsedMinutes: max(0, now.timeIntervalSince(state.doseTimestamp) / 60))
        let next = LiveActivitySummary.nextTransition(in: [state], asOf: now)
        HStack(spacing: Spacing.md) {
            if !hidesDetails {
                Circle()
                    .fill(state.tint.color)
                    .frame(width: IconSize.dot, height: IconSize.dot)
                Text(verbatim: state.displayLabel())
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Label {
                Text(phase.name)
            } icon: {
                Image(systemName: DosePhaseGlyph.current(phase))
            }
            .foregroundStyle(Theme.secondaryLabel)
            Spacer(minLength: Spacing.md)
            if let next {
                MenuBarNextPhase(next: next, now: now)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// "↘ in 1h 40m": the glyph of the phase that comes next and the time to it.
private struct MenuBarNextPhase: View {
    let next: LiveActivitySummary.Transition
    let now: Date

    var body: some View {
        let countdown = MenuBarFace.countdown(minutes: MenuBarFace.wholeMinutes(until: next.date, from: now))
        HStack(spacing: Spacing.xs) {
            Image(systemName: next.phase.symbolName)
                .accessibilityLabel(Text(next.phase.title))
            Text("in \(countdown)")
                .monospacedDigit()
        }
    }
}

// MARK: - Actions

private struct MenuBarActions: View {
    /// Log Dose and Quit Piru show only while the journal is open; locked,
    /// the one way on is through Piru's own lock screen.
    let journalOpen: Bool

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: Spacing.md) {
            if journalOpen {
                Button("Log Dose", systemImage: "plus", action: logDose)
                    .buttonStyle(.borderedProminent)
                Button("Open Piru", action: openPiru)
                    .buttonStyle(.bordered)
                Spacer(minLength: 0)
                Button("Quit Piru") { NSApp.terminate(nil) }
                    .buttonStyle(.borderless)
            } else {
                Button("Open Piru", action: openPiru)
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
            }
        }
        .controlSize(.large)
    }

    private func openPiru() {
        MainWindow.bringForward(openWindow: openWindow)
    }

    /// The main window forward, and Log over it once Piru is unlocked.
    private func logDose() {
        MainWindow.bringForward(openWindow: openWindow)
        AppLockStore.shared.openWhenUnlocked {
            let navigator = AppNavigator.shared
            guard navigator.sheetStack.isEmpty else { return }
            navigator.present(.quickLog(routine: nil))
        }
    }
}

// MARK: - Main window

/// Piru's journal window, the app's one `WindowGroup`.
enum MainWindow {
    /// Bring the journal window to the front, opening one when every window
    /// was closed. Its tab, pushed screens and sheets live in ``AppNavigator``,
    /// so a window opened again shows where the last one was.
    static func bringForward(openWindow: OpenWindowAction) {
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate()
        if let window = NSApp.windows.first(where: isJournalWindow) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: PiruApp.mainWindowID)
        }
    }

    /// A journal window still open, on screen or in the Dock. Panels (the
    /// menu bar's own among them) never are.
    private static func isJournalWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.canBecomeMain && (window.isVisible || window.isMiniaturized)
    }
}
