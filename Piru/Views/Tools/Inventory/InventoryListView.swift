import SwiftData
import SwiftUI
import VisionKit

// MARK: - Tools summary card

/// The Inventory entry on the Tools tab: a compact hub card showing the three
/// items in use (``InventoryGlance``), tapping into the manager.
struct InventorySummaryCard: View {
    @Query private var items: [InventoryItem]
    @Query private var substanceColors: [SubstanceColor]
    @Environment(\.modelContext) private var modelContext

    private var colorMap: [String: Color] {
        Array(substanceColors).colorMap
    }

    /// Rows render only once the substance batch cache is warm: matching an
    /// item to its doses resolves its substance, and on a cold cache that falls
    /// through to a synchronous main-actor batch build — the Tools tab's
    /// cold-launch stall. Until then the card shows its subtitle, one frame in
    /// the warm case.
    @State private var warmed = false

    var body: some View {
        // Ordered once per body pass, not as three separate computed-property
        // reads (emptiness, rows, count) — each of those would re-sort the
        // inventory.
        let items = items + SharedInventory.shared.sharedIn.map(\.item)
        let topItems = warmed
            ? Array(InventoryGlance.ordered(items, latestDoses: InventoryGlance.shared.latestDoses(in: modelContext)).prefix(3))
            : []
        GlanceCard(icon: Tool.inventory.icon, title: Text(Tool.inventory.name), route: .tool(.inventory)) {
            if topItems.isEmpty {
                Text("Track how much you have on hand")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
            } else {
                VStack(spacing: Spacing.lg) {
                    ForEach(topItems) { item in
                        InventorySummaryRow(item: item, colorMap: colorMap)
                    }
                    if items.count > topItems.count {
                        GlanceMoreRow(count: items.count - topItems.count)
                    }
                }
            }
        }
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            warmed = true
        }
        .ownRecordsOnly()
    }
}

/// One image-style row inside the Tools summary card: dot + name, the plain
/// number (colored only for Low/Out), and a bar below when a baseline exists.
private struct InventorySummaryRow: View {
    let item: InventoryItem
    let colorMap: [String: Color]

    var body: some View {
        VStack(spacing: Spacing.md) {
            GlanceRow(dotColor: SubstancePalette.color(for: item.substance, colorMap: colorMap), title: Text(item.displayTitle)) {
                StockAmountText(item: item, style: .subheadline)
            }
            if let fraction = item.fillFraction {
                InventorySupplyBar(fraction: fraction, tint: item.stockStatus.barTint, status: item.stockStatus)
                    .padding(.leading, 19)
            }
        }
    }
}

// MARK: - Manager list

/// The inventory manager: a searchable, sortable list of everything tracked,
/// grouped by substance class by default.
///
/// The view is deliberately thin — all the arranging lives in
/// ``InventoryListModel``, and each row is its own `View` so a keystroke in the
/// search field doesn't re-run every row's library lookup.
struct InventoryListView: View {
    @Query private var ownItems: [InventoryItem]
    @Query private var substanceColors: [SubstanceColor]
    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext
    @Environment(\.profileDirectory) private var directory

    @State private var model = InventoryListModel()
    // Scoped to this `List` (not the whole navigation stack) so entering it from
    // the menu's "Edit" doesn't put unrelated screens into edit mode.
    #if canImport(UIKit)
        @State private var editMode: EditMode = .inactive
    #endif
    /// A plain local sheet rather than a `SheetRoute`: the editor takes the model
    /// and its current section list as inputs, neither of which a `Codable`
    /// deep-linkable route can carry.
    @State private var showsClassOrder = false
    /// The box scanner: substance, strength and pack count read off a box land
    /// in the add form prefilled.
    @State private var showsScanner = false

    private var colorMap: [String: Color] {
        Array(substanceColors).colorMap
    }

    /// This profile's items, then the ones other profiles share with it.
    private var items: [InventoryItem] {
        ownItems + SharedInventory.shared.sharedIn.map(\.item)
    }

    /// The owner of each shared-in row, by item.
    private var owners: [ObjectIdentifier: PiruProfile] {
        var owners: [ObjectIdentifier: PiruProfile] = [:]
        for entry in SharedInventory.shared.sharedIn {
            owners[ObjectIdentifier(entry.item)] = directory.profile(id: entry.ownerID)
        }
        return owners
    }

    private var sections: [InventorySectionGroup] {
        model.sections(for: items)
    }

    var body: some View {
        Group {
            if items.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .skinBackdrop()
        .navigationTitle("Inventory")
        .inlineNavigationTitle()
        .toolbar { toolbarContent }
        // Always-visible rather than pull-to-reveal: with dozens of tracked items
        // search is the primary way in, and a hidden field reads as "there is no
        // search here".
        .searchable(text: $model.searchText, placement: .automatic, prompt: Text("Search Inventory"))
        .settingsSearchFieldAccessibility(
            label: String(localized: "Search Inventory"),
            identifier: "inventory.search",
        )
        #if os(iOS)
        .fullScreenCover(isPresented: $showsScanner) {
            LabelScannerView { reading in
                Task {
                    let identified = await BoxIdentifier.identify(reading)
                    navigator.present(.inventoryItemForm(
                        id: nil,
                        prefillSubstance: identified.canonicalName,
                        prefill: identified.inventoryPrefill,
                    ))
                }
            }
        }
        #endif
        .sheet(isPresented: $showsClassOrder) {
            // Seeded with the manager's *current* section order, so the editor
            // opens showing exactly what's on screen behind it.
            InventoryClassOrderView(model: model, categories: sections.compactMap(\.category))
        }
    }

    // MARK: Empty states

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Inventory Yet", systemImage: "shippingbox")
        } description: {
            Text("Track a substance to see how much you have left as you log doses.")
        } actions: {
            Button("Track a Substance") {
                navigator.present(.inventoryItemForm(id: nil))
            }
            .buttonStyle(.borderedProminent)
        }
    }

    /// Distinct from the "nothing tracked yet" state: here the user *has* items,
    /// they're just all filtered or searched away, so the way out is to widen the
    /// query rather than add stock.
    private var noMatchesState: some View {
        ContentUnavailableView {
            Label("No Matching Items", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("No tracked substance matches the current search and filters.")
        } actions: {
            if model.hasActiveFilters {
                Button("Clear Filters") { model.clearFilters() }
            }
        }
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        if sections.isEmpty {
            VStack(spacing: 0) {
                if model.hasActiveFilters { InventoryFilterBar(model: model) }
                noMatchesState
            }
        } else {
            List {
                ForEach(sections) { section in
                    Section {
                        // A collapsed section keeps its header (with its count) but
                        // renders no rows — folding it away entirely would lose the
                        // handle to get it back.
                        if section.category.map(model.isExpanded) ?? true {
                            rows(in: section)
                        }
                    } header: {
                        if let category = section.category {
                            sectionHeader(category, count: section.items.count)
                        }
                    }
                }
            }
            .insetGroupedListStyle()
            .scrollContentBackground(.hidden)
            #if canImport(UIKit)
                .listSectionSpacing(16)
                .environment(\.editMode, $editMode)
            #endif
                .safeAreaBar(edge: .top) {
                    if model.hasActiveFilters { InventoryFilterBar(model: model) }
                }
        }
    }

    /// Rows carry `onMove` only in manual mode — attaching it unconditionally
    /// would let a drag silently renumber a list the user is viewing in some
    /// other order.
    @ViewBuilder
    private func rows(in section: InventorySectionGroup) -> some View {
        let owners = owners
        if model.canReorder {
            ForEach(section.items) { row($0, owner: owners[ObjectIdentifier($0)]) }
                .onMove(perform: move)
                .onDelete { delete(at: $0, in: section) }
        } else {
            ForEach(section.items) { row($0, owner: owners[ObjectIdentifier($0)]) }
                .onDelete { delete(at: $0, in: section) }
        }
    }

    /// A shared-in row is its owner's to delete, so it offers no swipe.
    private func row(_ item: InventoryItem, owner: PiruProfile?) -> some View {
        RouteLink(PushRoute.inventoryItem(id: item.id)) {
            InventoryRow(item: item, owner: owner, colorMap: colorMap)
        }
        .deleteDisabled(owner != nil)
        .listRowBackground(CardBackground())
    }

    private func sectionHeader(_ category: SubstanceCategory, count: Int) -> some View {
        CollapsibleCategoryHeader(category: category, count: count, isExpanded: model.isExpanded(category)) {
            model.toggleCollapsed(category)
        }
    }

    // MARK: Toolbar

    /// Two states, Files-style. Normally the bar carries just the overflow menu
    /// and the one primary action (`+`); while selecting, it collapses to `Done`
    /// so nothing competes with getting back out.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        #if canImport(UIKit)
            if editMode == .active {
                ToolbarItem(placement: .platformTopBarTrailing) {
                    Button(role: .confirm) { editMode = .inactive }
                        .fontWeight(.semibold)
                }
            } else {
                if !items.isEmpty {
                    ToolbarItem(placement: .platformTopBarTrailing) {
                        InventoryOptionsMenu(
                            model: model,
                            categories: model.availableCategories(in: items),
                            editMode: $editMode,
                            onArrangeClasses: { showsClassOrder = true },
                        )
                    }
                    ToolbarSpacer(.fixed, placement: .platformTopBarTrailing)
                }
                if DataScannerViewController.isSupported {
                    ToolbarItem(placement: .platformTopBarTrailing) {
                        Button {
                            showsScanner = true
                        } label: {
                            Image(systemName: "barcode.viewfinder")
                        }
                        .accessibilityLabel("Scan a box")
                    }
                }
                ToolbarItem(placement: .platformTopBarTrailing) {
                    Button {
                        navigator.present(.inventoryItemForm(id: nil))
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Inventory Item")
                }
            }
        #else
            if !items.isEmpty {
                ToolbarItem(placement: .automatic) {
                    InventoryOptionsMenu(
                        model: model,
                        categories: model.availableCategories(in: items),
                        onArrangeClasses: { showsClassOrder = true },
                    )
                }
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    navigator.present(.inventoryItemForm(id: nil))
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Inventory Item")
            }
        #endif
    }

    // MARK: Actions

    /// Persist the dragged order, renumbering the whole list so `sortOrder`
    /// governs display from here on. Only reachable in manual, ungrouped mode,
    /// so the visible list *is* the full list.
    private func move(from source: IndexSet, to destination: Int) {
        var ordered = sections.first?.items ?? []
        ordered.move(fromOffsets: source, toOffset: destination)
        // A shared-in item's position is its owner's.
        let owners = owners
        InventoryService.reorder(ordered.filter { owners[ObjectIdentifier($0)] == nil })
    }

    /// Stop tracking the swiped items. Offsets are section-local, so they're
    /// resolved against that section's rows rather than the flat list.
    private func delete(at offsets: IndexSet, in section: InventorySectionGroup) {
        let owners = owners
        for item in offsets.map({ section.items[$0] }) where owners[ObjectIdentifier(item)] == nil {
            InventoryService.delete(item, in: modelContext)
        }
    }
}

// MARK: - Row

/// A manager row, built to the app's standard row anatomy (the one the session
/// and journal rows use): a 9pt status dot, a `.body`-weight title over a
/// secondary subtitle, and the trailing amount. The supply bar, when the item
/// has a baseline, sits under the text column.
private struct InventoryRow: View {
    let item: InventoryItem
    /// The profile that shares this item with the active one; `nil` for the
    /// active profile's own.
    let owner: PiruProfile?
    let colorMap: [String: Color]

    @Environment(\.modelContext) private var modelContext

    /// The status dot; the supply bar's inset is its width plus the gap after
    /// it, so the bar starts at the name's leading edge.
    private static let dotSize = LegendDot.Size.large

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.md) {
                LegendDot(color: SubstancePalette.color(for: item.substance, colorMap: colorMap), size: Self.dotSize)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTitle)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let owner {
                        SharedOwnerTag(owner: owner, detail: subtitle)
                    } else if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
                Spacer(minLength: 8)
                StockAmountText(item: item, style: .body)
            }
            if let fraction = item.fillFraction {
                InventorySupplyBar(fraction: fraction, tint: barTint, status: item.stockStatus)
                    .padding(.leading, Self.dotSize.diameter + Spacing.md)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    /// A healthy shared-in stock wears its owner's color; Low and Out keep
    /// their warning tints.
    private var barTint: Color {
        guard let owner, item.stockStatus == .ok else { return item.stockStatus.barTint }
        return owner.color.p3.color
    }

    /// "~N doses left" when a dose size is tracked; for an Out item the last-dose
    /// date instead (so we don't repeat "Out"); prefixed with the complementary
    /// local brand or generic name when distinct from `item.displayTitle`.
    private var subtitle: String? {
        let brandOrGeneric = DoseTitle.localBrandSubtitle(
            forSubstance: item.substance,
            displayedTitle: item.baseDisplayTitle,
        )
        let stockLine: String?
        if item.stockStatus == .out {
            if let last = InventoryMath.consumption(for: item, in: modelContext).map(\.timestamp).max() {
                let formatted = last.formatted(.dateTime.month().day())
                stockLine = String(localized: "last dose \(formatted)")
            } else {
                stockLine = nil
            }
        } else if let doses = InventoryMath.dosesLeft(for: item) {
            stockLine = String(localized: "~\(doses) doses left")
        } else {
            stockLine = nil
        }
        let parts = [brandOrGeneric, stockLine].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Amount text

/// The trailing stock number with a dimmed unit, or a colored "Out" — colored
/// only for Low/Out per the governing rule.
struct StockAmountText: View {
    let item: InventoryItem
    var style: Font = .body

    var body: some View {
        let status = item.stockStatus
        if status == .out {
            Text("Out")
                .font(style.weight(.semibold))
                .foregroundStyle(status.numberColor)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(item.currentQuantity.inventoryFormatted)
                    .font(style.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(status.numberColor)
                Text(item.unit.unitDisplay(for: item.currentQuantity))
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }
}
