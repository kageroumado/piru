import SwiftData
import SwiftUI

/// The interaction checker. Holds the color rows and nothing else, so the body
/// that builds the color map runs when a color row changes, and never for a
/// keystroke or a pick in ``InteractionCheckerContent``.
struct InteractionCheckerView: View {
    @Query private var substanceColors: [SubstanceColor]

    var body: some View {
        InteractionCheckerContent(colorMap: substanceColors.colorMap)
    }
}

private struct InteractionCheckerContent: View {
    /// Lowercased substance name to its color, built by ``InteractionCheckerView``.
    let colorMap: [String: Color]

    @Environment(\.modelContext) private var modelContext

    @State private var selected: [InteractionCheckerPick] = []
    @State private var results: [InteractionResult] = []
    @State private var combinationMetabolites: [CombinationMetabolite.Formation] = []
    /// The enzyme hubs of the one picked substance, read when the pick changes: about 25 database
    /// reads, which a body pass per keystroke must not repeat.
    @State private var enzymePreview: EnzymePreview?
    @State private var searchText = ""
    @State private var searchResults: [SubstanceMatch] = []
    @State private var showSearchResults = false
    @State private var searchTrigger = 0
    @FocusState private var isSearchFocused: Bool

    private var selectedNames: [String] {
        selected.map(\.name)
    }

    /// Logged substances, most-used first — bucketed and titled once per
    /// dose-log revision in the `.task`, not per body pass.
    @State private var usedCounts: [InteractionCheckerPick] = []
    @State private var warmed = SubstanceStore.shared.isBatchCacheWarm

    /// Top 6 most-used substances, excluding already-selected ones — a cheap
    /// filter over the precomputed unique-substance counts.
    private var mostUsed: [InteractionCheckerPick] {
        let selectedLower = Set(selected.map { $0.name.lowercased() })
        return Array(
            usedCounts
                .filter { !selectedLower.contains($0.name.lowercased()) }
                .prefix(6),
        )
    }

    /// Counts every dose, newest first, from the dose log every other screen
    /// reads (``DoseLogEntries``). Never an unbounded `@Query` here: that
    /// re-fetches and re-sorts the whole log on the main actor after every save.
    private func rebuildUsedCounts() {
        var counts: [String: (displayName: String, count: Int)] = [:]
        for entry in DoseLogEntries.shared.entries(in: modelContext) {
            let key = entry.substance.lowercased()
            if var existing = counts[key] {
                existing.count += 1
                counts[key] = existing
            } else {
                counts[key] = (displayName: entry.substance, count: 1)
            }
        }
        usedCounts = counts.values
            .sorted { $0.count > $1.count }
            .map { InteractionCheckerPick($0.displayName) }
    }

    private var hasExactMatch: Bool {
        let q = searchText.lowercased()
        return searchResults.contains { $0.substance.name.lowercased() == q || $0.substance.aliases.contains { $0.lowercased() == q } }
    }

    private var selectedLowerSet: Set<String> {
        Set(selected.map { $0.name.lowercased() })
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                PinnedSubstancesStrip(
                    selectedNames: selectedLowerSet,
                    colorMap: colorMap,
                    warmed: warmed,
                    onToggleSelection: toggleSubstance(_:),
                )
                searchSection
                selectedSection
                frequentlyUsedSection
                emptyStatePrompt
                singleDrugEnzymeSection
                resultsSection
                combinationSection
            }
            .padding(.horizontal)
            .padding(.bottom, 80)
        }
        .scrollDismissesKeyboard(.interactively)
        .skinBackdrop()
        .task(id: DoseLogService.shared.shownRevision) {
            await SubstanceStore.shared.ensureAllLoaded()
            warmed = true
            rebuildUsedCounts()
        }
        #if DEBUG
        // The screenshot tour's pair to check: the route carries no payload.
        .task {
            for name in ScreenshotTour.takeStagedInteraction() {
                addSubstance(name)
            }
        }
        #endif
    }

    // MARK: - Search

    private var searchSection: some View {
        VStack(spacing: Spacing.md) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
                TextField("Search substances", text: $searchText)
                    .accessibilityLabel(Text("Search substances"))
                    .autocorrectionDisabled()
                    .focused($isSearchFocused)
                    .onChange(of: searchText) {
                        if searchText.isEmpty {
                            searchResults = []
                            showSearchResults = false
                        } else {
                            searchTrigger += 1
                        }
                    }
                    .task(id: searchTrigger) {
                        guard searchTrigger > 0 else { return }
                        try? await Task.sleep(for: .milliseconds(150))
                        guard !Task.isCancelled, !searchText.isEmpty else { return }
                        let results = await SubstanceLibrary.searchMatchesAsync(searchText, limit: 8)
                        guard !Task.isCancelled else { return }
                        searchResults = results
                        showSearchResults = true
                    }
                    .onSubmit {
                        if let first = searchResults.first {
                            addSubstance(first.substance.name)
                        } else if !searchText.isEmpty {
                            addSubstance(searchText)
                        }
                    }
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, 11)
            .themeCapsule()

            if showSearchResults, !searchResults.isEmpty {
                searchDropdown
            }
        }
    }

    // MARK: - Selected Capsules

    @ViewBuilder
    private var selectedSection: some View {
        if !selected.isEmpty {
            FlowLayout(spacing: Spacing.md) {
                ForEach(selected, id: \.name) { pick in
                    substanceCapsule(pick, removable: true) {
                        removeSubstance(pick.name)
                    }
                    .contextMenu {
                        pinMenuButton(for: pick.name)
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    @ViewBuilder
    private var emptyStatePrompt: some View {
        if selected.isEmpty, !showSearchResults {
            HStack(spacing: Spacing.md) {
                Image(systemName: "hand.tap")
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
                Text("Choose at least 2 substances")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
    }

    // MARK: - Single-drug enzyme bridge preview

    @ViewBuilder
    private var singleDrugEnzymeSection: some View {
        if selected.count == 1, let pick = selected.first, let enzymePreview,
           !enzymePreview.outgoing.isEmpty || !enzymePreview.incoming.isEmpty {
            DirectionalEnzymeBridgeView(
                substanceName: pick.title,
                outgoingHubs: enzymePreview.outgoing,
                incomingHubs: enzymePreview.incoming,
                isInteractive: { _ in true },
                onSelectDrug: { partner in
                    addSubstance(partner)
                },
            )
            .padding(Spacing.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themeCard()
        }
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsSection: some View {
        if selected.count >= 2 {
            if results.isEmpty {
                VStack(spacing: Spacing.md) {
                    HStack(spacing: Spacing.lg) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(Theme.secondaryLabel)
                            .font(.piru(.title3))
                            .accessibilityHidden(true)
                        Text("No interactions found in Piru's database.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    Text("Coverage is incomplete. A missing interaction does not mean there is no risk.")
                        .font(.caption)
                        .foregroundStyle(Color.platformTertiaryLabel)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.xxl)
                .themeCard()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    // A count only says something from two up; one card is one.
                    if results.count > 1 {
                        Text("\(results.count) Interactions Found")
                            .font(.caption.weight(.semibold))
                            // Max severity, not the first row's: results are ordered by
                            // relevance score, which can rank a caution above a danger.
                            .foregroundStyle((results.map(\.severity).max() ?? .caution).labelColor)
                            .textCase(.uppercase)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, Spacing.xxl)
                            .padding(.top, Spacing.xl)
                            .padding(.bottom, Spacing.md)
                    }

                    ForEach(Array(results.enumerated()), id: \.offset) { index, warning in
                        if index > 0 {
                            Divider().padding(.leading, 46)
                        }
                        NavigationLink {
                            InteractionTimelineView(
                                substanceA: warning.substanceA,
                                substanceB: warning.substanceB,
                                severity: warning.severity,
                                mechanism: warning.description,
                            )
                        } label: {
                            HStack {
                                InteractionWarningRow(warning: warning)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.secondaryLabel)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, Spacing.xxl)
                            .padding(.vertical, Spacing.md)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.bottom, Spacing.xs)
                }
                .padding(.top, results.count > 1 ? 0 : Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .themeCard()
            }
        }
    }

    // MARK: - Frequently Used

    @ViewBuilder
    private var frequentlyUsedSection: some View {
        if !mostUsed.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Frequently Used")
                    .sectionHeader()

                FlowLayout(spacing: Spacing.md) {
                    ForEach(mostUsed, id: \.name) { item in
                        substanceCapsule(item, removable: false) {
                            addSubstance(item.name)
                        }
                        .contextMenu {
                            pinMenuButton(for: item.name)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var searchDropdown: some View {
        let selectedLower = Set(selected.map { $0.name.lowercased() })
        let shown = Array(searchResults.filter { !selectedLower.contains($0.substance.name.lowercased()) }.prefix(6))
        let showCustom = !searchText.isEmpty && !hasExactMatch

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, match in
                let substance = match.substance
                if index > 0 {
                    Divider().padding(.leading, Spacing.xxl)
                }
                HStack(spacing: 0) {
                    Button {
                        // The molecule is what interacts; the brand only titles the row.
                        addSubstance(substance.name)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(match.displayName)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                if let secondary = match.secondaryLine() {
                                    Text(secondary)
                                        .captionSecondary()
                                }
                            }
                            Spacer()
                            Text(substance.category.displayName)
                                .font(.caption2)
                                .textCase(CapsuleChipSize.compact.wordCase)
                                .padding(.horizontal, Spacing.sm)
                                .padding(.vertical, Spacing.xxs)
                                .background(.fill.secondary, in: skinChipShape())
                        }
                        .padding(.leading, Spacing.xxl)
                        .padding(.trailing, Spacing.md)
                        .padding(.vertical, Spacing.lg)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    PinSubstanceButton(substanceName: substance.name, displayName: match.displayName)
                        .padding(.trailing, Spacing.md)
                }
            }

            if showCustom {
                if !shown.isEmpty {
                    Divider().padding(.leading, Spacing.xxl)
                }
                Button {
                    addSubstance(searchText)
                } label: {
                    HStack {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                        Text("Use \"\(searchText)\"")
                            .font(.body)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("Custom")
                            .font(.caption2)
                            .textCase(CapsuleChipSize.compact.wordCase)
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xxs)
                            .background(Theme.accent.opacity(Theme.Opacity.emphasis), in: skinChipShape())
                            .foregroundStyle(Theme.accent)
                    }
                    .padding(.horizontal, Spacing.xxl)
                    .padding(.vertical, Spacing.lg)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .themeCard(cornerRadius: Theme.CornerRadius.container)
    }

    // MARK: - Capsule View

    private func substanceCapsule(_ pick: InteractionCheckerPick, removable: Bool, action: @escaping () -> Void) -> some View {
        let color = colorMap[pick.name.lowercased()] ?? Theme.accent

        return Button(action: action) {
            HStack(spacing: 5) {
                if removable {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(color)
                } else {
                    SubstanceChipDot(color: color)
                }
                Text(pick.title)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, 7)
            .background(color.opacity(Theme.Opacity.tint))
            // `Color.primary`, because the hierarchical `.primary` inside a
            // button label resolves to the button's tint.
            .foregroundStyle(Color.primary)
            .clipShape(skinChipShape())
        }
        .accessibilityLabel(removable ? Text("Remove \(pick.title)") : Text(pick.title))
    }

    @ViewBuilder
    private func pinMenuButton(for substanceName: String) -> some View {
        let store = PinnedInteractionSubstancesStore.shared
        let isPinned = store.isPinned(substanceName)
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                store.toggle(substanceName)
            }
        } label: {
            Label(
                isPinned ? "Unpin" : "Pin for Quick Access",
                systemImage: isPinned ? "xmark" : "pin",
            )
        }
    }

    // MARK: - Actions

    private func toggleSubstance(_ name: String) {
        if selectedLowerSet.contains(name.lowercased()) {
            removeSubstance(name)
        } else {
            addSubstance(name)
        }
    }

    private func removeSubstance(_ name: String) {
        let target = name.lowercased()
        withAnimation(.easeInOut(duration: 0.2)) {
            selected.removeAll { $0.name.lowercased() == target }
            recheckInteractions()
        }
    }

    private func addSubstance(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        guard !selected.contains(where: { $0.name.lowercased() == trimmed.lowercased() }) else { return }
        guard selected.count < 8 else { return }

        withAnimation(.easeInOut(duration: 0.2)) {
            selected.append(InteractionCheckerPick(trimmed))
        }
        searchText = ""
        searchResults = []
        showSearchResults = false
        isSearchFocused = false
        recheckInteractions()
    }

    private func recheckInteractions() {
        enzymePreview = selected.count == 1 ? selected.first.map { EnzymePreview(name: $0.name) } : nil
        guard selected.count >= 2 else {
            results = []
            combinationMetabolites = []
            return
        }
        results = InteractionChecker.checkBatch(selectedNames, against: [], policy: .explore)
        combinationMetabolites = CombinationMetabolite.formed(
            among: selectedNames, catalog: SubstanceStore.shared.combinationMetabolites(),
        )
    }

    // MARK: - Combination metabolites

    @ViewBuilder
    private var combinationSection: some View {
        if selected.count >= 2, !combinationMetabolites.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Combination Products")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Spacing.xxl)
                    .padding(.top, Spacing.xl)
                    .padding(.bottom, Spacing.md)

                ForEach(Array(combinationMetabolites.enumerated()), id: \.offset) { index, formation in
                    if index > 0 {
                        Divider().padding(.leading, 46)
                    }
                    CombinationMetaboliteBanner(formation: formation)
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.vertical, Spacing.md)
                }
                .padding(.bottom, Spacing.xs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .themeCard()
        }
    }
}

// MARK: - Picker Item & Pinned Substances

/// The enzymes one substance blocks or speeds for others, and the ones that clear it.
private struct EnzymePreview {
    let outgoing: [EnzymeBridgeHub]
    let incoming: [EnzymeBridgeHub]

    init(name: String) {
        let hubs = SubstanceLibrary.lookup(name).map { SubstanceStore.shared.detailInsights(for: $0).enzymeHubs } ?? []
        outgoing = hubs.filter { $0.direction == .blocksOthers || $0.direction == .speedsOthers }
        incoming = hubs.filter { $0.direction == .clearedBy }
    }
}

/// A substance in the picker: the name the checker matches on, and what the
/// user calls it (``Substance/displayTitle``) for the chip.
private struct InteractionCheckerPick {
    let name: String
    let title: String

    init(_ name: String, warmed: Bool = SubstanceStore.shared.isBatchCacheWarm) {
        self.name = name
        title = warmed ? (SubstanceLibrary.lookup(name)?.displayTitle ?? name) : name
    }
}

private struct PinSubstanceButton: View {
    let substanceName: String
    let displayName: String
    @State private var pinnedStore = PinnedInteractionSubstancesStore.shared

    var body: some View {
        let isPinned = pinnedStore.isPinned(substanceName)
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                pinnedStore.toggle(substanceName)
            }
        } label: {
            Image(systemName: "pin")
                .font(.subheadline.weight(isPinned ? .semibold : .regular))
                .foregroundStyle(isPinned ? Theme.accent : Color.platformTertiaryLabel)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isPinned
                ? Text("Unpin \(displayName)")
                : Text("Pin \(displayName)"),
        )
    }
}

private struct PinnedSubstancesStrip: View {
    let selectedNames: Set<String>
    let colorMap: [String: Color]
    let warmed: Bool
    let onToggleSelection: (String) -> Void
    @State private var pinnedStore = PinnedInteractionSubstancesStore.shared

    var body: some View {
        let picks = pinnedStore.substances.map { InteractionCheckerPick($0, warmed: warmed) }
        if !picks.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.md) {
                    ForEach(picks, id: \.name) { pick in
                        PinnedSubstanceChip(
                            title: pick.title,
                            color: colorMap[pick.name.lowercased()] ?? Theme.accent,
                            isSelected: selectedNames.contains(pick.name.lowercased()),
                            onTap: { onToggleSelection(pick.name) },
                            onUnpin: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    pinnedStore.unpin(pick.name)
                                }
                            },
                        )
                    }
                }
                .padding(.vertical, Spacing.xxs)
            }
            .scrollIndicators(.hidden)
        }
    }
}

private struct PinnedSubstanceChip: View {
    let title: String
    let color: Color
    let isSelected: Bool
    let onTap: () -> Void
    let onUnpin: () -> Void

    var body: some View {
        let shape = skinChipShape()
        Button(action: onTap) {
            HStack(spacing: 5) {
                Image(systemName: isSelected ? "checkmark" : "pin")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, 7)
            .background(color.opacity(isSelected ? Theme.Opacity.emphasis : Theme.Opacity.tint), in: shape)
            .overlay {
                if isSelected {
                    shape.stroke(color.opacity(0.65), lineWidth: 1)
                }
            }
            .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onUnpin) {
                Label("Unpin", systemImage: "xmark")
            }
        }
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(
            isSelected
                ? Text("Removes from interaction check")
                : Text("Adds to interaction check"),
        )
    }
}
