import Foundation
import SwiftData

// MARK: - Routable identity

/// The facets form routing reads from an item: an ``InventoryItem`` in its
/// own store, or a snapshot of one read from another profile's
/// (``SharedInventory``). One routing rule serves both.
protocol InventoryRoutable {
    var id: UUID { get }
    var isomer: String? { get }
    var productName: String? { get }
    var unit: String { get }
    var unitStrengthMG: Double? { get }
    var trackingStart: Date { get }
    var createdAt: Date { get }
}

extension InventoryItem: InventoryRoutable {}

// MARK: - InventoryMath (pure derivation)

/// The read side of inventory: turns an ``InventoryItem``'s embedded manual
/// events plus the `DoseEntry` log into the current amount on hand and the
/// derived "doses left" / run-out estimates.
///
/// Everything here is a fresh projection of persisted rows — there is no stored
/// running tally — so editing or deleting a dose is reflected on the next read
/// with no sync code, and imported doses count exactly like typed ones.
@MainActor
enum InventoryMath {
    /// Rolling-window run-out estimate for an item.
    struct RunOut: Equatable {
        /// Average consumption per day over the last 7 days, in the item's unit.
        let dailyAvg: Double
        /// Estimated days until the current stock reaches zero at ``dailyAvg``.
        let daysLeft: Double
    }

    /// A stable identity for matching an item against doses and other items: the
    /// PSID family the library resolves the name — or an alias like "IC-26" — to,
    /// so an item and a dose stored under different names for the same substance
    /// collapse to one. Falls back to the lowercased name when the library doesn't
    /// know it (a pure custom substance).
    static func matchKey(for name: String) -> String {
        SubstanceLibrary.substanceUID(for: name) ?? name.lowercased()
    }

    /// The match key for a logged dose, preferring the PSID captured at log time
    /// (already alias-resolved, and cheaper than a fresh lookup) over the name.
    static func matchKey(for entry: DoseEntry) -> String {
        entry.substanceUID ?? matchKey(for: entry.substance)
    }

    /// Every dose on or after `earliestStart`, bucketed by resolved substance
    /// identity, in ONE fetch. The batch recomputes share this so N tracked
    /// items cost one dose scan instead of N full scans (`#Predicate` can't
    /// express the PSID resolution or a nil-safe salt match, so identity is
    /// grouped in memory — keyed by the *entry* overload of `matchKey(for:)`,
    /// which prefers the PSID captured at log time). Buckets are
    /// unsorted; ``replayQuantity(unit:events:doses:)`` sorts its own ticks,
    /// so sort before any display use.
    ///
    /// A caller that reads one bucket alone passes its key as `key`, and the
    /// fetch leaves out the doses that can never land there. A dose lands
    /// under `key` by its captured PSID, by its name when it has no PSID, or
    /// by its combination's name, so the fetch keeps every dose whose PSID is
    /// `key`, every dose without one, and every dose of a combination. Only
    /// the bucket under `key` is whole then.
    static func dosesByMatchKey(
        since earliestStart: Date,
        matching key: String? = nil,
        in ctx: ModelContext,
    ) -> [String: [DoseEntry]] {
        let predicate: Predicate<DoseEntry>
        if let key {
            let uid: String? = key
            predicate = #Predicate<DoseEntry> {
                $0.timestamp >= earliestStart
                    && ($0.substanceUID == uid || $0.substanceUID == nil || $0.combinationName != nil)
            }
        } else {
            predicate = #Predicate<DoseEntry> { $0.timestamp >= earliestStart }
        }
        let all = (try? ctx.fetch(FetchDescriptor<DoseEntry>(predicate: predicate))) ?? []
        var buckets = Dictionary(grouping: all) { matchKey(for: $0) }
        for entry in all {
            guard let combo = entry.combinationName?.trimmingCharacters(in: .whitespaces), !combo.isEmpty else { continue }
            let comboKey = matchKey(for: combo)
            guard comboKey != matchKey(for: entry) else { continue }
            buckets[comboKey, default: []].append(entry)
        }
        return buckets
    }

    /// How narrowly an item names its stock: a product (2) outranks an isomer
    /// (1), which outranks the plain item (0). A product is the user's own word
    /// for what is in the box, so it is the most specific claim.
    static func specificity(of item: some InventoryRoutable) -> Int {
        if InventoryItem.facet(item.productName) != nil { return 2 }
        if InventoryItem.facet(item.isomer) != nil { return 1 }
        return 0
    }

    /// Whether `item`'s form facets admit a dose of this isomer and product,
    /// given the substance and salt already agree: a named product must equal
    /// the dose's (case-insensitive), a named isomer must equal the dose's, and
    /// a facet the item leaves unset admits anything.
    static func admits(_ item: some InventoryRoutable, isomer: String?, productName: String?) -> Bool {
        if let product = InventoryItem.facet(item.productName) {
            guard let logged = InventoryItem.facet(productName),
                  logged.caseInsensitiveCompare(product) == .orderedSame
            else { return false }
        }
        if let itemIsomer = InventoryItem.facet(item.isomer) {
            guard InventoryItem.facet(isomer) == itemIsomer else { return false }
        }
        return true
    }

    /// The one item among `siblings` — items sharing the dose's substance and
    /// salt — that `dose` deducts from: of those tracking at the dose's time
    /// whose facets admit it, the most specific (``specificity(of:)``), then
    /// the best strength/unit match when multiple strengths exist, then the
    /// oldest. So a Dexedrine dose goes to a Dextroamphetamine item when one
    /// exists, else to the plain Amphetamine item, and never to both; a 20 mg
    /// dose goes to 20 mg tablets over 10 mg tablets; a dose older than the
    /// narrower item's `trackingStart` stays with the plain one.
    static func owner(of dose: DoseEntry, among siblings: [InventoryItem]) -> InventoryItem? {
        // A lone sibling is ranked against nothing: its start date and its
        // facets decide, and the dose's amount, unit and aliases go unread.
        if siblings.count == 1, let only = siblings.first {
            guard dose.timestamp >= only.trackingStart,
                  admits(only, isomer: dose.isomer, productName: dose.productName)
            else { return nil }
            return only
        }
        return owner(
            isomer: dose.isomer,
            productName: dose.productName,
            amount: dose.amount,
            unit: dose.unit,
            volumeML: dose.volumeML,
            aliases: unitAliases(for: dose.substance),
            at: dose.timestamp,
            among: siblings,
        )
    }

    /// ``owner(of:among:)`` for a dose described by its facets — the item a
    /// dose of this form taken at `date` would deduct from. When `amount` and
    /// `unit` are given, multiple items of the same form at different strengths
    /// disambiguate by convertibility, exact solution concentration, exact
    /// per-unit strength, exact integer multiple (preferring fewer units),
    /// exact half-unit multiple, then exact unit match.
    static func owner<Item: InventoryRoutable>(
        isomer: String?,
        productName: String?,
        amount: Double? = nil,
        unit: String? = nil,
        volumeML: Double? = nil,
        aliases: [UnitAlias] = [],
        at date: Date,
        among siblings: [Item],
    ) -> Item? {
        let candidates = siblings.filter {
            date >= $0.trackingStart && admits($0, isomer: isomer, productName: productName)
        }
        guard candidates.count > 1 else { return candidates.first }

        let penStrengths = Self.penStrengths(for: productName)
        let doseSnap: DoseSnapshot? = if let amount, let unit, amount > 0 {
            DoseSnapshot(
                amount: amount,
                unit: unit,
                timestamp: date,
                volumeML: volumeML,
                penStrengthsMG: penStrengths,
            )
        } else {
            nil
        }
        let doseMG: Double? = doseSnap.flatMap { DoseQuantity($0.amount, unit: $0.unit, aliases: aliases).milligrams }
        let singleUnitAliasMG: Double? = if let unit, DoseQuantity.massUnit(unit) == nil, DoseQuantity.volumeUnit(unit) == nil {
            DoseQuantity(1, unit: unit, aliases: aliases).milligrams
        } else {
            nil
        }

        func strengthRank(for item: Item) -> (convertible: Int, tier: Int, secondary: Double) {
            guard let snap = doseSnap else { return (0, 0, 0) }
            let canDeduct = deduction(
                for: snap, unit: item.unit, unitStrengthMG: item.unitStrengthMG, aliases: aliases,
            ) != nil
            guard canDeduct else { return (0, 0, 0) }

            let itemUnitKey = DoseQuantity.unitKey(item.unit)
            let doseUnitKey = DoseQuantity.unitKey(snap.unit)

            if let s = item.unitStrengthMG, s > 0 {
                // Tier 5: exact concentration match for liquid solutions (e.g. 40 mg in 1 mL → 40 mg/mL).
                if DoseQuantity.volumeUnit(item.unit) != nil,
                   let vol = snap.volumeML, vol > 0,
                   let mg = doseMG, mg > 0 {
                    let conc = mg / vol
                    if abs(conc - s) / s < 0.02 {
                        return (1, 5, -abs(conc - s))
                    }
                }

                // Tier 4: exact single-unit strength match (e.g. 20 mg → 20 mg tabs, or custom pill alias).
                if let unitMG = singleUnitAliasMG, abs(unitMG - s) / s < 0.001 {
                    return (1, 4, 0)
                }
                if snap.volumeML == nil, let mg = doseMG, mg > 0, abs(mg - s) / s < 0.001 {
                    return (1, 4, 0)
                }

                // Tier 3: exact integer multiple of strength (e.g. 40 mg → 2 × 20 mg over 4 × 10 mg;
                // 30 mg → 3 × 10 mg over 1.5 × 20 mg). Higher strength (fewer pieces) breaks ties.
                if let mg = doseMG, mg > 0 {
                    let count = mg / s
                    if count >= 1, abs(count - count.rounded()) < 0.001 {
                        return (1, 3, s)
                    }
                    // Tier 2: exact half-unit multiple (e.g. 5 mg → 0.5 × 10 mg over 0.25 × 20 mg).
                    let halves = count * 2
                    if halves >= 1, abs(halves - halves.rounded()) < 0.001 {
                        return (1, 2, s)
                    }
                }
            }

            // Tier 1: exact unit match (e.g. 13.5 mg powder → mg stock over 10 mg tabs,
            // 5 mL → mL stock, 2 caps → caps stock).
            if doseUnitKey == itemUnitKey {
                return (1, 1, 0)
            }
            return (1, 0, 0)
        }

        return candidates.max { lhs, rhs in
            let leftSpec = specificity(of: lhs), rightSpec = specificity(of: rhs)
            if leftSpec != rightSpec { return leftSpec < rightSpec }
            let leftRank = strengthRank(for: lhs), rightRank = strengthRank(for: rhs)
            if leftRank.convertible != rightRank.convertible { return leftRank.convertible < rightRank.convertible }
            if leftRank.tier != rightRank.tier { return leftRank.tier < rightRank.tier }
            if leftRank.secondary != rightRank.secondary { return leftRank.secondary < rightRank.secondary }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString > rhs.id.uuidString
        }
    }

    /// The combination product `item` tracks when the user tracks stock under
    /// the product's own name (e.g. a topical cream in g or a solution in mL).
    /// Reads the live store first, falling back to `CustomSubstanceRecord` rows
    /// in the item's own `ModelContext` (multi-profile stores and in-memory tests).
    static func trackedCombination(for item: InventoryItem, customs: [CustomSubstanceEntry]? = nil) -> CustomSubstanceEntry? {
        if let customs {
            return CustomSubstanceStore.combination(named: item.substance, in: customs)
        }
        if let hit = CustomSubstanceStore.shared.combination(named: item.substance) {
            return hit
        }
        guard let ctx = item.modelContext else { return nil }
        let records = (try? ctx.fetch(FetchDescriptor<CustomSubstanceRecord>())) ?? []
        return CustomSubstanceStore.combination(named: item.substance, in: records.map(\.asEntry))
    }

    /// True when `dose` is the lead component entry of `product`, so a logged
    /// multi-component product deducts once from product-named stock.
    static func isLeadComponentEntry(_ dose: DoseEntry, of product: CustomSubstanceEntry) -> Bool {
        guard let combo = dose.combinationName,
              combo.caseInsensitiveCompare(product.name) == .orderedSame,
              let lead = product.components?.first
        else { return false }
        let leadName = DoseTrayModel.stagedName(of: lead)
        return leadName.caseInsensitiveCompare(dose.substance) == .orderedSame
            && DoseQuantity.unitKey(lead.unit) == DoseQuantity.unitKey(dose.unit)
    }

    /// Snapshot of `dose` in the units that draw down `item`. For an expanded
    /// lead-component entry matched to product-named stock, reports the product
    /// quantity (`mL` for liquids, derived product weight/count otherwise) so a
    /// cream tracked in `g` or solution tracked in `mL` deducts in its own unit.
    static func snapshot(
        for dose: DoseEntry,
        trackedItem item: InventoryItem,
        customs: [CustomSubstanceEntry]? = nil,
    ) -> DoseSnapshot {
        snapshot(for: dose, trackedItem: item, combination: trackedCombination(for: item, customs: customs))
    }

    /// ``snapshot(for:trackedItem:customs:)`` for each of `doses`. The product
    /// `item` tracks is the same for all of its doses, so it is resolved once
    /// for the list: resolving it reads the custom substances.
    static func snapshots(
        for doses: [DoseEntry],
        trackedItem item: InventoryItem,
        customs: [CustomSubstanceEntry]? = nil,
    ) -> [DoseSnapshot] {
        guard !doses.isEmpty else { return [] }
        let product = trackedCombination(for: item, customs: customs)
        return doses.map { snapshot(for: $0, trackedItem: item, combination: product) }
    }

    /// ``snapshot(for:trackedItem:customs:)`` with the product `item` tracks
    /// already resolved by ``trackedCombination(for:customs:)``.
    static func snapshot(
        for dose: DoseEntry,
        trackedItem item: InventoryItem,
        combination product: CustomSubstanceEntry?,
    ) -> DoseSnapshot {
        if let product,
           isLeadComponentEntry(dose, of: product),
           let lead = product.components?.first {
            if product.isLiquidCombination {
                let ml = dose.volumeML ?? (lead.amountPerUnit > 0 ? dose.amount / lead.amountPerUnit : 0)
                return DoseSnapshot(amount: ml, unit: CombinationComponent.volumeUnitWord, timestamp: dose.timestamp, volumeML: ml)
            }
            if lead.amountPerUnit > 0 {
                let qty = dose.amount / lead.amountPerUnit
                return DoseSnapshot(amount: qty, unit: product.unit, timestamp: dose.timestamp, volumeML: dose.volumeML)
            }
        }
        return DoseSnapshot(
            amount: dose.amount,
            unit: dose.unit,
            timestamp: dose.timestamp,
            volumeML: dose.volumeML,
            penStrengthsMG: Self.penStrengths(for: dose.productName ?? item.productName),
        )
    }

    /// Every item's consumption doses, keyed by `ObjectIdentifier(item)`: each
    /// dose in `buckets` that matches an item's substance identity and salt
    /// (strict, `nil == nil`) is handed to exactly one item by
    /// ``owner(of:among:)``. Routing needs every sibling, so `items` must hold
    /// all items of each substance it touches. The shared fetch is bounded by
    /// the *earliest* start across the batch; the owner's own `trackingStart`
    /// check is what keeps a later-started item from counting pre-tracking doses.
    static func assignedDoses(for items: [InventoryItem], in buckets: [String: [DoseEntry]]) -> [ObjectIdentifier: [DoseEntry]] {
        let groups = Dictionary(grouping: items) {
            SaltedKey(key: matchKey(for: $0.substance), saltForm: $0.saltForm)
        }
        var assigned: [ObjectIdentifier: [DoseEntry]] = [:]
        for (group, siblings) in groups {
            let combo = siblings.first.flatMap { trackedCombination(for: $0) }
            // A dose of unknown amount or opted out of inventory never draws down stock.
            for dose in buckets[group.key] ?? []
                where dose.saltForm == group.saltForm && !dose.isUnknownDose && !dose.isExcludedFromInventory {
                if matchKey(for: dose) != group.key {
                    guard let combo, isLeadComponentEntry(dose, of: combo) else { continue }
                }
                guard let owner = owner(of: dose, among: siblings) else { continue }
                assigned[ObjectIdentifier(owner), default: []].append(dose)
            }
        }
        return assigned
    }

    /// Substance identity plus salt: the group within which form routing runs.
    struct SaltedKey: Hashable {
        let key: String
        let saltForm: String?
    }

    /// All doses that count against this item: same resolved substance identity
    /// (so an alias like "IC-26" matches its canonical "Methiodone") and salt
    /// (strict, `nil == nil`), on or after `trackingStart`, minus the doses a
    /// more specific sibling item claims. Single-item composition of the batch
    /// helpers above, so the semantics cannot drift between the two paths.
    /// Reads the item's own store when it has one, so an item shared from
    /// another profile never counts the active journal's doses as its owner's.
    ///
    /// `earliest` narrows the read to the doses on or after it, for a caller
    /// that looks at a recent window only (``runOut(for:in:now:)``).
    static func doses(for item: InventoryItem, in ctx: ModelContext, since earliest: Date = .distantPast) -> [DoseEntry] {
        let ctx = item.modelContext ?? ctx
        let key = matchKey(for: item.substance)
        let siblings = ((try? ctx.fetch(FetchDescriptor<InventoryItem>())) ?? [])
            .filter { $0.saltForm == item.saltForm && matchKey(for: $0.substance) == key }
        let all = siblings.contains { $0 === item } ? siblings : siblings + [item]
        // Each dose's owner is decided by that dose alone, so doses older than
        // this item's own start can never be its, and a later `earliest`
        // drops doses without moving any of the rest to another owner.
        // Every item in `all` shares `key`, so its bucket is the one read.
        let buckets = dosesByMatchKey(since: max(item.trackingStart, earliest), matching: key, in: ctx)
        return assignedDoses(for: all, in: buckets)[ObjectIdentifier(item)] ?? []
    }

    /// The units that count discrete pieces (tablets, capsules, injection pens)
    /// rather than continuous mass/volume. A stock in one of these meets a dose
    /// logged in milligrams through ``InventoryItem/unitStrengthMG`` (or catalog
    /// pen strengths for strengthless pen stock).
    nonisolated static let countUnits: Set<String> = ["tabs", "caps", "pens"]

    /// Every unit that can carry a per-unit strength or concentration in mg
    /// (pieces in mg/unit, or liquid solutions in mg/mL).
    nonisolated static let strengthUnits: Set<String> = ["tabs", "caps", "ml", "drops", "pumps", "pens"]

    nonisolated static func isCountUnit(_ unit: String) -> Bool {
        countUnits.contains(DoseQuantity.unitKey(unit))
    }

    /// Any discrete count unit that increments in whole steps of 1 (tablets,
    /// capsules, pens, drops, pumps, packs, puffs, etc.).
    nonisolated static func isWholeCountUnit(_ unit: String) -> Bool {
        String.singularizableCountUnits.contains(DoseQuantity.unitKey(unit))
    }

    nonisolated static func supportsStrength(_ unit: String) -> Bool {
        strengthUnits.contains(DoseQuantity.unitKey(unit))
    }

    /// Curated single-pen strengths (mg) when `productName` names a pen product
    /// (e.g. Ozempic, Wegovy, Mounjaro, Zepbound).
    static func penStrengths(for productName: String?) -> [Double] {
        guard let product = InventoryItem.facet(productName),
              let strengths = SubstanceLibrary.productStrengths(for: product),
              strengths.form.lowercased() == "pen"
        else { return [] }
        return strengths.strengths
    }

    /// Whole pen count represented by a mass dose logged against a pen stock
    /// with no explicit `unitStrengthMG`: an exact match to a catalog pen
    /// strength (e.g. 0.5 mg Ozempic) is 1 pen, an exact integer multiple of a
    /// catalog pen strength deducts that multiple, and any other mass injection
    /// deducts 1 pen.
    nonisolated static func penCount(forMilligrams doseMG: Double, catalogPenStrengths: [Double]) -> Double {
        guard doseMG > 0 else { return 0 }
        let strengths = catalogPenStrengths.filter { $0 > 0 }
        if strengths.contains(where: { abs(doseMG - $0) / $0 < 0.001 }) {
            return 1
        }
        for strength in strengths.sorted(by: >) {
            let count = doseMG / strength
            if count >= 1, abs(count - count.rounded()) < 0.001 {
                return count.rounded()
            }
        }
        return 1
    }

    /// Quantized strength bucket (0.0001 mg resolution) so float noise never
    /// splits equal strengths while distinct strengths stay separate.
    nonisolated static func strengthBucket(_ strengthMG: Double?) -> Int? {
        guard let strengthMG, strengthMG.isFinite, strengthMG > 0 else { return nil }
        return Int((strengthMG * 10_000).rounded())
    }

    nonisolated static func strengthsMatch(_ lhs: Double?, _ rhs: Double?) -> Bool {
        strengthBucket(lhs) == strengthBucket(rhs)
    }

    /// Curated and user-defined unit aliases for `substance`, used when
    /// offering inventory unit choices and reconciling stock across units.
    static func unitAliases(for substance: String) -> [UnitAlias] {
        let trimmed = substance.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return CustomUnitStore.shared.mergedAliases(for: SubstanceLibrary.lookup(trimmed), named: trimmed)
    }

    /// Convert an amount into the item's unit. The mass family (µg ↔ mg ↔ g),
    /// substance unit aliases ("scoop" = 200 mg), and an exact-unit match
    /// (mL→mL, caps→caps, pump→pumps) convert directly; a mass meets a count
    /// unit or concentration-tagged solution through `unitStrengthMG` (36 mg
    /// against 36 mg tabs is one tab; 2 tabs against a milligram stock is
    /// 72 mg; 40 mg against a 20 mg/mL solution is 2 mL). Anything else
    /// returns `nil` → that dose is skipped, never blocked.
    nonisolated static func convert(
        _ amount: Double,
        from: String,
        to: String,
        unitStrengthMG: Double? = nil,
        strengthUnit: String? = nil,
        aliases: [UnitAlias] = [],
    ) -> Double? {
        let fromKey = DoseQuantity.unitKey(from)
        let toKey = DoseQuantity.unitKey(to)
        let fromIsAlias = aliases.contains { DoseQuantity.unitKey($0.label) == fromKey }
        let toIsAlias = aliases.contains { DoseQuantity.unitKey($0.label) == toKey }
        // The strength is the stock's, and says nothing of a different piece: a
        // tab is never deducted as a cap unless a substance alias defines it.
        if !fromIsAlias, !toIsAlias, isCountUnit(from), isCountUnit(to), fromKey != toKey {
            return nil
        }

        // Concentration conversion (mg/mL): `DoseQuantity` parses mL as volume
        // before aliases, so mass ↔ volume via mg/mL runs explicitly here only
        // when `strengthUnit` confirms the strength belongs to a volume unit.
        if let strength = unitStrengthMG, strength > 0,
           let strengthUnit, DoseQuantity.volumeUnit(strengthUnit) != nil {
            if DoseQuantity.volumeUnit(to) != nil,
               let mg = DoseQuantity(amount, unit: from, aliases: aliases).milligrams {
                return mg / strength
            }
            if DoseQuantity.volumeUnit(from) != nil,
               let ml = DoseQuantity(amount, unit: from).value(in: "mL"),
               let toMG = DoseQuantity(1, unit: to, aliases: aliases).milligrams, toMG > 0 {
                return (ml * strength) / toMG
            }
        }

        // With a strength, a piece unit (tab, cap, drop, pump, pen) is a mass unit of its own.
        let pieces: [UnitAlias]
        if let strength = unitStrengthMG, strength > 0 {
            if let strengthUnit {
                let sKey = DoseQuantity.unitKey(strengthUnit)
                if isCountUnit(strengthUnit) {
                    pieces = countUnits.map { UnitAlias(label: $0, amountPerUnit: strength, unit: "mg") }
                } else if DoseQuantity.volumeUnit(strengthUnit) == nil {
                    pieces = [UnitAlias(label: sKey, amountPerUnit: strength, unit: "mg")]
                } else {
                    pieces = []
                }
            } else {
                pieces = countUnits.map { UnitAlias(label: $0, amountPerUnit: strength, unit: "mg") }
            }
        } else {
            pieces = []
        }
        let allAliases = aliases + pieces
        return DoseQuantity(amount, unit: from, aliases: allAliases)
            .value(inUnitOf: DoseQuantity(1, unit: to, aliases: allAliases))
    }

    /// Amount to deduct from a stock denominated in `unit` for `dose`. Prefers
    /// explicit `dose.volumeML` when drawing from a volume bottle (`mL`), else
    /// tries direct unit/strength conversion, then infers whole pen count for
    /// strengthless `pens` stock, then falls back to `dose.volumeML`.
    nonisolated static func deduction(
        for dose: DoseSnapshot,
        unit: String,
        unitStrengthMG: Double? = nil,
        aliases: [UnitAlias] = [],
    ) -> Double? {
        if DoseQuantity.volumeUnit(unit) != nil, let volumeML = dose.volumeML, volumeML > 0 {
            return convert(volumeML, from: CombinationComponent.volumeUnitWord, to: unit, aliases: aliases)
        }
        if let converted = convert(
            dose.amount,
            from: dose.unit,
            to: unit,
            unitStrengthMG: unitStrengthMG,
            strengthUnit: unitStrengthMG != nil ? unit : nil,
            aliases: aliases,
        ) {
            return converted
        }
        if unitStrengthMG == nil,
           DoseQuantity.unitKey(unit) == "pens",
           let doseMG = DoseQuantity(dose.amount, unit: dose.unit, aliases: aliases).milligrams,
           doseMG > 0 {
            return penCount(forMilligrams: doseMG, catalogPenStrengths: dose.penStrengthsMG)
        }
        if let volumeML = dose.volumeML, volumeML > 0 {
            return convert(volumeML, from: CombinationComponent.volumeUnitWord, to: unit, aliases: aliases)
        }
        return nil
    }

    /// A `Sendable` snapshot of one consumption dose, so the stock replay can run
    /// **off the main actor** over plain values (a `DoseEntry` is a non-`Sendable`
    /// `@Model`). Built on the actor that owns the entries; replayed anywhere.
    struct DoseSnapshot {
        let amount: Double
        let unit: String
        let timestamp: Date
        let volumeML: Double?
        let penStrengthsMG: [Double]

        nonisolated init(
            amount: Double,
            unit: String,
            timestamp: Date,
            volumeML: Double? = nil,
            penStrengthsMG: [Double] = [],
        ) {
            self.amount = amount
            self.unit = unit
            self.timestamp = timestamp
            self.volumeML = volumeML
            self.penStrengthsMG = penStrengthsMG
        }
    }

    /// Every dose that draws `item` down, as snapshots: the ones in its own
    /// store (``doses(for:in:since:)``) and, for a shared item, the ones its other
    /// profiles logged (``SharedInventory/foreignDoses(for:)``).
    ///
    /// With `earliest`, only the doses on or after it: the item's own store is
    /// read from there, where an unbounded read walks every dose since the
    /// item's tracking began.
    static func consumption(for item: InventoryItem, in ctx: ModelContext, since earliest: Date = .distantPast) -> [DoseSnapshot] {
        let own = snapshots(for: doses(for: item, in: ctx, since: earliest), trackedItem: item)
        let foreign = SharedInventory.foreignDoses(for: item).map(\.snapshot)
        return own + (earliest == .distantPast ? foreign : foreign.filter { $0.timestamp >= earliest })
    }

    /// When the latest dose that drew `item` down was taken. Read over the last month first,
    /// then the last year, then everything: a dose's owner is decided by that dose alone, so
    /// the newest in a window that holds any is the newest of all.
    static func lastConsumption(for item: InventoryItem, in ctx: ModelContext, now: Date = .now) -> Date? {
        for earliest in [now.addingTimeInterval(-recentDays * 86400), now.addingTimeInterval(-365 * 86400), .distantPast] {
            if let last = consumption(for: item, in: ctx, since: earliest).map(\.timestamp).max() { return last }
        }
        return nil
    }

    private static let recentDays = 31.0

    /// Stock = replay(manual events ∪ converted doses), floored at 0 on the way
    /// down. Restocks/initial add; adjustments and consumption floor at 0 so an
    /// overdraw is forgiven (30 − log 50 → 0; a later +100 → 100).
    static func quantity(for item: InventoryItem, in ctx: ModelContext) -> Double {
        replayQuantity(
            unit: item.unit,
            unitStrengthMG: item.unitStrengthMG,
            aliases: unitAliases(for: item.substance),
            events: item.manualEvents,
            doses: consumption(for: item, in: ctx),
        )
    }

    /// The pure stock replay over `Sendable` snapshots — the single
    /// implementation `quantity(for:in:)` (on-main) and the off-main scoped
    /// recompute both go through, so their results are identical by construction.
    /// `nonisolated` so the scoped log-path recompute can run it in a detached
    /// task while the main actor drives the dismissal animation.
    nonisolated static func replayQuantity(
        unit: String,
        unitStrengthMG: Double? = nil,
        aliases: [UnitAlias] = [],
        events: [ManualEvent],
        doses: [DoseSnapshot],
    ) -> Double {
        struct Tick { let date: Date; let delta: Double; let floors: Bool }
        var ticks: [Tick] = events.map {
            Tick(date: $0.date, delta: $0.amount, floors: $0.kind == .adjustment)
        }
        for dose in doses {
            guard let converted = deduction(for: dose, unit: unit, unitStrengthMG: unitStrengthMG, aliases: aliases) else { continue }
            ticks.append(Tick(date: dose.timestamp, delta: -converted, floors: true))
        }
        var balance = 0.0
        for tick in ticks.sorted(by: { $0.date < $1.date }) {
            balance = tick.floors ? max(0, balance + tick.delta) : balance + tick.delta
        }
        return balance
    }

    /// What was last bought, in the item's unit: the most recent restock or
    /// initial amount. The amount a restock repeats when none is given (the
    /// restock form's prefill, the Restock Inventory action); `nil` before any
    /// positive one.
    static func lastRefill(of item: InventoryItem) -> Double? {
        let last = item.manualEvents
            .filter { $0.kind == .restock || $0.kind == .initial }
            .max { $0.date < $1.date }?.amount
        guard let last, last > 0 else { return nil }
        return last
    }

    /// Whole doses remaining. Uses the user's explicit `doseSize` when set, else
    /// falls back to the library's reference dose for the substance — so a tracked
    /// item shows "~N doses left" out of the box, before any "One dose" is
    /// entered. `nil` for an off-library custom substance with no dose size, and
    /// for a count `Int` cannot hold, which a dose size near zero produces.
    @MainActor
    static func dosesLeft(for item: InventoryItem) -> Int? {
        guard let size = effectiveDoseSize(for: item), size > 0 else { return nil }
        return Int(exactly: (item.currentQuantity / size).rounded(.down))
    }

    /// The single-dose size used for "doses left": the user's `doseSize` if set,
    /// otherwise the substance's reference dose.
    @MainActor
    static func effectiveDoseSize(for item: InventoryItem) -> Double? {
        if let size = item.doseSize, size > 0 { return size }
        return referenceDose(substance: item.substance, saltForm: item.saltForm, unit: item.unit)
    }

    /// The library's reference dose for a substance in `unit` — the anchor for
    /// "doses left" estimates and stepper increments (so caffeine nudges in ~5 mg,
    /// not 0.1 mg). Mirrors the quick-log tray's reference: common lower bound,
    /// then progressively weaker fallbacks. `nil` when the unit isn't the
    /// substance's native dosing unit (no false conversion).
    @MainActor
    static func referenceDose(substance: String, saltForm: String?, unit: String) -> Double? {
        guard let match = SubstanceLibrary.lookup(substance) else { return nil }
        let route = match.defaultRoute
        guard let range = match.doseRange(for: route, saltForm: saltForm),
              match.unit(for: route, saltForm: saltForm) == unit
        else { return nil }
        return range.common?.lowerBound
            ?? range.light?.upperBound
            ?? range.strong?.lowerBound
            ?? range.threshold
            ?? range.heavy
    }

    /// A representative "strong" dose (strong-tier midpoint, with fallbacks) — the
    /// seed for a fresh item's amount (`10×` this). `nil` off-library.
    @MainActor
    static func representativeStrongDose(substance: String, saltForm: String?, unit: String) -> Double? {
        guard let match = SubstanceLibrary.lookup(substance) else { return nil }
        let route = match.defaultRoute
        guard let range = match.doseRange(for: route, saltForm: saltForm),
              match.unit(for: route, saltForm: saltForm) == unit
        else { return nil }
        if let strong = range.strong { return (strong.lowerBound + strong.upperBound) / 2 }
        if let heavy = range.heavy { return heavy }
        if let common = range.common { return common.upperBound }
        if let light = range.light { return light.upperBound }
        if let threshold = range.threshold { return threshold * 3 }
        return nil
    }

    /// Run-out estimate from a rolling 7-day average, gated so it only shows for a
    /// daily / semi-daily pattern (≥5 of the last 7 calendar days had a matching
    /// dose). Returns `nil` when the guard fails — never a fabricated estimate.
    ///
    /// `daysLeft` is computed from the cached ``InventoryItem/currentQuantity``;
    /// callers refresh the cache (`recompute`) before display.
    static func runOut(for item: InventoryItem, in ctx: ModelContext, now: Date = .now) -> RunOut? {
        let calendar = Calendar.current
        guard let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) else { return nil }
        let recent = consumption(for: item, in: ctx, since: weekAgo).filter { $0.timestamp >= weekAgo && $0.timestamp <= now }
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let daysWithADose = Set(recent.map { calendar.journalDay(for: $0.timestamp, boundaryHour: boundaryHour) }).count
        guard daysWithADose >= 5 else { return nil }
        let aliases = unitAliases(for: item.substance)
        let consumed = recent.reduce(0.0) { sum, dose in
            sum + (deduction(for: dose, unit: item.unit, unitStrengthMG: item.unitStrengthMG, aliases: aliases) ?? 0)
        }
        let dailyAvg = consumed / 7
        guard dailyAvg > 0 else { return nil }
        return RunOut(dailyAvg: dailyAvg, daysLeft: item.currentQuantity / dailyAvg)
    }
}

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
        guard notify else { return false }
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
