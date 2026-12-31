import SwiftData
import SwiftUI

/// What a row of the session options asks for once the popover has closed.
enum SessionMenuAction {
    case rename
    case addNote
    case editSummary
    case addPeople
    case checkInSchedule
    case fullScreen
    case liveActivity
    case split
    case merge
}

/// The session detail's `•••` toolbar button: a Mail-style options popover
/// with the session's edits as a row of tiles, the graph's choices drawn as
/// thumbnails, then the graph's views and the split/merge overrides. A popover
/// rather than a `Menu` because a menu can't host the thumbnails; the same
/// pattern as the Journal's options (``JournalOptionsButton``).
struct SessionMenu: View {
    let session: Session
    /// Whether the timeline drew at least one curve: gates the graph section.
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
    let onOpenFullScreen: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.sessionEditingService) private var editing
    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator
    @State private var showsOptions = false
    @State private var pendingAction: SessionMenuAction?
    /// The session before this one, resolved when the popover opens: Merge
    /// with Previous acts on it.
    @State private var previousSession: Session?

    var body: some View {
        // A titled symbol button, so a vertical bar (iPhone Duo) keeps it as a
        // bar item of its own rather than hosting a custom view.
        Button("Session options", systemImage: "ellipsis") {
            previousSession = fetchPreviousSession()
            showsOptions = true
        }
        .accessibilityInputLabels([Text("Session options"), Text("Options"), Text("More")])
        .popover(isPresented: $showsOptions) {
            SessionOptionsMenu(session: session, options: options) { action in
                pendingAction = action
                showsOptions = false
            }
            .presentationCompactAdaptation(.popover)
        }
        .onChange(of: showsOptions) {
            guard !showsOptions, let action = pendingAction else { return }
            pendingAction = nil
            // Let the popover's dismissal settle before presenting a sheet: an
            // immediate present races the teardown and UIKit drops it.
            Task {
                try? await Task.sleep(for: UITiming.presentationTeardown)
                perform(action)
            }
        }
        // Add People hides when every linked person already reads the whole journal, which only
        // the share status says.
        .task {
            if !SessionAudience.linkedPeople(directory: directory).isEmpty { await SyncPeopleModel.shared.load() }
        }
    }

    /// Which rows the popover offers, decided here where the journal's
    /// permissions are read.
    private var options: SessionMenuOptions {
        let editable = directory.canEditShown(session.id)
        let linked = directory.showsLinkedProfile
        let mergeable = previousSession.map {
            SessionService.canMerge($0, session)
                && directory.canEditShownThroughout($0) && directory.canEditShownThroughout(session)
        } ?? false
        return SessionMenuOptions(
            editable: editable,
            offersCheckIns: editable && !linked && (hasOngoingDose || session.checkInIntervalMinutes != nil),
            offersAddPeople: editable && !linked && SessionAudience.offersAddPeople(directory: directory),
            hasCurves: hasCurves,
            hasSharedCurves: hasSharedCurves,
            offersLiveActivity: hasCurves && isToday && hasOngoingDose && !linked,
            liveActivityRunning: LiveActivityManager.shared.isLiveActivityRunning,
            splitGapText: directory.canEditShownThroughout(session) ? longestBreakPivot?.gapText : nil,
            offersMerge: mergeable,
        )
    }

    private func perform(_ action: SessionMenuAction) {
        switch action {
        case .rename: onRename()
        case .addNote: onAddNote()
        case .editSummary: onEditSummary()
        case .addPeople: navigator.present(.addPeople(sessionID: session.id))
        case .checkInSchedule: navigator.present(.checkInSchedule(sessionID: session.id))
        case .fullScreen: onOpenFullScreen()
        case .liveActivity: onToggleLiveActivity()
        case .split:
            guard let pivot = longestBreakPivot else { return }
            withAnimation { editing.split(at: pivot.dose, in: modelContext) }
        case .merge:
            guard let previous = previousSession else { return }
            withAnimation { SessionService.merge(previous, into: session, in: modelContext) }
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
    /// previous". A bounded one-row fetch resolved when the popover opens, rather than a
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

/// The rows ``SessionOptionsMenu`` shows, resolved by ``SessionMenu``.
struct SessionMenuOptions {
    /// This device may change the session (``JournalEditor``).
    let editable: Bool
    let offersCheckIns: Bool
    let offersAddPeople: Bool
    let hasCurves: Bool
    let hasSharedCurves: Bool
    let offersLiveActivity: Bool
    let liveActivityRunning: Bool
    /// The longest break's length when the session can split there.
    let splitGapText: String?
    let offersMerge: Bool
}

/// The session options popover's content, modeled on Mail's view options:
/// the session's edits as a row of tiles, then the graph's two choices as
/// pairs of thumbnails with a radio each, then the graph's views, then the
/// overrides that change which doses make up the session. A choice keeps the
/// popover open (the graph redraws behind it); every other row closes it.
struct SessionOptionsMenu: View {
    let session: Session
    let options: SessionMenuOptions
    let onAction: (SessionMenuAction) -> Void

    @AppStorage(.stackRedoses) private var stackRedoses
    @AppStorage(.sessionCurveHeight) private var curveHeight
    @AppStorage(.sessionGraphEnlarged) private var timelineEnlarged
    @AppStorage(.sessionGraphEveryone) private var graphShowsEveryone

    var body: some View {
        VStack(spacing: 0) {
            if options.editable {
                SessionEditTiles(session: session, offersAddPeople: options.offersAddPeople, onAction: onAction)
                    .padding(.horizontal, 14)
                    .padding(.top, Spacing.xxl)
                if options.offersCheckIns {
                    SessionCheckInRow(session: session, onAction: onAction)
                        .padding(.top, Spacing.md)
                }
                if options.hasCurves || options.splitGapText != nil || options.offersMerge {
                    sectionDivider
                }
            }

            if options.hasCurves {
                graphChoices
                    .padding(.horizontal, 14)
                    .padding(.top, options.editable ? 0 : Spacing.xxl)
                    .padding(.bottom, Spacing.xl)
                actionRow(.fullScreen, title: Text("Full Screen"), systemImage: "arrow.up.left.and.arrow.down.right")
                actionRow(
                    title: Text(timelineEnlarged ? "Shrink Graph" : "Expand Graph"),
                    systemImage: timelineEnlarged ? "arrow.down.right.and.arrow.up.left" : "arrow.up.backward.and.arrow.down.forward",
                ) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.84)) { timelineEnlarged.toggle() }
                }
                if options.hasSharedCurves {
                    toggleRow(
                        isOn: $graphShowsEveryone.animation(.spring(response: 0.4, dampingFraction: 0.84)),
                        title: Text("Show Everyone on Graph"), systemImage: "person.2",
                    )
                }
                if options.offersLiveActivity {
                    actionRow(
                        .liveActivity,
                        title: Text(options.liveActivityRunning ? "Stop Live Activity" : "Start Live Activity"),
                        systemImage: options.liveActivityRunning ? "stop.fill" : "dot.radiowaves.up.forward",
                    )
                }
                if options.splitGapText != nil || options.offersMerge {
                    sectionDivider
                }
            }

            if let gap = options.splitGapText {
                actionRow(.split, title: Text("Split at Longest Break (\(gap))"), systemImage: "scissors")
            }
            if options.offersMerge {
                actionRow(.merge, title: Text("Merge with Previous"), systemImage: "arrow.triangle.merge")
            }
        }
        .padding(.bottom, Spacing.md)
        .frame(width: 320)
    }

    /// The rule between sections, held off the rows on both sides so each
    /// section reads as its own group.
    private var sectionDivider: some View {
        Divider()
            .padding(.vertical, Spacing.md)
    }

    /// Repeated doses (each its own curve, or summed) beside curve heights (by
    /// dose, or each to its own peak), each a pair of thumbnails under its name.
    private var graphChoices: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            choiceGroup(title: Text("Repeated Doses")) {
                choiceColumn(
                    title: Text("Each Dose"), selected: !stackRedoses, sketch: SessionGraphArt.eachDose,
                ) { stackRedoses = false }
                choiceColumn(
                    title: Text("Combined"), selected: stackRedoses, sketch: SessionGraphArt.combined,
                ) { stackRedoses = true }
            }
            Divider()
                .frame(height: 96)
                .padding(.top, Spacing.xxl)
            choiceGroup(title: Text("Heights")) {
                choiceColumn(
                    title: Text(TimelineCurveHeight.doseStrength.title), selected: curveHeight == .doseStrength,
                    sketch: SessionGraphArt.byDose,
                ) { curveHeight = .doseStrength }
                choiceColumn(
                    title: Text(TimelineCurveHeight.ownPeak.title), selected: curveHeight == .ownPeak,
                    sketch: SessionGraphArt.ownPeak,
                ) { curveHeight = .ownPeak }
            }
        }
    }

    private func choiceGroup(title: Text, @ViewBuilder columns: () -> some View) -> some View {
        VStack(spacing: Spacing.md) {
            title
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: Spacing.sm) {
                columns()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func choiceColumn(
        title: Text,
        selected: Bool,
        sketch: @escaping (GraphicsContext, CGRect, Color) -> Void,
        select: @escaping () -> Void,
    ) -> some View {
        Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.84)) { select() }
        } label: {
            VStack(spacing: 7) {
                MenuChartThumbnail(selected: selected, sketch: sketch)
                    .frame(width: 62, height: 42)
                title
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.primary)
                MenuRadio(selected: selected)
                    .frame(width: 18, height: 18)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func actionRow(_ action: SessionMenuAction, title: Text, systemImage: String) -> some View {
        actionRow(title: title, systemImage: systemImage) { onAction(action) }
    }

    private func actionRow(title: Text, systemImage: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            SessionMenuRowLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(isOn: Binding<Bool>, title: Text, systemImage: String) -> some View {
        Toggle(isOn: isOn) {
            SessionMenuRowLabel(title: title, systemImage: systemImage, trailingPadding: Spacing.xl)
        }
        .tint(Theme.accent)
        .padding(.trailing, Spacing.xxl)
    }
}

/// A popover row's icon and title, laid out like the Journal options' rows.
private struct SessionMenuRowLabel: View {
    let title: Text
    let systemImage: String
    var trailingPadding: CGFloat = Spacing.xxl

    var body: some View {
        HStack(spacing: Spacing.xl) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(Theme.accent)
                .frame(width: 20)
                .accessibilityHidden(true)
            title
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.leading, 28)
        .padding(.trailing, trailingPadding)
        .frame(maxWidth: .infinity)
        .frame(height: 42)
        .contentShape(.rect)
    }
}

/// The selected/unselected circle under an options thumbnail.
private struct MenuRadio: View {
    let selected: Bool

    var body: some View {
        ZStack {
            if selected {
                Circle().fill(Theme.accent)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .accessibilityHidden(true)
            } else {
                Circle().strokeBorder(Color.secondary.opacity(Theme.Opacity.dimmed), lineWidth: 1.5)
            }
        }
    }
}

/// The edits that change the session's words and company: title, note,
/// summary and the people it is with, as one row of tiles. A linked profile's
/// people are the owner's to keep, so it offers the first three alone.
private struct SessionEditTiles: View {
    let session: Session
    let offersAddPeople: Bool
    let onAction: (SessionMenuAction) -> Void

    var body: some View {
        HStack(spacing: Spacing.md) {
            tile(
                .rename, title: Text("Title"), systemImage: "pencil",
                spoken: Text(session.title == nil ? "Add Title" : "Rename"),
            )
            tile(.addNote, title: Text("Note"), systemImage: "quote.opening", spoken: Text("Add Note"))
            tile(
                .editSummary, title: Text("Summary"), systemImage: "text.alignleft",
                spoken: Text(session.note == nil ? "Add Summary" : "Edit Summary"),
            )
            if offersAddPeople {
                tile(.addPeople, title: Text("People"), systemImage: "person.2", spoken: Text("Add People…"))
            }
        }
    }

    private func tile(_ action: SessionMenuAction, title: Text, systemImage: String, spoken: Text) -> some View {
        Button {
            onAction(action)
        } label: {
            VStack(spacing: Spacing.xs) {
                Image(systemName: systemImage)
                    .font(.body)
                    .foregroundStyle(Theme.accent)
                    .frame(height: 22)
                title
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(Color.platformTertiarySystemFill, in: .rect(cornerRadius: Theme.CornerRadius.medium))
            .contentShape(.rect(cornerRadius: Theme.CornerRadius.medium))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }
}

/// Per-session check-in cadence: off, or one of the cadences, picked from a
/// menu on the row. Changing it reschedules from the latest dose; Custom…
/// opens the schedule editor once the popover has closed.
private struct SessionCheckInRow: View {
    let session: Session
    let onAction: (SessionMenuAction) -> Void

    var body: some View {
        Menu {
            Picker("Check-ins", selection: cadenceSelection) {
                Text("Off").tag(CheckInScheduler.Cadence?.none)
                ForEach(CheckInScheduler.Cadence.allCases) { cadence in
                    Text(cadence.title).tag(CheckInScheduler.Cadence?.some(cadence))
                }
            }
        } label: {
            HStack(spacing: Spacing.xl) {
                Image(systemName: "quote.bubble")
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text("Check-ins")
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer(minLength: Spacing.md)
                currentCadence
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 28)
            .padding(.trailing, Spacing.xxl)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var currentCadence: Text {
        guard let cadence = CheckInScheduler.Cadence(storedMinutes: session.checkInIntervalMinutes) else { return Text("Off") }
        return Text(cadence.title)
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
                    onAction(.checkInSchedule)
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
