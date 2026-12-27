import SwiftData
import SwiftUI

/// Renders a `SheetRoute` by dispatching to its corresponding existing view.
///
/// Each case owns the wrapping its view needs (e.g. embedding in a
/// `NavigationStack`) — this dispatcher is the single place that knows how to
/// present a route.
struct SheetRouteView: View {
    let route: SheetRoute
    /// This sheet's depth in the navigator's stack. Keys the sheet's own push
    /// path (`AppNavigator.sheetPathBinding(atDepth:)`) for routes that host a
    /// `NavigationStack` — an unbound stack here would leave `navigator.push`
    /// calls from the sheet's content mutating the tab stack *behind* it.
    var depth: Int = 0

    @Environment(\.appNavigator) private var navigator

    var body: some View {
        switch route {
        case let .quickLog(routine, prefillSubstance, prefillDose, prefillRoute):
            QuickLogSheet(
                prestagedRoutine: routine,
                prefillSubstance: prefillSubstance,
                prefillDose: prefillDose,
                prefillRoute: prefillRoute,
            )

        case .settings:
            // SettingsView owns its own xmark toolbar item.
            NavigationStack { SettingsView() }

        case .timelineSettings:
            SettingsSheet(opening: .timeline)

        case .profiles:
            NavigationStack {
                ProfilesSettingsView()
                    .withCancellationCloseButton()
            }

        case .skins:
            SkinsSheet()

        case .help:
            HelpView()

        case .club:
            ClubView()

        case .sharePiru:
            SharePiruView()

        case .appIcons:
            #if os(iOS)
                AppIconView()
            #else
                EmptyView()
            #endif

        case .agentApprovals:
            #if os(Android)
                EmptyView()
            #else
                AgentApprovalsSheet()
            #endif

        case .agentConnect:
            #if os(macOS)
                AgentConnectSheet()
            #else
                EmptyView()
            #endif

        case .sessionDetail:
            NavigationStack(path: navigator.sheetPathBinding(atDepth: depth)) {
                CurrentSessionHost()
                    .withCancellationCloseButton()
                    .withAppDestinations()
            }

        case let .sessionNoteEditor(sessionID, noteID, checkIn, summary):
            SessionNoteEditorHost(sessionID: sessionID, noteID: noteID, checkIn: checkIn, summary: summary)

        case let .checkInSchedule(sessionID):
            CheckInScheduleHost(sessionID: sessionID)

        case let .sharedSessionPeek(experienceID, profileID):
            NavigationStack {
                SharedSessionPeekView(experienceID: experienceID, profileID: profileID)
                    .withCancellationCloseButton()
            }

        case let .addPeople(sessionID):
            NavigationStack {
                AddPeopleView(sessionID: sessionID)
                    .withCancellationCloseButton()
            }
            .presentationDetents([.medium, .large])

        case let .shareSession(sessionID):
            NavigationStack {
                ShareSessionView(sessionID: sessionID)
                    .withCancellationCloseButton()
            }
            .presentationDetents([.medium, .large])

        case let .pairing(shownTo):
            NavigationStack {
                AddSomeoneSheet(shownTo: shownTo)
                    .withCancellationCloseButton()
            }

        case .shareInbox:
            NavigationStack {
                ShareInboxView()
                    .withCancellationCloseButton()
            }

        case let .linkedJournal(sharer):
            NavigationStack {
                LinkedJournalSheet(sharer: sharer)
                    .withCancellationCloseButton()
            }

        case .syncAddDevice:
            NavigationStack {
                SyncConnectView()
            }

        case .syncAccountMerge:
            NavigationStack {
                SyncAccountMergeView()
            }

        case let .syncJoin(code, secret, relay):
            NavigationStack {
                SyncConnectView(invite: code.flatMap(SyncJoinCode.init(parsing:)).map { code in
                    // A route comes from a link: one that names no server is for Piru's.
                    switch SyncJoinInvite.namedServer(relay) {
                    case let .server(server): SyncJoinInvite(code: code, secret: secret, server: server)
                    case .unreadable: SyncJoinInvite(code: code, secret: nil)
                    }
                })
            }

        case let .entryDetail(timestamp, id):
            EntryLookupView(id: id, timestamp: timestamp) { entry in
                NavigationStack(path: navigator.sheetPathBinding(atDepth: depth)) {
                    EntryDetailView(entry: entry)
                        .withCancellationCloseButton()
                        .withAppDestinations()
                }
            }

        case let .dailyDoseLog(category):
            LogMedicationsView(category: category)

        case let .doseSources(substance, route):
            let category = SubstanceLibrary.lookup(substance)?.category
            DoseSourceComparisonView(
                substanceName: substance,
                route: route,
                accent: category?.color ?? Theme.accent,
                curveCategory: category,
            )

        case .sourcePriority:
            NavigationStack {
                SourcePriorityView()
                    .withCancellationCloseButton()
            }

        case .spreadsheetImport:
            SpreadsheetImportSheet()

        case .psyLogImport:
            PsyLogImportSheet()

        case .profileRestoreChoices:
            if let pending = ProfileRestoreRequest.shared.pending {
                ProfileRestoreSheet(conflicts: pending.conflicts) { choices in
                    ProfileRestoreRequest.shared.finish(choices)
                    navigator.dismiss()
                }
            }

        case let .personalizeSubstance(name):
            PersonalizeSubstanceHost(name: name)

        case .dailyDoseSettings:
            // Lands on the My Meds hub; the case name stays for decoding
            // persisted snapshots and deep links. Path-bound so the hub's
            // med-detail pushes land on this stack when the hub is a sheet.
            NavigationStack(path: navigator.sheetPathBinding(atDepth: depth)) {
                MyMedsHubView()
                    .withCancellationCloseButton()
                    .withAppDestinations()
            }

        case let .inventoryItemForm(id, prefillSubstance, prefillSalt, prefill):
            InventoryItemFormHost(itemID: id, prefillSubstance: prefillSubstance, prefillSalt: prefillSalt, prefill: prefill)

        case let .inventoryItemEdit(id):
            InventoryItemEditHost(itemID: id)
        }
    }
}

// MARK: - Helpers

/// Common toolbar Close button for sheet roots that wrap a NavigationStack.
private struct CancellationCloseButton: ViewModifier {
    @Environment(\.appNavigator) private var navigator

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    navigator.dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Close")
            }
        }
    }
}

private extension View {
    func withCancellationCloseButton() -> some View {
        modifier(CancellationCloseButton())
    }
}

/// Resolves a `DoseEntry` — by its stable `id` first, falling back to a ±2 s
/// timestamp window for id-less routes (pre-V4 payloads, the Live Activity's
/// timestamp-only deep links; mirrors `PushRouteView.lookupEntry`) — and
/// renders `content` with the result. Falls back to nothing visible if the
/// entry can't be found — the navigator typically dismisses the sheet shortly
/// after.
private struct EntryLookupView<Content: View>: View {
    let id: UUID?
    let timestamp: Date
    @ViewBuilder let content: (DoseEntry) -> Content

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if let entry = lookup() {
            content(entry)
        }
    }

    private func lookup() -> DoseEntry? {
        DoseEntry.resolveForRoute(id: id, near: timestamp, in: modelContext)
    }
}

/// Resolves a canonical substance name to its library substance + any existing
/// personal override, then hosts the personalize form. A substance the person
/// made themselves has no library row, so it opens in its own editor.
private struct PersonalizeSubstanceHost: View {
    let name: String
    @State private var customStore = CustomSubstanceStore.shared

    var body: some View {
        // Shell resolve — an index hit by exact canonical name. Never
        // `all.first(where:)` here: that is an O(catalog) scan in body, with the
        // cold-cache synchronous batch build behind it.
        if let base = SubstanceLibrary.shell(name) {
            CustomSubstanceFormView(existing: customStore.first(whereName: name), personalizing: base)
        } else if let custom = customStore.first(whereName: name) {
            CustomSubstanceFormView(existing: custom)
        } else {
            UnmigratedRoutePlaceholder(route: .personalizeSubstance(name: name))
        }
    }
}

/// Resolves the session for the check-in schedule sheet; a session that no
/// longer exists renders nothing.
private struct CheckInScheduleHost: View {
    let sessionID: UUID
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if let session = try? modelContext.fetch(
            FetchDescriptor<Session>(predicate: #Predicate { $0.id == sessionID }),
        ).first {
            CheckInScheduleEditor(session: session)
        }
    }
}

/// Resolves the session (and the note, when editing) for the note sheet. A
/// session that no longer exists renders nothing; the navigator dismisses.
private struct SessionNoteEditorHost: View {
    let sessionID: UUID
    let noteID: UUID?
    let checkIn: Bool
    let summary: Bool
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if let session = lookupSession() {
            let note = noteID.flatMap { id in (session.notes ?? []).first { $0.id == id } }
            SessionNoteEditor(session: session, note: note, kind: checkIn ? .checkIn : summary ? .summary : .observation)
        }
    }

    private func lookupSession() -> Session? {
        var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == sessionID })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }
}

/// Shows the current session (``ActiveSessionManager/currentSession(in:)``) —
/// the target of the accessory pill and the `piru://day` deep link. Falls back
/// to a clear empty state when no session has started yet.
private struct CurrentSessionHost: View {
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if let session = ActiveSessionManager.shared.currentSession(in: modelContext) {
            SessionDetailView(session: session)
        } else {
            ContentUnavailableView(
                "No Sessions",
                systemImage: "calendar.day.timeline.left",
                description: Text("Record an entry to start your first session."),
            )
        }
    }
}

/// Placeholder for routes whose owning view hasn't migrated yet. Visible only
/// during phased rollout; production deployments should never hit this.
private struct UnmigratedRoutePlaceholder: View {
    let route: SheetRoute
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "wrench.adjustable")
                    .font(.piru(.largeTitle))
                    .accessibilityHidden(true)
                Text("Couldn't open this screen:")
                Text(String(describing: route))
                    .font(.caption.monospaced())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { navigator.dismiss() }
                }
            }
        }
    }
}

/// Settings with one of its pages already pushed, so Back leads to the rest of
/// Settings. A ``NavigationPath`` rather than a typed path: the pages push
/// views of other types beneath them.
private struct SettingsSheet: View {
    @State private var path: NavigationPath

    init(opening page: SettingsScreen) {
        _path = State(initialValue: NavigationPath([page]))
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsView()
        }
    }
}
