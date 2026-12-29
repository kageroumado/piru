import SwiftData
import SwiftUI

/// A journal shared with the owner, as its mirror holds it: the newest doses first, under who
/// shares it. The sharer's entries are read-only here; the owner's own can be deleted, and new
/// ones are logged with the quick log's For chip. Leaving it is on the sharer's page in Profiles (Sharing on Android).
struct LinkedJournalView: View {
    let person: PiruPerson
    @State private var model = LinkedJournalModel()

    var body: some View {
        let name = person.profile.name
        List {
            Section {
                if model.rows.isEmpty {
                    Text("Nothing here yet.")
                        .foregroundStyle(Theme.secondaryLabel)
                }
                ForEach(model.rows) { row in
                    LinkedJournalRow(row: row)
                        .swipeActions {
                            if row.isMine {
                                Button("Delete", role: .destructive) { model.delete(row.id) }
                            }
                        }
                }
            } header: {
                Text("Shared by \(name)")
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle(Text("\(name)'s Journal"))
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .principal) {
                LinkedJournalTitle(profile: person.profile)
            }
        }
        .task(id: DoseLogService.shared.revision) {
            await SubstanceStore.shared.ensureAllLoaded()
            model.load(person.id)
        }
    }
}

/// The sharer's avatar beside "<Name>'s Journal", in the bar.
private struct LinkedJournalTitle: View {
    let profile: PiruProfile

    var body: some View {
        HStack(spacing: Spacing.sm) {
            ProfileAvatarView(profile, diameter: 22)
                .accessibilityHidden(true)
            Text("\(profile.name)'s Journal")
                .font(.headline)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct LinkedJournalRow: View {
    let row: LinkedJournalModel.Row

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
                    Text("\(row.date, format: .dateTime.day().month().hour().minute()) · added by you")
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
        rows = Self.makeRows(from: entries, authoredBy: me)
    }

    /// Formats mirrored journal entries for display using ``DoseTitle/resolve(for:)`` so a
    /// reader sees the sharer's product name ("Concerta") rather than the canonical snapshot
    /// ("Methylphenidate XR").
    static func makeRows(from entries: [DoseEntry], authoredBy me: UUID) -> [Row] {
        entries.map { entry in
            Row(
                id: entry.id,
                substance: DoseTitle.resolve(for: entry),
                amount: entry.isUnknownDose ? entry.amountDisplay : "\(entry.amount.doseFormatted) \(entry.unit)",
                date: entry.timestamp,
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
        context.saveOrLog("delete own dose in a linked journal")
        DoseLogService.shared.changed(in: person)
        load(person)
    }
}
