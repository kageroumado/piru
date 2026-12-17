import SwiftData
import SwiftUI

/// The intents a session card's context menu raises in the Journal list. The
/// list owns one instance and hangs the matching alert/sheets off itself via
/// ``View/sessionCardActions(_:colors:)``; the menu rows only write here.
@MainActor
@Observable
final class SessionCardActionModel {
    var renameTarget: Session?
    var renameDraft = ""
    /// A multi-dose session to pick a dose from before moving it.
    var moveTarget: Session?
    /// A session's only dose — goes straight to the move picker.
    var moveDose: DoseEntry?
    var shareTarget: Session?
    /// The share sheet's Share With was tapped for this session: the people picker opens once
    /// that sheet is gone.
    var sendTarget: UUID?

    func rename(_ session: Session) {
        renameDraft = session.title ?? ""
        renameTarget = session
    }

    func moveDoses(of session: Session) {
        let doses = session.orderedDoses
        if doses.count == 1, let only = doses.first {
            moveDose = only
        } else {
            moveTarget = session
        }
    }
}

/// Context-menu rows for a session card — the same mutations the session
/// detail's ⋯ menu performs (`SessionEditingService.split`, `SessionService`
/// rename, the per-dose move picker, the share sheet), reachable without
/// opening the session.
struct SessionCardContextMenu: View {
    let session: Session
    let actions: SessionCardActionModel

    @Environment(\.modelContext) private var modelContext
    @Environment(\.sessionEditingService) private var editing
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        // A sharer's session in a linked profile is read, never changed (``JournalEditor``).
        if directory.canEditShown(session.id) {
            Button {
                actions.rename(session)
            } label: {
                Label(session.title == nil ? "Add Title…" : "Rename…", systemImage: "pencil")
            }
        }
        if directory.canEditShownThroughout(session) {
            if let pivot = SessionMenu.longestBreakPivot(in: session.orderedDoses) {
                Button {
                    editing.split(at: pivot.dose, in: modelContext)
                } label: {
                    Label("Split at Longest Break (\(pivot.gapText))", systemImage: "scissors")
                }
            }
            Button {
                actions.moveDoses(of: session)
            } label: {
                Label("Move Entries…", systemImage: "arrow.right.arrow.left")
            }
        }
        Button {
            actions.shareTarget = session
        } label: {
            Label("Share Report", systemImage: "square.and.arrow.up")
        }
    }
}

extension View {
    /// Attaches the rename alert and the move/share sheets that
    /// ``SessionCardContextMenu`` drives through `model`.
    func sessionCardActions(_ model: SessionCardActionModel, colors: [SubstanceColor]) -> some View {
        modifier(SessionCardActionsModifier(model: model, colors: colors))
    }
}

private struct SessionCardActionsModifier: ViewModifier {
    @Bindable var model: SessionCardActionModel
    let colors: [SubstanceColor]

    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory

    @AppStorage("stackRedoses", store: UserDefaults(suiteName: AppIdentity.appGroup)) private var stackRedoses = true

    private var renameIsPresented: Binding<Bool> {
        Binding(
            get: { model.renameTarget != nil },
            set: { if !$0 { model.renameTarget = nil } },
        )
    }

    func body(content: Content) -> some View {
        content
            .alert("Rename Session", isPresented: renameIsPresented, presenting: model.renameTarget) { session in
                TextField("Session title", text: $model.renameDraft)
                Button("Cancel", role: .cancel) {}
                Button("Save") { SessionService.setTitle(model.renameDraft, for: session) }
            }
            .sheet(item: $model.moveDose) { dose in
                MoveToSessionView(dose: dose)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $model.moveTarget) { session in
                MoveDosesSheet(session: session)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $model.shareTarget, onDismiss: {
                guard let id = model.sendTarget else { return }
                model.sendTarget = nil
                navigator.present(.shareSession(sessionID: id))
            }) { session in
                SessionShareSheet(
                    title: session.title ?? "",
                    dateText: SessionDateTitle.full(session.startDate),
                    entries: session.orderedDoses,
                    colors: colors,
                    stackRedoses: stackRedoses,
                    onSendToPeople: !ShareSessionView.isOffered(for: session.id, directory: directory) ? nil : {
                        model.sendTarget = session.id
                        model.shareTarget = nil
                    },
                )
            }
    }
}

/// Which of a session's doses to move: one row per dose, tapping one opens the
/// per-dose ``MoveToSessionView``. Closes itself once the session has no doses
/// left (the last move deletes the emptied session).
private struct MoveDosesSheet: View {
    let session: Session

    @Environment(\.dismiss) private var dismiss
    @Query private var substanceColors: [SubstanceColor]
    @State private var doseToMove: DoseEntry?
    /// Each dose's title ("Concerta"), by dose id, resolved off the row bodies.
    @State private var titles: [UUID: String] = [:]

    private static let clock = Date.FormatStyle.dateTime.hour().minute()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.orderedDoses) { dose in
                        Button {
                            doseToMove = dose
                        } label: {
                            HStack(spacing: Spacing.xl) {
                                Circle()
                                    .fill(Array(substanceColors).colorMap[dose.substance.lowercased()] ?? Theme.accent)
                                    .frame(width: 12, height: 12)
                                VStack(alignment: .leading, spacing: Spacing.xxs) {
                                    Text(titles[dose.id] ?? CustomSubstanceStore.shared.displayName(for: dose.substance))
                                        .substanceTitle()
                                    Text(dose.timestamp.formatted(Self.clock))
                                        .captionSecondary()
                                }
                                Spacer()
                                Text("\(dose.amountDisplay) \(dose.unit.unitDisplay(for: dose.amount))")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryLabel)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.tertiaryLabel)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(CardBackground())
                    }
                } footer: {
                    Text("Pick an entry to move to another session.")
                }
            }
            .themedPage()
            .navigationTitle("Move Entries")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cancel"))
                }
            }
        }
        .sheet(item: $doseToMove) { dose in
            MoveToSessionView(dose: dose)
                .presentationDetents([.medium, .large])
        }
        .task(id: DoseLogService.shared.revision) {
            guard !session.isDeleted else { return }
            titles = Dictionary(
                session.orderedDoses.map { ($0.id, DoseTitle.resolve(for: $0)) },
                uniquingKeysWith: { first, _ in first },
            )
        }
        .onChange(of: DoseLogService.shared.revision) {
            if session.isDeleted || (session.doses ?? []).isEmpty {
                dismiss()
            }
        }
    }
}
