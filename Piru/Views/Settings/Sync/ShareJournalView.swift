import SwiftData
import SwiftUI

/// Profiles ▸ a person ▸ Share My Journal: what they read and since when, with Stop Sharing; or,
/// before sharing, Everything or Sessions together, and Share.
struct ShareJournalView: View {
    let person: PiruPerson
    @State private var model = SyncPeopleModel.shared

    var body: some View {
        List {
            if let scope = model.scope(of: person.id) {
                ShareJournalSharedSection(person: person, scope: scope, model: model)
            } else {
                ShareJournalPickSection(person: person, model: model)
            }
        }
        .themedPage()
        .navigationTitle("Share My Journal")
        .inlineNavigationTitle()
        .task { await model.load() }
    }
}

/// Before sharing: the scope picker and Share, under the footer the spec's copy table gives.
private struct ShareJournalPickSection: View {
    let person: PiruPerson
    let model: SyncPeopleModel
    @State private var scope = SyncShareScope.everything

    var body: some View {
        Section {
            Picker("\(person.profile.name) sees", selection: $scope) {
                Text("Everything").tag(SyncShareScope.everything)
                Text("Sessions together").tag(SyncShareScope.sessions)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("\(person.profile.name) sees")
        }
        .listRowBackground(CardBackground())
        Section {
            Button {
                Task(name: "Share my journal") { await model.share(with: person.id, scope: scope) }
            } label: {
                SyncActionLabel(title: "Share", isWorking: model.working.contains(person.id))
            }
            .disabled(model.working.contains(person.id))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("They see what you share from the moment you tap Share. When you stop sharing, their Piru removes your journal the next time it syncs. Entries they added to it stay with them.")
                if model.failures.contains(person.id) {
                    SyncFailureLine(text: "Couldn't share. Check your connection and try again.")
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// Shared: what they read, which the owner can change, since when, whether they have opened Piru
/// since, and Stop Sharing.
private struct ShareJournalSharedSection: View {
    let person: PiruPerson
    let scope: SyncShareScope
    let model: SyncPeopleModel
    @State private var stopping: PiruPerson?

    private var isWorking: Bool {
        model.working.contains(person.id)
    }

    /// The scope the person reads; choosing the other one shares again with it.
    private var scopeBinding: Binding<SyncShareScope> {
        Binding(
            get: { scope },
            set: { newScope in
                guard newScope != scope else { return }
                Task(name: "Change what they see") { await model.share(with: person.id, scope: newScope) }
            },
        )
    }

    var body: some View {
        Section {
            Picker(selection: scopeBinding) {
                Text("Everything").tag(SyncShareScope.everything)
                Text("Sessions together").tag(SyncShareScope.sessions)
            } label: {
                Text("\(person.profile.name) sees")
            }
            .disabled(isWorking)
            if let since = model.since(person.id) {
                LabeledContent("Since") {
                    Text(since, format: .dateTime.day().month().year())
                }
            }
            if model.isWaiting(on: person.id) {
                Text("Waiting for \(person.profile.name) to open Piru.")
                    .captionSecondary()
            }
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("They see what you share from the moment you tap Share. When you stop sharing, their Piru removes your journal the next time it syncs. Entries they added to it stay with them.")
                if model.failures.contains(person.id) {
                    SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                }
            }
        }
        .listRowBackground(CardBackground())
        Section {
            Button(role: .destructive) {
                stopping = person
            } label: {
                SyncActionLabel(title: "Stop Sharing", isWorking: isWorking)
            }
            .disabled(isWorking)
        }
        .listRowBackground(CardBackground())
        .stopSharingDialog(for: $stopping)
    }
}

extension View {
    /// The Stop Sharing confirmation. Every screen that offers Stop Sharing presents this one, so
    /// the sentence says the same thing wherever it is asked.
    func stopSharingDialog(for person: Binding<PiruPerson?>) -> some View {
        modifier(StopSharingDialog(person: person))
    }
}

private struct StopSharingDialog: ViewModifier {
    @Binding var person: PiruPerson?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Stop Sharing?",
            isPresented: Binding(get: { person != nil }, set: { if !$0 { person = nil } }),
            titleVisibility: .visible,
            presenting: person,
        ) { person in
            Button("Stop Sharing", role: .destructive) {
                Task(name: "Stop sharing my journal") { await SyncPeopleModel.shared.stopSharing(with: person.id) }
            }
        } message: { _ in
            Text("Their Piru removes your journal the next time it syncs. Entries they added to it stay with them.")
        }
    }
}

/// A button's title, with a spinner beside it while its action runs.
struct SyncActionLabel: View {
    let title: LocalizedStringKey
    let isWorking: Bool

    var body: some View {
        HStack {
            Text(title)
            if isWorking {
                Spacer()
                ProgressView()
            }
        }
    }
}

/// The line a failed action leaves under its button.
struct SyncFailureLine: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .foregroundStyle(.red)
    }
}

extension SyncShareScope {
    var title: LocalizedStringResource {
        switch self {
        case .everything: "Everything"
        case .sessions: "Sessions together"
        }
    }
}

/// A journal shared with the owner, as its mirror holds it: the newest doses first. The sharer's
/// entries are read-only here; the owner's own can be deleted, and new ones are logged with the
/// quick log's For chip.
struct LinkedJournalView: View {
    let person: PiruPerson
    @State private var model = LinkedJournalModel()

    var body: some View {
        List {
            if model.rows.isEmpty {
                Text("Nothing here yet.")
                    .foregroundStyle(Theme.secondaryLabel)
                    .listRowBackground(CardBackground())
            }
            ForEach(model.rows) { row in
                LinkedJournalRow(row: row, sharer: person.profile.name)
                    .swipeActions {
                        if row.isMine {
                            Button("Delete", role: .destructive) { model.delete(row.id) }
                        }
                    }
            }
            .listRowBackground(CardBackground())
            LeaveJournalSection(person: person)
        }
        .themedPage()
        .navigationTitle(Text("\(person.profile.name)'s Journal"))
        .inlineNavigationTitle()
        .task(id: DoseLogService.shared.revision) { model.load(person.id) }
    }
}

/// Leave Journal, under a journal shared with the owner: the reader stops receiving it. The page
/// closes once the journal is gone.
private struct LeaveJournalSection: View {
    let person: PiruPerson
    @Environment(\.dismiss) private var dismiss
    @State private var people = SyncPeopleModel.shared
    @State private var leaving = false

    private var isWorking: Bool {
        people.working.contains(person.id)
    }

    var body: some View {
        Section {
            Button(role: .destructive) {
                leaving = true
            } label: {
                SyncActionLabel(title: "Leave Journal", isWorking: isWorking)
            }
            .disabled(isWorking)
        } footer: {
            if people.failures.contains(person.id) {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
            }
        }
        .listRowBackground(CardBackground())
        .confirmationDialog(
            Text("Leave \(person.profile.name)'s Journal?"), isPresented: $leaving, titleVisibility: .visible,
        ) {
            Button("Leave Journal", role: .destructive) {
                Task(name: "Leave a shared journal") {
                    await people.leave(person.id)
                    if !people.failures.contains(person.id) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text("Their journal is removed from this device. Entries you logged in it stay, in a new profile.")
        }
    }
}

private struct LinkedJournalRow: View {
    let row: LinkedJournalModel.Row
    let sharer: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack {
                Text(verbatim: row.substance)
                Spacer()
                Text(verbatim: row.amount)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Group {
                if row.isMine {
                    Text("\(row.date, format: .dateTime.day().month().hour().minute()) · Logged by you")
                } else {
                    Text(row.date, format: .dateTime.day().month().hour().minute())
                }
            }
            .captionSecondary()
        }
    }
}

/// The mirror's doses, read from the sharer's store.
@Observable
final class LinkedJournalModel {
    struct Row: Identifiable, Equatable {
        let id: UUID
        let substance: String
        let amount: String
        let date: Date
        /// Logged by the owner, so the owner may delete it.
        let isMine: Bool
    }

    private(set) var rows: [Row] = []
    private var person: UUID?

    /// The most rows the page shows.
    private static let limit = 300

    func load(_ person: UUID) {
        self.person = person
        let directory = ProfileDirectory.shared
        guard let container = directory.container(for: person, writable: true),
              let me = SyncPeopleModel.shared.status.linked.first(where: { $0.sharer == person })?.me
              ?? SyncLinkedSharers.me(for: person)
        else {
            rows = []
            return
        }
        var newest = FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        newest.fetchLimit = Self.limit
        let entries = (try? container.mainContext.fetch(newest)) ?? []
        rows = entries.map { entry in
            Row(
                id: entry.id, substance: entry.displayNameSnapshot ?? entry.substance,
                amount: "\(entry.amount.doseFormatted) \(entry.unit)", date: entry.timestamp,
                isMine: SyncAuthorship.isBound(entry.id, to: me),
            )
        }
    }

    /// Deletes one of the owner's own doses; sync carries the deletion to the sharer.
    func delete(_ id: UUID) {
        guard let person, let row = rows.first(where: { $0.id == id }), row.isMine,
              let context = ProfileDirectory.shared.container(for: person, writable: true)?.mainContext,
              let entry = try? context.fetch(FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.id == id })).first
        else { return }
        context.delete(entry)
        try? context.save()
        DoseLogService.shared.changed(in: person)
        load(person)
    }
}
