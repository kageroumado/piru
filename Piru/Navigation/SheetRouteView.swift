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
        if DemoJournal.shared.isShowing, route.changesOwnJournal {
            NavigationStack {
                DemoJournalOnlyNotice()
                    .withCancellationCloseButton()
            }
        } else {
            routed
        }
    }

    @ViewBuilder private var routed: some View {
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

        case let .club(lead):
            ClubView(lead: lead)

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

extension View {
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

/// What the personalize sheet opens for a substance name: the form
/// personalizing a library substance, with the person's override of it when
/// there is one, or the editor of a substance the person made themselves.
enum PersonalizeSubstanceTarget {
    case personalize(base: Substance, existing: CustomSubstanceEntry?)
    case edit(CustomSubstanceEntry)

    /// Resolves `name` the way the substance detail page does: `library`
    /// finds it by canonical name or alias, overrides applied, and `custom`
    /// finds the person's own entry by name. `nil` when neither knows it.
    static func resolve(
        _ name: String,
        library: (String) -> Substance?,
        custom: (String) -> CustomSubstanceEntry?,
    ) -> PersonalizeSubstanceTarget? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let base = library(name) {
            guard base.sources == [CustomSubstanceEntry.userDefinedSource] else {
                return .personalize(base: base, existing: custom(base.name))
            }
            if let made = custom(base.name) { return .edit(made) }
        }
        return custom(name).map { .edit($0) }
    }
}

/// Hosts the personalize form once the catalog has loaded and the name has
/// resolved (``PersonalizeSubstanceTarget``). A sheet restored at launch or
/// opened from a link can arrive before the catalog is warm, so it waits.
private struct PersonalizeSubstanceHost: View {
    let name: String
    @State private var target: PersonalizeSubstanceTarget?
    @State private var isResolved = false
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        switch target {
        case let .personalize(base, existing)?:
            CustomSubstanceFormView(existing: existing, personalizing: base)
        case let .edit(custom)?:
            CustomSubstanceFormView(existing: custom)
        case nil:
            NavigationStack {
                Group {
                    if isResolved {
                        ContentUnavailableView(
                            "Substance Not Found",
                            systemImage: "questionmark.circle",
                            description: Text("“\(name)” isn’t in the library or your custom substances anymore."),
                        )
                    } else {
                        ProgressView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { navigator.dismiss() }
                    }
                }
            }
            .task(id: name) {
                await SubstanceStore.loaded()
                // The shell is an index hit; the full read runs only for a
                // name the shell misses, such as an alias.
                target = PersonalizeSubstanceTarget.resolve(
                    name,
                    library: { SubstanceLibrary.shell($0) ?? SubstanceLibrary.resolveFull($0) },
                    custom: { CustomSubstanceStore.shared.first(whereName: $0) },
                )
                isResolved = true
            }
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

extension SheetRoute {
    /// Whether the screen acts on the person's own journal or this device
    /// whichever journal shows: settings, profiles, sync, sharing and
    /// imports. The demo journal shows ``DemoJournalOnlyNotice`` in its place.
    /// Every route is named, so a new one is classified where it is added.
    var changesOwnJournal: Bool {
        switch self {
        // Settings opens on any of its pages and reaches all of them, Delete Everything included;
        // a personalized substance is written to the person's own library.
        case .settings, .timelineSettings, .sourcePriority, .profiles, .addPeople, .shareSession, .pairing,
             .shareInbox, .linkedJournal, .syncAddDevice, .syncAccountMerge, .syncJoin, .spreadsheetImport,
             .psyLogImport, .profileRestoreChoices, .personalizeSubstance, .agentApprovals, .agentConnect:
            true
        // The journal on screen, the catalog, or this device's look.
        case .quickLog, .skins, .help, .club, .sharePiru, .appIcons, .sessionDetail, .sessionNoteEditor,
             .checkInSchedule, .sharedSessionPeek, .entryDetail, .dailyDoseLog, .dailyDoseSettings,
             .doseSources, .inventoryItemForm, .inventoryItemEdit:
            false
        }
    }
}

/// What a screen that changes the person's own journal shows over the demo.
struct DemoJournalOnlyNotice: View {
    var body: some View {
        ContentUnavailableView {
            Label("Opens in Your Journal", systemImage: "person.crop.circle")
        } description: {
            Text("Settings, custom substances, profiles, sync, sharing and imports change your own journal, not the demo.")
        } actions: {
            Button("Start My Journal") { DemoJournal.shared.leave() }
                .buttonStyle(.borderedProminent)
        }
    }
}
