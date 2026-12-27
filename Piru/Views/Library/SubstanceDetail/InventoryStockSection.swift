import SwiftData
import SwiftUI

/// Rich stock card below Dose & Duration: amount, doses-left, supply bar, and
/// run-out when tracked; a quiet "Not tracked · Track" row otherwise. Its own
/// invalidation boundary, keyed on the substance's inventory rows and the
/// selected salt.
struct InventoryStockSection: View {
    let substanceName: String
    let selectedSaltForm: String?
    let inventoryItems: [InventoryItem]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator

    /// The lines read from the item's doses, derived once per change to the
    /// dose log or the item rather than on every body pass: each read is a
    /// SwiftData fetch.
    @State private var readout = StockReadout()

    private struct StockReadout {
        var subtitle: String?
        var hasUnitMismatch = false
    }

    /// Everything the readout reads: the dose log, and the tracked item's
    /// fields together with its siblings (which can claim its doses).
    private struct ReadoutKey: Hashable {
        let revision: Int
        let itemIDs: [UUID]
        let item: UUID?
        let substance: String?
        let saltForm: String?
        let unit: String?
        let currentQuantity: Double?
        let lowStockThreshold: Double?
        let doseSize: Double?
        let unitStrengthMG: Double?
        let trackingStart: Date?
    }

    private func readoutKey(for item: InventoryItem?) -> ReadoutKey {
        ReadoutKey(
            revision: DoseLogService.shared.shownRevision,
            itemIDs: inventoryItems.map(\.id),
            item: item?.id,
            substance: item?.substance,
            saltForm: item?.saltForm,
            unit: item?.unit,
            currentQuantity: item?.currentQuantity,
            lowStockThreshold: item?.lowStockThreshold,
            doseSize: item?.doseSize,
            unitStrengthMG: item?.unitStrengthMG,
            trackingStart: item?.trackingStart,
        )
    }

    /// The tracked item for this substance, preferring the currently-selected
    /// salt, then the base form. Matched by resolved substance identity, so an
    /// item stocked under an alias (e.g. "IC-26") still shows on its canonical
    /// substance's page ("Methiodone").
    /// This profile's own item first, else one another profile shares with it.
    private var trackedItem: InventoryItem? {
        SharedInventory.shared.displayItem(substance: substanceName, preferringSalt: selectedSaltForm, own: inventoryItems)
    }

    var body: some View {
        let item = trackedItem
        Section {
            if let item {
                trackedStockCard(item)
            } else {
                HStack {
                    Text("Not tracked")
                        .foregroundStyle(Theme.secondaryLabel)
                    Spacer()
                    inventoryPill("Track") {
                        navigator.present(.inventoryItemForm(
                            id: nil,
                            prefillSubstance: substanceName,
                            prefillSalt: selectedSaltForm,
                        ))
                    }
                }
            }
        } header: {
            HStack {
                Text("Inventory")
                Spacer()
                Button { navigator.push(.tool(.inventory)) } label: {
                    HStack(spacing: Spacing.xxs) {
                        Text("Show All")
                        Image(systemName: "chevron.right").font(.caption2)
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
                    .textCase(nil)
                }
                .buttonStyle(.borderless)
            }
        }
        .task(id: readoutKey(for: item)) {
            guard let item else {
                readout = StockReadout()
                return
            }
            let doses = InventoryMath.doses(for: item, in: modelContext)
            readout = StockReadout(
                subtitle: stockSubtitle(item, doses: doses),
                hasUnitMismatch: hasUnitMismatch(item, doses: doses),
            )
        }
    }

    private func trackedStockCard(_ item: InventoryItem) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    StockAmountText(item: item, style: .title2)
                    if let owner = SharedInventory.shared.owner(of: item) {
                        SharedOwnerTag(owner: owner, detail: readout.subtitle)
                    } else if let subtitle = readout.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
                Spacer(minLength: 12)
                inventoryPill("Restock") {
                    navigator.present(.inventoryItemForm(id: item.id))
                }
            }
            if let fraction = item.fillFraction {
                InventorySupplyBar(fraction: fraction, tint: item.stockStatus.barTint, status: item.stockStatus)
            }
            if readout.hasUnitMismatch {
                Label("Doses in other units aren't counted.", systemImage: "info.circle")
                    .captionSecondary()
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    /// The shared accent text-pill used for both Track and Restock, so the two
    /// states read as one affordance.
    private func inventoryPill(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .sectionLabel()
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 14)
                .padding(.vertical, Spacing.md)
                .background(Theme.accent.opacity(Theme.Opacity.tint), in: skinChipShape())
        }
        .buttonStyle(.plain)
    }

    /// Subtitle under the amount: "Citrate · ~24 doses · ~3 weeks left" when
    /// stocked (salt + the combined supply line), or "last dose <date>" when out
    /// (so we don't echo "Out").
    private func stockSubtitle(_ item: InventoryItem, doses: [DoseEntry]) -> String? {
        if item.stockStatus == .out {
            guard let last = doses.map(\.timestamp).max() else {
                return nil
            }
            let formatted = last.formatted(.dateTime.month().day())
            return String(localized: "last dose \(formatted)")
        }
        var parts: [String] = []
        if let salt = item.saltForm, !salt.isEmpty { parts.append(salt) }
        if let strength = item.strengthLabel { parts.append(strength) }
        let runOut = InventoryMath.runOut(for: item, in: modelContext)
        if let supply = inventorySupplyLine(for: item, runOut: runOut) {
            parts.append(supply)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// True when any matching dose can't be converted into the item's unit, so
    /// the card can show a calm "not counted" hint.
    private func hasUnitMismatch(_ item: InventoryItem, doses: [DoseEntry]) -> Bool {
        guard !doses.isEmpty else { return false }
        let aliases = InventoryMath.unitAliases(for: item.substance)
        // The product the item tracks is the same for each dose: resolved once.
        let product = InventoryMath.trackedCombination(for: item)
        return doses.contains {
            let snap = InventoryMath.snapshot(for: $0, trackedItem: item, combination: product)
            return InventoryMath.deduction(for: snap, unit: item.unit, unitStrengthMG: item.unitStrengthMG, aliases: aliases) == nil
        }
    }
}
