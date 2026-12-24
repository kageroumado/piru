import SwiftData
import SwiftUI

/// Relocates a single dose into any other session — or a brand-new one. The
/// per-dose counterpart to *split* (which carves off a tail) and *merge* (which
/// folds whole sessions together): this picks up exactly one dose and sets it
/// down wherever the user says, including a fresh session of its own, which is
/// the one regrouping the other two can't express. Tapping a target performs
/// the move immediately and dismisses — light and reversible (just move back).
struct MoveToSessionView: View {
    let dose: DoseEntry
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sessionEditingService) private var editing
    @Environment(\.profileDirectory) private var directory
    @Query(sort: \Session.startDate, order: .reverse) private var sessions: [Session]
    @Query private var substanceColors: [SubstanceColor]
    @State private var retimeTarget: Session?
    /// The dose's title as the journal shows it (a Concerta dose reads
    /// "Concerta"), resolved once in `.task`.
    @State private var resolvedName: String?

    /// The resolved title, or the substance's display name for the frames
    /// before `.task` lands.
    private var doseName: String {
        resolvedName ?? CustomSubstanceStore.shared.displayName(for: dose.substance)
    }

    private var currentSessionID: PersistentIdentifier? {
        dose.session?.persistentModelID
    }

    /// Every session except the one the dose already belongs to — the valid
    /// move targets, in the journal's reverse-chronological order. In a linked
    /// profile only the owner's own sessions take a dose (``JournalEditor``).
    private var targets: [Session] {
        let editor = directory.shownJournalEditor
        return sessions.filter { $0.persistentModelID != currentSessionID && editor.canEdit($0.id) }
    }

    /// Whether the dose can join `session` keeping its current timestamp without
    /// stretching the session across a long quiescent gap or past a day: see
    /// ``SessionClustering/canJoinKeepingTime(doseTime:sessionFirst:sessionLast:)``.
    /// A far session is still selectable, but moving there re-times the dose so
    /// the session doesn't balloon into a multi-day span.
    private func isNear(_ session: Session) -> Bool {
        let doses = session.orderedDoses
        guard let first = doses.first?.timestamp, let last = doses.last?.timestamp else { return true }
        return SessionClustering.canJoinKeepingTime(doseTime: dose.timestamp, sessionFirst: first, sessionLast: last)
    }

    /// Hide "New Session" when the dose is already alone in its session —
    /// pulling it into a fresh one would be a no-op the user can't perceive.
    private var canMakeNewSession: Bool {
        (dose.session?.doses?.count ?? 0) > 1
    }

    private var doseColor: Color {
        Array(substanceColors).colorMap[dose.substance.lowercased()] ?? Theme.accent
    }

    var body: some View {
        NavigationStack {
            Group {
                if !canMakeNewSession, targets.isEmpty {
                    ContentUnavailableView(
                        "Nowhere to Move",
                        systemImage: "arrow.right.arrow.left",
                        description: Text("This is the only session."),
                    )
                } else {
                    List {
                        Section {
                            HStack(spacing: Spacing.xl) {
                                Circle()
                                    .fill(doseColor)
                                    .frame(width: 12, height: 12)
                                Text(doseName)
                                    .substanceTitle()
                                Spacer()
                                Text("\(dose.amountDisplay) \(dose.unit.unitDisplay(for: dose.amount))")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryLabel)
                            }
                            .listRowBackground(CardBackground())
                        }

                        if canMakeNewSession {
                            Section {
                                Button {
                                    moveToNewSession()
                                } label: {
                                    Label {
                                        Text("New Session").foregroundStyle(.primary)
                                    } icon: {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(Theme.accent)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .listRowBackground(CardBackground())
                            } footer: {
                                Text("Move this entry to a separate session.")
                            }
                        }

                        if !targets.isEmpty {
                            Section("Move To") {
                                ForEach(targets) { session in
                                    let near = isNear(session)
                                    Button {
                                        if near {
                                            move(to: session)
                                        } else {
                                            retimeTarget = session
                                        }
                                    } label: {
                                        SessionTargetRow(
                                            session: session,
                                            colors: Array(substanceColors),
                                            requiresRetime: !near,
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(CardBackground())
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .skinBackdrop()
            .navigationTitle("Move \(doseName)")
            .inlineNavigationTitle()
            .task(id: dose.persistentModelID) {
                await SubstanceStore.shared.ensureAllLoaded()
                resolvedName = DoseTitle.resolve(for: dose)
            }
            .navigationDestination(item: $retimeTarget) { session in
                RetimeMoveView(dose: dose, doseName: doseName, session: session) { newDate in
                    let previousTimestamp = dose.timestamp
                    let previousEndTime = dose.endTime
                    let delta = newDate.timeIntervalSince(previousTimestamp)
                    dose.timestamp = newDate
                    if let end = previousEndTime, end > previousTimestamp {
                        dose.endTime = end.addingTimeInterval(delta)
                    }
                    editing.retimed(dose, from: previousTimestamp, previousEndTime: previousEndTime, in: modelContext)
                    move(to: session)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cancel"))
                }
            }
        }
    }

    private func move(to session: Session) {
        withAnimation { SessionService.move(dose, to: session, in: modelContext) }
        dismiss()
    }

    private func moveToNewSession() {
        withAnimation {
            let new = Session(startDate: dose.timestamp)
            modelContext.insert(new)
            SessionService.move(dose, to: new, in: modelContext)
        }
        dismiss()
    }
}

/// A selectable session row in the move picker: a cluster of substance colors,
/// the session's title (or its date), the time span its doses cover, and the
/// dose count.
private struct SessionTargetRow: View {
    let session: Session
    let colors: [SubstanceColor]
    /// The dose's current time is far from this session, so choosing it will ask
    /// for a new time within the session's day rather than moving as-is. Shown as
    /// a small clock cue so the extra step isn't a surprise.
    let requiresRetime: Bool

    private var title: String {
        if let t = session.title, !t.isEmpty { return t }
        return session.startDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func timeRange(for doses: [DoseEntry]) -> String {
        guard let first = doses.first?.timestamp else { return "" }
        let last = doses.map { max($0.timestamp, $0.endTime ?? $0.timestamp) }.max() ?? first
        let style = Date.FormatStyle.dateTime.hour().minute()
        if Calendar.current.isDate(first, equalTo: last, toGranularity: .minute) {
            return first.formatted(style)
        }
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }

    private func countText(for doses: [DoseEntry]) -> String {
        doses.count == 1 ? String(localized: "1 entry") : String(localized: "\(doses.count) entries")
    }

    /// Up to three distinct substance colors, in first-seen order.
    private func dotColors(for doses: [DoseEntry]) -> [Color] {
        var seen = Set<String>()
        var result: [Color] = []
        for dose in doses {
            let key = dose.substance.lowercased()
            if seen.insert(key).inserted {
                result.append(colors.colorMap[key] ?? Theme.accent)
            }
            if result.count == 3 { break }
        }
        return result
    }

    var body: some View {
        // Sorted once per row render — `orderedDoses` sorts, and three derived
        // values read it.
        let doses = session.orderedDoses
        HStack(spacing: Spacing.xl) {
            dots(dotColors(for: doses))
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .cardTitle()
                    .foregroundStyle(.primary)
                Text(timeRange(for: doses))
                    .captionSecondary()
            }
            Spacer()
            if requiresRetime {
                Image(systemName: "clock.badge.questionmark")
                    .captionSecondary()
            }
            Text(countText(for: doses))
                .sectionLabel()
                .foregroundStyle(Theme.accent)
        }
        .contentShape(Rectangle())
        // One element per target session; the clock glyph's re-time warning is
        // color/icon-only, so it becomes a spoken hint instead.
        .accessibilityElement(children: .combine)
        .accessibilityHint(requiresRetime ? Text("Moving here will ask for a new time") : Text(verbatim: ""))
    }

    /// Overlapping color dots, each ringed in the card color so they read as a
    /// distinct cluster rather than a blur.
    private func dots(_ dotColors: [Color]) -> some View {
        HStack(spacing: -5) {
            ForEach(dotColors.enumerated(), id: \.offset) { _, color in
                Circle()
                    .fill(color)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Theme.cardBackground, lineWidth: 1.5))
            }
        }
    }
}

/// Re-time step for moving a dose into a session it isn't close to in time.
/// Rather than carrying the dose's original timestamp — which would stretch the
/// target across days — the user picks a new time *within that session's day*, so
/// the session stays a coherent same-day span. The picker is clamped to the day,
/// and to the times that keep the session inside the clustering horizon, and
/// defaults to just after the session's last dose, the natural "extend it"
/// choice.
private struct RetimeMoveView: View {
    let dose: DoseEntry
    let doseName: String
    let session: Session
    let onConfirm: (Date) -> Void
    @State private var draft: Date

    init(dose: DoseEntry, doseName: String, session: Session, onConfirm: @escaping (Date) -> Void) {
        self.dose = dose
        self.doseName = doseName
        self.session = session
        self.onConfirm = onConfirm
        let range = Self.range(for: session)
        let last = session.lastDoseDate ?? session.startDate
        _draft = State(initialValue: min(max(last, range.lowerBound), range.upperBound))
    }

    /// The session's calendar day, narrowed to
    /// ``SessionClustering/horizonWindow(sessionFirst:sessionLast:)``. Never
    /// empty: the session's own first dose lies in both.
    private static func range(for session: Session) -> ClosedRange<Date> {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: session.startDate)
        let dayEnd = cal.date(byAdding: DateComponents(day: 1, second: -1), to: dayStart) ?? dayStart
        let window = SessionClustering.horizonWindow(
            sessionFirst: session.startDate,
            sessionLast: session.lastDoseDate ?? session.startDate,
        )
        return (dayStart ... dayEnd).clamped(to: window)
    }

    private var dayRange: ClosedRange<Date> {
        Self.range(for: session)
    }

    private var dayLabel: String {
        session.startDate.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    var body: some View {
        Form {
            Section {
                DatePicker(
                    "Time",
                    selection: $draft,
                    in: dayRange,
                    displayedComponents: [.hourAndMinute],
                )
            } header: {
                Text("New Time on \(dayLabel)")
            } footer: {
                Text("\(doseName) is logged on a different day. Pick a time within this session's day so the session stays a single day.")
            }
        }
        .navigationTitle("Set Time")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Move") {
                    onConfirm(draft)
                }
            }
        }
    }
}
