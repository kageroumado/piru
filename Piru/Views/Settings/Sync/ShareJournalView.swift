import SwiftData
import SwiftUI

/// People ▸ a person ▸ Share My Journal: what they read and since when, with Stop Sharing; or,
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
            Button("Share") {
                Task(name: "Share my journal") { await model.share(with: person.id, scope: scope) }
            }
            .disabled(model.working.contains(person.id))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("They see what you share from the moment you tap Share. When you stop sharing, their Piru removes your journal the next time it syncs. Entries they added to it stay with them.")
                if model.failures.contains(person.id) {
                    Text("Couldn't share. Check your connection and try again.")
                        .foregroundStyle(.red)
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// Shared: what they read, since when, whether they have opened Piru since, and Stop Sharing.
private struct ShareJournalSharedSection: View {
    let person: PiruPerson
    let scope: SyncShareScope
    let model: SyncPeopleModel
    @State private var stopping = false

    var body: some View {
        Section {
            LabeledContent {
                Text(scope.title)
            } label: {
                Text("\(person.profile.name) sees")
            }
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
            Text("They see what you share from the moment you tap Share. When you stop sharing, their Piru removes your journal the next time it syncs. Entries they added to it stay with them.")
        }
        .listRowBackground(CardBackground())
        Section {
            Button("Stop Sharing", role: .destructive) { stopping = true }
                .disabled(model.working.contains(person.id))
        }
        .listRowBackground(CardBackground())
        .confirmationDialog("Stop Sharing?", isPresented: $stopping, titleVisibility: .visible) {
            Button("Stop Sharing", role: .destructive) {
                Task(name: "Stop sharing my journal") { await model.stopSharing(with: person.id) }
            }
        } message: {
            Text("Their Piru removes your journal the next time it syncs. Entries they added to it stay with them.")
        }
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
        }
        .themedPage()
        .navigationTitle(Text("\(person.profile.name)'s Journal"))
        .inlineNavigationTitle()
        .task(id: DoseLogService.shared.revision) { model.load(person.id) }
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
