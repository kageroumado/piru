import SwiftData
import SwiftUI

/// Settings ▸ Journal ▸ Timeline ▸ Hide From Timelines: pick specific
/// substances whose curves stay off the vertical timeline and session graphs
/// while their entries remain visible in the Journal log.
struct HiddenTimelineSubstancesView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(.timelineHiddenSubstances) private var hiddenRaw

    @State private var query = ""
    @State private var loggedRows: [Row] = []
    @State private var searchRows: [Row] = []
    @State private var hiddenRows: [Row] = []

    struct Row: Identifiable, Hashable {
        let id: String
        let displayName: String
        let category: SubstanceCategory
    }

    private var hiddenKeys: Set<String> {
        TimelineVisibility.decode(hiddenRaw)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        List {
            Group {
                if !trimmedQuery.isEmpty {
                    searchContent
                } else {
                    browseContent
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .searchable(text: $query, prompt: "Search substances")
        .settingsSearchFieldAccessibility(
            label: String(localized: "Search substances"),
            identifier: "hiddenTimeline.search",
        )
        .navigationTitle("Hide From Timelines")
        .inlineNavigationTitle()
        .toolbar {
            if !hiddenKeys.isEmpty {
                ToolbarItem(placement: .automatic) {
                    Button("Show All") {
                        hiddenRaw = ""
                    }
                }
            }
        }
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            rebuildLoggedRows()
            rebuildHiddenRows()
        }
        .onChange(of: hiddenRaw) {
            rebuildHiddenRows()
        }
        .task(id: query) {
            let q = trimmedQuery
            guard !q.isEmpty else {
                searchRows = []
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await runSearch(for: q)
        }
    }

    private var visibleLoggedRows: [Row] {
        loggedRows.filter { !hiddenKeys.contains($0.id) }
    }

    @ViewBuilder
    private var browseContent: some View {
        if !hiddenRows.isEmpty {
            Section {
                ForEach(hiddenRows) { row in
                    substanceRow(row, isHidden: true, section: "hidden")
                }
            } header: {
                Text("Hidden")
            } footer: {
                if visibleLoggedRows.isEmpty {
                    explanationFooter
                        .wrappingFooter()
                }
            }
        }

        if !visibleLoggedRows.isEmpty {
            Section {
                ForEach(visibleLoggedRows) { row in
                    substanceRow(row, isHidden: false, section: "journal")
                }
            } header: {
                Text("In Your Journal")
            } footer: {
                explanationFooter
                    .wrappingFooter()
            }
        }

        if hiddenRows.isEmpty, visibleLoggedRows.isEmpty {
            ContentUnavailableView(
                "No Logged Substances",
                systemImage: "eye.slash",
                description: Text("Search above to choose substances to hide from timeline curves."),
            )
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var searchContent: some View {
        if searchRows.isEmpty {
            ContentUnavailableView.search(text: query)
                .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(searchRows) { row in
                    substanceRow(row, isHidden: hiddenKeys.contains(row.id), section: "search")
                }
            } footer: {
                explanationFooter
                    .wrappingFooter()
            }
        }
    }

    private var explanationFooter: some View {
        Text("Entries stay visible in your Journal, Search, and Insights. Only their timeline curves are hidden.")
    }

    private func substanceRow(_ row: Row, isHidden: Bool, section: String) -> some View {
        Button {
            hiddenRaw = TimelineVisibility.toggling(row.id, in: hiddenRaw)
        } label: {
            HStack(spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(row.displayName)
                        .foregroundStyle(.primary)
                    Text(row.category.displayName)
                        .captionSecondary()
                }
                Spacer()
                if isHidden {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hiddenTimeline.\(section).\(row.id)")
        .accessibilityAddTraits(isHidden ? [.isSelected] : [])
    }

    private func rebuildLoggedRows() {
        let entries = DoseLogEntries.shared.entries(in: modelContext)
        var seen: Set<String> = []
        var rows: [Row] = []
        for entry in entries {
            let key = TimelineVisibility.canonicalKey(for: entry.substance)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            rows.append(Self.makeRow(key: key, fallbackName: entry.substance))
        }
        loggedRows = rows.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    private func rebuildHiddenRows() {
        let loggedByID = Dictionary(uniqueKeysWithValues: loggedRows.map { ($0.id, $0) })
        hiddenRows = hiddenKeys
            .map { key in loggedByID[key] ?? Self.makeRow(key: key, fallbackName: key) }
            .sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
    }

    private func runSearch(for q: String) async {
        var seen: Set<String> = []
        var rows: [Row] = []

        // Logged substances matching the query appear first.
        let lower = q.lowercased()
        for row in loggedRows where row.displayName.lowercased().contains(lower) || row.id.contains(lower) {
            if seen.insert(row.id).inserted {
                rows.append(row)
            }
        }

        // Library + custom overlay matches fill out the rest.
        let matches = await SubstanceLibrary.searchMatchesAsync(q, limit: 40)
        guard !Task.isCancelled else { return }
        for match in matches {
            let key = match.substance.name.lowercased()
            guard seen.insert(key).inserted else { continue }
            rows.append(Row(
                id: key,
                displayName: match.substance.displayTitle,
                category: match.substance.category,
            ))
        }
        searchRows = rows
    }

    private static func makeRow(key: String, fallbackName: String) -> Row {
        if let substance = SubstanceLibrary.lookup(fallbackName) ?? SubstanceLibrary.lookup(key) {
            return Row(
                id: substance.name.lowercased(),
                displayName: substance.displayTitle,
                category: substance.category,
            )
        }
        let customName = CustomSubstanceStore.shared.displayName(for: fallbackName)
        return Row(id: key, displayName: customName, category: .other)
    }
}
