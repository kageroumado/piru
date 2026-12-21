import SwiftData
import SwiftUI

// MARK: - Substance Card

/// One recent/favorite substance card: header (color dot, name, glanceable PK
/// badge, favorite star) plus a chip row per route. Extracted from
/// `QuickLogView` so each card is a structural identity in the `LazyVStack`
/// and — crucially — owns its **ephemeral expansion state** locally, so
/// tapping a card's PK badge or "+N" chip-fold re-renders just this card
/// instead of mutating a parent `@State` set and re-running the *entire*
/// `QuickLogView.body` (dock, toolbar, every other card, re-measuring every
/// `ViewThatFits`).
struct SubstanceCardView: View, Equatable {
    let card: SubstanceCard
    let isFavorite: Bool
    /// Precomputed PK badge for this card's most recent dose, built in
    /// `QuickLogContentModel` when the history-derived caches rebuild — so the
    /// per-card `DosePK.status` call (two `SubstanceLibrary` lookups + PK math)
    /// and the live-`DoseEntry` reads never run inside `body`.
    let badge: CardPKBadge?
    /// This card's staged chip counts, as a *value* snapshot — not read via
    /// `tray.quantity(...)` per chip in `body`, which would subscribe the card
    /// to the whole `DoseTrayModel` and re-run every card's body (re-diffing
    /// thousands of chip buttons + context menus) on any staging change
    /// anywhere. Taking a comparable slice instead lets `.equatable()` skip
    /// every card but the one whose own staged state changed. The `tray` is
    /// kept for *actions* only (staging on tap), which don't subscribe the
    /// body.
    let stagedCounts: StagedChipCounts
    let tray: DoseTrayModel
    let onToggleFavorite: () -> Void
    let onMoveChip: (SubstanceGroup, DoseChip, Bool) -> Void
    let onRemoveChip: (SubstanceGroup, DoseChip) -> Void
    /// Remove the whole substance from the quick-log list.
    let onRemoveCard: () -> Void

    /// Compare only the rendered inputs — not the `tray` reference (a single
    /// shared instance) or the parent-supplied action closures (uncomparable, and
    /// they capture only stable references). Paired with `.equatable()` at the
    /// call site, this lets SwiftUI keep the existing card instance when its
    /// content + staged state are unchanged, instead of rebuilding its chip
    /// buttons and context menus on every sibling's staging change.
    static func == (lhs: SubstanceCardView, rhs: SubstanceCardView) -> Bool {
        lhs.card == rhs.card
            && lhs.isFavorite == rhs.isFavorite
            && lhs.badge == rhs.badge
            && lhs.stagedCounts == rhs.stagedCounts
    }

    @State private var customSubstanceStore = CustomSubstanceStore.shared
    @Environment(\.profileDirectory) private var directory
    /// Tracked inventory items — drives the passive "X left" hint. A `@Query`
    /// here re-renders only this card when stock changes, never the whole list.
    @Query(sort: \InventoryItem.createdAt) private var inventoryItems: [InventoryItem]
    /// Substances whose PK badge has been expanded into the full advice card.
    @State private var expandedPK = false
    /// (substance|route) groups showing their full chip set instead of the
    /// single folded row.
    @State private var expandedGroups: Set<String> = []
    /// Active route on multi-route cards; defaults to `card.routes.first` (most
    /// recently used) so each card renders one chip row at a time.
    @State private var selectedRoute: RouteOfAdministration?

    private var color: Color {
        card.tint?.color ?? .gray
    }

    /// The PK status as a glanceable badge; tapping expands the full advice.
    @ViewBuilder
    private func collapsedBadge(showsBadge: Bool) -> some View {
        if showsBadge, let badge, !expandedPK {
            Button {
                withAnimation(.snappy) { expandedPK = true }
            } label: {
                DosePKBadge(
                    remainingPercent: badge.remainingPercent,
                    lastDoseAmount: badge.lastDoseAmount,
                    unit: badge.lastDoseUnit,
                    lastDoseTimestamp: badge.lastDoseTimestamp,
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Active dose")
            .accessibilityValue(badge.accessibilityValue)
            .accessibilityHint("Shows the model estimate for your last dose")
        }
    }

    /// The title row: color dot, title, the PK badge when `badgeInline`, then
    /// the favorite star and the card's menu. Inline, the title keeps its
    /// one-line width, so ``body``'s `ViewThatFits` falls back to the stacked
    /// layout rather than wrapping it.
    private func header(badgeInline: Bool, showsBadge: Bool) -> some View {
        HStack(spacing: Spacing.md) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
            // A product/form card titles by what the user named ("Concerta",
            // "Methylphenidate XR"); a plain card keeps the regionalized,
            // relabel-aware display name.
            Text(card.title ?? customSubstanceStore.displayName(for: card.substanceName))
                .substanceTitle()
                .fixedSize(horizontal: badgeInline, vertical: false)
                .accessibilityAddTraits(.isHeader)
            // PK status as a glanceable badge instead of a two-line card —
            // tap to expand the full advice when it actually matters. The
            // badge hides while the card is open so the same fact never
            // shows twice; tapping the card collapses it back.
            if badgeInline {
                collapsedBadge(showsBadge: showsBadge)
            }
            Spacer()
            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.body)
                    .foregroundStyle(isFavorite ? Color.yellow : Theme.secondaryLabel)
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.horizontal, Spacing.xs)
                    .minimumHitTarget()
            }
            .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityInputLabels([Text("Favorite")])
            // The card's own menu: a visible control that admits the card
            // is editable, so removing a substance never means
            // long-pressing each of its chips, and the per-chip actions
            // become discoverable.
            Menu {
                Button(role: .destructive, action: onRemoveCard) {
                    Label("Remove from Quick Log", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.horizontal, Spacing.xs)
                    .minimumHitTarget()
            }
            .accessibilityLabel("More actions")
            .accessibilityInputLabels([Text("More actions"), Text("More")])
            // The quick-log list of a linked profile is the sharer's.
            .ownRecordsOnly()
        }
    }

    var body: some View {
        let showsBadge = badge?.showsBadge ?? false

        return VStack(alignment: .leading, spacing: Spacing.md) {
            // The badge sits beside the title only while the title fits its
            // line unbroken; otherwise it takes a row of its own, so a long
            // name never splits mid-word ("Lisdexamfeta / mine") to make room.
            ViewThatFits(in: .horizontal) {
                header(badgeInline: true, showsBadge: showsBadge)
                VStack(alignment: .leading, spacing: Spacing.md) {
                    header(badgeInline: false, showsBadge: showsBadge)
                    collapsedBadge(showsBadge: showsBadge)
                }
            }

            if showsBadge, expandedPK, let badge {
                Button {
                    withAnimation(.snappy) { expandedPK = false }
                } label: {
                    EntryLevelEstimateCard(
                        substanceName: card.substanceName,
                        lastDoseAmount: badge.lastDoseAmount,
                        lastDoseTimestamp: badge.lastDoseTimestamp,
                        unit: badge.lastDoseUnit,
                        route: badge.lastDoseRoute,
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Collapses the model estimate")
            }

            inventoryHint

            if let group = activeRouteGroup {
                routeSection(group)
            }
        }
        .padding(14)
        .themeCard(cornerRadius: 20)
        // Group the card's elements into one container so a VoiceOver user can
        // tell which name/badge/chips belong together, instead of 8–10 loose
        // siblings whose card-membership is only inferable from reading order.
        .accessibilityElement(children: .contain)
    }

    /// The tracked item for this card's substance, by resolved identity (the
    /// card isn't salt-specific; the base form wins when several are tracked):
    /// this profile's own, else one another profile shares with it.
    private var inventoryItem: InventoryItem? {
        SharedInventory.shared.displayItem(substance: card.substanceName, preferringSalt: nil, own: inventoryItems)
    }

    /// Passive stock hint: a supply bar (only when a baseline is set) with
    /// the "X left" amount on the line below. Nothing for untracked substances —
    /// the quick-log flow stays nudge-free.
    @ViewBuilder
    private var inventoryHint: some View {
        if let item = inventoryItem {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let fraction = item.fillFraction {
                    InventorySupplyBar(fraction: fraction, tint: item.stockStatus.barTint, status: item.stockStatus)
                }
                Text(stockHintText(item))
                    .font(.caption)
                    .foregroundStyle(item.stockStatus == .ok ? Theme.secondaryLabel : item.stockStatus.numberColor)
            }
        }
    }

    /// "75 mg left", or "Bob's · 75 mg left" for stock another profile shares.
    private func stockHintText(_ item: InventoryItem) -> String {
        let amount = item.stockStatus == .out
            ? String(localized: "Out of stock")
            : String(localized: "\(item.currentQuantity.inventoryFormatted) \(item.unit.unitDisplay(for: item.currentQuantity)) left")
        guard let owner = SharedInventory.shared.owner(of: item) else { return amount }
        return "\(SharedOwnerTag.attribution(for: owner)) · \(amount)"
    }

    private var activeRouteGroup: SubstanceGroup? {
        if let selectedRoute, let match = card.routes.first(where: { $0.route == selectedRoute }) {
            return match
        }
        return card.routes.first
    }

    private func routeSection(_ group: SubstanceGroup) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if card.routes.count > 1 {
                routeSwitcher(active: group)
            } else if showsRouteLabel(group) {
                Text(group.route.localizedName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.top, Spacing.xs)
            }

            doseChips(for: group)
        }
    }

    /// Compact inline route switcher for multi-route cards, keeping the card to
    /// one chip row while flagging any staged doses on sibling routes.
    private func routeSwitcher(active: SubstanceGroup) -> some View {
        let otherStaged = card.routes
            .filter { $0.route != active.route }
            .reduce(0) { $0 + stagedCounts.totalCount(for: $1.route) }
        return Menu {
            ForEach(card.routes) { option in
                let routeCount = stagedCounts.totalCount(for: option.route)
                Button {
                    withAnimation(.snappy) { selectedRoute = option.route }
                } label: {
                    let routeTitle = String(localized: option.route.localizedName)
                    let labelText = routeCount > 0 ? "\(routeTitle) (\(routeCount))" : routeTitle
                    if option.route == active.route {
                        Label(labelText, systemImage: "checkmark")
                    } else {
                        Text(labelText)
                    }
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(active.route.localizedName)
                if otherStaged > 0 {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.secondaryLabel)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.xs)
            .background(Color.platformSecondarySystemFill, in: skinChipShape())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Route: \(String(localized: active.route.localizedName))")
        .accessibilityHint("Switches between logged routes for this substance")
    }

    /// The route earns its line only when it tells the reader something: the
    /// card holds more than one route, or its one route isn't the substance's
    /// usual one. "Oral" over every alcohol and supplement card said nothing and
    /// cost a line per favorite.
    private func showsRouteLabel(_ group: SubstanceGroup) -> Bool {
        guard card.routes.count == 1, let substance = group.librarySubstance else { return true }
        return group.route != substance.defaultRoute
    }

    private func doseChips(for group: SubstanceGroup) -> some View {
        OneRowChips(
            items: group.doses,
            isExpanded: expandedGroups.contains(group.id),
            onExpand: {
                withAnimation(.snappy) { _ = expandedGroups.insert(group.id) }
            },
        ) { chip in
            doseChip(chip, group: group)
        } trailing: {
            Button {
                withAnimation(.snappy) {
                    tray.stageDraft(
                        substance: group.substanceName,
                        route: group.route,
                        unit: group.doses.first?.unit ?? "mg",
                        tint: group.tint,
                        librarySubstance: group.librarySubstance,
                        productName: group.stageProductName,
                        saltForm: group.saltForm,
                        focusesAmount: false,
                    )
                }
            } label: {
                // The symbol inside `Text`, so it takes the dose chips' text line
                // box and the pill comes out the same height as its neighbors.
                // Worded, because every chip is editable once staged: this is
                // the one that stages an amount of your own. The word goes in
                // translated: Skip drops an interpolated system image from the
                // catalog key, so "%@ Custom" would miss on Android.
                Text("\(Image(systemName: "slider.horizontal.3")) \(String(localized: "Custom"))")
                    .font(OneRowChipMetrics.font)
                    .padding(.horizontal, OneRowChipMetrics.horizontalPadding)
                    .padding(.vertical, OneRowChipMetrics.verticalPadding)
                    .background(Color.platformSecondarySystemFill)
                    .foregroundStyle(Theme.secondaryLabel)
                    .clipShape(skinChipShape())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Custom dose of \(customSubstanceStore.displayName(for: group.substanceName))")
        }
    }

    /// A single dose chip. Tapping stages it into the tray; re-tap increments
    /// the count ("took two pills" — one bigger entry, never two). A filled
    /// background + count badge mirror the staged state.
    private func doseChip(_ chip: DoseChip, group: SubstanceGroup) -> some View {
        let stagedCount = stagedCounts.count(route: group.route, amount: chip.amount, unit: chip.unit)
        return Button {
            withAnimation(.snappy) {
                tray.stage(
                    substance: group.substanceName,
                    route: group.route,
                    amount: chip.amount,
                    unit: chip.unit,
                    tint: group.tint,
                    librarySubstance: group.librarySubstance,
                    productName: group.stageProductName,
                    saltForm: chip.saltForm,
                    volumeML: chip.volumeML,
                    abv: chip.abv,
                    drinkName: chip.drinkName,
                    emoji: chip.emoji,
                )
            }
            // Staging is otherwise conveyed by color alone — the tree is
            // byte-identical after a tap. Speak it so a VoiceOver user gets
            // confirmation the tap did something.
            #if canImport(UIKit)
                UIAccessibility.post(
                    notification: .announcement,
                    argument: String(localized: "Staged \(customSubstanceStore.displayName(for: group.substanceName))"),
                )
            #endif
        } label: {
            chipLabel(chip)
                .font(OneRowChipMetrics.font)
                .padding(.horizontal, OneRowChipMetrics.horizontalPadding)
                .padding(.vertical, chip.hasDrinkDetail ? 8 : OneRowChipMetrics.verticalPadding)
                .background(stagedCount > 0 ? color : color.opacity(Theme.Opacity.tint))
                .foregroundStyle(stagedCount > 0 ? Color.white : Color.primary)
                .clipShape(chip.hasDrinkDetail ? AnyShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.container, style: .continuous)) : AnyShape(Capsule()))
                .contentShape(chip.hasDrinkDetail ? AnyShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.container, style: .continuous)) : AnyShape(Capsule()))
                .overlay(alignment: .topTrailing) {
                    if stagedCount > 1 {
                        chipCountBadge(stagedCount)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(chipAccessibilityLabel(chip, group: group))
        // What the chip shows ("20 mg", "IPA") is what a Voice Control user says.
        .accessibilityInputLabels([chipAccessibilityLabel(chip, group: group), chipVisibleName(chip)])
        .accessibilityValue(stagedCount > 0 ? Text("\(stagedCount) staged") : Text(verbatim: ""))
        .accessibilityAddTraits(stagedCount > 0 ? [.isSelected] : [])
        .contextMenu {
            if !directory.showsLinkedProfile {
                Button {
                    onMoveChip(group, chip, true)
                } label: { Label("Move to Front", systemImage: "arrow.up.to.line") }
                Button {
                    onMoveChip(group, chip, false)
                } label: { Label("Move to Back", systemImage: "arrow.down.to.line") }
                Divider()
                Button(role: .destructive) {
                    onRemoveChip(group, chip)
                } label: { Label("Remove from Quick Log", systemImage: "trash") }
            }
        }
    }

    /// Drink chips (alcohol recents) show emoji · name over a "volume · % · grams"
    /// subtitle; ordinary chips show the bare gram/mg amount. No substance dot:
    /// the card's header dot and the chip's tint already name the substance.
    @ViewBuilder
    private func chipLabel(_ chip: DoseChip) -> some View {
        if chip.hasDrinkDetail {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if let emoji = chip.emoji { Text(emoji) }
                    if let name = chip.drinkName, !name.isEmpty {
                        Text(name).fontWeight(.semibold)
                    } else {
                        Text("\(chip.formattedAmount) \(chip.unit.unitDisplay(for: chip.amount))").fontWeight(.semibold)
                    }
                }
                Text(chip.detailLine)
                    .font(.caption.weight(.semibold))
            }
        } else {
            Text("\(chip.formattedAmount) \(chip.unit.unitDisplay(for: chip.amount))")
        }
    }

    /// Spoken label: "Log IPA, 330 mL · 6% · 16 g" for a drink, else
    /// "Log 20 g of Caffeine" — the substance is named because a VoiceOver
    /// user swiping chip-to-chip mid-list has no visual row context.
    private func chipAccessibilityLabel(_ chip: DoseChip, group: SubstanceGroup) -> Text {
        let substance = customSubstanceStore.displayName(for: group.substanceName)
        guard chip.hasDrinkDetail else {
            return Text("Log \(chip.formattedAmount) \(chip.unit.unitDisplay(for: chip.amount)) of \(substance)")
        }
        if let name = chip.drinkName, !name.isEmpty {
            return Text("Log \(name), \(chip.detailLine)")
        }
        return Text("Log \(chip.detailLine) of \(substance)")
    }

    private func chipVisibleName(_ chip: DoseChip) -> Text {
        if chip.hasDrinkDetail, let name = chip.drinkName, !name.isEmpty {
            return Text(verbatim: name)
        }
        return Text("\(chip.formattedAmount) \(chip.unit.unitDisplay(for: chip.amount))")
    }

    private func chipCountBadge(_ count: Int) -> some View {
        Text(verbatim: "\(count)")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Theme.accent, in: skinChipShape())
            .offset(x: 6, y: -7)
    }
}
