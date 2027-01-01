import Foundation
import SwiftData

// MARK: - InventoryService (mutations + cache refresh)

/// The write side of inventory: stateless mutations that append ``ManualEvent``s,
/// refresh the ``InventoryItem/currentQuantity`` cache, and manage the baseline
/// and low-stock flag. Notification *scheduling* is wired separately
/// (`DoseNotificationManager`, Phase 2); this type only keeps the de-dupe flag
/// honest so a future dip re-fires.
@MainActor
enum InventoryService {
    /// Existing tracked item with this identity, if any. Substance identity is
    /// ``InventoryMath/matchKey(for:)``, so "IC-26" and "Methiodone" are one
    /// item; salt is strict (`nil == nil`); isomer and product must match too.
    /// When `unit` or `unitStrengthMG` is provided, distinct strengths (e.g.
    /// 10 mg vs 20 mg tabs, 20 mg tabs vs loose `mg`, or 20 mg/mL vs 40 mg/mL
    /// solutions) and unreconcilable units (e.g. `mg` powder vs `mL` solution,
    /// or `tabs` vs `caps`) stay separate items.
    static func find(
        substance: String,
        saltForm: String?,
        isomer: String? = nil,
        productName: String? = nil,
        unit: String? = nil,
        unitStrengthMG: Double? = nil,
        in ctx: ModelContext,
    ) -> InventoryItem? {
        find(
            substance: substance,
            saltForm: saltForm,
            isomer: isomer,
            productName: productName,
            unit: unit,
            unitStrengthMG: unitStrengthMG,
            among: (try? ctx.fetch(FetchDescriptor<InventoryItem>())) ?? [],
        )
    }

    /// ``find(substance:saltForm:isomer:productName:unit:unitStrengthMG:in:)`` over an already-fetched list.
    static func find(
        substance: String,
        saltForm: String?,
        isomer: String? = nil,
        productName: String? = nil,
        unit: String? = nil,
        unitStrengthMG: Double? = nil,
        among items: [InventoryItem],
    ) -> InventoryItem? {
        let key = InventoryMath.matchKey(for: substance)
        let identity = FormIdentity(isomer: isomer, productName: productName)
        let sameForm = items.filter {
            InventoryMath.matchKey(for: $0.substance) == key && $0.saltForm == saltForm
                && FormIdentity(isomer: $0.isomer, productName: $0.productName) == identity
        }
        guard !sameForm.isEmpty else { return nil }
        guard unit != nil || unitStrengthMG != nil else { return sameForm.first }

        let incomingStrength = unit.map { InventoryMath.supportsStrength($0) ? normalizedPositive(unitStrengthMG) : nil }
            ?? normalizedPositive(unitStrengthMG)
        let aliases = InventoryMath.unitAliases(for: substance)

        // 1. Exact strength match with compatible unit (e.g. restocking 10 mg tabs into 10 mg tabs,
        //    or 20 mg/mL into 20 mg/mL — never folding caps into tabs or mL into tabs).
        if let incomingStrength {
            if let exact = sameForm.first(where: { existing in
                guard InventoryMath.strengthsMatch(existing.unitStrengthMG, incomingStrength) else { return false }
                guard let unit else { return true }
                return InventoryMath.convert(
                    1, from: unit, to: existing.unit,
                    unitStrengthMG: existing.unitStrengthMG,
                    strengthUnit: existing.unit,
                    aliases: aliases,
                ) != nil
            }) {
                return exact
            }
            // A stated strength is its own stock: 20 mg tablets stay apart from
            // 10 mg ones and from the same substance tracked as loose milligrams,
            // and ``InventoryMath/owner(of:among:)`` sends each dose to one of them.
            return nil
        }

        // 2. No incoming strength: match a strengthless item whose unit reconciles
        //    (mg ↔ g, mL ↔ mL, caps ↔ caps — keeping mg separate from mL).
        if let unit {
            if let exact = sameForm.first(where: { existing in
                existing.unitStrengthMG == nil && InventoryMath.convert(
                    1, from: unit, to: existing.unit, aliases: aliases,
                ) != nil
            }) {
                return exact
            }
            // Fold a mass restock into a counted item ONLY when there is a single
            // unambiguous strength-bearing counted item for this substance + form.
            if DoseQuantity.massUnit(unit) != nil {
                let counted = sameForm.filter {
                    $0.unitStrengthMG != nil && InventoryMath.isCountUnit($0.unit)
                }
                if counted.count == 1 {
                    return counted[0]
                }
            }
            return nil
        }

        return sameForm.first { $0.unitStrengthMG == nil }
    }

    /// The item a dose of this identity logged now would deduct from — the
    /// stock a scheduled med draws on. A salted dose with no item of its salt
    /// falls back to the salt-less items, as a med scheduled with a salt still
    /// draws on the salt-less supply.
    static func stock(
        substance: String,
        saltForm: String?,
        isomer: String?,
        productName: String?,
        amount: Double? = nil,
        unit: String? = nil,
        volumeML: Double? = nil,
        among items: [InventoryItem],
        at date: Date = .now,
    ) -> InventoryItem? {
        let key = InventoryMath.matchKey(for: substance)
        let sameSubstance = items.filter { InventoryMath.matchKey(for: $0.substance) == key }
        let aliases = InventoryMath.unitAliases(for: substance)
        func owner(salt: String?) -> InventoryItem? {
            InventoryMath.owner(
                isomer: isomer,
                productName: productName,
                amount: amount,
                unit: unit,
                volumeML: volumeML,
                aliases: aliases,
                at: date,
                among: sameSubstance.filter { $0.saltForm == salt },
            )
        }
        return owner(salt: saltForm) ?? (saltForm == nil ? nil : owner(salt: nil))
    }

    /// The tracked item — own first, else shared-in — that a dose with these
    /// facets taken at `date` would deduct from. Uses the exact salt + form +
    /// strength routing and `trackingStart` rules of
    /// ``InventoryMath/assignedDoses(for:in:)`` and ``SharedInventory/route(_:known:)``,
    /// so UI opt-out controls appear only when the dose would actually draw down stock.
    static func matchingTrackedItem(
        substance: String,
        substanceUID: String? = nil,
        saltForm: String?,
        isomer: String?,
        productName: String?,
        amount: Double? = nil,
        unit: String? = nil,
        volumeML: Double? = nil,
        at date: Date,
        own: [InventoryItem],
        shared: [InventoryItem] = SharedInventory.shared.sharedIn.map(\.item),
    ) -> InventoryItem? {
        let key = substanceUID ?? InventoryMath.matchKey(for: substance)
        let aliases = InventoryMath.unitAliases(for: substance)
        func routed(among items: [InventoryItem]) -> InventoryItem? {
            let siblings = items.filter {
                $0.saltForm == saltForm && InventoryMath.matchKey(for: $0.substance) == key
            }
            return InventoryMath.owner(
                isomer: isomer,
                productName: productName,
                amount: amount,
                unit: unit,
                volumeML: volumeML,
                aliases: aliases,
                at: date,
                among: siblings,
            )
        }
        return routed(among: own) ?? routed(among: shared)
    }

    /// Context-backed overload of ``matchingTrackedItem(substance:substanceUID:saltForm:isomer:productName:amount:unit:volumeML:at:own:shared:)``
    /// that resolves the target profile's own and shared-in items, honoring the
    /// quick-log `For` recipient and skipping linked mirrors.
    static func matchingTrackedItem(
        substance: String,
        substanceUID: String? = nil,
        saltForm: String?,
        isomer: String?,
        productName: String?,
        amount: Double? = nil,
        unit: String? = nil,
        volumeML: Double? = nil,
        at date: Date,
        in context: ModelContext,
        recipientID: UUID? = nil,
        directory: ProfileDirectory = .shared,
        sharedInventory: SharedInventory = .shared,
    ) -> InventoryItem? {
        guard let items = trackedItemsForBookkeeping(
            in: context,
            recipientID: recipientID,
            directory: directory,
            sharedInventory: sharedInventory,
        ) else { return nil }
        return matchingTrackedItem(
            substance: substance,
            substanceUID: substanceUID,
            saltForm: saltForm,
            isomer: isomer,
            productName: productName,
            amount: amount,
            unit: unit,
            volumeML: volumeML,
            at: date,
            own: items.own,
            shared: items.shared,
        )
    }

    /// Whether any staged dose in `doses` would deduct from a tracked own or
    /// shared item for the target profile, fetched once across the batch.
    static func hasAnyMatchingTrackedItem(
        for doses: [StagedDose],
        at date: Date,
        in context: ModelContext,
        recipientID: UUID? = nil,
        directory: ProfileDirectory = .shared,
        sharedInventory: SharedInventory = .shared,
    ) -> Bool {
        guard !doses.isEmpty,
              let items = trackedItemsForBookkeeping(
                  in: context,
                  recipientID: recipientID,
                  directory: directory,
                  sharedInventory: sharedInventory,
              )
        else { return false }
        return doses.contains { row in
            if matchingTrackedItem(
                substance: row.substanceName,
                substanceUID: row.librarySubstance?.substanceUID,
                saltForm: row.saltForm,
                isomer: row.isomer,
                productName: row.productName,
                amount: row.totalAmount,
                unit: row.unit,
                volumeML: row.volumeML,
                at: date,
                own: items.own,
                shared: items.shared,
            ) != nil {
                return true
            }
            if let combo = row.combinationName, !combo.isEmpty {
                return matchingTrackedItem(
                    substance: combo,
                    substanceUID: nil,
                    saltForm: nil,
                    isomer: nil,
                    productName: nil,
                    at: date,
                    own: items.own,
                    shared: items.shared,
                ) != nil
            }
            return false
        }
    }

    private static func trackedItemsForBookkeeping(
        in context: ModelContext,
        recipientID: UUID?,
        directory: ProfileDirectory,
        sharedInventory: SharedInventory,
    ) -> (own: [InventoryItem], shared: [InventoryItem])? {
        let targetProfile = recipientID ?? ProfileScope.currentID
        guard DoseLogService.takesBookkeeping(targetProfile) else { return nil }
        let targetContext: ModelContext
        if let recipientID, recipientID != directory.activeProfileID {
            guard let container = directory.container(for: recipientID, writable: false) else { return nil }
            targetContext = container.mainContext
        } else {
            targetContext = context
        }
        let own = (try? targetContext.fetch(FetchDescriptor<InventoryItem>())) ?? []
        let shared = sharedInventory.inboundItems(for: targetProfile)
        return (own, shared)
    }

    /// The tracked item to *show* for a substance among `items`: the exact salt
    /// when there is one, else the base form, else any — and within that, the
    /// plain item before an isomer or product one — so a salt- and form-agnostic
    /// surface (the quick-log card, a substance page) still finds the stock.
    /// Same identity as ``find(substance:saltForm:isomer:productName:in:)``;
    /// use that one before a write, where the identity must match.
    static func find(substance: String, preferringSalt saltForm: String?, among items: [InventoryItem]) -> InventoryItem? {
        let key = InventoryMath.matchKey(for: substance)
        let matches = items.filter { InventoryMath.matchKey(for: $0.substance) == key }
            .sorted { InventoryMath.specificity(of: $0) < InventoryMath.specificity(of: $1) }
        return matches.first { $0.saltForm == saltForm }
            ?? matches.first { $0.saltForm == nil }
            ?? matches.first
    }

    /// The item ``create(substance:saltForm:isomer:productName:unit:initial:threshold:setBaseline:note:unitStrengthMG:packSize:in:)``
    /// would add this stock to in place of starting a new one, read from an
    /// already-fetched list: the form says so before it saves.
    static func mergeTarget(
        substance: String,
        saltForm: String?,
        isomer: String?,
        productName: String?,
        unit: String,
        unitStrengthMG: Double?,
        among items: [InventoryItem],
    ) -> InventoryItem? {
        let productName = InventoryItem.facet(productName)
        return find(
            substance: substance,
            saltForm: saltForm,
            isomer: productName == nil ? InventoryItem.facet(isomer) : nil,
            productName: productName,
            unit: unit,
            unitStrengthMG: InventoryMath.supportsStrength(unit) ? normalizedPositive(unitStrengthMG) : nil,
            among: items,
        )
    }

    /// An item's isomer and product as identity: facets normalized, the
    /// product compared case-insensitively.
    private struct FormIdentity: Hashable {
        let isomer: String?
        let productName: String?

        init(isomer: String?, productName: String?) {
            self.isomer = InventoryItem.facet(isomer)
            self.productName = InventoryItem.facet(productName)?.lowercased()
        }
    }

    /// Start tracking a substance with an optional initial amount — or, when
    /// the `(substance, salt)` pair is already tracked, add to that item: one
    /// identity per substance is enforced here, at the write, so a second
    /// scanned box is a restock of the first rather than a second item. The
    /// amount is reconciled into the existing item's unit (mass family, or
    /// a mass into a counted item through its strength); when it cannot be, the item
    /// moves to the new unit and is recounted to `initial`, since the stock on
    /// hand is what was just stated. With `setBaseline: true`, pins the
    /// post-event total as the baseline (100%). `note` rides on the event
    /// ("Concerta · 28 tablets"). `isomer` or `productName` narrows the item to
    /// one form (see ``InventoryItem/isPlain``); a product wins when both come.
    @discardableResult
    static func create(
        substance: String,
        saltForm: String?,
        isomer: String? = nil,
        productName: String? = nil,
        unit: String,
        initial: Double,
        threshold: Double?,
        setBaseline: Bool,
        note: String? = nil,
        unitStrengthMG: Double? = nil,
        packSize: Double? = nil,
        in ctx: ModelContext,
    ) -> InventoryItem {
        let strength = InventoryMath.supportsStrength(unit) ? normalizedPositive(unitStrengthMG) : nil
        let normalizedPack = normalizedPositive(packSize)
        // One facet per item: a brand never names an enantiomer here, matching
        // the quick log's brand picker, which clears the isomer.
        let productName = InventoryItem.facet(productName)
        let isomer = productName == nil ? InventoryItem.facet(isomer) : nil
        if let existing = find(
            substance: substance,
            saltForm: saltForm,
            isomer: isomer,
            productName: productName,
            unit: unit,
            unitStrengthMG: strength,
            in: ctx,
        ) {
            if existing.lowStockThreshold == nil { existing.lowStockThreshold = normalizedPositive(threshold) }
            if existing.unitStrengthMG == nil, existing.unit == unit { existing.unitStrengthMG = strength }
            if existing.packSize == nil, existing.unit == unit { existing.packSize = normalizedPack }
            let reconciliationStrength = existing.unitStrengthMG ?? normalizedPositive(unitStrengthMG)
            let strengthUnit = existing.unitStrengthMG != nil ? existing.unit : unit
            if let reconciled = InventoryMath.convert(
                initial,
                from: unit,
                to: existing.unit,
                unitStrengthMG: reconciliationStrength,
                strengthUnit: reconciliationStrength != nil ? strengthUnit : nil,
                aliases: InventoryMath.unitAliases(for: existing.substance),
            ) {
                if reconciled != 0 || setBaseline {
                    restock(
                        existing,
                        amount: reconciled,
                        note: note,
                        setBaseline: setBaseline,
                        unitStrengthMG: strength,
                        packSize: existing.unit == unit ? normalizedPack : nil,
                        in: ctx,
                    )
                }
                return existing
            }
        }

        var events: [ManualEvent] = []
        if initial != 0 {
            events.append(ManualEvent(kind: .initial, amount: initial, date: .now, note: note, setsBaseline: setBaseline))
        }
        let item = InventoryItem(
            substance: substance,
            saltForm: saltForm,
            isomer: isomer,
            productName: productName,
            displayNameSnapshot: isomer.flatMap { DoseTitle.snapshot(canonicalName: substance, isomer: $0, releaseForm: nil) },
            unit: unit,
            trackingStart: .now,
            lowStockThreshold: normalizedPositive(threshold),
            unitStrengthMG: strength,
            packSize: normalizedPack,
            manualEvents: events,
            sortOrder: nextSortOrder(in: ctx),
        )
        ctx.insert(item)
        ensureColor(for: item.substance, in: ctx)
        recompute(item, in: ctx)
        if setBaseline { item.baselineQuantity = normalizedPositive(item.currentQuantity) }
        return item
    }

    /// Fold every item that shares another's identity (substance, salt, form,
    /// and strength bucket) into the oldest of its group: events concatenated
    /// (converted into the keeper's unit), tracking from the earliest start,
    /// the keeper's settings kept and its gaps filled from the others, the
    /// keeper's `id` — so a sheet route or a deep link to it stays valid.
    /// Items with distinct strengths (e.g. 10 mg vs 20 mg tabs) or
    /// unreconcilable units are left alone. Idempotent.
    @discardableResult
    static func mergeDuplicateItems(in ctx: ModelContext) -> [UUID] {
        let all = (try? ctx.fetch(FetchDescriptor<InventoryItem>())) ?? []
        let groups = Dictionary(grouping: all) {
            IdentityKey(
                key: InventoryMath.matchKey(for: $0.substance),
                saltForm: $0.saltForm,
                form: FormIdentity(isomer: $0.isomer, productName: $0.productName),
                strengthBucket: InventoryMath.strengthBucket($0.unitStrengthMG),
            )
        }
        var merged: [UUID] = []
        for group in groups.values where group.count > 1 {
            let ordered = group.sorted { $0.createdAt < $1.createdAt }
            let keeper = ordered[0]
            let aliases = InventoryMath.unitAliases(for: keeper.substance)
            for other in ordered.dropFirst() {
                let strength = keeper.unitStrengthMG ?? other.unitStrengthMG
                guard let factor = InventoryMath.convert(
                    1,
                    from: other.unit,
                    to: keeper.unit,
                    unitStrengthMG: strength,
                    strengthUnit: strength != nil ? keeper.unit : nil,
                    aliases: aliases,
                ) else { continue }
                var events = keeper.manualEvents
                events.append(contentsOf: other.manualEvents.map { event in
                    var converted = event
                    converted.amount = event.amount * factor
                    return converted
                })
                keeper.manualEvents = events.sorted { $0.date < $1.date }
                keeper.trackingStart = min(keeper.trackingStart, other.trackingStart)
                if keeper.unitStrengthMG == nil, keeper.unit == other.unit { keeper.unitStrengthMG = other.unitStrengthMG }
                if keeper.lowStockThreshold == nil { keeper.lowStockThreshold = other.lowStockThreshold.map { $0 * factor } }
                if keeper.baselineQuantity == nil { keeper.baselineQuantity = other.baselineQuantity.map { $0 * factor } }
                if keeper.doseSize == nil { keeper.doseSize = other.doseSize.map { $0 * factor } }
                if keeper.packSize == nil { keeper.packSize = other.packSize.map { $0 * factor } }
                ctx.delete(other)
                merged.append(other.id)
            }
            recompute(keeper, in: ctx, notify: false)
        }
        return merged
    }

    private struct IdentityKey: Hashable {
        let key: String
        let saltForm: String?
        let form: FormIdentity
        let strengthBucket: Int?
    }

    /// Add stock. With `setBaseline: true`, captures the post-restock total as the
    /// new baseline and tags the event's provenance. A counted or solution item
    /// that has no strength yet takes `unitStrengthMG` from the box being added;
    /// when `packSize` is supplied (> 0), remembers it for future pack restocks.
    static func restock(
        _ item: InventoryItem,
        amount: Double,
        note: String?,
        setBaseline: Bool,
        unitStrengthMG: Double? = nil,
        packSize: Double? = nil,
        in ctx: ModelContext,
    ) {
        if item.unitStrengthMG == nil, InventoryMath.supportsStrength(item.unit) {
            item.unitStrengthMG = normalizedPositive(unitStrengthMG)
        }
        if let normalizedPack = normalizedPositive(packSize) {
            item.packSize = normalizedPack
        }
        var events = item.manualEvents
        events.append(ManualEvent(
            kind: .restock, amount: amount, date: .now, note: note, setsBaseline: setBaseline,
        ))
        item.manualEvents = events
        recompute(item, in: ctx)
        if setBaseline { item.baselineQuantity = normalizedPositive(item.currentQuantity) }
    }

    /// Set the exact amount on hand (recount / spill) by appending a signed
    /// adjustment that lands the live quantity on `exact`.
    static func correctTo(_ item: InventoryItem, exact: Double, note: String?, in ctx: ModelContext) {
        let current = InventoryMath.quantity(for: item, in: ctx)
        let delta = exact - current
        var events = item.manualEvents
        events.append(ManualEvent(kind: .adjustment, amount: delta, date: .now, note: note))
        item.manualEvents = events
        recompute(item, in: ctx)
    }

    /// Set the supply-bar baseline directly (Edit screen). `nil`, `0`, or a
    /// negative value disables the bar.
    static func setBaseline(_ item: InventoryItem, value: Double?, in _: ModelContext) {
        item.baselineQuantity = normalizedPositive(value)
    }

    /// Stop tracking an item: remove any lingering low-stock alert, then delete
    /// the record. Logged doses are untouched — inventory only *derives* from the
    /// `DoseEntry` log, so deleting the tracker changes nothing about the history.
    static func delete(_ item: InventoryItem, in ctx: ModelContext) {
        DoseNotificationManager.cancelInventoryLowStock(itemID: item.id)
        ctx.delete(item)
    }

    /// Persist a manual list order after a drag: renumber the whole list `0…n`
    /// so ``InventoryItem/sortOrder`` becomes the single source of truth for
    /// display order, in place of the status-based auto-sort.
    static func reorder(_ orderedItems: [InventoryItem]) {
        for (index, item) in orderedItems.enumerated() {
            item.sortOrder = index
        }
    }

    /// Set the optional "single dose" size powering "~N doses left".
    /// `nil`, `0`, or negative disables it.
    static func setDoseSize(_ item: InventoryItem, value: Double?) {
        item.doseSize = normalizedPositive(value)
    }

    /// Set the optional container/pack size in `item.unit` for pack-based
    /// restocking. `nil`, `0`, or negative disables it.
    static func setPackSize(_ item: InventoryItem, value: Double?) {
        item.packSize = normalizedPositive(value)
    }

    /// Set the optional per-unit strength or solution concentration (mg per
    /// piece or mg/mL). Cleared when the item's unit does not carry a strength.
    static func setUnitStrengthMG(_ item: InventoryItem, value: Double?) {
        item.unitStrengthMG = InventoryMath.supportsStrength(item.unit) ? normalizedPositive(value) : nil
    }

    /// Change the item's base unit, converting everything denominated in it.
    ///
    /// Converts `baselineQuantity`, `lowStockThreshold`, `doseSize`, `packSize`,
    /// and manual-event amounts within the mass family so replayed stock matches
    /// the new unit. When the units aren't convertible, raw event amounts stay
    /// in place and the derived fields clear so the user re-sets them on next edit.
    static func changeUnit(_ item: InventoryItem, to newUnit: String, in ctx: ModelContext) {
        let oldUnit = item.unit
        guard oldUnit != newUnit else { return }

        let factor = InventoryMath.convert(
            1, from: oldUnit, to: newUnit,
            unitStrengthMG: item.unitStrengthMG,
            strengthUnit: item.unitStrengthMG != nil ? oldUnit : nil,
            aliases: InventoryMath.unitAliases(for: item.substance),
        )
        if let factor {
            item.manualEvents = item.manualEvents.map { event in
                var converted = event
                converted.amount = event.amount * factor
                return converted
            }
            item.baselineQuantity = item.baselineQuantity.map { $0 * factor }
            item.lowStockThreshold = item.lowStockThreshold.map { $0 * factor }
            item.doseSize = item.doseSize.map { $0 * factor }
            item.packSize = item.packSize.map { $0 * factor }
        } else {
            // Not convertible: keep raw event amounts, clear the derived fields.
            item.baselineQuantity = nil
            item.lowStockThreshold = nil
            item.doseSize = nil
            item.packSize = nil
        }
        if !InventoryMath.supportsStrength(newUnit) { item.unitStrengthMG = nil }
        item.unit = newUnit
        recompute(item, in: ctx)
    }

    /// Refresh the denormalized cache from the derived quantity, then evaluate
    /// the low-stock threshold. Pass `notify: false` to update the cache and the
    /// de-dupe flag *without* firing a notification — used by bulk import/restore
    /// so a restored backup doesn't spray one alert per low item.
    static func recompute(_ item: InventoryItem, in ctx: ModelContext, notify: Bool = true) {
        cache(InventoryMath.quantity(for: item, in: ctx), on: item)
        evaluateLowStock(item, notify: notify)
    }

    /// Writes a replayed stock to the item's cache when it differs. Assigning
    /// a stored property marks the item changed even at the same value, and
    /// the save that follows re-runs every live query.
    private static func cache(_ quantity: Double, on item: InventoryItem) {
        if item.currentQuantity != quantity { item.currentQuantity = quantity }
    }

    /// Refresh every tracked item's cache — used after a bulk insert (import /
    /// restore) and alongside the existing post-log widget reload. One shared
    /// dose fetch for the whole list (``recomputeBatch(_:in:notify:)``), not a
    /// full scan per item.
    static func recomputeAll(in ctx: ModelContext, notify: Bool = true) {
        recomputeBatch((try? ctx.fetch(FetchDescriptor<InventoryItem>())) ?? [], in: ctx, notify: notify)
    }

    /// Refresh only the items whose substance matches one of `names`
    /// (case-insensitive) — the log path's scoped replacement for the blanket
    /// ``recomputeAll(in:notify:)``. A logged dose can only change the stock of
    /// the items tracking *that* substance, so recomputing the rest is wasted
    /// work on the commit path. The shared dose fetch is bounded over the
    /// affected subset only, and for the affected items the result is identical
    /// to ``recomputeAll(in:notify:)`` by construction (same batch core).
    /// Returns the ids of the items whose low-stock alert fired.
    @discardableResult
    static func recompute(forSubstances names: Set<String>, in ctx: ModelContext, notify: Bool = true) -> [UUID] {
        guard !names.isEmpty else { return [] }
        let keys = Set(names.map { InventoryMath.matchKey(for: $0) })
        let items = ((try? ctx.fetch(FetchDescriptor<InventoryItem>())) ?? [])
            .filter { keys.contains(InventoryMath.matchKey(for: $0.substance)) }
        return recomputeBatch(items, in: ctx, notify: notify)
    }

    /// The batch core the two synchronous recompute entry points share: ONE
    /// `DoseEntry` fetch bounded by the batch's earliest `trackingStart`,
    /// bucketed by substance identity, each dose handed to one item by
    /// ``InventoryMath/assignedDoses(for:in:)``, then each item replayed over
    /// its own doses. An empty batch fetches nothing. Per-item results match
    /// ``recompute(_:in:notify:)`` exactly — both paths route through the same
    /// implementation. Every item must live in `ctx`'s store. Returns the ids
    /// of the items whose low-stock alert fired.
    @discardableResult
    private static func recomputeBatch(_ items: [InventoryItem], in ctx: ModelContext, notify: Bool) -> [UUID] {
        guard let earliest = items.map(\.trackingStart).min() else { return [] }
        // A batch of one substance reads one bucket, so it fetches that one.
        let keys = Set(items.map { InventoryMath.matchKey(for: $0.substance) })
        let buckets = InventoryMath.dosesByMatchKey(since: earliest, matching: keys.count == 1 ? keys.first : nil, in: ctx)
        let assigned = InventoryMath.assignedDoses(for: items, in: buckets)
        var fired: [UUID] = []
        for item in items {
            let quantity = InventoryMath.replayQuantity(
                unit: item.unit,
                unitStrengthMG: item.unitStrengthMG,
                aliases: InventoryMath.unitAliases(for: item.substance),
                events: item.manualEvents,
                doses: InventoryMath.snapshots(for: assigned[ObjectIdentifier(item)] ?? [], trackedItem: item)
                    + SharedInventory.foreignDoses(for: item).map(\.snapshot),
            )
            cache(quantity, on: item)
            if evaluateLowStock(item, notify: notify) { fired.append(item.id) }
        }
        return fired
    }

    /// The scoped recompute used by the deferred log-path bookkeeping. The
    /// `@Model` fetch + dose snapshot + cache write all stay on the main actor
    /// (the passed context is main-bound); only the pure stock replay runs in a
    /// detached task — which is what the label says, no more. Equivalent to
    /// ``recompute(forSubstances:in:notify:)`` — same affected items, same
    /// per-item ``replayQuantity`` math — just with the arithmetic moved off
    /// the actor that's driving the dismissal animation.
    static func recompute(forSubstances names: Set<String>, replayingOffMainIn ctx: ModelContext, notify: Bool = true) async {
        guard !names.isEmpty else { return }
        let keys = Set(names.map { InventoryMath.matchKey(for: $0) })
        let affected = ((try? ctx.fetch(FetchDescriptor<InventoryItem>())) ?? [])
            .filter { keys.contains(InventoryMath.matchKey(for: $0.substance)) }
        guard !affected.isEmpty else { return }

        // Snapshot each affected item's unit/events + its matching doses on the
        // actor — one shared bucketed fetch, same as the synchronous batch core.
        guard let earliest = affected.map(\.trackingStart).min() else { return }
        // Every affected item's key is in `keys`: one key means one bucket read.
        let buckets = InventoryMath.dosesByMatchKey(since: earliest, matching: keys.count == 1 ? keys.first : nil, in: ctx)
        let assigned = InventoryMath.assignedDoses(for: affected, in: buckets)
        let snapshots: [(unit: String, strength: Double?, aliases: [UnitAlias], events: [ManualEvent], doses: [InventoryMath.DoseSnapshot])] = affected.map { item in
            let doses = InventoryMath.snapshots(for: assigned[ObjectIdentifier(item)] ?? [], trackedItem: item)
                + SharedInventory.foreignDoses(for: item).map(\.snapshot)
            return (item.unit, item.unitStrengthMG, InventoryMath.unitAliases(for: item.substance), item.manualEvents, doses)
        }

        // Pure stock replay off the main actor.
        let generation = JournalResetGeneration.current()
        let quantities = await offMain {
            snapshots.map {
                InventoryMath.replayQuantity(
                    unit: $0.unit, unitStrengthMG: $0.strength, aliases: $0.aliases, events: $0.events, doses: $0.doses,
                )
            }
        }

        guard !Task.isCancelled, generation == JournalResetGeneration.current() else { return }

        // Apply the cache writes + low-stock evaluation back on the actor.
        for (item, quantity) in zip(affected, quantities) {
            cache(quantity, on: item)
            evaluateLowStock(item, notify: notify)
        }
        // A replay that moved no stock leaves nothing to write.
        if ctx.hasChanges { ctx.saveOrLog("inventory stock cache") }
    }

    // MARK: - Helpers

    /// Fire the low-stock alert at most once per dip, and reset the de-dupe flag
    /// once stock rises back above the threshold so a later dip re-fires.
    /// Returns whether it fired.
    ///
    /// The flag is set whenever the item is at/below threshold regardless of
    /// `notify`, so a silent import acknowledges the low state (the in-app Low
    /// badge still shows) without re-notifying on the next foreground recompute.
    ///
    /// The alert belongs to the profile whose store holds the item, whoever's
    /// dose crossed the threshold, so a shared item warns its owner.
    @discardableResult
    private static func evaluateLowStock(_ item: InventoryItem, notify: Bool) -> Bool {
        guard let threshold = item.lowStockThreshold, threshold > 0 else {
            if item.lowStockNotified { item.lowStockNotified = false }
            return false
        }
        if item.currentQuantity > threshold {
            if item.lowStockNotified { item.lowStockNotified = false }
            return false
        }
        guard !item.lowStockNotified else { return false }
        item.lowStockNotified = true
        // The demo journal's stock is made up: it never reaches the lock screen.
        guard notify, item.modelContext?.container.isDemoJournal != true else { return false }
        let profile = SharedInventory.profileID(owningStoreOf: item) ?? ProfileScope.currentID
        ProfileScope.$pinned.withValue(profile) {
            DoseNotificationManager.inventoryLowStock(
                substance: item.isPlain ? item.substance : item.displayTitle,
                remaining: item.currentQuantity,
                unit: item.unit,
                isOut: item.currentQuantity <= 0,
                itemID: item.id,
            )
        }
        return true
    }

    /// The `sortOrder` for a freshly tracked item. `0` while the list is still
    /// status-sorted (every item at `0`), so a new item joins the auto-sort;
    /// once the user has manually reordered, `max + 1` appends it to the bottom
    /// instead of colliding at the top.
    private static func nextSortOrder(in ctx: ModelContext) -> Int {
        let existing = (try? ctx.fetch(FetchDescriptor<InventoryItem>())) ?? []
        guard existing.contains(where: { $0.sortOrder != 0 }) else { return 0 }
        return (existing.map(\.sortOrder).max() ?? -1) + 1
    }

    /// `nil` for non-positive inputs; the value otherwise. Centralizes the
    /// "0 = off" convention shared by baseline, threshold, and dose size.
    private static func normalizedPositive(_ value: Double?) -> Double? {
        guard let value, value > 0 else { return nil }
        return value
    }

    /// Gives the substance its class-color row if it has none yet, so a
    /// first-time-tracked substance appears in the colors list and is editable
    /// right away, without waiting for its first logged dose.
    private static func ensureColor(for substance: String, in ctx: ModelContext) {
        let existing = (try? ctx.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        SubstanceColorStore.ensureRow(for: substance, existing: existing, in: ctx)
    }
}
