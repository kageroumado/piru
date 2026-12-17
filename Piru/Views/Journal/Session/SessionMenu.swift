import SwiftData
import SwiftUI

/// The session detail's ⋯ toolbar menu: title/note editing, graph controls, Live
/// Activity, and the split/merge session-level overrides. Reads its own editing
/// service, model context, and graph `@AppStorage` rather than having the detail
/// view thread them down; content mutations that touch the parent's edit state
/// (rename, note) come in as closures.
struct SessionMenu: View {
    let session: Session
    /// Whether the timeline drew at least one curve — gates the graph controls.
    let hasCurves: Bool
    /// Whether someone else in the shared session logged a dose that draws a
    /// curve: gates Show Everyone on Graph.
    var hasSharedCurves = false
    let isToday: Bool
    let hasOngoingDose: Bool
    /// The dose immediately after the session's widest interior gap, with a
    /// formatted gap label — the pivot "Split at Longest Break" cuts at. `nil` when
    /// there's no gap worth splitting.
    let longestBreakPivot: (dose: DoseEntry, gapText: String)?
    let onRename: () -> Void
    let onAddNote: () -> Void
    let onEditSummary: () -> Void
    let onToggleLiveActivity: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.sessionEditingService) private var editing
    @Environment(\.profileDirectory) private var directory
    @AppStorage(SessionGraphDefaults.enlargedKey, store: UserDefaults(suiteName: SessionGraphDefaults.suite))
    private var timelineEnlarged = SessionGraphDefaults.enlargedDefault
    @AppStorage("stackRedoses", store: UserDefaults(suiteName: AppIdentity.appGroup)) private var stackRedoses = true
    @AppStorage(SessionGraphDefaults.everyoneKey, store: UserDefaults(suiteName: SessionGraphDefaults.suite))
    private var graphShowsEveryone = SessionGraphDefaults.everyoneDefault

    var body: some View {
        // In a linked profile the sharer's session is read only (``JournalEditor``), and the Live
        // Activity is the owner's.
        let editable = directory.canEditShown(session.id)
        let linked = directory.showsLinkedProfile
        Menu {
            if editable {
                SessionEditMenuItems(
                    session: session, hasOngoingDose: hasOngoingDose, onRename: onRename, onAddNote: onAddNote,
                    onEditSummary: onEditSummary,
                )
            }
            if hasSharedCurves {
                Divider()
                Toggle(isOn: $graphShowsEveryone.animation(.spring(response: 0.4, dampingFraction: 0.84))) {
                    Label("Show Everyone on Graph", systemImage: "person.2")
                }
            }
            if hasCurves {
                if !hasSharedCurves { Divider() }
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.84)) { timelineEnlarged.toggle() }
                } label: {
                    Label(
                        timelineEnlarged ? "Shrink Graph" : "Expand Graph",
                        systemImage: timelineEnlarged ? "arrow.down.right.and.arrow.up.left" : "arrow.up.backward.and.arrow.down.forward",
                    )
                }
                Toggle(isOn: $stackRedoses) {
                    Label("Combine Repeated Entries", systemImage: "chart.line.uptrend.xyaxis")
                }
                if isToday, hasOngoingDose, !linked {
                    let isRunning = LiveActivityManager.shared.isLiveActivityRunning
                    Button {
                        onToggleLiveActivity()
                    } label: {
                        Label(
                            isRunning ? "Stop Live Activity" : "Start Live Activity",
                            systemImage: isRunning ? "stop.fill" : "dot.radiowaves.up.forward",
                        )
                    }
                }
            }
            if let pivot = longestBreakPivot, directory.canEditShownThroughout(session) {
                Divider()
                Button {
                    withAnimation { editing.split(at: pivot.dose, in: modelContext) }
                } label: {
                    Label(
                        "Split at Longest Break (\(pivot.gapText))",
                        systemImage: "scissors",
                    )
                }
            }
            if let previous = fetchPreviousSession(), SessionService.canMerge(previous, session),
               directory.canEditShownThroughout(previous), directory.canEditShownThroughout(session) {
                Divider()
                Button {
                    withAnimation { SessionService.merge(previous, into: session, in: modelContext) }
                } label: {
                    Label("Merge with Previous", systemImage: "arrow.triangle.merge")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text("Session options"))
        .accessibilityInputLabels([Text("Session options"), Text("Options"), Text("More")])
        // Add People hides when every linked person already reads the whole journal, which only
        // the share status says.
        .task {
            if !SessionAudience.linkedPeople(directory: directory).isEmpty { await SyncPeopleModel.shared.load() }
        }
    }

    /// The dose immediately after the widest interior gap in `doses` (ascending
    /// order) with a "3h 10m" gap label — the pivot a one-tap "Split at Longest
    /// Break" cuts at, mirroring where the clustering heuristic would break.
    /// `nil` with fewer than two doses or no gap above the always-join floor.
    /// Shared by this menu's host and the Journal's session-card context menu.
    static func longestBreakPivot(in doses: [DoseEntry]) -> (dose: DoseEntry, gapText: String)? {
        guard doses.count > 1 else { return nil }
        var widest: TimeInterval = 0
        var pivotIndex = 0
        for index in 1 ..< doses.count {
            let gap = doses[index].timestamp.timeIntervalSince(doses[index - 1].timestamp)
            if gap > widest {
                widest = gap
                pivotIndex = index
            }
        }
        guard pivotIndex > 0, widest > SessionClustering.Constants.floor else { return nil }
        return (doses[pivotIndex], widest.durationHM)
    }

    /// The session immediately before this one in time — the target for "Merge with
    /// previous". A bounded one-row fetch resolved when the menu opens, rather than a
    /// whole-table `@Query` that would re-run the detail view's body on every change
    /// to any session. `startDate < session.startDate` already excludes self.
    private func fetchPreviousSession() -> Session? {
        let cutoff = session.startDate
        var descriptor = FetchDescriptor<Session>(
            predicate: #Predicate { $0.startDate < cutoff },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)],
        )
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }
}

/// The ⋯ menu's rows that change the session: title, note, summary, check-ins and the people it
/// is with; sending it to paired people is in the share sheet (``SessionShareSheet``).
/// ``SessionMenu`` shows them only for a session this device may change (``JournalEditor``). A linked profile's check-ins, people and shares are the owner's to keep,
/// so it offers title, note and summary alone.
private struct SessionEditMenuItems: View {
    let session: Session
    let hasOngoingDose: Bool
    let onRename: () -> Void
    let onAddNote: () -> Void
    let onEditSummary: () -> Void

    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        let linked = directory.showsLinkedProfile
        Button {
            onRename()
        } label: {
            Label(session.title == nil ? "Add Title" : "Rename", systemImage: "pencil")
        }
        Button {
            onAddNote()
        } label: {
            Label("Add Note", systemImage: "quote.opening")
        }
        Button {
            onEditSummary()
        } label: {
            Label(session.note == nil ? "Add Summary" : "Edit Summary", systemImage: "text.alignleft")
        }
        if !linked {
            if hasOngoingDose || session.checkInIntervalMinutes != nil {
                checkInMenu
            }
            if SessionAudience.offersAddPeople(directory: directory) {
                Button {
                    navigator.present(.addPeople(sessionID: session.id))
                } label: {
                    Label("Add People…", systemImage: "person.2")
                }
            }
        }
    }

    /// Per-session check-in cadence: off, or one of the cadences. Changing it
    /// reschedules from the latest dose.
    private var checkInMenu: some View {
        Menu {
            Picker("Check-ins", selection: cadenceSelection) {
                Text("Off").tag(CheckInScheduler.Cadence?.none)
                ForEach(CheckInScheduler.Cadence.allCases) { cadence in
                    Text(cadence.title).tag(CheckInScheduler.Cadence?.some(cadence))
                }
            }
        } label: {
            Label("Check-ins", systemImage: "quote.bubble")
        }
    }

    private var cadenceSelection: Binding<CheckInScheduler.Cadence?> {
        Binding(
            get: { CheckInScheduler.Cadence(storedMinutes: session.checkInIntervalMinutes) },
            set: { cadence in
                session.checkInOffered = true
                // Picking "Custom…" opens the editor rather than committing a
                // schedule: an empty custom list would schedule nothing while
                // the menu claimed check-ins were on.
                guard cadence != .custom else {
                    navigator.present(.checkInSchedule(sessionID: session.id))
                    return
                }
                session.checkInIntervalMinutes = cadence?.storedMinutes
                // A cadence picked here is the person's, not the ladder's.
                session.checkInFollowsDoses = false
                Task {
                    if cadence != nil { _ = await DoseNotificationManager.requestAuthorization() }
                    CheckInScheduler.sync(session: session)
                }
            },
        )
    }
}
